import Foundation
import KeyboardShortcuts
import Testing
@testable import Rasc
@testable import RascCore

struct GlobalShortcutMigrationTests {
    @Test
    func currentDefaultUsesOptionBackslash() {
        #expect(GlobalShortcutMigration.currentDefault.key == .backslash)
        #expect(GlobalShortcutMigration.currentDefault.modifiers == [.option])
    }

    @Test
    func previousDefaultWasOptionSpace() {
        #expect(GlobalShortcutMigration.previousDefault.key == .space)
        #expect(GlobalShortcutMigration.previousDefault.modifiers == [.option])
    }

    @Test
    @MainActor
    func homeToggleDefaultUsesCommandOptionBackslash() {
        let shortcut = KeyboardShortcuts.Name.toggleHome.initialShortcut
        #expect(shortcut?.key == .backslash)
        #expect(shortcut?.modifiers == [.command, .option])
    }

    @Test
    @MainActor
    func rejectsAssigningTheSameShortcutToBothGlobals() throws {
        try withShortcutStore { store in
            let shared = GlobalShortcutTrigger.chord(.init(.f6, modifiers: [.command, .option, .control]))
            #expect(store.set(shared, for: .toggleHome) == nil)
            let title = GlobalShortcutAction.toggleHome.title
            #expect(store.validate(proposed: shared, for: .toggleScratchpad) == .disallow(reason: "Already used by \(title)."))
            let free = GlobalShortcutTrigger.chord(.init(.f5, modifiers: [.command, .option, .control]))
            #expect(store.validate(proposed: free, for: .toggleScratchpad) == .allow)
        }
    }

    @Test
    @MainActor
    func customShortcutRoundTripsAndRestoreLeavesTheOtherShortcut() throws {
        try withShortcutStore { store in
            let scratchpadCustom = GlobalShortcutTrigger.chord(.init(.f5, modifiers: [.command, .option, .control]))
            let homeCustom = GlobalShortcutTrigger.chord(.init(.f6, modifiers: [.command, .option, .control]))
            #expect(store.set(scratchpadCustom, for: .toggleScratchpad) == nil)
            #expect(store.set(homeCustom, for: .toggleHome) == nil)

            #expect(store.trigger(for: .toggleScratchpad) == scratchpadCustom)
            #expect(store.restoreDefault(for: .toggleScratchpad))
            #expect(store.trigger(for: .toggleScratchpad) == GlobalShortcutAction.toggleScratchpad.defaultTrigger)
            #expect(store.trigger(for: .toggleHome) == homeCustom)
        }
    }

    @Test
    @MainActor
    func restoreDefaultRefusesWhenTheOtherGlobalUsesThatCombination() throws {
        try withShortcutStore { store in
            let scratchpadDefault = GlobalShortcutAction.toggleScratchpad.defaultTrigger
            let scratchpadCustom = GlobalShortcutTrigger.chord(.init(.f5, modifiers: [.command, .option, .control]))
            #expect(store.set(scratchpadCustom, for: .toggleScratchpad) == nil)
            #expect(store.set(scratchpadDefault, for: .toggleHome) == nil)

            #expect(!store.restoreDefault(for: .toggleScratchpad))
            #expect(store.trigger(for: .toggleScratchpad) == scratchpadCustom)
            #expect(store.trigger(for: .toggleHome) == scratchpadDefault)
        }
    }

    @Test
    @MainActor
    func clearingAGlobalShortcutDoesNotChangeTheOther() {
        withPreservedGlobalShortcuts {
            let homeCustom = KeyboardShortcuts.Shortcut(.f6, modifiers: [.command, .option, .control])
            KeyboardShortcuts.setShortcut(homeCustom, for: .toggleHome)
            KeyboardShortcuts.setShortcut(nil, for: .toggleScratchpad)

            #expect(GlobalShortcutFormatting.currentToggleShortcutDisplay() == "—")
            #expect(!GlobalShortcutFormatting.hasValidToggleShortcut())
            #expect(KeyboardShortcuts.getShortcut(for: .toggleHome) == homeCustom)
            #expect(GlobalShortcutFormatting.currentHomeShortcutDisplay() == homeCustom.description)
        }
    }

    @Test
    @MainActor
    func migratesLegacyOptionSpaceOnceAndRespectsExplicitOptionSpaceAfterward() throws {
        let suite = "GlobalShortcutMigrationTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        withPreservedGlobalShortcuts {
            KeyboardShortcuts.setShortcut(GlobalShortcutMigration.previousDefault, for: .toggleScratchpad)
            GlobalShortcutMigration.migrateFromPreviousDefaultIfNeeded(userDefaults: defaults)
            #expect(KeyboardShortcuts.getShortcut(for: .toggleScratchpad) == GlobalShortcutMigration.currentDefault)
            #expect(defaults.bool(forKey: GlobalShortcutMigration.migrationCompletedKey))

            KeyboardShortcuts.setShortcut(GlobalShortcutMigration.previousDefault, for: .toggleScratchpad)
            GlobalShortcutMigration.migrateFromPreviousDefaultIfNeeded(userDefaults: defaults)
            #expect(KeyboardShortcuts.getShortcut(for: .toggleScratchpad) == GlobalShortcutMigration.previousDefault)
        }
    }

    @Test
    @MainActor
    func keyboardShortcutsRevealRequestIsConsumedOnce() {
        _ = SettingsNavigation.consumeRevealRequest()
        SettingsNavigation.prepareKeyboardShortcutsReveal()
        #expect(SettingsNavigation.consumeRevealRequest() == SettingsNavigation.keyboardShortcutsID)
        #expect(SettingsNavigation.consumeRevealRequest() == nil)
    }
}

@MainActor
private func withShortcutStore(_ body: (GlobalShortcutStore) -> Void) throws {
    let suite = "GlobalShortcutConflicts.\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    body(GlobalShortcutStore(userDefaults: defaults, chordBacking: .userDefaultsOnly))
}

@MainActor
private func withPreservedGlobalShortcuts(_ body: () -> Void) {
    let scratchpad = KeyboardShortcuts.getShortcut(for: .toggleScratchpad)
    let home = KeyboardShortcuts.getShortcut(for: .toggleHome)
    defer {
        KeyboardShortcuts.setShortcut(scratchpad, for: .toggleScratchpad)
        KeyboardShortcuts.setShortcut(home, for: .toggleHome)
    }
    body()
}
