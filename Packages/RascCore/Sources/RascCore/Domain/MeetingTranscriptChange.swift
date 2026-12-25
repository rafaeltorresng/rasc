import Foundation

/// A correction to a saved transcript that can be taken back exactly: the lines before it and after it.
/// A line that is in `before` alone is removed, one in `after` alone is put back.
public struct MeetingTranscriptChange: Equatable, Sendable {
    public let noteID: UUID
    public let before: [MeetingSegment]
    public let after: [MeetingSegment]

    public var reversed: Self { Self(noteID: noteID, before: after, after: before) }

    public static func removing(_ segmentIDs: [Int64], from segments: [MeetingSegment]) -> Self? {
        let removed = segments.filter { segment in segment.id.map(segmentIDs.contains) ?? false }
        guard let noteID = removed.first?.noteID else { return nil }
        return Self(noteID: noteID, before: removed, after: [])
    }

    /// `nil` when there is nothing to correct.
    public static func correcting(_ heard: String, to spelling: String, in segments: [MeetingSegment]) -> Self? {
        let spelling = spelling.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !spelling.isEmpty, let word = MeetingWord(heard) else { return nil }
        var before: [MeetingSegment] = []
        var after: [MeetingSegment] = []
        for segment in segments where segment.id != nil {
            let text = word.replaced(by: spelling, in: segment.text)
            guard text != segment.text else { continue }
            before.append(segment)
            after.append(MeetingSegment(
                id: segment.id, noteID: segment.noteID, track: segment.track,
                startMs: segment.startMs, endMs: segment.endMs, text: text, speaker: segment.speaker
            ))
        }
        guard let noteID = before.first?.noteID else { return nil }
        return Self(noteID: noteID, before: before, after: after)
    }
}

/// A word or phrase as it was heard, found only where it stands whole: "Ana" is not in "Banana".
/// One written with a capital is a name, so "Mark" leaves "mark" alone. Accents always count.
public struct MeetingWord {
    private let expression: NSRegularExpression

    private static let letter = "[\\p{L}\\p{M}\\p{N}_]"

    public init?(_ heard: String) {
        let words = heard.split(whereSeparator: \.isWhitespace)
        guard !words.isEmpty else { return nil }
        let isLowercase = !heard.contains(where: \.isUppercase)
        let pattern = words.map { NSRegularExpression.escapedPattern(for: String($0)) }.joined(separator: "\\s+")
        guard let expression = try? NSRegularExpression(
            pattern: "(?<!\(Self.letter))\(pattern)(?!\(Self.letter))", options: isLowercase ? .caseInsensitive : []
        ) else { return nil }
        self.expression = expression
    }

    public func count(in texts: some Sequence<String>) -> Int { texts.reduce(0) { $0 + matches(in: $1).count } }

    func replaced(by spelling: String, in text: String) -> String {
        let result = NSMutableString(string: text)
        let isCommonWord = !spelling.contains(where: \.isUppercase)
        for range in matches(in: text).reversed() {
            // A common word takes the capital of the one it replaces, unless the capital is what was wrong.
            let heard = result.substring(with: range)
            let opens = isCommonWord && heard.first?.isUppercase == true && heard.lowercased() != spelling
            result.replaceCharacters(in: range, with: opens ? spelling.prefix(1).uppercased() + spelling.dropFirst() : spelling)
        }
        return result as String
    }

    private func matches(in text: String) -> [NSRange] {
        expression.matches(in: text, range: NSRange(location: 0, length: text.utf16.count)).map(\.range)
    }

    /// The whole words a selection touches.
    public static func wholeWords(around range: NSRange, in text: String) -> NSRange {
        guard range.length > 0, let selected = Range(range, in: text) else { return range }
        func joins(_ character: Character) -> Bool { character.isLetter || character.isNumber || character == "_" }
        var (lower, upper) = (selected.lowerBound, selected.upperBound)
        if joins(text[lower]) {
            while lower > text.startIndex, joins(text[text.index(before: lower)]) { lower = text.index(before: lower) }
        }
        if joins(text[text.index(before: upper)]) {
            while upper < text.endIndex, joins(text[upper]) { upper = text.index(after: upper) }
        }
        return NSRange(lower..<upper, in: text)
    }
}
