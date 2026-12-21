import Foundation

public struct MeetingShapeSection: Codable, Equatable, Sendable {
    public var summary: [String]
    public var decisions: [String]
    public var actionItems: [String]
    public var openQuestions: [String]

    public init(
        summary: [String] = [],
        decisions: [String] = [],
        actionItems: [String] = [],
        openQuestions: [String] = []
    ) {
        self.summary = summary
        self.decisions = decisions
        self.actionItems = actionItems
        self.openQuestions = openQuestions
    }

    public var isEmpty: Bool {
        summary.isEmpty && decisions.isEmpty && actionItems.isEmpty && openQuestions.isEmpty
    }
}

public struct MeetingShapeResult: Equatable, Sendable {
    public let originalNotes: String
    public let section: MeetingShapeSection
    public let shapedSection: String
    public let proposedNoteContent: String
    public let droppedLineCount: Int
    public let windowCount: Int
    public let metadata: RefinementMetadata

    public init(
        originalNotes: String,
        section: MeetingShapeSection,
        shapedSection: String,
        proposedNoteContent: String,
        droppedLineCount: Int,
        windowCount: Int,
        metadata: RefinementMetadata = RefinementMetadata(
            provider: "foundation-models",
            modelIdentifier: "system-language-model.default",
            promptVersion: MeetingShapePrompt.version
        )
    ) {
        self.originalNotes = originalNotes
        self.section = section
        self.shapedSection = shapedSection
        self.proposedNoteContent = proposedNoteContent
        self.droppedLineCount = droppedLineCount
        self.windowCount = windowCount
        self.metadata = metadata
    }
}

public enum MeetingShapeAvailability: Equatable, Sendable {
    case available
    case unavailable(reason: String)

    public static let unsupportedEnvironmentReason =
        "Shape Meeting needs macOS 26 or later. Capture, Keep, Home, Search, and Meeting Notes still work."

    public var isAvailable: Bool {
        if case .available = self { return true }
        return false
    }

    public var reason: String? {
        if case let .unavailable(reason) = self { return reason }
        return nil
    }

    public var diagnosticLabel: String {
        switch self {
        case .available:
            "available"
        case .unavailable:
            "unavailable"
        }
    }

    public static func from(_ availability: RefinementAvailability) -> MeetingShapeAvailability {
        switch availability {
        case .available:
            .available
        case .unavailable(.appleIntelligenceNotEnabled):
            .unavailable(reason: "Turn on Apple Intelligence in System Settings to use Shape Meeting.")
        case .unavailable(.deviceNotEligible):
            .unavailable(reason: "Shape Meeting requires a Mac that supports Apple Intelligence.")
        case .unavailable(.modelNotReady):
            .unavailable(reason: "Apple Intelligence is still getting ready. Try again in a few minutes.")
        case .unavailable(.unsupportedEnvironment):
            .unavailable(reason: unsupportedEnvironmentReason)
        case .unavailable(.unknown):
            .unavailable(reason: "Shape Meeting is unavailable right now. Capture, Keep, Home, Search, and Meeting Notes still work.")
        }
    }
}

public enum MeetingShapeError: Error, Equatable, Sendable {
    case unavailable(reason: String)
    case nothingToShape
    case invalidOutput
    case unsupportedLanguage
    case contextTooLarge
    case providerFailure

    public var message: String {
        switch self {
        case let .unavailable(reason):
            reason
        case .nothingToShape:
            "Nothing to shape yet. Add notes or a transcript first."
        case .invalidOutput:
            "Couldn't safely shape this meeting."
        case .unsupportedLanguage:
            "Shape Meeting doesn't support this language yet."
        case .contextTooLarge:
            "A section of this transcript was too large to process."
        case .providerFailure:
            "Couldn't shape this meeting right now."
        }
    }
}

public struct MeetingShapeWindow: Equatable, Sendable {
    public let index: Int
    public let segments: [MeetingSegment]
    public let transcriptText: String
    public let estimatedTokens: Int

    public init(
        index: Int,
        segments: [MeetingSegment],
        transcriptText: String,
        estimatedTokens: Int
    ) {
        self.index = index
        self.segments = segments
        self.transcriptText = transcriptText
        self.estimatedTokens = estimatedTokens
    }
}

/// Reversible before/after payload compatible with `RefinementRevision` and
/// the existing Refine preview accept/discard flow.
public struct MeetingShapeRevisionDraft: Equatable, Sendable {
    public let beforeContent: String
    public let afterContent: String
    public let metadata: RefinementMetadata

    public init(
        beforeContent: String,
        afterContent: String,
        metadata: RefinementMetadata
    ) {
        self.beforeContent = beforeContent
        self.afterContent = afterContent
        self.metadata = metadata
    }

    public var hasChanges: Bool {
        beforeContent != afterContent
    }

    public func makeRevision(
        id: UUID = UUID(),
        noteID: UUID,
        createdAt: Date = Date()
    ) -> RefinementRevision {
        RefinementRevision(
            id: id,
            noteID: noteID,
            beforeContent: beforeContent,
            afterContent: afterContent,
            provider: metadata.provider,
            modelIdentifier: metadata.modelIdentifier,
            promptVersion: metadata.promptVersion,
            createdAt: createdAt
        )
    }
}

/// Stateless model boundary for Shape Meeting map-reduce.
/// Implementations must create a fresh session per call and never share state
/// across windows or across notes.
public protocol MeetingShapeModelClient: Sendable {
    var metadata: RefinementMetadata { get }

    func availability() async -> MeetingShapeAvailability
    func extractWindow(transcriptText: String, windowIndex: Int, totalWindows: Int) async throws -> String
    func reduce(notes: String, windowExtracts: [String]) async throws -> MeetingShapeSection
}

public extension MeetingShapeModelClient {
    var metadata: RefinementMetadata {
        RefinementMetadata(
            provider: "foundation-models",
            modelIdentifier: "system-language-model.default",
            promptVersion: MeetingShapePrompt.version
        )
    }

    func availability() async -> MeetingShapeAvailability {
        .available
    }
}
