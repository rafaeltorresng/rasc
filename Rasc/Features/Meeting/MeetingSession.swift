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
        try await speech.transcribeMeetingSegment(samples, []).text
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
    /// Below this it is jitter; above the other limit the clock itself cannot be right.
    private static let smallestGap = 0.05, largestGap = 600.0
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
    @ObservationIgnored private var unsavedLineIDs: [UUID] = []
    private(set) var permissionStatus: MeetingPermissionStatus = .unknown
    private(set) var isSystemAudioDenied: Bool = false
    private(set) var remainingWarningMinutes: Int?
    private(set) var activeNoteID: UUID?
    private(set) var captureWarning: MeetingCaptureWarning?
    private(set) var isPaused = false
    private(set) var ownNotes = ""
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

    /// Brings the live transcript forward, for example from the notch.
    @ObservationIgnored var onShowTranscript: (@MainActor (_ takingFocus: Bool) -> Void)?
    @ObservationIgnored var onNotesMutated: (@MainActor () -> Void)?
    @ObservationIgnored var onSyncNotch: (@MainActor (MeetingSession) -> Void)?
    /// While Voice records, its speech must not become "You" lines.
    @ObservationIgnored var isVoiceRecording: @MainActor () -> Bool = { false }
    /// Words are read ahead of the end of a sentence only while someone can see them.
    @ObservationIgnored var isTranscriptVisible: @MainActor () -> Bool = { false }
    // MARK: - Active Session Internals

    @ObservationIgnored private var activeSessionToken: UUID?
    @ObservationIgnored private var activeCapture: (any MeetingAudioCapturing)?
    @ObservationIgnored private var activeTranscriber: MeetingTranscriber?
    @ObservationIgnored private var activeStartedAt: Date?
    @ObservationIgnored private var activeStartClock: ContinuousClock.Instant?
    @ObservationIgnored private var startTask: Task<Void, Never>?
    @ObservationIgnored private var stopTask: Task<MeetingPostCallInfo?, Never>?
    @ObservationIgnored private var drainTask: Task<Void, Never>?
    /// Serializes drain cycles: the loop, `drainAndProcessNow` and Stop must not interleave at their
    /// suspension points, or audio reaches the transcriber out of order or after its flush.
    @ObservationIgnored private var drainChain: Task<Void, Never>?
    @ObservationIgnored private var processingTask: Task<Void, Never>?
    @ObservationIgnored private var elapsedTask: Task<Void, Never>?
    @ObservationIgnored private var memoryPressureSource: (any DispatchSourceMemoryPressure)?
    @ObservationIgnored private var pendingSleepStop = false
    @ObservationIgnored private var isStopping = false
    @ObservationIgnored private var wasVoiceRecording = false
    @ObservationIgnored private var trackClock = MeetingTrackClock()
    @ObservationIgnored private var didFailToPersistSegment = false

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
        self.onShowTranscript = onShowTranscript
        self.onNotesMutated = onNotesMutated
        self.onSyncNotch = onSyncNotch
        refreshPermissions()
    }

    // MARK: - MeetingSessionControlling

    func requestStart() {
        guard !state.isActive, startTask == nil, stopTask == nil else { return }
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

    func pause() {}
    func resume() {}
    func setOwnNotes(_ text: String) { ownNotes = text }
    func nameSpeaker(_ speaker: Int, as name: String) { speakers.names[speaker] = MeetingSpeakers.normalizedName(name) }
    func discard() {}

    func stop() {
        Task { @MainActor [weak self] in
            _ = await self?.stopAndWait()
        }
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
        pendingSleepStop = false
        captureWarning = nil
        wasVoiceRecording = false
        trackClock = MeetingTrackClock()
        didFailToPersistSegment = false
        refreshPermissions()
        state = .preparing
        syncNotchSurface()

        startTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.startTask = nil }
            await self.performStart(token: token)
        }
    }

    /// A line gets a better reading once what follows it was heard. Both the screen and the saved
    /// transcript take it; if saving fails they both keep the first reading.
    private func revise(_ emission: MeetingTranscriptEmission, text: String, noteID: UUID, token: UUID) async {
        let speaker: MeetingUISpeaker = emission.track == .you ? .you : .others
        guard activeSessionToken == token,
              let line = transcriptLines.first(where: {
                  $0.speaker == speaker && $0.startMilliseconds == emission.startMs
              })
        else { return }
        do {
            // A line still waiting to be saved is saved with its new words.
            if let segmentID = segmentIDs[line.id] {
                guard try await repository.reviseMeetingSegment(id: segmentID, noteID: noteID, text: text) else { return }
            }
        } catch {
            Self.logger.error("meeting segment revision failed")
            noteSegmentPersistFailure(token)
            return
        }
        guard activeSessionToken == token,
              let index = transcriptLines.firstIndex(where: { $0.id == line.id })
        else { return }
        transcriptLines[index] = MeetingUITranscriptLine(
            id: line.id, speaker: line.speaker,
            startMilliseconds: line.startMilliseconds, endMilliseconds: line.endMilliseconds, text: text
        )
        syncNotchSurface()
    }

    /// A line the database refused stays on screen and is offered to it again.
    private func saveUnsavedLines(noteID: UUID) async {
        for id in unsavedLineIDs {
            guard let line = transcriptLines.first(where: { $0.id == id }),
                  let saved = try? await repository.appendMeetingSegment(
                      noteID: noteID,
                      track: line.speaker == .you ? .you : .others,
                      startMs: Int64(max(0, line.startMilliseconds)),
                      endMs: Int64(max(line.startMilliseconds, line.endMilliseconds)),
                      text: line.text
                  )
            else { return }
            segmentIDs[id] = saved.id
            unsavedLineIDs.removeAll { $0 == id }
        }
        didFailToPersistSegment = false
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

            await self.saveUnsavedLines(noteID: noteID)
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
                await self.noteSegmentPersistFailure(token)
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

        do {
            try await transcriber.start()
        } catch {
            guard activeSessionToken == token, !isStopping else {
                await transcriber.stop(nowMs: 0)
                return
            }
            Self.logger.error("meeting ASR start failed")
            failStart(message: Self.friendlyModelError(error))
            return
        }

        guard activeSessionToken == token, !isStopping else {
            await transcriber.stop(nowMs: 0)
            return
        }

        let capture = makeCapture()
        capture.onEvent = { [weak self] event in
            Task { @MainActor [weak self] in
                self?.handleCaptureEvent(event, sessionToken: token)
            }
        }

        do {
            try await capture.start(aecEnabled: true)
        } catch {
            await transcriber.stop(nowMs: 0)
            guard activeSessionToken == token, !isStopping else { return }
            Self.logger.error("meeting audio capture start failed")
            refreshPermissions()
            failStart(message: error.localizedDescription)
            return
        }

        guard activeSessionToken == token, !isStopping else {
            capture.stop()
            await transcriber.stop(nowMs: 0)
            return
        }

        let startedAt = nowProvider()
        let note: Note
        do {
            (note, _) = try await repository.createMeetingNote(startedAt: startedAt, initialText: "")
        } catch {
            capture.stop()
            await transcriber.stop(nowMs: 0)
            guard activeSessionToken == token, !isStopping else { return }
            Self.logger.error("meeting note create failed")
            failStart(message: "Couldn't save a new transcript on this Mac.")
            return
        }

        guard activeSessionToken == token, !isStopping else {
            capture.stop()
            await transcriber.stop(nowMs: 0)
            if await !discardIfEmpty(noteID: note.id) {
                _ = try? await repository.finalizeMeeting(noteID: note.id, endedAt: nowProvider())
            }
            return
        }

        activeCapture = capture
        activeTranscriber = transcriber
        activeStartedAt = startedAt
        activeStartClock = .now
        activeNoteID = note.id

        onNotesMutated?()

        guard activeSessionToken == token, !isStopping else {
            return
        }

        if listensToMemoryPressure {
            installMemoryPressureObserver(for: transcriber, token: token)
        }

        state = .recording
        Self.logger.info("meeting session started")
        syncNotchSurface()
        startLoops(token: token)

        if pendingSleepStop {
            pendingSleepStop = false
            stop()
        }
    }

    private func performStop() async -> MeetingPostCallInfo? {
        drainTask?.cancel()
        drainTask = nil
        elapsedTask?.cancel()
        elapsedTask = nil
        cancelMemoryPressureObserver()

        if let startTask {
            await startTask.value
        }

        let token = activeSessionToken
        let capture = activeCapture
        let transcriber = activeTranscriber
        let noteID = activeNoteID
        let startedAt = activeStartedAt

        guard capture != nil || transcriber != nil || noteID != nil else {
            hideNotchSurface()
            levels = .silent
            remainingWarningMinutes = nil
            activeSessionToken = nil
            if state.isActive {
                state = .idle
            }
            return nil
        }

        state = .finishing
        levels = .silent
        syncNotchSurface()

        // 1. Stop capture first so no new audio arrives (drainToOutputRing(finish: true) runs inside).
        capture?.stop()

        // 2. Push any trailing resampled audio into the transcriber before flushing.
        if let capture, let transcriber {
            await serializedDrainCycle(capture: capture, transcriber: transcriber)
        }
        await waitForProcessing()

        // 3. Flush trailing speech, persist every remaining segment, and release the ASR model.
        let nowMs = currentElapsedMs()
        if let transcriber {
            _ = await transcriber.stop(nowMs: nowMs)
        }

        if activeSessionToken == token { liveLines = [] }

        if let noteID, !unsavedLineIDs.isEmpty { await saveUnsavedLines(noteID: noteID) }

        // A note discarded mid-meeting, or one with nothing in it, has no post-call.
        if let noteID, await discardIfEmpty(noteID: noteID) {
            // Undo can still bring it back, so it needs its end time.
            _ = try? await repository.finalizeMeeting(noteID: noteID, endedAt: nowProvider())
            if activeSessionToken == token {
                transcriptLines = []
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
            return nil
        }

        // 4. Finalize duration in SQLite and build post-call metadata from persisted segments.
        let endedAt = nowProvider()
        var finalizedDuration = elapsedSeconds
        if let noteID {
            if let finalized = try? await repository.finalizeMeeting(noteID: noteID, endedAt: endedAt),
               let duration = finalized.duration {
                finalizedDuration = max(0, Int(duration.rounded()))
            } else if let startedAt {
                finalizedDuration = max(0, Int(endedAt.timeIntervalSince(startedAt).rounded()))
            }
        }

        let finalLines: [MeetingUITranscriptLine]
        if let noteID, let persistedSegments = try? await repository.fetchMeetingSegments(noteID: noteID) {
            finalLines = Self.uiLines(from: persistedSegments)
        } else {
            finalLines = transcriptLines
        }

        let postCall = MeetingPostCallInfo(
            noteID: noteID,
            durationSeconds: finalizedDuration,
            transcriptLines: finalLines
        )

        if activeSessionToken == token {
            transcriptLines = finalLines
            activeCapture = nil
            activeTranscriber = nil
            activeStartedAt = nil
            activeStartClock = nil
            activeSessionToken = nil
            levels = .silent
            remainingWarningMinutes = nil
            state = .saved
        }

        hideNotchSurface()
        onNotesMutated?()
        Self.logger.info(
            "meeting session saved durationSec=\(finalizedDuration, privacy: .public) segments=\(finalLines.count, privacy: .public) rateChanges=\(self.systemRateChangeCount, privacy: .public) deviceChanges=\(self.deviceChangeCount, privacy: .public) warnings=\(self.warningEventCount, privacy: .public)"
        )
        return postCall
    }

    func dismissFailure() {
        if case .failed = state { state = .idle }
    }

    private func stopIfCurrent(_ token: UUID) {
        guard activeSessionToken == token else { return }
        stop()
    }

    private func noteSegmentPersistFailure(_ token: UUID) {
        guard activeSessionToken == token else { return }
        didFailToPersistSegment = true
    }

    /// Whether the meeting note is gone, either already discarded or discarded here because it
    /// never received text or speech. Any doubt keeps it.
    private func discardIfEmpty(noteID: UUID) async -> Bool {
        do {
            guard try await repository.fetch(id: noteID) != nil else { return true }
            guard !didFailToPersistSegment else { return false }
            guard let note = try await repository.fetch(id: noteID) else { return true }
            guard note.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  !note.hasImages,
                  note.keptAt == nil,
                  try await repository.fetchMeetingSegments(noteID: noteID).isEmpty
            else { return false }
            return try await repository.delete(id: noteID) != nil
        } catch {
            Self.logger.error("meeting empty note check failed")
            return false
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
        cancelMemoryPressureObserver()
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

        elapsedTask?.cancel()
        elapsedTask = Task { @MainActor [weak self] in
            while let self, !Task.isCancelled, self.activeSessionToken == token, self.state == .recording {
                do {
                    try await Task.sleep(for: self.tickInterval)
                } catch {
                    return
                }
                guard !Task.isCancelled, self.activeSessionToken == token, self.state == .recording else {
                    return
                }
                self.advanceElapsedSecond()
                await self.stopIfActiveNoteWasDiscarded(token: token)
            }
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
        if newLevels != levels {
            levels = newLevels
            syncNotchSurface()
        }

        // Real audio is the best proof there is.
        if metrics.systemRMS > 1e-5, isSystemAudioDenied { setSystemAudio(denied: false) }

        let nowMs = currentElapsedMs()
        // One extra cycle covers the tail Voice recorded before it stopped.
        let voiceRecording = isVoiceRecording()
        let mutesYou = voiceRecording || wasVoiceRecording
        wasVoiceRecording = voiceRecording
        trackClock.start(with: chunks)
        for chunk in chunks {
            let speaker: MeetingSpeaker = chunk.track == .you ? .you : .others
            // Audio buffered before the source was lost must not clear the warning.
            if chunk.startHostTimeNs > captureWarningRaisedAtNs,
               (chunk.track == .you && captureWarning == .microphoneLost)
                || (chunk.track == .others && captureWarning == .systemAudioLost) {
                captureWarning = nil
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
    }

    /// Decoding can wait behind Dictate or a model being loaded; listening never waits for it, or the
    /// sound of those seconds would be lost.
    private func processInBackground() {
        guard processingTask == nil, let transcriber = activeTranscriber else { return }
        processingTask = Task { @MainActor [weak self] in
            guard let self else { return }
            _ = await transcriber.processReady(nowMs: self.currentElapsedMs())
            if self.readsAhead { await transcriber.previewSpeech() }
            self.show(await transcriber.speechInProgress)
            self.processingTask = nil
        }
    }

    private var readsAhead: Bool {
        let system = ProcessInfo.processInfo
        return state == .recording && isTranscriptVisible() && !isVoiceRecording()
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

    private func advanceElapsedSecond() {
        elapsedSeconds += 1
        let remaining = maxDurationSeconds - elapsedSeconds
        let warningThresholdSeconds = MeetingUIConstants.remainingWarningThresholdMinutes * 60
        if remaining <= warningThresholdSeconds && remaining > 0 {
            remainingWarningMinutes = max(1, (remaining + 59) / 60)
        } else if remaining <= 0 {
            remainingWarningMinutes = nil
            stop()
            return
        }

        syncNotchSurface()
    }

    private func setSystemAudio(denied: Bool) {
        isSystemAudioDenied = denied
        permissionStatus.systemAudio = denied ? .denied : .granted
        syncNotchSurface()
    }

    private func handleCaptureEvent(_ event: MeetingAudioCaptureEvent, sessionToken: UUID) {
        guard sessionToken == activeSessionToken else { return }
        switch event {
        case .systemAudioDenied:
            setSystemAudio(denied: true)
        case .systemAudioAllowed:
            setSystemAudio(denied: false)
        case .systemWillSleep:
            Self.logger.info("meeting stopping for system sleep")
            if state == .preparing {
                pendingSleepStop = true
            } else if state == .recording {
                stop()
            }
        case .systemRateChanged:
            systemRateChangeCount += 1
        case let .deviceChanged(track):
            deviceChangeCount += 1
            if track == .you, let activeTranscriber { Task { await activeTranscriber.microphoneChanged() } }
        case let .warning(code):
            warningEventCount += 1
            if code == "mic_restart_failed" {
                captureWarning = .microphoneLost
                captureWarningRaisedAtNs = MeetingHostTimeClock.nowNs()
            } else if code == "system_tap_restart_failed" {
                captureWarning = .systemAudioLost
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

        let lastLine = transcriptLines.last
        let warning = MeetingCopy.activeWarning(
            capture: captureWarning,
            isSystemAudioDenied: isSystemAudioDenied
        )
        NotchSurfaceController.shared.setMeetingHoverContext(
            lastSpeaker: lastLine?.speaker.label,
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
        if warning != nil, captureWarning == nil {
            actions.onWarningAction = {
                if let url = MeetingUIConstants.systemAudioSettingsURL { NSWorkspace.shared.open(url) }
            }
        }
        NotchSurfaceController.shared.update(displayState: display, actions: actions, owner: .meeting)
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
        let duration = start.duration(to: .now)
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
            "Free up disk space before transcribing a meeting."
        case .unavailable:
            "Download the local speech model in Settings → Voice first."
        case nil:
            "Couldn't load the local speech model."
        }
    }
}
