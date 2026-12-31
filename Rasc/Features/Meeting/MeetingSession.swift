import Darwin
import AppKit
import Foundation
import Observation
import OSLog
import RascCore

/// Testable boundary over `MeetingAudioCapture` so integration tests never open a microphone
/// or Core Audio process tap.
protocol MeetingAudioCapturing: AnyObject, Sendable {
    var onEvent: (@Sendable (MeetingAudioCaptureEvent) -> Void)? { get set }
    func start(aecEnabled: Bool) async throws
    func stop()
    func drainChunks() -> [MeetingAudioChunk]
    func metricsSnapshot() -> MeetingAudioCaptureMetrics
}

extension MeetingAudioCapture: MeetingAudioCapturing {}

/// Lightweight decoder adapter sharing `VoiceCapture.shared`'s single `VoiceModel` actor
/// so Meeting never loads a duplicate Core ML model.
struct SharedVoiceModelMeetingDecoder: MeetingTranscriptDecoding {
    private let speech: VoiceCapture.Speech

    init(speech: VoiceCapture.Speech) {
        self.speech = speech
    }

    func acquire() async throws {
        try await speech.acquireMeetingSession()
    }

    func transcribe(_ samples: [Float], track: MeetingSpeaker) async throws -> String {
        try await speech.transcribeMeetingSegment(samples, []).text.text
    }

    func transcribe(_ samples: [Float], after earlier: [[Float]], track: MeetingSpeaker) async throws -> MeetingDecodedSegment {
        try await speech.transcribeMeetingSegment(samples, earlier)
    }

    func release() async {
        await speech.releaseMeetingSession()
    }
}

/// Keeps both tracks on one timeline. Each is timed by the samples it delivers, so a source that starts
/// later than the other, or stops while a headset is switched, would otherwise be early from then on:
/// lines out of order, and an echo that no longer matches what caused it.
struct MeetingTrackClock {
    private var expected: [MeetingAudioTrack: Double] = [:]
    private var origin: Double?
    /// Below this it is jitter; above the other limit, longer than any meeting, the clock itself cannot be right.
    private static let smallestGap = 0.05, largestGap = Double(MeetingUIConstants.maxDurationSeconds)
    private static let smallestLead = 0.08
    private static let pauseRMS: Float = 0.003

    mutating func start(with chunks: [MeetingAudioChunk]) {
        guard origin == nil else { return }
        origin = chunks.map { Double($0.startHostTimeNs) / 1e9 }.min()
    }

    /// How many samples of silence belong before `chunk`, or, when negative, how many of its own to skip.
    mutating func correction(for chunk: MeetingAudioChunk) -> Int {
        let start = Double(chunk.startHostTimeNs) / 1e9
        let duration = Double(chunk.samples.count) / chunk.sampleRate
        let due = expected[chunk.track] ?? origin ?? start
        let gap = start - due
        // More sound than time has passed: a device was read at the wrong rate for a moment, or its clock
        // runs fast. Only a pause gives the time back, never words.
        if gap <= -Self.smallestLead, gap >= -Self.largestGap,
           MeetingSegmenter.rms(of: chunk.samples[...]) < Self.pauseRMS {
            let skipped = min(chunk.samples.count, Int(-gap * chunk.sampleRate))
            expected[chunk.track] = due + duration - Double(skipped) / chunk.sampleRate
            return -skipped
        }
        guard gap >= Self.smallestGap else {
            expected[chunk.track] = due + duration
            return 0
        }
        expected[chunk.track] = start + duration
        return gap <= Self.largestGap ? Int(gap * chunk.sampleRate) : 0
    }
}

/// Why the last meeting stopped.
enum MeetingEndReason: Equatable, Sendable {
    case stopped
    case sleep
    case timeLimit
    case callEnded
}

/// Records one meeting at a time and turns it into a saved transcript:
/// - W1 `MeetingAudioCapture` (in-memory mic + Core Audio process tap)
/// - W2 `MeetingTranscriber` (segmentation, layered echo guard, cleanup, glossary)
/// - W3 `NoteRepository` (incremental segment persistence + finalize + fetch)
/// - W4 `NotchSurfaceController` & `MeetingSessionControlling` UI state
///
/// Privacy invariants:
/// - Zero audio is written to disk.
/// - Logs contain only event counts, state transitions, and numeric diagnostics — never
///   note content, transcript text, or audio.
@MainActor
@Observable
final class MeetingSession: MeetingSessionControlling {
    nonisolated private static let logger = Logger(subsystem: "app.rasc", category: "MeetingSession")

    // MARK: - Observed UI State (`MeetingSessionControlling`)

    private(set) var state: MeetingUIState = .idle
    private(set) var elapsedSeconds: Int = 0
    private(set) var levels: MeetingAudioLevels = .silent
    private(set) var transcriptLines: [MeetingUITranscriptLine] = []
    /// Words of utterances that have not ended. They are shown, never saved.
    private(set) var liveLines: [MeetingUITranscriptLine] = []
    @ObservationIgnored private var segmentIDs: [UUID: Int64] = [:]
    /// Lines on screen whose words the database has not taken yet.
    private var unsavedLineIDs: [UUID] = []
    private var notesNotSaved = false
    @ObservationIgnored private var savedNotes = ""
    private(set) var permissionStatus: MeetingPermissionStatus = .unknown
    private(set) var isSystemAudioDenied: Bool = false
    private(set) var remainingWarningMinutes: Int?
    private(set) var activeNoteID: UUID?
    /// A capture source that is gone.
    private var sourceWarning: MeetingCaptureWarning?
    private var isNotTranscribing = false
    private var isMicrophoneSilent = false
    private var isBehind = false
    private var didLoseAudio = false
    /// The database refused the meeting itself. Listening goes on, and it is asked again.
    private var isWithoutNote = false
    var captureWarning: MeetingCaptureWarning? {
        if let sourceWarning { return sourceWarning }
        if hasUnsavedLines || isWithoutNote { return .notSaving }
        if isNotTranscribing { return .notTranscribing }
        if isMicrophoneSilent { return .microphoneSilent }
        if isBehind { return .behind }
        // Stays for the rest of the meeting, so it gives way to everything that can still be acted on.
        return didLoseAudio && !isSystemAudioDenied ? .audioLost : nil
    }
    /// Words or typed notes are only in memory. After Stop the state is `.failed` until `retrySaving()` succeeds.
    var hasUnsavedLines: Bool { !unsavedLineIDs.isEmpty || notesNotSaved }
    /// Some speech of the last meeting could not be read, so an empty transcript does not mean silence.
    private(set) var endedWithFailedTranscription = false
    private(set) var endReason: MeetingEndReason?
    /// What could not be heard when the last meeting ended, so no words does not mean nobody spoke.
    private(set) var unheardSource: MeetingUISpeaker?
    /// Lets the meeting `discard()` threw away be brought back.
    private(set) var lastDiscardReceipt: NoteDiscardReceipt?
    private(set) var isPaused = false
    private(set) var writtenNotes = MeetingNotes()
    private(set) var ownNotes: String { get { writtenNotes.text } set { writtenNotes = MeetingNotes(text: newValue) } }
    private(set) var speakers = MeetingSpeakers()
    private var captureWarningRaisedAtNs: UInt64 = 0

    /// Privacy-safe event counters (zero text or audio).
    private(set) var systemRateChangeCount: Int = 0
    private(set) var deviceChangeCount: Int = 0
    private(set) var warningEventCount: Int = 0

    // MARK: - Dependencies

    @ObservationIgnored private let repository: NoteRepository
    @ObservationIgnored private let makeCapture: @Sendable () -> any MeetingAudioCapturing
    @ObservationIgnored private let decoder: any MeetingTranscriptDecoding
    @ObservationIgnored private let consentDefaults: UserDefaults
    @ObservationIgnored private let microphonePermissionProvider: @Sendable () -> MeetingMicrophonePermissionStatus
    @ObservationIgnored private let transcriberConfig: MeetingTranscriber.Config
    @ObservationIgnored private let dictionaryLookupProvider: MeetingTranscriber.DictionaryLookupProvider?
    @ObservationIgnored private let drainInterval: Duration
    @ObservationIgnored private let tickInterval: Duration
    @ObservationIgnored private let maxDurationSeconds: Int
    @ObservationIgnored private let usesNotchSurface: Bool
    @ObservationIgnored private let listensToMemoryPressure: Bool
    @ObservationIgnored private let nowProvider: @Sendable () -> Date
    @ObservationIgnored private let clockProvider: @Sendable () -> ContinuousClock.Instant
    @ObservationIgnored private let sleepNotifications: NotificationCenter
    @ObservationIgnored private let openLimit: Duration
    @ObservationIgnored private let stuckAfter: Duration

