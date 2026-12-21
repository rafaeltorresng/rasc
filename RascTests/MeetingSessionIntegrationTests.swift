import Foundation
import os
import Testing
@testable import Rasc
@testable import RascCore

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
            zeroFilledSystemBuffers: 0,
            micOverflows: 0,
            systemOverflows: 0,
            micDeviceChanges: 0,
            outputDeviceChanges: 0,
            silentTapAlertTriggered: false,
            isOutputRunningWhileZero: false,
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

    func release() async {
        releaseCount += 1
    }
}

private struct FakeMeetingShapeClient: MeetingShapeModelClient {
    let extractText: String
    let section: MeetingShapeSection

    func availability() async -> RascCore.MeetingShapeAvailability {
        .available
    }

    func extractWindow(transcriptText: String, windowIndex: Int, totalWindows: Int) async throws -> String {
        extractText
    }

    func reduce(notes: String, windowExtracts: [String]) async throws -> MeetingShapeSection {
        section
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

        var openedNoteIDs: [UUID] = []
        var receivedPostCall: MeetingPostCallInfo?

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
            nowProvider: { clock.now() },
            onOpenNote: { openedNoteIDs.append($0) },
            onPostCallReady: { receivedPostCall = $0 }
        )

        let started = await session.startAndWait()
        #expect(started)
        #expect(session.state == .recording)
        #expect(fakeCapture.startCount == 1)
        #expect(await fakeDecoder.acquireCount == 1)

        let noteID = try #require(session.activeNoteID)
        #expect(openedNoteIDs == [noteID])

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
        #expect(postCall.metadataLabel == "Meeting · 2 min")
        #expect(postCall.transcriptLines.count == 2)
        #expect(receivedPostCall == postCall)

        let finalizedRecord = try #require(await repository.fetchMeeting(noteID: noteID))
        #expect(finalizedRecord.endedAt != nil)
        #expect(finalizedRecord.duration == 125)

        // User notes remained untouched.
        let note = try #require(await repository.fetch(id: noteID))
        #expect(note.origin == .meeting)
        #expect(note.content == userNotes)

