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

                Button("Search thoughts") {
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
                Button("Keep") {
                    appDelegate.keepActiveNote()
                }
                .keyboardShortcut(
                    shortcuts.shortcut(for: .keep).keyEquivalent,
                    modifiers: shortcuts.shortcut(for: .keep).eventModifiers
                )

                Button("Copy Note") {
                    appDelegate.copyActiveNote()
                }

                Button("Share…") {
                    appDelegate.shareActiveNote()
                }

                if KeptThoughtMenuState.shared.canSend {
                    let destinations = KeptThoughtHandoff.availableDestinations()
                    if !destinations.isEmpty {
                        Menu("Send to") {
                            ForEach(destinations, id: \.self) { destination in
                                Button(destination.menuTitle) {
                                    appDelegate.sendActiveKeptThought(to: destination)
                                }
                            }
                        }
                    }
                }

                Button("Discard Note") {
                    appDelegate.discardActiveNote()
                }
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
