import Foundation
import GRDB

public struct RefinementRevision: Codable, Equatable, FetchableRecord, PersistableRecord, Sendable {
    static public let databaseTableName = "refinement_revisions"

    public let id: UUID
    public let noteID: UUID
    public let beforeContent: String
    public let afterContent: String
    public let provider: String
    public let modelIdentifier: String
    public let promptVersion: String
    public let createdAt: Date

    private enum CodingKeys: String, CodingKey {
        case id
        case noteID = "note_id"
        case beforeContent = "before_content"
        case afterContent = "after_content"
        case provider
        case modelIdentifier = "model_identifier"
        case promptVersion = "prompt_version"
        case createdAt = "created_at"
    }
}
