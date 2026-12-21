import Foundation
import Testing
@testable import Rasc
@testable import RascCore

@Suite
struct MeetingUITests {
    private func makeIsolatedDefaults() -> (UserDefaults, () -> Void) {
        let suiteName = "RascTests.MeetingUI.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        return (defaults, { defaults.removePersistentDomain(forName: suiteName) })
    }

    private func makeIsolatedRepository() throws -> (NoteRepository, () -> Void) {
        let directory = FileManager.default.temporaryDirectory
            .appending(path: "RascMeetingUITests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let repository = try NoteRepository(databaseURL: directory.appending(path: "rasc.sqlite"))
        return (repository, { try? FileManager.default.removeItem(at: directory) })
    }

    @Test
    func featureFlagDefaultsToFalseAndUsesDebugKey() {
        let (defaults, cleanup) = makeIsolatedDefaults()
        defer { cleanup() }

        #expect(!MeetingUIFeatureFlag.isEnabled(in: defaults))
        defaults.set(true, forKey: MeetingUIFeatureFlag.defaultsKey)
        #if DEBUG
        #expect(MeetingUIFeatureFlag.isEnabled(in: defaults))
        #else
        #expect(!MeetingUIFeatureFlag.isEnabled(in: defaults))
        #endif
    }

    @Test
    func formattingMatchesHeaderTranscriptAndHomeMetadataSpec() {
        #expect(MeetingHeaderFormatting.elapsed(-5) == "0:00")
        #expect(MeetingHeaderFormatting.elapsed(0) == "0:00")
        #expect(MeetingHeaderFormatting.elapsed(724) == "12:04")
        #expect(MeetingHeaderFormatting.elapsed(3725) == "1:02:05")

        #expect(MeetingHeaderFormatting.metadata(durationSeconds: -10) == "Meeting · 0 min")
        #expect(MeetingHeaderFormatting.metadata(durationSeconds: 0) == "Meeting · 0 min")
        #expect(MeetingHeaderFormatting.metadata(durationSeconds: 15) == "Meeting · 1 min")
        #expect(MeetingHeaderFormatting.metadata(durationSeconds: 42 * 60) == "Meeting · 42 min")
        #expect(MeetingHeaderFormatting.metadata(durationSeconds: 42 * 60 + 35) == "Meeting · 43 min")

        let youLine = MeetingUITranscriptLine(
            speaker: .you,
            startMilliseconds: 724_000,
            endMilliseconds: 729_000,
            text: "Let's ship it Friday."
        )
        let othersLine = MeetingUITranscriptLine(
            speaker: .others,
            startMilliseconds: 725_000,
            endMilliseconds: 731_000,
            text: "Agreed, after the check."
        )
        #expect(MeetingHeaderFormatting.transcriptRow(youLine) == "You 12:04 — Let's ship it Friday.")
        #expect(MeetingHeaderFormatting.transcriptRow(othersLine) == "Others 12:05 — Agreed, after the check.")
        #expect(MeetingHeaderFormatting.formattedQuote(othersLine) == "> Others 12:05 — Agreed, after the check.")
        #expect(MeetingHeaderFormatting.formattedQuote(youLine) == "> You 12:04 — Let's ship it Friday.")
        #expect(
            MeetingHeaderFormatting.plainTranscript(lines: [youLine, othersLine])
                == "You 12:04 — Let's ship it Friday.\nOthers 12:05 — Agreed, after the check."
        )
    }

