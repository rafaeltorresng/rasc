import RascCore
import Foundation

enum PaletteCommand: String, CaseIterable, Identifiable, Equatable {
    case keep
    case unkeep
    case copyNote
    case shareNote
    case exportThought
    case exportThoughts
    case discardNote
    case newScratch
    case findNote
    case openHome
    case showOlderThanAWeek
    case refine
    case voiceCapture
    case dictate
    case addToCustomWords
    case customWords
    case dictationHistory
    case clipboardHistory
    case startMeeting
    case transcribeFile
    case showTranscript
    case pauseMeeting
    case resumeMeeting
    case stopMeeting
    case keyboardShortcuts
    case settings
    // Found by typing, so the open palette stays short.
    case appearance
    case voiceSettings
    case launchAtLogin
    case databaseBackup
    case checkForUpdates
    case welcomeGuide
    case sendFeedback
    // Offered with the typed text when nothing matches.
    case searchTypedText
    case newScratchWithTypedText

    var id: String { rawValue }

    var title: String {
        switch self {
        case .keep:
            "Keep"
        case .unkeep:
            "Unkeep"
        case .copyNote:
            "Copy Note"
        case .shareNote:
            "Share…"
        case .exportThought:
            "Export Thought…"
        case .exportThoughts:
            "Export Thoughts…"
        case .discardNote:
            "Discard Note"
        case .newScratch:
            "New Scratch"
        case .findNote:
            "Search thoughts"
        case .openHome:
            "Open Home"
        case .showOlderThanAWeek:
            "Show Older than a week"
        case .refine:
            "Refine"
        case .voiceCapture:
            "Voice to Scratchpad"
        case .dictate:
            "Dictate"
        case .addToCustomWords:
            "Add to Custom Words…"
        case .customWords:
            "Custom Words"
        case .dictationHistory:
            "Dictation History"
        case .clipboardHistory:
            "Clipboard History"
        case .startMeeting:
            MeetingCopy.startCommand
        case .transcribeFile:
            FileTranscriptionCopy.command
        case .stopMeeting:
            MeetingCopy.stopCommand
        case .showTranscript:
            MeetingCopy.showTranscriptCommand
        case .pauseMeeting:
            MeetingCopy.pauseCommand
        case .resumeMeeting:
            MeetingCopy.resumeCommand
        case .keyboardShortcuts:
            "Keyboard Shortcuts"
        case .settings:
            "Settings"
        case .appearance:
            "Appearance"
        case .voiceSettings:
            "Voice"
        case .launchAtLogin:
            "Launch at Login"
        case .databaseBackup:
            "Database Backup"
        case .checkForUpdates:
            "Check for Updates…"
        case .welcomeGuide:
            "Welcome Guide"
        case .sendFeedback:
            "Send Feedback…"
        case .searchTypedText:
            "Search thoughts"
        case .newScratchWithTypedText:
            "New Scratch"
        }
    }

    /// Says where a destination lives when its name alone does not.
    var isInSettings: Bool {
        switch self {
        case .appearance, .voiceSettings, .launchAtLogin, .databaseBackup, .customWords, .keyboardShortcuts: true
        default: false
        }
    }

    /// The typed text, in the rows offered when nothing matches.
    static func title(_ command: PaletteCommand, typed query: String) -> String {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return switch command {
        case .searchTypedText: "Search thoughts for “\(text)”"
        case .newScratchWithTypedText: "New Scratch with “\(text)”"
        default: command.title
        }
    }

