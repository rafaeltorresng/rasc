import Foundation
import GRDB
import Testing
@testable import RascCore

struct FileTranscriptTests {
    private let root = FileManager.default.temporaryDirectory
        .appending(path: "RascFileTranscriptTests-\(UUID().uuidString)", directoryHint: .isDirectory)

    private func databaseURL() throws -> URL {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root.appending(path: "test.sqlite")
    }

    @Test
    func theMigrationMarksNoEarlierMeetingAsAFileAndKeepsIt() async throws {
        let url = try databaseURL()
        defer { try? FileManager.default.removeItem(at: root) }
        let noteID = UUID()
        do {
            let old = try DatabaseQueue(path: url.path)
            try AppDatabase.migrator.migrate(old, upTo: "v15_meeting_note_times")
            try await old.write { database in
                let now = Date(timeIntervalSince1970: 1_750_000_000)
                try database.execute(
                    sql: """
                        INSERT INTO notes (id, content, created_at, updated_at, has_images, origin)
                        VALUES (?, 'Standup', ?, ?, 0, 'meeting')
                        """,
                    arguments: [noteID, now, now]
                )
                try database.execute(
                    sql: "INSERT INTO meetings (note_id, started_at, ended_at, notes, call_app) VALUES (?, ?, ?, 'mine', 'Zoom')",
                    arguments: [noteID, now, now.addingTimeInterval(60)]
                )
                try database.execute(
                    sql: "INSERT INTO meeting_segments (note_id, track, start_ms, end_ms, text) VALUES (?, 'others', 0, 1000, 'hello')",
                    arguments: [noteID]
                )
            }
            try old.close()
        }

        let repository = try NoteRepository(databaseURL: url)
        let record = try #require(try await repository.fetchMeeting(noteID: noteID))
        #expect(!record.fromFile && record.callApp == "Zoom" && record.notes == "mine" && record.duration == 60)
        #expect(try await repository.fetchMeetingSegments(noteID: noteID).map(\.text) == ["hello"])
        #expect(!(try await repository.fetchMeetingSpeakers(noteID: noteID)).isSingleVoice)
    }

    @Test
    func aFileTranscriptHasOneVoiceWithNoNameUntilGivenOne() async throws {
        let url = try databaseURL()
        defer { try? FileManager.default.removeItem(at: root) }
        let repository = try NoteRepository(databaseURL: url)
        let when = Date(timeIntervalSince1970: 1_750_000_000)
        let id = try await repository.createFileTranscript(
            title: "Interview", transcribedAt: when, duration: 90,
            lines: [(0, 2_000, "Good morning."), (4_000, 6_000, "The budget is approved.")]
        )

        let record = try #require(try await repository.fetchMeeting(noteID: id))
        #expect(record.fromFile && record.startedAt == when && record.duration == 90)
        #expect(try await repository.fetch(id: id)?.content == "Interview")

        let segments = try await repository.fetchMeetingSegments(noteID: id)
        var speakers = try await repository.fetchMeetingSpeakers(noteID: id)
        #expect(MeetingTranscriptFormatter.plainText(for: segments, speakers: speakers)
            == "00:00 — Good morning. The budget is approved.")
        let row = try #require(try await repository.fetchMeetingRowInfo(noteIDs: [id])[id])
        #expect(row.fromFile && row.firstName == nil)
        #expect(try await repository.search("budget", limit: 10, scope: .meetings).map(\.id) == [id])
        #expect(try await repository.searchMeetingSnippets(for: [id], matching: "budget")[id]
            == "00:04 — The budget is approved.")
        let exported = try await repository.exportSnapshot(for: .selected([id]))
        #expect(exported.first?.meetingSpeakers.isSingleVoice == true)

        #expect(try await repository.nameMeetingSpeaker(MeetingSpeakers.everyoneElse, as: "Ana", noteID: id))
        speakers = try await repository.fetchMeetingSpeakers(noteID: id)
        #expect(MeetingTranscriptFormatter.plainText(for: segments, speakers: speakers)
            .hasPrefix("Ana 00:00 — Good morning."))

        // A backup is the whole database, so it keeps what a file transcript is.
        let copy = root.appending(path: "backup.sqlite")
        try await repository.backup(to: copy)
        let restored = try NoteRepository(databaseURL: copy)
        #expect(try await restored.fetchMeeting(noteID: id)?.fromFile == true)
    }
}
