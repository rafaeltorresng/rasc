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

    /// Shown while a "sounds like" that is an ordinary word is typed: Rasc cannot tell the two uses apart.
    @MainActor
    static func everydayWordNote(alias rawAlias: String, term: String) -> String? {
        let alias = normalized(rawAlias)
        let key = VoiceGlossary.letters(alias)
        guard key.count > 1, !alias.contains(" "), key != VoiceGlossary.letters(term),
              VoiceGlossary.dictionaryLookup(for: alias)(alias.lowercased())
        else { return nil }
        return String(localized: "“\(alias)” is an everyday word. Every use of it will change.")
    }

    private static func normalized(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}

/// What a pasted list means. Other apps export two columns, the misspelling and its correction; read as
/// a plain list, every misspelling would become a word to write.
struct VoiceCustomWordList {
    private(set) var entries: [(term: String, alias: String)] = []
    /// The first column is how each word sounds.
    private(set) var isPaired = false
    /// Likely misspellings in a list that is not clearly two columns.
    private(set) var leftOut = 0

    init(_ text: String) {
        var rows = text.split(whereSeparator: \.isNewline).map { Self.fields(String($0)) }.filter { !$0.isEmpty }
        let hasHeader = rows.count > 1 && rows[0].count == 2 && rows[0].allSatisfy { Self.headings.contains($0.lowercased()) }
        if hasHeader { rows.removeFirst() }
        let pairs = rows.filter { $0.count == 2 }
        let isTable = rows.allSatisfy { $0.count <= 2 }
        let alike = pairs.count { VoiceGlossary.soundAlike($0[0], $0[1]) }
        isPaired = isTable && !pairs.isEmpty && (hasHeader || pairs.count > 1 && alike * 2 >= pairs.count)
        for row in rows {
            if isPaired, row.count == 2 {
                entries.append((term: row[1], alias: row[0]))
            } else if isTable, row.count == 2, VoiceGlossary.soundAlike(row[0], row[1]) {
                entries.append((term: row[1], alias: ""))
                leftOut += 1
            } else {
                entries += row.map { (term: $0, alias: "") }
            }
        }
    }

    private static let headings: Set<String> = [
        "wrong", "right", "misspelling", "misspelled", "correct", "correction", "correct spelling", "from", "to",
        "original", "replacement", "word", "phrase", "sounds like", "spelling",
    ]

    /// The fields of one line, separated by commas or tabs. A field in quotes keeps its commas.
    private static func fields(_ line: String) -> [String] {
        var fields = [""]
        var isQuoted = false
        for character in line {
            let isBlank = fields[fields.count - 1].allSatisfy(\.isWhitespace)
            if character == "\"", isQuoted || isBlank {
                isQuoted.toggle()
            } else if !isQuoted, character == "," || character == "\t" {
                fields.append("")
            } else {
                fields[fields.count - 1].append(character)
            }
        }
        return fields.map { $0.trimmingCharacters(in: .whitespaces) }.filter { $0.contains { $0.isLetter || $0.isNumber } }
    }
}

/// What the model wrote, and how sure it was of each word.
struct VoiceReading: Equatable, Sendable, ExpressibleByStringLiteral {
    struct Word: Equatable, Sendable {
        var text: String
        /// The lowest confidence among the word's tokens, 0...1.
        var confidence: Float
    }

    var text: String
    /// In spoken order. Empty when the model gave no confidence.
    var words: [Word]

    init(_ text: String, words: [Word] = []) {
        self.text = text
        self.words = words
    }

    init(stringLiteral text: String) { self.init(text) }
}

/// Deterministic Custom Words correction for Voice transcripts (Round 6, v2 rules).
///
/// Runs on the final transcript text only: no model, no audio, no network. A span of decoded
/// words is replaced by a custom word when its letters, or a coarse phonetic key, are close
/// enough. Guards keep ordinary dictionary words, known names and short terms from being rewritten,
/// so the correction stays conservative: an ordinary sentence comes back unchanged. Where the model
/// was unsure of a word the guards relax, because a doubtful word is far more often a misheard one.
struct VoiceGlossary: Sendable {
    private struct Key: Sendable {
        let term: String
        let letters: [UInt32]
        let phonetic: [UInt32]
        let sound: [UInt32]
        let words: Int
        /// Built-in vocabulary: letters must be close on their own, and an inflected form stays.
        let strict: Bool
        /// The "Sounds like" the user typed: it asks for that word to be replaced, ordinary or not.
        let explicit: Bool
    }

