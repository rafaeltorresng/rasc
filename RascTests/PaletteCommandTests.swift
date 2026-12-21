import KeyboardShortcuts
import Testing
@testable import Rasc
@testable import RascCore

@MainActor
struct PaletteCommandTests {
    @Test func aMeetingWithOnlyATranscriptCanBeKeptExportedAndDiscarded() {
        let commands = PaletteCommand.availableCommands(
            isKept: false, hasPersistableContent: false, hasMeetingTranscript: true, canPerformCompletion: true
        )
        #expect(commands.contains(.keep))
        #expect(commands.contains(.exportThought))
        #expect(commands.contains(.discardNote))
        #expect(!commands.contains(.copyNote))
    }

    @Test
    func emptyQueryReturnsAvailableCommands() {
        let commands = PaletteCommand.availableCommands(
            isKept: false,
            hasPersistableContent: true,
            canPerformCompletion: true
        )
        #expect(PaletteCommand.filtered(by: "", in: commands) == commands)
    }

    @Test
    func fuzzyFilterMatchesTitles() {
        let commands = PaletteCommand.availableCommands(
            isKept: false,
            hasPersistableContent: true,
            canPerformCompletion: true
        )
        #expect(PaletteCommand.filtered(by: "sett", in: commands) == [.settings])
        #expect(PaletteCommand.filtered(by: "find", in: commands) == [.findNote])
        #expect(PaletteCommand.filtered(by: "home", in: commands) == [.openHome])
        #expect(PaletteCommand.filtered(by: "keep", in: commands) == [.keep])
        #expect(PaletteCommand.filtered(by: "keyboard", in: commands) == [.keyboardShortcuts])
        #expect(PaletteCommand.filtered(by: "shortcuts", in: commands) == [.keyboardShortcuts])
    }

    @Test
    func openHomeKeepsTheDocumentedDefaultAlias() {
        #expect(PaletteCommand.openHome.shortcutLabel == "⌘⌥\\")
    }

    @Test
    func openHomeDisplayFollowsTheStoredShortcut() {
        let original = KeyboardShortcuts.getShortcut(for: .toggleHome)
        defer { KeyboardShortcuts.setShortcut(original, for: .toggleHome) }

        let custom = KeyboardShortcuts.Shortcut(.f6, modifiers: [.command, .option, .control])
        KeyboardShortcuts.setShortcut(custom, for: .toggleHome)

        #expect(PaletteCommand.openHome.displayedShortcutLabel() == custom.description)
        #expect(PaletteCommand.openHome.displayedShortcutLabel() == GlobalShortcutFormatting.currentHomeShortcutDisplay())

        KeyboardShortcuts.setShortcut(nil, for: .toggleHome)
        #expect(PaletteCommand.openHome.displayedShortcutLabel().isEmpty)
    }

    @Test
    func insideRascListsRealShortcutsWithoutEditableGlobals() {
        let titles = RascShortcutCatalog.insideRasc.map(\.title)
        #expect(titles == [
            "New Scratch",
            "Refine",
            "Keep",
            "Search thoughts",
            "Command Palette",
            "Settings",
            "Hide Scratchpad",
            "Use original",
            "Accept suggestion",
            "Quit Rasc"
        ])
        #expect(RascShortcutCatalog.insideRasc.allSatisfy { !$0.shortcut.isEmpty })
        #expect(!titles.contains("Unkeep"))
        #expect(!titles.contains("Copy Note"))
        #expect(!titles.contains("Toggle Scratchpad"))
        #expect(!titles.contains("Toggle Home"))
    }

    @Test
    func keptNoteShowsUnkeepInsteadOfKeep() {
        let commands = PaletteCommand.availableCommands(
            isKept: true,
            hasPersistableContent: true,
            canPerformCompletion: true
        )
        #expect(commands.contains(.unkeep))
        #expect(!commands.contains(.keep))
    }

    @Test
    func voiceCaptureCommandsExposeBothScratchpadAndDictateWhenEnabled() {
        let commands = PaletteCommand.availableCommands(
            isKept: false,
            hasPersistableContent: true,
            canPerformCompletion: true,
            includesVoiceCapture: true
        )
        #expect(commands.contains(.voiceCapture))
        #expect(commands.contains(.dictate))
        #expect(PaletteCommand.voiceCapture.title == "Voice to Scratchpad")
        #expect(PaletteCommand.dictate.title == "Dictate")
        #expect(PaletteCommand.filtered(by: "dictate", in: commands) == [.dictate])
    }

    @Test
    func showOlderThanAWeekIsListedOnlyWhileTheSectionIsHidden() {
        let shown = PaletteCommand.availableCommands(
            isKept: false,
            hasPersistableContent: true,
            canPerformCompletion: true
        )
        #expect(!shown.contains(.showOlderThanAWeek))
        #expect(PaletteCommand.filtered(by: "older", in: shown).isEmpty)

        let hidden = PaletteCommand.availableCommands(
            isKept: false,
            hasPersistableContent: true,
            canPerformCompletion: true,
            includesShowOlderThanAWeek: true
        )
        #expect(PaletteCommand.showOlderThanAWeek.title == "Show Older than a week")
        #expect(hidden.contains(.showOlderThanAWeek))
        let home = hidden.firstIndex(of: .openHome)
        #expect(hidden.firstIndex(of: .showOlderThanAWeek) == home.map { $0 + 1 })
        #expect(PaletteCommand.filtered(by: "older", in: hidden) == [.showOlderThanAWeek])
        #expect(PaletteCommand.filtered(by: "week", in: hidden) == [.showOlderThanAWeek])
    }
}
