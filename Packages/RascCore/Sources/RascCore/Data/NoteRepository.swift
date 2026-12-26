import Foundation
import GRDB
#if DEBUG
import ObjectiveC
#endif

/// A receipt identifies one deletion, so a stale Undo cannot restore a later discard.
public struct NoteDiscardReceipt: Equatable, Sendable {
    public let id = UUID()
    public let noteID: UUID
    public let deletedAt: Date
}

public actor NoteRepository {
    public enum PersistenceError: Error {
        case emptyContent
        case noContentChange
        case staleContent
        case structuredContentRequiresDocument
    }

    static public let maxDiscardReceipts = 50

    private let database: DatabaseQueue
    /// Internal so that tests can keep it busy.
    let reader: DatabaseQueue
    private let databaseURL: URL
    private var discardReceipts: [UUID: NoteDiscardReceipt] = [:]
    private var discardReceiptOrder: [UUID] = []
    // Retain at most one decoded note; the revision is checked in SQLite on every write.
    private var cachedDocument: (id: UUID, document: NoteDocument, revision: Int64)?

    private struct StoredDocument {
        let document: NoteDocument
        let bytes: Data
        let textSegments: Data?
        let revision: Int64
    }

    nonisolated static public var defaultDatabaseURL: URL {
        get throws {
            #if DEBUG
            if TestHostIsolation.isAppTestHost {
                let url = TestHostIsolation.databaseURL()
                TestHostIsolation.assertNotPersonal(url)
                return url
            }
            #endif
            let environment = ProcessInfo.processInfo.environment
            if environment["XCTestConfigurationFilePath"] != nil || environment["XCTestBundlePath"] != nil {
                fatalError("Refusing to open personal Rasc storage from a test host")
            }
            let applicationSupportDirectory = try FileManager.default.url(
                for: .applicationSupportDirectory,
                in: .userDomainMask,
                appropriateFor: nil,
                create: true
            )
            #if DEBUG
            let storeDirectory = "Development"
            #else
            let storeDirectory = "Direct"
            #endif
            return applicationSupportDirectory
                .appending(path: "Rasc", directoryHint: .isDirectory)
                .appending(path: storeDirectory, directoryHint: .isDirectory)
                .appending(path: "Rasc.sqlite")
        }
    }

    nonisolated static public func ensurePrivateDirectory(at directory: URL) throws {
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        try? FileManager.default.setAttributes(
            [.posixPermissions: 0o700],
            ofItemAtPath: directory.path
        )
    }

    nonisolated static public func openDefault() throws -> NoteRepository {
        let databaseURL = try defaultDatabaseURL
        let databaseDirectory = databaseURL.deletingLastPathComponent()
        try ensurePrivateDirectory(at: databaseDirectory)
        return try NoteRepository(databaseURL: databaseURL)
    }

    public init(databaseURL: URL) throws {
        database = try AppDatabase.open(at: databaseURL)
        reader = try AppDatabase.openReader(at: databaseURL)
        self.databaseURL = databaseURL
    }

    #if DEBUG
    nonisolated public func closeForTesting() throws {
        try reader.close()
        try database.close()
    }

    /// Holds the first mutation open so tests can interleave session work while a write is in flight.
    /// The gate blocks the actor thread; it does not suspend the actor, so later calls stay queued.
    public func installTestGate(_ gate: NoteRepositoryTestGate?) {
        testGate = gate
    }

    private var testGate: NoteRepositoryTestGate?
    #endif

    public func createScratch(content: String, origin: Note.Origin = .scratch) throws -> Note {
        #if DEBUG
        testGate?.enter()
        #endif
        guard Self.hasMeaningfulContent(content) else {
            throw PersistenceError.emptyContent
        }

        return try database.write { database in
            let now = Date()
            let note = Note(
                id: UUID(),
                content: content,
                createdAt: now,
                updatedAt: now,
                deletedAt: nil,
                keptAt: nil,
                origin: origin
            )
            try note.insert(database)
            return note
        }
    }

    private nonisolated static func textSegments(_ document: NoteDocument) -> [String] {
        var segments = [""]
        for part in document.parts {
            switch part {
            case .text(let text): segments[segments.count - 1] += text
            case .image: segments.append("")
            }
        }
        return segments
    }

    private nonisolated static func imagesMatch(_ lhs: NoteDocument, _ rhs: NoteDocument) -> Bool {
        let left = lhs.parts.filter { if case .image = $0 { true } else { false } }
        let right = rhs.parts.filter { if case .image = $0 { true } else { false } }
        return left == right
    }

    private nonisolated static func loadStructured(id: UUID, in db: Database) throws -> StoredDocument? {
        guard let row = try Row.fetchOne(db, sql: """
            SELECT note_document_bases.document, note_document_edits.revision, note_document_edits.text_segments
            FROM note_document_bases LEFT JOIN note_document_edits USING (note_id)
            WHERE note_document_bases.note_id = ?
            """, arguments: [id]) else { return nil }
        let bytes: Data = row["document"]
        guard let revision: Int64 = row["revision"] else { throw PersistenceError.staleContent }
        let segmentsData: Data? = row["text_segments"]
        let base = try PropertyListDecoder().decode(NoteDocument.self, from: bytes)
        try base.validate()
        let document: NoteDocument
        if let segmentsData {
            let segments = try PropertyListDecoder().decode([String].self, from: segmentsData)
            let images = base.parts.filter { if case .image = $0 { true } else { false } }
            guard segments.count == images.count + 1 else { throw PersistenceError.staleContent }
            var parts: [NoteDocument.Part] = []
            for (index, image) in images.enumerated() {
                parts.append(.text(segments[index]))
                parts.append(image)
            }
            parts.append(.text(segments[images.count]))
            document = NoteDocument(parts: parts)
        } else {
            document = base
        }
        return StoredDocument(document: document, bytes: bytes, textSegments: segmentsData, revision: revision)
    }

    public func duplicate(id: UUID) throws -> Note {
        let result: (Note, NoteDocument?) = try database.write { db in
            guard let source = try Note.filter(Note.Columns.id == id)
                .filter(Note.Columns.deletedAt == nil).fetchOne(db) else {
                throw PersistenceError.staleContent
            }
            let stored = try Self.loadStructured(id: id, in: db)
            if let stored {
                guard stored.document.text == source.content, stored.document.hasImages == source.hasImages else { throw PersistenceError.staleContent }
            } else if source.hasImages {
                throw PersistenceError.staleContent
            } else if !Self.hasMeaningfulContent(source.content) {
                throw PersistenceError.emptyContent
            }
            let now = Date()
            let copy = Note(id: UUID(), content: source.content, createdAt: now,
                            updatedAt: now, deletedAt: nil, keptAt: nil, hasImages: source.hasImages)
            try copy.insert(db)
            if let stored {
                try db.execute(sql: "INSERT INTO note_document_bases (note_id, document) VALUES (?, ?)", arguments: [copy.id, stored.bytes])
                try db.execute(sql: "INSERT INTO note_document_edits (note_id, revision, text_segments) VALUES (?, 0, ?)", arguments: [copy.id, stored.textSegments])
            }
            return (copy, stored?.document)
        }
        if let document = result.1 { cachedDocument = (result.0.id, document, 0) }
        return result.0
    }

    public func fetch(id: UUID) throws -> Note? {
        try database.read { database in
            try Note
                .filter(Note.Columns.id == id)
                .filter(Note.Columns.deletedAt == nil)
                .fetchOne(database)
        }
    }

    public func update(id: UUID, content: String) throws {
        #if DEBUG
        testGate?.enter()
        #endif
        _ = try database.write { database in
            guard let existing = try Note
                .filter(Note.Columns.id == id)
                .filter(Note.Columns.deletedAt == nil)
                .fetchOne(database)
            else {
                // A save must not appear successful after Home discarded this note.
                throw PersistenceError.staleContent
            }

            guard try !Self.hasDocument(id: id, in: database) else {
                throw PersistenceError.structuredContentRequiresDocument
            }
            guard existing.content != content else {
                return
            }

            try Note
                .filter(Note.Columns.id == id)
                .filter(Note.Columns.deletedAt == nil)
                .updateAll(database, [
                    Note.Columns.content.set(to: content),
                    Note.Columns.updatedAt.set(to: Date()),
                ])
        }
    }

    public func acceptRefinement(
        noteID: UUID,
        beforeContent: String,
        afterContent: String,
        metadata: RefinementMetadata
    ) throws -> RefinementRevision {
        guard beforeContent != afterContent else {
            throw PersistenceError.noContentChange
        }
        guard Self.hasMeaningfulContent(afterContent) else {
            throw PersistenceError.emptyContent
        }

        let revision: RefinementRevision = try database.write { database in
            if let stored = try Self.loadStructured(id: noteID, in: database) {
                guard !stored.document.hasImages else { throw PersistenceError.structuredContentRequiresDocument }
                guard stored.document.text == beforeContent else { throw PersistenceError.staleContent }
                try database.execute(sql: "DELETE FROM note_document_edits WHERE note_id = ?", arguments: [noteID])
                try database.execute(sql: "DELETE FROM note_document_bases WHERE note_id = ?", arguments: [noteID])
            }
            let now = Date()
            let updatedCount = try Note
                .filter(Note.Columns.id == noteID)
                .filter(Note.Columns.deletedAt == nil)
                .filter(Note.Columns.content == beforeContent)
                .updateAll(database, [
                    Note.Columns.content.set(to: afterContent),
                    Note.Columns.updatedAt.set(to: now),
                ])
            guard updatedCount == 1 else {
                throw PersistenceError.staleContent
            }

            let revision = RefinementRevision(
                id: UUID(),
                noteID: noteID,
                beforeContent: beforeContent,
                afterContent: afterContent,
                provider: metadata.provider,
                modelIdentifier: metadata.modelIdentifier,
                promptVersion: metadata.promptVersion,
                createdAt: now
            )
            try revision.insert(database)
            return revision
        }
        if cachedDocument?.id == noteID { cachedDocument = nil }
        return revision
    }

    /// Structured content and its search projection are committed together.
    public func createScratch(document: NoteDocument, origin: Note.Origin = .scratch) throws -> Note {
        #if DEBUG
        testGate?.enter()
        #endif
        try document.validate()
        guard document.hasImages || Self.hasMeaningfulContent(document.text) else {
            throw PersistenceError.emptyContent
        }
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        let bytes = try encoder.encode(document)
        let note: Note = try database.write { db in
            let now = Date()
            let note = Note(id: UUID(), content: document.text, createdAt: now,
                            updatedAt: now, deletedAt: nil, keptAt: nil, hasImages: document.hasImages, origin: origin)
            try note.insert(db)
            try db.execute(sql: "INSERT INTO note_document_bases (note_id, document) VALUES (?, ?)", arguments: [note.id, bytes])
            try db.execute(sql: "INSERT INTO note_document_edits (note_id, revision) VALUES (?, 0)", arguments: [note.id])
            return note
        }
        cachedDocument = (note.id, document, 0)
        return note
    }

    /// Reads the note and optional structured content from the same database snapshot.
    public func fetchEditable(id: UUID) throws -> (note: Note, document: NoteDocument?)? {
        let result: (Note, StoredDocument?)? = try database.read { db in
            guard let note = try Note.filter(Note.Columns.id == id)
                .filter(Note.Columns.deletedAt == nil).fetchOne(db) else { return nil }
            let stored = try Self.loadStructured(id: id, in: db)
            guard let stored else {
                guard !note.hasImages else { throw PersistenceError.staleContent }
                return (note, nil)
            }
            guard stored.document.text == note.content, stored.document.hasImages == note.hasImages else { throw PersistenceError.staleContent }
            return (note, stored)
        }
        guard let result else { return nil }
        if let stored = result.1 { cachedDocument = (id, stored.document, stored.revision) }
        else if cachedDocument?.id == id { cachedDocument = nil }
        return (result.0, result.1?.document)
    }

    public func fetchDocument(id: UUID) throws -> NoteDocument? {
        guard let editable = try fetchEditable(id: id) else { return nil }
        return editable.document ?? NoteDocument(parts: [.text(editable.note.content)])
    }

    /// Captures the members and versions of the export in one read. Individual
    /// documents are then loaded one at a time without holding SQLite across file writes.
    public func exportSnapshot(for scope: NoteExportScope) throws -> [NoteExportSnapshot] {
        let snapshots: [NoteExportSnapshot] = try database.read { db in
            let keptOnly = scope == .kept
            let rows = try Row.fetchCursor(db, sql: """
                SELECT notes.*, note_document_edits.revision AS export_revision
                FROM notes LEFT JOIN note_document_edits ON note_document_edits.note_id = notes.id
                WHERE notes.deleted_at IS NULL AND (? = 0 OR notes.kept_at IS NOT NULL)
                ORDER BY notes.updated_at DESC, notes.rowid DESC
                """, arguments: [keptOnly])
            var entries: [(note: Note, revision: Int64?)] = []
            var meetingIDs: [UUID] = []
            while let row = try rows.next() {
                try Task.checkCancellation()
                if case let .selected(ids) = scope, !ids.contains(row["id"] as UUID) { continue }
                let note = try Note(row: row)
                let revision: Int64? = row["export_revision"]
                entries.append((note, revision))
                if note.origin == .meeting {
                    meetingIDs.append(note.id)
                }
            }
            let segmentsByNote = try Self.fetchMeetingSegmentsByNoteID(for: meetingIDs, in: db)
            let speakersByNote = try Self.fetchMeetingSpeakers(for: meetingIDs, in: db)
            return try entries.map { entry in
                let isMeeting = entry.note.origin == .meeting
                let notes = isMeeting ? try Self.fetchMeetingNotes(noteID: entry.note.id, in: db) : nil
                return NoteExportSnapshot(
                    note: entry.note,
                    documentRevision: entry.revision,
                    meeting: isMeeting ? try MeetingRecord.fetchOne(db, key: entry.note.id) : nil,
                    meetingSegments: segmentsByNote[entry.note.id] ?? [],
                    meetingSpeakers: speakersByNote[entry.note.id] ?? .init(),
                    meetingNotes: notes?.text ?? "",
                    meetingMoments: notes.map { MeetingMoments.moments(for: $0, in: segmentsByNote[entry.note.id] ?? []) } ?? []
                )
            }
        }
        if case let .selected(ids) = scope, snapshots.count != ids.count {
            throw NoteExportError.thoughtChanged
        }
        guard !snapshots.isEmpty else { throw NoteExportError.empty }
        return snapshots
    }

    public func documentForExport(_ snapshot: NoteExportSnapshot) throws -> NoteDocument {
        try database.read { db in
            var expected = snapshot.note
            guard let note = try Note.fetchOne(db, key: expected.id) else { throw NoteExportError.thoughtChanged }
            // A running meeting gains lines all the time. The snapshot holds the ones it exports.
            if let meeting = snapshot.meeting, meeting.endedAt == nil { expected.updatedAt = note.updatedAt }
            guard note.deletedAt == nil, note == expected,
                  note.content.utf8.elementsEqual(snapshot.note.content.utf8) else {
                throw NoteExportError.thoughtChanged
            }
            let stored = try Self.loadStructured(id: note.id, in: db)
            guard stored?.revision == snapshot.documentRevision else {
                throw NoteExportError.thoughtChanged
            }
            let document = stored?.document ?? NoteDocument(parts: [.text(note.content)])
            guard document.text.utf8.elementsEqual(note.content.utf8), document.hasImages == note.hasImages else {
                throw NoteExportError.invalidOutput
            }
            return document
        }
    }

    public func update(id: UUID, document: NoteDocument, ifCurrent expected: NoteDocument) throws {
        #if DEBUG
        testGate?.enter()
        #endif
        // A cached document is safe only with the database revision check below.
        var baseline = cachedDocument.flatMap { $0.id == id && $0.document == expected ? $0 : nil }
        if baseline == nil {
            let stored = try database.read { try Self.loadStructured(id: id, in: $0) }
            if let stored { baseline = (id, stored.document, stored.revision) }
        }
        if let baseline, baseline.document != expected { throw PersistenceError.staleContent }
        guard document.version == NoteDocument.currentVersion else { throw NoteDocument.DocumentError.unsupportedVersion }
        let textOnly = baseline != nil && Self.imagesMatch(expected, document)
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        let segments = textOnly ? try encoder.encode(Self.textSegments(document)) : nil
        let bytes: Data?
        if textOnly { bytes = nil }
        else {
            try document.validate()
            bytes = try encoder.encode(document)
        }
        let newRevision: Int64 = try database.write { db in
            guard let existing = try Note.filter(Note.Columns.id == id)
                .filter(Note.Columns.deletedAt == nil).fetchOne(db),
                  existing.content == expected.text, existing.hasImages == expected.hasImages else {
                throw PersistenceError.staleContent
            }
            if document == expected {
                if let baseline {
                    let revision = try Int64.fetchOne(db, sql: "SELECT revision FROM note_document_edits JOIN note_document_bases USING (note_id) WHERE note_id = ?", arguments: [id])
                    guard revision == baseline.revision else { throw PersistenceError.staleContent }
                    return baseline.revision
                }
                guard try !Self.hasDocument(id: id, in: db) else { throw PersistenceError.staleContent }
                return 0
            }
            if let baseline {
                // CAS uses a small separate row; SQLite never rewrites the image blob for text edits.
                try db.execute(sql: "UPDATE note_document_edits SET revision = revision + 1, text_segments = ? WHERE note_id = ? AND revision = ? AND EXISTS (SELECT 1 FROM note_document_bases WHERE note_id = ?)", arguments: [segments, id, baseline.revision, id])
                guard db.changesCount == 1 else { throw PersistenceError.staleContent }
                if let bytes {
                    try db.execute(sql: "UPDATE note_document_bases SET document = ? WHERE note_id = ?", arguments: [bytes, id])
                    guard db.changesCount == 1 else { throw PersistenceError.staleContent }
                }
            } else {
                guard try !Self.hasDocument(id: id, in: db), let bytes else { throw PersistenceError.staleContent }
                try db.execute(sql: "INSERT INTO note_document_bases (note_id, document) VALUES (?, ?)", arguments: [id, bytes])
                try db.execute(sql: "INSERT INTO note_document_edits (note_id, revision) VALUES (?, 0)", arguments: [id])
            }
            try Note.filter(Note.Columns.id == id).updateAll(db, [
                Note.Columns.content.set(to: document.text),
                Note.Columns.hasImages.set(to: document.hasImages),
                Note.Columns.updatedAt.set(to: Date()),
            ])
            return baseline.map { $0.revision + 1 } ?? 0
        }
        if baseline != nil || document != expected { cachedDocument = (id, document, newRevision) }
    }

    private nonisolated static func hasDocument(id: UUID, in db: Database) throws -> Bool {
        try Bool.fetchOne(db, sql: "SELECT EXISTS(SELECT 1 FROM note_document_bases WHERE note_id = ?)", arguments: [id]) ?? false
    }

    public func refinementRevisions(for noteID: UUID) throws -> [RefinementRevision] {
        try database.read { database in
            try RefinementRevision
                .filter(Column("note_id") == noteID)
                .order(Column("created_at"), Column.rowID)
                .fetchAll(database)
        }
    }

    /// The latest editable note. Meeting transcripts open in their own window, never in the Scratchpad.
    public func fetchMostRecent() throws -> Note? {
        try database.read { database in
            try Note
                .filter(Note.Columns.deletedAt == nil)
                .filter(Note.Columns.origin != Note.Origin.meeting.rawValue)
                .order(Note.Columns.updatedAt.desc, Column.rowID.desc)
                .fetchOne(database)
        }
    }

    public func recent(limit: Int, scope: NoteBrowseScope = .all) throws -> [Note] {
        guard limit > 0 else { return [] }

        return try database.read { database in
            try Self.scopedRequest(for: scope)
                .order(Self.listDate(in: scope).desc, Column.rowID.desc)
                .limit(limit)
                .fetchAll(database)
        }
    }

    public func fetchAllNonDeleted(scope: NoteBrowseScope = .all) throws -> [Note] {
        try database.read { database in
            try Self.scopedRequest(for: scope)
                .order(Self.listDate(in: scope).desc, Column.rowID.desc)
                .fetchAll(database)
        }
    }

    /// Unkept notes created strictly before `cutoff`, oldest first. `cutoff` is exclusive:
    /// a note created at that instant is not included. Discarded notes and Dictate copies
    /// (Dictation History, not Thoughts) and meeting transcripts stay out, as do `excluding` ids. `limit` caps the rows read.
    public func fetchUnkeptCreatedBefore(
        _ cutoff: Date,
        excluding excludedIDs: Set<UUID> = [],
        limit: Int? = nil
    ) throws -> [Note] {
        try database.read { database in
            var request = Note
                .filter(Note.Columns.deletedAt == nil)
                .filter(Note.Columns.keptAt == nil)
                .filter(Note.Columns.origin != Note.Origin.dictation.rawValue)
                .filter(Note.Columns.origin != Note.Origin.meeting.rawValue)
                .filter(Note.Columns.createdAt < cutoff)
            if !excludedIDs.isEmpty {
                request = request.filter(!excludedIDs.contains(Note.Columns.id))
            }
            request = request.order(Note.Columns.createdAt.asc, Column.rowID.asc)
            if let limit {
                request = request.limit(max(0, limit))
            }
            return try request.fetchAll(database)
        }
    }

    /// Completes the launch check with the part that needs no waiting for: a damaged search index
    /// is built again from the notes, which are only read.
    /// Returns the number of indexes rebuilt.
    @discardableResult
    public nonisolated func repairSearchIndexes() async throws -> Int {
        let damaged = try await AppDatabase.damagedSearchIndexes(at: databaseURL)
        for index in damaged {
            let name = index.quotedDatabaseIdentifier
            try await database.write { try $0.execute(sql: "INSERT INTO \(name)(\(name)) VALUES('rebuild')") }
        }
        return damaged.count
    }

    /// Runs beside saves on its own connection. Cancelling the task stops the query.
    public nonisolated func search(_ query: String, limit: Int, scope: NoteBrowseScope = .all) async throws -> [Note] {
        let normalizedQuery = query.precomposedStringWithCanonicalMapping
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalizedQuery.isEmpty else {
            return try await recent(limit: limit, scope: scope)
        }
        guard limit > 0,
              let pattern = FTS5Pattern(matchingAllPrefixesIn: normalizedQuery)
        else {
            return []
        }

        let scopeClause = Self.scopeSQLCondition(scope)
        // One letter matches almost everything, so ranking says nothing and costs the most.
        if normalizedQuery.count == 1 {
            return try await reader.read { database in
                let notes = try Note.fetchAll(
                    database,
                    sql: """
                        SELECT notes.* FROM notes INDEXED BY notes_active_updated
                        WHERE notes.deleted_at IS NULL AND notes.origin != 'meeting'
                          \(scopeClause)
                          AND notes.rowid IN (SELECT rowid FROM notes_fts WHERE notes_fts MATCH ?)
                        ORDER BY notes.updated_at DESC, notes.rowid DESC
                        LIMIT ?
                        """,
                    arguments: [pattern, limit]
                )
                guard scope.includesMeetings else { return notes }
                let meetings = try Self.meetings(with: [normalizedQuery], limit: limit, in: database)
                guard !notes.isEmpty, !meetings.isEmpty else { return notes + meetings }
                return Array((notes + meetings).sorted { $0.listDate > $1.listDate }.prefix(limit))
            }
        }
        return try await reader.read { database in
            // Execute both FTS5 queries directly so SQLite always evaluates bm25() on the
            // driving virtual table cursor, then merge and deduplicate within this snapshot.
            let noteRows = try Row.fetchAll(
                database,
                sql: """
                    SELECT notes.*,
                           notes.rowid AS sort_rowid,
                           bm25(notes_fts)
                             - CASE WHEN notes.kept_at IS NOT NULL THEN 0.15
                                    WHEN notes.origin != 'dictation' THEN 0.05
                                    ELSE 0.0 END AS sort_rank
                    FROM notes
                    JOIN notes_fts ON notes_fts.rowid = notes.rowid
                    WHERE notes_fts MATCH ?
                      AND notes.deleted_at IS NULL
                      \(scopeClause)
                    ORDER BY sort_rank ASC,
                             \(Self.listDateSQL) DESC,
                             notes.rowid DESC
                    LIMIT ?
                    """,
                arguments: [pattern, limit]
            )
            // Note: bm25() scores from `notes_fts` and `meeting_segments_fts` come from
            // separate tables/corpora and are not directly comparable; the +0.1 offset on
            // transcript-only hits is a pragmatic heuristic favoring direct note matches.
            // MATERIALIZED keeps bm25() on the driving FTS5 cursor before GROUP BY/LIMIT.
            let segmentRows = try Row.fetchAll(
                database,
                sql: """
                    WITH segment_hits AS MATERIALIZED (
                        SELECT ms.note_id AS note_id,
                               notes.rowid AS sort_rowid,
                               notes.created_at AS created_at,
                               bm25(meeting_segments_fts)
                                 + 0.1
                                 - CASE WHEN notes.kept_at IS NOT NULL THEN 0.15
                                        WHEN notes.origin != 'dictation' THEN 0.05
                                        ELSE 0.0 END AS sort_rank
                        FROM meeting_segments_fts
                        JOIN meeting_segments ms ON ms.id = meeting_segments_fts.rowid
                        JOIN notes ON notes.id = ms.note_id
                        WHERE meeting_segments_fts MATCH ?
                          AND notes.deleted_at IS NULL
                          \(scopeClause)
                    )
                    SELECT note_id,
                           sort_rowid,
                           created_at,
                           MIN(sort_rank) AS sort_rank
                    FROM segment_hits
                    GROUP BY note_id
                    ORDER BY sort_rank ASC,
                             created_at DESC,
                             sort_rowid DESC
                    LIMIT ?
                    """,
                arguments: [pattern, limit]
            )

            let ownNoteRows = try Row.fetchAll(
                database,
                sql: """
                    SELECT meetings.note_id AS note_id,
                           notes.rowid AS sort_rowid,
                           notes.created_at AS created_at,
                           bm25(meeting_own_notes_fts)
                             + 0.1
                             - CASE WHEN notes.kept_at IS NOT NULL THEN 0.15 ELSE 0.05 END AS sort_rank
                    FROM meeting_own_notes_fts
                    JOIN meetings ON meetings.rowid = meeting_own_notes_fts.rowid
                    JOIN notes ON notes.id = meetings.note_id
                    WHERE meeting_own_notes_fts MATCH ?
                      AND notes.deleted_at IS NULL
                      \(scopeClause)
                    ORDER BY sort_rank ASC
                    LIMIT ?
                    """,
                arguments: [pattern, limit]
            )

            struct Candidate {
                let id: UUID
                let rank: Double
                let listDate: Date
                let rowID: Int64
            }

            var notesByID: [UUID: Note] = [:]
            var bestByID: [UUID: Candidate] = [:]
            bestByID.reserveCapacity(noteRows.count)

            for row in noteRows {
                let note = try Note(row: row)
                let candidate = Candidate(
                    id: note.id,
                    rank: row["sort_rank"],
                    listDate: note.listDate,
                    rowID: row["sort_rowid"]
                )
                notesByID[note.id] = note
                if let existing = bestByID[note.id], existing.rank <= candidate.rank {
                    continue
                }
                bestByID[note.id] = candidate
            }

            for row in segmentRows + ownNoteRows {
                let id: UUID = row["note_id"]
                let candidate = Candidate(
                    id: id,
                    rank: row["sort_rank"],
                    listDate: row["created_at"],
                    rowID: row["sort_rowid"]
                )
                if let existing = bestByID[id], existing.rank <= candidate.rank {
                    continue
                }
                bestByID[id] = candidate
            }

            let ranked = bestByID.values
                .sorted { lhs, rhs in
                    if lhs.rank != rhs.rank { return lhs.rank < rhs.rank }
                    if lhs.listDate != rhs.listDate { return lhs.listDate > rhs.listDate }
                    return lhs.rowID > rhs.rowID
                }
                .prefix(limit)

            let missingIDs = ranked.map(\.id).filter { notesByID[$0] == nil }
            if !missingIDs.isEmpty {
                let placeholders = Array(repeating: "?", count: missingIDs.count).joined(separator: ",")
                let fetchedNotes = try Note.fetchAll(
                    database,
                    sql: "SELECT * FROM notes WHERE id IN (\(placeholders)) AND deleted_at IS NULL",
                    arguments: StatementArguments(missingIDs)
                )
                for note in fetchedNotes {
                    notesByID[note.id] = note
                }
            }

            let whole = ranked.compactMap { notesByID[$0.id] }
            guard scope.includesMeetings, whole.count < limit else { return whole }
            // Words said apart, or a name, tell less than all of them in one place, so these come last.
            let words = normalizedQuery.split(whereSeparator: \.isWhitespace).map(String.init)
            let apart = try Self.meetings(
                with: words, excluding: whole.filter { $0.origin == .meeting }.map(\.id), limit: limit - whole.count, in: database
            )
            return whole + apart
        }
    }

    /// A longer query is a pasted passage, which stands in one place or nowhere.
    private nonisolated static let mostWordsApart = 30

    /// Meetings where every word stands somewhere: in the name, the notes, any line or a speaker's name. Newest first.
    private nonisolated static func meetings(
        with words: [String], excluding found: [UUID] = [], limit: Int, in database: Database
    ) throws -> [Note] {
        guard words.count <= mostWordsApart else { return [] }
        var conditions = ""
        var arguments = StatementArguments(found)
        let names = try speakerNames(in: database)
        // A long word is the rarer one. A meeting without it is not asked about the others.
        for word in words.sorted(by: { $0.count > $1.count }) {
            guard let pattern = FTS5Pattern(matchingAllPrefixesIn: word) else { continue }
            let named = names.filter { matches($0.value, word) }.map(\.key)
            conditions += """
                 AND (
                  notes.rowid IN (SELECT rowid FROM notes_fts WHERE notes_fts MATCH ?)
                  OR notes.id IN (\(placeholders(named.count)))
                  OR EXISTS (
                    SELECT 1 FROM meetings WHERE meetings.note_id = notes.id AND meetings.rowid IN
                      (SELECT rowid FROM meeting_own_notes_fts WHERE meeting_own_notes_fts MATCH ?)
                  )
                  OR EXISTS (
                    SELECT 1 FROM meeting_segments ms WHERE ms.note_id = notes.id AND ms.id IN
                      (SELECT rowid FROM meeting_segments_fts WHERE meeting_segments_fts MATCH ?)
                  )
                )
                """
            arguments += [pattern] + StatementArguments(named) + [pattern, pattern]
        }
        guard !conditions.isEmpty else { return [] }
        return try Note.fetchAll(
            database,
            sql: """
                SELECT notes.* FROM notes
                WHERE notes.origin = 'meeting' AND notes.deleted_at IS NULL
                  AND notes.id NOT IN (\(placeholders(found.count)))
                  \(conditions)
                ORDER BY notes.created_at DESC, notes.rowid DESC
                LIMIT ?
                """,
            arguments: arguments + [limit]
        )
    }

    /// The names given in each meeting, in the words the search index would make of them.
    private nonisolated static func speakerNames(in database: Database) throws -> [UUID: [Substring]] {
        var names: [UUID: [Substring]] = [:]
        for row in try Row.fetchAll(database, sql: "SELECT note_id, name FROM meeting_speakers") {
            names[row["note_id"], default: []] += indexedWords(row["name"])
        }
        return names
    }

    private nonisolated static func matches(_ name: [Substring], _ word: String) -> Bool {
        indexedWords(word).allSatisfy { part in name.contains { $0.hasPrefix(part) } }
    }

    private nonisolated static func indexedWords(_ text: String) -> [Substring] {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .split { !$0.isLetter && !$0.isNumber }
    }

    private nonisolated static func placeholders(_ count: Int) -> String {
        Array(repeating: "?", count: count).joined(separator: ",")
    }

    /// Returns the best matching transcript excerpt per meeting note for `query`,
    /// omitting notes whose own text already matches it.
    /// Intended for batch enrichment of search results without N+1 queries.
    public nonisolated func searchMeetingSnippets(for noteIDs: [UUID], matching query: String) async throws -> [UUID: String] {
        guard !noteIDs.isEmpty else { return [:] }
        let normalizedQuery = query.precomposedStringWithCanonicalMapping
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalizedQuery.isEmpty,
              let pattern = FTS5Pattern(matchingAllPrefixesIn: normalizedQuery)
        else {
            return [:]
        }

        return try await reader.read { database in
            var result: [UUID: String] = [:]
            for chunkStart in stride(from: 0, to: noteIDs.count, by: 500) {
                let chunk = Array(noteIDs[chunkStart..<min(chunkStart + 500, noteIDs.count)])
                let placeholders = Array(repeating: "?", count: chunk.count).joined(separator: ",")
                let speakers = try Self.fetchMeetingSpeakers(for: chunk, in: database)
                var arguments: [any DatabaseValueConvertible] = [pattern]
                arguments.append(contentsOf: chunk)
                arguments.append(pattern)
                let rows = try Row.fetchCursor(
                    database,
                    sql: """
                        SELECT ms.*
                        FROM meeting_segments_fts
                        JOIN meeting_segments ms ON ms.id = meeting_segments_fts.rowid
                        JOIN notes ON notes.id = ms.note_id
                        WHERE meeting_segments_fts MATCH ?
                          AND notes.deleted_at IS NULL
                          AND ms.note_id IN (\(placeholders))
                          AND notes.rowid NOT IN (SELECT rowid FROM notes_fts WHERE notes_fts MATCH ?)
                        ORDER BY bm25(meeting_segments_fts) ASC, ms.start_ms ASC, ms.id ASC
                        """,
                    arguments: StatementArguments(arguments)
                )
                // Best passage first; a long meeting can have thousands more that are not needed.
                while let row = try rows.next() {
                    let noteID: UUID = row["note_id"]
                    guard result[noteID] == nil else { continue }
                    result[noteID] = MeetingTranscriptFormatter.searchSnippet(
                        for: try MeetingSegment(row: row),
                        matching: normalizedQuery,
                        speakers: speakers[noteID] ?? .init()
                    )
                }
                let ownNotes = try Row.fetchAll(
                    database,
                    sql: """
                        SELECT meetings.note_id, meetings.notes
                        FROM meeting_own_notes_fts
                        JOIN meetings ON meetings.rowid = meeting_own_notes_fts.rowid
                        JOIN notes ON notes.id = meetings.note_id
                        WHERE meeting_own_notes_fts MATCH ?
                          AND notes.deleted_at IS NULL
                          AND meetings.note_id IN (\(placeholders))
                          AND notes.rowid NOT IN (SELECT rowid FROM notes_fts WHERE notes_fts MATCH ?)
                        """,
                    arguments: StatementArguments(arguments)
                )
                for row in ownNotes where result[row["note_id"]] == nil {
                    result[row["note_id"]] = MeetingTranscriptFormatter.searchSnippet(
                        in: row["notes"], matching: normalizedQuery, prefix: String(localized: "Notes — ", comment: "Search result: the match is in the meeting notes you wrote")
                    )
                }
                // Words said apart have no line with all of them: the first with the longest one stands for the rest.
                let words = normalizedQuery.split(whereSeparator: \.isWhitespace).map(String.init)
                for word in words.sorted(by: { $0.count > $1.count }) where (2...Self.mostWordsApart).contains(words.count) {
                    let missing = chunk.filter { result[$0] == nil }
                    guard !missing.isEmpty else { break }
                    guard let wordPattern = FTS5Pattern(matchingAllPrefixesIn: word) else { continue }
                    let lines = try MeetingSegment.fetchAll(
                        database,
                        sql: """
                            SELECT ms.*
                            FROM notes
                            JOIN meeting_segments ms ON ms.id = (
                                SELECT id FROM meeting_segments
                                WHERE note_id = notes.id
                                  AND id IN (SELECT rowid FROM meeting_segments_fts WHERE meeting_segments_fts MATCH ?)
                                ORDER BY start_ms ASC, id ASC
                                LIMIT 1
                            )
                            WHERE notes.id IN (\(Self.placeholders(missing.count)))
                              AND notes.deleted_at IS NULL
                              AND notes.rowid NOT IN (SELECT rowid FROM notes_fts WHERE notes_fts MATCH ?)
                            """,
                        arguments: [wordPattern] + StatementArguments(missing) + [pattern]
                    )
                    for line in lines {
                        result[line.noteID] = MeetingTranscriptFormatter.searchSnippet(
                            for: line, matching: word, speakers: speakers[line.noteID] ?? .init()
                        )
                    }
                }
            }
            return result
        }
    }

    private nonisolated static func scopedRequest(for scope: NoteBrowseScope) -> QueryInterfaceRequest<Note> {
        let base = Note.filter(Note.Columns.deletedAt == nil)
        switch scope {
        case .thoughts:
            return base
                .filter(Note.Columns.origin != Note.Origin.meeting.rawValue)
                .filter(Note.Columns.origin != Note.Origin.dictation.rawValue || Note.Columns.keptAt != nil)
        case .dictationHistory:
            return base.filter(Note.Columns.origin == Note.Origin.dictation.rawValue && Note.Columns.keptAt == nil)
        case .meetings:
            return base.filter(Note.Columns.origin == Note.Origin.meeting.rawValue)
        case .all:
            return base
        }
    }

    /// `Note.listDate` in SQL. Lists without meetings order by the plain column, which has an index.
    private nonisolated static func listDate(in scope: NoteBrowseScope) -> SQLExpression {
        switch scope {
        case .thoughts, .dictationHistory: Note.Columns.updatedAt.sqlExpression
        case .meetings: Note.Columns.createdAt.sqlExpression
        case .all: SQL(sql: listDateSQL).sqlExpression
        }
    }

    private nonisolated static let listDateSQL =
        "CASE WHEN notes.origin = 'meeting' THEN notes.created_at ELSE notes.updated_at END"

    private nonisolated static func scopeSQLCondition(_ scope: NoteBrowseScope) -> String {
        switch scope {
        case .thoughts:
            "AND notes.origin != 'meeting' AND (notes.origin != 'dictation' OR notes.kept_at IS NOT NULL)"
        case .dictationHistory:
            "AND (notes.origin = 'dictation' AND notes.kept_at IS NULL)"
        case .meetings:
            "AND notes.origin = 'meeting'"
        case .all:
            ""
        }
    }

    @discardableResult
    public func delete(id: UUID) throws -> NoteDiscardReceipt? {
        let receipt: NoteDiscardReceipt? = try database.write { database in
            let deletedAt = Date()
            let count = try Note
                .filter(Note.Columns.id == id)
                .filter(Note.Columns.deletedAt == nil)
                .updateAll(database, [
                    Note.Columns.deletedAt.set(to: deletedAt),
                ])
            return count == 1 ? NoteDiscardReceipt(noteID: id, deletedAt: deletedAt) : nil
        }
        if let receipt { recordDiscardReceipt(receipt) }
        return receipt
    }

    /// Discard every id in one transaction. Undo restores all of them atomically.
    @discardableResult
    public func delete(ids: Set<UUID>) throws -> [NoteDiscardReceipt] {
        guard !ids.isEmpty else { return [] }
        let sortedIDs = ids.sorted { $0.uuidString < $1.uuidString }
        let receipts: [NoteDiscardReceipt] = try database.write { database in
            let deletedAt = Date()
            var receipts: [NoteDiscardReceipt] = []
            receipts.reserveCapacity(sortedIDs.count)
            for chunkStart in stride(from: 0, to: sortedIDs.count, by: 500) {
                let chunk = Array(sortedIDs[chunkStart..<min(chunkStart + 500, sortedIDs.count)])
                let placeholders = Array(repeating: "?", count: chunk.count).joined(separator: ",")
                let activeIDs = try UUID.fetchAll(
                    database,
                    sql: "SELECT id FROM notes WHERE id IN (\(placeholders)) AND deleted_at IS NULL",
                    arguments: StatementArguments(chunk)
                )
                guard !activeIDs.isEmpty else { continue }
                let updatePlaceholders = Array(repeating: "?", count: activeIDs.count).joined(separator: ",")
                var arguments: [any DatabaseValueConvertible] = [deletedAt]
                arguments.append(contentsOf: activeIDs)
                try database.execute(
                    sql: "UPDATE notes SET deleted_at = ? WHERE id IN (\(updatePlaceholders)) AND deleted_at IS NULL",
                    arguments: StatementArguments(arguments)
                )
                let activeSet = Set(activeIDs)
                for id in chunk where activeSet.contains(id) {
                    receipts.append(NoteDiscardReceipt(noteID: id, deletedAt: deletedAt))
                }
            }
            return receipts
        }
        // A batch is restored whole or not at all.
        let limit = max(Self.maxDiscardReceipts, receipts.count)
        for receipt in receipts { recordDiscardReceipt(receipt, limit: limit) }
        return receipts
    }

    public func restoreDiscards(_ receipts: [NoteDiscardReceipt]) throws -> [Note] {
        guard !receipts.isEmpty else { return [] }
        guard Set(receipts.map(\.noteID)).count == receipts.count else {
            throw PersistenceError.staleContent
        }
        for receipt in receipts {
            guard discardReceipts[receipt.noteID] == receipt else { throw PersistenceError.staleContent }
        }
        let restored = try database.write { database in
            var restored: [Note] = []
            for receipt in receipts {
                let count = try Note
                    .filter(Note.Columns.id == receipt.noteID)
                    .filter(Note.Columns.deletedAt == receipt.deletedAt)
                    .updateAll(database, [Note.Columns.deletedAt.set(to: nil)])
                guard count == 1, let note = try Note.fetchOne(database, key: receipt.noteID) else {
                    throw PersistenceError.staleContent
                }
                restored.append(note)
            }
            return restored
        }
        for receipt in receipts { removeDiscardReceipt(for: receipt.noteID) }
        return restored
    }

    public func restoreDiscard(_ receipt: NoteDiscardReceipt) throws -> Note {
        guard discardReceipts[receipt.noteID] == receipt else { throw PersistenceError.staleContent }
        let note = try database.write { database in
            let count = try Note
                .filter(Note.Columns.id == receipt.noteID)
                .filter(Note.Columns.deletedAt == receipt.deletedAt)
                .updateAll(database, [Note.Columns.deletedAt.set(to: nil)])
            guard count == 1, let note = try Note.fetchOne(database, key: receipt.noteID) else {
                throw PersistenceError.staleContent
            }
            return note
        }
        removeDiscardReceipt(for: receipt.noteID)
        return note
    }

    /// Permanently deletes soft-deleted notes older than `days`, removing dependent
    /// `refinement_revisions` rows first to respect foreign key constraints.
    @discardableResult
    public func purgeExpiredSoftDeletedNotes(olderThanDays days: Int = 7, now: Date = Date()) throws -> Int {
        let cutoff = now.addingTimeInterval(-Double(days) * 86_400)
        let expiredIDs: [UUID] = try database.write { database in
            let ids = try UUID.fetchAll(
                database,
                sql: "SELECT id FROM notes WHERE deleted_at IS NOT NULL AND deleted_at < ?",
                arguments: [cutoff]
            )
            guard !ids.isEmpty else { return [] }
            for chunkStart in stride(from: 0, to: ids.count, by: 500) {
                let chunk = Array(ids[chunkStart..<min(chunkStart + 500, ids.count)])
                let placeholders = Array(repeating: "?", count: chunk.count).joined(separator: ",")
                let args = StatementArguments(chunk)
                try database.execute(
                    sql: "DELETE FROM refinement_revisions WHERE note_id IN (\(placeholders))",
                    arguments: args
                )
                // Delete meeting segments explicitly so FTS5 triggers always run before removing notes.
                try database.execute(
                    sql: "DELETE FROM meeting_segments WHERE note_id IN (\(placeholders))",
                    arguments: args
                )
                try database.execute(
                    sql: "DELETE FROM meetings WHERE note_id IN (\(placeholders))",
                    arguments: args
                )
                try database.execute(
                    sql: "DELETE FROM notes WHERE id IN (\(placeholders))",
                    arguments: args
                )
            }
            return ids
        }
        for id in expiredIDs {
            removeDiscardReceipt(for: id)
            if cachedDocument?.id == id { cachedDocument = nil }
        }
        return expiredIDs.count
    }

    public func backup(to destinationURL: URL) throws {
        let parentDirectory = destinationURL.deletingLastPathComponent()
        if !FileManager.default.fileExists(atPath: parentDirectory.path) {
            try FileManager.default.createDirectory(at: parentDirectory, withIntermediateDirectories: true)
        }
        let stagingURL = FileManager.default.temporaryDirectory
            .appending(path: "rasc-backup-\(UUID().uuidString).sqlite")
        defer {
            try? FileManager.default.removeItem(at: stagingURL)
            try? FileManager.default.removeItem(at: URL(fileURLWithPath: stagingURL.path + "-wal"))
            try? FileManager.default.removeItem(at: URL(fileURLWithPath: stagingURL.path + "-shm"))
        }

        do {
            let target = try DatabaseQueue(path: stagingURL.path)
            try database.backup(to: target)
            try target.close()
        } catch {
            throw error
        }
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: stagingURL.path)

        let tempSiblingURL = parentDirectory.appending(path: ".\(destinationURL.lastPathComponent).tmp-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tempSiblingURL) }

        FileManager.default.createFile(
            atPath: tempSiblingURL.path,
            contents: nil,
            attributes: [.posixPermissions: 0o600]
        )
        do {
            let reader = try FileHandle(forReadingFrom: stagingURL)
            defer { try? reader.close() }
            let writer = try FileHandle(forWritingTo: tempSiblingURL)
            var closedWriter = false
            defer {
                if !closedWriter { try? writer.close() }
            }
            while true {
                let chunk = try reader.read(upToCount: 1_048_576)
                guard let chunk, !chunk.isEmpty else { break }
                try writer.write(contentsOf: chunk)
            }
            try writer.synchronize()
            try writer.close()
            closedWriter = true
        } catch {
            throw error
        }

        if FileManager.default.fileExists(atPath: destinationURL.path) {
            _ = try FileManager.default.replaceItemAt(destinationURL, withItemAt: tempSiblingURL)
        } else {
            try FileManager.default.moveItem(at: tempSiblingURL, to: destinationURL)
        }
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: destinationURL.path)
    }

    // MARK: - Meeting Notes

    public func createMeetingNote(
        startedAt: Date = Date(),
        initialText: String = "",
        callApp: String? = nil
    ) throws -> (note: Note, meeting: MeetingRecord) {
        #if DEBUG
        testGate?.enter()
        #endif
        return try database.write { database in
            let note = Note(
                id: UUID(),
                content: initialText,
                createdAt: startedAt,
                updatedAt: startedAt,
                deletedAt: nil,
                keptAt: nil,
                origin: .meeting
            )
            try note.insert(database)
            let meeting = MeetingRecord(noteID: note.id, startedAt: startedAt, callApp: callApp)
            try meeting.insert(database)
            return (note, meeting)
        }
    }

    /// Saves the transcript of a file in one write, so there is never half of one. It is a meeting with one
    /// voice, dated when it was transcribed, that lasted as long as the file.
    public func createFileTranscript(
        title: String,
        transcribedAt: Date = Date(),
        duration: TimeInterval,
        lines: [(startMs: Int64, endMs: Int64, text: String)]
    ) throws -> UUID {
        try database.write { database in
            let note = Note(
                id: UUID(),
                content: title,
                createdAt: transcribedAt,
                updatedAt: transcribedAt,
                deletedAt: nil,
                keptAt: nil,
                origin: .meeting
            )
            try note.insert(database)
            try MeetingRecord(
                noteID: note.id, startedAt: transcribedAt,
                endedAt: transcribedAt.addingTimeInterval(max(0, duration)), fromFile: true
            ).insert(database)
            for line in lines {
                var segment = MeetingSegment(
                    noteID: note.id, track: .others, startMs: line.startMs, endMs: line.endMs, text: line.text
                )
                try segment.insert(database)
            }
            return note.id
        }
    }

    @discardableResult
    public func appendMeetingSegment(_ segment: MeetingSegment) throws -> MeetingSegment {
        #if DEBUG
        testGate?.enter()
        #endif
        return try database.write { database in
            guard let existingUpdatedAt = try Date.fetchOne(
                database,
                sql: "SELECT updated_at FROM notes WHERE id = ? AND deleted_at IS NULL",
                arguments: [segment.noteID]
            ) else {
                throw PersistenceError.staleContent
            }
            var copy = segment
            try copy.insert(database)
            let updatedAt = max(existingUpdatedAt, Date())
            try database.execute(
                sql: "UPDATE notes SET updated_at = ? WHERE id = ? AND deleted_at IS NULL",
                arguments: [updatedAt, segment.noteID]
            )
            return copy
        }
    }

    @discardableResult
    public func appendMeetingSegment(
        noteID: UUID,
        track: MeetingTrack,
        startMs: Int64,
        endMs: Int64,
        text: String
    ) throws -> MeetingSegment {
        try appendMeetingSegment(
            MeetingSegment(noteID: noteID, track: track, startMs: startMs, endMs: endMs, text: text)
        )
    }

    /// Replaces the words of a saved segment. Returns false when the segment or its note is gone.
    @discardableResult
    public func reviseMeetingSegment(id: Int64, noteID: UUID, text: String) throws -> Bool {
        try database.write { database in
            try database.execute(
                sql: """
                    UPDATE meeting_segments SET text = ?
                    WHERE id = ? AND note_id = ?
                      AND EXISTS (SELECT 1 FROM notes WHERE notes.id = ? AND notes.deleted_at IS NULL)
                    """,
                arguments: [text, id, noteID, noteID]
            )
            return database.changesCount > 0
        }
    }

    /// Saves what the person typed about a meeting, with when each line was written. Returns false when it is
    /// missing or discarded.
    @discardableResult
    public func setMeetingNotes(_ notes: MeetingNotes, noteID: UUID) throws -> Bool {
        try updateMeetingNote(noteID) { try Self.writeMeetingNotes(notes, noteID: noteID, in: $0) }
    }

    /// The same for text whose times are not known: lines already there keep theirs, new ones get none.
    @discardableResult
    public func setMeetingNotes(_ text: String, noteID: UUID) throws -> Bool {
        try updateMeetingNote(noteID) { database in
            var notes = try Self.fetchMeetingNotes(noteID: noteID, in: database) ?? .init()
            notes.edit(to: text, atMs: nil)
            try Self.writeMeetingNotes(notes, noteID: noteID, in: database)
        }
    }

    public func fetchMeetingNotes(noteID: UUID) throws -> MeetingNotes? {
        try database.read { try Self.fetchMeetingNotes(noteID: noteID, in: $0) }
    }

    private nonisolated static func writeMeetingNotes(_ notes: MeetingNotes, noteID: UUID, in database: Database) throws {
        try database.execute(sql: "UPDATE meetings SET notes = ? WHERE note_id = ?", arguments: [notes.text, noteID])
        try database.execute(sql: "DELETE FROM meeting_note_times WHERE note_id = ?", arguments: [noteID])
        for (line, time) in notes.timeByLine {
            try database.execute(
                sql: "INSERT INTO meeting_note_times (note_id, line, time_ms) VALUES (?, ?, ?)", arguments: [noteID, line, time]
            )
        }
    }

    private nonisolated static func fetchMeetingNotes(noteID: UUID, in database: Database) throws -> MeetingNotes? {
        guard let text = try String.fetchOne(
            database, sql: "SELECT notes FROM meetings WHERE note_id = ?", arguments: [noteID]
        ) else { return nil }
        let rows = try Row.fetchAll(
            database, sql: "SELECT line, time_ms FROM meeting_note_times WHERE note_id = ?", arguments: [noteID]
        )
        return MeetingNotes(text: text, times: Dictionary(uniqueKeysWithValues: rows.map { ($0["line"], $0["time_ms"]) }))
    }

    /// Corrects or removes saved lines, or takes that back, in one write: all of it or, when a line is no longer
    /// what the change expects, none of it.
    @discardableResult
    public func applyMeetingChange(_ change: MeetingTranscriptChange) throws -> Bool {
        do {
            return try updateMeetingNote(change.noteID) { database in
                let after = Dictionary(uniqueKeysWithValues: change.after.compactMap { line in line.id.map { ($0, line) } })
                for line in change.before {
                    guard let id = line.id else { throw PersistenceError.staleContent }
                    if let changed = after[id] {
                        try database.execute(
                            sql: "UPDATE meeting_segments SET text = ? WHERE id = ? AND note_id = ? AND text = ?",
                            arguments: [changed.text, id, change.noteID, line.text]
                        )
                    } else {
                        try database.execute(
                            sql: "DELETE FROM meeting_segments WHERE id = ? AND note_id = ? AND text = ?",
                            arguments: [id, change.noteID, line.text]
                        )
                    }
                    guard database.changesCount > 0 else { throw PersistenceError.staleContent }
                }
                let known = Set(change.before.compactMap(\.id))
                for var line in change.after where line.id.map(known.contains) != true { try line.insert(database) }
            }
        } catch PersistenceError.staleContent {
            return false
        }
    }

    public func fetchMeetingSpeakers(noteID: UUID) throws -> MeetingSpeakers {
        try database.read { try Self.fetchMeetingSpeakers(for: [noteID], in: $0)[noteID] ?? .init() }
    }

    /// Names one voice, everywhere it speaks in this meeting. An empty name gives back the default one.
    @discardableResult
    public func nameMeetingSpeaker(_ speaker: Int, as name: String, noteID: UUID) throws -> Bool {
        try updateMeetingNote(noteID) { database in
            guard let name = MeetingSpeakers.normalizedName(name) else {
                try database.execute(
                    sql: "DELETE FROM meeting_speakers WHERE note_id = ? AND speaker = ?", arguments: [noteID, speaker]
                )
                // A numbered voice exists only by its name, so its lines go back to the others.
                if speaker != MeetingSpeakers.everyoneElse {
                    try database.execute(
                        sql: "UPDATE meeting_segments SET speaker = NULL WHERE note_id = ? AND speaker = ?",
                        arguments: [noteID, speaker]
                    )
                }
                return
            }
            try database.execute(
                sql: """
                    INSERT INTO meeting_speakers (note_id, speaker, name) VALUES (?, ?, ?)
                    ON CONFLICT (note_id, speaker) DO UPDATE SET name = excluded.name
                    """,
                arguments: [noteID, speaker, name]
            )
        }
    }

    /// Tells voices apart on the others' side: segment id to speaker, from 1.
    @discardableResult
    public func assignMeetingSpeakers(_ speakers: [Int64: Int], noteID: UUID) throws -> Bool {
        try updateMeetingNote(noteID) { database in
            let statement = try database.makeStatement(
                sql: "UPDATE meeting_segments SET speaker = ? WHERE id = ? AND note_id = ? AND track = 'others'"
            )
            for (segment, speaker) in speakers {
                try statement.execute(arguments: [speaker, segment, noteID])
            }
        }
    }

    /// Gives lines back to everyone else on the other side.
    @discardableResult
    public func unassignMeetingSpeakers(_ segmentIDs: [Int64], noteID: UUID) throws -> Bool {
        try updateMeetingNote(noteID) { database in
            let statement = try database.makeStatement(
                sql: "UPDATE meeting_segments SET speaker = NULL WHERE id = ? AND note_id = ?"
            )
            for segment in segmentIDs {
                try statement.execute(arguments: [segment, noteID])
            }
        }
    }

    private func updateMeetingNote(_ noteID: UUID, _ change: (Database) throws -> Void) throws -> Bool {
        try database.write { database in
            try database.execute(
                sql: """
                    UPDATE notes SET updated_at = MAX(updated_at, ?)
                    WHERE id = ? AND deleted_at IS NULL AND id IN (SELECT note_id FROM meetings)
                    """,
                arguments: [Date(), noteID]
            )
            guard database.changesCount > 0 else { return false }
            try change(database)
            return true
        }
    }

    private nonisolated static func fetchMeetingSpeakers(
        for noteIDs: [UUID], in database: Database
    ) throws -> [UUID: MeetingSpeakers] {
        var result: [UUID: MeetingSpeakers] = [:]
        for start in stride(from: 0, to: noteIDs.count, by: 500) {
            let chunk = Array(noteIDs[start..<min(start + 500, noteIDs.count)])
            let placeholders = Array(repeating: "?", count: chunk.count).joined(separator: ",")
            let rows = try Row.fetchAll(
                database,
                sql: "SELECT note_id, speaker, name FROM meeting_speakers WHERE note_id IN (\(placeholders))",
                arguments: StatementArguments(chunk)
            )
            for row in rows {
                result[row["note_id"], default: .init()].names[row["speaker"]] = row["name"]
            }
            for id in try UUID.fetchAll(
                database,
                sql: "SELECT note_id FROM meetings WHERE from_file AND note_id IN (\(placeholders))",
                arguments: StatementArguments(chunk)
            ) {
                result[id, default: .init()].isSingleVoice = true
            }
        }
        return result
    }

    public func fetchMeeting(noteID: UUID) throws -> MeetingRecord? {
        try database.read { database in
            try MeetingRecord.fetchOne(
                database,
                sql: """
                    SELECT meetings.*
                    FROM meetings
                    JOIN notes ON notes.id = meetings.note_id
                    WHERE meetings.note_id = ?
                      AND notes.deleted_at IS NULL
                    """,
                arguments: [noteID]
            )
        }
    }

    public func fetchMeetingSegments(noteID: UUID) throws -> [MeetingSegment] {
        try database.read { database in
            try MeetingSegment.fetchAll(
                database,
                sql: """
                    SELECT meeting_segments.*
                    FROM meeting_segments
                    JOIN notes ON notes.id = meeting_segments.note_id
                    WHERE meeting_segments.note_id = ?
                      AND notes.deleted_at IS NULL
                    ORDER BY meeting_segments.start_ms ASC, meeting_segments.id ASC
                    """,
                arguments: [noteID]
            )
        }
    }

    /// Sets `ended_at` for an active meeting note, clamping to `startedAt` so duration
    /// is never negative. A note discarded while recording also gets its end time, so Undo
    /// restores a complete meeting. Returns `nil` when the note is missing or discarded.
    @discardableResult
    public func finalizeMeeting(noteID: UUID, endedAt: Date) throws -> MeetingRecord? {
        try database.write { database in
            guard let meeting = try MeetingRecord.fetchOne(
                database,
                sql: "SELECT * FROM meetings WHERE note_id = ?",
                arguments: [noteID]
            ) else {
                return nil
            }
            let safeEndedAt = max(meeting.startedAt, endedAt)
            try database.execute(
                sql: "UPDATE meetings SET ended_at = ? WHERE note_id = ?",
                arguments: [safeEndedAt, noteID]
            )
            let isDiscarded = try Bool.fetchOne(
                database,
                sql: "SELECT deleted_at IS NOT NULL FROM notes WHERE id = ?",
                arguments: [noteID]
            ) ?? true
            if isDiscarded { return nil }
            var finished = meeting
            finished.endedAt = safeEndedAt
            return finished
        }
    }

    /// Closes meetings the app never got to finish, because it crashed or the Mac lost power: they end with
    /// their last words, and one without any is removed.
    public func finishInterruptedMeetings(startedBefore date: Date) throws {
        try database.write { database in
            try database.execute(
                sql: """
                    UPDATE notes SET deleted_at = ?
                    WHERE origin = ? AND content = '' AND has_images = 0 AND kept_at IS NULL AND deleted_at IS NULL
                      AND id IN (SELECT note_id FROM meetings WHERE ended_at IS NULL AND notes = '' AND started_at < ?)
                      AND id NOT IN (SELECT note_id FROM meeting_segments)
                    """,
                arguments: [Date(), Note.Origin.meeting.rawValue, date]
            )
            let open = try MeetingRecord.fetchAll(
                database, sql: "SELECT * FROM meetings WHERE ended_at IS NULL AND started_at < ?", arguments: [date]
            )
            for meeting in open {
                let lastMs = try Int64.fetchOne(
                    database, sql: "SELECT MAX(end_ms) FROM meeting_segments WHERE note_id = ?", arguments: [meeting.noteID]
                ) ?? 0
                try database.execute(
                    sql: "UPDATE meetings SET ended_at = ? WHERE note_id = ?",
                    arguments: [meeting.startedAt.addingTimeInterval(Double(lastMs) / 1_000), meeting.noteID]
                )
            }
        }
    }

    public func fetchMeetingDurations(noteIDs: [UUID]) throws -> [UUID: TimeInterval] {
        guard !noteIDs.isEmpty else { return [:] }
        return try database.read { database in
            var result: [UUID: TimeInterval] = [:]
            for chunkStart in stride(from: 0, to: noteIDs.count, by: 500) {
                let chunk = Array(noteIDs[chunkStart..<min(chunkStart + 500, noteIDs.count)])
                let placeholders = Array(repeating: "?", count: chunk.count).joined(separator: ",")
                let rows = try MeetingRecord.fetchAll(
                    database,
                    sql: """
                        SELECT meetings.*
                        FROM meetings
                        JOIN notes ON notes.id = meetings.note_id
                        WHERE meetings.note_id IN (\(placeholders))
                          AND meetings.ended_at IS NOT NULL
                          AND notes.deleted_at IS NULL
                        """,
                    arguments: StatementArguments(chunk)
                )
                for record in rows {
                    if let duration = record.duration {
                        result[record.noteID] = duration
                    }
                }
            }
            return result
        }
    }

    /// Duration and first transcript line for every meeting among `noteIDs`, in one query
    /// per 500 ids. Non-meeting and discarded notes are omitted.
    public func fetchMeetingRowInfo(noteIDs: [UUID]) throws -> [UUID: MeetingRowInfo] {
        guard !noteIDs.isEmpty else { return [:] }
        return try database.read { database in
            var result: [UUID: MeetingRowInfo] = [:]
            for chunkStart in stride(from: 0, to: noteIDs.count, by: 500) {
                let chunk = Array(noteIDs[chunkStart..<min(chunkStart + 500, noteIDs.count)])
                let placeholders = Array(repeating: "?", count: chunk.count).joined(separator: ",")
                let rows = try Row.fetchAll(
                    database,
                    sql: """
                        SELECT meetings.*, first_segment.track, first_segment.text, first_name.name AS first_name
                        FROM meetings
                        JOIN notes ON notes.id = meetings.note_id
                        LEFT JOIN meeting_segments AS first_segment ON first_segment.id = (
                            SELECT id FROM meeting_segments
                            WHERE meeting_segments.note_id = meetings.note_id
                            ORDER BY start_ms ASC, id ASC
                            LIMIT 1
                        )
                        LEFT JOIN meeting_speakers AS first_name
                            ON first_name.note_id = meetings.note_id AND first_segment.track = 'others'
                            AND first_name.speaker = COALESCE(first_segment.speaker, 0)
                        WHERE meetings.note_id IN (\(placeholders))
                          AND notes.deleted_at IS NULL
                        """,
                    arguments: StatementArguments(chunk)
                )
                for row in rows {
                    let record = try MeetingRecord(row: row)
                    let track: String? = row["track"]
                    result[record.noteID] = MeetingRowInfo(
                        duration: record.duration,
                        firstTrack: track.flatMap(MeetingTrack.init(rawValue:)),
                        firstText: row["text"],
                        callApp: record.callApp,
                        firstName: row["first_name"],
                        hasNotes: Self.hasMeaningfulContent(record.notes),
                        fromFile: record.fromFile
                    )
                }
            }
            return result
        }
    }

    private nonisolated static func fetchMeetingSegmentsByNoteID(
        for noteIDs: [UUID],
        in database: Database
    ) throws -> [UUID: [MeetingSegment]] {
        guard !noteIDs.isEmpty else { return [:] }
        var grouped: [UUID: [MeetingSegment]] = [:]
        for chunkStart in stride(from: 0, to: noteIDs.count, by: 500) {
            let chunk = Array(noteIDs[chunkStart..<min(chunkStart + 500, noteIDs.count)])
            let placeholders = Array(repeating: "?", count: chunk.count).joined(separator: ",")
            let segments = try MeetingSegment.fetchAll(
                database,
                sql: """
                    SELECT meeting_segments.*
                    FROM meeting_segments
                    WHERE meeting_segments.note_id IN (\(placeholders))
                    ORDER BY meeting_segments.note_id ASC,
                             meeting_segments.start_ms ASC,
                             meeting_segments.id ASC
                    """,
                arguments: StatementArguments(chunk)
            )
            for segment in segments {
                grouped[segment.noteID, default: []].append(segment)
            }
        }
        return grouped
    }

    // MARK: - Voice Custom Words

    public func voiceCustomWords() throws -> [VoiceCustomWord] {
        try database.read { db in
            try VoiceCustomWord.order(Column("created_at"), Column.rowID).fetchAll(db)
        }
    }

    public func addVoiceCustomWord(_ word: VoiceCustomWord) throws {
        try database.write { db in
            guard try VoiceCustomWord.fetchCount(db) < VoiceCustomWord.maximumCount else {
                throw VoiceCustomWord.Problem.limitReached
            }
            try word.insert(db)
        }
    }

    public func updateVoiceCustomWord(_ word: VoiceCustomWord) throws {
        try database.write { db in
            try word.update(db)
        }
    }

    public func removeVoiceCustomWord(id: UUID) throws {
        _ = try database.write { db in
            try VoiceCustomWord.deleteOne(db, key: id)
        }
    }

    public func checkpointForTermination() {
        AppDatabase.checkpointForTermination(database)
    }

    private func recordDiscardReceipt(_ receipt: NoteDiscardReceipt, limit: Int = maxDiscardReceipts) {
        discardReceipts[receipt.noteID] = receipt
        discardReceiptOrder.removeAll { $0 == receipt.noteID }
        discardReceiptOrder.append(receipt.noteID)
        while discardReceiptOrder.count > limit {
            let evicted = discardReceiptOrder.removeFirst()
            discardReceipts.removeValue(forKey: evicted)
        }
    }

    private func removeDiscardReceipt(for noteID: UUID) {
        discardReceipts.removeValue(forKey: noteID)
        discardReceiptOrder.removeAll { $0 == noteID }
    }

    public func keep(id: UUID) throws -> Note {
        return try database.write { database in
            guard let note = try Note.filter(Note.Columns.id == id)
                .filter(Note.Columns.deletedAt == nil).fetchOne(database) else {
                throw PersistenceError.staleContent
            }
            let stored = try Self.loadStructured(id: id, in: database)
            let hasImages: Bool
            if let stored {
                guard stored.document.text == note.content, stored.document.hasImages == note.hasImages else { throw PersistenceError.staleContent }
                hasImages = stored.document.hasImages
            } else {
                guard !note.hasImages else { throw PersistenceError.staleContent }
                hasImages = false
            }
            // A meeting with a transcript or notes is worth keeping even when it has no name.
            let hasMeeting = try note.origin == .meeting && (
                Bool.fetchOne(
                    database,
                    sql: "SELECT EXISTS(SELECT 1 FROM meeting_segments WHERE note_id = ?)",
                    arguments: [id]
                ) == true
                    || Self.hasMeaningfulContent(Self.fetchMeetingNotes(noteID: id, in: database)?.text ?? "")
            )
            guard hasImages || hasMeeting || Self.hasMeaningfulContent(note.content) else {
                throw PersistenceError.emptyContent
            }
            let now = Date()
            let updatedCount = try Note
                .filter(Note.Columns.id == id)
                .filter(Note.Columns.deletedAt == nil)
                .updateAll(database, [
                    Note.Columns.keptAt.set(to: now),
                    Note.Columns.updatedAt.set(to: now),
                ])
            guard updatedCount == 1 else {
                throw PersistenceError.staleContent
            }
            return try Note.fetchOne(database, key: id)!
        }
    }

    public func unkeep(id: UUID) throws -> Note {
        return try database.write { database in
            let updatedCount = try Note
                .filter(Note.Columns.id == id)
                .filter(Note.Columns.deletedAt == nil)
                .updateAll(database, [
                    Note.Columns.keptAt.set(to: nil),
                    Note.Columns.updatedAt.set(to: Date()),
                ])
            guard updatedCount == 1 else {
                throw PersistenceError.staleContent
            }
            return try Note.fetchOne(database, key: id)!
        }
    }

    private nonisolated static func hasMeaningfulContent(_ content: String) -> Bool {
        !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

#if DEBUG
/// Blocks the first repository mutation until `release()` so a test can run the next session operation.
final public class NoteRepositoryTestGate: @unchecked Sendable {
    private let entered = DispatchSemaphore(value: 0)
    private let releaseFirst = DispatchSemaphore(value: 0)
    private let lock = NSLock()
    private var started = 0

    public func waitForFirstEntry() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            DispatchQueue.global(qos: .userInitiated).async {
                self.entered.wait()
                continuation.resume()
            }
        }
    }

    public func release() {
        releaseFirst.signal()
    }

    fileprivate func enter() {
        lock.lock()
        started += 1
        let isFirst = started == 1
        lock.unlock()
        guard isFirst else { return }
        entered.signal()
        releaseFirst.wait()
    }
}

