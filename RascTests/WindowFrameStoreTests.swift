import AppKit
import Testing
@testable import Rasc
@testable import RascCore

@Suite
struct WindowFramePlacementTests {
    @Test
    func requiresMinimumVisibleIntersection() {
        let visible = NSRect(x: 0, y: 0, width: 1_440, height: 900)
        let onscreen = NSRect(x: 100, y: 100, width: 520, height: 340)
        let offscreen = NSRect(x: 2_000, y: 2_000, width: 520, height: 340)

        #expect(WindowFramePlacement.isVisible(frame: onscreen, in: visible))
        #expect(!WindowFramePlacement.isVisible(frame: offscreen, in: visible))
    }

    @Test
    func centersWithinVisibleFrame() {
        let visible = NSRect(x: 100, y: 100, width: 800, height: 600)
        let origin = WindowFramePlacement.centeredOrigin(
            for: RascWindowMetrics.scratchpadDefault,
            in: visible
        )

        #expect(origin.x == visible.midX - RascWindowMetrics.scratchpadDefault.width / 2)
        #expect(origin.y == visible.midY - RascWindowMetrics.scratchpadDefault.height / 2)
    }

    @Test
    func mainSurfacesUseIntentionalCompactBounds() {
        #expect(RascWindowMetrics.scratchpadDefault.width <= 640)
        #expect(RascWindowMetrics.scratchpadDefault.height <= 380)
        #expect(RascWindowMetrics.scratchpadMinimum.width < RascWindowMetrics.scratchpadDefault.width)
        #expect(RascWindowMetrics.scratchpadDefault.width < RascWindowMetrics.scratchpadMaximum.width)
        #expect(RascWindowMetrics.scratchpadMinimum.height < RascWindowMetrics.scratchpadDefault.height)
        #expect(RascWindowMetrics.scratchpadDefault.height < RascWindowMetrics.scratchpadMaximum.height)

        #expect(RascWindowMetrics.onboardingMinimum.width < RascWindowMetrics.onboarding.width)
        #expect(RascWindowMetrics.onboarding.width < RascWindowMetrics.onboardingMaximum.width)
        #expect(RascWindowMetrics.onboardingMinimum.height < RascWindowMetrics.onboarding.height)
        #expect(RascWindowMetrics.onboarding.height <= RascWindowMetrics.onboardingMaximum.height)
        #expect(RascWindowMetrics.onboarding.height >= 640)

        #expect(RascTransientPanelSizing.maximumHeight < RascWindowMetrics.scratchpadDefault.height)
        #expect(RascTransientPanelSizing.searchMaximumHeight <= RascWindowMetrics.scratchpadDefault.height)
    }

    @Test
    func opticalCenterSitsAboveGeometricCenter() {
        let visible = NSRect(x: 100, y: 100, width: 800, height: 600)
        let size = RascWindowMetrics.scratchpadDefault
        let geometric = WindowFramePlacement.centeredOrigin(for: size, in: visible)
        let optical = RascWindowPlacement.opticalCenterOrigin(for: size, in: visible)

        #expect(optical.x == geometric.x)
        #expect(optical.y > geometric.y)
    }
}

@Suite(.serialized)
@MainActor
struct WindowFrameStoreTests {
    @Test
    func recentersOffscreenStoredFrameOnRestore() {
        let userDefaults = UserDefaults(suiteName: "RascTests.\(UUID().uuidString)")!
        let store = WindowFrameStore(userDefaults: userDefaults)
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: RascWindowMetrics.scratchpadDefault),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        let offscreenFrame = NSRect(
            x: 9_000,
            y: 9_000,
            width: RascWindowMetrics.scratchpadDefault.width,
            height: RascWindowMetrics.scratchpadDefault.height
        )

        userDefaults.set(NSStringFromRect(offscreenFrame), forKey: "scratchpadWindowFrame")
        store.restore(into: window, on: NSScreen.main)

        guard let screen = NSScreen.main else {
            Issue.record("No main screen available for window frame test")
            return
        }

        #expect(WindowFramePlacement.isVisible(frame: window.frame, in: screen.visibleFrame))
    }

    @Test
    func restoresSavedFrameWithoutRepositioning() {
        let userDefaults = UserDefaults(suiteName: "RascTests.\(UUID().uuidString)")!
        let store = WindowFrameStore.home(userDefaults: userDefaults)
        let savedFrame = NSRect(x: 220, y: 180, width: 980, height: 660)
        userDefaults.set(NSStringFromRect(savedFrame), forKey: WindowFrameStore.homeFrameKey)

        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: RascWindowMetrics.homeDefault),
            styleMask: [.titled, .resizable],
            backing: .buffered,
            defer: false
        )

        RascWindowPlacement.placeHome(
            window: window,
            store: store,
            excludingProcessID: NSRunningApplication.current.processIdentifier
        )

        #expect(window.frame == savedFrame)
    }

    @Test
    func scratchpadFirstOpenUsesOpticalPlacement() {
        let userDefaults = UserDefaults(suiteName: "RascTests.\(UUID().uuidString)")!
        let store = WindowFrameStore.scratchpad(userDefaults: userDefaults)
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: RascWindowMetrics.scratchpadDefault),
            styleMask: [.titled, .resizable],
            backing: .buffered,
            defer: false
        )

        guard let screen = NSScreen.main else {
            Issue.record("No main screen available for window frame test")
            return
        }

        RascWindowPlacement.placeScratchpad(
            window: window,
            store: store,
            excludingProcessID: NSRunningApplication.current.processIdentifier,
            screens: [screen]
        )

        let geometric = WindowFramePlacement.centeredOrigin(
            for: window.frame.size,
            in: screen.visibleFrame
        )
        let contentSize = window.contentRect(forFrameRect: window.frame).size
        #expect(contentSize == RascWindowMetrics.scratchpadDefault)
        #expect(window.frame.origin.y > geometric.y)
    }

    @Test
    func fittedContentSizePreservesDefaultOnNormalDisplayAndClampsOnCompactDisplay() {
        let normalVisible = NSRect(x: 0, y: 70, width: 1_512, height: 874)
        #expect(
            WindowFramePlacement.fittedContentSize(
                RascWindowMetrics.homeDefault,
                minimum: RascWindowMetrics.homeMinimum,
                in: normalVisible
            ) == RascWindowMetrics.homeDefault
        )
        #expect(
            WindowFramePlacement.fittedContentSize(
                RascWindowMetrics.scratchpadDefault,
                minimum: RascWindowMetrics.scratchpadMinimum,
                in: normalVisible
            ) == RascWindowMetrics.scratchpadDefault
        )

        let compactVisible = NSRect(x: 0, y: 60, width: 1_024, height: 540)
        let fittedHome = WindowFramePlacement.fittedContentSize(
            RascWindowMetrics.homeDefault,
            minimum: RascWindowMetrics.homeMinimum,
            in: compactVisible
        )
        #expect(fittedHome.width == 992)
        #expect(fittedHome.height == 508)

        let origin = WindowFramePlacement.centeredOrigin(for: fittedHome, in: compactVisible)
        #expect(origin.x >= compactVisible.minX)
        #expect(origin.y >= compactVisible.minY)
        #expect(origin.x + fittedHome.width <= compactVisible.maxX)
        #expect(origin.y + fittedHome.height <= compactVisible.maxY)
    }
}
