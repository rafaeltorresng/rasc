import Foundation

/// Conservative transcript cleanup adapted from Rasc's `VoiceTranscriptSanitizer`.
/// Removes model artifacts, standalone hesitation fillers, doubled short function-word
/// stutters, and standalone pause ellipses while preserving meaning, punctuation, numbers,
/// names, and identifiers.
public enum TranscriptSanitizer {
    private static let artifactPatterns: [String] = [
        #"<\s*unk\s*>"#,
        #"\[\s*unk\s*\]"#,
        #"<\|[^|<>]+\|>"#,
        #"\[\s*blank_audio\s*\]"#,
        #"\[\s*silence\s*\]"#,
        #"\(\s*silence\s*\)"#,
    ]

    private static let stutterPattern: NSRegularExpression = {
        try! NSRegularExpression(
            pattern: #"(?<![\p{L}\p{N}'’_-])(o|a|os|as|um|uma|de|do|da|dos|das|em|e|eu|the|an|to|of|and|i|el|los|las|un|una|del|en|y|yo)(?:[ \t]+\1)+(?![\p{L}\p{N}'’_-])"#,
            options: [.caseInsensitive]
        )
    }()

    private static let hesitationPattern =
        #"^(?:u+h+m*|u+m{2,}|e+r+m+|h+m{2,}|e+h+m+|ä+h+m*|ö+h+m+|e+u+h+|é{2,}|e{2,}h+|e+h{2,}|ã+h*)$"#
    private static let interjections: Set<String> = ["um", "hm", "eh", "hã", "ahn", "hum"]
    private static let quotes = "\"'“”‘’«»`"

