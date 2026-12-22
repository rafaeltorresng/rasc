import RascCore
import AppKit
import Foundation

extension VoiceCustomWord {
    /// Trims and validates an entry typed in Settings. An alias equal to the term is dropped.
    static func make(term rawTerm: String, alias rawAlias: String, existing: [VoiceCustomWord], now: Date = Date()) throws(Problem) -> VoiceCustomWord {
        let term = normalized(rawTerm)
        let alias = normalized(rawAlias)
        let termKey = VoiceGlossary.letters(term)
        let spellingKey = duplicateKey(term)
        guard !termKey.isEmpty else { throw .empty }
        guard term.count <= maximumLength, alias.count <= maximumLength else { throw .tooLong }
        if let match = existing.first(where: { duplicateKey($0.term) == spellingKey }) {
            throw .duplicate(match.term)
        }
        guard existing.count < maximumCount else { throw .limitReached }
        let aliasKey = VoiceGlossary.letters(alias)
        return VoiceCustomWord(
            id: UUID(),
            term: term,
            alias: aliasKey.isEmpty || aliasKey == termKey ? nil : alias,
            createdAt: now
        )
    }

    /// Case, accents, spacing and hyphens aside; symbols count, so C, C++ and C# can all be listed.
    static func duplicateKey(_ term: String) -> String {
        term.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .lowercased()
            .filter { !$0.isWhitespace && !"-_'’".contains($0) }
    }

    private static func normalized(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}

/// Deterministic Custom Words correction for Voice transcripts (Round 6, v2 rules).
///
/// Runs on the final transcript text only: no model, no audio, no network. A span of decoded
/// words is replaced by a custom word when its letters, or a coarse phonetic key, are close
/// enough. Guards keep ordinary dictionary words and short terms from being rewritten, so the
/// correction stays conservative: an ordinary sentence comes back unchanged.
struct VoiceGlossary: Sendable {
    private struct Key: Sendable {
        let term: String
        let letters: [UInt32]
        let phonetic: [UInt32]
        let words: Int
        /// Built-in vocabulary: letters must be close on their own, and an inflected form stays.
        let strict: Bool
        /// The "Sounds like" the user typed: it asks for that word to be replaced, ordinary or not.
        let explicit: Bool
    }

    private struct Word {
        let range: Range<String.Index>
        let lowered: String
        let isLowercase: Bool
        let letters: [UInt32]
        let possessive: Bool
        let isStopword: Bool
        let breaksAfter: Bool
    }

    private struct Candidate {
        let start: Int
        let count: Int
        let key: Int
        let score: Double
        /// A plural ending heard after the term, kept after it.
        var plural = 0
    }

    private static let pluralEndings: Set<[UInt32]> = [Self.scalars("s"), Self.scalars("es")]
    private static let minimumLetterSimilarity = 0.75
    /// A span made only of dictionary words needs near-identical letters (v2).
    private static let dictionaryLetterSimilarity = 0.9
    private static let shortTermLetterSimilarity = 0.6
    private static let minimumPhoneticSimilarity = 0.85
    private static let phoneticLetterFloor = 0.55

    private let keys: [Key]
    private let longestSpan: Int

    /// `builtIn` terms are matched more strictly than Custom Words: no sound-alike match without
    /// close letters ("rodus" stays, not Redis), and a longer span that starts with the term is a
    /// verb form or plural ("deploya", "commitar", "pull requests") and stays as spoken.
    init(words: [VoiceCustomWord], builtIn: [VoiceCustomWord] = []) {
        keys = words.map { ($0, false) }.flatMap(Self.keys) + builtIn.map { ($0, true) }.flatMap(Self.keys)
        longestSpan = (keys.map(\.words).max() ?? 0) + 2
    }

    private static func keys(_ entry: (word: VoiceCustomWord, strict: Bool)) -> [Key] {
        let word = entry.word
        return ([word.term] + (word.alias.map { [$0] } ?? [])).enumerated().compactMap { index, spelling -> Key? in
                let letters = Self.letters(spelling)
                guard !letters.isEmpty else { return nil }
                return Key(
                    term: word.term,
                    letters: Self.scalars(letters),
                    phonetic: Self.scalars(Self.phonetic(letters)),
                    words: spelling.split(whereSeparator: { $0 == " " || $0 == "-" }).count,
                    strict: entry.strict,
                    explicit: index > 0 && !entry.strict
                )
            }
    }