/// Redirects the test host away from the user's notes and preferences.
/// Release builds do not contain this type. `HOME` is not consulted.
public enum TestHostIsolation {
    private final class State: @unchecked Sendable {
        let lock = NSLock()
        var installed = false
        var storageRoot: URL?
        var isolatedDefaults: UserDefaults?
        var suiteName: String?
    }

    private static let state = State()

    static public var isInstalled: Bool { state.installed }

    static public var isAppTestHost: Bool {
        let environment = ProcessInfo.processInfo.environment
        let underTest = environment["XCTestConfigurationFilePath"] != nil
            || environment["XCTestBundlePath"] != nil
        guard underTest else { return false }
        if Bundle.main.bundleIdentifier == "com.rafaeltorres.rasc" { return true }
        let executable = Bundle.main.executableURL?.path ?? ""
        return executable.contains("/Rasc.app/")
    }

    static public func installIfNeeded() {
        state.lock.lock()
        defer { state.lock.unlock() }
        guard isAppTestHost, !state.installed else { return }

        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("RascIsolatedHost", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        } catch {
            fatalError("Could not create isolated Rasc test storage: \(error)")
        }

        let name = "rasc.isolated.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: name) else {
            fatalError("Could not create isolated Rasc preferences")
        }
        swizzleStandardDefaults(to: defaults)

