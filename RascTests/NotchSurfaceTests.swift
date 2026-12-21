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
        #expect(layout.panelRect.minY == Self.externalDisplay.visibleFrame.minY + NotchSurfaceMetrics.standard.floatingCapsuleBottomInset)
        #expect(abs(layout.panelRect.midX - Self.externalDisplay.visibleFrame.midX) <= 0.5)
    }

    @Test
    func fallsBackToFloatingCapsuleWhenMenuBarHidden() {
        #expect(NotchSurfaceGeometry.hasUsableNotch(for: Self.notchedFullscreenHiddenMenuBar))
        #expect(NotchSurfaceGeometry.presentationMode(for: Self.notchedFullscreenHiddenMenuBar) == .floatingCapsule)

        let layout = NotchSurfaceGeometry.layout(for: .meetingCompact, screen: Self.notchedFullscreenHiddenMenuBar)
        #expect(layout.mode == .floatingCapsule)
        #expect(layout.topEarWidth == 0)
        #expect(layout.panelRect.minY == Self.notchedFullscreenHiddenMenuBar.visibleFrame.minY + NotchSurfaceMetrics.standard.floatingCapsuleBottomInset)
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
            #expect(layout.notchBandHeight == notch.height)
            #expect(layout.panelRect.width == layout.leftWingWidth + notch.width + layout.rightWingWidth + 2 * layout.topEarWidth)

            let expectedExpanded = (kind == .listeningWithLiveText || kind == .error || kind == .meetingExpanded)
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
    func mapsVoicePhasesToNotchStatesAndAccessibilityLabels() {
        func map(
            _ phase: VoiceCapture.Phase,
            intent: VoiceCaptureIntent = .scratchpad,
            fallbackReason: VoiceTextInsertion.Reason? = nil,
            hasAccess: Bool = true,
            needsCopy: Bool = false,
            setupGuidance: Bool = false
        ) -> NotchSurfaceDisplayState {
            NotchSurfaceVoiceMapper.displayState(
                phase: phase,
                intent: intent,
                elapsedSeconds: 14,
                inputLevelRMS: 0.05,
                livePartial: "",
                isSecureInput: false,
                timeLimitWarningSeconds: nil,
                isConfirmingCancel: false,
                confirmCancelDurationSeconds: 0,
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
        #expect(map(.transcribing).layoutKind == .transcribing)
        #expect(map(.inserted) == .confirmation(label: "Inserted"))
        #expect(map(.copied) == .confirmation(label: "Copied"))
        #expect(map(.copiedFallback, fallbackReason: .noAccessibilityPermission, hasAccess: false) ==
            .error(message: "Accessibility needed — copied", actionTitle: "Allow…"))
        #expect(map(.copiedFallback, needsCopy: true) ==
            .error(message: "Text ready — clipboard kept", actionTitle: "Copy"))
        #expect(map(.issue(.secureInputBlocked)) ==
            .error(message: "Secure field active", actionTitle: nil))

        let states: [NotchSurfaceDisplayState] = [
            map(.listening, intent: .dictate),
            map(.transcribing),
            map(.inserted),
            map(.issue(.permission)),
            .meetingCompact(elapsedSeconds: 724, isMutedOrSilentWarning: false),
            .meetingExpanded(elapsedSeconds: 724, lastSpeaker: "Others", lastLine: "Ship Tuesday.", warningText: nil),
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
    func debugFeatureFlagDefaultsToFalse() {
        let suiteName = "RascTests.NotchSurface.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        #expect(!NotchSurfaceFeatureFlag.isEnabled(in: defaults))
        defaults.set(true, forKey: NotchSurfaceFeatureFlag.defaultsKey)
        #if DEBUG
        #expect(NotchSurfaceFeatureFlag.isEnabled(in: defaults))
        #else
        #expect(!NotchSurfaceFeatureFlag.isEnabled(in: defaults))
        #endif
    }

    @Test
    @MainActor
    func meetingPresentationExtractsActionsAndDisplaySeparately() {
        var opened = false
        var stopped = false

        let compact = NotchSurfacePresentation.meetingCompact(
            elapsed: 125.9,
            isMutedOrSilentWarning: true,
            onOpenNote: { opened = true },
            onStop: { stopped = true }
        ).extract()

        #expect(compact.displayState == .meetingCompact(elapsedSeconds: 125, isMutedOrSilentWarning: true))
        #expect(compact.displayState.layoutKind == .meetingCompact)
        #expect(compact.displayState.accessibilityValue.contains("check system audio"))

        compact.actions.onTapBody?()
        compact.actions.onPrimaryAction?()
        #expect(opened)
        #expect(stopped)

        let expanded = NotchSurfacePresentation.meetingExpanded(
            elapsed: 130,
            lastSpeaker: "Others",
            lastLine: "Let's finalize the date.",
            warningText: nil,
            onOpenNote: nil,
            onStop: nil
        ).extract()
        #expect(expanded.displayState.layoutKind == .meetingExpanded)
        #expect(expanded.displayState.accessibilityValue.contains("Others: Let's finalize the date."))
    }
}
