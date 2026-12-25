import AppKit
import CoreGraphics
import Foundation
import Testing
@testable import Rasc
@testable import RascCore

@Suite
struct NotchSurfaceGeometryTests {
    // MacBook Pro 14" (scaled default: 1512x982, notch ~200x38 centered at top).
    private static let notchedMacBook = NotchScreenDescriptor(
        frame: CGRect(x: 0, y: 0, width: 1512, height: 982),
        visibleFrame: CGRect(x: 0, y: 68, width: 1512, height: 876),
        safeAreaInsetsTop: 32,
        auxiliaryTopLeftArea: CGRect(x: 0, y: 944, width: 656, height: 38),
        auxiliaryTopRightArea: CGRect(x: 856, y: 944, width: 656, height: 38),
        isMenuBarHidden: false
    )

    // External non-notched 27" monitor positioned to the right of the built-in display.
    private static let externalDisplay = NotchScreenDescriptor(
        frame: CGRect(x: 1512, y: 0, width: 2560, height: 1440),
        visibleFrame: CGRect(x: 1512, y: 0, width: 2560, height: 1415),
        safeAreaInsetsTop: 0,
        auxiliaryTopLeftArea: nil,
        auxiliaryTopRightArea: nil,
        isMenuBarHidden: false
    )

    // Notched display when a full-screen app or auto-hide hides the menu bar.
    private static let notchedFullscreenHiddenMenuBar = NotchScreenDescriptor(
        frame: CGRect(x: 0, y: 0, width: 1512, height: 982),
        visibleFrame: CGRect(x: 0, y: 0, width: 1512, height: 982),
        safeAreaInsetsTop: 32,
        auxiliaryTopLeftArea: CGRect(x: 0, y: 944, width: 656, height: 38),
        auxiliaryTopRightArea: CGRect(x: 856, y: 944, width: 656, height: 38),
        isMenuBarHidden: true
    )

    // Narrow screen forcing aggressive wing clamping.
    private static let narrowNotchedDisplay = NotchScreenDescriptor(
        frame: CGRect(x: 0, y: 0, width: 320, height: 600),
        visibleFrame: CGRect(x: 0, y: 0, width: 320, height: 562),
        safeAreaInsetsTop: 32,
        auxiliaryTopLeftArea: CGRect(x: 0, y: 562, width: 60, height: 38),
        auxiliaryTopRightArea: CGRect(x: 260, y: 562, width: 60, height: 38),
        isMenuBarHidden: false
    )

    @Test
    func detectsPhysicalNotchRectAndModeOnMacBook() {
        let notch = NotchSurfaceGeometry.notchRect(for: Self.notchedMacBook)
        #expect(NotchSurfaceGeometry.hasUsableNotch(for: Self.notchedMacBook))
        #expect(NotchSurfaceGeometry.presentationMode(for: Self.notchedMacBook) == .notch)
        #expect(notch == CGRect(x: 656, y: 944, width: 200, height: 38))
        #expect(notch.maxY == Self.notchedMacBook.frame.maxY)
        #expect(notch.midX == Self.notchedMacBook.frame.midX)
    }

    @Test
    func fallsBackToFloatingCapsuleOnExternalDisplay() {
        #expect(!NotchSurfaceGeometry.hasUsableNotch(for: Self.externalDisplay))
        #expect(NotchSurfaceGeometry.presentationMode(for: Self.externalDisplay) == .floatingCapsule)
        #expect(NotchSurfaceGeometry.notchRect(for: Self.externalDisplay) == .zero)

        let layout = NotchSurfaceGeometry.layout(for: .listening, screen: Self.externalDisplay)
        #expect(layout.mode == .floatingCapsule)
        #expect(layout.notchGapWidth == 0)
        #expect(layout.leftWingWidth == 0)
        #expect(layout.rightWingWidth == 0)
        #expect(layout.panelRect.minX >= Self.externalDisplay.visibleFrame.minX)
        #expect(layout.panelRect.maxX <= Self.externalDisplay.visibleFrame.maxX)
        #expect(layout.panelRect.maxY == Self.externalDisplay.visibleFrame.maxY - NotchSurfaceMetrics.standard.floatingCapsuleTopInset)
        #expect(abs(layout.panelRect.midX - Self.externalDisplay.visibleFrame.midX) <= 0.5)
    }