    /// A real microphone never delivers less than its own noise, about -90 dBFS at the very quietest, so a
    /// peak under -120 dBFS means muted or dead hardware, not a quiet room.
    private static let noSignal: Float = 0.000_001
    private static let silentMicrophoneAfterMs = 20_000
    /// Utterances in a row, each tried twice, before saying so.
    private static let failuresBeforeWarning = 3
    private static let ticksBetweenSaveRetries = 5
    /// Waiting speech before saying that reading is behind, and the less it takes to stop saying it.
    private static let behindAfterSeconds = 60
    private static let caughtUpUnderSeconds = 15
    /// Without a place to keep them, words wait in memory, so not for longer than about a minute.
    private static let noteCreationTries = 12

    /// Brings the live transcript forward, for example from the notch.
    @ObservationIgnored var onShowTranscript: (@MainActor (_ takingFocus: Bool) -> Void)?
    @ObservationIgnored var onNotesMutated: (@MainActor () -> Void)?
    @ObservationIgnored var onSyncNotch: (@MainActor (MeetingSession) -> Void)?
    var isLoadingModel: Bool { state == .recording && !canReadSpeech && !isWithoutNote }
    /// While Voice records, its speech must not become "You" lines.
    @ObservationIgnored var isVoiceRecording: @MainActor () -> Bool = { false }
    /// Words are read ahead of the end of a sentence only while someone can see them.
    @ObservationIgnored var isTranscriptVisible: @MainActor () -> Bool = { false }

    /// A word added during a call already counts in the next line, as in Dictate.
    func customWordsChanged(_ words: [VoiceCustomWord]) {
        guard let activeTranscriber else { return }
        Task { await activeTranscriber.setCustomWords(words) }
    }

    // MARK: - Active Session Internals

    @ObservationIgnored private var activeSessionToken: UUID?
    @ObservationIgnored private var activeCapture: (any MeetingAudioCapturing)?
    @ObservationIgnored private var activeTranscriber: MeetingTranscriber?
    @ObservationIgnored private var activeStartedAt: Date?
    @ObservationIgnored private var activeStartClock: ContinuousClock.Instant?
    @ObservationIgnored private var startTask: Task<Void, Never>?
    @ObservationIgnored private var startToken: UUID?
    @ObservationIgnored private var stopTask: Task<MeetingPostCallInfo?, Never>?
    @ObservationIgnored private var drainTask: Task<Void, Never>?
    /// Serializes drain cycles: the loop, `drainAndProcessNow` and Stop must not interleave at their
    /// suspension points, or audio reaches the transcriber out of order or after its flush.
    @ObservationIgnored private var drainChain: Task<Void, Never>?
    @ObservationIgnored private var processingTask: Task<Void, Never>?
    @ObservationIgnored private var elapsedTask: Task<Void, Never>?
    @ObservationIgnored private var memoryPressureSource: (any DispatchSourceMemoryPressure)?
    @ObservationIgnored private var sleepObserver: (any NSObjectProtocol)?
    @ObservationIgnored private var resumeTask: Task<Void, Never>?
    @ObservationIgnored private var saveChain: Task<Void, Never>?
    @ObservationIgnored private var notesDebounce: Task<Void, Never>?
    /// Changes whenever the microphone is closed or reopened, so a late capture knows it is not wanted.
    @ObservationIgnored private var captureGeneration = 0
    /// Discard was confirmed: what was heard is still written first, so Undo brings all of it back.
    @ObservationIgnored private var discardWhenStopped = false
    @ObservationIgnored private var isAwaitingSave = false
    @ObservationIgnored private var pendingEndedAt: Date?
    @ObservationIgnored private var callApp: String?
    @ObservationIgnored private var pausedSince: ContinuousClock.Instant?
    @ObservationIgnored private var pausedTotal: Duration = .zero
    /// When Stop was asked for, on both clocks: the Mac may sleep before the meeting is written out.
    @ObservationIgnored private var stopRequest: (date: Date, clock: ContinuousClock.Instant)?
    @ObservationIgnored private var microphoneCheckStartMs = 0
    @ObservationIgnored private var didHearMicrophone = false
    @ObservationIgnored private var didHearOthers = false
    @ObservationIgnored private var isStopping = false
    @ObservationIgnored private var wasVoiceRecording = false
    @ObservationIgnored private var trackClock = MeetingTrackClock()
    /// False while the speech model loads: what is heard meanwhile waits in the transcriber.
    private var canReadSpeech = false
    @ObservationIgnored private var hasLoadedModel = false
    @ObservationIgnored private var failedNoteCreations = 0
    @ObservationIgnored private var noteCreation: Task<Void, Never>?
    @ObservationIgnored private var unsavedSpeakers: Set<Int> = []
    @ObservationIgnored private var outputReachesTheRoom = true

    init(
        repository: NoteRepository,
        makeCapture: @escaping @Sendable () -> any MeetingAudioCapturing = { MeetingAudioCapture() },
        decoder: any MeetingTranscriptDecoding,
        defaults: UserDefaults = .standard,
        microphonePermissionProvider: @escaping @Sendable () -> MeetingMicrophonePermissionStatus = {
            MeetingAudioCapture.microphonePermissionStatus()
        },
        transcriberConfig: MeetingTranscriber.Config = .default,
        dictionaryLookupProvider: MeetingTranscriber.DictionaryLookupProvider? = nil,
        drainInterval: Duration = .milliseconds(100),
        tickInterval: Duration = .seconds(1),
        maxDurationSeconds: Int = MeetingUIConstants.maxDurationSeconds,
        usesNotchSurface: Bool = true,
        listensToMemoryPressure: Bool = true,
        nowProvider: @escaping @Sendable () -> Date = { Date() },
        clockProvider: @escaping @Sendable () -> ContinuousClock.Instant = { .now },
        sleepNotifications: NotificationCenter = NSWorkspace.shared.notificationCenter,
        openLimit: Duration = .seconds(30),
        stuckAfter: Duration = .seconds(90),
        onNotesMutated: (@MainActor () -> Void)? = nil,
        onShowTranscript: (@MainActor (_ takingFocus: Bool) -> Void)? = nil,
        onSyncNotch: (@MainActor (MeetingSession) -> Void)? = nil
    ) {
        self.repository = repository
        self.makeCapture = makeCapture
        self.decoder = decoder
        self.consentDefaults = defaults
        self.microphonePermissionProvider = microphonePermissionProvider
        self.transcriberConfig = transcriberConfig
        self.dictionaryLookupProvider = dictionaryLookupProvider
        self.drainInterval = drainInterval
        self.tickInterval = tickInterval
        self.maxDurationSeconds = max(1, maxDurationSeconds)
        self.usesNotchSurface = usesNotchSurface
        self.listensToMemoryPressure = listensToMemoryPressure
        self.nowProvider = nowProvider
        self.clockProvider = clockProvider
        self.sleepNotifications = sleepNotifications
        self.openLimit = openLimit
        self.stuckAfter = stuckAfter
        self.onShowTranscript = onShowTranscript
        self.onNotesMutated = onNotesMutated
        self.onSyncNotch = onSyncNotch
        refreshPermissions()
    }

    // MARK: - MeetingSessionControlling

    func requestStart() {
        requestStart(callApp: nil)
    }

    /// `callApp` names the call this meeting is for, when one was detected.
    func requestStart(callApp: String?) {
        guard !state.isActive, startTask == nil, stopTask == nil else { return }
        // Starting over would drop the words still only in memory: save those first.
        if isAwaitingSave {
            Task { @MainActor [weak self] in _ = await self?.retrySaving() }
            return
        }
        self.callApp = callApp
        if !MeetingConsentStore.hasAccepted(in: consentDefaults) {
            refreshPermissions()
            state = .firstRunConsent
            return
        }
        beginSession()
    }

