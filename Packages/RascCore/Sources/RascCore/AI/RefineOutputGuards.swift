import Foundation

/// The single deterministic finalize chain every Refine suggestion passes
/// through before preview. The app and the DEBUG eval harness both call this,
/// so eval numbers measure what users see.
///
/// Every guard is conservative: a rejected suggestion becomes `noChange` with
/// the original text. The original note is never altered here.
public enum RefinementFinalizer {
    static public func finalize(_ providerResult: RefinementResult, for request: RefinementRequest) -> RefinementResult {
        // A "changed" decision whose text is identical is shown as "already
        // useful" either way; record it as the noChange it is.
        guard providerResult.decision == .noChange || providerResult.text != request.inputText else {
            return RefinementResult(
                decision: .noChange,
                kind: .alreadyGood,
                text: request.inputText,
                languageTrace: providerResult.languageTrace,
                protectedLiteralTrace: providerResult.protectedLiteralTrace
            )
        }
        let exactLiteralResult = RefineProtectedLiteralValidator.finalize(providerResult, for: request)
        let moneyResult = RefineMoneyLiteralValidator.finalize(exactLiteralResult, for: request)
        let percentageResult = RefinePercentageLiteralValidator.finalize(moneyResult, for: request)
        let timeResult = RefineTimeLiteralValidator.finalize(percentageResult, for: request)
        let dateResult = RefineDateAndDecimalValidator.finalize(timeResult, for: request)
        let uncertaintyResult = RefineUncertaintyLossGuard.finalize(dateResult, for: request)
        return RefineTextIntegrityGuard.finalize(uncertaintyResult, for: request)
    }
}

/// Lexical checks for damage the model does that literal validators miss:
/// stripped diacritics (`água` → `agua`), a completed unfinished ending
/// (`need to check whether...` → a full sentence), and — for one-off
/// instructions — dropped proper names or a rewrite that more than doubles
/// the note (an instruction changes form, never adds content).
public enum RefineTextIntegrityGuard {
    public enum Violation: String, Equatable, Sendable {
        case diacriticLoss = "diacritic_loss"
        case unfinishedEndingCompleted = "unfinished_ending_completed"
        case nameDropped = "name_dropped"
        case instructedExpansion = "instructed_expansion"
    }

    static public func finalize(_ result: RefinementResult, for request: RefinementRequest) -> RefinementResult {
        guard result.decision == .changed,
              violation(input: request.inputText, output: result.text, request: request) != nil
        else { return result }

        return RefinementResult(
            decision: .noChange,
            kind: .alreadyGood,
            text: request.inputText,
            languageTrace: result.languageTrace,
            protectedLiteralTrace: result.protectedLiteralTrace
        )
    }

    static public func violation(input: String, output: String, request: RefinementRequest) -> Violation? {
        if !request.isTranslation, dropsDiacritics(input: input, output: output) {
            return .diacriticLoss
        }
        if completesUnfinishedEnding(input: input, output: output) {
            return .unfinishedEndingCompleted
        }
        if request.instruction != nil, dropsProperNames(input: input, output: output) {
            return .nameDropped
        }
        if request.instruction != nil, expandsTooMuch(input: input, output: output) {
            return .instructedExpansion
        }
        return nil
    }

    /// An instruction may restructure a note, never more than double it.
    static public func expandsTooMuch(input: String, output: String) -> Bool {
        let source = words(in: input).count
        return words(in: output).count > max(source * 2, source + 12)
    }

    // MARK: - Diacritics

    /// Portuguese and Spanish words whose unaccented form is a different valid
    /// word, so removing the accent can be a real fix (`está` → `esta`,
    /// `têm` → `tem`, `sólo` → `solo`).
    private static let accentHomographs: Set<String> = [
        "está", "têm", "vêm", "pôr", "pára", "pôde", "pólo", "pêlo",
        "él", "tú", "mí", "sí", "sé", "dé", "té", "más", "aún",
        "sólo", "éste", "ésta", "ése", "ésa",
    ]

