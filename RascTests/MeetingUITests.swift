import AppKit
import Foundation
import os
import Testing
@testable import Rasc
@testable import RascCore

@Suite
struct MeetingUITests {
    fileprivate func makeIsolatedDefaults() -> (UserDefaults, () -> Void) {
        let suiteName = "RascTests.MeetingUI.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        return (defaults, { defaults.removePersistentDomain(forName: suiteName) })
    }

    fileprivate func makeIsolatedRepository() throws -> (NoteRepository, () -> Void) {
        let directory = FileManager.default.temporaryDirectory
            .appending(path: "RascMeetingUITests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let repository = try NoteRepository(databaseURL: directory.appending(path: "rasc.sqlite"))
        return (repository, { try? FileManager.default.removeItem(at: directory) })
    }

    @Test
    func formattingMatchesHeaderTranscriptAndHomeMetadataSpec() {
        #expect(MeetingHeaderFormatting.elapsed(-5) == "0:00")
        #expect(MeetingHeaderFormatting.elapsed(0) == "0:00")
        #expect(MeetingHeaderFormatting.elapsed(724) == "12:04")
        #expect(MeetingHeaderFormatting.elapsed(3725) == "1:02:05")

        #expect(MeetingHeaderFormatting.duration(-10) == "0 s")
        #expect(MeetingHeaderFormatting.duration(18) == "18 s")
        #expect(MeetingHeaderFormatting.duration(42 * 60) == "42 min")
        #expect(MeetingHeaderFormatting.duration(42 * 60 + 35) == "43 min")
    }

    @Test
    func copySatisfiesProductInvariants() {
        #expect(MeetingCopy.featureName == "Meeting")
        #expect(MeetingCopy.startCommand == "Transcribe Meeting")
        #expect(MeetingCopy.stopCommand == "Stop Transcribing")
        #expect(MeetingCopy.transcriptTitle == "Transcript")
        #expect(MeetingCopy.speakerYou == "You")
        #expect(MeetingCopy.speakerOthers == "Others")
        #expect(MeetingCopy.firstRunNoBotNote == "No bot joins the call.")
        #expect(MeetingCopy.remainingWarning(minutes: 5) == "5 min left")

        for string in MeetingCopy.allStaticStrings {
            let tokens = string
                .lowercased()
                .components(separatedBy: CharacterSet.alphanumerics.inverted)
                .filter { !$0.isEmpty }
            #expect(!tokens.contains("ai"), "Unexpected 'AI' in copy: \(string)")
            #expect(!tokens.contains("notetaker"), "Unexpected 'notetaker' in copy: \(string)")
            if string != MeetingCopy.firstRunNoBotNote {
                #expect(!tokens.contains("bot"), "Unexpected 'bot' in copy: \(string)")
            }
        }
    }

    @Test
    @MainActor
    func stubControllerGatesFirstStartBehindConsentBoolean() {
        let (defaults, cleanup) = makeIsolatedDefaults()
        defer { cleanup() }

        let controller = StubMeetingSessionController(defaults: defaults)
        var observedStates: [MeetingUIState] = []
        controller.onStateChanged = { observedStates.append($0) }

        #expect(!MeetingConsentStore.hasAccepted(in: defaults))
        #expect(controller.state == .idle)

        controller.requestStart()
        #expect(controller.state == .firstRunConsent)
        #expect(!MeetingConsentStore.hasAccepted(in: defaults))

        controller.cancelFirstRunConsent()
        #expect(controller.state == .idle)
        #expect(!MeetingConsentStore.hasAccepted(in: defaults))

        controller.requestStart()
        #expect(controller.state == .firstRunConsent)

        controller.confirmFirstRunConsent()
        #expect(MeetingConsentStore.hasAccepted(in: defaults))
        #expect(controller.state == .recording)
        #expect(controller.activeNoteID != nil)

        // Only a boolean consent flag is stored in defaults.
        let storedValue = defaults.object(forKey: MeetingConsentStore.defaultsKey)
        #expect(storedValue as? Bool == true)

        controller.stop()
        #expect(controller.state == .saved)
        #expect(controller.levels == .silent)
        #expect(observedStates == [.firstRunConsent, .idle, .firstRunConsent, .recording, .finishing, .saved])

        // Subsequent start skips onboarding consent sheet.
        controller.requestStart()
        #expect(controller.state == .recording)
    }

    @Test
    @MainActor
    func stubControllerSupportsPreparingAndRemainingWarning() {
        let (defaults, cleanup) = makeIsolatedDefaults()
        defer { cleanup() }
        MeetingConsentStore.markAccepted(in: defaults)

        let controller = StubMeetingSessionController(
            defaults: defaults,
            entersPreparingBeforeRecording: true
        )
        controller.requestStart()
        #expect(controller.state == .preparing)
        #expect(controller.state.isActive)
        #expect(controller.state.showsNotchSurface)

        controller.finishPreparing()
        #expect(controller.state == .recording)

        controller.setLevels(MeetingAudioLevels(you: 0.42, others: 0.87))
        #expect(abs(controller.levels.you - 0.40) < 1e-9)
        #expect(abs(controller.levels.others - 0.85) < 1e-9)

        // 5-minute warning at the 4-hour cap (14,400 s).
        controller.setElapsedSeconds(MeetingUIConstants.maxDurationSeconds - 300)
        #expect(controller.remainingWarningMinutes == 5)
        controller.setElapsedSeconds(MeetingUIConstants.maxDurationSeconds - 60)
        #expect(controller.remainingWarningMinutes == 1)

        controller.fail(with: "Audio unavailable")
        #expect(controller.state == .failed("Audio unavailable"))
        #expect(!controller.state.isActive)
        #expect(!controller.state.showsNotchSurface)
    }

    @Test
    func transcriptScrollTrackerFollowsBottomUntilUserScrollsUp() {
        var tracker = MeetingTranscriptScrollTracker()
        typealias Position = MeetingTranscriptScrollTracker.Position
        let bottom = Position(offset: 600, contentHeight: 1_000, viewHeight: 400)

        // A new line, a warning above the text and a smaller window all ask to go back to the bottom.
        let move1 = tracker.moved(from: bottom, to: Position(offset: 600, contentHeight: 1_051, viewHeight: 400))
        #expect(move1)
        let move2 = tracker.moved(from: bottom, to: Position(offset: 600, contentHeight: 1_000, viewHeight: 340))
        #expect(move2)
        #expect(tracker.isFollowingBottom)

        // Staying near the bottom keeps following; going up pauses it, and new text then leaves the page alone.
        let move3 = tracker.moved(from: bottom, to: Position(offset: 590, contentHeight: 1_000, viewHeight: 400))
        #expect(!move3)
        #expect(tracker.isFollowingBottom)
        let above = Position(offset: 480, contentHeight: 1_000, viewHeight: 400)
        let move4 = tracker.moved(from: bottom, to: above)
        #expect(!move4)
        #expect(!tracker.isFollowingBottom)
        let move5 = tracker.moved(from: above, to: Position(offset: 480, contentHeight: 1_200, viewHeight: 400))
        #expect(!move5)

        // Going up in the same moment as text arrives is still the reader.
        tracker.jumpToLatest()
        let move6 = tracker.moved(from: bottom, to: Position(offset: 500, contentHeight: 1_051, viewHeight: 400))
        #expect(!move6)
        #expect(!tracker.isFollowingBottom)

        // Explicit jump-to-latest re-engages auto-follow.
        tracker.jumpToLatest()
        #expect(tracker.isFollowingBottom)
        #expect(tracker.isFollowingBottom)
    }

    @Test
    @MainActor
    func paletteCommandsGateMeetingsBehindExplicitFlags() {
        let defaultCommands = PaletteCommand.availableCommands(
            isKept: false,
            hasPersistableContent: false,
            canPerformCompletion: true
        )
        #expect(!defaultCommands.contains(.startMeeting))
        #expect(!defaultCommands.contains(.stopMeeting))

        let startCommands = PaletteCommand.availableCommands(
            isKept: false,
            hasPersistableContent: false,
            canPerformCompletion: true,
            includesStartMeeting: true
        )
        #expect(startCommands.contains(.startMeeting))
        #expect(!startCommands.contains(.stopMeeting))
        #expect(PaletteCommand.filtered(by: "meeting", in: startCommands) == [.startMeeting])

        let stopCommands = PaletteCommand.availableCommands(
            isKept: false,
            hasPersistableContent: true,
            canPerformCompletion: true,
            includesStopMeeting: true
        )
        #expect(stopCommands.contains(.stopMeeting))
        #expect(!stopCommands.contains(.startMeeting))
        #expect(PaletteCommand.filtered(by: "stop trans", in: stopCommands) == [.stopMeeting])
    }

    @Test
    func permissionChecklistModelsStatesAndSettingsURLs() {
        #expect(MeetingUIConstants.microphoneSettingsURL?.absoluteString ==
            "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")
        #expect(MeetingUIConstants.systemAudioSettingsURL?.absoluteString ==
            "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")

