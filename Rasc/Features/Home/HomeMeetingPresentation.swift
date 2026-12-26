import Foundation
import RascCore
import SwiftUI

/// Title, metadata and excerpt for rows that may be a saved meeting. Other notes are unchanged.
enum HomeMeetingPresentation {
    private static let excerptLimit = 120

    static func title(
        for note: Note,
        info: MeetingRowInfo? = nil,
        locale: Locale = .autoupdatingCurrent,
        timeZone: TimeZone = .autoupdatingCurrent
    ) -> String {
        guard note.origin == .meeting, !note.hasMeaningfulContent else { return note.displayTitle }
        return MeetingTitle.derived(
            callApp: info?.callApp, startedAt: note.createdAt, fromFile: info?.fromFile == true,
            locale: locale, timeZone: timeZone
        )
    }

    static func metadata(for info: MeetingRowInfo?) -> String? {
        info?.duration.map { MeetingHeaderFormatting.duration(Int($0.rounded())) }
    }

    /// A meeting shows how it began; any other note shows `otherwise`.
    static func excerpt(
        for note: Note,
        info: MeetingRowInfo?,
        otherwise: @autoclosure () -> String?
    ) -> String? {
        guard note.origin == .meeting else { return otherwise() }
        guard let track = info?.firstTrack, let text = info?.firstText else { return note.displayHomeExcerpt }
        let line = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !line.isEmpty else { return nil }
        let name = info?.firstName ?? (info?.fromFile == true ? nil : track.localizedName)
        let excerpt = name.map { "\($0): \(line)" } ?? line
        guard excerpt.count > excerptLimit else { return excerpt }
        return String(excerpt.prefix(excerptLimit - 1)) + "…"
    }

    /// Matches what `NoteRepository.keep` accepts: text, an image, or a meeting's transcript or notes.
    static func canKeep(_ note: Note, info: MeetingRowInfo?) -> Bool {
        note.hasMeaningfulContent || note.hasImages || (note.origin == .meeting && (info?.firstText != nil || info?.hasNotes == true))
    }
}

/// What a meeting is called outside its window, where there is no draft of the name.
extension SavedMeetingTranscript {
    var shownTitle: String { title.isEmpty ? defaultTitle : title }

    /// The two lines every copy and export of a meeting begins with.
    var heading: String { "\(shownTitle)\n\(dateLine)" }
}

extension EnvironmentValues {
    /// Loads meeting row data for the Scratchpad's Quick Search, which has no repository of its own.
    @Entry var meetingRowInfoLoader: @Sendable ([UUID]) async -> [UUID: MeetingRowInfo] = { _ in [:] }
    @Entry var meetingSnippetLoader: @Sendable ([UUID], String) async -> [UUID: String] = { _, _ in [:] }
}
