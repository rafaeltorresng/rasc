import Foundation

public enum RefinementContentUnitKind: String, Codable, Equatable, Sendable {
    case lexicalWord
    case wordWithAttachedPunctuation
    case url
    case email
    case handle
    case number
    case money
    case emoji
    case technicalIdentifier
    case codeLike
    case mixedAlphanumericIdentifier
}

public struct RefinementContentUnitClassifier {
    static public func classify(_ text: String) -> RefinementContentUnitKind? {
        let candidate = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !candidate.isEmpty else { return nil }

        // A money amount is one structural unit even when its currency marker and
        // value are separated by whitespace. No other multi-part form is joined.
        if matches(candidate, pattern: #"^(?:R\$|US\$|[$€£¥])(?:\s*[+-]?(?:\d+(?:[.,]\d+)*))?$"#) {
            return .money
        }

        guard candidate.split(whereSeparator: { $0.isWhitespace }).count == 1 else {
            return nil
        }

        return classifyUnspaced(candidate, allowsAttachedPunctuation: true)
    }

    private static func classifyUnspaced(
        _ candidate: String,
        allowsAttachedPunctuation: Bool
    ) -> RefinementContentUnitKind? {
        if matches(candidate, pattern: #"(?i)^(?:https?://|www\.)\S+$"#) {
            return .url
        }
        if matches(candidate, pattern: #"^[^\s@]+@[^\s@]+\.[^\s@]+$"#) {
            return .email
        }
        if matches(candidate, pattern: #"^@[\p{L}\p{M}\p{N}_][\p{L}\p{M}\p{N}_.-]*$"#) {
            return .handle
        }
        if matches(candidate, pattern: #"^(?:R\$|US\$|[$€£¥])(?:[+-]?(?:\d+(?:[.,]\d+)*))?$"#) {
            return .money
        }
        if matches(candidate, pattern: #"^[+-]?(?:\d+(?:[.,]\d+)*)$"#) {
            return .number
        }
        if isEmojiSequence(candidate) {
            return .emoji
        }
        if matches(candidate, pattern: #"^[\p{L}\p{M}]+(?:['’\-][\p{L}\p{M}]+)*$"#) {
            return .lexicalWord
        }
        if matches(candidate, pattern: #"^(?=.*[\p{L}\p{N}])(?=.*[_\.])[\p{L}\p{M}\p{N}_.-]+$"#) {
            return .technicalIdentifier
        }
        if matches(candidate, pattern: #"^(?=.*\p{L})(?=.*\p{N})[\p{L}\p{M}\p{N}-]+$"#) {
            return .mixedAlphanumericIdentifier
        }
        if allowsAttachedPunctuation {
            let attachedPunctuation = CharacterSet(charactersIn: "?!.,:;()[]{}<>'\"“”‘’")
            let core = candidate.trimmingCharacters(in: attachedPunctuation)
            if core != candidate,
               !core.isEmpty,
               classifyUnspaced(core, allowsAttachedPunctuation: false) != nil {
                return .wordWithAttachedPunctuation
            }
        }
        if containsLetterOrNumber(candidate), containsCodeSymbol(candidate) {
            return .codeLike
        }

        guard allowsAttachedPunctuation else { return nil }
        let core = candidate.trimmingCharacters(in: .punctuationCharacters)
        guard core != candidate,
              !core.isEmpty,
              classifyUnspaced(core, allowsAttachedPunctuation: false) != nil
        else {
            return nil
        }
        return .wordWithAttachedPunctuation
    }

    private static func matches(_ text: String, pattern: String) -> Bool {
        text.range(of: pattern, options: .regularExpression) != nil
    }

    private static func containsLetterOrNumber(_ text: String) -> Bool {
        text.unicodeScalars.contains {
            CharacterSet.alphanumerics.contains($0)
        }
    }

    private static func containsCodeSymbol(_ text: String) -> Bool {
        text.unicodeScalars.contains {
            CharacterSet.symbols.contains($0) || CharacterSet.punctuationCharacters.contains($0)
        }
    }

    private static func isEmojiSequence(_ text: String) -> Bool {
        var hasEmoji = false
        for scalar in text.unicodeScalars {
            if scalar.properties.isEmojiPresentation
                || (scalar.properties.isEmoji && scalar.value >= 0x238C) {
                hasEmoji = true
                continue
            }
            if scalar.value == 0x200D
                || scalar.value == 0xFE0F
                || (0x1F3FB...0x1F3FF).contains(scalar.value) {
                continue
            }
            return false
        }
        return hasEmoji
    }
}

