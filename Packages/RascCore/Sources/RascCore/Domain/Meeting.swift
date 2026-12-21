import Foundation
import GRDB

public struct MeetingRecord: Codable, Equatable, FetchableRecord, PersistableRecord, Sendable {
    public static let databaseTableName = "meetings"

    public let noteID: UUID
    public let startedAt: Date
    public var endedAt: Date?

    public init(noteID: UUID, startedAt: Date, endedAt: Date? = nil) {
        self.noteID = noteID
        self.startedAt = startedAt
        self.endedAt = endedAt
    }

    public var duration: TimeInterval? {
        guard let endedAt else { return nil }
        return max(0, endedAt.timeIntervalSince(startedAt))
    }

    public enum Columns: String, ColumnExpression {
        case noteID = "note_id"
        case startedAt = "started_at"
        case endedAt = "ended_at"
    }

    private enum CodingKeys: String, CodingKey {
        case noteID = "note_id"
        case startedAt = "started_at"
        case endedAt = "ended_at"
    }
}

public enum MeetingTrack: String, Codable, Equatable, Sendable, CaseIterable {
    case you
    case others

    public var displayName: String {
        switch self {
        case .you: "You"
        case .others: "Others"
        }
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

    public init(
        id: Int64? = nil,
        noteID: UUID,
        track: MeetingTrack,
        startMs: Int64,
        endMs: Int64,
        text: String
    ) {
        self.id = id
        self.noteID = noteID
        self.track = track
        self.startMs = startMs
        self.endMs = endMs
        self.text = text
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
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case noteID = "note_id"
        case track
        case startMs = "start_ms"
        case endMs = "end_ms"
        case text
    }
}

/// What a meeting's list row needs beyond its note: duration and the first transcript line.
public struct MeetingRowInfo: Equatable, Sendable {
    /// `nil` while the meeting has no recorded end.
    public let duration: TimeInterval?
    public let firstTrack: MeetingTrack?
    public let firstText: String?

    public init(duration: TimeInterval?, firstTrack: MeetingTrack? = nil, firstText: String? = nil) {
        self.duration = duration
        self.firstTrack = firstTrack
        self.firstText = firstText
    }
}

public enum MeetingTranscriptFormatter {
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
        let singleLine = segment.text
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        return "\(segment.track.displayName) \(formatTimestamp(milliseconds: segment.startMs)) — \(singleLine)"
    }

    public static func markdownSection(for segments: [MeetingSegment]) -> String {
        guard !segments.isEmpty else { return "" }
        let lines = segments.map(formatLine).joined(separator: "\n")
        return "## Transcript\n\n\(lines)"
    }

    /// Returns a copy of `noteText` with a `## Transcript` section appended when
    /// `segments` is non-empty. Non-meeting text (`segments.isEmpty`) is returned verbatim.
    public static func appendingMarkdownSection(to noteText: String, segments: [MeetingSegment]) -> String {
        guard !segments.isEmpty else { return noteText }
        let section = markdownSection(for: segments)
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
    public static func searchSnippet(for segment: MeetingSegment, matching query: String) -> String {
        let prefix = "\(segment.track.displayName) \(formatTimestamp(milliseconds: segment.startMs)) — "
        let content = segment.text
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
