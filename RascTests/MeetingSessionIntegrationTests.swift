import Foundation
import os
import Testing
@testable import Rasc
@testable import RascCore
import SQLite3

// MARK: - Deterministic Test Doubles

private final class FakeMeetingAudioCapture: MeetingAudioCapturing, @unchecked Sendable {
    private struct State {
        var onEvent: (@Sendable (MeetingAudioCaptureEvent) -> Void)?
        var pendingChunks: [MeetingAudioChunk] = []
        var metrics = MeetingAudioCaptureMetrics(
            micRMS: 0,
            systemRMS: 0,
            micSampleRate: 16_000,
            systemSampleRate: 16_000,
            systemRateChanges: 0,
            micOverflows: 0,
            systemOverflows: 0,
            micDeviceChanges: 0,
            outputDeviceChanges: 0,
            aecActive: true
        )
        var startCount = 0
        var stopCount = 0
        var drainsSinceStart = 0
        var startError: MeetingAudioCaptureError?
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    var onEvent: (@Sendable (MeetingAudioCaptureEvent) -> Void)? {
        get { state.withLock { $0.onEvent } }
        set { state.withLock { $0.onEvent = newValue } }
    }

    var pendingChunkCount: Int { state.withLock { $0.pendingChunks.count } }
    var startCount: Int { state.withLock { $0.startCount } }
    var drainsSinceStart: Int { state.withLock { $0.drainsSinceStart } }
    var stopCount: Int { state.withLock { $0.stopCount } }

    func start(aecEnabled: Bool) async throws {
        let error = state.withLock { s in
            s.startCount += 1
            s.drainsSinceStart = 0
            return s.startError
        }
        if let error { throw error }
    }

    func setStartError(_ error: MeetingAudioCaptureError?) {
        state.withLock { $0.startError = error }
    }

    func stop() {
        state.withLock { $0.stopCount += 1 }
    }

    func enqueue(_ chunk: MeetingAudioChunk) {
        state.withLock { $0.pendingChunks.append(chunk) }
    }

    func setMetrics(_ metrics: MeetingAudioCaptureMetrics) {
        state.withLock { $0.metrics = metrics }
    }

    func emit(_ event: MeetingAudioCaptureEvent) {
        let handler = state.withLock { $0.onEvent }
        handler?(event)
    }

    func drainChunks() -> [MeetingAudioChunk] {
        state.withLock { s in
            s.drainsSinceStart += 1
            let out = s.pendingChunks
            s.pendingChunks.removeAll()
            return out
        }
    }

    func metricsSnapshot() -> MeetingAudioCaptureMetrics {
        state.withLock { $0.metrics }
    }
}

private actor FakeMeetingDecoder: MeetingTranscriptDecoding {
    private(set) var acquireCount = 0
    private(set) var releaseCount = 0
    private(set) var decodeCalls: [MeetingSpeaker] = []
    private(set) var earlierCounts: [Int] = []
    private var revisions: [String?] = []
    private var responses: [MeetingSpeaker: [String]]

    init(others: [String] = [], you: [String] = []) {
        self.responses = [.others: others, .you: you]
    }

    func acquire() async throws {
        acquireCount += 1
    }

    func transcribe(_ samples: [Float], track: MeetingSpeaker) async throws -> String {
        decodeCalls.append(track)
        if var list = responses[track], !list.isEmpty {
            let next = list.removeFirst()
            responses[track] = list
            return next
        }
        return ""
    }

    func transcribe(_ samples: [Float], after earlier: [[Float]], track: MeetingSpeaker) async throws -> MeetingDecodedSegment {
        earlierCounts.append(earlier.count)
        let text = try await transcribe(samples, track: track)
        return MeetingDecodedSegment(text: VoiceReading(text), earlier: earlier.isEmpty ? [] : revisions.map { $0.map { VoiceReading($0) } })
    }

    func setRevisions(_ texts: [String?]) { revisions = texts }

    func release() async {
        releaseCount += 1
    }
}

private final class ClockBox: @unchecked Sendable {
    private let lock: OSAllocatedUnfairLock<Date>

    init(_ initial: Date) {
        self.lock = OSAllocatedUnfairLock(initialState: initial)
    }

    func now() -> Date { lock.withLock { $0 } }
    func advance(by seconds: TimeInterval) { lock.withLock { $0 = $0.addingTimeInterval(seconds) } }
}

/// Holds the model load, or fails every reading, until told otherwise.
private actor ScriptedDecoder: MeetingTranscriptDecoding {
    private var failing: Bool
    private var holdsAcquire: Bool
    private var waiting: CheckedContinuation<Void, Never>?
    private(set) var attempts = 0
    private(set) var loads = 0
    private var failingLoads = 0
    private var onDecode: @Sendable () -> Void = {}

    init(failing: Bool = false, holdsAcquire: Bool = false) {
        self.failing = failing
        self.holdsAcquire = holdsAcquire
    }

    struct Unreadable: Error {}

    func setFailing(_ value: Bool) { failing = value }
    func setOnDecode(_ action: @escaping @Sendable () -> Void) { onDecode = action }

    func failLoads(_ count: Int) { failingLoads = count }

    func acquire() async throws {
        loads += 1
        if holdsAcquire { await withCheckedContinuation { waiting = $0 } }
        if failingLoads > 0 {
            failingLoads -= 1
            throw Unreadable()
        }
    }

    var isHolding: Bool { waiting != nil }

    func open() {
        holdsAcquire = false
        waiting?.resume()
        waiting = nil
    }

    func transcribe(_ samples: [Float], track: MeetingSpeaker) async throws -> String {
        attempts += 1
        onDecode()
        if failing { throw Unreadable() }
        return "Words."
    }

    func release() async {}
}

/// The session's monotonic clock, moved by hand.
private final class TickBox: Sendable {
    private let start = ContinuousClock.now
    private let offset = OSAllocatedUnfairLock(initialState: Duration.zero)

    func now() -> ContinuousClock.Instant { start + offset.withLock { $0 } }
    func advance(by duration: Duration) { offset.withLock { $0 += duration } }
}

/// A database that can be told to refuse new lines, as a full disk would.
private struct RefusingDatabase {
    let repository: NoteRepository
    private let url: URL

    init() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "RascMeetingSessionTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        url = directory.appending(path: "rasc.sqlite")
        repository = try NoteRepository(databaseURL: url)
    }

    func refuse(_ table: String = "meeting_segments") {
        run("CREATE TRIGGER refuse BEFORE INSERT ON \(table) BEGIN SELECT RAISE(ABORT, 'full'); END")
    }
    func accept() { run("DROP TRIGGER refuse") }
    func cleanUp() { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }

    private func run(_ sql: String) {
        var handle: OpaquePointer?
        #expect(sqlite3_open(url.path, &handle) == SQLITE_OK)
        sqlite3_busy_timeout(handle, 5_000)
        #expect(sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK)
        sqlite3_close(handle)
    }
}

// MARK: - Helpers

