import RascCore
import AppKit

enum RascWindowInitialPlacement: Equatable {
    case geometricCenter
    case opticalCenter(verticalRatio: CGFloat = 0.55)

    func origin(for windowSize: NSSize, in visibleFrame: NSRect) -> NSPoint {
        switch self {
        case .geometricCenter:
            WindowFramePlacement.centeredOrigin(for: windowSize, in: visibleFrame)
        case let .opticalCenter(verticalRatio):
            RascWindowPlacement.opticalCenterOrigin(
                for: windowSize,
                in: visibleFrame,
                verticalRatio: verticalRatio
            )
        }
    }
}

enum RascWindowPlacement {
    static let scratchpadOpticalVerticalRatio: CGFloat = 0.55

    static func opticalCenterOrigin(
        for windowSize: NSSize,
        in visibleFrame: NSRect,
        verticalRatio: CGFloat = scratchpadOpticalVerticalRatio
    ) -> NSPoint {
        WindowFramePlacement.clampedOrigin(
            NSPoint(
                x: visibleFrame.midX - windowSize.width / 2,
                y: visibleFrame.minY + visibleFrame.height * verticalRatio - windowSize.height / 2
            ),
            for: windowSize,
            in: visibleFrame
        )
    }

    @MainActor
    static func placeScratchpad(
        window: NSWindow,
        store: WindowFrameStore,
        excludingProcessID: pid_t,
        screens: [NSScreen] = NSScreen.screens
    ) {
        let targetScreen = presentationScreen(excludingProcessID: excludingProcessID, screens: screens)
        if !store.hasSavedFrame {
            let contentSize = if let targetScreen {
                WindowFramePlacement.fittedContentSize(
                    RascWindowMetrics.scratchpadDefault,
                    minimum: RascWindowMetrics.scratchpadMinimum,
                    in: targetScreen.visibleFrame
                )
            } else {
                RascWindowMetrics.scratchpadDefault
            }
            window.setContentSize(contentSize)
        }

        store.restore(
            into: window,
            on: targetScreen,
            initialPlacement: .opticalCenter(),
            screens: screens
        )
    }

    @MainActor
    static func ensureScratchpadVisible(
        window: NSWindow,
        store: WindowFrameStore,
        excludingProcessID: pid_t,
        reason: String,
        screens: [NSScreen] = NSScreen.screens
    ) {
        store.ensureVisible(
            window,
            on: presentationScreen(excludingProcessID: excludingProcessID, screens: screens),
            initialPlacement: .opticalCenter(),
            screens: screens,
            reason: reason
        )
    }

    @MainActor
    static func placeHome(
        window: NSWindow,
        store: WindowFrameStore,
        excludingProcessID: pid_t,
        screens: [NSScreen] = NSScreen.screens
    ) {
        let targetScreen = presentationScreen(excludingProcessID: excludingProcessID, screens: screens)
        if !store.hasSavedFrame {
            let contentSize = if let targetScreen {
                WindowFramePlacement.fittedContentSize(
                    RascWindowMetrics.homeDefault,
                    minimum: RascWindowMetrics.homeMinimum,
                    in: targetScreen.visibleFrame
                )
            } else {
                RascWindowMetrics.homeDefault
            }
            window.setContentSize(contentSize)
        }

        store.restore(
            into: window,
            on: targetScreen,
            initialPlacement: .geometricCenter,
            screens: screens
        )
    }

    @MainActor
    static func ensureHomeVisible(
        window: NSWindow,
        store: WindowFrameStore,
        excludingProcessID: pid_t,
        reason: String,
        screens: [NSScreen] = NSScreen.screens
    ) {
        store.ensureVisible(
            window,
            on: presentationScreen(excludingProcessID: excludingProcessID, screens: screens),
            initialPlacement: .geometricCenter,
            screens: screens,
            reason: reason
        )
    }

    @MainActor
    static func placeOnboarding(
        window: NSWindow,
        excludingProcessID: pid_t,
        screens: [NSScreen] = NSScreen.screens
    ) {
        guard let screen = presentationScreen(excludingProcessID: excludingProcessID, screens: screens)
            ?? screens.first
        else {
            window.setContentSize(RascWindowMetrics.onboarding)
            return
        }

        let contentSize = WindowFramePlacement.fittedContentSize(
            RascWindowMetrics.onboarding,
            minimum: RascWindowMetrics.onboardingMinimum,
            in: screen.visibleFrame
        )
        window.setContentSize(contentSize)

        window.setFrameOrigin(
            RascWindowInitialPlacement.geometricCenter.origin(
                for: window.frame.size,
                in: screen.visibleFrame
            )
        )
    }

    private static func presentationScreen(
        excludingProcessID: pid_t,
        screens: [NSScreen]
    ) -> NSScreen? {
        WindowFramePlacement.targetPresentationScreen(
            excludingProcessID: excludingProcessID,
            screens: screens
        )
    }
}
