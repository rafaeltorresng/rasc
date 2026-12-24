import Foundation
import GRDB
import SQLite3
import Testing
@testable import RascCore

private actor Counter {
    private(set) var value = 0
    func add() { value += 1 }
}

struct SearchAndLaunchCheckTests {
    private func withDatabase(_ body: (URL) async throws -> Void) async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "SearchAndLaunchCheckTests-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try await body(directory.appending(path: "Rasc.sqlite"))
    }

    /// Notes one hour apart, the first the newest, and one meeting older than all of them.
    private func seed(_ url: URL, notes: [String], segments: [String] = []) throws -> [UUID] {
        let queue = try AppDatabase.open(at: url)
        defer { try? queue.close() }
        var ids: [UUID] = []
        try queue.write { db in
            for (index, text) in notes.enumerated() {
                let date = Date(timeIntervalSince1970: 1_700_000_000 - Double(index) * 3600)
                let note = Note(id: UUID(), content: text, createdAt: date, updatedAt: date, deletedAt: nil, keptAt: nil, origin: .scratch)
                try note.insert(db)
                ids.append(note.id)
            }
            if !segments.isEmpty {
                let date = Date(timeIntervalSince1970: 1_600_000_000)
                let note = Note(id: UUID(), content: "", createdAt: date, updatedAt: date, deletedAt: nil, keptAt: nil, origin: .meeting)
                try note.insert(db)
                try MeetingRecord(noteID: note.id, startedAt: date, endedAt: date).insert(db)
                for (index, text) in segments.enumerated() {
                    var segment = MeetingSegment(noteID: note.id, track: .you, startMs: Int64(index) * 1000, endMs: Int64(index) * 1000 + 900, text: text)
                    try segment.insert(db)
                }
                ids.append(note.id)
            }
        }
        return ids
    }

    private func pages(of table: String, in url: URL) throws -> [Int] {
        let queue = try DatabaseQueue(path: url.path)
        defer { try? queue.close() }
        return try queue.read { try Int.fetchAll($0, sql: "SELECT pageno FROM dbstat WHERE name = ? ORDER BY pageno", arguments: [table]) }
    }

    // MARK: Search

    @Test func oneLetterListsEveryMatchNewestFirst() async throws {
        try await withDatabase { url in
            let ids = try seed(
                url, notes: ["Deploy on Friday", "nothing here", "ask Daniel, then ask Daniel again, Daniel decides", "um dia"],
                segments: ["we are late", "the demo works"]
            )
            let repository = try NoteRepository(databaseURL: url)
            defer { try? repository.closeForTesting() }
            #expect(try await repository.search("d", limit: 10).map(\.id) == [ids[0], ids[2], ids[3], ids[4]])
            #expect(try await repository.search(" D ", limit: 2).map(\.id) == [ids[0], ids[2]])
            #expect(try await repository.search("d", limit: 10, scope: .thoughts).map(\.id) == [ids[0], ids[2], ids[3]])
            #expect(try await repository.search("d", limit: 10, scope: .meetings).map(\.id) == [ids[4]])
            // From two letters on, the best match still comes first.
            #expect(try await repository.search("daniel", limit: 10).map(\.id) == [ids[2]])

            // A meeting found only through its own notes, and nothing discarded.
            #expect(try await repository.setMeetingNotes("quarterly", noteID: ids[4]))
            #expect(try await repository.search("q", limit: 10).map(\.id) == [ids[4]])
            _ = try await repository.delete(id: ids[0])
            #expect(try await repository.search("d", limit: 10, scope: .thoughts).map(\.id) == [ids[2], ids[3]])
        }
    }

    @Test func searchSeesASaveAtOnce() async throws {
        try await withDatabase { url in
            let repository = try NoteRepository(databaseURL: url)
            defer { try? repository.closeForTesting() }
            for index in 0..<50 {
                let note = try await repository.createScratch(content: "entry\(index)x")
                #expect(try await repository.search("entry\(index)x", limit: 5).map(\.id) == [note.id])
                try await repository.update(id: note.id, content: "changed\(index)x")
                #expect(try await repository.search("entry\(index)x", limit: 5).isEmpty)
                #expect(try await repository.search("changed\(index)x", limit: 5).map(\.id) == [note.id])
            }
        }
    }

    @Test func aRunningSearchHoldsUpNoSaveAndStopsWhenCancelled() async throws {
        try await withDatabase { url in
            let text = (0..<60).map { "word\($0) deploy" }.joined(separator: " ")
            _ = try seed(url, notes: Array(repeating: text, count: 4_000))
            let repository = try NoteRepository(databaseURL: url)
            defer { try? repository.closeForTesting() }

            // Once the first of twenty searches has answered, the rest are waiting in line.
            let finished = Counter()
            let searches = (0..<20).map { _ in
                Task {
                    _ = try await repository.search("wo", limit: 13)
                    await finished.add()
                }
            }
            while await finished.value == 0 { try await Task.sleep(for: .milliseconds(1)) }
            let note = try await repository.createScratch(content: "saved")
            #expect(await finished.value < 20)

            let stopping = ContinuousClock.now
            for search in searches { search.cancel() }
            var cancelled = 0
            for search in searches {
                do { try await search.value } catch is CancellationError { cancelled += 1 }
            }
            #expect(cancelled >= 1)
            #expect(stopping.duration(to: .now) < .seconds(20))

            // Neither connection is left interrupted.
            #expect(try await repository.fetch(id: note.id)?.content == "saved")
            #expect(try await repository.search("saved", limit: 5).map(\.id) == [note.id])
        }
    }

    @Test func snippetsKeepTheBestPassageOfEachMeeting() async throws {
        try await withDatabase { url in
            let ids = try seed(url, notes: ["other"], segments: [
                "a very long passage in which somebody finally mentions the deploy among many other unrelated things",
                "deploy", "deploy",
            ])
            let repository = try NoteRepository(databaseURL: url)
            defer { try? repository.closeForTesting() }
            let snippets = try await repository.searchMeetingSnippets(for: ids, matching: "deploy")
            #expect(snippets.keys.sorted { $0.uuidString < $1.uuidString } == [ids[1]])
            // The earlier of two equally good passages, never the long one.
            #expect(snippets[ids[1]]?.contains("passage") == false)
        }
    }

    // MARK: Launch check

    @Test func damageInAnyPageStopsTheOpeningBeforeAnythingIsWritten() async throws {
        for table in ["notes", "notes_fts_data", "note_document_edits", "meeting_segments", "meeting_segments_fts_data", "sqlite_autoindex_notes_1"] {
            try await withDatabase { url in
                _ = try seed(url, notes: (0..<400).map { "note \($0) " + String(repeating: "text \($0 * 31) ", count: 20) },
                             segments: (0..<400).map { "segment \($0) " + String(repeating: "word \($0 * 17) ", count: 10) })
                let page = try #require(try pages(of: table, in: url).last)
                var bytes = try Data(contentsOf: url)
                let size = 4096
                bytes.replaceSubrange((page - 1) * size..<page * size, with: Data(repeating: 0xA5, count: size))
                try bytes.write(to: url)
                #expect(throws: (any Error).self, "\(table)") { _ = try NoteRepository(databaseURL: url) }
                #expect(try Data(contentsOf: url) == bytes, "\(table) was changed")
            }
        }
    }

    @Test func aBrokenFreePageListStopsTheOpening() async throws {
        try await withDatabase { url in
            _ = try seed(url, notes: (0..<400).map { "note \($0) " + String(repeating: "text \($0 * 31) ", count: 20) })
            do {
                let queue = try DatabaseQueue(path: url.path)
                try await queue.write { try $0.execute(sql: "DELETE FROM notes WHERE rowid > 20") }
                try await queue.writeWithoutTransaction { try $0.execute(sql: "PRAGMA wal_checkpoint(TRUNCATE)") }
                try queue.close()
            }
            // The header keeps the first free page at byte 32. Point it at a page in use:
            // the next save would overwrite a note.
            let used = try #require(try pages(of: "notes", in: url).last)
            var bytes = try Data(contentsOf: url)
            bytes.replaceSubrange(32..<36, with: withUnsafeBytes(of: UInt32(used).bigEndian) { Data($0) })
            try bytes.write(to: url)
            #expect(throws: (any Error).self) { _ = try NoteRepository(databaseURL: url) }
        }
    }

    @Test func aDamagedSearchIndexIsRebuiltFromTheNotes() async throws {
        try await withDatabase { url in
            let ids = try seed(url, notes: ["alpha deploy", "beta"], segments: ["gamma"])
            do {
                // The page stays a valid page, but the index entry it holds loses its header.
                let queue = try DatabaseQueue(path: url.path)
                let entry = try #require(try await queue.read {
                    try Data.fetchOne($0, sql: "SELECT block FROM notes_fts_data WHERE id > 10 ORDER BY length(block) DESC")
                })
                try queue.close()
                var bytes = try Data(contentsOf: url)
                let place = try #require(bytes.range(of: entry))
                bytes.replaceSubrange(place.lowerBound..<place.lowerBound + 4, with: Data(repeating: 0xFF, count: 4))
                try bytes.write(to: url)
            }
            let repository = try NoteRepository(databaseURL: url)
            defer { try? repository.closeForTesting() }
            #expect((try? await repository.search("alpha", limit: 5))?.isEmpty != false)
            let repaired = try await repository.repairSearchIndexes()
            // SQLite reads an index back only from 3.44 on, so macOS 15 has never noticed this damage.
            guard sqlite3_libversion_number() >= 3_044_000 else { return }
            #expect(repaired == 1)
            #expect(try await repository.search("alpha", limit: 5).map(\.id) == [ids[0]])
            #expect(try await repository.fetch(id: ids[0])?.content == "alpha deploy")
            #expect(try await repository.repairSearchIndexes() == 0)
        }
    }

    @Test func aHealthyDatabaseHasNothingToRepair() async throws {
        try await withDatabase { url in
            _ = try seed(url, notes: ["alpha"], segments: ["beta"])
            let repository = try NoteRepository(databaseURL: url)
            defer { try? repository.closeForTesting() }
            #expect(try await repository.repairSearchIndexes() == 0)
        }
    }

    /// What a crash or a power cut leaves: the newest notes only in the write-ahead log.
    @Test(arguments: [false, true]) func opensWithEveryNoteAfterACrash(keepsSharedMemory: Bool) async throws {
        try await withDatabase { url in
            let left = url.deletingLastPathComponent().appending(path: "left/Rasc.sqlite")
            try FileManager.default.createDirectory(at: left.deletingLastPathComponent(), withIntermediateDirectories: true)
            var ids = try seed(url, notes: ["alpha"])
            do {
                let queue = try AppDatabase.open(at: url)
                defer { try? queue.close() }
                let note = Note(id: UUID(), content: "written last", createdAt: .now, updatedAt: .now, deletedAt: nil, keptAt: nil, origin: .scratch)
                try await queue.write { try note.insert($0) }
                ids.append(note.id)
                for suffix in ["", "-wal"] + (keepsSharedMemory ? ["-shm"] : []) {
                    try FileManager.default.copyItem(atPath: url.path + suffix, toPath: left.path + suffix)
                }
            }
            let log = try FileManager.default.attributesOfItem(atPath: left.path + "-wal")[.size] as? Int
            #expect(try #require(log) > 0)

            let repository = try NoteRepository(databaseURL: left)
            defer { try? repository.closeForTesting() }
            #expect(try await repository.fetch(id: ids[1])?.content == "written last")
            #expect(try await repository.search("written", limit: 5).map(\.id) == [ids[1]])
            #expect(try await repository.search("alpha", limit: 5).map(\.id) == [ids[0]])
            #expect(try await repository.repairSearchIndexes() == 0)
        }
    }
}