    var isEmpty: Bool { keys.isEmpty }

    /// Returns `text` with custom words applied. `isDictionaryWord` receives lowercased words.
    func correct(_ text: String, isDictionaryWord: (String) -> Bool) -> String {
        guard !keys.isEmpty else { return text }
        let words = Self.words(in: text)
        guard !words.isEmpty else { return text }

        var dictionaryCache: [Bool?] = Array(repeating: nil, count: words.count)
        func isDictionary(_ index: Int) -> Bool {
            if let known = dictionaryCache[index] { return known }
            let known = isDictionaryWord(words[index].lowered)
            dictionaryCache[index] = known
            return known
        }

        var candidates: [Candidate] = []
        var letters: [UInt32] = []
        for start in words.indices {
            letters.removeAll(keepingCapacity: true)
            for count in 1...longestSpan where start + count <= words.count {
                let span = start..<(start + count)
                // Never join across sentence or clause punctuation.
                if count > 1, words[span.upperBound - 2].breaksAfter { break }
                letters += words[span.upperBound - 1].letters
                guard !letters.isEmpty else { continue }
                var phonetic: [UInt32]?
                for (keyIndex, key) in keys.enumerated() where count >= key.words - 1 && count <= key.words + 2 {
                    let ratio = Double(letters.count) / Double(key.letters.count)
                    guard ratio >= 0.6, ratio <= 1.6 else { continue }
                    let ending = key.strict ? 0 : Self.pluralLength(words, span, letters: letters, key: key)
                    if ending > 0 {
                        // The same guard as the term itself: a dictionary word is left as it is.
                        // Across words, "de nos" is not a plural of "Deno".
                        let joinsOrdinaryWords = span.count > 1
                            && (words[span.lowerBound].isStopword || words[span.upperBound - 1].isStopword)
                        if !joinsOrdinaryWords, !(span.count == 1 && isDictionary(span.lowerBound)) {
                            candidates.append(Candidate(start: start, count: count, key: keyIndex, score: 0.99, plural: ending))
                        }
                    } else if let score = match(words, span, letters: letters, phonetic: &phonetic, key: key, isDictionary: isDictionary) {
                        candidates.append(Candidate(start: start, count: count, key: keyIndex, score: score))
                    }
                }
            }
        }
        guard !candidates.isEmpty else { return text }

        candidates.sort {
            if $0.score != $1.score { return $0.score > $1.score }
            if $0.count != $1.count { return $0.count > $1.count }
            if $0.start != $1.start { return $0.start < $1.start }
            return $0.key < $1.key
        }
        var taken = Array(repeating: false, count: words.count)
        var chosen: [Candidate] = []
        for candidate in candidates {
            let indices = candidate.start..<(candidate.start + candidate.count)
            guard !indices.contains(where: { taken[$0] }) else { continue }
            indices.forEach { taken[$0] = true }
            chosen.append(candidate)
        }

        var output = text
        for candidate in chosen.sorted(by: { $0.start > $1.start }) {
            let first = words[candidate.start]
            let last = words[candidate.start + candidate.count - 1]
            var end = last.range.upperBound
            if last.possessive { end = text.index(end, offsetBy: -2) }
            let range = first.range.lowerBound..<end
            var term = keys[candidate.key].term
            if candidate.plural > 0 { term += text[range].suffix(candidate.plural).lowercased() }
            guard text[range] != term else { continue }
            output.replaceSubrange(range, with: term)
        }
        return output
    }

    /// The length of the "s" or "es" after a term heard whole ("datadogs"), else zero.
    private static func pluralLength(_ words: [Word], _ span: Range<Int>, letters: [UInt32], key: Key) -> Int {
        let ending = letters.count - key.letters.count
        guard ending > 0, letters.starts(with: key.letters),
              pluralEndings.contains(Array(letters.dropFirst(key.letters.count))),
              words[span.upperBound - 1].letters.count > ending
        else { return 0 }
        return ending
    }

