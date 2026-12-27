import AppKit
import KeyboardShortcuts
import Testing
@testable import Rasc
@testable import RascCore

@MainActor
struct PaletteCommandTests {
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
    func meetingAndFileCommandsKeepTheNamesOfTheirCopy() {
        #expect(PaletteCommand.startMeeting.title == MeetingCopy.startCommand)
        #expect(PaletteCommand.stopMeeting.title == MeetingCopy.stopCommand)
        #expect(PaletteCommand.showTranscript.title == MeetingCopy.showTranscriptCommand)
        #expect(PaletteCommand.pauseMeeting.title == MeetingCopy.pauseCommand)
        #expect(PaletteCommand.resumeMeeting.title == MeetingCopy.resumeCommand)
        #expect(PaletteCommand.transcribeFile.title == FileTranscriptionCopy.command)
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
            "Search Thoughts",
            "Command Palette",
            "Settings",
            "Hide Scratchpad",
            "Use original",
            "Accept suggestion",
            "Quit Rasc"
        ])
        #expect(RascShortcutCatalog.insideRasc.allSatisfy { !$0.shortcut.isEmpty })
        #expect(!titles.contains("Unkeep"))
        #expect(!titles.contains("Copy Thought"))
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

    @Test
    func customWordsAndDictationHistoryAreReachable() {
        let without = PaletteCommand.availableCommands(isKept: false, hasPersistableContent: true, canPerformCompletion: true)
        #expect(without.contains(.dictationHistory))
        #expect(!without.contains(.customWords))
        #expect(!without.contains(.addToCustomWords))

        let voice = PaletteCommand.availableCommands(
            isKept: false, hasPersistableContent: true, canPerformCompletion: true,
            includesVoiceCapture: true, includesAddToCustomWords: true
        )
        #expect(PaletteCommand.filtered(by: "custom", in: voice) == [.addToCustomWords, .customWords])
        #expect(PaletteCommand.filtered(by: "history", in: voice) == [.dictationHistory, .clipboardHistory])
    }

    @Test
    func commandReturnIsTheSecondActionOfATransientField() throws {
        func event(_ code: UInt16, _ flags: NSEvent.ModifierFlags) throws -> NSEvent {
            try #require(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil,
                characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: code
            ))
        }
        #expect(RascTransientFieldCommand(keyEquivalent: try event(36, .command)) == .alternate)
        #expect(RascTransientFieldCommand(keyEquivalent: try event(36, [])) == nil)
        #expect(RascTransientFieldCommand(keyEquivalent: try event(36, [.command, .shift])) == nil)
        #expect(RascTransientFieldCommand(keyEquivalent: try event(0, .command)) == nil)
    }
}

/// What people type when they do not know Rasc's names, in English, Portuguese and Spanish.
@MainActor
struct PaletteSearchTermTests {
    private let draft = PaletteCommand.availableCommands(
        isKept: false,
        hasPersistableContent: true,
        canPerformCompletion: true,
        includesVoiceCapture: true,
        includesStartMeeting: true
    )

    nonisolated private static let audited: [(String, PaletteCommand)] = [
        ("delete", .discardNote), ("trash", .discardNote), ("record", .voiceCapture), ("microphone", .voiceCapture),
        ("mic", .voiceCapture), ("transcribe", .startMeeting), ("meeting", .startMeeting), ("call", .startMeeting),
        ("preferences", .settings), ("theme", .appearance), ("dark mode", .appearance), ("font", .appearance),
        ("backup", .databaseBackup), ("back up", .databaseBackup), ("update", .checkForUpdates),
        ("feedback", .sendFeedback), ("onboarding", .welcomeGuide), ("login", .launchAtLogin),
        ("vocabulary", .customWords), ("dictionary", .customWords), ("dictation", .dictationHistory),
        ("history", .dictationHistory), ("voice", .voiceCapture), ("save", .keep), ("clipboard", .clipboardHistory),
        ("copy", .copyNote), ("new note", .newScratch), ("find", .findNote), ("search", .findNote), ("home", .openHome),
        ("export", .exportThought), ("markdown", .exportThought), ("polish", .refine), ("rewrite", .refine),
        ("translate", .refine), ("fix grammar", .refine), ("ditar", .dictate), ("reunião", .startMeeting),
        ("configurações", .settings), ("excluir", .discardNote), ("buscar", .findNote), ("nota", .newScratch),
    ]

    nonisolated private static let more: [(String, PaletteCommand)] = [
        ("remove", .discardNote), ("apagar", .discardNote), ("lixeira", .discardNote), ("create", .newScratch),
        ("nova nota", .newScratch), ("atalhos", .keyboardShortcuts), ("hotkey", .keyboardShortcuts),
        ("tema", .appearance), ("modo escuro", .appearance), ("text size", .appearance), ("atualizar", .checkForUpdates),
        ("version", .checkForUpdates), ("speech model", .voiceSettings), ("microfone", .voiceCapture),
        ("gravar", .voiceCapture), ("chamada", .startMeeting), ("copiar", .copyNote), ("salvar", .keep),
        ("compartilhar", .shareNote), ("traduzir", .refine), ("melhorar", .refine), ("corrigir", .refine),
        ("biblioteca", .openHome), ("kept", .openHome), ("startup", .launchAtLogin), ("help", .welcomeGuide),
        ("ajuda", .welcomeGuide), ("bug", .sendFeedback), ("dicionario", .customWords), ("REUNIAO", .startMeeting),
        ("histórico", .dictationHistory), ("speech to text", .dictate), ("preferencias", .settings),
        ("eliminar", .discardNote), ("atajos", .keyboardShortcuts), ("ajustes", .settings), ("compartir", .shareNote),
        ("portapapeles", .copyNote), ("configuración", .settings), ("grabar", .voiceCapture),
    ]

    @Test(arguments: audited + more)
    func peopleFindTheCommandByTheirOwnWord(query: String, expected: PaletteCommand) {
        #expect(PaletteCommand.filtered(by: query, in: draft).first == expected, "\(query)")
    }

    @Test
    func theAuditedListIsComplete() {
        #expect(Self.audited.count == 42)
        #expect(Self.more.count >= 20)
    }

    @Test
    func namesComeFirstAndDiscardComesLastUnlessItIsNamed() throws {
        // "Dictate" is only a synonym here, so the command with the name leads.
        #expect(PaletteCommand.filtered(by: "dictation", in: draft) == [.dictationHistory, .dictate])
        let remove = PaletteCommand.filtered(by: "re", in: draft)
        #expect(remove.first == .refine)
        #expect(remove.last == .discardNote)
        #expect(PaletteCommand.filtered(by: "discard", in: draft) == [.discardNote])
    }

    @Test
    func openPaletteStaysShortAndSynonymsNeverShow() {
        #expect(PaletteCommand.filtered(by: "", in: draft).allSatisfy { !PaletteCommand.foundByTyping.contains($0) })
        // One letter only looks at names: synonyms would match nearly everything.
        #expect(!PaletteCommand.filtered(by: "z", in: draft).contains(.discardNote))
        #expect(PaletteCommand.filtered(by: "xyzzy", in: draft).isEmpty)
        #expect(PaletteCommand.title(.searchTypedText, typed: " milk ") == "Search Thoughts for “milk”")
    }
}
