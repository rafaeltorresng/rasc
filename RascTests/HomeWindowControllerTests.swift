import AppKit
import Testing
@testable import Rasc
@testable import RascCore

@Suite(.serialized)
@MainActor
struct HomeWindowControllerTests {
    @Test
    func homeUsesIndependentFrameStoreKey() throws {
        let userDefaults = UserDefaults(suiteName: "RascTests.\(UUID().uuidString)")!
        let scratchpadStore = WindowFrameStore.scratchpad(userDefaults: userDefaults)
        let homeStore = WindowFrameStore.home(userDefaults: userDefaults)

        let scratchpadWindow = NSWindow(
            contentRect: NSRect(x: 120, y: 180, width: 520, height: 340),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        let homeWindow = NSWindow(
            contentRect: NSRect(x: 240, y: 260, width: 1_000, height: 680),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )

        scratchpadStore.save(scratchpadWindow)
        homeStore.save(homeWindow)

        #expect(userDefaults.string(forKey: WindowFrameStore.scratchpadFrameKey) != nil)
        #expect(userDefaults.string(forKey: WindowFrameStore.homeFrameKey) != nil)
        #expect(
            userDefaults.string(forKey: WindowFrameStore.scratchpadFrameKey)
                != userDefaults.string(forKey: WindowFrameStore.homeFrameKey)
        )
    }

    @Test
    func openingHomeDoesNotResizeScratchpad() async throws {
        let userDefaults = UserDefaults(suiteName: "RascTests.\(UUID().uuidString)")!
        let scratchpadStore = WindowFrameStore.scratchpad(userDefaults: userDefaults)
        let homeStore = WindowFrameStore.home(userDefaults: userDefaults)
        let controller = try makePanelController(windowFrameStore: scratchpadStore)
        let fixedFrame = NSRect(x: 100, y: 200, width: 520, height: 340)
        controller.panel.setFrame(fixedFrame, display: false)

        let homeController = HomeWindowController(windowFrameStore: homeStore)
        homeController.show(
            repository: controller.repository,
            onOpenNote: { _ in },
            onNewScratch: {}
        )

        #expect(controller.panel.frame == fixedFrame)
        #expect(homeController.isVisible)
    }

    @Test
    func homeAndMeetingKeepTheirSizeAndTheirMinimum() async throws {
        let defaults = UserDefaults(suiteName: "RascTests.WindowMinimum.\(UUID().uuidString)")!
        let panel = try makePanelController(windowFrameStore: .scratchpad(userDefaults: defaults))
        let home = HomeWindowController(windowFrameStore: .home(userDefaults: defaults))
        defer { home.close() }
        home.show(repository: panel.repository, onOpenNote: { _ in }, onNewScratch: {})
        let homeWindow = try #require(home.window)
        #expect(homeWindow.minSize == RascWindowMetrics.homeMinimum)
        #expect(homeWindow.frame.width >= RascWindowMetrics.homeMinimum.width)
        #expect(homeWindow.frame.height >= RascWindowMetrics.homeMinimum.height)

        let meeting = MeetingWindowController(
            model: MeetingWindowModel(session: StubMeetingSessionController(defaults: defaults), repository: panel.repository),
            frameStore: WindowFrameStore(frameKey: "meetingWindowFrame", userDefaults: defaults)
        )
        meeting.showLive(takingFocus: false)
        let meetingWindow = try #require(meeting.window)
        defer { meetingWindow.close() }
        #expect(meetingWindow.minSize == MeetingWindowController.minimumSize)
        #expect(meetingWindow.frame.width >= MeetingWindowController.minimumSize.width)
        #expect(meetingWindow.frame.height >= MeetingWindowController.minimumSize.height)
    }

    @Test
    func reopeningHomeFocusesTheSearchField() async throws {
        let defaults = UserDefaults(suiteName: "RascTests.HomeFocus.\(UUID().uuidString)")!
        let panel = try makePanelController(windowFrameStore: .scratchpad(userDefaults: defaults))
        let home = HomeWindowController(windowFrameStore: .home(userDefaults: defaults))
        defer { home.close() }

        home.show(repository: panel.repository, onOpenNote: { _ in }, onNewScratch: {})
        // Opening Home makes its window key asynchronously; a fixed delay flakes on busy runners.
        let opened = await waitUntil { home.window?.isVisible == true && home.isKeyWindow }
        #expect(opened)
        let window = try #require(home.window)
        window.makeFirstResponder(nil)

        home.show(repository: panel.repository, onOpenNote: { _ in }, onNewScratch: {})
        // The focus lands asynchronously after the hosting controller is rebuilt;
        // poll instead of assuming a fixed delay (fixed delays flake on busy runners).
        let focused = await waitUntil {
            guard let editor = window.firstResponder as? NSTextView else { return false }
            return (editor.delegate as? NSTextField)?.placeholderString == "Search thoughts…"
        }
        #expect(focused)
    }

    @Test
    func toggleHomeOpensAndClosesHome() async throws {
        let bootstrap = AppBootstrap()
        bootstrap.start()

        #expect(await waitUntil { bootstrap.panelIfReady() != nil })

        #expect(!bootstrap.homeIsVisible)
        await bootstrap.toggleHome()
        #expect(bootstrap.homeIsVisible)
        await bootstrap.toggleHome()
        #expect(!bootstrap.homeIsVisible)
    }

