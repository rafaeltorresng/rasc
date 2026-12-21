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
    case startMeetingNotes
    case stopMeetingNotes
    case keyboardShortcuts
    case settings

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
        case .startMeetingNotes:
            MeetingCopy.startCommand
        case .stopMeetingNotes:
            MeetingCopy.stopCommand
        case .keyboardShortcuts:
            "Keyboard Shortcuts"
        case .settings:
            "Settings"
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
        case .startMeetingNotes:
            "waveform.and.mic"
        case .stopMeetingNotes:
            "stop.fill"
        case .keyboardShortcuts:
            "keyboard"
        case .settings:
            "gearshape"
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
        case .shareNote, .exportThought, .exportThoughts, .voiceCapture, .dictate, .startMeetingNotes, .stopMeetingNotes, .showOlderThanAWeek:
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
        case .startMeetingNotes:
            "Start transcribing this meeting locally on this Mac"
        case .stopMeetingNotes:
            "Stop Meeting Notes and save the transcript"
        case .keyboardShortcuts:
            "Opens keyboard shortcut settings"
        case .settings:
            "Opens Rasc settings"
        }
    }

    static func availableCommands(
        isKept: Bool,
        hasPersistableContent: Bool,
        hasMeetingTranscript: Bool = false,
        canPerformCompletion: Bool,
        includesVoiceCapture: Bool = false,
        includesShowOlderThanAWeek: Bool = false,
        includesStartMeetingNotes: Bool = false,
        includesStopMeetingNotes: Bool = false
    ) -> [PaletteCommand] {
        var commands: [PaletteCommand] = []

        if canPerformCompletion, hasPersistableContent || hasMeetingTranscript || isKept {
            if isKept {
                commands.append(.unkeep)
            } else {
                commands.append(.keep)
            }
            if hasPersistableContent {
                commands.append(.copyNote)
                commands.append(.shareNote)
            }
            if hasPersistableContent || hasMeetingTranscript {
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
        commands.append(contentsOf: [
            .exportThoughts,
            .refine,
            .keyboardShortcuts,
            .settings
        ])
        if includesVoiceCapture, let index = commands.firstIndex(of: .newScratch) {
            commands.insert(contentsOf: [.voiceCapture, .dictate], at: index + 1)
        }
        if includesStopMeetingNotes, let index = commands.firstIndex(of: .newScratch) {
            commands.insert(.stopMeetingNotes, at: index + 1)
        } else if includesStartMeetingNotes, let index = commands.firstIndex(of: .newScratch) {
            commands.insert(.startMeetingNotes, at: index + 1)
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

    @MainActor
    static func filtered(
        by query: String,
        in commands: [PaletteCommand]
    ) -> [PaletteCommand] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return commands }

        let normalizedQuery = trimmed.folding(
            options: [.diacriticInsensitive, .caseInsensitive],
            locale: .current
        )

        return commands.filter { command in
            let alias = command == .findNote ? "Find Note" : ""
            let haystack = "\(command.title) \(command.displayedShortcutLabel()) \(command.shortcutLabel) \(alias)".folding(
                options: [.diacriticInsensitive, .caseInsensitive],
                locale: .current
            )
            return haystack.contains(normalizedQuery)
        }
    }
}