    private struct Word {
        let range: Range<String.Index>
        let lowered: String
        /// Written like a name: "Tailândia", not "NPM" or "tailândia".
        let name: String?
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
    /// Below this confidence the model was guessing, and a loosely similar term may be what was said.
    private static let doubt: Float = 0.8
    private static let doubtfulSimilarity = 0.7
    private static let doubtfulNameSimilarity = 0.85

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
                    sound: Self.sound(Self.scalars(letters)),
                    words: spelling.split(whereSeparator: { $0 == " " || $0 == "-" }).count,
                    strict: entry.strict,
                    explicit: index > 0 && !entry.strict
                )
            }
    }

    var isEmpty: Bool { keys.isEmpty }

    /// Returns `text` with custom words applied. `heard` is what the model was sure of, word by word;
    /// without it no word counts as doubtful. `isDictionaryWord` receives lowercased words, and a
    /// capitalized word as written, to know a name from a misheard term.
    func correct(_ text: String, heard: [VoiceReading.Word] = [], isDictionaryWord: (String) -> Bool) -> String {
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
        let confidence = Self.confidence(of: words, in: heard)
        let written = VoiceAddresses.ranges(in: text)
        let isAddress = words.map { word in written.contains { $0.overlaps(word.range) } }
        var nameCache: [Bool?] = Array(repeating: nil, count: words.count)
        /// A dictionary word, or a name the dictionaries know.
        func isKnown(_ index: Int) -> Bool {
            if isDictionary(index) { return true }
            if let known = nameCache[index] { return known }
            let known = words[index].name.map(isDictionaryWord) == true || SystemWordList.contains(words[index].lowered)
            nameCache[index] = known
            return known
        }
        func isKnownName(_ index: Int) -> Bool { words[index].name != nil && !isDictionary(index) && isKnown(index) }

        var candidates: [Candidate] = []
        var letters: [UInt32] = []
        for start in words.indices {
            letters.removeAll(keepingCapacity: true)
            for count in 1...longestSpan where start + count <= words.count {
                let span = start..<(start + count)
                if isAddress[span.upperBound - 1] { break }
                // Never join across sentence or clause punctuation.
                if count > 1, words[span.upperBound - 2].breaksAfter { break }
                letters += words[span.upperBound - 1].letters
                guard !letters.isEmpty else { continue }
                var phonetic: [UInt32]?
                let isDoubtful = span.contains { confidence[$0] < Self.doubt }
                let isName = span.contains(where: isKnownName)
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
                    } else if let score = match(words, span, letters: letters, phonetic: &phonetic, key: key, isDoubtful: isDoubtful, isName: isName, isDictionary: isDictionary, isKnown: isKnown) {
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

    /// How sure the model was of each word of the cleaned text. Cleanup only removes words, so the two
    /// lists line up in order; a word that is not found counts as sure.
    private static func confidence(of words: [Word], in heard: [VoiceReading.Word]) -> [Float] {
        let spoken = heard.flatMap { word in Self.words(in: word.text).map { (letters: $0.letters, confidence: word.confidence) } }
        var next = 0
        return words.map { word in
            guard let match = spoken[next...].firstIndex(where: { $0.letters == word.letters }) else { return 1 }
            next = match + 1
            return spoken[match].confidence
        }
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
        isDoubtful: Bool,
        isName: Bool,
        isDictionary: (Int) -> Bool,
        isKnown: (Int) -> Bool
    ) -> Double? {
        // "Tailândia" is a likelier word than Tailwind, and "Justin" than Austin, even when the model
        // hesitated. A known name gives way only to one written almost the same ("Everton" for Weverton).
        let isDoubtful = isDoubtful && (!isName || Self.similarity(letters, key.letters, atLeast: Self.doubtfulNameSimilarity) != nil)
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
        if let similarity = fuzzySimilarity(words, span, letters: letters, phonetic: &phonetic, key: key, isDictionary: isDictionary),
           // The spell checkers miss rare words and names, so a built-in term also leaves alone a
           // word from the macOS word list ("Jason" is not JSON, "Ural" is not URL). Checked last,
           // only for a word about to be replaced.
           !(key.strict && span.count == 1 && SystemWordList.contains(words[span.lowerBound].lowered)),
           // "Tailândia" is not Tailwind and "Justin" is not Austin, unless the two sound the same
           // ("Thomas" for Tomas). Ordinary words in a row can still be a term the model doubted.
           isDoubtful || similarity >= Self.dictionaryLetterSimilarity || span.count > 1 || !isKnown(span.lowerBound)
            || Self.sound(letters) == key.sound {
            return similarity
        }
        // The model was guessing, so what it wrote is weak evidence. An ordinary word still stays: a
        // mumbled "amanhã" is a likelier word than any name on the list.
        guard isDoubtful, key.letters.count > 4, !span.contains(where: isDictionary) else { return nil }
        let spoken = Self.sound(letters)
        // A verb form spelled by ear is still one: "Comita essas mudanças", "Deploia de novo".
        if key.strict, span.count == 1, spoken.count > key.sound.count, spoken.starts(with: key.sound) { return nil }
        return [
            Self.similarity(letters, key.letters, atLeast: Self.doubtfulSimilarity),
            Self.similarity(spoken, key.sound, atLeast: Self.doubtfulSimilarity),
        ].compactMap { $0 }.max()
    }

    /// Two spellings of one word ("Whisper Flow", "Wispr Flow"), not two names ("Daniel", "Daniela").
    static func soundAlike(_ a: String, _ b: String) -> Bool {
        let first = scalars(letters(a)), second = scalars(letters(b))
        guard !first.isEmpty, !second.isEmpty, !differByFinalVowel(first, second) else { return false }
        return similarity(first, second, atLeast: doubtfulSimilarity) != nil
            || similarity(sound(first), sound(second), atLeast: doubtfulSimilarity) != nil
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
    /// few passes on the main actor; the returned closure is a plain set lookup. A capitalized word
    /// answers for its own case: "Tailândia" is known, "tailândia" is not.
    @MainActor
    static func dictionaryLookup(for text: String) -> @Sendable (String) -> Bool {
        let capitalized = words(in: text).compactMap(\.name).joined(separator: "\n")
        let unknown = unknownWords(in: text.lowercased() + "\n" + capitalized)
        // Names only: Spanish is checked for ordinary words when it is one of the user's languages.
        guard !capitalized.isEmpty, NSSpellChecker.shared.availableLanguages.contains("es") else { return { !unknown.contains($0) } }
        let unknownNames = misspellings(in: capitalized, language: "es")
        return { !unknown.contains($0) || $0 != $0.lowercased() && !unknownNames.contains($0) }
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
        var unknown: Set<String>?
        for language in languages.prefix(4) {
            let flagged = misspellings(in: text, language: language)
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

    @MainActor
    private static func misspellings(in text: String, language: String) -> Set<String> {
        let string = text as NSString
        var flagged = Set<String>()
        var offset = 0
        while offset < string.length {
            let range = NSSpellChecker.shared.checkSpelling(
                of: text, startingAt: offset, language: language, wrap: false,
                inSpellDocumentWithTag: 0, wordCount: nil
            )
            guard range.location != NSNotFound, range.length > 0, range.location >= offset else { break }
            flagged.insert(string.substring(with: range))
            offset = range.location + range.length
        }
        return flagged
    }

    // MARK: - Text helpers

    private static let stopwords: Set<String> = [
        "a", "an", "the", "and", "or", "of", "to", "in", "on", "at", "for", "is", "it", "be", "as", "by",
        "i", "we", "you", "he", "she", "they", "my", "our", "your", "with", "from", "that", "this",
        "not", "so", "but", "if",
        "o", "e", "de", "do", "da", "no", "na", "um", "uma", "que", "pro", "pra", "em", "se", "os", "para", "com", "sem", "por",
        "con", "el", "la", "los", "las", "en", "y", "del", "al", "sin",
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
                name: core.first?.isUppercase == true && core.dropFirst().allSatisfy { !$0.isUppercase } ? core : nil,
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

    /// Consonants as in `phonetic`, with the vowels kept: equal for "Thomas" and "Tomas", "Cleiton" and
    /// "Kleiton", not for "Marrocos" and "Marcus".
    private static func sound(_ letters: [UInt32]) -> [UInt32] {
        var s = text(letters)
        for (from, to) in [("chr", "kr"), ("ph", "f"), ("ck", "k"), ("sh", "x"), ("ch", "x")] { s = s.replacingOccurrences(of: from, with: to) }
        let characters = Array(s)
        var out: [Character] = []
        for (i, c) in characters.enumerated() where c != "h" {
            let soft = i + 1 < characters.count && "eiy".contains(characters[i + 1])
            let mapped: Character = switch c {
            case "c": soft ? "s" : "k"
            case "g": soft ? "j" : "g"
            case "q": "k"
            case "z": "s"
            case "w": "v"
            case "y": "i"
            default: c
            }
            if out.last != mapped { out.append(mapped) }
        }
        return scalars(String(out))
    }

    private static func text(_ letters: [UInt32]) -> String {
        var view = String.UnicodeScalarView()
        view.append(contentsOf: letters.compactMap(Unicode.Scalar.init))
        return String(view)
    }

    private static func scalars(_ text: String) -> [UInt32] {
        text.unicodeScalars.map(\.value)
    }

    private static func phonetic(_ letters: [UInt32], cache: inout [UInt32]?) -> [UInt32] {
        if let cache { return cache }
        let key = scalars(phonetic(text(letters)))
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