    public static func clean(_ raw: String) -> String {
        var stripped = raw
        for pattern in artifactPatterns {
            stripped = stripped.replacingOccurrences(
                of: pattern,
                with: "",
                options: [.regularExpression, .caseInsensitive]
            )
        }

        let normalizedNewlines = stripped
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")

        let lines = normalizedNewlines.split(separator: "\n", omittingEmptySubsequences: false).map { line in
            removingStutters(from: removingPauseMarks(from: removingHesitations(from: String(line))))
                .replacingOccurrences(of: #"[ \t]{2,}"#, with: " ", options: .regularExpression)
                .trimmingCharacters(in: CharacterSet(charactersIn: " \t"))
        }

        var collapsed: [String] = []
        collapsed.reserveCapacity(lines.count)
        for line in lines {
            if line.isEmpty, collapsed.last?.isEmpty == true {
                continue
            }
            collapsed.append(line)
        }

        return collapsed.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func removingStutters(from line: String) -> String {
        let range = NSRange(line.startIndex..., in: line)
        guard stutterPattern.firstMatch(in: line, range: range) != nil else { return line }
        return stutterPattern.stringByReplacingMatches(in: line, range: range, withTemplate: "$1")
    }

    public static func removingHesitations(from line: String) -> String {
        var words: [String] = []
        var separators = [""]
        var inWord = false
        let characters = Array(line)
        for (offset, character) in characters.enumerated() {
            let joinsWord = inWord && "-'’./@:".contains(character) && offset + 1 < characters.count
                && (characters[offset + 1].isLetter || characters[offset + 1].isNumber)
            if character.isLetter || character.isNumber || character == "_" || joinsWord {
                if !inWord { words.append("") }
                inWord = true
                words[words.count - 1].append(character)
            } else {
                if inWord { separators.append("") }
                inWord = false
                separators[separators.count - 1].append(character)
            }
        }
        if inWord { separators.append("") }
        guard !words.isEmpty else { return line }

        var index = 0
        while index < words.count {
            let word = words[index]
            let key = word.lowercased().precomposedStringWithCanonicalMapping
            let before = separators[index]
            let after = separators[index + 1]
            var left = index == 0 ? Substring(before) : Substring(before.reversed().drop(while: \.isWhitespace).reversed())
            var right = after.drop(while: \.isWhitespace)
            let followedByPause = right.hasPrefix(",") || right.hasPrefix("…") || right.hasPrefix("...")
            while let mark = [",", "…", "..."].first(where: { right.hasPrefix($0) }) {
                right = right.dropFirst(mark.count).drop(while: \.isWhitespace)
            }
            let sentenceStart = index == 0 || left.last.map { ".!?".contains($0) } == true
            let setOff = (index == 0 || left.last.map { ",;:.!?…".contains($0) } == true) && followedByPause
            let nextWord = index + 1 < words.count ? words[index + 1].lowercased() : ""
            let quoted = before.last.map { quotes.contains($0) } == true || after.first.map { quotes.contains($0) } == true
            let isHesitation = key.range(of: hesitationPattern, options: .regularExpression) != nil
                || (interjections.contains(key) && setOff && !(key == "um" && ["dois", "duas"].contains(nextWord)))
            guard isHesitation, !quoted else {
                index += 1
                continue
            }

            if let mark = right.first, ".!?".contains(mark) {
                if sentenceStart {
                    right = right.dropFirst().drop(while: \.isWhitespace)
                } else if left.last == "," {
                    left = left.dropLast()
                }
            }
            var joined = String(left + right)
            if index > 0, index + 1 < words.count, joined.last?.isWhitespace != true {
                joined += " "
            }
            if sentenceStart, word.first?.isUppercase == true, index + 1 < words.count,
               words[index + 1] == nextWord, let first = nextWord.first {
                words[index + 1] = first.uppercased() + nextWord.dropFirst()
            }
            words.remove(at: index)
            separators[index] = joined
            separators.remove(at: index + 1)
        }

        var result = separators[0]
        for (word, separator) in zip(words, separators.dropFirst()) {
            result += word + separator
        }
        return result
    }

    private static func removingPauseMarks(from line: String) -> String {
        guard line.contains("…") || line.contains("...") else { return line }
        let characters = Array(line)
        guard quotesAreBalanced(characters) else { return line }

        var result = ""
        result.reserveCapacity(characters.count)
        var stack: [Character] = []
        var index = 0
        while index < characters.count {
            if stack.isEmpty, let next = pauseRunEnd(characters, from: index) {
                if next == characters.count {
                    while let last = result.last, last.isWhitespace { result.removeLast() }
                    break
                }
                let letter = characters[next]
                if letter.isLetter {
                    while let last = result.last, last.isWhitespace { result.removeLast() }
                    if !result.isEmpty { result.append(" ") }
                    index = next
                    continue
                }
            }
            guard applyQuote(characters, index, &stack) else { return line }
            result.append(characters[index])
            index += 1
        }
        return result
    }

    private static func pauseRunEnd(_ characters: [Character], from index: Int) -> Int? {
        guard let length = pauseMarkLength(characters, at: index),
              !pauseMarkIsKept(characters, index, length) else { return nil }
        var cursor = index + length
        while true {
            let next = nextNonWhitespace(characters, from: cursor)
            guard next < characters.count,
                  let mark = pauseMarkLength(characters, at: next),
                  !pauseMarkIsKept(characters, next, mark) else {
                return next
            }
            cursor = next + mark
        }
    }

    private static func pauseMarkLength(_ characters: [Character], at index: Int) -> Int? {
        if characters[index] == "…" {
            if index > 0, characters[index - 1] == "." || characters[index - 1] == "…" { return nil }
            if index + 1 < characters.count, characters[index + 1] == "." || characters[index + 1] == "…" { return nil }
            return 1
        }
        guard index + 2 < characters.count,
              characters[index] == ".",
              characters[index + 1] == ".",
              characters[index + 2] == ".",
              index == 0 || characters[index - 1] != ".",
              index + 3 == characters.count || characters[index + 3] != "." else {
            return nil
        }
        return 3
    }

    private static func pauseMarkIsKept(_ characters: [Character], _ index: Int, _ length: Int) -> Bool {
        let end = index + length
        let before = index > 0 ? characters[index - 1] : nil
        let after = end < characters.count ? characters[end] : nil
        if let before, let after, !before.isWhitespace, !after.isWhitespace {
            return true
        }
        if let before, before == "/" || before == "\\" { return true }
        if let after, after == "/" || after == "\\" { return true }
        return false
    }

    private static func nextNonWhitespace(_ characters: [Character], from index: Int) -> Int {
        var next = index
        while next < characters.count, characters[next].isWhitespace {
            next += 1
        }
        return next
    }

    private static func quotesAreBalanced(_ characters: [Character]) -> Bool {
        var stack: [Character] = []
        for index in characters.indices {
            if !applyQuote(characters, index, &stack) { return false }
        }
        return stack.isEmpty
    }

    @discardableResult
    private static func applyQuote(_ characters: [Character], _ index: Int, _ stack: inout [Character]) -> Bool {
        switch characters[index] {
        case "\"", "`":
            let character = characters[index]
            if stack.last == character { stack.removeLast() } else { stack.append(character) }
        case "“":
            stack.append("“")
        case "”":
            guard stack.last == "“" else { return false }
            stack.removeLast()
        case "«":
            stack.append("«")
        case "»":
            guard stack.last == "«" else { return false }
            stack.removeLast()
        case "‘":
            stack.append("‘")
        case "’":
            if isApostrophe(characters, index, stack) { break }
            if stack.last == "‘" || stack.last == "’" { stack.removeLast() } else { stack.append("’") }
        case "'":
            if isApostrophe(characters, index, stack) { break }
            if stack.last == "'" { stack.removeLast() } else { stack.append("'") }
        default:
            break
        }
        return true
    }

    private static func isApostrophe(_ characters: [Character], _ index: Int, _ stack: [Character]) -> Bool {
        let character = characters[index]
        let precededByLetter = index > 0 && characters[index - 1].isLetter
        let followedByLetter = index + 1 < characters.count && characters[index + 1].isLetter
        if precededByLetter, followedByLetter { return true }
        if character == "'", stack.last == "'" { return false }
        if character == "’", stack.last == "‘" || stack.last == "’" { return false }
        return precededByLetter
    }
}
