import Foundation
import GRDB

public struct MeetingRecord: Codable, Equatable, FetchableRecord, PersistableRecord, Sendable {
    public static let databaseTableName = "meetings"

    public let noteID: UUID
    public let startedAt: Date
    public var endedAt: Date?
    /// What the person typed during or after the meeting. Theirs alone: never mixed into the transcript.
    public var notes: String
    /// The app the call was in, when Rasc knows it. Names a meeting nobody has named.
    public var callApp: String?
    /// The transcript of an audio or video file, not of a call: one voice, and no name for it until given one.
    public var fromFile: Bool

    public init(
        noteID: UUID, startedAt: Date, endedAt: Date? = nil, notes: String = "", callApp: String? = nil,
        fromFile: Bool = false
    ) {
        self.noteID = noteID
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.notes = notes
        self.callApp = callApp
        self.fromFile = fromFile
    }

    public var duration: TimeInterval? {
        guard let endedAt else { return nil }
        return max(0, endedAt.timeIntervalSince(startedAt))
    }

    public enum Columns: String, ColumnExpression {
        case noteID = "note_id"
        case startedAt = "started_at"
        case endedAt = "ended_at"
        case notes
        case callApp = "call_app"
        case fromFile = "from_file"
    }

    private enum CodingKeys: String, CodingKey {
        case noteID = "note_id"
        case startedAt = "started_at"
        case endedAt = "ended_at"
        case notes
        case callApp = "call_app"
        case fromFile = "from_file"
    }
}

public enum MeetingTrack: String, Codable, Equatable, Sendable, CaseIterable {
    case you
    case others

    /// The label on screen and in copied and exported transcripts, in the interface language.
    public var displayName: String {
        switch self {
        case .you: String(localized: "You", comment: "Speaker label for the person using this Mac")
        case .others: String(localized: "Others", comment: "Speaker label for everyone else in the call")
        }
    }
}

/// Who is who in one meeting. `You` is always you; everyone else is one voice called Others until they are
/// told apart or given a name.
public struct MeetingSpeakers: Equatable, Sendable {
    /// The whole other side of the call, before or without telling voices apart.
    public static let everyoneElse = 0
    public static let longestName = 60

    public var names: [Int: String]
    /// A transcribed file has one voice: nothing is shown for it until it is given a name.
    public var isSingleVoice: Bool

    public init(names: [Int: String] = [:], isSingleVoice: Bool = false) {
        self.names = names
        self.isSingleVoice = isSingleVoice
    }

    public func name(of track: MeetingTrack, speaker: Int?) -> String {
        guard track == .others else { return track.displayName }
        let speaker = speaker ?? Self.everyoneElse
        // A voice told apart from the others always carries a name; without one it is one of the others.
        return names[speaker] ?? (isSingleVoice ? "" : track.displayName)
    }

    public static func normalizedName(_ raw: String) -> String? {
        let name = String(raw.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(longestName))
        return name.isEmpty ? nil : name
    }
}

public struct MeetingSegment: Codable, Equatable, Identifiable, FetchableRecord, MutablePersistableRecord, Sendable {
    public static let databaseTableName = "meeting_segments"

    public var id: Int64?
    public let noteID: UUID
    public let track: MeetingTrack
    public let startMs: Int64
    public let endMs: Int64
    public let text: String
    /// Which voice on the others' side, from 1. `nil` when voices were not told apart.
    public var speaker: Int?

    public init(
        id: Int64? = nil,
        noteID: UUID,
        track: MeetingTrack,
        startMs: Int64,
        endMs: Int64,
        text: String,
        speaker: Int? = nil
    ) {
        self.id = id
        self.noteID = noteID
        self.track = track
        self.startMs = startMs
        self.endMs = endMs
        self.text = text
        self.speaker = speaker
    }

    public mutating func didInsert(_ inserted: InsertionSuccess) {
        id = inserted.rowID
    }

    public var formattedTimestamp: String {
        MeetingTranscriptFormatter.formatTimestamp(milliseconds: startMs)
    }

    public var formattedLine: String {
        MeetingTranscriptFormatter.formatLine(self)
    }

    public enum Columns: String, ColumnExpression {
        case id
        case noteID = "note_id"
        case track
        case startMs = "start_ms"
        case endMs = "end_ms"
        case text
        case speaker
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case noteID = "note_id"
        case track
        case startMs = "start_ms"
        case endMs = "end_ms"
        case text
        case speaker
    }
}

/// What a meeting's list row needs beyond its note: duration and the first transcript line.
public struct MeetingRowInfo: Equatable, Sendable {
    /// `nil` while the meeting has no recorded end.
    public let duration: TimeInterval?
    public let firstTrack: MeetingTrack?
    public let firstText: String?
    public let callApp: String?
    /// The name given to whoever spoke first, when there is one.
    public let firstName: String?
    /// Whether the person wrote something about the meeting.
    public let hasNotes: Bool
    public let fromFile: Bool