    /// True when an accented input word reappears in the output only in its
    /// unaccented form (`água` → `agua`, `organização` → `organizacao`).
    /// Adding accents is allowed; single letters (`é` → `e`) are ignored because
    /// the unaccented form is a different common word. One known homograph
    /// (`está` → `esta`) may lose its accent; two or more look like stripping.
    static public func dropsDiacritics(input: String, output: String) -> Bool {
        let inputWords = Set(words(in: input).map { $0.lowercased() })
        let outputWords = Set(words(in: output).map { $0.lowercased() })
        let accentedInputs = inputWords.filter { $0 != folded($0) && folded($0).count >= 2 }
        guard !accentedInputs.isEmpty else { return false }

        var homographLosses = 0
        for word in accentedInputs {
            let plain = folded(word)
            if outputWords.contains(plain), !outputWords.contains(word), !inputWords.contains(plain) {
                guard accentHomographs.contains(word) else { return true }
                homographLosses += 1
            }
        }
        return homographLosses >= 2
    }

    // MARK: - Unfinished ending

    private static let ellipsisSuffixes = ["...", "…"]
    private static let allowedEndingGrowth = 2

    /// An input that ends with an ellipsis is an unfinished thought. The
    /// suggestion must keep it unfinished: still end with an ellipsis and not
    /// grow the trailing fragment by more than a couple of words.
    static public func completesUnfinishedEnding(input: String, output: String) -> Bool {
        let source = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let proposal = output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let sourceBody = strippingEllipsis(source) else { return false }
        guard let proposalBody = strippingEllipsis(proposal) else { return true }

        let sourceFragment = words(in: trailingFragment(sourceBody)).count
        let proposalFragment = words(in: trailingFragment(proposalBody)).count
        return proposalFragment > sourceFragment + allowedEndingGrowth
    }

    private static func strippingEllipsis(_ text: String) -> String? {
        for suffix in ellipsisSuffixes where text.hasSuffix(suffix) {
            var body = String(text.dropLast(suffix.count))
            while body.hasSuffix(".") || body.hasSuffix("…") { body.removeLast() }
            return body
        }
        return nil
    }

    private static func trailingFragment(_ text: String) -> String {
        guard let boundary = text.lastIndex(where: { ".!?\n".contains($0) }) else { return text }
        return String(text[text.index(after: boundary)...])
    }

    // MARK: - Proper names

    /// Capitalized words that do not start a sentence or line are treated as
    /// names, acronyms or identifiers. A one-off instruction (including a
    /// translation) must keep every one of them.
    static public func dropsProperNames(input: String, output: String) -> Bool {
        let outputWords = Set(words(in: output))
        return properNames(in: input).contains {
            !outputWords.contains($0) && !calendarWords.contains($0.lowercased())
        }
    }

    /// English capitalizes weekdays and months; a translation legitimately
    /// rewrites them ("Monday" → "segunda-feira"), so they are not names.
    private static let calendarWords: Set<String> = [
        "monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday",
        "mon", "tue", "tues", "wed", "thu", "thur", "thurs", "fri", "sat", "sun",
        "january", "february", "march", "april", "may", "june", "july", "august",
        "september", "october", "november", "december",
        "jan", "feb", "mar", "apr", "jun", "jul", "aug", "sep", "sept", "oct", "nov", "dec",
    ]

    static public func properNames(in text: String) -> Set<String> {
        var names = Set<String>()
        var atSentenceStart = true
        var current = ""

        func flush() {
            defer { current = "" }
            guard current.count >= 2,
                  let first = current.first,
                  first.isUppercase
            else { return }
            if !atSentenceStart { names.insert(current) }
        }

        for character in text {
            if character.isLetter || character.isNumber || character == "_" {
                current.append(character)
                continue
            }
            if !current.isEmpty {
                flush()
                atSentenceStart = false
            }
            if ".!?:\n•*-".contains(character) {
                atSentenceStart = true
            }
        }
        if !current.isEmpty { flush() }
        return names
    }

    // MARK: - Helpers

    private static func words(in text: String) -> [String] {
        text.split { !($0.isLetter || $0.isNumber || $0 == "_") }.map(String.init)
    }

    private static func folded(_ word: String) -> String {
        word.folding(options: [.diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
    }
}

/// One bounded retry for transient provider failures. Each attempt is a fresh,
/// stateless request; cancellation is never retried, and the caller decides
/// which errors are transient (timeouts and safety refusals are not).
public enum RefinementRetry {
    static public let maximumAttempts = 2

    static public func run<T: Sendable>(
        backoff: Duration = .milliseconds(250),
        isRetryable: (any Error) -> Bool,
        _ operation: () async throws -> T
    ) async throws -> T {
        var attempt = 1
        while true {
            do {
                return try await operation()
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                guard attempt < maximumAttempts, isRetryable(error), !Task.isCancelled else { throw error }
                attempt += 1
                try await Task.sleep(for: backoff)
            }
        }
    }
}