    @Test
    func fallsBackToFloatingCapsuleWhenMenuBarHidden() {
        #expect(NotchSurfaceGeometry.hasUsableNotch(for: Self.notchedFullscreenHiddenMenuBar))
        #expect(NotchSurfaceGeometry.presentationMode(for: Self.notchedFullscreenHiddenMenuBar) == .floatingCapsule)

        let layout = NotchSurfaceGeometry.layout(for: .listening, screen: Self.notchedFullscreenHiddenMenuBar)
        #expect(layout.mode == .floatingCapsule)
        #expect(layout.topEarWidth == 0)
        // Stays below the camera housing even though the menu bar is gone.
        let screen = Self.notchedFullscreenHiddenMenuBar
        #expect(layout.panelRect.maxY == screen.frame.maxY - screen.safeAreaInsetsTop - NotchSurfaceMetrics.standard.floatingCapsuleTopInset)
    }

    @Test
    func idleStateHasZeroFootprintOnEveryScreen() {
        for screen in [Self.notchedMacBook, Self.externalDisplay, Self.notchedFullscreenHiddenMenuBar] {
            let layout = NotchSurfaceGeometry.layout(for: .idle, screen: screen)
            #expect(layout.panelRect == .zero)
            #expect(layout.leftWingWidth == 0)
            #expect(layout.rightWingWidth == 0)
            #expect(layout.dropDownHeight == 0)
            #expect(layout.topEarWidth == 0)
            #expect(!layout.isExpandedBelowNotch)
        }
    }

    @Test
    func everyActiveStateStaysWithinBoundsAndRespectsNotchGap() {
        let kinds: [NotchSurfaceLayoutKind] = [
            .listening,
            .listeningWithLiveText,
            .listeningControls,
            .transcribing,
            .confirmation,
            .error,
            .meetingCompact,
            .meetingExpanded,
        ]
        let notch = NotchSurfaceGeometry.notchRect(for: Self.notchedMacBook)

        for kind in kinds {
            let layout = NotchSurfaceGeometry.layout(for: kind, screen: Self.notchedMacBook)
            #expect(layout.mode == .notch)
            #expect(layout.panelRect.maxY == Self.notchedMacBook.frame.maxY)
            #expect(layout.panelRect.minX >= Self.notchedMacBook.frame.minX)
            #expect(layout.panelRect.maxX <= Self.notchedMacBook.frame.maxX)
            #expect(layout.panelRect.minY >= Self.notchedMacBook.frame.minY)
            #expect(layout.notchGapWidth == notch.width)
            #expect(layout.leftWingWidth == layout.rightWingWidth)
            #expect(layout.panelRect.midX == notch.midX)
            #expect(layout.notchBandHeight == notch.height)
            #expect(layout.panelRect.width == layout.leftWingWidth + notch.width + layout.rightWingWidth + 2 * layout.topEarWidth)

            let expectedExpanded = (kind == .listeningWithLiveText || kind == .listeningControls || kind == .error || kind == .meetingExpanded)
            #expect(layout.isExpandedBelowNotch == expectedExpanded)
            if expectedExpanded {
                #expect(layout.panelRect.height > notch.height)
            } else {
                #expect(layout.panelRect.height == notch.height)
            }
        }
    }

    @Test
    func clampsWingsInsideAuxiliaryAreasAndNarrowScreens() {
        let layout = NotchSurfaceGeometry.layout(for: .listeningWithLiveText, screen: Self.narrowNotchedDisplay)
        let metrics = NotchSurfaceMetrics.standard
        let maxLeft = Self.narrowNotchedDisplay.auxiliaryTopLeftArea!.width - metrics.minimumAuxClearance - metrics.topEarRadius
        let maxRight = Self.narrowNotchedDisplay.auxiliaryTopRightArea!.width - metrics.minimumAuxClearance - metrics.topEarRadius

        #expect(layout.mode == .notch)
        #expect(layout.leftWingWidth <= maxLeft)
        #expect(layout.rightWingWidth <= maxRight)
        #expect(layout.panelRect.minX >= Self.narrowNotchedDisplay.frame.minX)
        #expect(layout.panelRect.maxX <= Self.narrowNotchedDisplay.frame.maxX)
    }

