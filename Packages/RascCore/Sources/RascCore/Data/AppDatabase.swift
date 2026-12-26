import Foundation
import GRDB
import SQLite3

public enum AppDatabaseError: LocalizedError, Equatable {
    case newerSchemaVersion([String])
    case integrityCheckFailed(String)

    public var errorDescription: String? {
        switch self {
        case .newerSchemaVersion:
            String(localized: "This notes database was created by a newer version of Rasc.")
        case .integrityCheckFailed:
            String(localized: "Rasc’s local notes database failed an integrity check.")
        }
    }
}

public enum AppDatabase {
    static public func open(at databaseURL: URL) throws -> DatabaseQueue {
        var configuration = Configuration()
        configuration.busyMode = .timeout(5.0)
        configuration.prepareDatabase { database in
            if !database.configuration.readonly {
                try database.execute(sql: "PRAGMA journal_mode = WAL")
                try database.execute(sql: "PRAGMA synchronous = NORMAL")
            }
        }

        let database = try DatabaseQueue(path: databaseURL.path, configuration: configuration)
        let migrator = self.migrator
        try checkStructure(at: databaseURL)
        try database.read { db in
            if try db.tableExists("grdb_migrations") {
                let applied = try migrator.appliedIdentifiers(db)
                let unknown = applied.subtracting(migrator.migrations)
                guard unknown.isEmpty else {
                    throw AppDatabaseError.newerSchemaVersion(unknown.sorted())
                }
            }
        }

        try migrator.migrate(database)
        return database
    }

    /// A second, read-only connection to an open database. Search runs here, so it neither
    /// holds up a save nor can interrupt one.
    static func openReader(at databaseURL: URL) throws -> DatabaseQueue {
        var configuration = Configuration()
        configuration.readonly = true
        configuration.busyMode = .timeout(5.0)
        return try DatabaseQueue(path: databaseURL.path, configuration: configuration)
    }

    /// Verifies every page, index and free page before anything can write to the file.
    ///
    /// From SQLite 3.44 (macOS 26) `quick_check` also reads each search index back word by word,
    /// about nine tenths of the time, although an index holds nothing that the notes do not.
    /// Without the FTS5 module this connection skips only that part, which
    /// `damagedSearchIndexes(at:)` does later. On macOS 15 the check has always been this one.
    private static func checkStructure(at databaseURL: URL) throws {
        let connection = try openReader(at: databaseURL)
        defer { try? connection.close() }
        try connection.read { db in
            guard sqlite3_create_module(db.sqliteConnection, "fts5", nil, nil) == SQLITE_OK else {
                throw AppDatabaseError.integrityCheckFailed("unavailable")
            }
            let check = try String.fetchOne(db, sql: "PRAGMA quick_check(1)") ?? "unknown"
            guard check.lowercased() == "ok" else {
                throw AppDatabaseError.integrityCheckFailed(check)
            }
        }
    }

    /// The search indexes whose own contents are damaged.
    static func damagedSearchIndexes(at databaseURL: URL) async throws -> [String] {
        let connection = try openReader(at: databaseURL)
        defer { try? connection.close() }
        return try await connection.read { db in
            let indexes = try String.fetchAll(
                db, sql: "SELECT name FROM sqlite_master WHERE type = 'table' AND sql LIKE 'CREATE VIRTUAL TABLE%'"
            )
            return try indexes.filter { index in
                let check = try String.fetchOne(db, sql: "PRAGMA quick_check(\(index.quotedDatabaseIdentifier))")
                return check.map { $0.lowercased() != "ok" } ?? false
            }
        }
    }

    static public func checkpointForTermination(_ database: DatabaseQueue) {
        _ = try? database.writeWithoutTransaction { db in
            try db.execute(sql: "PRAGMA wal_checkpoint(TRUNCATE)")
        }
    }

