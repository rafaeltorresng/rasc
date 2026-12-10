import Foundation

/// Accepts a model cleanup only when Refine's guards still hold.
/// Dates are checked beside that chain: the literal validator excludes date
/// shapes from integer matching and does not itself require them to survive.
public enum DictatePolishGuards {
    static public func acceptedText(source: String, proposal rawProposal: String) -> String? {
        let proposal = unwrap(rawProposal, source: source)
        guard !proposal.isEmpty else { return nil }
        if proposal == source || proposal == source.trimmingCharacters(in: .whitespacesAndNewlines) {
            return source
        }

        let snapshot = NoteSnapshot(noteID: UUID(), revision: 0, text: source)
        guard let instruction = RefineInstruction("format this dictation") else { return nil }
        let request = RefinementRequest(snapshot: snapshot, instruction: instruction)
        let result = RefinementResult(decision: .changed, kind: .message, text: proposal)
        let finalized = RefinementFinalizer.finalize(result, for: request)
        guard finalized.decision == .changed, finalized.text == proposal else { return nil }
        guard !dropsCapitalizedWords(source: source, proposal: proposal) else { return nil }
        guard !dropsDates(source: source, proposal: proposal) else { return nil }
        guard !dropsDigitTokens(source: source, proposal: proposal) else { return nil }
        return proposal
    }

    /// `RefineTextIntegrityGuard.properNames` skips a capital that starts a sentence.
    /// Polish keeps those words too, so a leading name cannot disappear.
    private static func dropsCapitalizedWords(source: String, proposal: String) -> Bool {
        let kept = Set(words(in: proposal))
        return words(in: source).contains { word in
            guard word.count >= 2, let first = word.first, first.isUppercase else { return false }
            return !kept.contains(word)
        }
    }

    private static func dropsDates(source: String, proposal: String) -> Bool {
        let required = Set(numericDates(in: source))
        if !required.isSubset(of: Set(numericDates(in: proposal))) { return true }
        let kept = Set(words(in: proposal).map(fold))
        return words(in: source).map(fold).contains { dateWords.contains($0) && !kept.contains($0) }
    }

    /// Decimals, grouped numbers, and ordinals that the integer guard does not require.
    private static func dropsDigitTokens(source: String, proposal: String) -> Bool {
        var kept: [String: Int] = [:]
        for token in digitTokens(in: proposal) {
            kept[token, default: 0] += 1
        }
        for token in digitTokens(in: source) {
            let remaining = kept[token] ?? 0
            if remaining == 0 { return true }
            kept[token] = remaining - 1
        }
        return false
    }

    private static func digitTokens(in text: String) -> [String] {
        let pattern = #"\d+(?:[.,]\d+)*(?:st|nd|rd|th)?"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return [] }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.matches(in: text, range: range).compactMap { match in
            guard let swiftRange = Range(match.range, in: text) else { return nil }
            return fold(String(text[swiftRange]))
        }
    }

    private static func numericDates(in text: String) -> [String] {
        let patterns = [
            #"\b\d{4}-\d{2}-\d{2}\b"#,
            #"\b\d{1,2}/\d{1,2}(?:/\d{2,4})?\b"#,
        ]
        var found: [String] = []
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            for match in regex.matches(in: text, range: range) {
                guard let swiftRange = Range(match.range, in: text) else { continue }
                found.append(String(text[swiftRange]))
            }
        }
        return found
    }

    private static let dateWords: Set<String> = [
        "january", "february", "march", "april", "may", "june", "july", "august",
        "september", "october", "november", "december",
        "jan", "feb", "mar", "apr", "jun", "jul", "aug", "sep", "sept", "oct", "nov", "dec",
        "monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday",
        "janeiro", "fevereiro", "marco", "abril", "maio", "junho", "julho", "agosto",
        "setembro", "outubro", "novembro", "dezembro",
        "segunda", "terca", "quarta", "quinta", "sexta", "sabado", "domingo",
        "today", "tomorrow", "yesterday", "tonight",
        "hoje", "amanha", "ontem",
    ]

    private static func unwrap(_ proposal: String, source: String) -> String {
        let trimmed = proposal.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2 else { return trimmed }
        let pairs: [(Character, Character)] = [("\"", "\""), ("“", "”")]
        for (open, close) in pairs where trimmed.first == open && trimmed.last == close && !source.hasPrefix(String(open)) {
            return String(trimmed.dropFirst().dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return trimmed
    }

    private static func words(in text: String) -> [String] {
        text.split { !($0.isLetter || $0.isNumber || $0 == "_") }.map(String.init)
    }

    private static func fold(_ word: String) -> String {
        word.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
    }
}
