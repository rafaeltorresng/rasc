import RascCore
import SwiftUI

@main
struct RascApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @ObservedObject private var shortcuts = InternalShortcutStore.shared

    var body: some Scene {
        Settings {
            RascAppearanceView {
                SettingsView()
            }
        }
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("New Scratch") {
                    appDelegate.startNewScratch()
                }
                .keyboardShortcut(
                    shortcuts.shortcut(for: .newScratch).keyEquivalent,
                    modifiers: shortcuts.shortcut(for: .newScratch).eventModifiers
                )
            }

            CommandGroup(after: .newItem) {
                Button("Export Thought…") {
                    appDelegate.exportThought()
                }

                Button("Export Thoughts…") {
                    appDelegate.exportThoughts()
                }

                Divider()

                Button("Open Home") {
                    appDelegate.openHome()
                }

                Button("Search Thoughts") {
                    appDelegate.openSearch()
                }
                .keyboardShortcut(
                    shortcuts.shortcut(for: .search).keyEquivalent,
                    modifiers: shortcuts.shortcut(for: .search).eventModifiers
                )

                Button("Refine") {
                    appDelegate.refine()
                }
                .keyboardShortcut(
                    shortcuts.shortcut(for: .refine).keyEquivalent,
                    modifiers: shortcuts.shortcut(for: .refine).eventModifiers
                )

                Button("Command Palette") {
                    appDelegate.openCommandPalette()
                }
                .keyboardShortcut(
                    shortcuts.shortcut(for: .commandPalette).keyEquivalent,
                    modifiers: shortcuts.shortcut(for: .commandPalette).eventModifiers
                )
            }

            CommandGroup(after: .pasteboard) {
                NoteMenuItems(appDelegate: appDelegate, menu: appDelegate.noteMenu, shortcuts: shortcuts)
            }

            CommandGroup(after: .appInfo) {
                Button("Check for Updates…") {
                    appDelegate.checkForUpdates()
                }
            }

            CommandGroup(replacing: .appSettings) {
                Button("Settings…") {
                    appDelegate.openSettings()
                }
                .keyboardShortcut(",")
            }
        }
    }
}

private struct NoteMenuItems: View {
    let appDelegate: AppDelegate
    @ObservedObject var menu: NoteMenuState
    @ObservedObject var shortcuts: InternalShortcutStore

    var body: some View {
        Button("Keep") {
            appDelegate.keepActiveNote()
        }
        .keyboardShortcut(
            shortcuts.shortcut(for: .keep).keyEquivalent,
            modifiers: shortcuts.shortcut(for: .keep).eventModifiers
        )
        .disabled(!menu.actions.keep)

        Button("Copy Thought") {
            appDelegate.copyActiveNote()
        }
        .disabled(!menu.actions.copy)

        Button("Share…") {
            appDelegate.shareActiveNote()
        }
        .disabled(!menu.actions.share)

        Button("Discard Thought") {
            appDelegate.discardActiveNote()
        }
        .disabled(!menu.actions.discard)
    }
}