public enum RefinementPreflightReason: String, Codable, Equatable, Sendable {
    case wholeNoteSingleContentUnit = "whole_note_single_content_unit"
}

public enum RefinementPreflightOutcome: Equatable, Sendable {
    case proceed
    case noChange(RefinementPreflightReason)
}

public struct RefinementPreflightPolicy {
    static public func evaluate(_ request: RefinementRequest) -> RefinementPreflightOutcome {
        guard request.scope == .wholeNote,
              RefinementContentUnitClassifier.classify(request.inputText) != nil
        else {
            return .proceed
        }
        return .noChange(.wholeNoteSingleContentUnit)
    }

    static public func result(for request: RefinementRequest) -> RefinementResult? {
        guard case .noChange = evaluate(request) else { return nil }
        return RefinementResult(
            decision: .noChange,
            kind: .alreadyGood,
            text: request.inputText
        )
    }
}

public struct NoteSnapshot: Equatable, Sendable {
    public let noteID: UUID
    public let revision: Int
    public let text: String
    public let selection: Range<String.Index>?

    public init(
        noteID: UUID,
        revision: Int,
        text: String,
        selection: Range<String.Index>? = nil
    ) {
        self.noteID = noteID
        self.revision = revision
        self.text = text
        self.selection = Self.validSelection(selection, in: text)
    }

    public var selectedText: String? {
        selection.map { String(text[$0]) }
    }

    private static func validSelection(
        _ selection: Range<String.Index>?,
        in text: String
    ) -> Range<String.Index>? {
        guard let selection,
              !selection.isEmpty,
              let lowerBound = selection.lowerBound.samePosition(in: text),
              let upperBound = selection.upperBound.samePosition(in: text),
              lowerBound <= upperBound
        else {
            return nil
        }

        return lowerBound..<upperBound
    }
}

public struct RefinementRequest: Equatable, Sendable {
    private static let selectionContextWindowCharacters = 100
    private static let minimumSelectionReplacementCharacters = 48
    private static let selectionReplacementMultiplier = 4
    private static let minimumSelectionContextMatchCharacters = 12

    public let requestID: UUID
    public let snapshot: NoteSnapshot
    public let scope: RefinementScope
    public let inputText: String
    public let languagePolicy: RefineLanguagePolicy
    /// A one-off instruction for this request only. Never stored or reused.
    public let instruction: RefineInstruction?

    public init(
        requestID: UUID = UUID(),
        snapshot: NoteSnapshot,
        languagePolicy: RefineLanguagePolicy = .productionDefault,
        instruction: RefineInstruction? = nil
    ) {
        self.requestID = requestID
        self.snapshot = snapshot
        self.instruction = instruction
        // A translation instruction is an explicit, one-request output language,
        // unless it names the language the note is already written in.
        self.languagePolicy = instruction?.targetLocale
            .flatMap { Self.translationTarget($0, note: snapshot.text) }
            .map(RefineLanguagePolicy.fixed) ?? languagePolicy
        scope = snapshot.selection == nil ? .wholeNote : .selection
        inputText = snapshot.selectedText ?? snapshot.text
    }

    private static func translationTarget(_ target: Locale, note: String) -> Locale? {
        let noteLanguage = RefineLanguageResolver.resolve(policy: .matchNote, inputText: note, surroundingText: nil)
        guard noteLanguage.enforcesPostValidation,
              noteLanguage.label == RefineLanguageResolver.label(for: target)
        else { return target }
        return nil
    }

    /// True when the output language may differ from the note's language.
    public var isTranslation: Bool {
        if case .fixed = languagePolicy { return true }
        return false
    }

    public var selectionContext: SelectionRefinementContext? {
        guard scope == .selection, let selection = snapshot.selection else { return nil }
        return SelectionRefinementContext(
            before: String(
                snapshot.text[..<selection.lowerBound].suffix(Self.selectionContextWindowCharacters)
            ),
            selected: inputText,
            after: String(
                snapshot.text[selection.upperBound...].prefix(Self.selectionContextWindowCharacters)
            )
        )
    }

    public func allowsChangedText(_ text: String) -> Bool {
        guard scope == .selection else { return true }
        return text.count <= max(
            Self.minimumSelectionReplacementCharacters,
            inputText.count * Self.selectionReplacementMultiplier
        )
    }

