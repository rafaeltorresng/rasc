import AppKit
import Testing
@testable import Rasc

@MainActor
@Suite(.serialized)
struct MenuBarUpdateTests {
    /// The dot on the icon says that there is an update: the menu under it must offer it first.
    @Test func anAvailableUpdateComesFirstInTheMenu() async throws {
        _ = NSApplication.shared
        AppUpdaterState.shared.clearAvailableUpdate()
        defer { AppUpdaterState.shared.clearAvailableUpdate() }
        let owner = MenuOwner()
        let controller = MenuBarController(delegate: owner)
        let menu = try #require(controller.menu)
        func shown() -> [String] { menu.items.filter { !$0.isHidden && !$0.isSeparatorItem }.map(\.title) }

        #expect(shown().first == "Open Scratchpad")
        #expect(shown().contains("Check for Updates…"))
        #expect(menu.items.first { !$0.isHidden }?.isSeparatorItem == false)

        AppUpdaterState.shared.markUpdateAvailable(displayVersion: "9.1", buildVersion: "910")
        try await wait { shown().first == "Update Rasc to 9.1…" }
        #expect(!shown().contains("Check for Updates…"))
        let item = try #require(menu.items.first)
        #expect(item.isEnabled && item.image != nil)
        #expect(menu.items[1].isSeparatorItem && !menu.items[1].isHidden)
        menu.performActionForItem(at: 0)
        #expect(owner.updateChecks == 1)

        AppUpdaterState.shared.clearAvailableUpdate()
        try await wait { shown().first == "Open Scratchpad" }
        #expect(shown().contains("Check for Updates…"))
    }

    private func wait(until predicate: () -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(30))
        while !predicate(), ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(8)) }
        try #require(predicate())
    }
}

@MainActor
private final class MenuOwner: MenuBarControllerDelegate {
    var updateChecks = 0
    func menuBarOpenHome() {}
    func menuBarExportThoughts() {}
    func menuBarOpenScratch() {}
    func menuBarNewScratch() {}
    func menuBarOpenSearch() {}
    func menuBarOpenSettings() {}
    func menuBarCheckForUpdates() { updateChecks += 1 }
    func menuBarSendFeedback() {}
    func menuBarQuit() {}
    var menuBarNeedsStorageRecovery: Bool { false }
    func menuBarRetryStorageRecovery() {}
    var menuBarMeeting: MeetingMenuState { .idle }
    func menuBarMeeting(_ command: MeetingMenuState.Command) {}
    #if DEBUG
    func menuBarResetOnboarding() {}
    #endif
}
