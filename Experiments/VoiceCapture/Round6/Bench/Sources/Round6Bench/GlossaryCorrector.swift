import AppKit
import Foundation

/// Deterministic glossary post-correction (the baseline for question A).
///
/// Runs on the final transcript text only: no model, no audio, no network. A span of 1...n+2
/// decoded words is replaced by a glossary term when its letters or a coarse phonetic key are
/// close enough. Guards keep ordinary dictionary words and short terms from being rewritten.
/// This file is written so it could move into the app nearly unchanged.
struct GlossaryCorrector: Sendable {
    struct Term: Sendable, Decodable {
        let text: String
        let aliases: [String]?
    }

    struct Replacement: Sendable, Encodable {
        let from: String
        let to: String
        let score: Double
    }

    struct Options: Sendable {
        /// Skip case-only rewrites of single lowercase dictionary words ("linear" -> "Linear").
        var dictionaryGuard = true
        var minLetterSimilarity = 0.75
        var minPhoneticSimilarity = 0.85
        var phoneticLetterFloor = 0.55
        /// v2 (added after inspecting v1 errors): treat a span made only of dictionary words as
        /// dictionary text (floor 0.9), and never turn a dictionary word into a <=4-letter term.
        var strict = false
    }

    private struct Key: Sendable {
        let term: String
        let letters: String
        let phonetic: String
        let words: Int
    }

    private struct Word {
        let range: Range<String.Index>
        let surface: String
        let letters: String
        let possessive: Bool
    }

    private let keys: [Key]
    private let options: Options
    private let isDictionaryWord: @Sendable (String) -> Bool

    init(terms: [Term], options: Options = Options(), isDictionaryWord: (@Sendable (String) -> Bool)? = nil) {
        self.options = options
        self.isDictionaryWord = isDictionaryWord ?? GlossaryCorrector.spellCheckerWord
        keys = terms.flatMap { term in
            ([term.text] + (term.aliases ?? [])).compactMap { spelling -> Key? in
                let letters = Self.letters(spelling)
                guard !letters.isEmpty else { return nil }
                return Key(term: term.text, letters: letters, phonetic: Self.phonetic(letters),
                           words: spelling.split(whereSeparator: { $0 == " " || $0 == "-" }).count)
            }
        }
    }

    func correct(_ text: String) -> (text: String, replacements: [Replacement]) {
        let words = Self.words(in: text)
        guard !words.isEmpty, !keys.isEmpty else { return (text, []) }

        struct Candidate { let start: Int; let count: Int; let term: String; let score: Double }
        var candidates: [Candidate] = []
        for start in words.indices {
            for key in keys {
                let low = max(1, key.words - 1), high = key.words + 2
                for count in low...high where start + count <= words.count {
                    let span = words[start..<(start + count)]
                    // Never join across sentence or clause punctuation.
                    if count > 1, span.dropLast().contains(where: { Self.breaksAfter($0, in: text) }) { break }
                    if let score = match(Array(span), key) {
                        candidates.append(Candidate(start: start, count: count, term: key.term, score: score))
                    }
                }
            }
        }
        guard !candidates.isEmpty else { return (text, []) }

        candidates.sort { $0.score != $1.score ? $0.score > $1.score : $0.count > $1.count }
        var taken = Set<Int>()
        var chosen: [Candidate] = []
        for candidate in candidates {
            let indices = Set(candidate.start..<(candidate.start + candidate.count))
            guard taken.isDisjoint(with: indices) else { continue }
            taken.formUnion(indices)
            chosen.append(candidate)
        }

        var output = text
        var replacements: [Replacement] = []
        for candidate in chosen.sorted(by: { $0.start > $1.start }) {
            let first = words[candidate.start], last = words[candidate.start + candidate.count - 1]
            var end = last.range.upperBound
            if last.possessive { end = text.index(end, offsetBy: -2) }
            let original = String(text[first.range.lowerBound..<end])
            guard original != candidate.term else { continue }
            output.replaceSubrange(first.range.lowerBound..<end, with: candidate.term)
            replacements.append(Replacement(from: original, to: candidate.term, score: candidate.score))
        }
        return (output, replacements.reversed())
    }

    private func match(_ span: [Word], _ key: Key) -> Double? {
        let letters = span.map(\.letters).joined()
        guard !letters.isEmpty else { return nil }
        if letters == key.letters {
            // Same letters: only spacing, hyphenation, case or accents differ.
            if options.dictionaryGuard, span.count == 1, let word = span.first,
               word.surface == word.surface.lowercased(), isDictionaryWord(word.surface) {
                return nil
            }
            return 1
        }
        let ratio = Double(letters.count) / Double(key.letters.count)
        guard ratio >= 0.6, ratio <= 1.6 else { return nil }
        if span.count > 1, Self.stopwords.contains(span.first!.letters) || Self.stopwords.contains(span.last!.letters) {
            return nil
        }
        if span.allSatisfy({ Self.stopwords.contains($0.letters) }) { return nil }

        let letterSimilarity = Self.similarity(letters, key.letters)
        let phonetic = Self.phonetic(letters)
        let phoneticSimilarity = Self.similarity(phonetic, key.phonetic)

        // A real dictionary word needs stronger evidence before it becomes a glossary term.
        let dictionary = options.strict
            ? span.allSatisfy { isDictionaryWord($0.surface.lowercased()) }
            : span.count == 1 && isDictionaryWord(span[0].surface.lowercased())
        if key.letters.count <= 4 {
            guard phonetic == key.phonetic, letterSimilarity >= 0.6, !(options.strict && dictionary) else { return nil }
            return letterSimilarity
        }
        let letterFloor = dictionary ? (options.strict ? 0.9 : 0.85) : options.minLetterSimilarity
        if letterSimilarity >= letterFloor { return letterSimilarity }
        if !dictionary, phoneticSimilarity >= options.minPhoneticSimilarity,
           letterSimilarity >= options.phoneticLetterFloor {
            return (letterSimilarity + phoneticSimilarity) / 2
        }
        return nil
    }