    public func isReplacementOnly(_ text: String) -> Bool {
        guard scope == .selection, let selection = snapshot.selection else { return true }
        guard text != snapshot.text else { return false }

        let contextMatchCharacters = max(
            Self.minimumSelectionContextMatchCharacters,
            inputText.count / 2
        )
        let precedingContext = String(snapshot.text[..<selection.lowerBound])
        let followingContext = String(snapshot.text[selection.upperBound...])

        return !Self.containsUnchangedContext(
            in: text,
            context: precedingContext,
            minimumCharacters: contextMatchCharacters,
            allowedInput: inputText
        ) && !Self.containsUnchangedContext(
            in: text,
            context: followingContext,
            minimumCharacters: contextMatchCharacters,
            allowedInput: inputText
        )
    }

    private static func containsUnchangedContext(
        in replacement: String,
        context: String,
        minimumCharacters: Int,
        allowedInput: String
    ) -> Bool {
        let characters = Array(context)
        guard characters.count >= minimumCharacters else { return false }

        for start in 0...(characters.count - minimumCharacters) {
            let end = start + minimumCharacters
            let slice = String(characters[start..<end])
            if replacement.contains(slice), !allowedInput.contains(slice) {
                return true
            }
        }

        return false
    }

    public func isCurrent(noteID: UUID, revision: Int, requestID: UUID) -> Bool {
        snapshot.noteID == noteID
            && snapshot.revision == revision
            && self.requestID == requestID
    }
}

/// A short instruction the user typed for a single Refine request, such as
/// "shorter", "more formal", "in English" or "as a bullet list". It is not a
/// named mode and is never remembered across requests.
public struct RefineInstruction: Equatable, Sendable {
    static public let maximumLength = 160

    public let text: String
    /// Set when the instruction explicitly asks for one supported output
    /// language ("translate…", "in English", "para inglês", "al español").
    /// Merely naming a language ("fix the English grammar") is not a target.
    public let targetLocale: Locale?

    public init?(_ raw: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        text = String(trimmed.prefix(Self.maximumLength))
        targetLocale = Self.targetLocale(in: text)
    }

    public var isTranslation: Bool { targetLocale != nil }

    private static let languageNames: [(names: Set<String>, locale: String)] = [
        (["english", "ingles"], "en-US"),
        (["portuguese", "portugues"], "pt-BR"),
        (["spanish", "espanhol", "espanol"], "es-ES"),
    ]

    /// Words that introduce an output language: "in/to/into English",
    /// "em/para português", "en/al español".
    private static let targetPrepositions: Set<String> = ["in", "to", "into", "em", "para", "en", "al"]

    private static func targetLocale(in text: String) -> Locale? {
        let words = text
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .split { !$0.isLetter }
            .map(String.init)
        func languages(_ candidates: some Sequence<String>) -> [String] {
            let set = Set(candidates)
            return languageNames.filter { !set.isDisjoint(with: $0.names) }.map(\.locale)
        }
        // A language right after a target preposition is the explicit target.
        let introduced = languages(zip(words, words.dropFirst())
            .filter { targetPrepositions.contains($0.0) }
            .map(\.1))
        if introduced.count == 1 { return Locale(identifier: introduced[0]) }
        guard introduced.isEmpty,
              words.contains(where: { $0.hasPrefix("translat") || $0.hasPrefix("tradu") })
        else { return nil }
        // "translate…" with exactly one language named; more is too ambiguous.
        let named = languages(words)
        return named.count == 1 ? Locale(identifier: named[0]) : nil
    }
}

public struct SelectionRefinementContext: Equatable, Sendable {
    public let before: String
    public let selected: String
    public let after: String
}

public enum RefinementScope: String, Codable, Equatable, Sendable {
    case wholeNote
    case selection
}

public enum RefinementKind: String, Codable, Equatable, Sendable {
    case messyText
    case tasks
    case meeting
    case idea
    case message
    case technical
    case alreadyGood
    case unknown
}

public enum RefinementDecision: String, Codable, Equatable, Sendable {
    case changed
    case noChange
}

public struct RefinementResult: Codable, Equatable, Sendable {
    public let decision: RefinementDecision
    public let kind: RefinementKind
    public let text: String
    public let languageTrace: RefinementLanguageTrace?
    public let protectedLiteralTrace: RefinementProtectedLiteralTrace?