    @Test
    func floatingCapsuleClampsInsideTinyExternalScreen() {
        let tiny = NotchScreenDescriptor(
            frame: CGRect(x: 0, y: 0, width: 220, height: 180),
            visibleFrame: CGRect(x: 0, y: 0, width: 220, height: 180),
            safeAreaInsetsTop: 0
        )
        let layout = NotchSurfaceGeometry.layout(for: .error, screen: tiny)
        #expect(layout.mode == .floatingCapsule)
        #expect(layout.panelRect.minX >= tiny.visibleFrame.minX)
        #expect(layout.panelRect.maxX <= tiny.visibleFrame.maxX)
        #expect(layout.panelRect.maxY <= tiny.visibleFrame.maxY)
    }

    @Test
    func matchesDisplaysByCGDirectDisplayIDWithFallback() {
        let builtIn: CGDirectDisplayID = 1
        let external: CGDirectDisplayID = 2
        let disconnected: CGDirectDisplayID = 99

        #expect(
            NotchSurfaceGeometry.matchingDisplayID(
                preferredID: external,
                availableIDs: [builtIn, external],
                fallbackID: builtIn
            ) == external
        )
        #expect(
            NotchSurfaceGeometry.matchingDisplayID(
                preferredID: disconnected,
                availableIDs: [builtIn, external],
                fallbackID: builtIn
            ) == builtIn
        )
        #expect(
            NotchSurfaceGeometry.matchingDisplayID(
                preferredID: disconnected,
                availableIDs: [external],
                fallbackID: disconnected
            ) == external
        )
        #expect(
            NotchSurfaceGeometry.matchingDisplayID(
                preferredID: nil,
                availableIDs: [],
                fallbackID: builtIn
            ) == nil
        )
    }
}

@Suite
struct NotchSurfaceStateTests {
    @Test
    func secureInputStrictlyHidesLiveText() {
        let presentation = NotchSurfacePresentation.listening(
            modeLabel: "Dictating",
            elapsed: 12.7,
            level: 1.8, // should clamp to 1.0
            liveText: "super secret password",
            isSecureInput: true
        )
        let (display, _) = presentation.extract()

        #expect(display.visibleLiveText == nil)
        #expect(display.layoutKind == .listening)
        #expect(display.accessibilityLabel.contains("secure input"))
        #expect(display.accessibilityValue.contains("live text hidden"))
        if case let .listening(_, elapsedSeconds, level, liveText, isSecureInput, _) = display {
            #expect(elapsedSeconds == 12)
            #expect(level == 1.0)
            #expect(liveText == nil)
            #expect(isSecureInput)
        } else {
            Issue.record("Expected listening display state")
        }
    }

    @Test
    func quantizesAudioLevelsToSuppressRedundantTicks() {
        #expect(NotchSurfaceDisplayState.quantizeLevel(-0.2) == 0.0)
        #expect(NotchSurfaceDisplayState.quantizeLevel(1.4) == 1.0)
        #expect(NotchSurfaceDisplayState.quantizeLevel(0.21) == 0.20)
        #expect(NotchSurfaceDisplayState.quantizeLevel(0.22) == 0.20)
        #expect(NotchSurfaceDisplayState.quantizeLevel(0.23) == 0.25)

        let first = NotchSurfacePresentation.listening(
            modeLabel: "Dictating",
            elapsed: 3,
            level: 0.21,
            liveText: nil,
            isSecureInput: false
        ).extract().displayState
        let second = NotchSurfacePresentation.listening(
            modeLabel: "Dictating",
            elapsed: 3,
            level: 0.22,
            liveText: nil,
            isSecureInput: false
        ).extract().displayState
        #expect(first == second)
    }

    @Test
    func liveTextExpandsLayoutOnlyWhenNonEmptyAndNotSecure() {
        let withText = NotchSurfaceDisplayState.listening(
            modeLabel: "Listening",
            elapsedSeconds: 5,
            level: 0.4,
            liveText: "meeting notes draft",
            isSecureInput: false
        )
        #expect(withText.visibleLiveText == "meeting notes draft")
        #expect(withText.layoutKind == .listeningWithLiveText)

        let whitespaceOnly = NotchSurfaceDisplayState.listening(
            modeLabel: "Listening",
            elapsedSeconds: 5,
            level: 0.4,
            liveText: "   \n  ",
            isSecureInput: false
        )
        #expect(whitespaceOnly.visibleLiveText == nil)
        #expect(whitespaceOnly.layoutKind == .listening)
    }