    static public var migrator: DatabaseMigrator {
        var migrator = DatabaseMigrator()

        // This migration shipped in M0. Its identifier and schema are immutable so
        // existing databases can advance safely to the M1 schema below.
        migrator.registerMigration("v1_create_notes") { database in
            try database.create(table: Note.databaseTableName) { table in
                table.column("id", .text).primaryKey()
                table.column("content", .text).notNull()
                table.column("createdAt", .datetime).notNull()
                table.column("updatedAt", .datetime).notNull()
            }
        }

        migrator.registerMigration("v2_m1_notes_schema") { database in
            try database.alter(table: Note.databaseTableName) { table in
                table.rename(column: "createdAt", to: "created_at")
                table.rename(column: "updatedAt", to: "updated_at")
                table.add(column: "deleted_at", .datetime)
            }
        }

        migrator.registerMigration("v3_m2_create_notes_fts") { database in
            try database.create(virtualTable: "notes_fts", using: FTS5()) { table in
                table.synchronize(withTable: Note.databaseTableName)
                table.tokenizer = .unicode61(diacritics: .remove)
                table.prefixes = [2, 3, 4]
                table.column("content")
            }
        }

        migrator.registerMigration("v4_m3a_create_refinement_revisions") { database in
            try database.create(table: "refinement_revisions") { table in
                table.column("id", .text).primaryKey()
                table.column("note_id", .text)
                    .notNull()
                    .indexed()
                    .references(Note.databaseTableName)
                table.column("before_content", .text).notNull()
                table.column("after_content", .text).notNull()
                table.column("provider", .text).notNull()
                table.column("model_identifier", .text).notNull()
                table.column("prompt_version", .text).notNull()
                table.column("created_at", .datetime).notNull()
            }
        }

        migrator.registerMigration("v5_m16_notes_kept_at") { database in
            try database.alter(table: Note.databaseTableName) { table in
                table.add(column: "kept_at", .datetime)
            }
        }

        migrator.registerMigration("v6_structured_note_content") { database in
            try database.create(table: "note_documents") { table in
                table.column("note_id", .text).primaryKey()
                    .references(Note.databaseTableName, onDelete: .cascade)
                table.column("document", .blob).notNull()
            }
        }

        migrator.registerMigration("v7_note_image_indicator") { database in
            try database.alter(table: Note.databaseTableName) { table in
                table.add(column: "has_images", .boolean).notNull().defaults(to: false)
            }
            let rows = try Row.fetchAll(database, sql: "SELECT note_id, document FROM note_documents")
            for row in rows {
                let id: UUID = row["note_id"]
                let data: Data = row["document"]
                let document = try PropertyListDecoder().decode(NoteDocument.self, from: data)
                try document.validate()
                if document.hasImages {
                    try database.execute(sql: "UPDATE notes SET has_images = 1 WHERE id = ?", arguments: [id])
                }
            }
        }

        migrator.registerMigration("v8_structured_text_overrides") { database in
            // Older binaries see a deliberately unreadable marker, so they cannot
            // silently ignore text overlays or overwrite newer structured content.
            try database.rename(table: "note_documents", to: "note_document_bases")
            try database.execute(sql: "CREATE VIEW note_documents AS SELECT note_id, X'00' AS document FROM note_document_bases")
            try database.create(table: "note_document_edits") { table in
                table.column("note_id", .text).primaryKey()
                    .references("note_document_bases", onDelete: .cascade)
                table.column("revision", .integer).notNull().defaults(to: 0)
                table.column("text_segments", .blob)
            }
            try database.execute(sql: "INSERT INTO note_document_edits (note_id) SELECT note_id FROM note_document_bases")
        }

        migrator.registerMigration("v9_voice_review") { database in
            try database.create(table: "voice_review") { table in
                table.column("slot", .integer).primaryKey()
                table.column("id", .text).notNull()
                table.column("content", .text).notNull()
            }
        }

        migrator.registerMigration("v10_voice_review_to_scratch") { database in
            if let row = try Row.fetchOne(database, sql: "SELECT id, content FROM voice_review WHERE slot = 1") {
                let id: UUID = row["id"]
                let exists = try Bool.fetchOne(
                    database,
                    sql: "SELECT EXISTS(SELECT 1 FROM notes WHERE id = ?)",
                    arguments: [id]
                ) ?? false
                if !exists {
                    let now = Date()
                    let content: String = row["content"]
                    try database.execute(
                        sql: """
                            INSERT INTO notes (id, content, created_at, updated_at, deleted_at, kept_at, has_images)
                            VALUES (?, ?, ?, ?, NULL, NULL, 0)
                            """,
                        arguments: [id, content, now, now]
                    )
                }
            }
            try database.drop(table: "voice_review")
        }

        migrator.registerMigration("v11_scale_indexes_and_origin") { database in
            try database.execute(sql: """
                CREATE INDEX IF NOT EXISTS notes_active_updated
                ON notes(updated_at DESC)
                WHERE deleted_at IS NULL
                """)
            try database.execute(sql: """
                CREATE INDEX IF NOT EXISTS notes_kept_at
                ON notes(kept_at DESC, updated_at DESC)
                WHERE deleted_at IS NULL AND kept_at IS NOT NULL
                """)
            try database.alter(table: Note.databaseTableName) { table in
                table.add(column: "origin", .text).notNull().defaults(to: Note.Origin.scratch.rawValue)
            }
        }

        migrator.registerMigration("v12_voice_custom_words") { database in
            try database.create(table: VoiceCustomWord.databaseTableName) { table in
                table.column("id", .text).primaryKey()
                table.column("term", .text).notNull()
                table.column("alias", .text)
                table.column("created_at", .datetime).notNull()
            }
        }

        migrator.registerMigration("v13_meeting_notes") { database in
            try database.create(table: MeetingRecord.databaseTableName) { table in
                table.column("note_id", .text).primaryKey()
                    .references(Note.databaseTableName, onDelete: .cascade)
                table.column("started_at", .datetime).notNull()
                table.column("ended_at", .datetime)
            }

            try database.create(table: MeetingSegment.databaseTableName) { table in
                table.autoIncrementedPrimaryKey("id")
                table.column("note_id", .text).notNull()
                    .references(Note.databaseTableName, onDelete: .cascade)
                table.column("track", .text).notNull()
                    .check(sql: "track IN ('you', 'others')")
                table.column("start_ms", .integer).notNull()
                table.column("end_ms", .integer).notNull()
                table.column("text", .text).notNull()
            }

            try database.create(
                index: "meeting_segments_note_start",
                on: MeetingSegment.databaseTableName,
                columns: ["note_id", "start_ms"]
            )

            try database.create(virtualTable: "meeting_segments_fts", using: FTS5()) { table in
                table.synchronize(withTable: MeetingSegment.databaseTableName)
                table.tokenizer = .unicode61(diacritics: .remove)
                table.prefixes = [2, 3, 4]
                table.column("text")
            }
        }

        migrator.registerMigration("v14_meeting_notes_and_speakers") { database in
            try database.alter(table: MeetingRecord.databaseTableName) { table in
                table.add(column: "notes", .text).notNull().defaults(to: "")
                table.add(column: "call_app", .text)
            }
            try database.alter(table: MeetingSegment.databaseTableName) { table in
                table.add(column: "speaker", .integer)
            }
            try database.create(table: "meeting_speakers") { table in
                table.column("note_id", .text).notNull()
                    .references(Note.databaseTableName, onDelete: .cascade)
                table.column("speaker", .integer).notNull()
                table.column("name", .text).notNull()
                table.primaryKey(["note_id", "speaker"])
            }
            try database.create(virtualTable: "meeting_own_notes_fts", using: FTS5()) { table in
                table.synchronize(withTable: MeetingRecord.databaseTableName)
                table.tokenizer = .unicode61(diacritics: .remove)
                table.prefixes = [2, 3, 4]
                table.column("notes")
            }
        }

        // Beside the notes, never in them: without these rows a meeting reads as it always did.
        migrator.registerMigration("v15_meeting_note_times") { database in
            try database.create(table: "meeting_note_times") { table in
                table.column("note_id", .text).notNull()
                    .references(Note.databaseTableName, onDelete: .cascade)
                table.column("line", .integer).notNull()
                table.column("time_ms", .integer).notNull()
                table.primaryKey(["note_id", "line"])
            }
        }

        // Marks the transcript of a file. Every meeting already there was heard live.
        migrator.registerMigration("v16_meeting_from_file") { database in
            try database.alter(table: MeetingRecord.databaseTableName) { table in
                table.add(column: "from_file", .boolean).notNull().defaults(to: false)
            }
        }

        return migrator
    }
}