        // Reopening the saved meeting note reconstructs MeetingPostCallInfo cleanly.
        let reloaded = try #require(await session.loadPostCallInfo(for: noteID))
        #expect(reloaded.metadataLabel == "Meeting · 2 min")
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
    func silentTapDeniedSetsFlagImmediately() async throws {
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

        fakeCapture.emit(.silentTapDenied)
        let flagged = await waitUntil { session.isSystemAudioDenied }
        #expect(flagged)
        #expect(session.permissionStatus.systemAudio == .denied)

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
    func shapeMeetingPreservesNotesVerbatimDropsHallucinationsAndIsReversible() async throws {
        let (repository, cleanupRepo) = try makeIsolatedRepository()
        defer { cleanupRepo() }
        let (defaults, cleanupDefaults) = makeIsolatedDefaults(consentAccepted: true)
        defer { cleanupDefaults() }

        let originalNotes = "Raw notes:\n- talk with Ana about Q3 rollout\n"
        let (note, _) = try await repository.createMeetingNote(startedAt: Date(), initialText: originalNotes)
        _ = try await repository.appendMeetingSegment(
            noteID: note.id,
            track: .others,
            startMs: 1_000,
            endMs: 4_000,
            text: "Ana confirmed the Q3 rollout stays on schedule."
        )
        _ = try await repository.finalizeMeeting(noteID: note.id, endedAt: Date().addingTimeInterval(180))

        let fakeShapeClient = FakeMeetingShapeClient(
            extractText: "Ana confirmed the Q3 rollout stays on schedule.",
            section: MeetingShapeSection(
                summary: [
                    "Ana confirmed the Q3 rollout stays on schedule.",
                    "Zorgon promised 99999 servers tomorrow."
                ],
                decisions: ["Keep the Q3 rollout on schedule."],
                actionItems: ["GhostOwner: ship secret_token_xyz by 2099-01-01"],
                openQuestions: []
            )
        )

        let session = MeetingSession(
            repository: repository,
            makeCapture: { FakeMeetingAudioCapture() },
            decoder: FakeMeetingDecoder(),
            shapeService: MeetingShapeService(client: fakeShapeClient),
            defaults: defaults,
            microphonePermissionProvider: { .authorized },
            usesNotchSurface: false,
            listensToMemoryPressure: false
        )

        let outcome = await session.shapeMeeting(noteID: note.id, currentNotes: originalNotes)
        guard case let .preview(result, metadata, returnedOriginal) = outcome else {
            Issue.record("Expected preview outcome, got \(outcome)")
            return
        }

        #expect(returnedOriginal == originalNotes)
        #expect(result.decision == .changed)
        #expect(result.kind == .meeting)
        #expect(MeetingShapePlanner.preservesVerbatimNotes(originalNotes: originalNotes, in: result.text))
        #expect(!result.text.contains("Zorgon"))
        #expect(!result.text.contains("99999"))
        #expect(!result.text.contains("GhostOwner"))
        #expect(result.text.contains("Ana confirmed the Q3 rollout stays on schedule."))

        // Verify direct integration with ScratchpadSession's existing Refine preview + Undo / revision history.
        let scratchpad = ScratchpadSession(repository: repository, userDefaults: defaults)
        #expect(try await scratchpad.openNote(id: note.id))
        let draft = try #require(scratchpad.beginMeetingShape())
        scratchpad.presentMeetingShapeResult(
            result,
            metadata: metadata,
            for: draft.requestID,
            noteID: draft.noteID,
            expectedText: draft.text,
            expectedRevision: draft.revision
        )
        #expect(scratchpad.surface == .refinementPreview)

        // Note on disk must still be untouched before Accept.
        let beforeAccept = try #require(await repository.fetch(id: note.id))
        #expect(beforeAccept.content == originalNotes)

        let undoManager = UndoManager()
        try await scratchpad.acceptRefinement(undoManager: undoManager)
        #expect(scratchpad.surface == .editor)
        let afterAccept = try #require(await repository.fetch(id: note.id))
        #expect(afterAccept.content == result.text)

        let revisions = try await repository.refinementRevisions(for: note.id)
        #expect(revisions.count == 1)
        #expect(revisions[0].beforeContent == originalNotes)
        #expect(revisions[0].afterContent == result.text)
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
        decoder: FakeMeetingDecoder = FakeMeetingDecoder(),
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
    func stoppingAnUntouchedMeetingDiscardsItsNoteRecoverably() async throws {
        let (repository, cleanupRepo) = try makeIsolatedRepository()
        defer { cleanupRepo() }
        let (defaults, cleanupDefaults) = makeIsolatedDefaults()
        defer { cleanupDefaults() }
        let session = makeSession(repository, defaults, capture: FakeMeetingAudioCapture())
        var cleared: [UUID] = []
        session.onEmptyNoteDiscarded = { cleared.append($0); return true }

        #expect(await session.startAndWait())
        let noteID = try #require(session.activeNoteID)
        #expect(await session.stopAndWait() == nil)

        #expect(session.state == .idle)
        #expect(session.activeNoteID == nil)
        #expect(cleared == [noteID])
        #expect(try await repository.fetch(id: noteID) == nil)
    }

    @Test
    @MainActor
    func unconfirmedEmptyNoteIsKept() async throws {
        let (repository, cleanupRepo) = try makeIsolatedRepository()
        defer { cleanupRepo() }
        let (defaults, cleanupDefaults) = makeIsolatedDefaults()
        defer { cleanupDefaults() }
        let session = makeSession(repository, defaults, capture: FakeMeetingAudioCapture())

        // The editor cannot confirm it is empty.
        session.canDiscardEmptyNote = { _ in false }
        #expect(await session.startAndWait())
        let unsaved = try #require(session.activeNoteID)
        #expect(await session.stopAndWait() != nil)
        #expect(session.state == .saved)
        #expect(try await repository.fetch(id: unsaved) != nil)

        // Typing arrives while discarding: the note is restored.
        session.canDiscardEmptyNote = { _ in true }
        session.onEmptyNoteDiscarded = { _ in false }
        #expect(await session.startAndWait())
        let typedLate = try #require(session.activeNoteID)
        #expect(await session.stopAndWait() != nil)
        #expect(try await repository.fetch(id: typedLate) != nil)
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

        capture.emit(.silentTapDenied)
        #expect(await waitUntil { session.isSystemAudioDenied })
        capture.setMetrics(MeetingAudioCaptureMetrics(
            micRMS: 0, systemRMS: 0.2, micSampleRate: 16_000, systemSampleRate: 16_000,
            systemRateChanges: 0, zeroFilledSystemBuffers: 0, micOverflows: 0, systemOverflows: 0,
            micDeviceChanges: 0, outputDeviceChanges: 0, silentTapAlertTriggered: false,
            isOutputRunningWhileZero: false, aecActive: true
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
