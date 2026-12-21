import Foundation

#if DEBUG
import OSLog
#endif

#if canImport(FoundationModels)
import FoundationModels
#endif

/// On-device Shape Meeting client backed by Apple Foundation Models (macOS 26+).
/// Strictly stateless: every `extractWindow` and `reduce` call creates a brand-new
/// `LanguageModelSession` and shares no state across windows or across notes.
public struct FoundationModelsMeetingShapeClient: MeetingShapeModelClient {
    public let metadata = RefinementMetadata(
        provider: "foundation-models",
        modelIdentifier: "system-language-model.default",
        promptVersion: MeetingShapePrompt.version
    )

    public init() {}

    public func availability() async -> MeetingShapeAvailability {
        let availability: MeetingShapeAvailability
        #if canImport(FoundationModels)
        if #available(macOS 26.0, iOS 26.0, *) {
            availability = Self.availability(of: SystemLanguageModel.default)
        } else {
            availability = .unavailable(reason: MeetingShapeAvailability.unsupportedEnvironmentReason)
        }
        #else
        availability = .unavailable(reason: MeetingShapeAvailability.unsupportedEnvironmentReason)
        #endif

        #if DEBUG
        Self.logger.debug("Shape Meeting availability: \(availability.diagnosticLabel, privacy: .public)")
        #endif
        return availability
    }

    public func extractWindow(
        transcriptText: String,
        windowIndex: Int,
        totalWindows: Int
    ) async throws -> String {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, iOS 26.0, *) {
            return try await extractWindowWithSystemModel(
                transcriptText: transcriptText,
                windowIndex: windowIndex,
                totalWindows: totalWindows
            )
        }
        #endif
        throw MeetingShapeError.unavailable(reason: MeetingShapeAvailability.unsupportedEnvironmentReason)
    }

    public func reduce(
        notes: String,
        windowExtracts: [String]
    ) async throws -> MeetingShapeSection {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, iOS 26.0, *) {
            return try await reduceWithSystemModel(notes: notes, windowExtracts: windowExtracts)
        }
        #endif
        throw MeetingShapeError.unavailable(reason: MeetingShapeAvailability.unsupportedEnvironmentReason)
    }

    #if DEBUG
    private static let logger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "Rasc",
        category: "MeetingShape"
    )
    #endif
}

/// Orchestrates the stateless map-reduce Shape Meeting pipeline:
/// windowing → per-window map → reduce → deterministic guard → verbatim-preserving format.
public struct MeetingShapeService: Sendable {
    private let client: any MeetingShapeModelClient
    private let windowTokenBudget: Int

    public init(
        client: any MeetingShapeModelClient = FoundationModelsMeetingShapeClient(),
        windowTokenBudget: Int = MeetingShapePlanner.defaultWindowTokenBudget
    ) {
        self.client = client
        self.windowTokenBudget = windowTokenBudget
    }

    public func availability() async -> MeetingShapeAvailability {
        await client.availability()
    }

    public func shape(
        originalNotes: String,
        segments: [MeetingSegment]
    ) async throws -> MeetingShapeResult {
        let availability = await client.availability()
        if case let .unavailable(reason) = availability {
            throw MeetingShapeError.unavailable(reason: reason)
        }

        let windows = MeetingShapePlanner.makeWindows(from: segments, tokenBudget: windowTokenBudget)
        if windows.isEmpty && originalNotes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw MeetingShapeError.nothingToShape
        }

        try Task.checkCancellation()

        // Map phase: fresh stateless call per transcript window.
        var extracts: [String] = []
        extracts.reserveCapacity(windows.count)
        for window in windows {
            try Task.checkCancellation()
            let rawExtract = try await client.extractWindow(
                transcriptText: window.transcriptText,
                windowIndex: window.index,
                totalWindows: windows.count
            )
            let trimmed = rawExtract.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                extracts.append(trimmed)
            }
        }

        try Task.checkCancellation()

        // Reduce phase: combine user notes with extracted window summaries.
        let rawSection = try await client.reduce(notes: originalNotes, windowExtracts: extracts)
        try Task.checkCancellation()

        // Deterministic guard: drop lines with ungrounded names/numbers/dates/identifiers.
        let guardResult = MeetingShapeGuard.sanitize(
            rawSection,
            originalNotes: originalNotes,
            segments: segments
        )

        let shapedSection = MeetingShapePlanner.formatSection(guardResult.section)
        let proposedNoteContent = MeetingShapePlanner.composeNoteContent(
            originalNotes: originalNotes,
            shapedSection: shapedSection
        )

        return MeetingShapeResult(
            originalNotes: originalNotes,
            section: guardResult.section,
            shapedSection: shapedSection,
            proposedNoteContent: proposedNoteContent,
            droppedLineCount: guardResult.droppedLineCount,
            windowCount: windows.count,
            metadata: client.metadata
        )
    }
}