    /// What people type for a command besides its name, in English and Portuguese. Never shown.
    /// A query matches from the start of any word.
    var searchTerms: [String] {
        switch self {
        case .keep:
            ["save", "pin", "favorite", "bookmark", "guardar", "salvar", "manter", "favoritar"]
        case .unkeep:
            ["unpin", "unsave", "unfinished", "desafixar", "desmarcar"]
        case .copyNote:
            ["clipboard", "duplicate text", "copiar", "área de transferência"]
        case .shareNote:
            ["send to", "airdrop", "compartilhar", "enviar"]
        case .exportThought:
            ["save as file", "markdown", "text file", "exportar", "salvar arquivo", "baixar"]
        case .exportThoughts:
            ["save as files", "markdown", "text files", "exportar", "salvar arquivos", "baixar"]
        case .discardNote:
            ["delete", "remove", "trash", "throw away", "excluir", "apagar", "deletar", "remover", "lixeira", "descartar"]
        case .newScratch:
            ["new note", "new thought", "create", "add", "write", "nova nota", "novo", "criar", "escrever"]
        case .findNote:
            ["find note", "look up", "buscar nota", "procurar", "pesquisar", "encontrar"]
        case .openHome:
            ["all notes", "all thoughts", "kept", "library", "browse", "todas as notas", "início", "biblioteca"]
        case .showOlderThanAWeek:
            ["hidden", "old notes", "notas antigas"]
        case .refine:
            ["polish", "rewrite", "improve", "clean up", "fix grammar", "proofread", "correct", "translate",
             "apple intelligence", "melhorar", "reescrever", "revisar", "corrigir gramática", "traduzir"]
        case .voiceCapture:
            ["record", "microphone", "mic", "speak", "talk", "transcribe", "gravar", "microfone", "falar", "voz", "transcrever"]
        case .dictate:
            ["dictation", "speech to text", "speak", "talk", "transcribe", "microphone", "mic",
             "ditar", "ditado", "falar", "voz", "transcrever", "microfone"]
        case .addToCustomWords:
            ["vocabulary", "dictionary", "spelling", "teach", "vocabulário", "dicionário", "ensinar", "ortografia"]
        case .customWords:
            ["vocabulary", "dictionary", "glossary", "spelling", "names", "vocabulário", "dicionário", "palavras", "nomes"]
        case .dictationHistory:
            ["past dictations", "last dictation", "transcripts", "log", "histórico", "ditados"]
        case .clipboardHistory:
            ["copied", "copy history", "paste", "área de transferência", "histórico", "colar"]
        case .startMeeting:
            ["call", "notetaker", "reunião", "chamada", "ligação"]
        case .transcribeFile:
            ["audio", "video", "recording", "import", "mp3", "m4a", "mp4", "arquivo", "gravação", "áudio", "vídeo", "transcrever"]
        case .stopMeeting:
            ["end call", "finish", "encerrar reunião", "parar", "terminar"]
        case .showTranscript:
            ["live", "call", "transcrição", "reunião"]
        case .pauseMeeting:
            ["hold", "mute", "pausar", "silenciar"]
        case .resumeMeeting:
            ["continue", "unmute", "retomar", "continuar"]
        case .keyboardShortcuts:
            ["hotkeys", "keys", "key bindings", "atalhos", "teclado", "teclas"]
        case .settings:
            ["preferences", "options", "configuration", "language", "configurações", "ajustes", "preferências", "opções", "idioma"]
        case .appearance:
            ["theme", "dark mode", "light mode", "colors", "font", "text size", "tema", "modo escuro", "modo claro",
             "cores", "fonte", "tamanho do texto", "aparência"]
        case .voiceSettings:
            ["microphone", "mic", "speech model", "download model", "recorder", "microfone", "voz", "modelo de fala", "gravador"]
        case .launchAtLogin:
            ["startup", "start at login", "open at login", "autostart", "iniciar com o mac", "abrir ao iniciar"]
        case .databaseBackup:
            ["back up", "copy of everything", "storage", "fazer backup", "cópia de segurança", "armazenamento"]
        case .checkForUpdates:
            ["upgrade", "version", "new version", "atualizar", "atualização", "versão"]
        case .welcomeGuide:
            ["onboarding", "tutorial", "tour", "help", "how to", "getting started", "guia", "ajuda", "boas-vindas"]
        case .sendFeedback:
            ["bug", "report a problem", "contact", "support", "suggestion", "sugestão", "relatar problema", "contato", "suporte"]
        case .searchTypedText, .newScratchWithTypedText:
            []
        }
    }

    var systemImageName: String {
        switch self {
        case .keep:
            "bookmark.fill"
        case .unkeep:
            "bookmark.slash"
        case .copyNote:
            "doc.on.doc"
        case .shareNote:
            "square.and.arrow.up"
        case .exportThought:
            "arrow.up.doc"
        case .exportThoughts:
            "square.and.arrow.up.on.square"
        case .discardNote:
            "trash"
        case .newScratch:
            "square.and.pencil"
        case .findNote:
            "magnifyingglass"
        case .openHome:
            "house"
        case .showOlderThanAWeek:
            "eye"
        case .refine:
            "pencil.line"
        case .voiceCapture:
            "mic"
        case .dictate:
            "waveform"
        case .addToCustomWords:
            "text.badge.plus"
        case .customWords:
            "character.book.closed"
        case .dictationHistory:
            "clock.arrow.circlepath"
        case .clipboardHistory:
            "doc.on.clipboard"
        case .startMeeting:
            "waveform.and.mic"
        case .transcribeFile:
            "doc.badge.arrow.up"
        case .stopMeeting:
            "stop.fill"
        case .showTranscript:
            "text.quote"
        case .pauseMeeting:
            "pause.fill"
        case .resumeMeeting:
            "play.fill"
        case .keyboardShortcuts:
            "keyboard"
        case .settings:
            "gearshape"
        case .appearance:
            "circle.lefthalf.filled"
        case .voiceSettings:
            "waveform"
        case .launchAtLogin:
            "power"
        case .databaseBackup:
            "externaldrive"
        case .checkForUpdates:
            "arrow.triangle.2.circlepath"
        case .welcomeGuide:
            "questionmark.circle"
        case .sendFeedback:
            "envelope"
        case .searchTypedText:
            "magnifyingglass"
        case .newScratchWithTypedText:
            "square.and.pencil"
        }
    }