    func confirmFirstRunConsent() {
        guard state == .firstRunConsent else { return }
        MeetingConsentStore.markAccepted(in: consentDefaults)
        beginSession()
    }

    func cancelFirstRunConsent() {
        guard state == .firstRunConsent else { return }
        state = .idle
    }

    func refreshPermissions() {
        let micState: MeetingPermissionState = switch microphonePermissionProvider() {
        case .authorized: .granted
        case .notDetermined: .needsPrompt
        case .denied, .restricted: .denied
        }
        let systemState: MeetingPermissionState = isSystemAudioDenied ? .denied : .needsPrompt
        permissionStatus = MeetingPermissionStatus(microphone: micState, systemAudio: systemState)
    }

    /// Closes the microphone and the system-audio tap at once. The meeting stays `.recording`.
    func pause() {
        guard state == .recording, !isPaused, activeSessionToken != nil else { return }
        isPaused = true
        captureGeneration += 1
        if pausedSince == nil { pausedSince = clockProvider() }
        sourceWarning = nil
        isMicrophoneSilent = false
        drainTask?.cancel()
        drainTask = nil
        let capture = activeCapture
        activeCapture = nil
        capture?.stop()
        levels = .silent
        liveLines = []
        if let capture, let transcriber = activeTranscriber {
            let nowMs = currentElapsedMs()
            let previous = drainChain
            let cut = Task { @MainActor [weak self] in
                await previous?.value
                await self?.drainCycle(capture: capture, transcriber: transcriber)
                await transcriber.interrupt(nowMs: nowMs)
            }
            drainChain = cut
            Task { @MainActor [weak self] in
                await cut.value
                await self?.waitForProcessing()
                self?.processInBackground()
            }
        }
        syncNotchSurface()
    }

    func resume() {
        guard state == .recording, isPaused, let token = activeSessionToken else { return }
        isPaused = false
        sourceWarning = nil
        captureGeneration += 1
        let generation = captureGeneration
        let previous = resumeTask
        resumeTask = Task { @MainActor [weak self] in
            await previous?.value
            await self?.reopenCapture(token: token, generation: generation)
        }
        syncNotchSurface()
    }