    public init(
        decision: RefinementDecision,
        kind: RefinementKind,
        text: String,
        languageTrace: RefinementLanguageTrace? = nil,
        protectedLiteralTrace: RefinementProtectedLiteralTrace? = nil
    ) {
        self.decision = decision
        self.kind = kind
        self.text = text
        self.languageTrace = languageTrace
        self.protectedLiteralTrace = protectedLiteralTrace
    }
}

public enum RefinementUnavailableReason: Equatable, Sendable {
    case deviceNotEligible
    case appleIntelligenceNotEnabled
    case modelNotReady
    case unsupportedEnvironment
    case unknown
}

public enum RefinementAvailability: Equatable, Sendable {
    case available
    case unavailable(RefinementUnavailableReason)

    public var diagnosticLabel: String {
        switch self {
        case .available:
            "available"
        case .unavailable(.appleIntelligenceNotEnabled):
            "unavailable.appleIntelligenceNotEnabled"
        case .unavailable(.deviceNotEligible):
            "unavailable.deviceNotEligible"
        case .unavailable(.modelNotReady):
            "unavailable.modelNotReady"
        case .unavailable(.unsupportedEnvironment):
            "unavailable.unsupportedEnvironment"
        case .unavailable(.unknown):
            "unavailable.unknown"
        }
    }
}

public enum RefinementError: Error, Equatable, Sendable {
    case unavailable(RefinementUnavailableReason)
    case contextTooLarge
    case unsupportedLanguage
    case invalidOutput
    case providerFailure
}

public enum RefinementMessage: Equatable, Sendable {
    case alreadyUseful
    case unavailable(RefinementUnavailableReason)
    case contextTooLarge
    case unsupportedLanguage
    case couldNotRefine
    case couldNotSafelyRefineSelection
    case couldNotSaveRefinement
    case instructionNotApplied
    case nothingToRefine
    case multipleSelection
    case containsImages

    public var text: String {
        switch self {
        case .alreadyUseful:
            String(localized: "This note is already useful.")
        case .unavailable(.appleIntelligenceNotEnabled):
            String(localized: "Turn on Apple Intelligence in System Settings to use Refine.")
        case .unavailable(.deviceNotEligible):
            String(localized: "Refine requires a Mac that supports Apple Intelligence.")
        case .unavailable(.modelNotReady):
            String(localized: "Apple Intelligence is still getting ready. Try again in a few minutes.")
        case .unavailable(.unknown):
            String(localized: "Refine is unavailable right now. Capture and Keep still work.")
        case .unavailable(.unsupportedEnvironment):
            String(localized: "Refine needs macOS 26 or later. Capture and Keep still work.")
        case .contextTooLarge:
            String(localized: "This note is too long to refine at once. Select a smaller section.")
        case .unsupportedLanguage:
            String(localized: "Refine doesn't support this language yet.")
        case .couldNotRefine:
            String(localized: "Couldn't refine this note.")
        case .couldNotSafelyRefineSelection:
            String(localized: "Couldn't safely refine this selection.")
        case .couldNotSaveRefinement:
            String(localized: "Couldn't save this refinement.")
        case .instructionNotApplied:
            String(localized: "Couldn't apply that instruction safely. Your note is unchanged.")
        case .nothingToRefine:
            String(localized: "Nothing to refine.")
        case .multipleSelection:
            String(localized: "Select one section to refine at a time.")
        case .containsImages:
            String(localized: "Refine isn't available for thoughts containing images yet.")
        }
    }

    public var isTransient: Bool {
        self == .alreadyUseful || self == .nothingToRefine
    }
}

public struct RefinementMetadata: Equatable, Sendable {
    public let provider: String
    public let modelIdentifier: String
    public let promptVersion: String

    public init(provider: String, modelIdentifier: String, promptVersion: String) {
        self.provider = provider
        self.modelIdentifier = modelIdentifier
        self.promptVersion = promptVersion
    }
}

public struct RefinementPreview: Equatable, Sendable {
    public let request: RefinementRequest
    public let result: RefinementResult
    public let metadata: RefinementMetadata

    public init(request: RefinementRequest, result: RefinementResult, metadata: RefinementMetadata) {
        self.request = request
        self.result = result
        self.metadata = metadata
    }

    public var proposedNoteText: String {
        guard let selection = request.snapshot.selection else { return result.text }
        var text = request.snapshot.text
        text.replaceSubrange(selection, with: result.text)
        return text
    }
}
