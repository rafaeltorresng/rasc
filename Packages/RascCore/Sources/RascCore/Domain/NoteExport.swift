import Foundation

public enum NoteExportScope: Equatable, Sendable {
    case selected(Set<UUID>)
    case kept
    case all
}

public struct NoteExportSnapshot: Sendable {
    public let note: Note
    public let documentRevision: Int64?
    /// `nil` for anything that is not a meeting.
    public let meeting: MeetingRecord?
    public let meetingSegments: [MeetingSegment]
    public let meetingSpeakers: MeetingSpeakers
    public let meetingNotes: String
    public let meetingMoments: [MeetingMoment]

    public init(
        note: Note,
        documentRevision: Int64?,
        meeting: MeetingRecord? = nil,
        meetingSegments: [MeetingSegment] = [],
        meetingSpeakers: MeetingSpeakers = .init(),
        meetingNotes: String = "",
        meetingMoments: [MeetingMoment] = []
    ) {
        self.note = note
        self.documentRevision = documentRevision
        self.meeting = meeting
        self.meetingSegments = meetingSegments
        self.meetingSpeakers = meetingSpeakers
        self.meetingNotes = meetingNotes
        self.meetingMoments = meetingMoments
    }
}

public enum NoteExportError: Error, Equatable {
    case empty
    case thoughtChanged
    case saveFailed
    case destinationConflict
    case invalidOutput
}
