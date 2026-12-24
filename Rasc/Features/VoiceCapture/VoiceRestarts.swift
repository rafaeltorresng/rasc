import Foundation

/// A phrase begun twice in the middle of a sentence ("Did you did you feed the dog") keeps one copy.
///
/// Only an exact repeat of two to four words with nothing but spaces between and a word right after
/// it: a restart goes on, while a repeat made on purpose usually ends there. English, Portuguese and
/// Spanish also repeat words inside a correct sentence ("step by step by the book", "quando eu vou eu
/// vou de carro", "a friend of a friend of mine"), so those shapes, and anything with a number, stay.
enum VoiceRestarts {
    private struct Word {
        let range: Range<String.Index>
        let key: String
        /// As written, but for the capital of a sentence start.
        let form: Substring
        /// Only spaces between this word and the next one.
        var runsOn = false
    }

    static func removing(from line: String) -> String {
        var words = words(in: line)
        guard words.count > 1 else { return line }
        var removals: [Range<String.Index>] = []
        var index = 0
        while index < words.count {
            guard let (length, copies) = restart(at: index, in: words) else {
                index += 1
                continue
            }
            // The first copy stays: it carries the capital of a sentence start.
            let kept = index + length
            let end = index + length * copies
            removals.append(words[kept - 1].range.upperBound..<words[end - 1].range.upperBound)
            words.removeSubrange(kept..<end)
            index += 1
        }
        // Together, because a repeat inside a kept phrase is found after the one around it, and may enclose it.
        var result = line
        result.removeSubranges(RangeSet(removals))
        return result
    }

    private static func restart(at start: Int, in words: [Word]) -> (length: Int, copies: Int)? {
        for length in 1...4 {
            var copies = 1
            while repeats(start, length, copies, in: words) { copies += 1 }
            let end = start + length * copies
            guard copies > 1, end < words.count, words[end - 1].runsOn else { continue }
            let phrase = words[start..<(start + length)].map(\.key)
            if length == 1 {
                guard isDoubledWord(phrase[0], copies, at: start, in: words) else { continue }
            } else {
                guard !isDeliberate(phrase, at: start, in: words) else { continue }
            }
            return (length, copies)
        }
        return nil
    }

    private static func repeats(_ start: Int, _ length: Int, _ copies: Int, in words: [Word]) -> Bool {
        let next = start + length * copies
        guard next + length <= words.count else { return false }
        // "Click Revert to revert to the previous setting" names a button: another case is another word.
        return words[start..<(next + length - 1)].allSatisfy(\.runsOn)
            && (0..<length).allSatisfy { words[next + $0].form == words[start + $0].form }
    }

    /// Single words `VoiceTranscriptSanitizer` leaves to this pass, because they depend on what is around them.
    private static func isDoubledWord(_ word: String, _ copies: Int, at start: Int, in words: [Word]) -> Bool {
        // "Na na na" is a song.
        if word == "na" { return copies == 2 }
        return doubled.contains(word) || (openers.contains(word) && opensClause(at: start, in: words))
    }

    private static func isDeliberate(_ phrase: [String], at start: Int, in words: [Word]) -> Bool {
        let first = phrase[0], last = phrase[phrase.count - 1]
        let previous = start > 0 && words[start - 1].runsOn ? words[start - 1].key : ""
        // "no no no no", "New York New York", "one two one two", "3 4 3 4".
        guard Set(phrase).count > 1, phrase.contains(where: common.contains), !fixed.contains(phrase.joined(separator: " ")),
              !phrase.contains(where: { numbers.contains($0) || $0.contains(where: \.isNumber) })
        else { return true }
        let hasContent = phrase.contains { !common.contains($0) }
        if hasContent {
            // "step by step by", "dia a dia a", "more and more and", "a hole in a hole in the ground".
            // Only "a gente" and the like open with a link word and mean one thing.
            if links.contains(last) || previous == last || (phrase.count == 2 && first != "a" && links.contains(first)) { return true }
            // "a friend of a friend of mine", "the day after the day after tomorrow".
            if phrase.contains(where: nesting.contains) { return true }
            if determiners.contains(first), prepositions.contains(last) { return true }
            // "She said he said he was coming", "those who want to eat it eat it all": the subject or object is
            // part of both halves.
            if phrase.count == 2, !openers.contains(first), openers.contains(last) { return true }
            // "face to face to", "as well as well known".
            if first == "as" || (last == "to" && pairs.contains(first)) { return true }
        }
        // "What do I need to do to do that".
        if first == "to", !determiners.contains(phrase[1]) { return true }
        // "Quando eu vou eu vou de carro", "if you can you can come", "the problem I have I have to solve".
        if openers.contains(first) || contracted(first) { return !opensClause(at: start, in: words) }
        // "Give the dog the dog food", "bom para o time o time decide".
        if phrase.count == 2, determiners.contains(first) { return givers.contains(previous) || prepositions.contains(previous) }
        return subordinators.contains(previous)
    }