    private func match(
        _ words: [Word],
        _ span: Range<Int>,
        letters: [UInt32],
        phonetic: inout [UInt32]?,
        key: Key,
        isDictionary: (Int) -> Bool
    ) -> Double? {
        // A longer word that starts with the term is an inflection ("deploya", "commits"). Across
        // words only a plural counts ("pull requests"): "local hoste" is still localhost.
        if key.strict, letters.count > key.letters.count, letters.starts(with: key.letters),
           span.count == 1 || Self.pluralEndings.contains(Array(letters.dropFirst(key.letters.count))) {
            return nil
        }
        let edgeStopword = span.count > 1 && (words[span.lowerBound].isStopword || words[span.upperBound - 1].isStopword)
        if letters == key.letters {
            // Same letters: only spacing, hyphenation, case or accents differ.
            // A dictionary word already spells them, so leave its case alone
            // ("Merge" stays Merge; "Github" can still become GitHub).
            if key.explicit { return 1 }
            if span.count == 1, isDictionary(span.lowerBound) {
                return nil
            }
            // "I like" is a phrase, not ILIKE: ordinary words joined across a stopword stay as they are.
            if edgeStopword, span.allSatisfy(isDictionary) { return nil }
            return 1
        }
        guard !edgeStopword, !span.allSatisfy({ words[$0].isStopword }) else { return nil }
        // "Rafaela" is not a misheard "Rafael", nor "Fernanda" "Fernando": a final a or o tells two
        // names apart. A "Sounds like" still corrects one into the other.
        if !key.strict, !key.explicit, span.count == 1, Self.differByFinalVowel(letters, key.letters) { return nil }
        // A built-in term of three letters or fewer (Git, API, PR) only fixes case and spacing:
        // with so few letters, one changed letter is another word ("jit" is not Git).
        if key.strict, key.letters.count <= 3 { return nil }
        guard let similarity = fuzzySimilarity(words, span, letters: letters, phonetic: &phonetic, key: key, isDictionary: isDictionary)
        else { return nil }
        // The spell checkers miss rare words and names, so a built-in term also leaves alone a
        // word from the macOS word list ("Jason" is not JSON, "Ural" is not URL). Checked last,
        // only for a word about to be replaced.
        if key.strict, span.count == 1, SystemWordList.contains(words[span.lowerBound].lowered) { return nil }
        return similarity
    }

    private static func differByFinalVowel(_ a: [UInt32], _ b: [UInt32]) -> Bool {
        let (short, long) = a.count < b.count ? (a, b) : (b, a)
        if long.count == short.count + 1 { return long.last == scalars("a")[0] && long.dropLast().elementsEqual(short) }
        return a.count == b.count && a.dropLast().elementsEqual(b.dropLast())
            && Set([a.last, b.last]) == Set([scalars("a")[0], scalars("o")[0]])
    }

    private func fuzzySimilarity(
        _ words: [Word],
        _ span: Range<Int>,
        letters: [UInt32],
        phonetic: inout [UInt32]?,
        key: Key,
        isDictionary: (Int) -> Bool
    ) -> Double? {
        // A span of real dictionary words needs stronger evidence before it becomes a custom word.
        let dictionary = span.allSatisfy(isDictionary)
        if key.letters.count <= 4 {
            // Never turn a dictionary word into a short term ("bar" → "Bear").
            // A built-in short term takes at most one extra letter ("grapic" is not gRPC).
            guard !dictionary, !key.strict || letters.count <= key.letters.count + 1,
                  let letterSimilarity = Self.similarity(letters, key.letters, atLeast: Self.shortTermLetterSimilarity),
                  Self.phonetic(letters, cache: &phonetic) == key.phonetic
            else { return nil }
            return letterSimilarity
        }
        let floor = dictionary ? Self.dictionaryLetterSimilarity : Self.phoneticLetterFloor
        guard let letterSimilarity = Self.similarity(letters, key.letters, atLeast: floor) else { return nil }
        if letterSimilarity >= (dictionary ? Self.dictionaryLetterSimilarity : Self.minimumLetterSimilarity) {
            return letterSimilarity
        }
        guard !dictionary, !key.strict,
              let phoneticSimilarity = Self.similarity(
                Self.phonetic(letters, cache: &phonetic), key.phonetic, atLeast: Self.minimumPhoneticSimilarity
              )
        else { return nil }
        return (letterSimilarity + phoneticSimilarity) / 2
    }

