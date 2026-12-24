import Foundation

/// Some of the person's own notes, with the exact words said around the time they were written.
/// Made only of what is in the notes and the transcript, so it cannot say anything nobody said.
public struct MeetingMoment: Equatable, Identifiable, Sendable {
    public struct Note: Equatable, Sendable {
        /// Which line of the notes this is.
        public let line: Int
        /// The line without the dash or bullet it may start with.
        public let text: String
        public let timeMs: Int64
    }

    public var notes: [Note]
    /// Empty when nobody was speaking.
    public let turns: [MeetingTurn]

    public var id: Int { notes[0].line }
}

public enum MeetingMoments {
    static let beforeMs: Int64 = 25_000
    static let afterMs: Int64 = 10_000
    /// How much further back to go for the start of the paragraph, and on for the end of the sentence.
    static let reachBackMs: Int64 = 10_000
    static let reachOnMs: Int64 = 15_000
    /// A note can be written in the silence after what it is about.
    static let silenceMs: Int64 = 60_000
    /// The same voice carrying on after a longer pause has started something new.
    static let sentencePauseMs: Int64 = 3_000

    /// One for each note with a time, in the order they were written. Notes written over the same words share
    /// them, and no line of the transcript is shown twice.
    public static func moments(for notes: MeetingNotes, in segments: [MeetingSegment]) -> [MeetingMoment] {
        let lines = MeetingNotes.lines(of: notes.text)
        let marks = zip(lines, notes.times).enumerated().compactMap { index, line -> MeetingMoment.Note? in
            guard let time = line.1, let text = withoutBullet(line.0.text) else { return nil }
            return .init(line: index, text: text, timeMs: time)
        }.sorted { ($0.timeMs, $0.line) < ($1.timeMs, $1.line) }
        guard !marks.isEmpty else { return [] }

        let said = segments.filter { !$0.text.allSatisfy(\.isWhitespace) }
        var groups: [(notes: [MeetingMoment.Note], words: ClosedRange<Int>?)] = []
        for mark in marks {
            let words = words(around: mark.timeMs, in: said)
            if let shown = groups.last?.words, let words {
                let wasWrittenOverThem = mark.timeMs <= said[shown].map(\.endMs).max() ?? 0
                if wasWrittenOverThem || words.upperBound <= shown.upperBound {
                    groups[groups.count - 1].notes.append(mark)
                    groups[groups.count - 1].words = shown.lowerBound...max(shown.upperBound, words.upperBound)
                } else {
                    groups.append(([mark], max(words.lowerBound, shown.upperBound + 1)...words.upperBound))
                }
            } else {
                groups.append(([mark], words))
            }
        }
        return groups.map { group in
            MeetingMoment(notes: group.notes, turns: group.words.map { MeetingTranscriptFormatter.turns(for: Array(said[$0])) } ?? [])
        }
    }

    /// An unbroken run of the transcript, so nothing said in between is left out.
    static func words(around timeMs: Int64, in said: [MeetingSegment]) -> ClosedRange<Int>? {
        let from = timeMs - beforeMs
        let to = timeMs + afterMs
        guard let first = said.firstIndex(where: { $0.endMs > from && $0.startMs < to }),
              let last = said.lastIndex(where: { $0.endMs > from && $0.startMs < to })
        else {
            return said.lastIndex { $0.endMs <= timeMs && $0.endMs >= timeMs - silenceMs }.map { $0...$0 }
        }

        let earliest = said[...first].firstIndex { $0.startMs >= from - reachBackMs } ?? first
        let paragraph = (earliest...max(earliest, first)).first { startsTurn($0, in: said) && isOneTurn($0...first, in: said) }
        let sentence = (min(earliest, first)...first).last { startsSentence($0, in: said) }
        let start = min(paragraph ?? sentence ?? first, first)

        let latest = said[last...].lastIndex { $0.startMs <= to + reachOnMs } ?? last
        let end = (last...latest).first { endsSentence($0, from: start, in: said) } ?? last
        return start...end
    }

    private static func isOneTurn(_ range: ClosedRange<Int>, in said: [MeetingSegment]) -> Bool {
        MeetingTranscriptFormatter.turns(for: Array(said[range])).count == 1
    }

    private static func startsTurn(_ index: Int, in said: [MeetingSegment]) -> Bool {
        guard index > 0 else { return true }
        let before = said[index - 1]
        return before.track != said[index].track || before.speaker != said[index].speaker
    }

    private static func startsSentence(_ index: Int, in said: [MeetingSegment]) -> Bool {
        guard let before = said[..<index].lastIndex(where: { $0.track == said[index].track }) else { return true }
        return !carriesOn(before, in: said)
    }

    /// Whether everyone heard since `start` has finished what they were saying.
    private static func endsSentence(_ index: Int, from start: Int, in said: [MeetingSegment]) -> Bool {
        MeetingTrack.allCases.allSatisfy { track in
            said[start...index].lastIndex { $0.track == track }.map { !carriesOn($0, in: said) } ?? true
        }
    }

    /// Whether the same voice goes on with the sentence in its next line.
    private static func carriesOn(_ index: Int, in said: [MeetingSegment]) -> Bool {
        let closing = CharacterSet(charactersIn: "\"'”’»)]").union(.whitespacesAndNewlines)
        let text = said[index].text.trimmingCharacters(in: closing)
        if let last = text.last, ".!?…。？！".contains(last) { return false }
        guard let next = said[(index + 1)...].first(where: { $0.track == said[index].track }) else { return false }
        return next.startMs - said[index].endMs <= sentencePauseMs
    }

    /// `nil` for a line that is only a bullet, still waiting for its words.
    static func withoutBullet(_ line: String) -> String? {
        var text = line.trimmingCharacters(in: .whitespaces)
        if let first = text.first, "-*•–—".contains(first), text.dropFirst().first?.isWhitespace ?? true {
            text = text.dropFirst().trimmingCharacters(in: .whitespaces)
        }
        return text.isEmpty ? nil : text
    }

    // MARK: - Text

    static func plainText(for moments: [MeetingMoment], speakers: MeetingSpeakers = .init()) -> String {
        text(for: moments, speakers: speakers, heading: "")
    }

    static func markdown(for moments: [MeetingMoment], speakers: MeetingSpeakers = .init()) -> String {
        text(for: moments, speakers: speakers, heading: "### ")
    }

    private static func text(for moments: [MeetingMoment], speakers: MeetingSpeakers, heading: String) -> String {
        moments.map { moment in
            let notes = moment.notes.map {
                "\(heading)\(MeetingTranscriptFormatter.formatTimestamp(milliseconds: $0.timeMs)) — \($0.text)"
            }
            let words = moment.turns.map { MeetingTranscriptFormatter.formatTurn($0, speakers: speakers) }
            return ([notes.joined(separator: "\n")] + words).joined(separator: "\n\n")
        }.joined(separator: "\n\n")
    }
}
