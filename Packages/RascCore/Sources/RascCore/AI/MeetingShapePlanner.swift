import Foundation

public enum MeetingShapePlanner {
    /// Target token ceiling per map window, leaving room for system instructions,
    /// JSON framing, and model output inside Foundation Models' 4,096-token context.
    public static let defaultWindowTokenBudget = 2_000
    public static let maxSummaryBullets = 3
    public static let bytesPerTokenEstimate = 3.5

    /// Conservative token estimate based on UTF-8 byte length so accented
    /// Portuguese and English text both stay safely inside the context window.
    public static func estimateTokens(_ text: String) -> Int {
        guard !text.isEmpty else { return 0 }
        return Int(ceil(Double(text.utf8.count) / bytesPerTokenEstimate))
    }

    /// Splits ordered transcript segments into windows of roughly `tokenBudget` tokens.
    /// Individual segments are never split unless a single segment alone exceeds `tokenBudget`.
    public static func makeWindows(
        from segments: [MeetingSegment],
        tokenBudget: Int = defaultWindowTokenBudget
    ) -> [MeetingShapeWindow] {
        let budget = max(1, tokenBudget)
        let ordered = segments.enumerated()
            .filter { !$0.element.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .sorted { lhs, rhs in
                if lhs.element.startMs != rhs.element.startMs {
                    return lhs.element.startMs < rhs.element.startMs
                }
                if lhs.element.endMs != rhs.element.endMs {
                    return lhs.element.endMs < rhs.element.endMs
                }
                return lhs.offset < rhs.offset
            }
            .map(\.element)

        guard !ordered.isEmpty else { return [] }

        let expanded = ordered.flatMap { splitOversizedSegmentIfNeeded($0, tokenBudget: budget) }

        var windows: [MeetingShapeWindow] = []
        var currentSegments: [MeetingSegment] = []
        var currentLines: [String] = []

        func flush() {
            guard !currentSegments.isEmpty else { return }
            let transcriptText = currentLines.joined(separator: "\n")
            windows.append(
                MeetingShapeWindow(
                    index: windows.count,
                    segments: currentSegments,
                    transcriptText: transcriptText,
                    estimatedTokens: estimateTokens(transcriptText)
                )
            )
            currentSegments = []
            currentLines = []
        }

        for segment in expanded {
            let line = MeetingTranscriptFormatter.formatLine(segment)
            let candidateLines = currentLines + [line]
            let candidateTokens = estimateTokens(candidateLines.joined(separator: "\n"))
            if !currentSegments.isEmpty && candidateTokens > budget {
                flush()
            }
            currentSegments.append(segment)
            currentLines.append(line)
        }

        flush()
        return windows
    }

    /// Formats a guarded `MeetingShapeSection` into Markdown, capping Summary at
    /// 3 bullets and omitting empty sections.
    public static func formatSection(_ section: MeetingShapeSection) -> String {
        var blocks: [String] = []

        let summaryItems = Array(normalizedItems(section.summary).prefix(maxSummaryBullets))
        if !summaryItems.isEmpty {
            blocks.append(formatBlock(title: "Summary", items: summaryItems))
        }

        let decisionItems = normalizedItems(section.decisions)
        if !decisionItems.isEmpty {
            blocks.append(formatBlock(title: "Decisions", items: decisionItems))
        }

        let actionItems = normalizedItems(section.actionItems)
        if !actionItems.isEmpty {
            blocks.append(formatBlock(title: "Action items", items: actionItems))
        }

        let openQuestionItems = normalizedItems(section.openQuestions)
        if !openQuestionItems.isEmpty {
            blocks.append(formatBlock(title: "Open questions", items: openQuestionItems))
        }

        return blocks.joined(separator: "\n\n")
    }

    /// Composes `proposedNoteContent` while keeping `originalNotes` byte-for-byte
    /// verbatim as the prefix.
    public static func composeNoteContent(originalNotes: String, shapedSection: String) -> String {
        let trimmedShaped = shapedSection.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedShaped.isEmpty else { return originalNotes }
        guard !originalNotes.isEmpty else { return trimmedShaped }

        let separator: String
        if originalNotes.hasSuffix("\n\n") || originalNotes.hasSuffix("\r\n\r\n") {
            separator = "---\n\n"
        } else if originalNotes.hasSuffix("\n") {
            separator = "\n---\n\n"
        } else {
            separator = "\n\n---\n\n"
        }
        return originalNotes + separator + trimmedShaped
    }

    /// Checks that `originalNotes` is preserved byte-for-byte as the leading prefix.
    public static func preservesVerbatimNotes(originalNotes: String, in proposedNoteContent: String) -> Bool {
        proposedNoteContent.utf8.starts(with: originalNotes.utf8)
    }

    public static func makeRevisionDraft(for result: MeetingShapeResult) -> MeetingShapeRevisionDraft {
        MeetingShapeRevisionDraft(
            beforeContent: result.originalNotes,
            afterContent: result.proposedNoteContent,
            metadata: result.metadata
        )
    }

    /// Restores the exact original note content when a revision matches `proposedNoteContent`
    /// and preserves `beforeContent` verbatim as its prefix.
    public static func revertNoteContent(
        _ proposedNoteContent: String,
        using revision: RefinementRevision
    ) -> String? {
        guard revision.afterContent == proposedNoteContent,
              preservesVerbatimNotes(originalNotes: revision.beforeContent, in: proposedNoteContent)
        else { return nil }
        return revision.beforeContent
    }

    /// Converts a `MeetingShapeResult` into a standard `RefinementResult` for the
    /// existing Refine preview flow.
    public static func makeRefinementResult(from result: MeetingShapeResult) -> RefinementResult {
        if result.proposedNoteContent == result.originalNotes {
            return RefinementResult(
                decision: .noChange,
                kind: .alreadyGood,
                text: result.originalNotes
            )
        }
        return RefinementResult(
            decision: .changed,
            kind: .meeting,
            text: result.proposedNoteContent
        )
    }

    // MARK: - Helpers

    private static func formatBlock(title: String, items: [String]) -> String {
        let bullets = items.map { "- \($0)" }.joined(separator: "\n")
        return "## \(title)\n\(bullets)"
    }

    static func normalizedItems(_ rawItems: [String]) -> [String] {
        rawItems.compactMap { normalizeBulletText($0) }
    }

    static func normalizeBulletText(_ raw: String) -> String? {
        var text = raw
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")

        while true {
            if text.hasPrefix("- ") || text.hasPrefix("* ") || text.hasPrefix("• ") {
                text = String(text.dropFirst(2)).trimmingCharacters(in: .whitespaces)
            } else if text.hasPrefix("– ") || text.hasPrefix("— ") {
                text = String(text.dropFirst(2)).trimmingCharacters(in: .whitespaces)
            } else if text == "-" || text == "*" || text == "•" || text == "–" || text == "—" {
                return nil
            } else {
                break
            }
        }

        return text.isEmpty ? nil : text
    }

    private static func splitOversizedSegmentIfNeeded(
        _ segment: MeetingSegment,
        tokenBudget: Int
    ) -> [MeetingSegment] {
        let fullLine = MeetingTranscriptFormatter.formatLine(segment)
        guard estimateTokens(fullLine) > tokenBudget else { return [segment] }

        let prefix = "\(segment.track.displayName) \(MeetingTranscriptFormatter.formatTimestamp(milliseconds: segment.startMs)) — "
        let availableBytes = max(16, Int(floor(Double(tokenBudget) * bytesPerTokenEstimate)) - prefix.utf8.count)

        let words = segment.text
            .split(whereSeparator: { $0.isWhitespace })
            .map(String.init)
        guard !words.isEmpty else { return [] }

        var chunks: [String] = []
        var current = ""

        func flushCurrent() {
            guard !current.isEmpty else { return }
            chunks.append(current)
            current = ""
        }

        for word in words {
            if word.utf8.count > availableBytes {
                flushCurrent()
                chunks.append(contentsOf: splitToken(word, maxBytes: availableBytes))
                continue
            }
            let candidate = current.isEmpty ? word : "\(current) \(word)"
            if candidate.utf8.count > availableBytes {
                flushCurrent()
                current = word
            } else {
                current = candidate
            }
        }
        flushCurrent()

        return chunks.map { chunk in
            MeetingSegment(
                id: segment.id,
                noteID: segment.noteID,
                track: segment.track,
                startMs: segment.startMs,
                endMs: segment.endMs,
                text: chunk
            )
        }
    }

    private static func splitToken(_ token: String, maxBytes: Int) -> [String] {
        var result: [String] = []
        var current = ""
        for character in token {
            let candidate = current + String(character)
            if !current.isEmpty && candidate.utf8.count > maxBytes {
                result.append(current)
                current = String(character)
            } else {
                current = candidate
            }
        }
        if !current.isEmpty { result.append(current) }
        return result
    }
}