    public init(
        duration: TimeInterval?, firstTrack: MeetingTrack? = nil, firstText: String? = nil, callApp: String? = nil,
        firstName: String? = nil, hasNotes: Bool = false, fromFile: Bool = false
    ) {
        self.duration = duration
        self.firstTrack = firstTrack
        self.firstText = firstText
        self.callApp = callApp
        self.firstName = firstName
        self.hasNotes = hasNotes
        self.fromFile = fromFile
    }
}

/// One person speaking without interruption: consecutive segments read as a single paragraph.
public struct MeetingTurn: Equatable, Identifiable, Sendable {
    /// Who started speaking and when, so a line that arrives late does not rename the turns after it.
    public struct ID: Hashable, Sendable {
        let track: MeetingTrack
        let startMs: Int64
        /// Tells apart two turns of one track that start at the same moment.
        let repeated: Int
    }

    public let id: ID
    public let track: MeetingTrack
    public var speaker: Int?
    public let startMs: Int64
    public var endMs: Int64
    public var text: String
    /// Words of a sentence that has not ended. Only on screen while the meeting runs.
    public var saying = ""
    /// The saved lines this paragraph is made of.
    public var segmentIDs: [Int64] = []
}

public enum MeetingTranscriptFormatter {
    /// A long monologue still starts a new paragraph now and then, so its times stay useful.
    public static let longestTurnMs: Int64 = 60_000

    public static func turns(for segments: [MeetingSegment]) -> [MeetingTurn] {
        var turns: [MeetingTurn] = []
        for segment in segments {
            let text = singleLine(segment.text)
            guard !text.isEmpty else { continue }
            if var last = turns.last, last.track == segment.track, last.speaker == segment.speaker, segment.startMs - last.startMs < longestTurnMs {
                last.text += " " + text
                last.endMs = max(last.endMs, segment.endMs)
                if let id = segment.id { last.segmentIDs.append(id) }
                turns[turns.count - 1] = last
            } else {
                let repeated = turns.reversed().prefix { $0.startMs == segment.startMs }.count { $0.track == segment.track }
                let id = MeetingTurn.ID(track: segment.track, startMs: segment.startMs, repeated: repeated)
                turns.append(MeetingTurn(
                    id: id, track: segment.track, speaker: segment.speaker, startMs: segment.startMs,
                    endMs: segment.endMs, text: text, segmentIDs: segment.id.map { [$0] } ?? []
                ))
            }
        }
        return turns
    }

    /// The transcript as plain text, one paragraph per turn, ready to paste anywhere.
    public static func plainText(for segments: [MeetingSegment], speakers: MeetingSpeakers = .init()) -> String {
        turns(for: segments).map { formatTurn($0, speakers: speakers) }.joined(separator: "\n\n")
    }

    /// The moments as plain text: each note, then the words around it.
    public static func plainText(for moments: [MeetingMoment], speakers: MeetingSpeakers = .init()) -> String {
        MeetingMoments.plainText(for: moments, speakers: speakers)
    }

    static func formatTurn(_ turn: MeetingTurn, speakers: MeetingSpeakers) -> String {
        linePrefix(speakers.name(of: turn.track, speaker: turn.speaker), at: turn.startMs) + turn.text
    }

    /// "Marina 00:04 — ", or "00:04 — " for a voice with nothing to call it.
    private static func linePrefix(_ name: String, at milliseconds: Int64) -> String {
        linePrefix(name, time: formatTimestamp(milliseconds: milliseconds))
    }

    private static func linePrefix(_ name: String, time: String) -> String {
        "\(name.isEmpty ? "" : name + " ")\(time) — "
    }