    func setOwnNotes(_ text: String) {
        writtenNotes.edit(to: text, atMs: state == .recording ? Int64(currentElapsedMs()) : nil)
        notesDebounce?.cancel()
        notesDebounce = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .milliseconds(400)) } catch { return }
            await self?.saveOwnNotes()
        }
    }

    /// Saves what was typed without waiting for the pause in typing.
    func flushOwnNotes() async {
        notesDebounce?.cancel()
        notesDebounce = nil
        await saveOwnNotes()
    }

    /// Notes typed for a meeting that never got as far as a note become a thought when Rasc quits.
    /// `cannotWait`: the Mac is shutting down, so also while the speech model is still loading.
    /// False when they could not be saved.
    func keepNotesWithoutAMeeting(cannotWait: Bool = false) async -> Bool {
        if activeNoteID != nil {
            await flushOwnNotes()
            return !notesNotSaved
        }
        guard activeNoteID == nil, cannotWait || !state.isActive,
              !ownNotes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return true }
        guard (try? await repository.createScratch(content: ownNotes)) != nil else { return false }
        ownNotes = ""
        onNotesMutated?()
        return true
    }

    func nameSpeaker(_ speaker: Int, as name: String) {
        speakers.names[speaker] = MeetingSpeakers.normalizedName(name)
        guard let noteID = activeNoteID else { return }
        Task { @MainActor [weak self] in await self?.saveSpeakerName(speaker, as: name, noteID: noteID) }
    }

    /// Stops listening now and discards the meeting. `lastDiscardReceipt` brings it back.
    func discard() {
        if state == .firstRunConsent {
            cancelFirstRunConsent()
            return
        }
        if state == .recording || state == .finishing || (state == .preparing && stopTask != nil) {
            discardWhenStopped = true
            if stopTask == nil { stop() }
            return
        }
        guard stopTask == nil, state.isActive || isAwaitingSave else { return }
        activeSessionToken = nil
        captureGeneration += 1
        cancelLoops()
        let capture = activeCapture
        let transcriber = activeTranscriber
        activeCapture = nil
        activeTranscriber = nil
        capture?.stop()
        removeSleepObserver()
        levels = .silent
        liveLines = []
        remainingWarningMinutes = nil
        isPaused = false
        isAwaitingSave = false
        state = .idle
        hideNotchSurface()
        // A start that is late sees that it is not wanted, and closes what it opened.
        startTask = nil

        isStopping = true
        stopTask = Task { @MainActor [weak self] () -> MeetingPostCallInfo? in
            guard let self else { return nil }
            defer {
                self.stopTask = nil
                self.isStopping = false
            }
            if let noteID = self.activeNoteID {
                // Saved first, so that bringing it back brings everything.
                await self.saveUnsaved()
                await self.flushOwnNotes()
                await self.discardNote(noteID, endedAt: self.endedAt(stoppedAt: self.nowProvider()))
            }
            self.notesDebounce?.cancel()
            self.activeNoteID = nil
            self.activeStartedAt = nil
            self.activeStartClock = nil
            self.transcriptLines = []
            self.unsavedLineIDs = []
            self.notesNotSaved = false
            self.ownNotes = ""
            await self.waitForProcessing()
            await transcriber?.handleSystemSleep()
            self.onNotesMutated?()
            return nil
        }
    }

    /// Tries again to save what Stop could not. True when nothing is left only in memory.
    @discardableResult
    func retrySaving() async -> Bool {
        await saveUnsaved()
        await saveOwnNotes()
        if let noteID = activeNoteID, let endedAt = pendingEndedAt,
           (try? await repository.finalizeMeeting(noteID: noteID, endedAt: endedAt)) != nil {
            pendingEndedAt = nil
        }
        guard !hasUnsavedLines else { return false }
        if isAwaitingSave {
            isAwaitingSave = false
            state = .saved
            onNotesMutated?()
        }
        return true
    }

    func stop() {
        stop(reason: .stopped)
    }

    func stop(reason: MeetingEndReason) {
        if state.isActive { noteStopRequest(reason) }
        Task { @MainActor [weak self] in
            _ = await self?.stopAndWait()
        }
    }

    private func noteStopRequest(_ reason: MeetingEndReason) {
        guard stopRequest == nil else { return }
        endReason = reason
        stopRequest = (nowProvider(), clockProvider())
    }

    // MARK: - Awaitable Helpers (Tests, Termination & Post-Call)

    /// Starts the session immediately (when consent is already accepted) and waits until it
    /// enters `.recording` or fails/stops.
    @discardableResult
    func startAndWait() async -> Bool {
        requestStart()
        if let startTask {
            await startTask.value
        }
        return state == .recording
    }

    /// Stops any active or starting meeting, flushes remaining audio & transcript segments to
    /// SQLite, finalizes the meeting duration, releases the ASR model, and hides the notch.
    @discardableResult
    func stopAndWait() async -> MeetingPostCallInfo? {
        if let existing = stopTask {
            return await existing.value
        }
        guard state.isActive || startTask != nil || activeCapture != nil || activeTranscriber != nil else {
            return nil
        }

        noteStopRequest(.stopped)
        let task = Task { @MainActor [weak self] () -> MeetingPostCallInfo? in
            guard let self else { return nil }
            defer {
                self.stopTask = nil
                self.isStopping = false
            }
            return await self.performStop()
        }
        isStopping = true
        stopTask = task
        return await task.value
    }

    /// Loads `MeetingPostCallInfo` for an existing saved `.meeting` Thought from SQLite.
    /// Returns `nil` for non-meeting notes or missing/deleted rows.
    func loadPostCallInfo(for noteID: UUID) async -> MeetingPostCallInfo? {
        guard let record = try? await repository.fetchMeeting(noteID: noteID) else {
            return nil
        }
        let segments = (try? await repository.fetchMeetingSegments(noteID: noteID)) ?? []
        let durationSeconds: Int
        if let duration = record.duration {
            durationSeconds = max(0, Int(duration.rounded()))
        } else if activeNoteID == noteID, state.isActive {
            durationSeconds = elapsedSeconds
        } else {
            durationSeconds = 0
        }
        return MeetingPostCallInfo(
            noteID: noteID,
            durationSeconds: durationSeconds,
            transcriptLines: Self.uiLines(from: segments)
        )
    }

    /// Triggers one drain + transcription pass immediately (useful for deterministic tests).
    func drainAndProcessNow() async {
        guard let capture = activeCapture, let transcriber = activeTranscriber else { return }
        await serializedDrainCycle(capture: capture, transcriber: transcriber)
        await waitForProcessing()
        processInBackground()
        await waitForProcessing()
    }

    private func drainAndProcess() async {
        guard let capture = activeCapture, let transcriber = activeTranscriber else { return }
        await serializedDrainCycle(capture: capture, transcriber: transcriber)
        processInBackground()
    }

    private func serializedDrainCycle(
        capture: any MeetingAudioCapturing,
        transcriber: MeetingTranscriber
    ) async {
        let previous = drainChain
        let next = Task { @MainActor [weak self] in
            await previous?.value
            await self?.drainCycle(capture: capture, transcriber: transcriber)
        }
        drainChain = next
        await next.value
    }

    // MARK: - Start / Stop Implementation

    private func beginSession() {
        let token = UUID()
        activeSessionToken = token
        // Notes typed for a meeting that never got as far as a note carry over to this one.
        // Their times do not: they belong to what was being said then.
        writtenNotes = MeetingNotes(text: activeNoteID == nil ? writtenNotes.text : "")
        elapsedSeconds = 0
        levels = .silent
        transcriptLines = []
        liveLines = []
        segmentIDs = [:]
        unsavedLineIDs = []
        isSystemAudioDenied = false
        remainingWarningMinutes = nil
        activeNoteID = nil
        systemRateChangeCount = 0
        deviceChangeCount = 0
        warningEventCount = 0
        sourceWarning = nil
        isNotTranscribing = false
        isBehind = false
        didLoseAudio = false
        isWithoutNote = false
        failedNoteCreations = 0
        unheardSource = nil
        notesNotSaved = false
        savedNotes = ""
        speakers = .init()
        unsavedSpeakers = []
        isPaused = false
        pausedSince = nil
        pausedTotal = .zero
        stopRequest = nil
        pendingEndedAt = nil
        endReason = nil
        endedWithFailedTranscription = false
        lastDiscardReceipt = nil
        discardWhenStopped = false
        restartMicrophoneCheck(atMs: 0)
        wasVoiceRecording = false
        trackClock = MeetingTrackClock()
        canReadSpeech = false
        hasLoadedModel = false
        outputReachesTheRoom = true
        observeSleep()
        refreshPermissions()
        state = .preparing
        syncNotchSurface()

        startToken = token
        startTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { if self.startToken == token { self.startTask = nil } }
            await self.performStart(token: token)
        }
    }

    /// A line gets a better reading once what follows it was heard. Both the screen and the saved
    /// transcript take it; a save that fails is tried again.
    private func revise(_ emission: MeetingTranscriptEmission, text: String, noteID: UUID, token: UUID) async {
        let speaker: MeetingUISpeaker = emission.track == .you ? .you : .others
        guard activeSessionToken == token,
              let line = transcriptLines.first(where: {
                  $0.speaker == speaker && $0.startMilliseconds == emission.startMs
              })
        else { return }
        var failed = false
        do {
            // A line still waiting to be saved is saved with its new words.
            if let segmentID = segmentIDs[line.id] {
                guard try await repository.reviseMeetingSegment(id: segmentID, noteID: noteID, text: text) else { return }
            }
        } catch {
            Self.logger.error("meeting segment revision failed")
            failed = true
        }
        guard activeSessionToken == token,
              let index = transcriptLines.firstIndex(where: { $0.id == line.id })
        else { return }
        transcriptLines[index] = MeetingUITranscriptLine(
            id: line.id, speaker: line.speaker,
            startMilliseconds: line.startMilliseconds, endMilliseconds: line.endMilliseconds, text: text
        )
        if failed, !unsavedLineIDs.contains(line.id) { unsavedLineIDs.append(line.id) }
        if !failed, segmentIDs[line.id] != nil { unsavedLineIDs.removeAll { $0 == line.id } }
        syncNotchSurface()
    }

    /// Lines the database refused stay on screen and are offered to it again, one writer at a time.
    private func saveUnsaved() async {
        let previous = saveChain
        let next = Task { @MainActor [weak self] in
            await previous?.value
            await self?.writeUnsavedLines()
        }
        saveChain = next
        await next.value
    }

    private func writeUnsavedLines() async {
        guard let noteID = activeNoteID else { return }
        for id in unsavedLineIDs {
            guard let line = transcriptLines.first(where: { $0.id == id }) else { continue }
            do {
                if let segmentID = segmentIDs[id] {
                    _ = try await repository.reviseMeetingSegment(id: segmentID, noteID: noteID, text: line.text)
                } else {
                    segmentIDs[id] = try await repository.appendMeetingSegment(
                        noteID: noteID,
                        track: line.speaker == .you ? .you : .others,
                        startMs: Int64(max(0, line.startMilliseconds)),
                        endMs: Int64(max(line.startMilliseconds, line.endMilliseconds)),
                        text: line.text
                    ).id
                }
            } catch NoteRepository.PersistenceError.staleContent {
                // Discarded elsewhere: there is nowhere left to put them.
                unsavedLineIDs = []
                return
            } catch {
                return
            }
            // A better reading may have arrived while this one was written.
            if transcriptLines.first(where: { $0.id == id })?.text == line.text {
                unsavedLineIDs.removeAll { $0 == id }
            }
        }
    }

    private func saveOwnNotes() async {
        guard let noteID = activeNoteID, ownNotes != savedNotes else { return }
        let notes = writtenNotes
        do {
            _ = try await repository.setMeetingNotes(notes, noteID: noteID)
            guard activeNoteID == noteID else { return }
            savedNotes = notes.text
            notesNotSaved = false
        } catch {
            Self.logger.error("meeting notes save failed")
            if activeNoteID == noteID { notesNotSaved = true }
        }
    }

    private func saveSpeakerName(_ speaker: Int, as name: String, noteID: UUID) async {
        do {
            _ = try await repository.nameMeetingSpeaker(speaker, as: name, noteID: noteID)
            unsavedSpeakers.remove(speaker)
        } catch {
            Self.logger.error("meeting speaker name save failed")
            unsavedSpeakers.insert(speaker)
        }
    }

    private func saveUnsavedSpeakers() async {
        guard let noteID = activeNoteID else { return }
        for speaker in unsavedSpeakers {
            await saveSpeakerName(speaker, as: speakers.names[speaker] ?? "", noteID: noteID)
        }
    }

    /// Makes the meeting's place in the database, with the notes typed so far. One at a time.
    private func createNote(token: UUID) async {
        if let noteCreation { return await noteCreation.value }
        guard activeSessionToken == token, activeNoteID == nil, let startedAt = activeStartedAt else { return }
        let creation = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let (note, _) = try await self.repository.createMeetingNote(startedAt: startedAt, initialText: "", callApp: self.callApp)
                self.activeNoteID = note.id
                self.isWithoutNote = false
                await self.saveOwnNotes()
                for (speaker, name) in self.speakers.names {
                    await self.saveSpeakerName(speaker, as: name, noteID: note.id)
                }
                self.onNotesMutated?()
            } catch {
                Self.logger.error("meeting note create failed")
                self.failedNoteCreations += 1
                self.isWithoutNote = true
            }
            self.syncNotchSurface()
        }
        noteCreation = creation
        await creation.value
        noteCreation = nil
    }

    private func readSpeechWhenReady() {
        guard hasLoadedModel, activeNoteID != nil, !canReadSpeech else { return }
        canReadSpeech = true
        processInBackground()
    }

    /// Nothing can be kept, so nothing is read: this lets go of the model and the sound.
    private func giveUpWithoutNote() async {
        await activeTranscriber?.handleSystemSleep()
        failStart(message: String(localized: "Couldn't save a new transcript on this Mac."))
    }

    /// The speech model never loaded, so the meeting has no words. What was typed goes to the next try.
    private func leaveNoteWithoutWords() async {
        guard let noteID = activeNoteID else { return }
        activeNoteID = nil
        savedNotes = ""
        notesNotSaved = false
        _ = try? await repository.finalizeMeeting(noteID: noteID, endedAt: nowProvider())
        _ = try? await repository.delete(id: noteID)
        onNotesMutated?()
    }

    private func performStart(token: UUID) async {
        let repo = repository
        let onEmission: @Sendable (MeetingTranscriptEmission) async -> Void = { [weak self] emission in
            guard !emission.droppedByEcho else { return }
            let trimmed = emission.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return }
            guard let self else { return }

            let noteID = await MainActor.run { [weak self] () -> UUID? in
                guard let self, self.activeSessionToken == token else { return nil }
                return self.activeNoteID
            }
            guard let noteID else { return }

            if emission.isRevision {
                await self.revise(emission, text: trimmed, noteID: noteID, token: token)
                return
            }

            await self.saveUnsaved()
            var segment: MeetingSegment?
            do {
                segment = try await repo.appendMeetingSegment(
                    noteID: noteID,
                    track: emission.track.meetingTrack,
                    startMs: Int64(max(0, emission.startMs)),
                    endMs: Int64(max(emission.startMs, emission.endMs)),
                    text: trimmed
                )
            } catch NoteRepository.PersistenceError.staleContent {
                // The active note was discarded: stop listening.
                await self.stopIfCurrent(token)
                return
            } catch {
                Self.logger.error("meeting segment persist failed")
            }

            let line = MeetingUITranscriptLine(
                id: UUID(),
                speaker: emission.track == .you ? .you : .others,
                startMilliseconds: emission.startMs,
                endMilliseconds: emission.endMs,
                text: trimmed
            )
            await MainActor.run { [weak self] in
                guard let self, self.activeSessionToken == token else { return }
                self.transcriptLines.append(line)
                self.liveLines.removeAll { $0.speaker == line.speaker && $0.startMilliseconds <= line.startMilliseconds }
                if let segment { self.segmentIDs[line.id] = segment.id } else { self.unsavedLineIDs.append(line.id) }
                self.transcriptLines.sort {
                    if $0.startMilliseconds != $1.startMilliseconds {
                        return $0.startMilliseconds < $1.startMilliseconds
                    }
                    return $0.endMilliseconds < $1.endMilliseconds
                }
                self.syncNotchSurface()
            }
        }

        let transcriber: MeetingTranscriber
        if let dictionaryLookupProvider {
            transcriber = MeetingTranscriber(
                decoder: decoder,
                config: transcriberConfig,
                onEmission: onEmission,
                dictionaryLookupProvider: dictionaryLookupProvider
            )
        } else {
            transcriber = MeetingTranscriber(
                decoder: decoder,
                config: transcriberConfig,
                onEmission: onEmission
            )
        }

        if let customWords = try? await repository.voiceCustomWords(), !customWords.isEmpty {
            await transcriber.setCustomWords(customWords)
        }

        guard activeSessionToken == token, !isStopping else {
            return
        }

        captureGeneration += 1
        let capture = makeWiredCapture(token: token, generation: captureGeneration)
        do {
            try await open(capture)
        } catch {
            guard activeSessionToken == token, !isStopping else { return }
            Self.logger.error("meeting audio capture start failed")
            refreshPermissions()
            failStart(message: error.localizedDescription)
            return
        }
        guard activeSessionToken == token, !isStopping else {
            capture.stop()
            return
        }

        // From here on every word is heard. The model can take seconds to load, so it loads meanwhile.
        let startedAt = nowProvider()
        activeCapture = capture
        activeTranscriber = transcriber
        activeStartedAt = startedAt
        activeStartClock = clockProvider()
        state = .recording
        Self.logger.info("meeting session started")
        syncNotchSurface()
        startLoops(token: token)

        // Its place in the database comes before the model, so that a crash meanwhile leaves the notes.
        await createNote(token: token)

        // Stopping or discarding does not cut the load short: what was heard until then is still read.
        do {
            try await loadModel(for: transcriber)
        } catch {
            guard activeSessionToken == token else { return }
            Self.logger.error("meeting ASR start failed")
            await leaveNoteWithoutWords()
            failStart(message: Self.friendlyModelError(error))
            return
        }
        guard activeSessionToken == token else {
            await transcriber.handleSystemSleep()
            return
        }
        hasLoadedModel = true
        readSpeechWhenReady()

        if listensToMemoryPressure, !isStopping {
            installMemoryPressureObserver(for: transcriber, token: token)
        }
    }

    /// A load that fails for no known reason is tried once more, since people are already talking.
    private func loadModel(for transcriber: MeetingTranscriber) async throws {
        do {
            try await transcriber.load()
        } catch where !(error is VoiceModel.PreparationError) {
            Self.logger.warning("meeting ASR load failed; trying again")
            try await transcriber.load()
        }
    }

    private func performStop() async -> MeetingPostCallInfo? {
        cancelLoops()
        removeSleepObserver()

        unheardSource = if isSystemAudioDenied || sourceWarning == .systemAudioLost {
            .others
        } else if isMicrophoneSilent || sourceWarning == .microphoneLost {
            .you
        } else {
            nil
        }

        // The microphone closes now, also when the model is still loading. What it heard stays in `capture`.
        activeCapture?.stop()
        if activeCapture != nil || isPaused, startTask != nil {
            state = .finishing
            levels = .silent
            syncNotchSurface()
        }

        // Also tells a microphone still opening that it is not wanted. Nobody waits for it: it may never open.
        captureGeneration += 1
        var isRead = true
        if state == .preparing {
            startTask = nil
        } else if let startTask {
            isRead = await finishes(reading: activeTranscriber) { await startTask.value }
        }

        if activeNoteID == nil, activeTranscriber != nil, let token = activeSessionToken {
            await createNote(token: token)
            // That may have been a try already under way, refused before the database came back.
            if activeNoteID == nil { await createNote(token: token) }
            if activeNoteID == nil {
                await giveUpWithoutNote()
                if discardWhenStopped {
                    ownNotes = ""
                    state = .idle
                }
                return nil
            }
        }

        if !isRead { giveUpReading(activeTranscriber) }
        var token = activeSessionToken
        let capture = activeCapture
        let transcriber = activeTranscriber
        let noteID = activeNoteID
        let startedAt = activeStartedAt

        guard capture != nil || transcriber != nil || noteID != nil else {
            hideNotchSurface()
            levels = .silent
            remainingWarningMinutes = nil
            activeSessionToken = nil
            isPaused = false
            if discardWhenStopped { ownNotes = "" }
            if state.isActive || discardWhenStopped {
                state = .idle
            }
            return nil
        }

        if let activeStartClock { elapsedSeconds = recordedSeconds(since: activeStartClock) }
        let endedAt = endedAt(stoppedAt: stopRequest?.date ?? nowProvider())
        let nowMs = currentElapsedMs()
        state = .finishing
        isPaused = false
        levels = .silent
        syncNotchSurface()

        if isRead {
            isRead = await finishes(reading: transcriber) { [weak self] in
                await self?.drainChain?.value
                // Push the last audio into the transcriber before flushing.
                if let capture, let transcriber {
                    await self?.serializedDrainCycle(capture: capture, transcriber: transcriber)
                }
                await self?.waitForProcessing()
                guard !Task.isCancelled else { return }
                // Flush trailing speech, persist every remaining segment, and release the ASR model.
                _ = await transcriber?.stop(nowMs: nowMs)
            }
            if !isRead {
                giveUpReading(transcriber)
                token = nil
            } else if let transcriber {
                endedWithFailedTranscription = await transcriber.metrics.failedSegments > 0
            }
        }

        if activeSessionToken == token { liveLines = [] }

        await saveUnsaved()
        await flushOwnNotes()
        await saveUnsavedSpeakers()

        // A note discarded mid-meeting, or one with nothing in it, has no post-call.
        if let noteID, await discardIfAsked(noteID, endedAt: endedAt) {
            leaveDiscarded(token: token)
            return nil
        }
        if let noteID, await discardIfEmpty(noteID: noteID) {
            // Undo can still bring it back, so it needs its end time.
            _ = try? await repository.finalizeMeeting(noteID: noteID, endedAt: endedAt)
            leaveDiscarded(token: token)
            return nil
        }

        // Finalize duration in SQLite and build post-call metadata from persisted segments.
        var finalizedDuration = elapsedSeconds
        if let noteID {
            if let finalized = try? await repository.finalizeMeeting(noteID: noteID, endedAt: endedAt),
               let duration = finalized.duration {
                finalizedDuration = max(0, Int(duration.rounded()))
            } else {
                pendingEndedAt = endedAt
                if let startedAt { finalizedDuration = max(0, Int(endedAt.timeIntervalSince(startedAt).rounded())) }
            }
        }

        // The database's list replaces the one on screen only when it has all of it.
        var finalLines = transcriptLines
        if !hasUnsavedLines, let noteID,
           let persisted = try? await repository.fetchMeetingSegments(noteID: noteID), persisted.count >= finalLines.count {
            finalLines = Self.uiLines(from: persisted)
        }

        // Discard may have been confirmed while the end was being written.
        if let noteID, await discardIfAsked(noteID, endedAt: endedAt) {
            leaveDiscarded(token: token)
            return nil
        }

        let postCall = MeetingPostCallInfo(
            noteID: noteID,
            durationSeconds: finalizedDuration,
            transcriptLines: finalLines
        )

        if activeSessionToken == token {
            // Unsaved lines keep their identities: saving them again goes by those.
            if !hasUnsavedLines { transcriptLines = finalLines }
            activeCapture = nil
            activeTranscriber = nil
            activeStartedAt = nil
            activeStartClock = nil
            activeSessionToken = nil
            levels = .silent
            remainingWarningMinutes = nil
            isAwaitingSave = hasUnsavedLines
            state = isAwaitingSave ? .failed(MeetingCopy.transcriptNotSaved) : .saved
        }

        hideNotchSurface()
        onNotesMutated?()
        Self.logger.info(
            "meeting session saved durationSec=\(finalizedDuration, privacy: .public) segments=\(finalLines.count, privacy: .public) rateChanges=\(self.systemRateChangeCount, privacy: .public) deviceChanges=\(self.deviceChangeCount, privacy: .public) warnings=\(self.warningEventCount, privacy: .public)"
        )
        return postCall
    }

    /// False when nobody asked, or when the database refused: the meeting then stays.
    private func discardIfAsked(_ noteID: UUID, endedAt: Date) async -> Bool {
        guard discardWhenStopped else { return false }
        await discardNote(noteID, endedAt: endedAt)
        return lastDiscardReceipt != nil
    }

    private func leaveDiscarded(token: UUID?) {
        if activeSessionToken == token {
            transcriptLines = []
            unsavedLineIDs = []
            notesNotSaved = false
            ownNotes = ""
            activeNoteID = nil
            activeCapture = nil
            activeTranscriber = nil
            activeStartedAt = nil
            activeStartClock = nil
            activeSessionToken = nil
            levels = .silent
            remainingWarningMinutes = nil
            state = .idle
        }
        hideNotchSurface()
        onNotesMutated?()
    }

    func dismissFailure() {
        if case .failed = state { state = .idle }
    }

    private func stopIfCurrent(_ token: UUID) {
        guard activeSessionToken == token else { return }
        stop()
    }

    /// Whether the meeting note is gone, either already discarded or discarded here because it
    /// never received text or speech. Any doubt keeps it.
    private func discardIfEmpty(noteID: UUID) async -> Bool {
        do {
            guard try await repository.fetch(id: noteID) != nil else { return true }
            guard unsavedLineIDs.isEmpty, !notesNotSaved, !endedWithFailedTranscription else { return false }
            guard let note = try await repository.fetch(id: noteID) else { return true }
            guard note.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  !note.hasImages,
                  note.keptAt == nil,
                  try await repository.fetchMeeting(noteID: noteID)?.notes
                      .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true,
                  try await repository.fetchMeetingSegments(noteID: noteID).isEmpty
            else { return false }
            return try await repository.delete(id: noteID) != nil
        } catch {
            Self.logger.error("meeting empty note check failed")
            return false
        }
    }

    private func discardNote(_ noteID: UUID, endedAt: Date) async {
        _ = try? await repository.finalizeMeeting(noteID: noteID, endedAt: endedAt)
        do {
            lastDiscardReceipt = try await repository.delete(id: noteID)
        } catch {
            Self.logger.error("meeting discard failed")
        }
    }

    /// Catches a discard from any surface while nothing is being said.
    private func stopIfActiveNoteWasDiscarded(token: UUID) async {
        guard let noteID = activeNoteID else { return }
        do {
            guard try await repository.fetch(id: noteID) == nil else { return }
        } catch {
            return
        }
        stopIfCurrent(token)
    }

    private func failStart(message: String) {
        cancelLoops()
        activeCapture?.stop()
        isPaused = false
        removeSleepObserver()
        activeSessionToken = nil
        activeCapture = nil
        activeTranscriber = nil
        activeStartedAt = nil
        activeStartClock = nil
        levels = .silent
        remainingWarningMinutes = nil
        hideNotchSurface()
        state = .failed(message)
    }

    // MARK: - Loops, Events & Resource Guards

    private func startLoops(token: UUID) {
        startDrainLoop(token: token)
        elapsedTask?.cancel()
        elapsedTask = Task { @MainActor [weak self] in
            var ticks = 0
            while let self, !Task.isCancelled, self.activeSessionToken == token, self.state == .recording {
                do {
                    try await Task.sleep(for: self.tickInterval)
                } catch {
                    return
                }
                guard !Task.isCancelled, self.activeSessionToken == token, self.state == .recording else {
                    return
                }
                self.updateElapsed()
                ticks += 1
                if self.activeNoteID == nil, self.isWithoutNote, ticks % Self.ticksBetweenSaveRetries == 0 {
                    await self.createNote(token: token)
                    if self.failedNoteCreations >= Self.noteCreationTries, self.activeSessionToken == token, !self.isStopping {
                        await self.giveUpWithoutNote()
                        return
                    }
                    self.readSpeechWhenReady()
                }
                if !self.unsavedSpeakers.isEmpty, ticks % Self.ticksBetweenSaveRetries == 0 {
                    await self.saveUnsavedSpeakers()
                }
                if self.hasUnsavedLines, ticks % Self.ticksBetweenSaveRetries == 0 {
                    await self.saveUnsaved()
                    await self.saveOwnNotes()
                    self.syncNotchSurface()
                }
                await self.stopIfActiveNoteWasDiscarded(token: token)
            }
        }
    }

    private func startDrainLoop(token: UUID) {
        drainTask?.cancel()
        drainTask = Task { @MainActor [weak self] in
            while let self, !Task.isCancelled, self.activeSessionToken == token, self.state == .recording {
                await self.drainAndProcess()
                do {
                    try await Task.sleep(for: self.drainInterval)
                } catch {
                    return
                }
            }
        }
    }

    private func cancelLoops() {
        drainTask?.cancel()
        drainTask = nil
        elapsedTask?.cancel()
        elapsedTask = nil
        cancelMemoryPressureObserver()
    }

    private func makeWiredCapture(token: UUID, generation: Int) -> any MeetingAudioCapturing {
        let capture = makeCapture()
        capture.onEvent = { [weak self] event in
            Task { @MainActor [weak self] in
                self?.handleCaptureEvent(event, sessionToken: token, generation: generation)
            }
        }
        return capture
    }

    private enum Opening { case waiting, opened, abandoned }

    /// macOS can hold an audio call for ever, so this never waits without a limit. One that opens after
    /// that is closed at once.
    private func open(_ capture: any MeetingAudioCapturing) async throws {
        // The first time, macOS asks for the microphone, and people take their time to answer.
        let limit = microphonePermissionProvider() == .notDetermined ? max(openLimit, .seconds(600)) : openLimit
        let opening = OSAllocatedUnfairLock(initialState: Opening.waiting)
        let result = await BoundedWait.run(limit) { () -> Result<Void, any Error> in
            do { try await capture.start(aecEnabled: true) } catch { return .failure(error) }
            let isLate = opening.withLock { state in
                if state == .abandoned { return true }
                state = .opened
                return false
            }
            if isLate { capture.stop() }
            return .success(())
        }
        if let result { return try result.get() }
        Self.logger.error("meeting audio capture never opened")
        let didOpen = opening.withLock { state in
            defer { state = .abandoned }
            return state == .opened
        }
        if didOpen { capture.stop() }
        throw MeetingAudioCaptureError.microphoneUnavailable("")
    }

    /// Waits for `work` however slow the Mac is, for as long as the speech model gives signs of life. False
    /// when it gave none for `stuckAfter`: `work` is then left to end by itself.
    private func finishes(
        reading transcriber: MeetingTranscriber?, _ work: @escaping @MainActor @Sendable () async -> Void
    ) async -> Bool {
        let task = Task { @MainActor in await work() }
        var seen = transcriber?.signsOfLife.withLock { $0 }
        // The first load after an update can take minutes on an older Mac, and says nothing until it ends.
        while await BoundedWait.run(seen == 0 ? stuckAfter * 4 : stuckAfter, { await task.value }) == nil {
            let now = transcriber?.signsOfLife.withLock { $0 }
            guard now != seen else {
                task.cancel()
                return false
            }
            seen = now
        }
        return true
    }

    /// The speech model stopped answering. The meeting ends with the words it has, and lets go of the rest.
    private func giveUpReading(_ transcriber: MeetingTranscriber?) {
        Self.logger.error("meeting ended with speech that was never read")
        endedWithFailedTranscription = true
        activeSessionToken = nil
        canReadSpeech = false
        startTask = nil
        drainChain = nil
        processingTask?.cancel()
        processingTask = nil
        if let transcriber { Task { await transcriber.handleSystemSleep() } }
    }

    private func reopenCapture(token: UUID, generation: Int) async {
        func isWanted() -> Bool { activeSessionToken == token && captureGeneration == generation && !isStopping }
        guard isWanted() else { return }
        let capture = makeWiredCapture(token: token, generation: generation)
        do {
            try await open(capture)
        } catch {
            capture.stop()
            guard isWanted() else { return }
            Self.logger.error("meeting audio capture resume failed")
            refreshPermissions()
            // Still paused, with the transcript as it was, so that resuming can be tried again.
            isPaused = true
            if case .systemTapFailed = error as? MeetingAudioCaptureError {
                sourceWarning = .systemAudioLost
            } else {
                sourceWarning = .microphoneLost
            }
            syncNotchSurface()
            return
        }
        // What was said before the pause goes in first.
        await drainChain?.value
        guard isWanted() else {
            capture.stop()
            return
        }
        trackClock = MeetingTrackClock()
        if let pausedSince { pausedTotal += pausedSince.duration(to: clockProvider()) }
        pausedSince = nil
        activeCapture = capture
        restartMicrophoneCheck(atMs: currentElapsedMs())
        await activeTranscriber?.microphoneChanged()
        guard isWanted() else { return }
        startDrainLoop(token: token)
        syncNotchSurface()
    }

    private func restartMicrophoneCheck(atMs: Int) {
        microphoneCheckStartMs = atMs
        didHearMicrophone = false
        didHearOthers = false
        isMicrophoneSilent = false
    }

    private func checkMicrophone(_ chunks: [MeetingAudioChunk], systemRMS: Float) {
        guard !didHearMicrophone else { return }
        if chunks.contains(where: { $0.track == .you && $0.samples.contains { abs($0) > Self.noSignal } }) {
            didHearMicrophone = true
            if isMicrophoneSilent {
                isMicrophoneSilent = false
                syncNotchSurface()
            }
            return
        }
        if systemRMS > 0.001 { didHearOthers = true }
        if didHearOthers, !isMicrophoneSilent,
           currentElapsedMs() - microphoneCheckStartMs >= Self.silentMicrophoneAfterMs {
            isMicrophoneSilent = true
            syncNotchSurface()
        }
    }

    private func drainCycle(
        capture: any MeetingAudioCapturing,
        transcriber: MeetingTranscriber
    ) async {
        let chunks = capture.drainChunks()
        let metrics = capture.metricsSnapshot()
        let newLevels = MeetingAudioLevels(
            you: Self.normalizedMeterLevel(fromRMS: metrics.micRMS),
            others: Self.normalizedMeterLevel(fromRMS: metrics.systemRMS)
        )
        if !isPaused, newLevels != levels {
            levels = newLevels
            syncNotchSurface()
        }

        if !didLoseAudio, metrics.micOverflows > 0 || metrics.systemOverflows > 0 {
            didLoseAudio = true
            Self.logger.error("meeting audio overwritten before it was read")
            syncNotchSurface()
        }

        // Real audio is the best proof there is.
        if metrics.systemRMS > 1e-5, isSystemAudioDenied { setSystemAudio(denied: false) }

        let nowMs = currentElapsedMs()
        // One extra cycle covers the tail Voice recorded before it stopped.
        let voiceRecording = isVoiceRecording()
        let mutesYou = voiceRecording || wasVoiceRecording
        wasVoiceRecording = voiceRecording
        checkMicrophone(chunks, systemRMS: metrics.systemRMS)
        if let reachesTheRoom = metrics.outputReachesTheRoom, reachesTheRoom != outputReachesTheRoom {
            outputReachesTheRoom = reachesTheRoom
            await transcriber.outputChanged(reachesTheRoom: outputReachesTheRoom)
        }
        trackClock.start(with: chunks)
        for chunk in chunks {
            let speaker: MeetingSpeaker = chunk.track == .you ? .you : .others
            // Audio buffered before the source was lost must not clear the warning.
            if chunk.startHostTimeNs > captureWarningRaisedAtNs,
               (chunk.track == .you && sourceWarning == .microphoneLost)
                || (chunk.track == .others && sourceWarning == .systemAudioLost) {
                sourceWarning = nil
            }
            var samples = speaker == .you && mutesYou
                ? [Float](repeating: 0, count: chunk.samples.count)
                : chunk.samples
            var missing = trackClock.correction(for: chunk)
            if missing < 0 { samples.removeFirst(-missing) }
            while missing > 0 {
                let block = min(missing, 16_000)
                await transcriber.pushAudio([Float](repeating: 0, count: block), track: speaker, enqueuedAtMs: nowMs)
                missing -= block
            }
            await transcriber.pushAudio(samples, track: speaker, enqueuedAtMs: nowMs)
        }
        await checkBacklog(transcriber)
    }

    /// Not while the model loads: everything waits then, and the window already says so.
    private func checkBacklog(_ transcriber: MeetingTranscriber) async {
        let waiting = await transcriber.waitingSeconds
        guard canReadSpeech, activeTranscriber === transcriber else { return }
        let behind = waiting > (isBehind ? Self.caughtUpUnderSeconds : Self.behindAfterSeconds)
        guard behind != isBehind else { return }
        isBehind = behind
        syncNotchSurface()
    }

    /// Decoding can wait behind Dictate or a model being loaded; listening never waits for it, or the
    /// sound of those seconds would be lost.
    private func processInBackground() {
        guard canReadSpeech, processingTask == nil, let transcriber = activeTranscriber else { return }
        processingTask = Task { @MainActor [weak self] in
            guard let self else { return }
            _ = await transcriber.processReady(nowMs: self.currentElapsedMs())
            // The meeting ended without waiting for this.
            guard !Task.isCancelled else { return }
            // While paused nothing else looks.
            await self.checkBacklog(transcriber)
            let failing = await transcriber.consecutiveFailures >= Self.failuresBeforeWarning
            if self.activeTranscriber === transcriber, failing != self.isNotTranscribing {
                self.isNotTranscribing = failing
                self.syncNotchSurface()
            }
            if self.readsAhead { await transcriber.previewSpeech() }
            let speech = await transcriber.speechInProgress
            guard !Task.isCancelled else { return }
            self.show(speech)
            self.processingTask = nil
        }
    }

    private var readsAhead: Bool {
        let system = ProcessInfo.processInfo
        return state == .recording && !isPaused && isTranscriptVisible() && !isVoiceRecording()
            && !system.isLowPowerModeEnabled && system.thermalState.rawValue < ProcessInfo.ThermalState.serious.rawValue
    }

    private func show(_ speech: [MeetingTranscriptEmission]) {
        let lines = speech.map { emission in
            let speaker: MeetingUISpeaker = emission.track == .you ? .you : .others
            return MeetingUITranscriptLine(
                id: liveLines.first { $0.speaker == speaker && $0.startMilliseconds == emission.startMs }?.id ?? UUID(),
                speaker: speaker,
                startMilliseconds: emission.startMs, endMilliseconds: emission.endMs, text: emission.text
            )
        }
        if lines != liveLines { liveLines = lines }
    }

    private func waitForProcessing() async {
        while let processingTask { await processingTask.value }
    }

    /// Time actually recorded, read from the clock so it cannot drift from the transcript's timestamps.
    private func recordedDuration(since start: ContinuousClock.Instant) -> Duration {
        start.duration(to: pausedSince ?? stopRequest?.clock ?? clockProvider()) - pausedTotal
    }

    private func recordedSeconds(since start: ContinuousClock.Instant) -> Int {
        max(0, Int(recordedDuration(since: start).components.seconds))
    }

    /// The end a meeting is saved with, so that its length leaves out the pauses.
    private func endedAt(stoppedAt: Date) -> Date {
        var paused = pausedTotal
        if let pausedSince { paused += pausedSince.duration(to: stopRequest?.clock ?? clockProvider()) }
        return stoppedAt.addingTimeInterval(-Double(paused.components.seconds) - Double(paused.components.attoseconds) / 1e18)
    }

    private func updateElapsed() {
        guard let activeStartClock, !isPaused else { return }
        elapsedSeconds = recordedSeconds(since: activeStartClock)
        let remaining = maxDurationSeconds - elapsedSeconds
        let warningThresholdSeconds = MeetingUIConstants.remainingWarningThresholdMinutes * 60
        if remaining <= warningThresholdSeconds && remaining > 0 {
            remainingWarningMinutes = max(1, (remaining + 59) / 60)
        } else if remaining <= 0 {
            remainingWarningMinutes = nil
            stop(reason: .timeLimit)
            return
        }

        syncNotchSurface()
    }

    private func observeSleep() {
        removeSleepObserver()
        sleepObserver = sleepNotifications.addObserver(
            forName: MeetingAudioCapture.sleepNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.systemWillSleep() }
        }
    }

    private func removeSleepObserver() {
        if let sleepObserver { sleepNotifications.removeObserver(sleepObserver) }
        sleepObserver = nil
    }

    /// Sleep ends a meeting that is starting or listening. A paused one is already closed, so it waits.
    private func systemWillSleep() {
        guard state == .preparing || (state == .recording && !isPaused) else { return }
        Self.logger.info("meeting stopping for system sleep")
        stop(reason: .sleep)
    }

    private func setSystemAudio(denied: Bool) {
        isSystemAudioDenied = denied
        permissionStatus.systemAudio = denied ? .denied : .granted
        syncNotchSurface()
    }

    private func handleCaptureEvent(_ event: MeetingAudioCaptureEvent, sessionToken: UUID, generation: Int) {
        guard sessionToken == activeSessionToken else { return }
        // A capture that has been closed has nothing more to say.
        guard generation == captureGeneration else { return }
        switch event {
        case .systemAudioDenied:
            setSystemAudio(denied: true)
        case .systemAudioAllowed:
            setSystemAudio(denied: false)
        case .systemWillSleep:
            systemWillSleep()
        case .systemRateChanged:
            systemRateChangeCount += 1
        case let .deviceChanged(track):
            deviceChangeCount += 1
            if track == .you {
                // Another microphone may be the one that delivers nothing.
                restartMicrophoneCheck(atMs: currentElapsedMs())
                if let activeTranscriber { Task { await activeTranscriber.microphoneChanged() } }
            }
        case let .warning(code):
            warningEventCount += 1
            if code == "mic_restart_failed" {
                sourceWarning = .microphoneLost
                captureWarningRaisedAtNs = MeetingHostTimeClock.nowNs()
            } else if code == "system_tap_restart_failed" {
                sourceWarning = .systemAudioLost
                captureWarningRaisedAtNs = MeetingHostTimeClock.nowNs()
            }
        }
    }

    private func installMemoryPressureObserver(for transcriber: MeetingTranscriber, token: UUID) {
        cancelMemoryPressureObserver()
        let source = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
        source.setEventHandler { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.activeSessionToken == token else { return }
                Self.logger.warning("meeting handling memory pressure")
                await transcriber.handleMemoryPressure()
            }
        }
        source.resume()
        memoryPressureSource = source
    }

    private func cancelMemoryPressureObserver() {
        memoryPressureSource?.cancel()
        memoryPressureSource = nil
    }

    // MARK: - Notch Surface Sync

    private func syncNotchSurface() {
        if let onSyncNotch {
            onSyncNotch(self)
            return
        }
        guard usesNotchSurface else { return }
        guard state.showsNotchSurface else {
            NotchSurfaceController.shared.hide(owner: .meeting)
            return
        }

        if let waiting = Self.notchWaiting(for: state, onOpen: { [weak self] in self?.onShowTranscript?(true) }) {
            NotchSurfaceController.shared.update(displayState: waiting.0, actions: waiting.1, owner: .meeting)
            return
        }

        let lastLine = transcriptLines.last
        let warning = MeetingCopy.activeWarning(
            capture: captureWarning,
            isSystemAudioDenied: isSystemAudioDenied
        )
        NotchSurfaceController.shared.setMeetingHoverContext(
            lastSpeaker: lastLine.map { speakers.name(of: $0.speaker == .you ? .you : .others, speaker: nil) },
            lastLine: lastLine?.text,
            warningText: warning
        )
        var (display, actions) = NotchSurfacePresentation.meetingCompact(
            elapsed: TimeInterval(elapsedSeconds),
            youLevel: levels.you,
            othersLevel: levels.others,
            isMutedOrSilentWarning: warning != nil,
            onOpenNote: { [weak self] in
                self?.onShowTranscript?(true)
            },
            onStop: { [weak self] in
                self?.stop()
                self?.onShowTranscript?(false)
            }
        ).extract()
        if isPaused { actions.onSecondaryAction = { [weak self] in self?.resume() } }
        if warning != nil, captureWarning == nil {
            actions.onWarningAction = {
                if let url = MeetingUIConstants.systemAudioSettingsURL { NSWorkspace.shared.open(url) }
            }
        }
        NotchSurfaceController.shared.update(displayState: display, actions: actions, owner: .meeting)
    }

    /// Before the microphone opens and after it closes: nothing that looks live, and no Stop.
    static func notchWaiting(
        for state: MeetingUIState, onOpen: @escaping @MainActor () -> Void
    ) -> (NotchSurfaceDisplayState, NotchSurfaceActions)? {
        let display: NotchSurfaceDisplayState
        switch state {
        case .preparing: display = .preparing(statusLabel: MeetingCopy.preparingStatus)
        case .finishing: display = .transcribing(elapsedSeconds: 0, statusLabel: MeetingCopy.finishingStatus)
        default: return nil
        }
        return (display, NotchSurfaceActions(onTapBody: onOpen))
    }

    private func hideNotchSurface() {
        if let onSyncNotch {
            onSyncNotch(self)
            return
        }
        guard usesNotchSurface else { return }
        NotchSurfaceController.shared.hide(owner: .meeting)
    }

    // MARK: - Helpers

    private func currentElapsedMs() -> Int {
        guard let start = activeStartClock else {
            return elapsedSeconds * 1_000
        }
        let duration = recordedDuration(since: start)
        return max(0, Int(Double(duration.components.seconds) * 1_000.0 + Double(duration.components.attoseconds) / 1e15))
    }

    private static func uiLines(from segments: [MeetingSegment]) -> [MeetingUITranscriptLine] {
        segments.map { segment in
            MeetingUITranscriptLine(
                speaker: segment.track == .you ? .you : .others,
                startMilliseconds: Int(segment.startMs),
                endMilliseconds: Int(segment.endMs),
                text: segment.text
            )
        }
    }

    private static func normalizedMeterLevel(fromRMS rms: Float) -> Double {
        guard rms.isFinite, rms > 0 else { return 0 }
        // Gentle dB-like curve mapped into [0, 1] for quiet neutral level bars.
        let clamped = min(1.0, max(0.0, Double(rms) * 8.0))
        return sqrt(clamped)
    }

    private static func friendlyModelError(_ error: Error) -> String {
        switch error as? VoiceModel.PreparationError {
        case .lowDiskSpace:
            String(localized: "Free up disk space before transcribing a meeting.")
        case .unavailable:
            String(localized: "Download the accurate speech model in Settings → Voice first.")
        case nil:
            String(localized: "Couldn't load the local speech model.")
        }
    }
}
