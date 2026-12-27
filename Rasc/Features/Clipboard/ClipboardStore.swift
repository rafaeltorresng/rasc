import CryptoKit
import Foundation
import GRDB
import ImageIO
import UniformTypeIdentifiers

/// `clipboard.sqlite`: its own file beside the notes database, so it is never part of a notes
/// backup and damage here cannot reach a note. Deleted rows are overwritten (`secure_delete`)
/// and the file shrinks. Images are blobs, so deleting one row removes everything about it.
actor ClipboardStore {
    static let fileName = "clipboard.sqlite"
    static let maxItemBytes = 10_000_000
    static let maxTotalBytes = 500_000_000

    private let database: DatabaseQueue
    private let totalLimit: Int

    init(url: URL, totalLimit: Int = ClipboardStore.maxTotalBytes) throws {
        self.totalLimit = totalLimit
        if !FileManager.default.fileExists(atPath: url.path) {
            FileManager.default.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600])
        }
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        var excluded = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? excluded.setResourceValues(values)

        var configuration = Configuration()
        configuration.busyMode = .timeout(5)
        configuration.prepareDatabase { db in
            try db.execute(sql: "PRAGMA auto_vacuum = FULL")
            try db.execute(sql: "PRAGMA secure_delete = ON")
        }
        database = try DatabaseQueue(path: url.path, configuration: configuration)

        var migrator = DatabaseMigrator()
        migrator.registerMigration("v1_clipboard") { db in
            try db.create(table: "items") { table in
                table.autoIncrementedPrimaryKey("id")
                table.column("kind", .text).notNull()
                table.column("excerpt", .text).notNull()
                table.column("digest", .blob).notNull().unique()
                table.column("app_bundle", .text)
                table.column("app_name", .text)
                table.column("copied_at", .double).notNull()
                table.column("pinned", .boolean).notNull().defaults(to: false)
                table.column("bytes", .integer).notNull()
                table.column("width", .integer).notNull().defaults(to: 0)
                table.column("height", .integer).notNull().defaults(to: 0)
                // Last: SQLite reads a row up to the column asked for, so listing stops short of it.
                table.column("text", .text).notNull()
            }
            try db.create(indexOn: "items", columns: ["pinned", "copied_at"])
            // Apart from the rows, so listing never reads through large values.
            try db.create(table: "payloads") { table in
                table.column("item_id", .integer).primaryKey().references("items", onDelete: .cascade)
                table.column("rtf", .blob)
                table.column("html", .blob)
                table.column("image", .blob)
            }
            try db.create(virtualTable: "items_fts", using: FTS5()) { table in
                table.synchronize(withTable: "items")
                table.tokenizer = .unicode61(diacritics: .remove)
                table.prefixes = [2, 3]
                table.column("text")
                table.column("app_name")
            }
            // Otherwise a deleted item's words stay in the search index until it is next merged.
            try db.execute(sql: "INSERT INTO items_fts (items_fts, rank) VALUES ('secure-delete', 1)")
        }
        try migrator.migrate(database)
    }

    func close() throws {
        try database.close()
    }

    /// Stores what may be kept. A repeat moves to the top and stays pinned if it was.
    @discardableResult
    func add(_ captures: [ClipboardCapture], at date: Date = .now) throws -> Int {
        let prepared = captures.compactMap(Self.prepare)
        guard !prepared.isEmpty else { return 0 }
        try database.write { db in
            for item in prepared {
                let id = try Int64.fetchOne(db, sql: """
                    INSERT INTO items (kind, text, excerpt, digest, app_bundle, app_name, copied_at, bytes, width, height)
                    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                    ON CONFLICT (digest) DO UPDATE SET
                        app_bundle = excluded.app_bundle, app_name = excluded.app_name,
                        copied_at = excluded.copied_at, bytes = excluded.bytes
                    RETURNING id
                    """, arguments: [
                        item.capture.kind.rawValue, item.capture.text, String(item.capture.text.prefix(300)),
                        item.digest, item.capture.appBundleID,
                        item.capture.appName, date.timeIntervalSince1970, item.bytes, item.width, item.height,
                    ])
                try db.execute(
                    sql: "INSERT OR REPLACE INTO payloads (item_id, rtf, html, image) VALUES (?, ?, ?, ?)",
                    arguments: [id, item.capture.rtf, item.capture.html, item.capture.image]
                )
            }
            try Self.enforceLimit(db, totalLimit)
        }
        return prepared.count
    }

    /// Pinned first, then newest first.
    func entries(matching query: String = "", limit: Int) throws -> [ClipboardEntry] {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        var filter = ""
        var arguments: StatementArguments = []
        if !query.isEmpty {
            if let pattern = FTS5Pattern(matchingAllPrefixesIn: query) {
                filter = "WHERE id IN (SELECT rowid FROM items_fts WHERE items_fts MATCH ?)"
                arguments = [pattern]
            } else {
                // Only punctuation: nothing the index holds.
                filter = "WHERE instr(text, ?) > 0"
                arguments = [query]
            }
        }
        arguments += [limit]
        return try database.read { db in
            try Row.fetchAll(db, sql: """
                SELECT id, kind, excerpt, app_bundle, app_name, copied_at, pinned, width, height
                FROM items \(filter) ORDER BY pinned DESC, copied_at DESC, id DESC LIMIT ?
                """, arguments: arguments).map { row in
                ClipboardEntry(
                    id: row["id"], kind: ClipboardKind(rawValue: row["kind"]) ?? .text, excerpt: row["excerpt"],
                    appBundleID: row["app_bundle"], appName: row["app_name"],
                    copiedAt: Date(timeIntervalSince1970: row["copied_at"]), isPinned: row["pinned"],
                    width: row["width"], height: row["height"]
                )
            }
        }
    }

    func content(id: Int64) throws -> ClipboardContent? {
        try database.read { db in
            try Row.fetchOne(db, sql: """
                SELECT kind, text, rtf, html, image FROM items JOIN payloads ON item_id = id WHERE id = ?
                """, arguments: [id]).map { row in
                ClipboardContent(
                    kind: ClipboardKind(rawValue: row["kind"]) ?? .text, text: row["text"],
                    rtf: row["rtf"], html: row["html"], image: row["image"]
                )
            }
        }
    }

    func setPinned(_ pinned: Bool, id: Int64) throws {
        try database.write { try $0.execute(sql: "UPDATE items SET pinned = ? WHERE id = ?", arguments: [pinned, id]) }
    }

    /// Used again, so it moves to the top.
    func touch(id: Int64, at date: Date = .now) throws {
        try database.write {
            try $0.execute(sql: "UPDATE items SET copied_at = ? WHERE id = ?", arguments: [date.timeIntervalSince1970, id])
        }
    }

    func delete(id: Int64) throws {
        try database.write { try $0.execute(sql: "DELETE FROM items WHERE id = ?", arguments: [id]) }
    }

    /// Pinned items too.
    func clear() throws {
        try database.write { try $0.execute(sql: "DELETE FROM items") }
    }

    /// Whether anything went.
    @discardableResult
    func expire(olderThanDays days: Int, now: Date = .now) throws -> Bool {
        let cutoff = now.timeIntervalSince1970 - Double(days) * 86_400
        return try database.write {
            try $0.execute(sql: "DELETE FROM items WHERE pinned = 0 AND copied_at < ?", arguments: [cutoff])
            return $0.changesCount > 0
        }
    }

    /// Oldest unpinned first. The newest copy is always kept.
    private static func enforceLimit(_ db: Database, _ limit: Int) throws {
        var total = try Int.fetchOne(db, sql: "SELECT COALESCE(SUM(bytes), 0) FROM items") ?? 0
        while total > limit {
            guard let row = try Row.fetchOne(db, sql: """
                SELECT id, bytes FROM items WHERE NOT pinned
                AND id != (SELECT id FROM items ORDER BY copied_at DESC, id DESC LIMIT 1)
                ORDER BY copied_at, id LIMIT 1
                """) else { return }
            try db.execute(sql: "DELETE FROM items WHERE id = ?", arguments: [row["id"] as Int64])
            total -= row["bytes"] as Int
        }
    }

    private struct Prepared {
        let capture: ClipboardCapture
        let digest: Data
        let bytes: Int
        var width = 0
        var height = 0
    }

    private static func prepare(_ capture: ClipboardCapture) -> Prepared? {
        var capture = capture
        var width = 0
        var height = 0
        let primary: Data
        if capture.kind == .image {
            guard let data = capture.image, let image = png(data), image.data.count <= maxItemBytes else { return nil }
            capture.image = image.data
            (width, height) = (image.width, image.height)
            primary = image.data
        } else {
            primary = Data(capture.text.utf8)
            guard !primary.isEmpty, primary.count <= maxItemBytes, !ClipboardSecrets.contains(capture.text) else { return nil }
            if let rtf = capture.rtf, rtf.count > maxItemBytes { capture.rtf = nil }
            if let html = capture.html, html.count > maxItemBytes { capture.html = nil }
        }
        var hasher = SHA256()
        hasher.update(data: Data(capture.kind.rawValue.utf8))
        hasher.update(data: primary)
        let bytes = capture.text.utf8.count + (capture.rtf?.count ?? 0) + (capture.html?.count ?? 0) + (capture.image?.count ?? 0)
        return Prepared(capture: capture, digest: Data(hasher.finalize()), bytes: bytes, width: width, height: height)
    }

    /// PNG as it came, or converted from what else macOS puts on the clipboard (TIFF).
    private static func png(_ data: Data) -> (data: Data, width: Int, height: Int)? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int
        else { return nil }
        if CGImageSourceGetType(source) as String? == UTType.png.identifier { return (data, width, height) }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImageFromSource(destination, source, 0, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return (output as Data, width, height)
    }
}
