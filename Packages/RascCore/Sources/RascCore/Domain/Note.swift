import Foundation
import GRDB
import ImageIO

public struct Note: Codable, Equatable, FetchableRecord, PersistableRecord, Sendable {
    public enum Origin: String, Codable, Equatable, Sendable {
        case scratch
        case dictation
        case meeting
    }

    static public let databaseTableName = "notes"

    public let id: UUID
    public var content: String
    public let createdAt: Date
    public var updatedAt: Date
    public var deletedAt: Date?
    public var keptAt: Date?
    public var hasImages: Bool = false
    public var origin: Origin = .scratch

    public enum Columns: String, ColumnExpression {
        case id
        case content
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case deletedAt = "deleted_at"
        case keptAt = "kept_at"
        case hasImages = "has_images"
        case origin
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case content
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case deletedAt = "deleted_at"
        case keptAt = "kept_at"
        case hasImages = "has_images"
        case origin
    }

    public init(
        id: UUID,
        content: String,
        createdAt: Date,
        updatedAt: Date,
        deletedAt: Date?,
        keptAt: Date?,
        hasImages: Bool = false,
        origin: Origin = .scratch
    ) {
        self.id = id
        self.content = content
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.deletedAt = deletedAt
        self.keptAt = keptAt
        self.hasImages = hasImages
        self.origin = origin
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        content = try container.decode(String.self, forKey: .content)
        createdAt = try container.decode(Date.self, forKey: .createdAt)
        updatedAt = try container.decode(Date.self, forKey: .updatedAt)
        deletedAt = try container.decodeIfPresent(Date.self, forKey: .deletedAt)
        keptAt = try container.decodeIfPresent(Date.self, forKey: .keptAt)
        hasImages = try container.decodeIfPresent(Bool.self, forKey: .hasImages) ?? false
        origin = try container.decodeIfPresent(Origin.self, forKey: .origin) ?? .scratch
    }

    public var isKept: Bool {
        keptAt != nil
    }

    /// The date lists show and sort by. A meeting happened once, however often it is edited or kept later.
    public var listDate: Date { origin == .meeting ? createdAt : updatedAt }

