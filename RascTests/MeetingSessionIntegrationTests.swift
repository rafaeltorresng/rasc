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
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    var onEvent: (@Sendable (MeetingAudioCaptureEvent) -> Void)? {
        get { state.withLock { $0.onEvent } }
        set { state.withLock { $0.onEvent = newValue } }
    }

    var pendingChunkCount: Int { state.withLock { $0.pendingChunks.count } }
    var startCount: Int { state.withLock { $0.startCount } }
    var stopCount: Int { state.withLock { $0.stopCount } }

    func start(aecEnabled: Bool) async throws {
        state.withLock { $0.startCount += 1 }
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
        return MeetingDecodedSegment(text: text, earlier: earlier.isEmpty ? [] : revisions)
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
        #expect(clock.correction(for: chunk(.you, at: 9_000)) == 0)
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
}