    // MARK: - Dictionary

    /// English words and names of the macOS word list (`/usr/share/dict/words`, about 236,000
    /// entries, on every Mac). Memory-mapped on first use and searched only when a built-in term is
    /// about to replace a word, so it costs nothing at rest. Missing file: nothing is protected.
    enum SystemWordList {
        private static let words: Data? = try? Data(
            contentsOf: URL(fileURLWithPath: "/usr/share/dict/words"), options: .alwaysMapped
        )

        /// Whether the list has `lowered` in lowercase or capitalized ("Jason").
        static func contains(_ lowered: String) -> Bool {
            guard let words, !lowered.isEmpty else { return false }
            let capitalized = lowered.prefix(1).uppercased() + lowered.dropFirst()
            for form in Set([lowered, capitalized]) {
                if words.range(of: Data("\n\(form)\n".utf8)) != nil || words.starts(with: Data("\(form)\n".utf8)) {
                    return true
                }
            }
            return false
        }
    }

    /// Latin-script languages of the speech model. Spell checkers for other scripts accept
    /// Latin words they cannot judge, which would hide every misheard term.
    private static let latinSpeechLanguages: Set<String> = [
        "cs", "da", "de", "en", "es", "et", "fi", "fr", "hr", "hu", "it", "lt", "lv", "mt", "nl", "pl", "pt",
        "ro", "sk", "sl", "sv",
    ]

    /// A lookup for the words of `text` backed by the system spelling dictionaries (English,
    /// Brazilian Portuguese and the user's preferred languages). Checks the whole transcript in a
    /// few passes on the main actor; the returned closure is a plain set lookup.
    @MainActor
    static func dictionaryLookup(for text: String) -> @Sendable (String) -> Bool {
        let unknown = unknownWords(in: text.lowercased())
        return { !unknown.contains($0) }
    }

    @MainActor
    private static func unknownWords(in text: String) -> Set<String> {
        let checker = NSSpellChecker.shared
        let available = Set(checker.availableLanguages)
        var candidates = ["en", "pt_BR"]
        for identifier in Locale.preferredLanguages {
            let locale = Locale(identifier: identifier)
            guard let code = locale.language.languageCode?.identifier, latinSpeechLanguages.contains(code) else { continue }
            if let region = locale.region?.identifier { candidates.append("\(code)_\(region)") }
            candidates.append(code)
        }
        var languages: [String] = []
        for language in candidates where available.contains(language) && !languages.contains(language) {
            languages.append(language)
        }
        let string = text as NSString
        var unknown: Set<String>?
        for language in languages.prefix(4) {
            var flagged = Set<String>()
            var offset = 0
            while offset < string.length {
                let range = checker.checkSpelling(
                    of: text, startingAt: offset, language: language, wrap: false,
                    inSpellDocumentWithTag: 0, wordCount: nil
                )
                guard range.location != NSNotFound, range.length > 0, range.location >= offset else { break }
                flagged.insert(string.substring(with: range))
                offset = range.location + range.length
            }
            // A word is ordinary when any checked language knows it.
            unknown = unknown.map { $0.intersection(flagged) } ?? flagged
        }
        // No dictionary available: treat every word as ordinary, the most conservative choice.
        guard var result = unknown else { return [] }
        // Judge "cleiton's" by "cleiton" too: the glossary looks the word up without its ending.
        let stems = result.filter { $0.hasSuffix("'s") || $0.hasSuffix("’s") }.map { String($0.dropLast(2)) }
        if !stems.isEmpty { result.formUnion(unknownWords(in: stems.joined(separator: " "))) }
        return result
    }

    // MARK: - Text helpers

    private static let stopwords: Set<String> = [
        "a", "an", "the", "and", "or", "of", "to", "in", "on", "at", "for", "is", "it", "be", "as", "by",
        "i", "we", "you", "he", "she", "they", "my", "our", "your", "with", "from", "that", "this",
        "o", "e", "de", "do", "da", "no", "na", "um", "uma", "que", "pro", "pra", "em", "se", "os",
    ]

    private static let breakCharacters: Set<Character> = [".", ",", ";", ":", "!", "?", "(", ")", "\"", "…", "\n"]