    /// Whether the note has content worth persisting or duplicating.
    public var hasMeaningfulContent: Bool {
        hasImages || !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public var displayTitle: String {
        let title = Self.truncate(meaningfulLines.first ?? "", to: 80)
        if !title.isEmpty { return title }
        return hasImages
            ? String(localized: "Image", comment: "Title of a note that holds only an image")
            : String(localized: "Empty thought", comment: "Title of a note with no text")
    }

    public var displaySnippet: String? {
        let detail = meaningfulLines.dropFirst().joined(separator: " ")
        guard !detail.isEmpty else { return nil }
        return Self.truncate(detail, to: 120)
    }

    /// Home browse excerpt: body beyond the title line when enough content exists.
    public var displayHomeExcerpt: String? {
        if let snippet = displaySnippet, !snippet.isEmpty {
            return snippet
        }

        let body = content.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = displayTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard body.count > title.count + 10 else { return nil }

        let remainder = body.dropFirst(title.hasSuffix("…") ? title.count - 1 : title.count)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard remainder.count >= 8 else { return nil }
        return Self.truncate(remainder, to: 120)
    }

    /// Snippet for retrieval UI; omits text already shown in the title when possible.
    public var displayRetrievalSnippet: String? {
        guard let snippet = displaySnippet else { return nil }

        let title = displayTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedSnippet = snippet.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalizedSnippet.isEmpty else { return nil }

        if normalizedSnippet.caseInsensitiveCompare(title) == .orderedSame {
            return nil
        }

        if normalizedSnippet.hasPrefix(title) {
            let remainder = normalizedSnippet.dropFirst(title.count)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return remainder.isEmpty ? nil : Self.truncate(remainder, to: 120)
        }

        return snippet
    }

    /// A plain-text excerpt around a matched word, preserving the original spelling.
    /// The window starts and ends on word boundaries, so the ellipses never land
    /// mid-token, and the match is always kept in view.
    public func retrievalSnippet(matching query: String) -> String? {
        let terms = query.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        let matches = terms.compactMap { term in
            content.range(of: term, options: [.caseInsensitive, .diacriticInsensitive])
        }
        guard !matches.isEmpty else { return displayRetrievalSnippet ?? displayHomeExcerpt }

        let visibleTitleLength = displayTitle.hasSuffix("…") ? displayTitle.count - 1 : displayTitle.count
        let match = matches.first {
            content.distance(from: content.startIndex, to: $0.lowerBound) >= visibleTitleLength
        } ?? matches[0]

        let start = wordWindowStart(at: match.lowerBound, offsetBeforeMatch: 32)
        let end = wordWindowEnd(startingAt: start, includingMatchUpTo: match.upperBound, maxLength: 120)
        let excerpt = String(content[start..<end])
            .replacingOccurrences(of: "\n", with: " ")

        return (start > content.startIndex ? "…" : "") + excerpt + (end < content.endIndex ? "…" : "")
    }

    /// Begins the excerpt at the start of the word after the cut point. Falls back
    /// to the word containing the match when no word boundary separates the cut
    /// from the match, so the match is never pushed out of view.
    private func wordWindowStart(at lowerBound: String.Index, offsetBeforeMatch: Int) -> String.Index {
        let rawStartOffset = max(0, content.distance(from: content.startIndex, to: lowerBound) - offsetBeforeMatch)
        let rawStart = content.index(content.startIndex, offsetBy: rawStartOffset)

        if rawStart == content.startIndex
            || content[content.index(before: rawStart)].isWhitespace {
            return rawStart
        }

        // Cut landed inside a token — skip the remainder of that token and the
        // whitespace run that follows it.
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
        return wordStart(of: lowerBound)
    }

    /// Ends the excerpt at the last word boundary in the window that still
    /// includes the match; falls back to a hard cut for one very long token.
    private func wordWindowEnd(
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

    private func wordStart(of position: String.Index) -> String.Index {
        var i = position
        while i > content.startIndex {
            let previous = content.index(before: i)
            if content[previous].isWhitespace { break }
            i = previous
        }
        return i
    }

    private var meaningfulLines: [String] {
        content
            .split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    private static func truncate(_ text: String, to limit: Int) -> String {
        guard text.count > limit else { return text }
        return String(text.prefix(limit - 1)) + "…"
    }
}

/// The image-aware format is deliberately limited to ordered text and images.
/// The database stores this alongside a derived text projection, in one transaction.
public struct NoteDocument: Codable, Equatable, Sendable {
    static public let currentVersion = 1

    public enum Part: Codable, Equatable, Sendable {
        case text(String)
        case image(data: Data, typeIdentifier: String)
    }

    public let version: Int
    public var parts: [Part]

    public init(parts: [Part]) {
        version = Self.currentVersion
        var normalized: [Part] = []
        for part in parts {
            if case let .text(text) = part {
                guard !text.isEmpty else { continue }
                if case let .text(previous)? = normalized.last {
                    normalized[normalized.count - 1] = .text(previous + text)
                } else {
                    normalized.append(.text(text))
                }
            } else {
                normalized.append(part)
            }
        }
        self.parts = normalized.isEmpty ? [.text("")] : normalized
    }

    public var text: String {
        parts.map { part in
            switch part {
            case .text(let text): text
            case .image: ""
            }
        }.joined()
    }

    public var hasImages: Bool {
        parts.contains { if case .image = $0 { true } else { false } }
    }

    public func validate() throws {
        guard version == Self.currentVersion else { throw DocumentError.unsupportedVersion }
        for part in parts {
            if case let .image(data, typeIdentifier) = part {
                guard !data.isEmpty,
                      let source = CGImageSourceCreateWithData(data as CFData, nil),
                      CGImageSourceGetCount(source) > 0,
                      let detected = CGImageSourceGetType(source) as String?,
                      detected == typeIdentifier else {
                    throw DocumentError.invalidImage
                }
            }
        }
    }

    public enum DocumentError: Error {
        case unsupportedVersion
        case invalidImage
    }
}

public extension NoteDocument {
    /// NSTextView represents an attachment as one UTF-16 object replacement character.
    /// This string is only for mapping editor selections; it is never the search projection.
    public var editorText: String {
        parts.map { part in
            switch part {
            case .text(let text): text
            case .image: "\u{fffc}"
            }
        }.joined()
    }

    public struct Insertion: Equatable {
        public let document: NoteDocument
        public let caretUTF16Offset: Int
    }

    public enum EditError: Error {
        case invalidSelection
    }

    /// Replaces a selection with an image on its own line. The text outside the
    /// selection and all other attachments remain in their original order.
    public func insertingImage(data: Data, typeIdentifier: String, replacing range: NSRange) throws -> Insertion {
        let visible = editorText
        guard range.location != NSNotFound,
              range.location >= 0, range.length >= 0,
              range.location <= visible.utf16.count,
              range.length <= visible.utf16.count - range.location,
              isScalarBoundary(range.location, in: visible),
              isScalarBoundary(NSMaxRange(range), in: visible) else {
            throw EditError.invalidSelection
        }
        var before = slice(0..<range.location)
        var after = slice(NSMaxRange(range)..<visible.utf16.count)
        let beforeText = NoteDocument(parts: before).editorText
        let afterText = NoteDocument(parts: after).editorText
        if !beforeText.isEmpty && !beforeText.hasSuffix("\n") {
            before.append(.text("\n"))
        }
        before.append(.image(data: data, typeIdentifier: typeIdentifier))
        let prefixLength = NoteDocument(parts: before).editorText.utf16.count
        let caret: Int
        if afterText.hasPrefix("\n") {
            caret = prefixLength + 1
        } else {
            after.insert(.text("\n"), at: 0)
            caret = prefixLength + 1
        }
        return Insertion(document: NoteDocument(parts: before + after), caretUTF16Offset: caret)
    }

    public func insertingDocument(_ fragment: NoteDocument, replacing range: NSRange) throws -> Insertion {
        let visible = editorText
        guard range.location != NSNotFound, range.location >= 0, range.length >= 0,
              range.location <= visible.utf16.count,
              range.length <= visible.utf16.count - range.location,
              isScalarBoundary(range.location, in: visible),
              isScalarBoundary(NSMaxRange(range), in: visible) else { throw EditError.invalidSelection }
        var before = slice(0..<range.location)
        var inserted = fragment.parts
        let after = slice(NSMaxRange(range)..<visible.utf16.count)
        let prefix = NoteDocument(parts: before).editorText
        if case .image? = inserted.first, !prefix.isEmpty, !prefix.hasSuffix("\n") {
            before.append(.text("\n"))
        }
        var caret = NoteDocument(parts: before + inserted).editorText.utf16.count
        if case .image? = inserted.last {
            if NoteDocument(parts: after).editorText.hasPrefix("\n") {
                caret += 1
            } else {
                inserted.append(.text("\n"))
                caret += 1
            }
        }
        return Insertion(document: NoteDocument(parts: before + inserted + after), caretUTF16Offset: caret)
    }

    public func placingImagesOnSeparateLines() -> NoteDocument {
        var result: [Part] = []
        var needsNewline = false
        for part in parts {
            switch part {
            case .text(let text):
                if needsNewline && !text.hasPrefix("\n") { result.append(.text("\n")) }
                result.append(.text(text))
                needsNewline = false
            case .image:
                if needsNewline { result.append(.text("\n")) }
                let prefix = NoteDocument(parts: result).editorText
                if !prefix.isEmpty && !prefix.hasSuffix("\n") { result.append(.text("\n")) }
                result.append(part)
                needsNewline = true
            }
        }
        if needsNewline { result.append(.text("\n")) }
        return NoteDocument(parts: result)
    }

    public func selecting(_ range: NSRange) throws -> NoteDocument {
        let visible = editorText
        guard range.location != NSNotFound, range.location >= 0, range.length >= 0,
              range.location <= visible.utf16.count,
              range.length <= visible.utf16.count - range.location,
              isScalarBoundary(range.location, in: visible),
              isScalarBoundary(NSMaxRange(range), in: visible) else {
            throw EditError.invalidSelection
        }
        return NoteDocument(parts: slice(range.location..<NSMaxRange(range)))
    }

    private func isScalarBoundary(_ offset: Int, in text: String) -> Bool {
        let index = text.utf16.index(text.utf16.startIndex, offsetBy: offset)
        return index.samePosition(in: text.unicodeScalars) != nil
    }

    private func slice(_ selection: Range<Int>) -> [Part] {
        guard !selection.isEmpty else { return [] }
        var result: [Part] = []
        var offset = 0
        for part in parts {
            let length: Int
            switch part {
            case .text(let text): length = text.utf16.count
            case .image: length = 1
            }
            let lower = max(selection.lowerBound, offset)
            let upper = min(selection.upperBound, offset + length)
            if lower < upper {
                switch part {
                case .text(let text):
                    let value = (text as NSString).substring(with: NSRange(location: lower - offset, length: upper - lower))
                    result.append(.text(value))
                case .image:
                    result.append(part)
                }
            }
            offset += length
        }
        return result
    }
}

/// Separation between intentionally captured thoughts and automatic dictation history.
public enum NoteBrowseScope: String, CaseIterable, Equatable, Sendable {
    /// Written notes, Voice to Scratchpad, and any dictation intentionally kept.
    case thoughts
    /// Automatic local copies saved by Dictate that have not been kept.
    case dictationHistory
    /// Meeting transcripts. They are records of a conversation, not thoughts, kept or not.
    case meetings
    /// All non-deleted notes regardless of origin or kept status.
    case all

    public var title: String {
        switch self {
        case .thoughts: String(localized: "Thoughts", comment: "Thoughts is a product name; do not translate")
        case .dictationHistory: String(localized: "Dictation History")
        case .meetings: String(localized: "Meetings")
        case .all: String(localized: "All", comment: "Filter showing every note")
        }
    }

    public var includesMeetings: Bool { self == .meetings || self == .all }

    public func includes(_ note: Note) -> Bool {
        switch self {
        case .thoughts:
            note.origin != .meeting && (note.origin != .dictation || note.isKept)
        case .dictationHistory:
            note.origin == .dictation && !note.isKept
        case .meetings:
            note.origin == .meeting
        case .all:
            true
        }
    }
}