    var shortcutLabel: String {
        switch self {
        case .keep:
            RascShortcutCatalog.keep.shortcut
        case .unkeep:
            ""
        case .copyNote:
            ""
        case .shareNote, .exportThought, .exportThoughts, .voiceCapture, .dictate, .addToCustomWords, .customWords,
             .dictationHistory, .startMeeting, .transcribeFile, .stopMeeting, .showTranscript, .pauseMeeting, .resumeMeeting,
             .showOlderThanAWeek, .clipboardHistory:
            ""
        case .discardNote:
            ""
        case .newScratch:
            RascShortcutCatalog.newScratch.shortcut
        case .findNote:
            RascShortcutCatalog.searchThoughts.shortcut
        case .openHome:
            // Search alias for the documented default. Visible surfaces use the stored shortcut.
            "⌘⌥\\"
        case .refine:
            RascShortcutCatalog.refine.shortcut
        case .keyboardShortcuts:
            ""
        case .settings:
            RascShortcutCatalog.settings.shortcut
        case .appearance, .voiceSettings, .launchAtLogin, .databaseBackup, .checkForUpdates, .welcomeGuide,
             .sendFeedback, .searchTypedText, .newScratchWithTypedText:
            ""
        }
    }

    @MainActor
    func displayedShortcutLabel() -> String {
        let label: String
        switch self {
        case .openHome:
            label = GlobalShortcutFormatting.currentHomeShortcutDisplay()
        case .newScratch:
            label = InternalShortcutStore.shared.displayString(for: .newScratch)
        case .findNote:
            label = InternalShortcutStore.shared.displayString(for: .search)
        case .refine:
            label = InternalShortcutStore.shared.displayString(for: .refine)
        case .keep:
            label = InternalShortcutStore.shared.displayString(for: .keep)
        case .voiceCapture:
            label = GlobalShortcutFormatting.currentVoiceShortcutDisplay()
        case .dictate:
            label = GlobalShortcutFormatting.currentDictateShortcutDisplay()
        case .clipboardHistory:
            label = ClipboardHistory.shared.isEnabled ? GlobalShortcutStore.shared.displayString(for: .clipboardHistory) : ""
        default:
            label = shortcutLabel
        }
        return label == "—" ? "" : label
    }

    var accessibilityHint: String {
        switch self {
        case .keep:
            "Marks this thought as kept and closes the scratchpad"
        case .unkeep:
            "Marks this kept thought as unfinished again"
        case .copyNote:
            "Copies the entire note to the clipboard"
        case .shareNote:
            "Shares the note using macOS share sheet"
        case .exportThought:
            "Saves a copy of this thought with its images"
        case .exportThoughts:
            "Choose which thoughts to save as files"
        case .discardNote:
            "Discards this thought. Undo restores it while Rasc is running"
        case .newScratch:
            "Creates a new empty scratch"
        case .findNote:
            "Searches your local thoughts"
        case .openHome:
            "Opens Rasc Home"
        case .showOlderThanAWeek:
            "Shows Older than a week on Home again"
        case .refine:
            "Refines the current note"
        case .voiceCapture:
            "Record a thought directly into Scratchpad"
        case .dictate:
            "Dictate into the active app or clipboard without opening Rasc"
        case .addToCustomWords:
            "Teaches Voice how to spell the selected text"
        case .customWords:
            "Opens the words Voice spells your way"
        case .dictationHistory:
            "Opens Dictation History on Home"
        case .clipboardHistory:
            "Opens what you copied, or where to turn it on"
        case .startMeeting:
            "Write down this meeting on this Mac"
        case .transcribeFile:
            "Choose an audio or video file to write down on this Mac"
        case .stopMeeting:
            "Stop and open the transcript"
        case .showTranscript:
            "Opens the running meeting"
        case .pauseMeeting:
            "Closes the microphone and call audio until you resume"
        case .resumeMeeting:
            "Listens to the meeting again"
        case .keyboardShortcuts:
            "Opens keyboard shortcut settings"
        case .settings:
            "Opens Rasc settings"
        case .appearance:
            "Opens theme and text size in Settings"
        case .voiceSettings:
            "Opens Voice in Settings"
        case .launchAtLogin:
            "Opens startup options in Settings"
        case .databaseBackup:
            "Opens backup in Settings"
        case .checkForUpdates:
            "Looks for a new version of Rasc"
        case .welcomeGuide:
            "Replays the first steps"
        case .sendFeedback:
            "Opens a way to write to the people who make Rasc"
        case .searchTypedText:
            "Searches your thoughts for what you typed"
        case .newScratchWithTypedText:
            "Starts a new scratch with what you typed. The current one stays saved"
        }
    }