    @Test
    func copySatisfiesProductInvariants() {
        #expect(MeetingCopy.featureName == "Meeting Notes")
        #expect(MeetingCopy.startCommand == "Start Meeting Notes")
        #expect(MeetingCopy.stopCommand == "Stop Meeting Notes")
        #expect(MeetingCopy.transcriptTitle == "Transcript")
        #expect(MeetingCopy.speakerYou == "You")
        #expect(MeetingCopy.speakerOthers == "Others")
        #expect(MeetingCopy.shapeMeetingAction == "Shape Meeting")
        #expect(MeetingCopy.openNoteButtonTitle == "Open note")
        #expect(MeetingCopy.firstRunNoBotNote == "No bot joins the call.")
        #expect(MeetingCopy.systemAudioDeniedBanner == "System audio isn't allowed · Open Settings")
        #expect(MeetingCopy.silentOthersWarning == "Others aren't being recorded · Open Settings")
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
    func stubControllerSupportsPreparingSilentOthersAndRemainingWarning() {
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

        controller.setSilentOthersWarning(true)
        #expect(controller.showsSilentOthersWarning)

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
        #expect(tracker.isFollowingBottom)
        #expect(tracker.shouldAutoScrollOnNewLine())

        // Scrolling near the bottom keeps auto-follow active.
        tracker.didScroll(distanceFromBottom: 16)
        #expect(tracker.shouldAutoScrollOnNewLine())

        // Scrolling upward pauses auto-follow.
        tracker.didScroll(distanceFromBottom: 120)
        #expect(!tracker.isFollowingBottom)
        #expect(!tracker.shouldAutoScrollOnNewLine())

        // Explicit jump-to-latest re-engages auto-follow.
        tracker.jumpToLatest()
        #expect(tracker.isFollowingBottom)
        #expect(tracker.shouldAutoScrollOnNewLine())
    }

    @Test
    @MainActor
    func paletteCommandsGateMeetingNotesBehindExplicitFlags() {
        let defaultCommands = PaletteCommand.availableCommands(
            isKept: false,
            hasPersistableContent: false,
            canPerformCompletion: true
        )
        #expect(!defaultCommands.contains(.startMeetingNotes))
        #expect(!defaultCommands.contains(.stopMeetingNotes))

        let startCommands = PaletteCommand.availableCommands(
            isKept: false,
            hasPersistableContent: false,
            canPerformCompletion: true,
            includesStartMeetingNotes: true
        )
        #expect(startCommands.contains(.startMeetingNotes))
        #expect(!startCommands.contains(.stopMeetingNotes))
        #expect(PaletteCommand.filtered(by: "meeting", in: startCommands) == [.startMeetingNotes])

        let stopCommands = PaletteCommand.availableCommands(
            isKept: false,
            hasPersistableContent: true,
            canPerformCompletion: true,
            includesStopMeetingNotes: true
        )
        #expect(stopCommands.contains(.stopMeetingNotes))
        #expect(!stopCommands.contains(.startMeetingNotes))
        #expect(PaletteCommand.filtered(by: "stop meeting", in: stopCommands) == [.stopMeetingNotes])
    }

    @Test
    func permissionChecklistModelsStatesAndSettingsURLs() {
        #expect(MeetingUIConstants.microphoneSettingsURL?.absoluteString ==
            "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")
        #expect(MeetingUIConstants.screenRecordingSettingsURL?.absoluteString ==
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
    func insertMeetingQuoteAppendsAndPreservesUndo() throws {
        let (repository, cleanupRepo) = try makeIsolatedRepository()
        defer { cleanupRepo() }
        let (defaults, cleanup) = makeIsolatedDefaults()
        defer { cleanup() }

        let session = ScratchpadSession(repository: repository, userDefaults: defaults)
        let undoManager = UndoManager()
        undoManager.groupsByEvent = false

        session.text = "Follow up on launch checklist"
        session.updateEditorSelection(nil)
        let line = MeetingUITranscriptLine(
            speaker: .others,
            startMilliseconds: 724_000,
            endMilliseconds: 728_000,
            text: "Let's ship Friday morning."
        )
        let quote = MeetingHeaderFormatting.formattedQuote(line)
        #expect(quote == "> Others 12:04 — Let's ship Friday morning.")

        undoManager.beginUndoGrouping()
        session.insertMeetingQuote(quote, undoManager: undoManager)
        undoManager.endUndoGrouping()
        #expect(session.text == "Follow up on launch checklist\n> Others 12:04 — Let's ship Friday morning.\n")
        #expect(undoManager.canUndo)

        undoManager.undo()
        #expect(session.text == "Follow up on launch checklist")

        // Insert into an empty note cleanly without a leading blank line.
        session.text = ""
        session.updateEditorSelection(nil)
        session.insertMeetingQuote(quote, undoManager: nil)
        #expect(session.text == "> Others 12:04 — Let's ship Friday morning.\n")
    }

    @Test
    @MainActor
    func meetingQuoteGoesBelowTheCaretLineAndNeverReplacesASelection() throws {
        let (repository, cleanupRepo) = try makeIsolatedRepository()
        defer { cleanupRepo() }
        let (defaults, cleanup) = makeIsolatedDefaults()
        defer { cleanup() }
        let session = ScratchpadSession(repository: repository, userDefaults: defaults)

        session.text = "first line\nsecond line"
        session.updateEditorSelection(nil, caretUTF16Offset: 3)
        session.insertMeetingQuote("> You 0:01 — ok")
        #expect(session.text == "first line\n> You 0:01 — ok\nsecond line")

        session.text = "keep these words"
        let range = try #require(session.text.range(of: "these"))
        session.updateEditorSelection(range)
        session.insertMeetingQuote("> You 0:01 — ok")
        #expect(session.text == "keep these words\n> You 0:01 — ok\n")
    }

    @Test
    func transcriptNamesTheSpeakerOncePerTurn() {
        func line(_ speaker: MeetingUISpeaker) -> MeetingUITranscriptLine {
            .init(speaker: speaker, startMilliseconds: 0, endMilliseconds: 1, text: "x")
        }
        let rows = MeetingTranscriptTurn.rows(for: [line(.others), line(.others), line(.you), line(.others)])
        #expect(rows.map(\.startsTurn) == [true, false, true, true])
        #expect(MeetingTranscriptTurn.rows(for: []).isEmpty)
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
        #expect(MeetingCopy.activeWarning(capture: .microphoneLost, isSystemAudioDenied: true, isOthersSilent: true) == MeetingCopy.microphoneLostWarning)
        #expect(MeetingCopy.activeWarning(capture: nil, isSystemAudioDenied: true, isOthersSilent: true) == MeetingCopy.systemAudioDeniedBanner)
        #expect(MeetingCopy.activeWarning(capture: nil, isSystemAudioDenied: false, isOthersSilent: false) == nil)
    }

    @Test
    @MainActor
    func shapeMeetingGatingAndPostCallMetadata() throws {
        #expect(!MeetingShapeAvailability.isSupported(majorOSVersion: 15))
        #expect(!MeetingShapeAvailability.isSupported(majorOSVersion: 25))
        #expect(MeetingShapeAvailability.isSupported(majorOSVersion: 26))
        #expect(MeetingShapeAvailability.isSupported(majorOSVersion: 27))

        let postCall = MeetingPostCallInfo(
            noteID: UUID(),
            durationSeconds: 42 * 60,
            transcriptLines: [
                MeetingUITranscriptLine(
                    speaker: .you,
                    startMilliseconds: 10_000,
                    endMilliseconds: 14_000,
                    text: "We agree on the scope."
                )
            ]
        )
        #expect(postCall.metadataLabel == "Meeting · 42 min")
        #expect(postCall.hasTranscript)

        let (repository, cleanupRepo) = try makeIsolatedRepository()
        defer { cleanupRepo() }
        let (defaults, cleanup) = makeIsolatedDefaults()
        defer { cleanup() }

        let session = ScratchpadSession(repository: repository, userDefaults: defaults)
        session.activeMeetingPostCallInfo = postCall
        var shapedID: UUID?
        session.onShapeMeeting = { shapedID = $0 }

        session.shapeActiveMeeting()
        if #available(macOS 26.0, *) {
            #expect(shapedID == postCall.noteID)
        } else {
            #expect(shapedID == nil)
        }
    }
}