    private static func words(in text: String) -> [Word] {
        var result: [Word] = []
        var index = text.startIndex
        while index < text.endIndex {
            guard text[index].isLetter || text[index].isNumber else {
                index = text.index(after: index)
                continue
            }
            var end = index
            while end < text.endIndex {
                let character = text[end]
                if character.isLetter || character.isNumber {
                    end = text.index(after: end)
                    continue
                }
                // Keep in-word apostrophes and hyphens ("don't", "Jean-Luc").
                let next = text.index(after: end)
                if character == "'" || character == "’" || character == "-", next < text.endIndex, text[next].isLetter {
                    end = next
                    continue
                }
                break
            }
            let surface = text[index..<end]
            let lower = surface.lowercased()
            let possessive = lower.count > 2 && (lower.hasSuffix("'s") || lower.hasSuffix("’s"))
            let core = possessive ? String(surface.dropLast(2)) : String(surface)
            let coreLetters = letters(core)
            result.append(Word(
                range: index..<end,
                lowered: core.lowercased(),
                isLowercase: core == core.lowercased(),
                letters: scalars(coreLetters),
                possessive: possessive,
                isStopword: stopwords.contains(coreLetters),
                breaksAfter: end < text.endIndex && breakCharacters.contains(text[end])
            ))
            index = end
        }
        return result
    }

    static func letters(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .lowercased()
            .filter { $0.isLetter || $0.isNumber }
    }

    /// Coarse, language-agnostic consonant skeleton. Good enough to equate "Supa base"/"Supabase"
    /// or "Pedantic"/"Pydantic"; not a real phonetic algorithm.
    static func phonetic(_ letters: String) -> String {
        var s = letters
        for (from, to) in [("ph", "f"), ("ck", "k"), ("qu", "kw"), ("sh", "x"), ("ch", "x"), ("th", "t"),
                           ("gh", "g"), ("x", "ks"), ("ç", "s"), ("lh", "li"), ("nh", "ni")] {
            s = s.replacingOccurrences(of: from, with: to)
        }
        let characters = Array(s)
        var out: [Character] = []
        for (i, c) in characters.enumerated() {
            var mapped = c
            switch c {
            case "c": mapped = (i + 1 < characters.count && "eiy".contains(characters[i + 1])) ? "s" : "k"
            case "q": mapped = "k"
            case "z": mapped = "s"
            case "v": mapped = "f"
            case "w": mapped = i == 0 ? "w" : "u"
            case "g" where i + 1 < characters.count && "eiy".contains(characters[i + 1]): mapped = "j"
            default: break
            }
            if i > 0, "aeiouyh".contains(mapped) { continue }
            if out.last == mapped { continue }
            out.append(mapped)
        }
        return String(out)
    }

    private static func scalars(_ text: String) -> [UInt32] {
        text.unicodeScalars.map(\.value)
    }

    private static func phonetic(_ letters: [UInt32], cache: inout [UInt32]?) -> [UInt32] {
        if let cache { return cache }
        var view = String.UnicodeScalarView()
        view.append(contentsOf: letters.compactMap(Unicode.Scalar.init))
        let key = scalars(phonetic(String(view)))
        cache = key
        return key
    }

    /// 1 − normalized Levenshtein distance, or nil as soon as it cannot reach `minimum`.
    static func similarity(_ a: [UInt32], _ b: [UInt32], atLeast minimum: Double) -> Double? {
        guard !a.isEmpty, !b.isEmpty else { return nil }
        let longest = max(a.count, b.count)
        let allowed = Int(((1 - minimum) * Double(longest) + 1e-9).rounded(.down))
        guard abs(a.count - b.count) <= allowed else { return nil }
        var prior = Array(0...b.count)
        var current = Array(repeating: 0, count: b.count + 1)
        for i in 1...a.count {
            current[0] = i
            var rowMinimum = i
            for j in 1...b.count {
                let value = min(prior[j] + 1, current[j - 1] + 1, prior[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
                current[j] = value
                rowMinimum = min(rowMinimum, value)
            }
            if rowMinimum > allowed { return nil }
            swap(&prior, &current)
        }
        let distance = prior[b.count]
        guard distance <= allowed else { return nil }
        return 1 - Double(distance) / Double(longest)
    }
}