        #expect(!MeetingPermissionState.granted.needsSettingsLink)
        #expect(MeetingPermissionState.denied.needsSettingsLink)
        #expect(!MeetingPermissionState.needsPrompt.needsSettingsLink)

        let unknown = MeetingPermissionStatus.unknown
        #expect(!unknown.isAllGranted)
        #expect(!unknown.isSystemAudioDenied)

        let denied = MeetingPermissionStatus(microphone: .granted, systemAudio: .denied)
        #expect(!denied.isAllGranted)
        #expect(denied.isSystemAudioDenied)

        let ready = MeetingPermissionStatus.allGranted
        #expect(ready.isAllGranted)
        #expect(!ready.isSystemAudioDenied)
    }

    @Test
    @MainActor
    func stubControllerPropagatesImmediateSystemAudioDenial() {
        let (defaults, cleanup) = makeIsolatedDefaults()
        defer { cleanup() }
        MeetingConsentStore.markAccepted(in: defaults)

        let controller = StubMeetingSessionController(
            defaults: defaults,
            permissionStatus: MeetingPermissionStatus(microphone: .granted, systemAudio: .denied)
        )
        controller.requestStart()
        #expect(controller.state == .recording)
        #expect(controller.isSystemAudioDenied)

        controller.setPermissionStatus(.allGranted)
        controller.refreshPermissions()
        #expect(!controller.isSystemAudioDenied)

        controller.setSystemAudioDenied(true)
        #expect(controller.isSystemAudioDenied)
        #expect(controller.permissionStatus.systemAudio == .denied)
    }

    @Test
    @MainActor
    func recorderPreferencesPersistAndStartAtTheBottom() {
        let (defaults, cleanup) = makeIsolatedDefaults()
        defer { cleanup() }
        let first = VoiceCapture(preferences: defaults, presentWindows: false)
        #expect(first.recorderPosition == .bottom)
        #expect(first.recorderStyle == .full)
        #expect(first.recorderShowsWords)

        first.setRecorderPosition(.top)
        first.setRecorderStyle(.minimal)
        first.setRecorderShowsWords(false)
        let second = VoiceCapture(preferences: defaults, presentWindows: false)
        #expect(second.recorderPosition == .top)
        #expect(second.recorderStyle == .minimal)
        #expect(!second.recorderShowsWords)
    }

    @Test
    @MainActor
    func dismissingAFailedStartReturnsToIdleOnlyFromFailure() {
        let (defaults, cleanup) = makeIsolatedDefaults()
        defer { cleanup() }
        let failed = StubMeetingSessionController(defaults: defaults, state: .failed("No model"))
        failed.dismissFailure()
        #expect(failed.state == .idle)
        let recording = StubMeetingSessionController(defaults: defaults, state: .recording)
        recording.dismissFailure()
        #expect(recording.state == .recording)
    }

    @Test
    func aLostSourceOutranksPermissionHints() {
        #expect(MeetingCopy.activeWarning(capture: .microphoneLost, isSystemAudioDenied: true) == MeetingCopy.microphoneLostWarning)
        #expect(MeetingCopy.activeWarning(capture: nil, isSystemAudioDenied: true) == MeetingCopy.systemAudioDeniedBanner)
        #expect(MeetingCopy.activeWarning(capture: nil, isSystemAudioDenied: false) == nil)
    }

    // MARK: - Meeting Window

    @MainActor
    private func savedMeeting(_ repository: NoteRepository, content: String = "") async throws -> UUID {
        let start = Date(timeIntervalSince1970: 1_760_000_000)
        let (note, _) = try await repository.createMeetingNote(startedAt: start, initialText: content)
        _ = try await repository.appendMeetingSegment(noteID: note.id, track: .others, startMs: 1_000, endMs: 3_000, text: "Budget is approved.")
        _ = try await repository.appendMeetingSegment(noteID: note.id, track: .you, startMs: 4_000, endMs: 5_000, text: "Great.")
        _ = try await repository.finalizeMeeting(noteID: note.id, endedAt: start.addingTimeInterval(90))
        return note.id
    }

    @Test
    @MainActor
    func aMeetingCanBeNamedWithoutTouchingItsTranscript() async throws {
        let (repository, cleanup) = try makeIsolatedRepository()
        defer { cleanup() }
        let id = try await savedMeeting(repository)
        let model = MeetingWindowModel(session: StubMeetingSessionController(), repository: repository)

        await model.open(noteID: id)
        guard case let .saved(saved) = model.page else { Issue.record("Expected a saved transcript"); return }
        #expect(saved.title.isEmpty)
        #expect(saved.durationSeconds == 90)
        #expect(saved.turns.map(\.text) == ["Budget is approved.", "Great."])
        #expect(saved.matching("budg").map(\.text) == ["Budget is approved."])
        #expect(saved.matching("nothing like it").isEmpty)

        model.titleDraft = "  Q1\nbudget "
        await model.saveTitle()
        #expect(try await repository.fetch(id: id)?.content == "Q1 budget")
        #expect(try await repository.fetchMeetingSegments(noteID: id).count == 2)
        guard case let .saved(renamed) = model.page else { Issue.record("Expected a saved transcript"); return }
        #expect(renamed.title == "Q1 budget")
    }

    @Test
    @MainActor
    func aNameBeingTypedSurvivesANewMeetingAndADiscardedOneLeavesTheWindow() async throws {
        let (repository, cleanup) = try makeIsolatedRepository()
        defer { cleanup() }
        let (defaults, cleanupDefaults) = makeIsolatedDefaults()
        defer { cleanupDefaults() }
        MeetingConsentStore.markAccepted(in: defaults)
        let id = try await savedMeeting(repository)
        let model = MeetingWindowModel(session: StubMeetingSessionController(defaults: defaults), repository: repository)

        await model.open(noteID: id)
        model.titleDraft = "Budget"
        model.start()
        #expect(model.page == .session)
        let deadline = ContinuousClock.now + .seconds(60)
        while try await repository.fetch(id: id)?.content != "Budget", ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(try await repository.fetch(id: id)?.content == "Budget")

        await model.open(noteID: id)
        _ = try await repository.delete(id: id)
        await model.refresh()
        #expect(model.page == .unavailable)
    }

    @Test
    @MainActor
    func notesTypedIntoOlderMeetingsAreShownAndNeverOverwritten() async throws {
        let (repository, cleanup) = try makeIsolatedRepository()
        defer { cleanup() }
        let typed = "Plan\n- check installer"
        let id = try await savedMeeting(repository, content: typed)
        let model = MeetingWindowModel(session: StubMeetingSessionController(), repository: repository)

        await model.open(noteID: id)
        guard case let .saved(saved) = model.page else { Issue.record("Expected a saved transcript"); return }
        #expect(saved.olderNotes == typed)
        model.titleDraft = "New name"
        await model.saveTitle()
        #expect(try await repository.fetch(id: id)?.content == typed)
    }

    @Test
    @MainActor
    func theWindowReturnsToTheRunningMeetingAndReportsMissingOnes() async throws {
        let (repository, cleanup) = try makeIsolatedRepository()
        defer { cleanup() }
        let live = UUID()
        let session = StubMeetingSessionController(state: .recording, activeNoteID: live)
        let model = MeetingWindowModel(session: session, repository: repository)

        await model.open(noteID: UUID())
        #expect(model.page == .unavailable)
        #expect(model.showsReturnToLive)
        await model.open(noteID: live)
        #expect(model.page == .session)

        await model.sessionChanged(from: .finishing, to: .idle)
        #expect(model.endedWithoutSpeech)
    }

    @Test
    func wordsStillBeingSaidJoinTheirSpeakerAndStayApartFromWhatWasSaid() {
        func line(_ speaker: MeetingUISpeaker, _ startMs: Int, _ text: String) -> MeetingUITranscriptLine {
            MeetingUITranscriptLine(speaker: speaker, startMilliseconds: startMs, endMilliseconds: startMs + 1_000, text: text)
        }
        let said = [line(.you, 0, "Oi."), line(.others, 2_000, "Bom dia.")]
        let turns = MeetingTranscriptFormatter.turns(for: said, saying: [line(.others, 5_000, "Vamos"), line(.you, 6_000, "Sim")])
        #expect(turns.map(\.text) == ["Oi.", "Bom dia.", ""])
        #expect(turns.map(\.saying) == ["", "Vamos", "Sim"])
        #expect(MeetingTranscriptFormatter.turns(for: said, saying: []) == MeetingTranscriptFormatter.turns(for: said))
    }

    @Test
    @MainActor
    func theInkRestsWhenNobodyCanSeeIt() {
        let ink = InkLineView(frame: NSRect(x: 0, y: 0, width: 54, height: 22))
        ink.show(level: 0.8, ink: .black, ghost: .gray, seed: 0, weight: 1.7)
        #expect(!ink.isMoving)
        let window = NSWindow(contentRect: ink.frame, styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = ink
        // In a window that is not on screen, however loud the voice.
        ink.show(level: 1, ink: .black, ghost: .gray, seed: 0, weight: 1.7)
        #expect(!ink.isMoving)
    }

    @Test
    @MainActor
    func theScratchpadNeverAdoptsAMeeting() async throws {
        let (repository, cleanupRepo) = try makeIsolatedRepository()
        defer { cleanupRepo() }
        let (defaults, cleanup) = makeIsolatedDefaults()
        defer { cleanup() }
        let id = try await savedMeeting(repository, content: "Weekly")
        let scratchpad = ScratchpadSession(repository: repository, userDefaults: defaults)
        var opened: [UUID] = []
        scratchpad.onOpenMeeting = { id, _ in opened.append(id) }

        try await scratchpad.restore()
        #expect(scratchpad.currentNoteID == nil)
        #expect(try await scratchpad.openNote(id: id) == false)
        #expect(opened == [id])
        #expect(scratchpad.currentNoteID == nil)
        #expect(scratchpad.text.isEmpty)
    }

    // MARK: - Shipping behaviour

    @Test
    func aMeetingNobodyNamedIsCalledByItsAppAndTime() {
        let start = Date(timeIntervalSince1970: 1_760_000_000)
        let utc = TimeZone(identifier: "UTC")!
        let locale = Locale(identifier: "en_GB")
        #expect(MeetingTitle.derived(callApp: "Zoom", startedAt: start, locale: locale, timeZone: utc) == "Zoom, 8:53")
        #expect(MeetingTitle.derived(callApp: nil, startedAt: start, locale: locale, timeZone: utc) == "Meeting, 8:53")
    }

    @Test
    func quittingDuringAMeetingAsksUnlessTheSystemIsShuttingDown() {
        #expect(MeetingQuit.decision(isMeetingActive: false, isSystemQuit: false) == .quit)
        #expect(MeetingQuit.decision(isMeetingActive: true, isSystemQuit: false) == .ask)
        #expect(MeetingQuit.decision(isMeetingActive: true, isSystemQuit: true) == .stopAndQuit)
        #expect(MeetingQuit.isSystemQuit(reason: OSType(kAEShutDown)))
        #expect(MeetingQuit.isSystemQuit(reason: OSType(kAELogOut)))
        #expect(!MeetingQuit.isSystemQuit(reason: nil))
    }

    @Test
    @MainActor
    func anUpdateWaitsForTheMeetingToEnd() {
        let gate = MeetingRelaunchGate()
        var relaunches = 0
        #expect(!gate.postpone(isMeetingActive: false) { relaunches += 1 })
        #expect(gate.postpone(isMeetingActive: true) { relaunches += 1 })
        gate.meetingChanged(isActive: true)
        #expect(relaunches == 0)
        gate.meetingChanged(isActive: false)
        gate.meetingChanged(isActive: false)
        #expect(relaunches == 1)
    }

    @Test
    func voiceOverHearsEveryChangeOfTheMeeting() {
        let recording = MeetingStatus(state: .recording)
        let paused = MeetingStatus(state: .recording, isPaused: true)
        func said(_ old: MeetingStatus, _ new: MeetingStatus) -> String? { MeetingStatus.announcement(from: old, to: new) }
        #expect(said(.init(state: .preparing), recording) == "Meeting transcription started")
        #expect(said(recording, paused) == "Meeting paused")
        #expect(said(paused, recording) == "Meeting resumed")
        #expect(said(recording, .init(state: .recording, warning: MeetingCopy.microphoneLostWarning)) == MeetingCopy.microphoneLostWarning)
        #expect(said(recording, .init(state: .saved)) == "Meeting transcription stopped")
        #expect(said(recording, .init(state: .saved, endReason: .sleep)) == MeetingCopy.endedBySleep)
        #expect(said(recording, .init(state: .saved, endReason: .timeLimit)) == MeetingCopy.endedByLimit)
        #expect(said(recording, .init(state: .saved, endReason: .callEnded)) == MeetingCopy.endedByCall)
        #expect(said(.init(state: .finishing), .init(state: .failed("x"), hasUnsavedLines: true)) == MeetingCopy.notSavedTitle)
        #expect(said(recording, recording) == nil)
    }

    @Test
    func theMenuBarOffersWhatTheMeetingCanDo() {
        #expect(MeetingMenuState.idle.commands == [.start])
        #expect(MeetingMenuState.idle.title == nil)
        let recording = MeetingMenuState(state: .recording, elapsedSeconds: 724)
        #expect(recording.commands == [.showTranscript, .pause, .stop])
        #expect(recording.title == "Transcribing · 12:04")
        let paused = MeetingMenuState(state: .recording, isPaused: true, elapsedSeconds: 724)
        #expect(paused.commands == [.showTranscript, .resume, .stop])
        #expect(paused.title == "Paused · 12:04")
        #expect(MeetingMenuState(state: .finishing).commands == [.showTranscript])
    }

    @Test
    @MainActor
    func thePaletteOffersPauseOrResumeWhileRecording() {
        func commands(paused: Bool?) -> [PaletteCommand] {
            PaletteCommand.availableCommands(
                isKept: false, hasPersistableContent: false, canPerformCompletion: true,
                includesStopMeeting: true, isMeetingPaused: paused
            )
        }
        #expect(PaletteCommand.filtered(by: "pause", in: commands(paused: false)).contains(.pauseMeeting))
        #expect(commands(paused: true).contains(.resumeMeeting))
        #expect(!commands(paused: true).contains(.pauseMeeting))
        #expect(!commands(paused: nil).contains(.pauseMeeting))
        #expect(commands(paused: nil).contains(.showTranscript))
    }

    @MainActor
    private func window(
        _ repository: NoteRepository, _ defaults: UserDefaults,
        session: (any MeetingSessionControlling)? = nil, voice: VoiceCapture? = nil
    ) -> MeetingWindowModel {
        MeetingWindowModel(
            session: session ?? StubMeetingSessionController(defaults: defaults),
            repository: repository, voice: voice, defaults: defaults
        )
    }

    @MainActor
    private func waitUntil(_ condition: () async throws -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(60)
        while try await !condition(), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    @Test
    @MainActor
    func startingWithoutTheModelOffersTheDownloadWithVoiceOff() async throws {
        let (repository, cleanupRepository) = try makeIsolatedRepository()
        defer { cleanupRepository() }
        let (defaults, cleanup) = makeIsolatedDefaults()
        defer { cleanup() }
        MeetingConsentStore.markAccepted(in: defaults)
        let installed = OSAllocatedUnfairLock(initialState: false)
        let voice = VoiceCapture(
            preferences: defaults, supported: true, presentWindows: false,
            speech: .init(
                assetsAvailable: { installed.withLock { $0 } },
                download: { _ in installed.withLock { $0 = true } },
                prepare: {}, transcribe: { _, _ in "" }, release: {}
            )
        )
        let session = StubMeetingSessionController(defaults: defaults)
        let model = window(repository, defaults, session: session, voice: voice)

        model.start(callApp: "Zoom")
        #expect(model.page == .needsModel)
        #expect(session.state == .idle)

        #expect(!voice.enabled)
        voice.downloadModel(forMeeting: true)
        try await waitUntil { voice.setup == .installed }
        #expect(voice.setup == .installed)

        model.startAfterDownload()
        #expect(session.state == .recording)
        #expect(session.callApp == "Zoom")
        #expect(model.page == .session)
    }

    @Test
    @MainActor
    func notesInTheMarginAreSavedAfterAPauseAndWhenLeaving() async throws {
        let (repository, cleanupRepository) = try makeIsolatedRepository()
        defer { cleanupRepository() }
        let (defaults, cleanup) = makeIsolatedDefaults()
        defer { cleanup() }
        let id = try await savedMeeting(repository)
        let model = window(repository, defaults)

        await model.open(noteID: id)
        model.editNotes("Ask about budget")
        try await waitUntil { try await repository.fetchMeeting(noteID: id)?.notes == "Ask about budget" }
        #expect(try await repository.fetchMeeting(noteID: id)?.notes == "Ask about budget")

        model.editNotes("Ask about budget today")
        model.showSession()
        try await waitUntil { try await repository.fetchMeeting(noteID: id)?.notes == "Ask about budget today" }
        #expect(try await repository.fetchMeeting(noteID: id)?.notes == "Ask about budget today")
        #expect(try await repository.fetchMeetingSegments(noteID: id).count == 2)
    }

    @Test
    @MainActor
    func theMarginIsRememberedAndANarrowWindowSwitchesInstead() throws {
        let (repository, cleanupRepository) = try makeIsolatedRepository()
        defer { cleanupRepository() }
        let (defaults, cleanup) = makeIsolatedDefaults()
        defer { cleanup() }
        let model = window(repository, defaults)
        model.toggleNotes(isWide: true)
        #expect(window(repository, defaults).isMarginCollapsed)
        model.toggleNotes(isWide: false)
        #expect(model.showsNotesTab)
        #expect(model.isMarginCollapsed)
    }

    @Test
    @MainActor
    func keepDiscardAndUndoWorkFromTheWindow() async throws {
        let (repository, cleanupRepository) = try makeIsolatedRepository()
        defer { cleanupRepository() }
        let (defaults, cleanup) = makeIsolatedDefaults()
        defer { cleanup() }
        let id = try await savedMeeting(repository)
        let model = window(repository, defaults)

        await model.open(noteID: id)
        await model.toggleKeep()
        #expect(try await repository.fetch(id: id)?.isKept == true)
        guard case let .saved(kept) = model.page else { Issue.record("Expected a saved transcript"); return }
        #expect(kept.isKept)

        await model.discardSaved()
        guard case .discarded = model.page else { Issue.record("Expected the discarded page"); return }
        #expect(try await repository.fetch(id: id) == nil)
        await model.undoDiscard()
        #expect(try await repository.fetch(id: id) != nil)
        guard case .saved = model.page else { Issue.record("Expected the transcript back"); return }
    }

    @Test
    @MainActor
    func aVoiceIsNamedForEveryoneOrForOneParagraph() async throws {
        let (repository, cleanupRepository) = try makeIsolatedRepository()
        defer { cleanupRepository() }
        let (defaults, cleanup) = makeIsolatedDefaults()
        defer { cleanup() }
        let id = try await savedMeeting(repository)
        _ = try await repository.appendMeetingSegment(noteID: id, track: .others, startMs: 70_000, endMs: 71_000, text: "Friday then.")
        let model = window(repository, defaults)
        await model.open(noteID: id)

        func names() throws -> [String] {
            guard case let .saved(saved) = model.page else { throw CocoaError(.featureUnsupported) }
            return saved.turns.map { saved.speakers.name(of: $0.track, speaker: $0.speaker) }
        }
        func turn(_ index: Int) throws -> MeetingTurn {
            guard case let .saved(saved) = model.page else { throw CocoaError(.featureUnsupported) }
            return saved.turns[index]
        }

        await model.rename(try turn(0), to: "Marina", scope: .sameVoice)
        #expect(try names() == ["Marina", "You", "Marina"])
        await model.rename(try turn(2), to: "João", scope: .onlyHere)
        #expect(try names() == ["Marina", "You", "João"])
        #expect(model.copyText()?.contains("João 01:10") == true)
        await model.rename(try turn(2), to: "", scope: .onlyHere)
        #expect(try names() == ["Marina", "You", "Marina"])
        #expect(try await repository.fetchMeetingSpeakers(noteID: id).names == [0: "Marina"])
        await model.rename(try turn(0), to: "", scope: .sameVoice)
        #expect(try names() == ["Others", "You", "Others"])
    }

    @Test
    @MainActor
    func theNameEditorStartsWhereTheNextNameMostLikelyGoes() {
        let turn = MeetingTurn.preview(speaker: nil)
        #expect(MeetingSpeakerEditor.defaultScope(turn: turn, speakers: .init(), offersSingleLines: true) == .sameVoice)
        let named = MeetingSpeakers(names: [0: "Marina", 1: "João"])
        #expect(MeetingSpeakerEditor.defaultScope(turn: turn, speakers: named, offersSingleLines: true) == .onlyHere)
        #expect(MeetingSpeakerEditor.defaultScope(turn: turn, speakers: named, offersSingleLines: false) == .sameVoice)
        #expect(MeetingSpeakerEditor.choices(turn: turn, speakers: named) == ["João"])
    }

    @Test
    func copyPutsTheNameDateAndNotesBeforeTheTranscript() {
        #expect(
            MeetingCopyText.make(title: "Weekly", details: "Thu · 42 min", notes: " Ask Marina\n", transcript: "You 00:00 — Hi")
                == "Weekly\nThu · 42 min\n\nNotes\nAsk Marina\n\nTranscript\nYou 00:00 — Hi"
        )
        #expect(MeetingCopyText.make(title: "Weekly", details: "Thu", notes: "", transcript: "You 00:00 — Hi") == "Weekly\nThu\n\nYou 00:00 — Hi")
    }

    @Test
    @MainActor
    func linesTheDatabaseRefusedStayUntilSavedOrCopied() async throws {
        let (repository, cleanupRepository) = try makeIsolatedRepository()
        defer { cleanupRepository() }
        let (defaults, cleanup) = makeIsolatedDefaults()
        defer { cleanup() }
        MeetingConsentStore.markAccepted(in: defaults)
        let id = try await savedMeeting(repository)
        let session = StubMeetingSessionController(
            defaults: defaults, state: .saved,
            transcriptLines: [.init(speaker: .you, startMilliseconds: 0, endMilliseconds: 1_000, text: "Still here.")],
            activeNoteID: id, hasUnsavedLines: true
        )
        let model = window(repository, defaults, session: session)

        await model.openFinishedMeeting()
        #expect(model.showsUnsaved)
        model.start()
        #expect(session.state == .saved)
        await model.retrySaving()
        #expect(model.retryFailed)
        session.retrySucceeds = true
        await model.retrySaving()
        guard case .saved = model.page else { Issue.record("Expected the saved transcript"); return }
    }

    @Test
    @MainActor
    func aSearchHitOpensInFindOnlyWhenTheWordsWereSaid() async throws {
        let (repository, cleanupRepository) = try makeIsolatedRepository()
        defer { cleanupRepository() }
        let (defaults, cleanup) = makeIsolatedDefaults()
        defer { cleanup() }
        let id = try await savedMeeting(repository, content: "Weekly")
        let model = window(repository, defaults)
        await model.open(noteID: id, find: "budg")
        #expect(model.isFinding)
        #expect(model.findQuery == "budg")
        await model.open(noteID: id, find: "weekly")
        #expect(!model.isFinding)
    }
}