    /// Whether a subject at `start` begins its own clause, with no "if", "what" or "que" earlier in it
    /// that would make the second copy the main clause.
    private static func opensClause(at start: Int, in words: [Word]) -> Bool {
        guard start > 0, words[start - 1].runsOn else { return true }
        guard conjunctions.contains(words[start - 1].key) else { return false }
        var index = start - 1
        while index >= 0, words[index].runsOn {
            if subordinators.contains(words[index].key) { return false }
            index -= 1
        }
        return true
    }

    private static func contracted(_ word: String) -> Bool {
        ["'m", "'re", "'ve", "'ll"].contains { word.hasSuffix($0) }
    }

    private static func words(in line: String) -> [Word] {
        var result: [Word] = []
        var index = line.startIndex
        while index < line.endIndex {
            guard line[index].isLetter || line[index].isNumber else {
                if !line[index].isWhitespace, !result.isEmpty { result[result.count - 1].runsOn = false }
                index = line.index(after: index)
                continue
            }
            var end = index
            while end < line.endIndex {
                let next = line.index(after: end)
                let joins = "-_'’./@:".contains(line[end]) && next < line.endIndex && (line[next].isLetter || line[next].isNumber)
                guard line[end].isLetter || line[end].isNumber || joins else { break }
                end = next
            }
            let key = line[index..<end].lowercased().replacingOccurrences(of: "’", with: "'").precomposedStringWithCanonicalMapping
            // "I" and "I'm" have their capital anywhere.
            let losesCapital = result.last?.runsOn != true && key != "i" && !key.hasPrefix("i'")
            let form = losesCapital ? line[index].lowercased() + line[line.index(after: index)..<end] : line[index..<end]
            result.append(Word(range: index..<end, key: key, form: form, runsOn: true))
            index = end
        }
        return result
    }

    // MARK: - Words

    private static func set(_ words: String) -> Set<String> { Set(words.split(whereSeparator: \.isWhitespace).map(String.init)) }

    /// Never said twice on purpose, and never next to itself in a correct sentence.
    private static let doubled = set("""
        i'm you're we're they're he's she's i'll we'll you'll they'll i've we've you've they've i'd
        my your our their pra pro pras pros nas pela pelo num numa minha meu sua seu al mi su
        """)
    /// Subjects, and verbs that open a clause.
    private static let openers = set("""
        i you he she it we they it's he's she's that's there's eu você vocês ele ela eles elas nós é yo tú él ella
        nosotros ellos ellas usted ustedes es
        """)
    private static let determiners = set("""
        the a an my your his her our their this these those o os as um uma uns umas meu minha seu sua nosso nossa
        esse essa este esta el la los las un una unos unas mi tu su nuestro nuestra ese esa
        """)
    private static let prepositions = set("""
        for to with from at in on of into about de do da dos das em no na nos nas com para pra pro por pelo pela ao à
        en con del al a sobre
        """)
    private static let common = openers.union(determiners).union(prepositions).union(doubled).union(set("""
        am is are was were be been do does did have has had can could will would should may might must not don't didn't
        and or but so if when what how who that there then because
        sou está estou estava estão foi era são tem tenho tinha vai vou vamos não que e ou mas se quando como porque
        soy estoy fue son tiene tengo voy hay y pero si cuando cómo qué lo le me te
        """)).subtracting(set("on up down out over"))
    /// A word between two copies of another one makes a set phrase: "side by side", "cara a cara".
    private static let links = set("by and or nor in within e ou y u a à em en por")
    private static let nesting = set("of after before de do da dos das del depois antes después")
    private static let pairs = set("face back wall door end coast peer side head person ear eye day week month year")
    /// "thank you", the emphatic "que sí que sí", and "mais do que a que a mãe fez", "y de los de los demás".
    private static let fixed: Set<String> = [
        "thank you", "que sí", "que no", "é sim", "que sim", "que o", "que a", "que os", "que as",
        "de lo", "de la", "de los", "de las",
        // "Those who can do it do it well", "um por um por favor", "uma a uma a lista foi lida".
        "do it", "did it", "um por", "uma por", "um a", "uma a", "una por", "una a", "uno por", "uno a",
    ]
    private static let givers = set("give gives gave giving show shows showed send sends sent tell tells told ask asked buy bought teach taught")
    private static let conjunctions = set("""
        and but so because then or well okay ok yeah yes also actually basically like
        e mas então aí porque ou pois bom olha y pero entonces pues bueno
        """)
    private static let subordinators = set("""
        if when whenever what whatever where wherever who whoever which how however as than that while once until unless
        everything anything nothing something all way
        se quando que quem onde como quanto enquanto tudo caso si cuando quien donde cuanto mientras todo cómo qué
        """)
    private static let numbers = set("""
        zero one two three four five six seven eight nine ten eleven twelve thirteen fourteen fifteen sixteen seventeen
        eighteen nineteen twenty thirty forty fifty sixty seventy eighty ninety hundred thousand million
        dois duas três quatro cinco seis sete oito nove dez onze doze treze quatorze catorze quinze dezesseis dezessete
        dezoito dezenove vinte trinta quarenta cinquenta sessenta setenta oitenta noventa cem cento mil meia
        cero uno dos tres cuatro siete ocho nueve diez once trece catorce quince veinte treinta cuarenta cincuenta
        sesenta setenta ochenta noventa cien ciento
        """)
}