        state.storageRoot = root
        state.isolatedDefaults = defaults
        state.suiteName = name
        state.installed = true
        NotificationCenter.default.addObserver(
            forName: Notification.Name("NSApplicationWillTerminateNotification"),
            object: nil,
            queue: .main
        ) { _ in
            TestHostIsolation.cleanup()
        }
    }

    static public func databaseURL() -> URL {
        installIfNeeded()
        guard let storageRoot = state.storageRoot else {
            fatalError("Rasc test host tried to open a database without isolated storage")
        }
        return storageRoot
            .appendingPathComponent("Application Support/Rasc", isDirectory: true)
            .appendingPathComponent("Rasc.sqlite")
    }

    static public func assertNotPersonal(_ url: URL) {
        let path = url.standardizedFileURL.path
        #if os(macOS)
        let home = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path
        #else
        let home = NSHomeDirectory()
        #endif
        let forbidden = [
            home + "/Library/Application Support/Rasc",
            home + "/Library/Containers/com.rafaeltorres.rasc",
        ]
        for prefix in forbidden where path == prefix || path.hasPrefix(prefix + "/") {
            fatalError("Refusing to open personal Rasc storage during tests: \(path)")
        }
    }

    static public func cleanup() {
        state.lock.lock()
        let root = state.storageRoot
        let defaults = state.isolatedDefaults
        let name = state.suiteName
        state.storageRoot = nil
        state.isolatedDefaults = nil
        state.suiteName = nil
        state.lock.unlock()
        if let name, let defaults {
            defaults.removePersistentDomain(forName: name)
        }
        if let root {
            try? FileManager.default.removeItem(at: root)
        }
    }

    private static func swizzleStandardDefaults(to defaults: UserDefaults) {
        let selector = NSSelectorFromString("standardUserDefaults")
        guard let method = class_getClassMethod(UserDefaults.self, selector) else {
            fatalError("Could not isolate UserDefaults.standard")
        }
        let block: @convention(block) (AnyObject) -> UserDefaults = { _ in defaults }
        method_setImplementation(method, imp_implementationWithBlock(block))
    }
}
#endif
