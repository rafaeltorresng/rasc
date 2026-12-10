import Foundation

public enum NoteExportScope: Equatable, Sendable {
    case selected(Set<UUID>)
    case kept
    case all
}

public struct NoteExportSnapshot: Sendable {
    public let note: Note
    public let documentRevision: Int64?
}

public enum NoteExportError: Error, Equatable {
    case empty
    case thoughtChanged
    case saveFailed
    case destinationConflict
    case invalidOutput
}