    @Test
    func voiceMapperProtectsLiveTextDuringSecureInput() {
        let mapped = NotchSurfaceVoiceMapper.displayState(
            phase: .listening,
            intent: .dictate,
            elapsedSeconds: 8,
            inputLevelRMS: 0.1,
            livePartial: "secret phrase",
            isSecureInput: true,
            timeLimitWarningSeconds: nil,
            isConfirmingCancel: false,
            confirmCancelDurationSeconds: 0,
            interruptionReason: .none,
            lastFallbackReason: nil,
            hasAccessibilityAccess: true,
            fallbackNeedsCopy: false,
            accessibilitySetupGuidance: false,
            canRetryAudio: false,
            awaitingMicrophonePermission: false
        )
        #expect(mapped.visibleLiveText == nil)
        #expect(mapped.layoutKind == .listening)
    }

    @Test
    func voiceMapperSharesExactTitlesAndActionsWithVoiceHUDPresentation() {
        func map(
            _ phase: VoiceCapture.Phase,
            intent: VoiceCaptureIntent = .scratchpad,
            fallbackReason: VoiceTextInsertion.Reason? = nil,
            hasAccess: Bool = true,
            needsCopy: Bool = false,
            setupGuidance: Bool = false,
            confirmingCancel: Bool = false
        ) -> NotchSurfaceDisplayState {
            NotchSurfaceVoiceMapper.displayState(
                phase: phase,
                intent: intent,
                elapsedSeconds: 14,
                inputLevelRMS: 0.05,
                livePartial: "",
                isSecureInput: false,
                timeLimitWarningSeconds: nil,
                isConfirmingCancel: confirmingCancel,
                confirmCancelDurationSeconds: 42,
                interruptionReason: .none,
                lastFallbackReason: fallbackReason,
                hasAccessibilityAccess: hasAccess,
                fallbackNeedsCopy: needsCopy,
                accessibilitySetupGuidance: setupGuidance,
                canRetryAudio: true,
                awaitingMicrophonePermission: false
            )
        }

        #expect(map(.idle).isIdle)
        // No clock before the microphone is open.
        #expect(map(.starting) == .preparing(statusLabel: "Getting ready…"))
        #expect(map(.starting).layoutKind == .listening)
        #expect(map(.transcribing).layoutKind == .transcribing)
        #expect(map(.ready) == .confirmation(label: "Thought saved"))
        #expect(map(.inserted) == .confirmation(label: "Inserted"))
        #expect(map(.copied) == .confirmation(label: "Copied"))
        #expect(map(.copiedFallback, fallbackReason: .noAccessibilityPermission, hasAccess: false) ==
            .error(message: "Accessibility needed — copied", actionTitle: "Allow…"))
        #expect(map(.copiedFallback, fallbackReason: .noAccessibilityPermission, hasAccess: false, setupGuidance: true) ==
            .error(message: "Enable Rasc in Accessibility", actionTitle: "Settings…"))
        #expect(map(.copiedFallback, needsCopy: true) ==
            .error(message: "Text ready — Copy", actionTitle: "Copy"))
        #expect(map(.issue(.secureInputBlocked)) ==
            .error(message: "Secure field active", actionTitle: nil))
        #expect(map(.listening, confirmingCancel: true) ==
            .error(message: "Discard 0:42?", actionTitle: "Discard Esc", secondaryTitle: "Resume"))

        let states: [NotchSurfaceDisplayState] = [
            map(.listening, intent: .dictate),
            map(.transcribing),
            map(.inserted),
            map(.issue(.permission)),
        ]
        for state in states {
            #expect(!state.accessibilityLabel.isEmpty)
        }
    }

    @Test
    func formatsElapsedDurationsWithTabularFriendlyPrecision() {
        #expect(NotchSurfaceDisplayState.formattedElapsed(-4) == "0:00")
        #expect(NotchSurfaceDisplayState.formattedElapsed(7) == "0:07")
        #expect(NotchSurfaceDisplayState.formattedElapsed(724) == "12:04")
        #expect(NotchSurfaceDisplayState.formattedElapsed(3725) == "1:02:05")
    }

    @Test
    func motionBudgetStaysWithin250ms() {
        #expect(NotchSurfaceMotion.morphDuration <= 0.25)
        #expect(NotchSurfaceMotion.reduceMotionFadeDuration <= 0.25)
        #expect(NotchSurfaceMotion.reduceMotionFadeDuration < NotchSurfaceMotion.morphDuration)
    }

    @Test
    func wingsGrowWithTheirLabelAndStopAtTheMaximum() {
        let screen = NotchScreenDescriptor(
            frame: CGRect(x: 0, y: 0, width: 1512, height: 982),
            visibleFrame: CGRect(x: 0, y: 0, width: 1512, height: 944),
            safeAreaInsetsTop: 38,
            auxiliaryTopLeftArea: CGRect(x: 0, y: 944, width: 656, height: 38),
            auxiliaryTopRightArea: CGRect(x: 856, y: 944, width: 656, height: 38)
        )
        let metrics = NotchSurfaceMetrics.standard
        func wing(_ label: CGFloat) -> CGFloat {
            NotchSurfaceGeometry.layout(for: .confirmation, screen: screen, labelWidth: label).rightWingWidth
        }
        #expect(wing(10) == metrics.compactWingWidth)
        #expect(wing(90) == 90 + metrics.wingLabelPadding)
        #expect(wing(900) == metrics.maximumWingWidth)
    }

    @Test
    @MainActor
    func capsuleWidensForItsControlsWithoutMovingWhatItSays() {
        let screen = NotchScreenDescriptor(
            frame: CGRect(x: 0, y: 0, width: 2560, height: 1440), visibleFrame: CGRect(x: 0, y: 0, width: 2560, height: 1415)
        )
        let actions = NotchSurfaceActions(onTapBody: {}, onPrimaryAction: {}, onDismiss: {})
        func layout(_ state: NotchSurfaceDisplayState, _ kind: NotchSurfaceLayoutKind) -> NotchSurfaceLayout {
            NotchSurfaceGeometry.layout(
                for: kind, screen: screen, labelWidth: NotchSurfaceController.labelWidth(for: state),
                rowWidth: NotchSurfaceController.controlsRowWidth(for: state, actions: actions)
            )
        }
        for state: NotchSurfaceDisplayState in [
            .preparing(statusLabel: "Getting ready…"),
            .listening(modeLabel: "Dictating", elapsedSeconds: 3, level: 0, liveText: nil, isSecureInput: false),
            .transcribing(elapsedSeconds: 3, statusLabel: "Transcribing…"),
            .confirmation(label: "Thought saved"),
        ] {
            let resting = layout(state, state.layoutKind), open = layout(state, .listeningControls)
            #expect(open.panelRect.height == resting.panelRect.height)
            #expect(open.panelRect.width > resting.panelRect.width)
            #expect(open.panelRect.midX == resting.panelRect.midX)
            #expect(!open.hasBody)
        }
    }

    @Test
    @MainActor
    func aTickingClockNeverResizesTheSurface() {
        func width(_ seconds: Int, remaining: Int? = nil) -> CGFloat {
            NotchSurfaceController.labelWidth(for: .listening(
                modeLabel: "Dictating", elapsedSeconds: seconds, level: 0, liveText: nil, isSecureInput: false, timeLimitWarningSeconds: remaining
            ))
        }
        #expect(width(1) == width(58))
        #expect(width(600) == width(3_599))
        #expect(width(0, remaining: 30) == width(0, remaining: 11))
    }

    @Test
    func onlyNewContentSwapsNotTicks() {
        func listening(_ seconds: Int, _ text: String?) -> NotchSurfaceDisplayState {
            .listening(modeLabel: "Dictating", elapsedSeconds: seconds, level: Double(seconds) / 10, liveText: text, isSecureInput: false)
        }
        #expect(listening(1, nil).contentKey == listening(2, nil).contentKey)
        #expect(listening(1, "send").contentKey == listening(2, "send the").contentKey)
        #expect(listening(1, nil).contentKey != listening(1, "send").contentKey)
        #expect(NotchSurfaceDisplayState.confirmation(label: "Inserted").contentKey != NotchSurfaceDisplayState.confirmation(label: "Thought saved").contentKey)
    }

    @Test
    func recentWordsNeverBreakMidWord() {
        let text = "send the revised proposal today and book the call"
        #expect(NotchSurfaceDisplayState.recentWords(of: text, limit: 200).joined(separator: " ") == text)
        #expect(NotchSurfaceDisplayState.recentWords(of: text, limit: 14).joined(separator: " ") == "…book the call")
        #expect(NotchSurfaceDisplayState.recentWords(of: "incomprehensibilities", limit: 4) == ["incomprehensibilities"])
        #expect(NotchSurfaceDisplayState.recentWords(of: "  ", limit: 10).isEmpty)
    }

    @Test
    @MainActor
    func recordingOutranksAMeetingThatComesBackAfterwards() {
        guard NSApp != nil else { return }
        let controller = NotchSurfaceController()
        let meeting = NotchSurfaceDisplayState.meetingCompact(elapsedSeconds: 60, isMutedOrSilentWarning: false)
        let listening = NotchSurfaceDisplayState.listening(
            modeLabel: "Dictating", elapsedSeconds: 1, level: 0, liveText: nil, isSecureInput: false
        )
        controller.update(displayState: meeting, owner: .meeting)
        controller.update(displayState: listening, owner: .voice)
        #expect(controller.model.displayState == listening)

        // Meeting ticks keep arriving and must not take the surface back.
        controller.update(displayState: .meetingCompact(elapsedSeconds: 61, isMutedOrSilentWarning: false), owner: .meeting)
        #expect(controller.model.displayState == listening)

        controller.hide(owner: .voice)
        #expect(controller.model.displayState == .meetingCompact(elapsedSeconds: 61, isMutedOrSilentWarning: false))
        controller.hide(owner: .meeting)
        #expect(!controller.isShowing(.meeting))
    }

    @Test
    @MainActor
    func clickThroughPassesMouseEventsWhenNoInteractiveActionExists() {
        let listening = NotchSurfaceDisplayState.listening(
            modeLabel: "Dictating",
            elapsedSeconds: 3,
            level: 0.2,
            liveText: nil,
            isSecureInput: false
        )
        let dismissOnly = NotchSurfaceActions(onDismiss: {})
        #expect(NotchSurfaceHitTesting.shouldIgnoreMouseEvents(displayState: listening, actions: dismissOnly))
        #expect(NotchSurfaceHitTesting.shouldIgnoreMouseEvents(displayState: .idle, actions: NotchSurfaceActions(onPrimaryAction: {})))

        // Whatever draws a button must receive the click.
        for state: NotchSurfaceDisplayState in [
            .error(message: "Secure field", actionTitle: nil),
            .preparing(statusLabel: "Getting ready…"),
            .transcribing(elapsedSeconds: 3)
        ] {
            #expect(!NotchSurfaceHitTesting.shouldIgnoreMouseEvents(displayState: state, actions: dismissOnly))
            #expect(NotchSurfaceHitTesting.shouldIgnoreMouseEvents(displayState: state, actions: .none))
        }
        #expect(NotchSurfaceHitTesting.shouldIgnoreMouseEvents(displayState: .confirmation(label: "Inserted"), actions: dismissOnly))

        let withPrimary = NotchSurfaceActions(onPrimaryAction: {})
        #expect(!NotchSurfaceHitTesting.shouldIgnoreMouseEvents(
            displayState: .error(message: "Accessibility needed — copied", actionTitle: "Allow…"),
            actions: withPrimary
        ))

        let withBodyTap = NotchSurfaceActions(onTapBody: {})
        #expect(!NotchSurfaceHitTesting.shouldIgnoreMouseEvents(
            displayState: .confirmation(label: "Thought saved"),
            actions: withBodyTap
        ))

        let meetingCompact = NotchSurfacePresentation.meetingCompact(
            elapsed: 724,
            youLevel: 0.42,
            othersLevel: 0.87,
            isMutedOrSilentWarning: false,
            onOpenNote: {},
            onStop: {}
        ).extract()
        #expect(!NotchSurfaceHitTesting.shouldIgnoreMouseEvents(
            displayState: meetingCompact.displayState,
            actions: meetingCompact.actions
        ))
        #expect(meetingCompact.actions.onTapBody != nil)
        #expect(meetingCompact.actions.onPrimaryAction != nil)

        if case let .meetingCompact(elapsedSeconds, youLevel, othersLevel, isWarning) = meetingCompact.displayState {
            #expect(elapsedSeconds == 724)
            #expect(abs(youLevel - 0.40) < 1e-9)
            #expect(abs(othersLevel - 0.85) < 1e-9)
            #expect(!isWarning)
        } else {
            Issue.record("Expected meetingCompact display state")
        }

        let meetingExpanded = NotchSurfacePresentation.meetingExpanded(
            elapsed: 724,
            youLevel: 0.21,
            othersLevel: 0.22,
            lastSpeaker: "Others",
            lastLine: "Let's confirm Friday.",
            warningText: nil,
            onOpenNote: {},
            onStop: {}
        ).extract()
        #expect(!NotchSurfaceHitTesting.shouldIgnoreMouseEvents(
            displayState: meetingExpanded.displayState,
            actions: meetingExpanded.actions
        ))
        #expect(meetingExpanded.actions.onTapBody != nil)
        #expect(meetingExpanded.actions.onPrimaryAction != nil)
    }

    @Test
    func meetingCompactExpandsCleanlyOnHoverAndQuantizesDualLevels() {
        let compact = NotchSurfaceDisplayState.meetingCompact(
            elapsedSeconds: 125,
            youLevel: 0.30,
            othersLevel: 0.65,
            isMutedOrSilentWarning: true
        )
        #expect(compact.layoutKind == .meetingCompact)
        #expect(compact.isMeetingState)
        // The warning's own words are read, whichever source it is about.
        let spoken = compact.accessibilityValue(isMeetingPaused: false, meetingWarning: MeetingCopy.microphoneLostWarning)
        #expect(spoken.contains("microphone"))
        #expect(!spoken.contains("Others"))

        // Quiet jitter in both tracks quantizes to identical state so SwiftUI skips redraws.
        let tickA = NotchSurfacePresentation.meetingCompact(
            elapsed: 125,
            youLevel: 0.01,
            othersLevel: 0.21,
            isMutedOrSilentWarning: false,
            onOpenNote: nil,
            onStop: nil
        ).extract().displayState
        let tickB = NotchSurfacePresentation.meetingCompact(
            elapsed: 125,
            youLevel: 0.02,
            othersLevel: 0.22,
            isMutedOrSilentWarning: false,
            onOpenNote: nil,
            onStop: nil
        ).extract().displayState
        #expect(tickA == tickB)

        let unhovered = compact.expandedForMeetingHover(
            isHovered: false,
            lastSpeakerLabel: "You",
            lastLine: "Should stay compact."
        )
        #expect(unhovered == compact)

        let expanded = compact.expandedForMeetingHover(
            isHovered: true,
            lastSpeakerLabel: "Others",
            lastLine: "Let's review the roadmap."
        )
        #expect(expanded.layoutKind == .meetingExpanded)
        #expect(expanded == .meetingExpanded(
            elapsedSeconds: 125,
            youLevel: 0.30,
            othersLevel: 0.65,
            lastSpeakerLabel: "Others",
            lastLine: "Let's review the roadmap.",
            warningText: "Check the meeting"
        ))
    }

    @Test
    @MainActor
    func modelDedupsIdenticalUpdatesAndUpdatesActionsQuietly() {
        let model = NotchSurfaceModel()
        let state = NotchSurfaceDisplayState.listening(
            modeLabel: "Listening",
            elapsedSeconds: 4,
            level: 0.25,
            liveText: nil,
            isSecureInput: false
        )
        let layout = NotchSurfaceLayout.idle

        let firstChanged = model.apply(displayState: state, layout: layout, actions: .none)
        #expect(firstChanged)

        let secondChanged = model.apply(displayState: state, layout: layout, actions: .none)
        #expect(!secondChanged)

        var notifications = 0
        let cancellable = model.objectWillChange.sink { _ in notifications += 1 }
        defer { cancellable.cancel() }

        var tapped = false
        model.updateActions(NotchSurfaceActions(onTapBody: { tapped = true }))
        #expect(notifications == 0)
        model.actions.onTapBody?()
        #expect(tapped)
    }

    @Test
    @MainActor
    func hideRetainsVisibleStateWhileAnimating() {
        let controller = NotchSurfaceController()
        controller.hide()
        #expect(controller.model.displayState.isIdle)
        #expect(!controller.isVisible)

        let initial = NotchSurfaceDisplayState.listening(
            modeLabel: "Listening",
            elapsedSeconds: 2,
            level: 0.2,
            liveText: nil,
            isSecureInput: false
        )
        // Only exercise real AppKit panel display when an NSApplication instance is active.
        guard NSApp != nil else { return }

        controller.update(displayState: initial, actions: .none)
        #expect(controller.panel?.ignoresMouseEvents == true)

        controller.hide()
        // Mouse events are always ignored during and after hide.
        #expect(controller.panel?.ignoresMouseEvents == true)
        // The last visible state stays drawn until it is gone, with Reduce Motion too.
        #expect(controller.model.displayState == initial)
    }
}