private func makeIsolatedRepository() throws -> (NoteRepository, () -> Void) {
    let directory = FileManager.default.temporaryDirectory
        .appending(path: "RascMeetingSessionTests-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let repository = try NoteRepository(databaseURL: directory.appending(path: "rasc.sqlite"))
    return (repository, { try? FileManager.default.removeItem(at: directory) })
}

private func makeIsolatedDefaults(consentAccepted: Bool = true) -> (UserDefaults, () -> Void) {
    let suiteName = "RascTests.MeetingSession.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suiteName)!
    if consentAccepted {
        MeetingConsentStore.markAccepted(in: defaults)
    }
    return (defaults, { defaults.removePersistentDomain(forName: suiteName) })
}

private func toneSamples(durationMs: Int, amplitude: Float = 0.25, sampleRate: Int = 16_000, freqHz: Double = 330) -> [Float] {
    let count = sampleRate * durationMs / 1_000
    return (0..<count).map { i in
        Float(sin(2.0 * .pi * freqHz * Double(i) / Double(sampleRate))) * amplitude
    }
}

private func silenceSamples(durationMs: Int, sampleRate: Int = 16_000) -> [Float] {
    [Float](repeating: 0, count: sampleRate * durationMs / 1_000)
}

@MainActor
private func waitUntil(
    timeout: Duration = .seconds(30),
    pollInterval: Duration = .milliseconds(25),
    _ condition: @MainActor () async -> Bool
) async -> Bool {
    let deadline = ContinuousClock.now.advanced(by: timeout)
    while ContinuousClock.now < deadline {
        if await condition() { return true }
        try? await Task.sleep(for: pollInterval)
    }
    return await condition()
}

// MARK: - Tests

@Suite
struct MeetingSessionIntegrationTests {
    @Test
    @MainActor
    func startPersistsSegmentsImmediatelyAndStopFinalizesWithNotesIntact() async throws {
        let (repository, cleanupRepo) = try makeIsolatedRepository()
        defer { cleanupRepo() }
        let (defaults, cleanupDefaults) = makeIsolatedDefaults(consentAccepted: true)
        defer { cleanupDefaults() }

        let clock = ClockBox(Date(timeIntervalSince1970: 1_750_000_000))
        let fakeCapture = FakeMeetingAudioCapture()
        let fakeDecoder = FakeMeetingDecoder(
            others: ["We will ship release 2.4 on Friday."],
            you: ["Sounds good, I will prep the checklist."]
        )

        let session = MeetingSession(
            repository: repository,
            makeCapture: { fakeCapture },
            decoder: fakeDecoder,
            defaults: defaults,
            microphonePermissionProvider: { .authorized },
            transcriberConfig: MeetingTranscriber.Config(youDeferralMs: 0),
            dictionaryLookupProvider: { _ in { _ in false } },
            drainInterval: .milliseconds(20),
            tickInterval: .seconds(60),
            usesNotchSurface: false,
            listensToMemoryPressure: false,
            nowProvider: { clock.now() }
        )

        let started = await session.startAndWait()
        #expect(started)
        #expect(session.state == .recording)
        #expect(fakeCapture.startCount == 1)
        #expect(await fakeDecoder.acquireCount == 1)

        let noteID = try #require(session.activeNoteID)

        // Simulate user typing notes while the meeting is live.
        let userNotes = "Launch sync\n- confirm Friday window\n"
        try await repository.update(id: noteID, content: userNotes)

        // Feed Others speech + silence pause so segmenter emits immediately before Stop.
        fakeCapture.enqueue(
            MeetingAudioChunk(
                track: .others,
                samples: toneSamples(durationMs: 1_200, freqHz: 260) + silenceSamples(durationMs: 900),
                startHostTimeNs: 0,
                sampleRate: 16_000
            )
        )
        await session.drainAndProcessNow()

        // The background drain loop may process the chunk first; wait for it to be persisted.
        let persistedLive = await waitUntil {
            ((try? await repository.fetchMeetingSegments(noteID: noteID))?.count ?? 0) >= 1
        }
        #expect(persistedLive)
        let livePersisted = try await repository.fetchMeetingSegments(noteID: noteID)
        #expect(livePersisted.count == 1)
        let firstLive = try #require(livePersisted.first)
        #expect(firstLive.track == .others)
        #expect(firstLive.text == "We will ship release 2.4 on Friday.")

        // Feed You speech (trailing, without silence) to verify Stop flushes it.
        fakeCapture.enqueue(
            MeetingAudioChunk(
                track: .you,
                samples: toneSamples(durationMs: 1_200, freqHz: 510),
                startHostTimeNs: 0,
                sampleRate: 16_000
            )
        )
        clock.advance(by: 125)

        let postCall = try #require(await session.stopAndWait())
        #expect(session.state == .saved)
        #expect(fakeCapture.stopCount == 1)
        #expect(await fakeDecoder.releaseCount == 1)

        // Finalized metadata & persisted rows.
        #expect(postCall.noteID == noteID)
        #expect(postCall.durationSeconds == 125)
        #expect(postCall.transcriptLines.count == 2)

        let finalizedRecord = try #require(await repository.fetchMeeting(noteID: noteID))
        #expect(finalizedRecord.endedAt != nil)
        #expect(finalizedRecord.duration == 125)

        // User notes remained untouched.
        let note = try #require(await repository.fetch(id: noteID))
        #expect(note.origin == .meeting)
        #expect(note.content == userNotes)

        // Reopening the saved meeting note reconstructs MeetingPostCallInfo cleanly.
        let reloaded = try #require(await session.loadPostCallInfo(for: noteID))
        #expect(reloaded.durationSeconds == 125)
        #expect(reloaded.transcriptLines.map(\.text) == [
            "We will ship release 2.4 on Friday.",
            "Sounds good, I will prep the checklist."
        ])

        // Non-meeting notes return nil.
        let regularNote = try await repository.createScratch(content: "Just a regular scratch")
        #expect(await session.loadPostCallInfo(for: regularNote.id) == nil)
    }

    @Test
    @MainActor
    func aRefusalShowsAndClearsWhenPermissionArrives() async throws {
        let (repository, cleanupRepo) = try makeIsolatedRepository()
        defer { cleanupRepo() }
        let (defaults, cleanupDefaults) = makeIsolatedDefaults(consentAccepted: true)
        defer { cleanupDefaults() }

        let fakeCapture = FakeMeetingAudioCapture()
        let fakeDecoder = FakeMeetingDecoder()

        let session = MeetingSession(
            repository: repository,
            makeCapture: { fakeCapture },
            decoder: fakeDecoder,
            defaults: defaults,
            microphonePermissionProvider: { .authorized },
            drainInterval: .milliseconds(50),
            tickInterval: .seconds(60),
            usesNotchSurface: false,
            listensToMemoryPressure: false
        )

        #expect(await session.startAndWait())
        #expect(!session.isSystemAudioDenied)

        fakeCapture.emit(.systemAudioDenied)
        let flagged = await waitUntil { session.isSystemAudioDenied }
        #expect(flagged)
        #expect(session.permissionStatus.systemAudio == .denied)

        fakeCapture.emit(.systemAudioAllowed)
        #expect(await waitUntil { !session.isSystemAudioDenied })
        #expect(session.permissionStatus.systemAudio == .granted)

        _ = await session.stopAndWait()
    }

    @Test
    @MainActor
    func systemWillSleepStopsFlushesAndSavesCleanly() async throws {
        let (repository, cleanupRepo) = try makeIsolatedRepository()
        defer { cleanupRepo() }
        let (defaults, cleanupDefaults) = makeIsolatedDefaults(consentAccepted: true)
        defer { cleanupDefaults() }

        let clock = ClockBox(Date(timeIntervalSince1970: 1_750_000_000))
        let fakeCapture = FakeMeetingAudioCapture()
        let fakeDecoder = FakeMeetingDecoder(others: ["Final note before sleep."])

        let session = MeetingSession(
            repository: repository,
            makeCapture: { fakeCapture },
            decoder: fakeDecoder,
            defaults: defaults,
            microphonePermissionProvider: { .authorized },
            drainInterval: .milliseconds(50),
            tickInterval: .seconds(60),
            usesNotchSurface: false,
            listensToMemoryPressure: false,
            nowProvider: { clock.now() }
        )

        #expect(await session.startAndWait())
        let noteID = try #require(session.activeNoteID)
        try await repository.update(id: noteID, content: "Draft before lid close")

        fakeCapture.enqueue(
            MeetingAudioChunk(
                track: .others,
                samples: toneSamples(durationMs: 1_200, freqHz: 290),
                startHostTimeNs: 0,
                sampleRate: 16_000
            )
        )
        clock.advance(by: 60)
        fakeCapture.emit(.systemWillSleep)

        let saved = await waitUntil { session.state == .saved }
        #expect(saved)
        #expect(await fakeDecoder.releaseCount == 1)

        let record = try #require(await repository.fetchMeeting(noteID: noteID))
        #expect(record.endedAt != nil)

        let segments = try await repository.fetchMeetingSegments(noteID: noteID)
        #expect(segments.count == 1)
        #expect(segments[0].text == "Final note before sleep.")

        let note = try #require(await repository.fetch(id: noteID))
        #expect(note.content == "Draft before lid close")
    }

    @Test
    @MainActor
    func consentGatePromptsBeforeStartingAndPersistsAcceptance() async throws {
        let (repository, cleanupRepo) = try makeIsolatedRepository()
        defer { cleanupRepo() }
        let (defaults, cleanupDefaults) = makeIsolatedDefaults(consentAccepted: false)
        defer { cleanupDefaults() }

        let fakeCapture = FakeMeetingAudioCapture()
        let session = MeetingSession(
            repository: repository,
            makeCapture: { fakeCapture },
            decoder: FakeMeetingDecoder(),
            defaults: defaults,
            microphonePermissionProvider: { .authorized },
            usesNotchSurface: false,
            listensToMemoryPressure: false
        )

        session.requestStart()
        #expect(session.state == .firstRunConsent)
        #expect(session.permissionStatus.microphone == .granted)
        #expect(fakeCapture.startCount == 0)

        session.cancelFirstRunConsent()
        #expect(session.state == .idle)
        #expect(!MeetingConsentStore.hasAccepted(in: defaults))

        session.requestStart()
        #expect(session.state == .firstRunConsent)
        session.confirmFirstRunConsent()

        let started = await waitUntil { session.state == .recording }
        #expect(started, "Expected .recording, got \(session.state)")
        #expect(MeetingConsentStore.hasAccepted(in: defaults))
        _ = await session.stopAndWait()
    }

    // MARK: - Capture Reliability

    @MainActor
    private func makeSession(
        _ repository: NoteRepository,
        _ defaults: UserDefaults,
        capture: FakeMeetingAudioCapture,
        decoder: any MeetingTranscriptDecoding = FakeMeetingDecoder(),
        drainInterval: Duration = .milliseconds(20),
        tickInterval: Duration = .seconds(60)
    ) -> MeetingSession {
        MeetingSession(
            repository: repository,
            makeCapture: { capture },
            decoder: decoder,
            defaults: defaults,
            microphonePermissionProvider: { .authorized },
            transcriberConfig: MeetingTranscriber.Config(youDeferralMs: 0),
            dictionaryLookupProvider: { _ in { _ in false } },
            drainInterval: drainInterval,
            tickInterval: tickInterval,
            usesNotchSurface: false,
            listensToMemoryPressure: false
        )
    }

    private func speech(_ track: MeetingAudioTrack, hostTimeNs: UInt64 = 0) -> MeetingAudioChunk {
        MeetingAudioChunk(
            track: track,
            samples: toneSamples(durationMs: 1_200) + silenceSamples(durationMs: 900),
            startHostTimeNs: hostTimeNs,
            sampleRate: 16_000
        )
    }

    @Test
    @MainActor
    func muchSpeechStillWaitingIsSaidSoUntilItIsRead() async throws {
        let (repository, cleanupRepo) = try makeIsolatedRepository()
        defer { cleanupRepo() }
        let (defaults, cleanupDefaults) = makeIsolatedDefaults()
        defer { cleanupDefaults() }
        let capture = FakeMeetingAudioCapture()
        let decoder = StalledDecoder()
        let session = makeSession(repository, defaults, capture: capture, decoder: decoder)
        #expect(await session.startAndWait())
        func talk(_ index: Int) {
            capture.enqueue(MeetingAudioChunk(
                track: .others, samples: toneSamples(durationMs: 5_000) + silenceSamples(durationMs: 1_000),
                startHostTimeNs: UInt64(100 + index * 6) * 1_000_000_000, sampleRate: 16_000
            ))
        }
        for index in 0..<3 { talk(index) }
        #expect(await waitUntil { capture.pendingChunkCount == 0 })
        #expect(session.captureWarning == nil)
        for index in 3..<16 { talk(index) }
        #expect(await waitUntil { session.captureWarning == .behind })
        await decoder.open()
        #expect(await waitUntil { session.captureWarning == nil })
        _ = await session.stopAndWait()
    }

    @Test
    @MainActor
    func audioOverwrittenBeforeItWasTakenIsSaidForTheRestOfTheMeeting() async throws {
        let (repository, cleanupRepo) = try makeIsolatedRepository()
        defer { cleanupRepo() }
        let (defaults, cleanupDefaults) = makeIsolatedDefaults()
        defer { cleanupDefaults() }
        let capture = FakeMeetingAudioCapture()
        let session = makeSession(repository, defaults, capture: capture)
        #expect(await session.startAndWait())
        #expect(session.captureWarning == nil)
        capture.setMetrics(MeetingAudioCaptureMetrics(
            micRMS: 0, systemRMS: 0, micSampleRate: 16_000, systemSampleRate: 16_000, systemRateChanges: 0,
            micOverflows: 0, systemOverflows: 48_000, micDeviceChanges: 0, outputDeviceChanges: 0, aecActive: true
        ))
        #expect(await waitUntil { session.captureWarning == .audioLost })
        #expect(MeetingCopy.activeWarning(capture: .audioLost, isSystemAudioDenied: false) == MeetingCopy.audioLostWarning)
        _ = await session.stopAndWait()
    }

    @Test
    @MainActor
    func theNotchDoesNotLookLiveBeforeOrAfterListening() throws {
        for (state, label) in [(MeetingUIState.preparing, MeetingCopy.preparingStatus), (.finishing, MeetingCopy.finishingStatus)] {
            let waiting = MeetingSession.notchWaiting(for: state, onOpen: {})
            let (display, actions) = try #require(waiting)
            #expect(!display.isMeetingState)
            #expect(display.accessibilityLabel.contains(label.dropLast()))
            #expect(actions.onPrimaryAction == nil)
            #expect(actions.onTapBody != nil)
        }
        #expect(MeetingSession.notchWaiting(for: .recording, onOpen: {}) == nil)
    }

    @Test
    func aTrackThatStartsLateOrPausesStaysOnTheSameTimeline() {
        func chunk(_ track: MeetingAudioTrack, at seconds: Double, lasting duration: Double = 1) -> MeetingAudioChunk {
            MeetingAudioChunk(
                track: track, samples: [Float](repeating: 0, count: Int(duration * 16_000)),
                startHostTimeNs: UInt64((100 + seconds) * 1e9), sampleRate: 16_000
            )
        }
        var clock = MeetingTrackClock()
        clock.start(with: [chunk(.you, at: 0)])
        #expect(clock.correction(for: chunk(.you, at: 0)) == 0)
        // The tap opened 400 ms after the microphone.
        #expect(abs(clock.correction(for: chunk(.others, at: 0.4)) - 6_400) <= 1)
        #expect(clock.correction(for: chunk(.others, at: 1.41)) == 0)
        // A headset was connected: the microphone was away from 1 s to 2.5 s.
        #expect(abs(clock.correction(for: chunk(.you, at: 2.5)) - 24_000) <= 1)
        #expect(clock.correction(for: chunk(.you, at: 3.5)) == 0)
        // Away for eleven minutes, a headset left in its case: what follows keeps its real time.
        #expect(abs(clock.correction(for: chunk(.you, at: 664.5)) - 660 * 16_000) <= 1)
        #expect(clock.correction(for: chunk(.you, at: 90_000)) == 0)
    }

    @Test
    func aTrackThatRunsAheadIsBroughtBackInAPauseAndNeverLosesWords() {
        func chunk(_ seconds: Double, _ samples: [Float]) -> MeetingAudioChunk {
            MeetingAudioChunk(track: .others, samples: samples, startHostTimeNs: UInt64((100 + seconds) * 1e9), sampleRate: 16_000)
        }
        var clock = MeetingTrackClock()
        let first = chunk(0, silenceSamples(durationMs: 100))
        clock.start(with: [first])
        #expect(clock.correction(for: first) == 0)
        // Read at half the real rate for 0.3 s: 0.6 s of sound arrived in that time.
        for i in 0..<3 {
            #expect(clock.correction(for: chunk(0.1 + Double(i) * 0.1, toneSamples(durationMs: 200))) == 0)
        }
        #expect(clock.correction(for: chunk(0.4, toneSamples(durationMs: 100))) == 0)
        // 0.3 s ahead: this pause gives back what it can, the next one the rest.
        #expect(clock.correction(for: chunk(0.5, silenceSamples(durationMs: 200))) == -3_200)
        #expect(abs(clock.correction(for: chunk(0.7, silenceSamples(durationMs: 200))) + 1_600) <= 1)
        #expect(clock.correction(for: chunk(0.9, silenceSamples(durationMs: 200))) == 0)
    }

    private actor StalledDecoder: MeetingTranscriptDecoding {
        private var isOpen = false
        private var waiting: [CheckedContinuation<Void, Never>] = []
        private(set) var calls = 0
        func acquire() async throws {}
        func release() async {}
        func open() {
            isOpen = true
            waiting.forEach { $0.resume() }
            waiting = []
        }
        func stall() { isOpen = false }
        func transcribe(_ samples: [Float], track: MeetingSpeaker) async throws -> String {
            calls += 1
            if !isOpen { await withCheckedContinuation { waiting.append($0) } }
            return "Line."
        }
    }

    @Test
    @MainActor
    func listeningGoesOnWhileADecodeIsStalled() async throws {
        let (repository, cleanupRepo) = try makeIsolatedRepository()
        defer { cleanupRepo() }
        let (defaults, cleanupDefaults) = makeIsolatedDefaults()
        defer { cleanupDefaults() }
        let capture = FakeMeetingAudioCapture()
        let decoder = StalledDecoder()
        let session = makeSession(repository, defaults, capture: capture, decoder: decoder)
        #expect(await session.startAndWait())
        let second: UInt64 = 1_000_000_000
        capture.enqueue(speech(.others, hostTimeNs: 100 * second))
        #expect(await waitUntil { await decoder.calls == 1 })
        // The decoder is stuck; what is said meanwhile still leaves the capture buffers.
        for i in 1...3 {
            capture.enqueue(speech(i == 2 ? .you : .others, hostTimeNs: (100 + UInt64(i) * 3) * second))
            #expect(await waitUntil { capture.pendingChunkCount == 0 })
        }
        await decoder.open()
        let info = await session.stopAndWait()
        #expect(info?.transcriptLines.count == 4)
    }

    /// A capture whose `start` does not return until told to, as when macOS holds an audio call.
    private final class HeldCapture: MeetingAudioCapturing, @unchecked Sendable {
        private let state = OSAllocatedUnfairLock(initialState: (waiting: CheckedContinuation<Void, Never>?.none, stops: 0))
        var onEvent: (@Sendable (MeetingAudioCaptureEvent) -> Void)?
        var isHeld: Bool { state.withLock { $0.waiting != nil } }
        var stops: Int { state.withLock { $0.stops } }
        func start(aecEnabled: Bool) async throws {
            await withCheckedContinuation { continuation in state.withLock { $0.waiting = continuation } }
        }
        func letGo() {
            state.withLock { state in
                defer { state.waiting = nil }
                return state.waiting
            }?.resume()
        }
        func stop() { state.withLock { $0.stops += 1 } }
        func drainChunks() -> [MeetingAudioChunk] { [] }
        func metricsSnapshot() -> MeetingAudioCaptureMetrics { FakeMeetingAudioCapture().metricsSnapshot() }
    }

    @MainActor
    private func makeSession(
        _ repository: NoteRepository, _ defaults: UserDefaults, captures: [any MeetingAudioCapturing],
        decoder: any MeetingTranscriptDecoding = FakeMeetingDecoder(),
        openLimit: Duration = .seconds(60), stuckAfter: Duration = .seconds(60)
    ) -> MeetingSession {
        let next = OSAllocatedUnfairLock(initialState: 0)
        return MeetingSession(
            repository: repository,
            makeCapture: { captures[next.withLock { index in defer { index += 1 }; return min(index, captures.count - 1) }] },
            decoder: decoder,
            defaults: defaults,
            microphonePermissionProvider: { .authorized },
            transcriberConfig: MeetingTranscriber.Config(youDeferralMs: 0),
            dictionaryLookupProvider: { _ in { _ in false } },
            drainInterval: .milliseconds(20),
            tickInterval: .seconds(60),
            usesNotchSurface: false,
            listensToMemoryPressure: false,
            openLimit: openLimit,
            stuckAfter: stuckAfter
        )
    }

    @Test(arguments: [false, true])
    @MainActor
    func aMeetingWhoseSoundNeverOpensCanBeStoppedAndStartedAgain(discards: Bool) async throws {
        let (repository, cleanupRepo) = try makeIsolatedRepository()
        defer { cleanupRepo() }
        let (defaults, cleanupDefaults) = makeIsolatedDefaults()
        defer { cleanupDefaults() }
        let held = HeldCapture()
        let session = makeSession(repository, defaults, captures: [held, FakeMeetingAudioCapture()])
        session.requestStart()
        #expect(await waitUntil { held.isHeld })
        #expect(session.state == .preparing)

        // What Quit waits for. Nothing was heard, so nobody waits for macOS.
        if discards { session.discard() }
        _ = await session.stopAndWait()
        #expect(session.state == .idle)
        #expect(await session.startAndWait())

        // The sound that opens late is closed, and leaves the new meeting alone.
        held.letGo()
        #expect(await waitUntil { held.stops > 0 })
        #expect(session.state == .recording)
        _ = await session.stopAndWait()
    }

    @Test
    @MainActor
    func aMeetingWhoseSoundNeverOpensSaysSo() async throws {
        let (repository, cleanupRepo) = try makeIsolatedRepository()
        defer { cleanupRepo() }
        let (defaults, cleanupDefaults) = makeIsolatedDefaults()
        defer { cleanupDefaults() }
        let held = HeldCapture()
        let session = makeSession(repository, defaults, captures: [held], openLimit: .milliseconds(100))
        #expect(await !session.startAndWait())
        guard case .failed = session.state else { Issue.record("still \(session.state)"); return }
        held.letGo()
        #expect(await waitUntil { held.stops > 0 })
    }

    @Test
    @MainActor
    func aModelThatStopsAnsweringEndsTheMeetingWithTheWordsItHas() async throws {
        let (repository, cleanupRepo) = try makeIsolatedRepository()
        defer { cleanupRepo() }
        let (defaults, cleanupDefaults) = makeIsolatedDefaults()
        defer { cleanupDefaults() }
        let capture = FakeMeetingAudioCapture()
        let decoder = StalledDecoder()
        await decoder.open()
        let session = makeSession(
            repository, defaults, captures: [capture, FakeMeetingAudioCapture()], decoder: decoder, stuckAfter: .milliseconds(500)
        )
        #expect(await session.startAndWait())
        capture.enqueue(speech(.others, hostTimeNs: 100_000_000_000))
        #expect(await waitUntil { session.transcriptLines.count == 1 })
        await decoder.stall()
        let calls = await decoder.calls
        capture.enqueue(MeetingAudioChunk(
            track: .others, samples: toneSamples(durationMs: 1_200) + silenceSamples(durationMs: 2_000),
            startHostTimeNs: 103_000_000_000, sampleRate: 16_000
        ))
        #expect(await waitUntil { await decoder.calls > calls })

        let info = await session.stopAndWait()
        #expect(info?.transcriptLines.count == 1)
        #expect(session.state == .saved)
        #expect(session.endedWithFailedTranscription)

        // The next meeting is read as usual, also once the old reading comes back.
        #expect(await session.startAndWait())
        await decoder.open()
        await session.drainAndProcessNow()
        #expect(session.transcriptLines.isEmpty)
        #expect(session.state == .recording)
        _ = await session.stopAndWait()
        let noteID = try #require(info?.noteID)
        #expect(try await repository.fetchMeetingSegments(noteID: noteID).count == 1)
    }

    /// Takes its time over every reading, as a slow Mac does.
    private actor SlowDecoder: MeetingTranscriptDecoding {
        func acquire() async throws {}
        func release() async {}
        func transcribe(_ samples: [Float], track: MeetingSpeaker) async throws -> String {
            try? await Task.sleep(for: .milliseconds(500))
            return "Line."
        }
    }

    @Test
    @MainActor
    func aSlowMacIsGivenTheTimeItNeeds() async throws {
        let (repository, cleanupRepo) = try makeIsolatedRepository()
        defer { cleanupRepo() }
        let (defaults, cleanupDefaults) = makeIsolatedDefaults()
        defer { cleanupDefaults() }
        let capture = FakeMeetingAudioCapture()
        let session = makeSession(
            repository, defaults, captures: [capture], decoder: SlowDecoder(), stuckAfter: .seconds(8)
        )
        #expect(await session.startAndWait())
        for i in 0..<24 { capture.enqueue(speech(.others, hostTimeNs: (100 + UInt64(i) * 3) * 1_000_000_000)) }
        #expect(await waitUntil { !session.transcriptLines.isEmpty })
        // Longer in all than the limit, which only silence from the model reaches.
        let info = await session.stopAndWait()
        #expect(info?.transcriptLines.count == 24)
        #expect(!session.endedWithFailedTranscription)
    }

    @Test(arguments: [true, false])
    @MainActor
    func wordsAreReadAheadOnlyWhileTheTranscriptCanBeSeen(isVisible: Bool) async throws {
        let (repository, cleanupRepo) = try makeIsolatedRepository()
        defer { cleanupRepo() }
        let (defaults, cleanupDefaults) = makeIsolatedDefaults()
        defer { cleanupDefaults() }
        let capture = FakeMeetingAudioCapture()
        let decoder = FakeMeetingDecoder(others: ["Fechamos na"])
        let session = makeSession(repository, defaults, capture: capture, decoder: decoder)
        session.isTranscriptVisible = { isVisible }
        #expect(await session.startAndWait())
        // Speech that has not ended.
        capture.enqueue(MeetingAudioChunk(
            track: .others, samples: (0..<48_000).map { 0.3 * sin(Float($0) * 0.08) },
            startHostTimeNs: 100_000_000_000, sampleRate: 16_000
        ))
        #expect(await waitUntil { capture.pendingChunkCount == 0 })
        await session.drainAndProcessNow()
        // Low Power Mode and a hot Mac turn reading ahead off, on the machine running this too.
        let system = ProcessInfo.processInfo
        let isSpared = system.isLowPowerModeEnabled || system.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue
        #expect(session.liveLines.map(\.text) == (isVisible && !isSpared ? ["Fechamos na"] : []))
        let noteID = try #require(session.activeNoteID)
        #expect(session.transcriptLines.isEmpty)
        #expect(try await repository.fetchMeetingSegments(noteID: noteID).isEmpty)
        _ = await session.stopAndWait()
        #expect(session.liveLines.isEmpty)
    }

    @Test
    @MainActor
    func aLineTheDatabaseRefusesStaysOnScreenAndIsSavedLater() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "RascMeetingSessionTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appending(path: "rasc.sqlite")
        let repository = try NoteRepository(databaseURL: url)
        let (defaults, cleanupDefaults) = makeIsolatedDefaults()
        defer { cleanupDefaults() }
        func run(_ sql: String) {
            var handle: OpaquePointer?
            #expect(sqlite3_open(url.path, &handle) == SQLITE_OK)
            sqlite3_busy_timeout(handle, 5_000)
            #expect(sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK)
            sqlite3_close(handle)
        }
        let capture = FakeMeetingAudioCapture()
        let session = makeSession(repository, defaults, capture: capture, decoder: FakeMeetingDecoder(others: ["Kept anyway."]))
        #expect(await session.startAndWait())
        run("CREATE TRIGGER refuse BEFORE INSERT ON meeting_segments BEGIN SELECT RAISE(ABORT, 'full'); END")
        capture.enqueue(speech(.others))
        #expect(await waitUntil { session.transcriptLines.count == 1 })
        let noteID = try #require(session.activeNoteID)
        #expect(try await repository.fetchMeetingSegments(noteID: noteID).isEmpty)
        run("DROP TRIGGER refuse")
        #expect(await session.stopAndWait()?.transcriptLines.map(\.text) == ["Kept anyway."])
        #expect(try await repository.fetchMeetingSegments(noteID: noteID).map(\.text) == ["Kept anyway."])
    }

    @Test
    @MainActor
    func aLineIsCorrectedOnScreenAndOnDiskOnceTheNextOneIsHeard() async throws {
        let (repository, cleanupRepo) = try makeIsolatedRepository()
        defer { cleanupRepo() }
        let (defaults, cleanupDefaults) = makeIsolatedDefaults()
        defer { cleanupDefaults() }
        let capture = FakeMeetingAudioCapture()
        let decoder = FakeMeetingDecoder(others: ["Come on", "vocês estão?"], you: ["Tudo bem."])
        await decoder.setRevisions(["Como"])
        let session = makeSession(repository, defaults, capture: capture, decoder: decoder)
        #expect(await session.startAndWait())
        let noteID = try #require(session.activeNoteID)

        capture.enqueue(speech(.others))
        #expect(await waitUntil { session.transcriptLines.map(\.text) == ["Come on"] })
        let first = try #require(session.transcriptLines.first?.id)
        capture.enqueue(speech(.others))
        #expect(await waitUntil { session.transcriptLines.map(\.text) == ["Como", "vocês estão?"] })
        #expect(session.transcriptLines.first?.id == first)
        #expect(try await repository.fetchMeetingSegments(noteID: noteID).map(\.text) == ["Como", "vocês estão?"])

        // The other track has its own conversation.
        capture.enqueue(speech(.you, hostTimeNs: 5_120_000_000))
        #expect(await waitUntil { session.transcriptLines.count == 3 })
        #expect(session.transcriptLines.last?.speaker == .you)
        #expect(await decoder.earlierCounts == [0, 1, 0])
        _ = await session.stopAndWait()
    }

    @Test
    @MainActor
    func stoppingAnUntouchedMeetingDiscardsItsNoteRecoverably() async throws {
        let (repository, cleanupRepo) = try makeIsolatedRepository()
        defer { cleanupRepo() }
        let (defaults, cleanupDefaults) = makeIsolatedDefaults()
        defer { cleanupDefaults() }
        let session = makeSession(repository, defaults, capture: FakeMeetingAudioCapture())

        #expect(await session.startAndWait())
        let noteID = try #require(session.activeNoteID)
        #expect(await session.stopAndWait() == nil)

        #expect(session.state == .idle)
        #expect(session.activeNoteID == nil)
        #expect(try await repository.fetch(id: noteID) == nil)
    }

    @Test
    @MainActor
    func discardingTheActiveNoteStopsCaptureOnSpeech() async throws {
        let (repository, cleanupRepo) = try makeIsolatedRepository()
        defer { cleanupRepo() }
        let (defaults, cleanupDefaults) = makeIsolatedDefaults()
        defer { cleanupDefaults() }
        let capture = FakeMeetingAudioCapture()
        let session = makeSession(
            repository, defaults, capture: capture,
            decoder: FakeMeetingDecoder(others: ["Still talking."])
        )

        #expect(await session.startAndWait())
        _ = try await repository.delete(id: try #require(session.activeNoteID))
        capture.enqueue(speech(.others))

        #expect(await waitUntil { session.state == .idle })
        #expect(capture.stopCount == 1)
    }

    @Test
    @MainActor
    func discardingTheActiveNoteStopsCaptureInSilence() async throws {
        let (repository, cleanupRepo) = try makeIsolatedRepository()
        defer { cleanupRepo() }
        let (defaults, cleanupDefaults) = makeIsolatedDefaults()
        defer { cleanupDefaults() }
        let capture = FakeMeetingAudioCapture()
        let session = makeSession(repository, defaults, capture: capture, tickInterval: .milliseconds(20))

        #expect(await session.startAndWait())
        _ = try await repository.delete(id: try #require(session.activeNoteID))

        #expect(await waitUntil { session.state == .idle })
        #expect(capture.stopCount == 1)
    }

    @Test
    @MainActor
    func voiceRecordingKeepsItsWordsOutOfTheMeeting() async throws {
        let (repository, cleanupRepo) = try makeIsolatedRepository()
        defer { cleanupRepo() }
        let (defaults, cleanupDefaults) = makeIsolatedDefaults()
        defer { cleanupDefaults() }
        let capture = FakeMeetingAudioCapture()
        let decoder = FakeMeetingDecoder(you: ["Dictated elsewhere."])
        let session = makeSession(repository, defaults, capture: capture, decoder: decoder)
        session.isVoiceRecording = { true }

        #expect(await session.startAndWait())
        let noteID = try #require(session.activeNoteID)
        try await repository.update(id: noteID, content: "keep")
        capture.enqueue(speech(.you))
        await session.drainAndProcessNow()
        _ = await session.stopAndWait()

        #expect(await decoder.decodeCalls.isEmpty)
        #expect(try await repository.fetchMeetingSegments(noteID: noteID).isEmpty)
    }

    @Test
    @MainActor
    func systemAudioClearsDenialAndCaptureWarnings() async throws {
        let (repository, cleanupRepo) = try makeIsolatedRepository()
        defer { cleanupRepo() }
        let (defaults, cleanupDefaults) = makeIsolatedDefaults()
        defer { cleanupDefaults() }
        let capture = FakeMeetingAudioCapture()
        let session = makeSession(repository, defaults, capture: capture)
        #expect(await session.startAndWait())

        capture.emit(.systemAudioDenied)
        #expect(await waitUntil { session.isSystemAudioDenied })
        capture.setMetrics(MeetingAudioCaptureMetrics(
            micRMS: 0, systemRMS: 0.2, micSampleRate: 16_000, systemSampleRate: 16_000,
            systemRateChanges: 0, micOverflows: 0, systemOverflows: 0,
            micDeviceChanges: 0, outputDeviceChanges: 0, aecActive: true
        ))
        #expect(await waitUntil { !session.isSystemAudioDenied })
        #expect(session.permissionStatus.systemAudio == .granted)

        capture.emit(.warning(code: "mic_restart_failed"))
        #expect(await waitUntil { session.captureWarning == .microphoneLost })
        // Audio from before the failure is still in the buffer; only new audio proves recovery.
        capture.enqueue(speech(.you))
        capture.enqueue(speech(.you, hostTimeNs: MeetingHostTimeClock.nowNs()))
        #expect(await waitUntil { session.captureWarning == nil })

        capture.emit(.warning(code: "system_tap_restart_failed"))
        #expect(await waitUntil { session.captureWarning == .systemAudioLost })
        capture.enqueue(speech(.others))
        #expect(await waitUntil { capture.pendingChunkCount == 0 })
        // Cycles are serialized, so taking a second chunk means the first was handled.
        capture.enqueue(speech(.others))
        #expect(await waitUntil { capture.pendingChunkCount == 0 })
        #expect(session.captureWarning == .systemAudioLost)
        capture.enqueue(speech(.others, hostTimeNs: MeetingHostTimeClock.nowNs()))
        #expect(await waitUntil { session.captureWarning == nil })
        _ = await session.stopAndWait()
    }

    // MARK: - Release Behaviour

    @MainActor
    private func makeControlled(
        _ repository: NoteRepository,
        _ defaults: UserDefaults,
        capture: FakeMeetingAudioCapture,
        decoder: any MeetingTranscriptDecoding = FakeMeetingDecoder(),
        clock: TickBox = TickBox(),
        date: ClockBox = ClockBox(Date(timeIntervalSince1970: 1_750_000_000)),
        sleep: NotificationCenter = NotificationCenter(),
        maxDurationSeconds: Int = MeetingUIConstants.maxDurationSeconds,
        youDeferralMs: Int = 0,
        tickInterval: Duration = .milliseconds(20)
    ) -> MeetingSession {
        MeetingSession(
            repository: repository,
            makeCapture: { capture },
            decoder: decoder,
            defaults: defaults,
            microphonePermissionProvider: { .authorized },
            transcriberConfig: MeetingTranscriber.Config(youDeferralMs: youDeferralMs),
            dictionaryLookupProvider: { _ in { _ in false } },
            drainInterval: .milliseconds(20),
            tickInterval: tickInterval,
            maxDurationSeconds: maxDurationSeconds,
            usesNotchSurface: false,
            listensToMemoryPressure: false,
            nowProvider: { date.now() },
            clockProvider: { clock.now() },
            sleepNotifications: sleep
        )
    }

    /// The pause may still read its last words after the microphone is reopened, but only once: a
    /// second read is the new loop's.
    @MainActor
    private func listeningAgain(_ capture: FakeMeetingAudioCapture, starts: Int = 2) async {
        #expect(await waitUntil { capture.startCount == starts && capture.drainsSinceStart >= 2 })
    }

    @Test
    @MainActor
    func refusedLinesAreSaidSoAndSavedAsSoonAsTheDatabaseTakesThem() async throws {
        let database = try RefusingDatabase()
        defer { database.cleanUp() }
        let (defaults, cleanup) = makeIsolatedDefaults()
        defer { cleanup() }
        let capture = FakeMeetingAudioCapture()
        let session = makeControlled(database.repository, defaults, capture: capture, decoder: FakeMeetingDecoder(others: ["Kept."]))
        #expect(await session.startAndWait())
        let noteID = try #require(session.activeNoteID)
        database.refuse()
        capture.enqueue(speech(.others))
        #expect(await waitUntil { session.captureWarning == .notSaving })
        database.accept()
        // No further speech: the retry alone has to do it.
        #expect(await waitUntil { session.captureWarning == nil })
        #expect(try await database.repository.fetchMeetingSegments(noteID: noteID).map(\.text) == ["Kept."])
        _ = await session.stopAndWait()
    }

    @Test
    @MainActor
    func linesStillRefusedAtStopStayOnScreenUntilTheyCanBeSaved() async throws {
        let database = try RefusingDatabase()
        defer { database.cleanUp() }
        let (defaults, cleanup) = makeIsolatedDefaults()
        defer { cleanup() }
        let capture = FakeMeetingAudioCapture()
        let session = makeControlled(database.repository, defaults, capture: capture, decoder: FakeMeetingDecoder(others: ["Kept."]))
        #expect(await session.startAndWait())
        let noteID = try #require(session.activeNoteID)
        database.refuse()
        capture.enqueue(speech(.others))
        #expect(await waitUntil { session.transcriptLines.count == 1 })

        let postCall = await session.stopAndWait()
        #expect(postCall?.transcriptLines.map(\.text) == ["Kept."])
        #expect(session.state == .failed(MeetingCopy.transcriptNotSaved))
        #expect(session.hasUnsavedLines)
        #expect(session.transcriptLines.map(\.text) == ["Kept."])
        // Starting over must not drop them.
        session.requestStart()
        #expect(await session.retrySaving() == false)
        #expect(session.transcriptLines.map(\.text) == ["Kept."])
        #expect(capture.startCount == 1)

        database.accept()
        #expect(await session.retrySaving())
        #expect(session.state == .saved)
        #expect(!session.hasUnsavedLines)
        #expect(try await database.repository.fetchMeetingSegments(noteID: noteID).map(\.text) == ["Kept."])
    }

    @Test
    @MainActor
    func repeatedDecodeFailureWarnsAndAMeetingThatFailedIsNeverDiscarded() async throws {
        let (repository, cleanupRepo) = try makeIsolatedRepository()
        defer { cleanupRepo() }
        let (defaults, cleanup) = makeIsolatedDefaults()
        defer { cleanup() }
        let capture = FakeMeetingAudioCapture()
        let decoder = ScriptedDecoder(failing: true)
        let session = makeControlled(repository, defaults, capture: capture, decoder: decoder)
        #expect(await session.startAndWait())
        let noteID = try #require(session.activeNoteID)
        // One chunk with silence enough to end the utterance wherever the frames fall.
        let utterance = MeetingAudioChunk(
            track: .others, samples: toneSamples(durationMs: 1_200) + silenceSamples(durationMs: 1_500),
            startHostTimeNs: 0, sampleRate: 16_000
        )
        for index in 1...3 {
            capture.enqueue(utterance)
            #expect(await waitUntil { await decoder.attempts >= index * 2 })
        }
        #expect(await waitUntil { session.captureWarning == .notTranscribing })

        await decoder.setFailing(false)
        capture.enqueue(utterance)
        #expect(await waitUntil { session.captureWarning == nil && session.transcriptLines.count == 1 })
        _ = await session.stopAndWait()

        await decoder.setFailing(true)
        #expect(await session.startAndWait())
        let silentID = try #require(session.activeNoteID)
        #expect(silentID != noteID)
        capture.enqueue(speech(.others))
        #expect(await session.stopAndWait() != nil)
        #expect(session.state == .saved)
        #expect(session.endedWithFailedTranscription)
        #expect(try await repository.fetch(id: silentID) != nil)
    }

    /// A meeting whose model is still loading, with the microphone open and one utterance heard.
    @MainActor
    private func whileLoading(
        saying words: Bool = true, sleep: NotificationCenter = NotificationCenter(), failingLoads: Int = 0,
        _ body: (MeetingSession, FakeMeetingAudioCapture, ScriptedDecoder, NoteRepository) async throws -> Void
    ) async throws {
        let (repository, cleanupRepo) = try makeIsolatedRepository()
        defer { cleanupRepo() }
        let (defaults, cleanup) = makeIsolatedDefaults()
        defer { cleanup() }
        let capture = FakeMeetingAudioCapture()
        let decoder = ScriptedDecoder(holdsAcquire: true)
        await decoder.failLoads(failingLoads)
        let session = makeControlled(repository, defaults, capture: capture, decoder: decoder, sleep: sleep)
        session.requestStart()
        #expect(await waitUntil { await decoder.isHolding })
        #expect(session.state == .recording)
        #expect(capture.startCount == 1)
        if words {
            capture.enqueue(speech(.others))
            #expect(await waitUntil { capture.pendingChunkCount == 0 })
        }
        #expect(await decoder.attempts == 0)
        try await body(session, capture, decoder, repository)
    }

    @Test
    @MainActor
    func wordsSaidWhileTheModelLoadsAreInTheTranscript() async throws {
        try await whileLoading { session, _, decoder, repository in
            await decoder.open()
            #expect(await waitUntil { session.transcriptLines.map(\.text) == ["Words."] })
            let first = try #require(session.transcriptLines.first)
            #expect(first.startMilliseconds < 500)
            let noteID = try #require(session.activeNoteID)
            #expect(try await repository.fetchMeetingSegments(noteID: noteID).map(\.text) == ["Words."])
            _ = await session.stopAndWait()
        }
    }

    /// A crash or a power cut while the model loads must not take the notes with it.
    @Test
    @MainActor
    func theMeetingAndItsNotesAreSavedBeforeTheModelHasLoaded() async throws {
        try await whileLoading { session, _, decoder, repository in
            #expect(await waitUntil { session.activeNoteID != nil })
            #expect(session.isLoadingModel)
            session.setOwnNotes("Ask about the budget")
            await session.flushOwnNotes()
            let noteID = try #require(session.activeNoteID)
            #expect(try await repository.fetchMeeting(noteID: noteID)?.notes == "Ask about the budget")
            await decoder.open()
            #expect(await waitUntil { session.transcriptLines.count == 1 })
            #expect(!session.isLoadingModel)
            _ = await session.stopAndWait()
        }
    }

    @Test(arguments: [false, true])
    @MainActor
    func aDatabaseThatRefusesTheMeetingAtFirstLosesNoWords(stopsEarly: Bool) async throws {
        let database = try RefusingDatabase()
        defer { database.cleanUp() }
        let (defaults, cleanup) = makeIsolatedDefaults()
        defer { cleanup() }
        let capture = FakeMeetingAudioCapture()
        // Rasc gives up after 60 ticks, which must not pass before `accept()` on a busy machine.
        let session = makeControlled(
            database.repository, defaults, capture: capture, decoder: ScriptedDecoder(), tickInterval: .milliseconds(250)
        )
        database.refuse("meetings")
        #expect(await session.startAndWait())
        #expect(session.activeNoteID == nil)
        #expect(session.captureWarning == .notSaving)
        capture.enqueue(speech(.others))
        #expect(await waitUntil { capture.pendingChunkCount == 0 })
        database.accept()
        if !stopsEarly {
            #expect(await waitUntil { session.transcriptLines.map(\.text) == ["Words."] })
            #expect(session.captureWarning == nil)
        }
        _ = await session.stopAndWait()
        #expect(session.state == .saved)
        let noteID = try #require(session.activeNoteID)
        #expect(try await database.repository.fetchMeetingSegments(noteID: noteID).map(\.text) == ["Words."])
    }

    @Test
    @MainActor
    func aMeetingThatEndsUnheardSaysWhatWasNotHeard() async throws {
        let (repository, cleanupRepo) = try makeIsolatedRepository()
        defer { cleanupRepo() }
        let (defaults, cleanup) = makeIsolatedDefaults()
        defer { cleanup() }
        let capture = FakeMeetingAudioCapture()
        let session = makeControlled(repository, defaults, capture: capture, decoder: ScriptedDecoder())
        #expect(await session.startAndWait())
        capture.emit(.systemAudioDenied)
        #expect(await waitUntil { session.isSystemAudioDenied })
        _ = await session.stopAndWait()
        #expect(session.state == .idle)
        #expect(session.unheardSource == .others)
        #expect(await session.startAndWait())
        #expect(session.unheardSource == nil)
        _ = await session.stopAndWait()
        #expect(session.unheardSource == nil)
    }

    @Test
    func errorsShownToSomeoneAreInPlainWords() {
        for error in [MeetingAudioCaptureError.microphoneUnavailable("OSStatus -10851"), .systemTapFailed("OSStatus 560947818")] {
            #expect(!error.localizedDescription.contains("OSStatus"))
        }
    }

    @Test
    @MainActor
    func wordsHeardBeforeAPauseAreReadOnceTheModelHasLoaded() async throws {
        try await whileLoading { session, capture, decoder, _ in
            session.pause()
            #expect(capture.stopCount == 1)
            await decoder.open()
            #expect(await waitUntil { session.transcriptLines.map(\.text) == ["Words."] })
            #expect(session.isPaused)
            _ = await session.stopAndWait()
        }
    }

    @Test(arguments: [MeetingEndReason.stopped, .sleep])
    @MainActor
    func stoppingWhileTheModelLoadsClosesTheMicrophoneAtOnceAndKeepsTheWords(reason: MeetingEndReason) async throws {
        let center = NotificationCenter()
        try await whileLoading(sleep: center) { session, capture, decoder, repository in
            if reason == .sleep {
                center.post(name: MeetingAudioCapture.sleepNotification, object: nil)
            } else {
                session.stop()
            }
            #expect(await waitUntil { capture.stopCount == 1 && session.state == .finishing })
            #expect(await decoder.isHolding)
            await decoder.open()
            #expect(await waitUntil { session.state == .saved })
            #expect(session.endReason == reason)
            #expect(session.transcriptLines.map(\.text) == ["Words."])
            let noteID = try #require(session.activeNoteID)
            #expect(try await repository.fetchMeetingSegments(noteID: noteID).count == 1)
            #expect(capture.stopCount == 1)
        }
    }

    @Test
    @MainActor
    func sleepWhileTheModelLoadsLeavesNothingWhenNobodySpoke() async throws {
        let center = NotificationCenter()
        try await whileLoading(saying: false, sleep: center) { session, capture, decoder, repository in
            center.post(name: MeetingAudioCapture.sleepNotification, object: nil)
            #expect(await waitUntil { capture.stopCount == 1 })
            await decoder.open()
            #expect(await waitUntil { session.state == .idle })
            #expect(session.endReason == .sleep)
            let meetings = try await repository.fetchAllNonDeleted(scope: .meetings)
            #expect(meetings.isEmpty)
        }
    }

    @Test
    @MainActor
    func discardWhileTheModelLoadsCanBeUndone() async throws {
        try await whileLoading { session, capture, decoder, repository in
            session.setOwnNotes("Mine")
            session.discard()
            #expect(await waitUntil { capture.stopCount == 1 })
            await decoder.open()
            #expect(await waitUntil { session.lastDiscardReceipt != nil && session.state == .idle })
            let meetings = try await repository.fetchAllNonDeleted(scope: .meetings)
            #expect(meetings.isEmpty)
            let receipt = try #require(session.lastDiscardReceipt)
            _ = try await repository.restoreDiscard(receipt)
            let restored = try #require(try await repository.fetchAllNonDeleted(scope: .meetings).first)
            #expect(try await repository.fetchMeetingSegments(noteID: restored.id).map(\.text) == ["Words."])
            #expect(try await repository.fetchMeeting(noteID: restored.id)?.notes == "Mine")
        }
    }

    @Test
    @MainActor
    func aModelThatFailsOnceIsTriedAgainAndLosesNothing() async throws {
        try await whileLoading(failingLoads: 1) { session, _, decoder, _ in
            await decoder.open()
            #expect(await waitUntil { session.transcriptLines.map(\.text) == ["Words."] })
            #expect(await decoder.loads == 2)
            _ = await session.stopAndWait()
        }
    }

    @Test(arguments: [false, true])
    @MainActor
    func aModelThatCannotLoadStopsListeningAndSaysSo(whileStopping: Bool) async throws {
        try await whileLoading(failingLoads: 2) { session, capture, decoder, repository in
            session.setOwnNotes("Mine")
            if whileStopping {
                session.stop()
                #expect(await waitUntil { capture.stopCount == 1 })
            }
            await decoder.open()
            #expect(await waitUntil { session.state == .failed("Couldn't load the local speech model.") })
            _ = await session.stopAndWait()
            #expect(session.state == .failed("Couldn't load the local speech model."))
            #expect(capture.stopCount >= 1)
            let meetings = try await repository.fetchAllNonDeleted(scope: .meetings)
            #expect(meetings.isEmpty)
            // What was typed goes to the next try.
            #expect(session.ownNotes == "Mine")
            #expect(await session.startAndWait())
            #expect(await waitUntil {
                guard let id = session.activeNoteID else { return false }
                return (try? await repository.fetchMeeting(noteID: id))?.notes == "Mine"
            })
            _ = await session.stopAndWait()
        }
    }

    @Test(arguments: [false, true])
    @MainActor
    func aSoftVoiceIsInTheTranscriptWithHeadphones(reachesTheRoom: Bool) async throws {
        let (repository, cleanupRepo) = try makeIsolatedRepository()
        defer { cleanupRepo() }
        let (defaults, cleanup) = makeIsolatedDefaults()
        defer { cleanup() }
        let capture = FakeMeetingAudioCapture()
        var metrics = capture.metricsSnapshot()
        metrics.outputReachesTheRoom = reachesTheRoom
        capture.setMetrics(metrics)
        let session = makeControlled(repository, defaults, capture: capture, decoder: ScriptedDecoder())
        #expect(await session.startAndWait())
        capture.enqueue(MeetingAudioChunk(
            track: .you, samples: silenceSamples(durationMs: 512) + toneSamples(durationMs: 1_200, amplitude: 0.0035) + silenceSamples(durationMs: 1_500),
            startHostTimeNs: 0, sampleRate: 16_000
        ))
        _ = await session.stopAndWait()
        #expect(session.transcriptLines.map(\.text) == (reachesTheRoom ? [] : ["Words."]))
    }

    @Test
    @MainActor
    func aRefusedMicrophoneNeverLoadsTheModel() async throws {
        let (repository, cleanupRepo) = try makeIsolatedRepository()
        defer { cleanupRepo() }
        let (defaults, cleanup) = makeIsolatedDefaults()
        defer { cleanup() }
        let capture = FakeMeetingAudioCapture()
        capture.setStartError(.microphoneDenied)
        let decoder = ScriptedDecoder()
        let session = makeControlled(repository, defaults, capture: capture, decoder: decoder)
        #expect(await session.startAndWait() == false)
        #expect(session.state == .failed(MeetingAudioCaptureError.microphoneDenied.localizedDescription))
        #expect(await decoder.loads == 0)
    }

    @Test
    @MainActor
    func pausingClosesTheMicrophoneAndTheMeetingCarriesOnWithoutTheGap() async throws {
        let (repository, cleanupRepo) = try makeIsolatedRepository()
        defer { cleanupRepo() }
        let (defaults, cleanup) = makeIsolatedDefaults()
        defer { cleanup() }
        let capture = FakeMeetingAudioCapture()
        let clock = TickBox()
        let date = ClockBox(Date(timeIntervalSince1970: 1_750_000_000))
        let center = NotificationCenter()
        let session = makeControlled(
            repository, defaults, capture: capture,
            decoder: FakeMeetingDecoder(others: ["Before the pause.", "After the pause."]),
            clock: clock, date: date, sleep: center
        )
        #expect(await session.startAndWait())
        let noteID = try #require(session.activeNoteID)
        clock.advance(by: .seconds(10))
        date.advance(by: 10)
        #expect(await waitUntil { session.elapsedSeconds == 10 })
        // Still being said when the pause comes: no silence after it.
        capture.enqueue(MeetingAudioChunk(
            track: .others, samples: toneSamples(durationMs: 1_200), startHostTimeNs: 0, sampleRate: 16_000
        ))
        #expect(await waitUntil { capture.pendingChunkCount == 0 })

        session.pause()
        #expect(session.isPaused)
        #expect(session.state == .recording)
        #expect(capture.stopCount == 1)
        #expect(session.levels == .silent)
        #expect(await waitUntil { session.transcriptLines.map(\.text) == ["Before the pause."] })

        clock.advance(by: .seconds(3_600))
        date.advance(by: 3_600)
        center.post(name: MeetingAudioCapture.sleepNotification, object: nil)
        #expect(session.state == .recording)
        #expect(session.elapsedSeconds == 10)

        session.resume()
        await listeningAgain(capture)
        #expect(capture.startCount == 2)
        capture.enqueue(speech(.others, hostTimeNs: 3_700_000_000_000))
        #expect(await waitUntil { session.transcriptLines.count == 2 })
        // Meeting time, not wall time: the second utterance starts where the first track position was.
        let second = try #require(session.transcriptLines.dropFirst().first)
        #expect(second.startMilliseconds >= 1_000 && second.startMilliseconds < 3_000)
        clock.advance(by: .seconds(5))
        date.advance(by: 5)
        #expect(await waitUntil { session.elapsedSeconds == 15 })

        let postCall = try #require(await session.stopAndWait())
        #expect(postCall.durationSeconds == 15)
        #expect(postCall.transcriptLines.map(\.text) == ["Before the pause.", "After the pause."])
        #expect(try await repository.fetchMeetingSegments(noteID: noteID).count == 2)
    }

    @Test
    @MainActor
    func quickPauseResumeAndStopLeaveNoMicrophoneOpen() async throws {
        let (repository, cleanupRepo) = try makeIsolatedRepository()
        defer { cleanupRepo() }
        let (defaults, cleanup) = makeIsolatedDefaults()
        defer { cleanup() }
        let capture = FakeMeetingAudioCapture()
        let session = makeControlled(repository, defaults, capture: capture)
        #expect(await session.startAndWait())
        session.pause()
        session.resume()
        session.pause()
        session.resume()
        #expect(await waitUntil { capture.startCount >= 2 })
        session.pause()
        session.resume()
        _ = await session.stopAndWait()
        #expect(!session.state.isActive)
        #expect(!session.isPaused)
        // Every microphone that was opened was closed again.
        #expect(capture.stopCount >= capture.startCount)

        #expect(await session.startAndWait())
        session.pause()
        _ = await session.stopAndWait()
        #expect(!session.state.isActive)
    }

    @Test
    @MainActor
    func aResumeThatFailsStaysPausedAndKeepsTheTranscript() async throws {
        let (repository, cleanupRepo) = try makeIsolatedRepository()
        defer { cleanupRepo() }
        let (defaults, cleanup) = makeIsolatedDefaults()
        defer { cleanup() }
        let capture = FakeMeetingAudioCapture()
        let session = makeControlled(repository, defaults, capture: capture, decoder: FakeMeetingDecoder(others: ["Kept."]))
        #expect(await session.startAndWait())
        capture.enqueue(speech(.others))
        #expect(await waitUntil { session.transcriptLines.count == 1 })
        session.pause()
        capture.setStartError(.microphoneDenied)
        session.resume()
        #expect(await waitUntil { session.captureWarning == .microphoneLost })
        #expect(session.isPaused)
        #expect(session.state == .recording)
        #expect(session.transcriptLines.map(\.text) == ["Kept."])

        capture.setStartError(nil)
        session.resume()
        #expect(await waitUntil { capture.startCount == 3 && !session.isPaused && session.captureWarning == nil })
        _ = await session.stopAndWait()
    }

    @Test
    @MainActor
    func theTimeLimitCountsOnlyRecordedTimeAndSaysWhy() async throws {
        let (repository, cleanupRepo) = try makeIsolatedRepository()
        defer { cleanupRepo() }
        let (defaults, cleanup) = makeIsolatedDefaults()
        defer { cleanup() }
        let capture = FakeMeetingAudioCapture()
        let clock = TickBox()
        let session = makeControlled(
            repository, defaults, capture: capture, decoder: FakeMeetingDecoder(others: ["Kept."]),
            clock: clock, maxDurationSeconds: 100
        )
        #expect(await session.startAndWait())
        capture.enqueue(speech(.others))
        #expect(await waitUntil { session.transcriptLines.count == 1 })
        session.pause()
        clock.advance(by: .seconds(1_000))
        session.resume()
        await listeningAgain(capture)
        clock.advance(by: .seconds(50))
        #expect(await waitUntil { session.elapsedSeconds == 50 })
        #expect(session.state == .recording)
        clock.advance(by: .seconds(50))
        #expect(await waitUntil { session.state == .saved })
        #expect(session.endReason == .timeLimit)
    }

    @Test
    @MainActor
    func theMeetingEndsWhenStopIsAskedForNotWhenDecodingFinishes() async throws {
        let (repository, cleanupRepo) = try makeIsolatedRepository()
        defer { cleanupRepo() }
        let (defaults, cleanup) = makeIsolatedDefaults()
        defer { cleanup() }
        let capture = FakeMeetingAudioCapture()
        let date = ClockBox(Date(timeIntervalSince1970: 1_750_000_000))
        let decoder = ScriptedDecoder()
        // The Mac sleeps for eight hours while the last words are read.
        await decoder.setOnDecode { date.advance(by: 8 * 3_600) }
        let session = makeControlled(repository, defaults, capture: capture, decoder: decoder, date: date)
        #expect(await session.startAndWait())
        capture.enqueue(MeetingAudioChunk(
            track: .others, samples: toneSamples(durationMs: 1_200), startHostTimeNs: 0, sampleRate: 16_000
        ))
        date.advance(by: 1_800)
        let postCall = try #require(await session.stopAndWait())
        #expect(postCall.durationSeconds == 1_800)
        #expect(session.endReason == .stopped)
    }

    @Test
    @MainActor
    func typedNotesAreSavedAsTheyGoAndKeepAMeetingWithoutWords() async throws {
        let (repository, cleanupRepo) = try makeIsolatedRepository()
        defer { cleanupRepo() }
        let (defaults, cleanup) = makeIsolatedDefaults()
        defer { cleanup() }
        let capture = FakeMeetingAudioCapture()
        let decoder = ScriptedDecoder(holdsAcquire: true)
        let session = makeControlled(repository, defaults, capture: capture, decoder: decoder)
        session.requestStart()
        #expect(await waitUntil { await decoder.isHolding })
        session.setOwnNotes("Typed while starting")
        session.nameSpeaker(MeetingSpeakers.everyoneElse, as: "Sam")
        await decoder.open()
        #expect(await waitUntil { session.activeNoteID != nil })
        let noteID = try #require(session.activeNoteID)
        #expect(await waitUntil { (try? await repository.fetchMeeting(noteID: noteID))?.notes == "Typed while starting" })
        #expect(await waitUntil {
            (try? await repository.fetchMeetingSpeakers(noteID: noteID))?.names[MeetingSpeakers.everyoneElse] == "Sam"
        })

        session.setOwnNotes("Typed later")
        #expect(await waitUntil { (try? await repository.fetchMeeting(noteID: noteID))?.notes == "Typed later" })
        // Stop does not wait for the typing to pause.
        session.setOwnNotes("Typed just before Stop")
        #expect(await session.stopAndWait() != nil)
        #expect(session.state == .saved)
        #expect(try await repository.fetchMeeting(noteID: noteID)?.notes == "Typed just before Stop")
        #expect(try await repository.fetch(id: noteID) != nil)
    }

    @Test
    @MainActor
    func eachNoteRemembersTheMeetingTimeWhichStandsStillWhilePaused() async throws {
        let (repository, cleanupRepo) = try makeIsolatedRepository()
        defer { cleanupRepo() }
        let (defaults, cleanup) = makeIsolatedDefaults()
        defer { cleanup() }
        let clock = TickBox()
        let decoder = ScriptedDecoder(holdsAcquire: true)
        let session = makeControlled(repository, defaults, capture: FakeMeetingAudioCapture(), decoder: decoder, clock: clock)
        session.setOwnNotes("before")
        session.requestStart()
        // The meeting is already being heard while the speech model loads, so its time runs.
        #expect(await waitUntil { await decoder.isHolding })
        #expect(await waitUntil { session.state == .recording })
        clock.advance(by: .seconds(60))
        session.setOwnNotes("before\nfirst")
        await decoder.open()
        #expect(await waitUntil { session.activeNoteID != nil })
        clock.advance(by: .seconds(30))
        session.pause()
        clock.advance(by: .seconds(600))
        session.setOwnNotes("before\nfirst\npaused")
        session.resume()
        clock.advance(by: .seconds(10))
        session.setOwnNotes("before\nfirst\npaused\nafter")
        let times = session.writtenNotes.times
        // Resuming waits for the microphone to open again, and the time stands still until then.
        #expect(times[0] == nil)
        #expect(times[1] == 60_000)
        #expect(times[2] == 90_000)
        #expect((90_000...100_000).contains(try #require(times[3])))
        let noteID = try #require(session.activeNoteID)
        #expect(await session.stopAndWait() != nil)
        #expect(try await repository.fetchMeetingNotes(noteID: noteID) == session.writtenNotes)
        // Written once the meeting is over.
        session.setOwnNotes("before\nfirst\npaused\nafter\nlater")
        #expect(session.writtenNotes.times == times + [nil])
        // The next meeting starts with nothing.
        #expect(await session.startAndWait())
        #expect(session.writtenNotes == MeetingNotes())
        _ = await session.stopAndWait()
    }

    @Test
    @MainActor
    func discardStopsAtOnceAndCanBeUndone() async throws {
        let (repository, cleanupRepo) = try makeIsolatedRepository()
        defer { cleanupRepo() }
        let (defaults, cleanup) = makeIsolatedDefaults()
        defer { cleanup() }
        let capture = FakeMeetingAudioCapture()
        let session = makeControlled(repository, defaults, capture: capture, decoder: FakeMeetingDecoder(others: ["Kept."]))
        #expect(await session.startAndWait())
        let noteID = try #require(session.activeNoteID)
        capture.enqueue(speech(.others))
        #expect(await waitUntil { session.transcriptLines.count == 1 })
        session.setOwnNotes("Mine")

        session.discard()
        #expect(await waitUntil { session.state == .idle })
        #expect(capture.stopCount == 1)
        #expect(await waitUntil { session.lastDiscardReceipt != nil && session.activeNoteID == nil })
        #expect(try await repository.fetch(id: noteID) == nil)

        _ = try await repository.restoreDiscard(try #require(session.lastDiscardReceipt))
        #expect(try await repository.fetchMeetingSegments(noteID: noteID).map(\.text) == ["Kept."])
        #expect(try await repository.fetchMeeting(noteID: noteID)?.notes == "Mine")
    }

    @Test(arguments: [false, true])
    @MainActor
    func discardingTheRunningMeetingFromHomeCanBringBackItsLastWords(inASelection: Bool) async throws {
        let (repository, cleanupRepo) = try makeIsolatedRepository()
        defer { cleanupRepo() }
        let (defaults, cleanup) = makeIsolatedDefaults()
        defer { cleanup() }
        let (earlier, _) = try await repository.createMeetingNote(
            startedAt: Date(timeIntervalSince1970: 1_740_000_000), initialText: "Earlier"
        )
        let capture = FakeMeetingAudioCapture()
        let session = makeControlled(repository, defaults, capture: capture, decoder: FakeMeetingDecoder(others: ["Last words."]))
        let window = MeetingWindowModel(session: session, repository: repository, defaults: defaults)
        let home = HomeSession(repository: repository, discardLiveMeeting: { id in
            await AppDelegate.discard(id, liveIn: session, shownBy: window)
        })
        #expect(await session.startAndWait())
        let noteID = try #require(session.activeNoteID)
        home.browseView = .meetings
        await home.reloadImmediately()
        capture.enqueue(speech(.others))
        session.setOwnNotes("Mine")

        if inASelection {
            home.selectAllVisible()
            #expect(try await home.discardSelected().count == 2)
        } else {
            try await home.discardNote(id: noteID)
        }
        #expect(session.state == .idle)
        #expect(capture.stopCount == 1)
        #expect(window.didDiscardLive)
        #expect(home.displayedNotes.map(\.id) == (inASelection ? [] : [earlier.id]))

        await home.undoDiscard()
        #expect(home.actionErrorMessage == nil)
        #expect(home.displayedNotes.map(\.id) == [noteID, earlier.id])
        #expect(try await repository.fetchMeetingSegments(noteID: noteID).map(\.text) == ["Last words."])
        #expect(try await repository.fetchMeeting(noteID: noteID)?.notes == "Mine")
        #expect(try await repository.fetchMeeting(noteID: noteID)?.endedAt != nil)
    }

    @Test
    @MainActor
    func discardingAnotherMeetingFromHomeLeavesTheRunningOneAlone() async throws {
        let (repository, cleanupRepo) = try makeIsolatedRepository()
        defer { cleanupRepo() }
        let (defaults, cleanup) = makeIsolatedDefaults()
        defer { cleanup() }
        let (earlier, _) = try await repository.createMeetingNote(initialText: "Earlier")
        let session = makeControlled(repository, defaults, capture: FakeMeetingAudioCapture())
        let home = HomeSession(repository: repository, discardLiveMeeting: { id in
            await AppDelegate.discard(id, liveIn: session, shownBy: nil)
        })
        #expect(await session.startAndWait())
        try await home.discardNote(id: earlier.id)
        #expect(session.state == .recording)
        #expect(try await repository.fetch(id: earlier.id) == nil)
        // Once it is saved, the last meeting is one like the others.
        let noteID = try #require(session.activeNoteID)
        _ = try await repository.setMeetingNotes("Mine", noteID: noteID)
        _ = await session.stopAndWait()
        #expect(session.state == .saved)
        try await home.discardNote(id: noteID)
        #expect(try await repository.fetch(id: noteID) == nil)
    }

    @Test
    @MainActor
    func discardWhileSavingStillDiscardsAndKeepsTheLastWordsForUndo() async throws {
        let (repository, cleanupRepo) = try makeIsolatedRepository()
        defer { cleanupRepo() }
        let (defaults, cleanup) = makeIsolatedDefaults()
        defer { cleanup() }
        let capture = FakeMeetingAudioCapture()
        let session = makeControlled(repository, defaults, capture: capture, decoder: FakeMeetingDecoder(others: ["Last words."]))
        #expect(await session.startAndWait())
        let noteID = try #require(session.activeNoteID)
        capture.enqueue(speech(.others))
        // Stop and Discard one after the other, with the words still unread.
        session.stop()
        session.discard()
        #expect(await waitUntil { session.lastDiscardReceipt != nil && session.state == .idle })
        #expect(try await repository.fetch(id: noteID) == nil)
        _ = try await repository.restoreDiscard(try #require(session.lastDiscardReceipt))
        #expect(try await repository.fetchMeetingSegments(noteID: noteID).map(\.text) == ["Last words."])
    }

    @Test
    @MainActor
    func discardRightAfterStopWhileStartingDiscardsTheNotesToo() async throws {
        let (repository, cleanupRepo) = try makeIsolatedRepository()
        defer { cleanupRepo() }
        let (defaults, cleanup) = makeIsolatedDefaults()
        defer { cleanup() }
        let session = makeControlled(repository, defaults, capture: FakeMeetingAudioCapture())
        session.requestStart()
        #expect(session.state == .preparing)
        session.setOwnNotes("Mine")
        session.stop()
        await Task.yield()
        session.discard()
        _ = await session.stopAndWait()
        #expect(session.state == .idle)
        let meetings = try await repository.fetchAllNonDeleted(scope: .meetings)
        #expect(meetings.isEmpty)
        // The answer must not reach the next meeting.
        #expect(await session.startAndWait())
        session.setOwnNotes("Next")
        _ = await session.stopAndWait()
        #expect(session.state == .saved)
    }

    @Test
    @MainActor
    func theCallsAppIsSavedWithTheMeetingThroughFirstRunConsent() async throws {
        let (repository, cleanupRepo) = try makeIsolatedRepository()
        defer { cleanupRepo() }
        let (defaults, cleanup) = makeIsolatedDefaults(consentAccepted: false)
        defer { cleanup() }
        let session = makeControlled(repository, defaults, capture: FakeMeetingAudioCapture())
        session.requestStart(callApp: "Zoom")
        #expect(session.state == .firstRunConsent)
        session.confirmFirstRunConsent()
        #expect(await waitUntil { session.activeNoteID != nil })
        let noteID = try #require(session.activeNoteID)
        #expect(try await repository.fetchMeeting(noteID: noteID)?.callApp == "Zoom")
        _ = await session.stopAndWait()
    }

    @Test
    @MainActor
    func aMicrophoneThatDeliversNothingIsSaidSoButAQuietRoomIsNot() async throws {
        let (repository, cleanupRepo) = try makeIsolatedRepository()
        defer { cleanupRepo() }
        let (defaults, cleanup) = makeIsolatedDefaults()
        defer { cleanup() }
        let capture = FakeMeetingAudioCapture()
        let clock = TickBox()
        let session = makeControlled(repository, defaults, capture: capture, clock: clock)
        capture.setMetrics(MeetingAudioCaptureMetrics(
            micRMS: 0, systemRMS: 0.05, micSampleRate: 16_000, systemSampleRate: 16_000, systemRateChanges: 0,
            micOverflows: 0, systemOverflows: 0, micDeviceChanges: 0, outputDeviceChanges: 0, aecActive: false
        ))
        func microphone(_ level: Float) -> MeetingAudioChunk {
            MeetingAudioChunk(
                track: .you, samples: [Float](repeating: level, count: 1_600), startHostTimeNs: 0, sampleRate: 16_000
            )
        }
        #expect(await session.startAndWait())
        capture.enqueue(microphone(0))
        #expect(await waitUntil { capture.pendingChunkCount == 0 })
        #expect(session.captureWarning == nil)
        clock.advance(by: .seconds(21))
        #expect(await waitUntil { session.captureWarning == .microphoneSilent })
        // The faintest room noise is enough.
        capture.enqueue(microphone(0.000_02))
        #expect(await waitUntil { session.captureWarning == nil })
        _ = await session.stopAndWait()

        #expect(await session.startAndWait())
        capture.enqueue(microphone(0.000_02))
        #expect(await waitUntil { capture.pendingChunkCount == 0 })
        clock.advance(by: .seconds(30))
        #expect(await waitUntil { session.elapsedSeconds >= 30 })
        await session.drainAndProcessNow()
        #expect(session.captureWarning == nil)
        _ = await session.stopAndWait()
    }

    @Test
    @MainActor
    func notesFromAStartThatFailedCarryOverWithoutTheirTimes() async throws {
        try await whileLoading(failingLoads: 2) { session, _, decoder, repository in
            session.setOwnNotes("written early")
            #expect(session.writtenNotes.times.first != .some(nil))
            await decoder.open()
            #expect(await waitUntil { if case .failed = session.state { true } else { false } })
            #expect(await session.startAndWait())
            #expect(session.writtenNotes == MeetingNotes(text: "written early"))
            let noteID = try #require(session.activeNoteID)
            _ = await session.stopAndWait()
            #expect(try await repository.fetchMeetingNotes(noteID: noteID) == MeetingNotes(text: "written early"))
            // They have their meeting now, so quitting makes no second copy.
            #expect(await session.keepNotesWithoutAMeeting())
            #expect(try await repository.fetchAllNonDeleted().count == 1)
        }
    }

    @Test
    @MainActor
    func quittingKeepsNotesOfAMeetingThatNeverStarted() async throws {
        try await whileLoading(failingLoads: 2) { session, _, decoder, repository in
            session.setOwnNotes("ask about January")
            await decoder.open()
            #expect(await waitUntil { if case .failed = session.state { true } else { false } })
            #expect(await session.keepNotesWithoutAMeeting())
            #expect(await session.keepNotesWithoutAMeeting())
            let kept = try await repository.fetchAllNonDeleted()
            #expect(kept.map(\.content) == ["ask about January"])
        }
    }

    /// Shutting down gives Rasc seconds, and the speech model may need more.
    @Test
    @MainActor
    func shuttingDownWhileTheModelLoadsKeepsTheNotes() async throws {
        try await whileLoading(saying: false) { session, _, decoder, repository in
            session.setOwnNotes("Budget approved: 40k")
            let stopping = Task { await session.stopAndWait() }
            #expect(await waitUntil { session.state == .finishing })
            #expect(await session.keepNotesWithoutAMeeting(cannotWait: true))
            // They are in the meeting already, so there is no second copy.
            let kept = try await repository.fetchAllNonDeleted()
            #expect(kept.count == 1)
            #expect(try await repository.fetchMeeting(noteID: #require(kept.first).id)?.notes == "Budget approved: 40k")
            await decoder.open()
            _ = await stopping.value
        }
    }

    /// The last lines are judged after the microphone has closed, when it can no longer tell.
    @Test
    @MainActor
    func headphonesStillCountForTheLastWordsBeforeStop() async throws {
        #expect(MeetingAudioCapture().metricsSnapshot().outputReachesTheRoom == nil)
        let (repository, cleanupRepo) = try makeIsolatedRepository()
        defer { cleanupRepo() }
        let (defaults, cleanup) = makeIsolatedDefaults()
        defer { cleanup() }
        let capture = FakeMeetingAudioCapture()
        var metrics = capture.metricsSnapshot()
        metrics.outputReachesTheRoom = false
        capture.setMetrics(metrics)
        let session = makeControlled(
            repository, defaults, capture: capture,
            decoder: FakeMeetingDecoder(others: ["They said this."], you: ["First thing.", "Soft reply."]), youDeferralMs: 2_000
        )
        #expect(await session.startAndWait())
        // The others talk for three seconds, with a quiet reply over them.
        capture.enqueue(MeetingAudioChunk(
            track: .you,
            samples: silenceSamples(durationMs: 1_024) + toneSamples(durationMs: 2_000) + silenceSamples(durationMs: 3_000)
                + toneSamples(durationMs: 1_500, amplitude: 0.05, freqHz: 517) + silenceSamples(durationMs: 1_500),
            startHostTimeNs: 1_000_000_000, sampleRate: 16_000
        ))
        capture.enqueue(MeetingAudioChunk(
            track: .others,
            samples: silenceSamples(durationMs: 5_000) + toneSamples(durationMs: 3_000, amplitude: 0.3, freqHz: 260) + silenceSamples(durationMs: 1_024),
            startHostTimeNs: 1_000_000_000, sampleRate: 16_000
        ))
        let drains = capture.drainsSinceStart
        #expect(await waitUntil { capture.pendingChunkCount == 0 && capture.drainsSinceStart > drains + 2 })
        metrics.outputReachesTheRoom = nil
        capture.setMetrics(metrics)
        _ = await session.stopAndWait()
        #expect(session.transcriptLines.filter { $0.speaker == .you }.map(\.text) == ["First thing.", "Soft reply."])
    }

    @Test
    @MainActor
    func stoppingWhilePausedShowsAtOnceThoughTheModelIsLoading() async throws {
        try await whileLoading { session, _, decoder, _ in
            session.pause()
            session.stop()
            #expect(await waitUntil { session.state == .finishing })
            #expect(await decoder.isHolding)
            await decoder.open()
            #expect(await waitUntil { session.state == .saved })
            #expect(session.transcriptLines.map(\.text) == ["Words."])
        }
    }
}
