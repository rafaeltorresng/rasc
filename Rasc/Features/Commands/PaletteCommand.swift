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
    case startMeeting
    case showTranscript
    case pauseMeeting
    case resumeMeeting
    case stopMeeting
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
        case .addToCustomWords:
            "Add to Custom Words…"
        case .customWords:
            "Custom Words"
        case .dictationHistory:
            "Dictation History"
        case .startMeeting:
            MeetingCopy.startCommand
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
        case .startMeeting:
            "waveform.and.mic"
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
             .dictationHistory, .startMeeting, .stopMeeting, .showTranscript, .pauseMeeting, .resumeMeeting,
             .showOlderThanAWeek:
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
        case .addToCustomWords:
            "Teaches Voice how to spell the selected text"
        case .customWords:
            "Opens the words Voice spells your way"
        case .dictationHistory:
            "Opens Dictation History on Home"
        case .startMeeting:
            "Write down this meeting on this Mac"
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
        }
    }

    static func availableCommands(
        isKept: Bool,
        hasPersistableContent: Bool,
        canPerformCompletion: Bool,
        includesVoiceCapture: Bool = false,
        includesShowOlderThanAWeek: Bool = false,
        includesStartMeeting: Bool = false,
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
        commands.append(.dictationHistory)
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
