import Foundation
import GRDB

/// A name or term the user wants Voice to spell their way (Settings → Voice → Custom Words),
/// with an optional "sounds like" spelling for when the recognizer keeps hearing something else.
/// User content: stored only in the local notes database, never in preferences or logs.
public struct VoiceCustomWord: Codable, Equatable, Identifiable, FetchableRecord, PersistableRecord, Sendable {
    public static let databaseTableName = "voice_custom_words"
    public static let maximumCount = 200
    public static let maximumLength = 60

    public let id: UUID
    public let term: String
    public let alias: String?
    public let createdAt: Date

    public init(id: UUID, term: String, alias: String?, createdAt: Date) {
        self.id = id
        self.term = term
        self.alias = alias
        self.createdAt = createdAt
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case term
        case alias
        case createdAt = "created_at"
    }

    public enum Problem: Error, Equatable {
        case empty
        case tooLong
        case duplicate(String)
        case limitReached

        public var message: String {
            switch self {
            case .empty: String(localized: "Type a word or phrase with at least one letter or number.")
            case .tooLong: String(localized: "Keep each entry to \(VoiceCustomWord.maximumLength) characters or fewer.", comment: "Keep here is a plain verb, not the Keep command")
            case .duplicate(let term): String(localized: "“\(term)” is already in your list.")
            case .limitReached: String(localized: "You can save up to \(VoiceCustomWord.maximumCount) custom words.")
            }
        }
    }
}
