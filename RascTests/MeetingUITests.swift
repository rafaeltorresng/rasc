import Foundation
import Testing
@testable import Rasc

@Suite
struct MeetingUITests {
    private func makeIsolatedDefaults() -> (UserDefaults, () -> Void) {
        let suiteName = "RascTests.MeetingUI.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        return (defaults, { defaults.removePersistentDomain(forName: suiteName) })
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
        #expect(MeetingCopy.firstRunNoBotNote == "No bot joins the call.")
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
}
