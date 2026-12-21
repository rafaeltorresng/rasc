import Foundation
import RascCore
import SwiftUI

/// Title, metadata and excerpt for rows that may be a saved meeting. Other notes are unchanged.
enum HomeMeetingPresentation {
    private static let excerptLimit = 120

    static func title(
        for note: Note,
        locale: Locale = .autoupdatingCurrent,
        timeZone: TimeZone = .autoupdatingCurrent
    ) -> String {
        guard isUntypedMeeting(note) else { return note.displayTitle }
        var style = Date.FormatStyle(date: .abbreviated, time: .shortened, locale: locale)
        style.timeZone = timeZone
        return "Meeting, \(note.createdAt.formatted(style))"
    }

    static func metadata(for info: MeetingRowInfo?) -> String? {
        info?.duration.map { MeetingHeaderFormatting.metadata(durationSeconds: Int($0.rounded())) }
    }

    /// A meeting without typed notes shows its first transcript line; any other note shows `otherwise`.
    static func excerpt(
        for note: Note,
        info: MeetingRowInfo?,
        otherwise: @autoclosure () -> String?
    ) -> String? {
        guard isUntypedMeeting(note) else { return otherwise() }
        guard let track = info?.firstTrack, let text = info?.firstText else { return nil }
        let line = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !line.isEmpty else { return nil }
        let excerpt = "\(track.displayName): \(line)"
        guard excerpt.count > excerptLimit else { return excerpt }
        return String(excerpt.prefix(excerptLimit - 1)) + "…"
    }

    /// Matches what `NoteRepository.keep` accepts: text, an image, or a meeting's transcript.
    static func canKeep(_ note: Note, info: MeetingRowInfo?) -> Bool {
        note.hasMeaningfulContent || note.hasImages || (note.origin == .meeting && info?.firstText != nil)
    }

    private static func isUntypedMeeting(_ note: Note) -> Bool {
        note.origin == .meeting && !note.hasMeaningfulContent
    }
}

extension EnvironmentValues {
    /// Loads meeting row data for the Scratchpad's Quick Search, which has no repository of its own.
    @Entry var meetingRowInfoLoader: @Sendable ([UUID]) async -> [UUID: MeetingRowInfo] = { _ in [:] }
    @Entry var meetingSnippetLoader: @Sendable ([UUID], String) async -> [UUID: String] = { _, _ in [:] }
}