    private static func singleLine(_ text: String) -> String {
        text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    public static func formatTimestamp(milliseconds: Int64) -> String {
        let totalSeconds = max(0, milliseconds) / 1000
        let hours = totalSeconds / 3600
        let minutes = (totalSeconds % 3600) / 60
        let seconds = totalSeconds % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, seconds)
        }
        return String(format: "%02d:%02d", minutes, seconds)
    }

    public static func formatLine(_ segment: MeetingSegment) -> String {
        "\(segment.track.displayName) \(formatTimestamp(milliseconds: segment.startMs)) — \(singleLine(segment.text))"
    }

    /// What the person typed, then what was said around each note, then all of it. Any may be missing.
    public static func markdownSection(
        for segments: [MeetingSegment], speakers: MeetingSpeakers = .init(), notes: String = "", moments: [MeetingMoment] = []
    ) -> String {
        let notes = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        var sections: [String] = []
        if !notes.isEmpty { sections.append("## \(String(localized: "Notes", comment: "Heading in an exported meeting"))\n\n\(notes)") }
        if !moments.isEmpty { sections.append("## \(String(localized: "Moments", comment: "Heading in an exported meeting"))\n\n\(MeetingMoments.markdown(for: moments, speakers: speakers))") }
        if !segments.isEmpty { sections.append("## \(String(localized: "Transcript", comment: "Heading in an exported meeting"))\n\n\(plainText(for: segments, speakers: speakers))") }
        return sections.joined(separator: "\n\n")
    }

    /// Returns `noteText` with the meeting's own notes and transcript after it. Text that is not from a
    /// meeting is returned verbatim.
    public static func appendingMarkdownSection(
        to noteText: String, segments: [MeetingSegment], speakers: MeetingSpeakers = .init(), notes: String = "",
        moments: [MeetingMoment] = []
    ) -> String {
        let section = markdownSection(for: segments, speakers: speakers, notes: notes, moments: moments)
        guard !section.isEmpty else { return noteText }
        if noteText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return section
        }
        return noteText + separatorBeforeSection(after: noteText) + section
    }

    /// Leading newline separator needed before appending `## Transcript` after `noteText`.
    public static func separatorBeforeSection(after noteText: String) -> String {
        if noteText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return ""
        }
        if noteText.hasSuffix("\n\n") || noteText.hasSuffix("\r\n\r\n") {
            return ""
        }
        if noteText.hasSuffix("\n") {
            return "\n"
        }
        return "\n\n"
    }

    /// Builds a search snippet around the matched query terms in `segment`.
    public static func searchSnippet(
        for segment: MeetingSegment, matching query: String, speakers: MeetingSpeakers = .init()
    ) -> String {
        let name = speakers.name(of: segment.track, speaker: segment.speaker)
        // The time as the transcript window writes it (0:34). Exports keep two digits of minutes.
        var time = formatTimestamp(milliseconds: segment.startMs)
        if time.hasPrefix("0") { time.removeFirst() }
        return searchSnippet(in: segment.text, matching: query, prefix: linePrefix(name, time: time))
    }

    static func searchSnippet(in content: String, matching query: String, prefix: String) -> String {
        let terms = query.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        let matches = terms.compactMap { term in
            content.range(of: term, options: [.caseInsensitive, .diacriticInsensitive])
        }
        guard let match = matches.first else {
            let trimmed = content.replacingOccurrences(of: "\n", with: " ")
            if trimmed.count <= 120 { return prefix + trimmed }
            return prefix + String(trimmed.prefix(119)) + "…"
        }

        let start = wordWindowStart(in: content, at: match.lowerBound, offsetBeforeMatch: 32)
        let end = wordWindowEnd(in: content, startingAt: start, includingMatchUpTo: match.upperBound, maxLength: 120)
        let excerpt = String(content[start..<end]).replacingOccurrences(of: "\n", with: " ")
        let leading = start > content.startIndex ? "…" : ""
        let trailing = end < content.endIndex ? "…" : ""
        return prefix + leading + excerpt + trailing
    }

    private static func wordWindowStart(
        in content: String,
        at lowerBound: String.Index,
        offsetBeforeMatch: Int
    ) -> String.Index {
        let rawStartOffset = max(0, content.distance(from: content.startIndex, to: lowerBound) - offsetBeforeMatch)
        let rawStart = content.index(content.startIndex, offsetBy: rawStartOffset)
        if rawStart == content.startIndex || content[content.index(before: rawStart)].isWhitespace {
            return rawStart
        }
        var i = rawStart
        while i < content.endIndex, !content[i].isWhitespace {
            i = content.index(after: i)
        }
        while i < content.endIndex, content[i].isWhitespace {
            i = content.index(after: i)
        }
        if i <= lowerBound {
            return i
        }
        var wordStart = lowerBound
        while wordStart > content.startIndex {
            let previous = content.index(before: wordStart)
            if content[previous].isWhitespace { break }
            wordStart = previous
        }
        return wordStart
    }

    private static func wordWindowEnd(
        in content: String,
        startingAt start: String.Index,
        includingMatchUpTo matchEnd: String.Index,
        maxLength: Int
    ) -> String.Index {
        guard let hardEnd = content.index(start, offsetBy: maxLength, limitedBy: content.endIndex) else {
            return content.endIndex
        }
        guard hardEnd < content.endIndex else { return content.endIndex }
        var i = hardEnd
        while i > start {
            let previous = content.index(before: i)
            if content[previous].isWhitespace, previous >= matchEnd {
                return previous
            }
            i = previous
        }
        return hardEnd
    }
}