    static func availableCommands(
        isKept: Bool,
        hasPersistableContent: Bool,
        canPerformCompletion: Bool,
        includesVoiceCapture: Bool = false,
        includesShowOlderThanAWeek: Bool = false,
        includesStartMeeting: Bool = false,
        includesTranscribeFile: Bool = false,
        includesStopMeeting: Bool = false,
        isMeetingPaused: Bool? = nil,
        includesAddToCustomWords: Bool = false
    ) -> [PaletteCommand] {
        var commands: [PaletteCommand] = []

        if canPerformCompletion, hasPersistableContent || isKept {
            if isKept {
                commands.append(.unkeep)
            } else {
                commands.append(.keep)
            }
            if hasPersistableContent {
                commands.append(.copyNote)
                commands.append(.shareNote)
                commands.append(.exportThought)
            }
            commands.append(.discardNote)
        }

        commands.append(contentsOf: [
            .newScratch,
            .findNote,
            .openHome,
        ])
        if includesShowOlderThanAWeek {
            commands.append(.showOlderThanAWeek)
        }
        commands.append(contentsOf: [.dictationHistory, .clipboardHistory])
        commands.append(contentsOf: [
            .exportThoughts,
            .refine,
            .keyboardShortcuts,
            .settings
        ])
        if includesVoiceCapture, let index = commands.firstIndex(of: .newScratch) {
            commands.insert(contentsOf: [.voiceCapture, .dictate], at: index + 1)
        }
        if includesVoiceCapture, let index = commands.firstIndex(of: .keyboardShortcuts) {
            commands.insert(.customWords, at: index)
        }
        if includesAddToCustomWords, let index = commands.firstIndex(of: .newScratch) {
            commands.insert(.addToCustomWords, at: index)
        }
        if includesStopMeeting, let index = commands.firstIndex(of: .newScratch) {
            // `nil` while the meeting is only starting or saving: there is nothing to pause.
            let pause: [PaletteCommand] = isMeetingPaused.map { [$0 ? .resumeMeeting : .pauseMeeting] } ?? []
            commands.insert(contentsOf: [.showTranscript] + pause + [.stopMeeting], at: index + 1)
        } else if includesStartMeeting, let index = commands.firstIndex(of: .newScratch) {
            commands.insert(.startMeeting, at: index + 1)
        }
        // Beside the meetings, and offered during one too: it then says why it has to wait.
        if includesTranscribeFile, let index = commands.firstIndex(of: .findNote) {
            commands.insert(.transcribeFile, at: index)
        }
        return commands
    }

    /// Parses "refine <instruction>" (or "refine: <instruction>") typed in the
    /// palette into a one-off instruction for a single Refine request.
    static func refineInstruction(in query: String) -> RefineInstruction? {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        let prefix = "refine"
        guard trimmed.count > prefix.count,
              trimmed.prefix(prefix.count).lowercased() == prefix
        else { return nil }
        let remainder = trimmed.dropFirst(prefix.count)
        guard let separator = remainder.first, separator == ":" || separator.isWhitespace else { return nil }
        return RefineInstruction(String(remainder.dropFirst()))
    }

    /// Row title for Refine when the palette query carries an instruction.
    static func refineTitle(for instruction: RefineInstruction) -> String {
        "Refine: \(instruction.text)"
    }

    static var foundByTyping: [PaletteCommand] {
        [.appearance] + (VoiceCapture.isSupported ? [.voiceSettings] : [])
            + [.launchAtLogin, .databaseBackup, .checkForUpdates, .welcomeGuide, .sendFeedback]
    }

    static let whenNothingMatches: [PaletteCommand] = [.searchTypedText, .newScratchWithTypedText]

    /// Names first, then what else people call things. Discard comes last unless it was named.
    @MainActor
    static func filtered(
        by query: String,
        in commands: [PaletteCommand]
    ) -> [PaletteCommand] {
        let query = searchable(query.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !query.isEmpty else { return commands }

        let ranked = (commands + foundByTyping).compactMap { command -> (command: PaletteCommand, rank: Int)? in
            let title = searchable(command.title)
            if " \(title)".contains(" \(query)") { return (command, 0) }
            if searchable("\(title) \(command.displayedShortcutLabel()) \(command.shortcutLabel)").contains(query) {
                return (command, 1)
            }
            guard query.count > 1, command.searchTerms.contains(where: { " \(searchable($0))".contains(" \(query)") }) else {
                return nil
            }
            return (command, command == .discardNote ? 3 : 2)
        }
        return (0...3).flatMap { rank in ranked.filter { $0.rank == rank }.map(\.command) }
    }

    private static func searchable(_ text: String) -> String {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
    }
}