#if canImport(FoundationModels)
@available(macOS 26.0, iOS 26.0, *)
private extension FoundationModelsMeetingShapeClient {
    static func availability(of model: SystemLanguageModel) -> MeetingShapeAvailability {
        switch model.availability {
        case .available:
            .available
        case let .unavailable(reason):
            switch reason {
            case .appleIntelligenceNotEnabled:
                MeetingShapeAvailability.from(.unavailable(.appleIntelligenceNotEnabled))
            case .deviceNotEligible:
                MeetingShapeAvailability.from(.unavailable(.deviceNotEligible))
            case .modelNotReady:
                MeetingShapeAvailability.from(.unavailable(.modelNotReady))
            @unknown default:
                MeetingShapeAvailability.from(.unavailable(.unknown))
            }
        }
    }

    func extractWindowWithSystemModel(
        transcriptText: String,
        windowIndex: Int,
        totalWindows: Int
    ) async throws -> String {
        let availability = Self.availability(of: SystemLanguageModel.default)
        if case let .unavailable(reason) = availability {
            throw MeetingShapeError.unavailable(reason: reason)
        }
        try Task.checkCancellation()

        let prompt = try MeetingShapePrompt.mapPrompt(
            transcriptText: transcriptText,
            windowIndex: windowIndex,
            totalWindows: totalWindows
        )

        do {
            return try await RefinementRetry.run(isRetryable: Self.isTransient) {
                try await withTimeout(seconds: 60) {
                    // Fresh session per window: zero context shared across windows or notes.
                    let session = LanguageModelSession(
                        model: SystemLanguageModel.default,
                        instructions: MeetingShapePrompt.mapInstructions
                    )
                    let response = try await session.respond(to: prompt)
                    return response.content
                }
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as LanguageModelSession.GenerationError {
            throw Self.meetingShapeError(for: error)
        }
    }

    func reduceWithSystemModel(
        notes: String,
        windowExtracts: [String]
    ) async throws -> MeetingShapeSection {
        let availability = Self.availability(of: SystemLanguageModel.default)
        if case let .unavailable(reason) = availability {
            throw MeetingShapeError.unavailable(reason: reason)
        }
        try Task.checkCancellation()

        let prompt = try MeetingShapePrompt.reducePrompt(
            notes: notes,
            windowExtracts: windowExtracts
        )

        do {
            return try await RefinementRetry.run(isRetryable: Self.isTransient) {
                try await withTimeout(seconds: 60) {
                    // Fresh session for reduce: zero state shared with map sessions or other notes.
                    let session = LanguageModelSession(
                        model: SystemLanguageModel.default,
                        instructions: MeetingShapePrompt.reduceInstructions
                    )
                    let response = try await session.respond(
                        to: prompt,
                        generating: FoundationMeetingShapeOutput.self
                    )
                    return response.content.asSection()
                }
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as LanguageModelSession.GenerationError {
            throw Self.meetingShapeError(for: error)
        }
    }

    func withTimeout<T: Sendable>(
        seconds: Int,
        operation: @escaping @Sendable () async throws -> T
    ) async throws -> T {
        try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask {
                try await operation()
            }
            group.addTask {
                try await Task.sleep(for: .seconds(seconds))
                throw MeetingShapeError.providerFailure
            }
            guard let finished = try await group.next() else {
                throw CancellationError()
            }
            group.cancelAll()
            return finished
        }
    }

    static func isTransient(_ error: any Error) -> Bool {
        if let error = error as? LanguageModelSession.GenerationError {
            switch error {
            case .rateLimited, .concurrentRequests, .decodingFailure, .guardrailViolation:
                return true
            default:
                return false
            }
        }
        return (error as? MeetingShapeError) == .invalidOutput
    }

    static func meetingShapeError(for error: LanguageModelSession.GenerationError) -> MeetingShapeError {
        switch error {
        case .exceededContextWindowSize:
            .contextTooLarge
        case .assetsUnavailable:
            MeetingShapeError.unavailable(
                reason: MeetingShapeAvailability.from(.unavailable(.modelNotReady)).reason
                    ?? MeetingShapeAvailability.unsupportedEnvironmentReason
            )
        case .unsupportedLanguageOrLocale:
            .unsupportedLanguage
        case .unsupportedGuide, .decodingFailure:
            .invalidOutput
        case .guardrailViolation, .rateLimited, .concurrentRequests, .refusal:
            .providerFailure
        @unknown default:
            .providerFailure
        }
    }
}

@available(macOS 26.0, iOS 26.0, *)
@Generable(description: "Structured meeting notes extracted from user notes and transcript summaries")
private struct FoundationMeetingShapeOutput {
    @Guide(description: "At most 3 concise bullet points summarizing the meeting outcome")
    var summary: [String]

    @Guide(description: "Explicit decisions agreed in the meeting; leave empty if none")
    var decisions: [String]

    @Guide(description: "Action items with an owner only when a name was explicitly stated; leave empty if none")
    var actionItems: [String]

    @Guide(description: "Open questions or unresolved items; leave empty if none")
    var openQuestions: [String]

    func asSection() -> MeetingShapeSection {
        MeetingShapeSection(
            summary: summary,
            decisions: decisions,
            actionItems: actionItems,
            openQuestions: openQuestions
        )
    }
}
#endif