    // MARK: - Text helpers

    private static let stopwords: Set<String> = [
        "a", "an", "the", "and", "or", "of", "to", "in", "on", "at", "for", "is", "it", "be", "as", "by",
        "i", "we", "you", "he", "she", "they", "my", "our", "your", "with", "from", "that", "this",
        "o", "e", "de", "do", "da", "no", "na", "um", "uma", "que", "pro", "pra", "em", "se", "os", "as",
    ]

    private static func words(in text: String) -> [Word] {
        var result: [Word] = []
        var index = text.startIndex
        while index < text.endIndex {
            guard text[index].isLetter || text[index].isNumber else {
                index = text.index(after: index); continue
            }
            var end = index
            while end < text.endIndex {
                let character = text[end]
                if character.isLetter || character.isNumber { end = text.index(after: end); continue }
                // Keep in-word apostrophes and hyphens ("don't", "Jean-Luc").
                if character == "'" || character == "’" || character == "-",
                   text.index(after: end) < text.endIndex, text[text.index(after: end)].isLetter {
                    end = text.index(after: end); continue
                }
                break
            }
            let surface = String(text[index..<end])
            let lower = surface.lowercased()
            let possessive = lower.hasSuffix("'s") || lower.hasSuffix("’s")
            let core = possessive ? String(surface.dropLast(2)) : surface
            result.append(Word(range: index..<end, surface: core, letters: letters(core), possessive: possessive))
            index = end
        }
        return result
    }

    private static func breaksAfter(_ word: Word, in text: String) -> Bool {
        guard word.range.upperBound < text.endIndex else { return false }
        return ".,;:!?()\"".contains(text[word.range.upperBound])
    }

    static func letters(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .lowercased()
            .filter { $0.isLetter || $0.isNumber }
    }

    /// Coarse, language-agnostic consonant skeleton. Good enough to equate "Supa base"/"Supabase",
    /// "Pedantic"/"Pydantic" and "Engine X"/"Nginx"-style aliases, not a real phonetic algorithm.
    static func phonetic(_ letters: String) -> String {
        var s = letters
        for (from, to) in [("ph", "f"), ("ck", "k"), ("qu", "kw"), ("sh", "x"), ("ch", "x"), ("th", "t"),
                           ("gh", "g"), ("x", "ks"), ("ç", "s"), ("lh", "li"), ("nh", "ni")] {
            s = s.replacingOccurrences(of: from, with: to)
        }
        let chars = Array(s)
        var out: [Character] = []
        for (i, c) in chars.enumerated() {
            var mapped = c
            switch c {
            case "c": mapped = (i + 1 < chars.count && "eiy".contains(chars[i + 1])) ? "s" : "k"
            case "q": mapped = "k"
            case "z": mapped = "s"
            case "v": mapped = "f"
            case "w": mapped = i == 0 ? "w" : "u"
            case "g" where i + 1 < chars.count && "eiy".contains(chars[i + 1]): mapped = "j"
            default: break
            }
            if i > 0, "aeiouyh".contains(mapped) { continue }
            if out.last == mapped { continue }
            out.append(mapped)
        }
        return String(out)
    }

    static func similarity(_ a: String, _ b: String) -> Double {
        let a = Array(a), b = Array(b)
        if a.isEmpty || b.isEmpty { return a.isEmpty && b.isEmpty ? 1 : 0 }
        var prior = Array(0...b.count)
        for i in 1...a.count {
            var current = [i] + Array(repeating: 0, count: b.count)
            for j in 1...b.count {
                current[j] = min(prior[j] + 1, current[j - 1] + 1, prior[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
            }
            prior = current
        }
        return 1 - Double(prior[b.count]) / Double(max(a.count, b.count))
    }

    @Sendable static func spellCheckerWord(_ word: String) -> Bool {
        DictionaryCache.shared.contains(word)
    }
}

/// NSSpellChecker is main-thread friendly but fine for a CLI; cache answers to keep correction sub-millisecond.
final class DictionaryCache: @unchecked Sendable {
    static let shared = DictionaryCache()
    private var cache: [String: Bool] = [:]
    private let lock = NSLock()

    func contains(_ word: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        if let known = cache[word] { return known }
        let checker = NSSpellChecker.shared
        let known = ["en", "pt_BR"].contains { language in
            checker.checkSpelling(of: word, startingAt: 0, language: language, wrap: false,
                                  inSpellDocumentWithTag: 0, wordCount: nil).location == NSNotFound
        }
        cache[word] = known
        return known
    }
}