@MainActor
struct MeetingEndingUITests {
    private let lines = [MeetingUITranscriptLine(speaker: .you, startMilliseconds: 0, endMilliseconds: 1_000, text: "Still here.")]

    @Test
    func unsavedWordsKeepTheirPageAndHoldAnUpdate() {
        let session = StubMeetingSessionController(
            state: .failed(MeetingCopy.transcriptNotSaved), transcriptLines: lines, hasUnsavedLines: true
        )
        #expect(MeetingStatus(session).holdsRelaunch)
        #expect(!MeetingStatus(state: .saved).holdsRelaunch)
        let menu = MeetingMenuState(state: session.state, hasUnsavedLines: true)
        #expect(menu.commands == [.showTranscript])
        #expect(menu.title == "Transcript not saved")
    }

    @Test
    func aDiscardedMeetingComesBackWithTheReceiptThatArrivesLater() async throws {
        let (repository, cleanupRepository) = try MeetingUITests().makeIsolatedRepository()
        defer { cleanupRepository() }
        let (defaults, cleanup) = MeetingUITests().makeIsolatedDefaults()
        defer { cleanup() }
        let (note, _) = try await repository.createMeetingNote()
        _ = try await repository.appendMeetingSegment(noteID: note.id, track: .you, startMs: 0, endMs: 900, text: "Hello")
        let session = StubMeetingSessionController(defaults: defaults, state: .recording)
        let model = MeetingWindowModel(session: session, repository: repository, defaults: defaults)

        model.discardLive()
        await model.undoLiveDiscard()
        #expect(model.page == .session)

        session.lastDiscardReceipt = try await repository.delete(id: note.id)
        await model.undoLiveDiscard()
        #expect(try await repository.fetch(id: note.id) != nil)
        guard case .saved = model.page else { Issue.record("Expected the transcript back"); return }
    }
}