    @Test
    func openingHomeTwiceKeepsItOpen() async throws {
        let bootstrap = AppBootstrap()
        bootstrap.start()

        #expect(await waitUntil { bootstrap.panelIfReady() != nil })

        await bootstrap.openHome()
        #expect(bootstrap.homeIsVisible)
        await bootstrap.openHome()
        #expect(bootstrap.homeIsVisible)
    }

    @Test
    func finishingOnboardingOpensHome() async throws {
        let suiteName = "RascTests.OnboardingFinish.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let bootstrap = AppBootstrap()
        bootstrap.start()
        let coordinator = OnboardingCoordinator(
            store: OnboardingStore(userDefaults: defaults),
            activeNoteStore: ActiveNoteStore(userDefaults: defaults),
            windowFrameStore: WindowFrameStore(userDefaults: defaults)
        )
        await coordinator.prepare(bootstrap: bootstrap, forceReset: true)

        coordinator.finish()
        #expect(await waitUntil { bootstrap.homeIsVisible })
        await bootstrap.toggleHome()
    }

    @Test
    func closingHomeDoesNotTerminateApplication() {
        let delegate = AppDelegate()
        #expect(delegate.applicationShouldTerminateAfterLastWindowClosed(NSApp) == false)
    }

    @Test
    func restoresAndPersistsHomeFrameIndependently() throws {
        let userDefaults = UserDefaults(suiteName: "RascTests.\(UUID().uuidString)")!
        let homeStore = WindowFrameStore.home(userDefaults: userDefaults)
        let window = NSWindow(
            contentRect: NSRect(x: 180, y: 220, width: 980, height: 660),
            styleMask: [.titled, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        let savedFrame = window.frame
        homeStore.save(window)

        #expect(userDefaults.string(forKey: WindowFrameStore.homeFrameKey) != nil)

        let restoredWindow = NSWindow(
            contentRect: .zero,
            styleMask: [.titled, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        homeStore.restore(into: restoredWindow, on: NSScreen.main)

        #expect(restoredWindow.frame == savedFrame)
    }

    @Test
    func closingHomeDefersContentReleaseForFastReopen() async throws {
        let suite = "RascTests.HomeDeferredFastReopen.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let panel = try makePanelController(windowFrameStore: .scratchpad(userDefaults: defaults))
        defer { try? panel.repository.closeForTesting() }
        _ = try await panel.repository.createScratch(content: "Fast reopen cached thought")

        let home = HomeWindowController(
            windowFrameStore: .home(userDefaults: defaults),
            hiddenReleaseGracePeriod: .milliseconds(250)
        )
        defer { home.close() }

        home.show(repository: panel.repository, onOpenNote: { _ in }, onNewScratch: {})
        #expect(await waitUntil { home.isVisible && home.hasAttachedContentViewController })

        home.close()
        #expect(!home.isVisible)
        #expect(home.hasAttachedContentViewController)

        home.show(repository: panel.repository, onOpenNote: { _ in }, onNewScratch: {})
        #expect(await waitUntil { home.isVisible && home.hasAttachedContentViewController })
        // Stay inside the 250 ms hidden-release grace so a reopen keeps the cached content.
        try await Task.sleep(for: .milliseconds(260))

        #expect(home.isVisible)
        #expect(home.hasAttachedContentViewController)
    }

    @Test
    func closingHomeReleasesContentAfterGracePeriodAndOnExplicitRelease() async throws {
        let suite = "RascTests.HomeDeferredExpire.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let panel = try makePanelController(windowFrameStore: .scratchpad(userDefaults: defaults))
        defer { try? panel.repository.closeForTesting() }
        _ = try await panel.repository.createScratch(content: "Deferred teardown thought")

        let home = HomeWindowController(
            windowFrameStore: .home(userDefaults: defaults),
            hiddenReleaseGracePeriod: .milliseconds(60)
        )
        defer { home.close() }

        home.show(repository: panel.repository, onOpenNote: { _ in }, onNewScratch: {})
        _ = await waitUntil { home.loadedNoteCount == 1 }
        #expect(home.hasAttachedContentViewController)

        home.close()
        #expect(!home.isVisible)
        #expect(home.hasAttachedContentViewController)

        let releasedAfterGrace = await waitUntil { !home.hasAttachedContentViewController }
        #expect(releasedAfterGrace)
        #expect(home.loadedNoteCount == 0)

        home.show(repository: panel.repository, onOpenNote: { _ in }, onNewScratch: {})
        _ = await waitUntil { home.loadedNoteCount == 1 }
        home.releaseHiddenContentIfNeeded()
        #expect(home.hasAttachedContentViewController)
        #expect(home.loadedNoteCount == 1)

        home.close()
        home.releaseHiddenContentIfNeeded()
        #expect(!home.hasAttachedContentViewController)
        #expect(home.loadedNoteCount == 0)
    }

    private func makePanelController(
        windowFrameStore: WindowFrameStore
    ) throws -> PanelController {
        let databaseURL = FileManager.default.temporaryDirectory
            .appending(path: UUID().uuidString)
            .appendingPathExtension("sqlite")
        return PanelController(
            repository: try NoteRepository(databaseURL: databaseURL),
            windowFrameStore: windowFrameStore
        )
    }

    /// Polls until the predicate holds, with a generous deadline; returns the final value.
    private func waitUntil(_ predicate: @MainActor () -> Bool, timeout: Duration = .seconds(60)) async -> Bool {
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            if predicate() { return true }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return predicate()
    }
}
