import Foundation
import GRDB
import Testing
@testable import RascCore

struct MeetingPersistenceTests {
    private static let png = Data(
        base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGP4z8DwHwAFAAH/iZk9HQAAAABJRU5ErkJggg=="
    )!

    @Test
    func migrationFromV12PreservesAllExistingDataAndPassesIntegrityChecks() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }

        let oldQueue = try DatabaseQueue(path: fixture.databaseURL.path)
        try AppDatabase.migrator.migrate(oldQueue, upTo: "v12_voice_custom_words")

        let now = Date(timeIntervalSince1970: 1_750_000_000)
        let scratchID = UUID()
        let keptID = UUID()
        let dictationID = UUID()
        let discardedID = UUID()
        let imageNoteID = UUID()
        let revisionID = UUID()
        let customWordID = UUID()

        let doc = NoteDocument(parts: [.text("Before image"), .image(data: Self.png, typeIdentifier: "public.png")])
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        let docBytes = try encoder.encode(doc)

        try await oldQueue.write { db in
            try db.execute(
                sql: """
                    INSERT INTO notes (id, content, created_at, updated_at, deleted_at, kept_at, has_images, origin)
                    VALUES (?, ?, ?, ?, NULL, NULL, 0, 'scratch')
                    """,
                arguments: [scratchID, "Scratch note before v13", now, now]
            )
            try db.execute(
                sql: """
                    INSERT INTO notes (id, content, created_at, updated_at, deleted_at, kept_at, has_images, origin)
                    VALUES (?, ?, ?, ?, NULL, ?, 0, 'scratch')
                    """,
                arguments: [keptID, "Kept note before v13", now, now, now]
            )
            try db.execute(
                sql: """
                    INSERT INTO notes (id, content, created_at, updated_at, deleted_at, kept_at, has_images, origin)
                    VALUES (?, ?, ?, ?, NULL, NULL, 0, 'dictation')
                    """,
                arguments: [dictationID, "Dictation before v13", now, now]
            )
            try db.execute(
                sql: """
                    INSERT INTO notes (id, content, created_at, updated_at, deleted_at, kept_at, has_images, origin)
                    VALUES (?, ?, ?, ?, ?, NULL, 0, 'scratch')
                    """,
                arguments: [discardedID, "Discarded before v13", now, now, now]
            )
            try db.execute(
                sql: """
                    INSERT INTO notes (id, content, created_at, updated_at, deleted_at, kept_at, has_images, origin)
                    VALUES (?, ?, ?, ?, NULL, NULL, 1, 'scratch')
                    """,
                arguments: [imageNoteID, doc.text, now, now]
            )
            try db.execute(
                sql: "INSERT INTO note_document_bases (note_id, document) VALUES (?, ?)",
                arguments: [imageNoteID, docBytes]
            )
            try db.execute(
                sql: "INSERT INTO note_document_edits (note_id, revision, text_segments) VALUES (?, 0, NULL)",
                arguments: [imageNoteID]
            )
            try db.execute(
                sql: """
                    INSERT INTO refinement_revisions (id, note_id, before_content, after_content, provider, model_identifier, prompt_version, created_at)
                    VALUES (?, ?, ?, ?, 'apple', 'fm-1', 'v1', ?)
                    """,
                arguments: [revisionID, keptID, "raw kept", "Kept note before v13", now]
            )
            try db.execute(
                sql: """
                    INSERT INTO voice_custom_words (id, term, alias, created_at)
                    VALUES (?, 'Rasc', 'rask', ?)
                    """,
                arguments: [customWordID, now]
            )
        }
        try oldQueue.close()

        let repository = try NoteRepository(databaseURL: fixture.databaseURL)
        defer { try? repository.closeForTesting() }

        #expect(try await repository.fetch(id: scratchID)?.content == "Scratch note before v13")
        #expect(try await repository.fetch(id: keptID)?.isKept == true)
        #expect(try await repository.fetch(id: dictationID)?.origin == .dictation)
        #expect(try await repository.fetch(id: discardedID) == nil)
        #expect(try await repository.fetchDocument(id: imageNoteID) == doc)
        #expect(try await repository.refinementRevisions(for: keptID).map(\.id) == [revisionID])
        #expect(try await repository.voiceCustomWords().map(\.term) == ["Rasc"])

        let db = try DatabaseQueue(path: fixture.databaseURL.path)
        defer { try? db.close() }
        let checks = try await db.read { database -> (String?, Int, Int?, Bool, Bool, Bool) in
            let quickCheck = try String.fetchOne(database, sql: "PRAGMA quick_check")
            let fkViolations = try Row.fetchAll(database, sql: "PRAGMA foreign_key_check").count
            let discardedCount = try Int.fetchOne(database, sql: "SELECT COUNT(*) FROM notes WHERE id = ?", arguments: [discardedID])
            return (
                quickCheck,
                fkViolations,
                discardedCount,
                try database.tableExists("meetings"),
                try database.tableExists("meeting_segments"),
                try database.tableExists("meeting_segments_fts")
            )
        }
        #expect(checks.0 == "ok")
        #expect(checks.1 == 0)
        #expect(checks.2 == 1)
        #expect(checks.3)
        #expect(checks.4)
        #expect(checks.5)
    }

    @Test
    func anInterruptedMeetingEndsWithItsLastWordsAndAnEmptyOneIsDiscarded() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let repository = try NoteRepository(databaseURL: fixture.databaseURL)
        defer { try? repository.closeForTesting() }

        let launch = Date(timeIntervalSince1970: 1_760_000_000)
        let (spoken, _) = try await repository.createMeetingNote(startedAt: launch.addingTimeInterval(-900))
        try await repository.appendMeetingSegment(noteID: spoken.id, track: .others, startMs: 1_000, endMs: 61_000, text: "Oi")
        let (empty, _) = try await repository.createMeetingNote(startedAt: launch.addingTimeInterval(-600))
        let (named, _) = try await repository.createMeetingNote(startedAt: launch.addingTimeInterval(-300), initialText: "Plan")
        let (current, _) = try await repository.createMeetingNote(startedAt: launch.addingTimeInterval(1))
        try await repository.finishInterruptedMeetings(startedBefore: launch)

        #expect(try await repository.fetchMeeting(noteID: spoken.id)?.duration == 61)
        #expect(try await repository.fetch(id: empty.id) == nil)
        #expect(try await repository.fetch(id: named.id) != nil)
        #expect(try await repository.fetchMeeting(noteID: current.id)?.endedAt == nil)
    }

    @Test
    func createAppendOrderFinalizeAndTrackConstraint() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let repository = try NoteRepository(databaseURL: fixture.databaseURL)
        defer { try? repository.closeForTesting() }

        let startedAt = Date(timeIntervalSince1970: 1_760_000_000)
        let (note, meeting) = try await repository.createMeetingNote(startedAt: startedAt)
        #expect(note.origin == .meeting)
        #expect(note.content.isEmpty)
        #expect(meeting.noteID == note.id)
        #expect(meeting.startedAt == startedAt)
        #expect(meeting.endedAt == nil)
        #expect(meeting.duration == nil)

        // Unfinalized meeting omitted from durations batch.
        #expect(try await repository.fetchMeetingDurations(noteIDs: [note.id]).isEmpty)

        // Insert out of order and with a timestamp tie to verify (start_ms ASC, id ASC).
        let late = try await repository.appendMeetingSegment(
            noteID: note.id, track: .others, startMs: 12_000, endMs: 15_000, text: "Late segment"
        )
        let firstTie = try await repository.appendMeetingSegment(
            MeetingSegment(noteID: note.id, track: .you, startMs: 5_000, endMs: 7_000, text: "First at 5s")
        )
        let secondTie = try await repository.appendMeetingSegment(
            noteID: note.id, track: .others, startMs: 5_000, endMs: 8_000, text: "Second at 5s"
        )

        #expect(late.id != nil)
        #expect(firstTie.id != nil)
        #expect(secondTie.id != nil)

        let segments = try await repository.fetchMeetingSegments(noteID: note.id)
        #expect(segments == [firstTie, secondTie, late])

        // Meetings live in their own scope, never among Thoughts or Dictation History.
        #expect(NoteBrowseScope.meetings.includes(note))
        #expect(!NoteBrowseScope.thoughts.includes(note))
        #expect(!NoteBrowseScope.dictationHistory.includes(note))
        #expect(try await repository.recent(limit: 10, scope: .meetings).map(\.id) == [note.id])
        #expect(try await repository.recent(limit: 10, scope: .thoughts).isEmpty)
        #expect(try await repository.fetchMostRecent() == nil)
        #expect(try await repository.recent(limit: 10, scope: .dictationHistory).isEmpty)
        #expect(try await repository.fetchAllNonDeleted(scope: .dictationHistory).isEmpty)
        #expect(try await repository.search("First", limit: 10, scope: .dictationHistory).isEmpty)

        // Appending a segment advances notes.updated_at.
        let updatedNote = try #require(try await repository.fetch(id: note.id))
        #expect(updatedNote.updatedAt > startedAt)

        // Finalize with earlier date clamps to startedAt (non-negative duration).
        let clamped = try #require(try await repository.finalizeMeeting(
            noteID: note.id,
            endedAt: startedAt.addingTimeInterval(-30)
        ))
        #expect(clamped.duration == 0)

        let endedAt = startedAt.addingTimeInterval(42 * 60)
        let finalized = try #require(try await repository.finalizeMeeting(noteID: note.id, endedAt: endedAt))
        #expect(finalized.endedAt == endedAt)
        #expect(finalized.duration == TimeInterval(42 * 60))
        #expect(try await repository.fetchMeeting(noteID: note.id) == finalized)

        let durations = try await repository.fetchMeetingDurations(noteIDs: [note.id, UUID()])
        #expect(durations == [note.id: TimeInterval(42 * 60)])

        // SQLite CHECK constraint rejects invalid track values.
        let rawDB = try DatabaseQueue(path: fixture.databaseURL.path)
        defer { try? rawDB.close() }
        do {
            try await rawDB.write { db in
                try db.execute(
                    sql: """
                        INSERT INTO meeting_segments (note_id, track, start_ms, end_ms, text)
                        VALUES (?, 'moderator', 0, 1000, 'invalid')
                        """,
                    arguments: [note.id]
                )
            }
            Issue.record("Expected CHECK constraint failure for invalid track")
        } catch {
            #expect(String(describing: error).localizedCaseInsensitiveContains("constraint"))
        }
    }

    @Test
    func searchFindsTranscriptWordsWithDiacriticsPrefixesDeduplicationAndUndo() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let repository = try NoteRepository(databaseURL: fixture.databaseURL)
        defer { try? repository.closeForTesting() }

        let (meetingNote, _) = try await repository.createMeetingNote(
            startedAt: Date(timeIntervalSince1970: 1_760_000_000),
            initialText: "Planejamento Q1"
        )
        _ = try await repository.appendMeetingSegment(
            noteID: meetingNote.id,
            track: .you,
            startMs: 5_000,
            endMs: 9_000,
            text: "Precisamos revisar o orçamento aprovado antes da reunião."
        )
        _ = try await repository.appendMeetingSegment(
            noteID: meetingNote.id,
            track: .others,
            startMs: 3_909_000,
            endMs: 3_915_000,
            text: "O orçamento do servidor sobe em março, sem aprovação final."
        )

        let bodyNote = try await repository.createScratch(content: "Notas sobre deployment azul")

        // Portuguese diacritics + prefix matching in transcript only.
        let accented = try await repository.search("orcamento", limit: 10, scope: .meetings)
        #expect(accented.map(\.id) == [meetingNote.id]) // deduplicated despite 2 matching segments

        let prefixed = try await repository.search("reun", limit: 10, scope: .all)
        #expect(prefixed.map(\.id) == [meetingNote.id])

        // Body search still works normally.
        let bodyHits = try await repository.search("deplo", limit: 10, scope: .thoughts)
        #expect(bodyHits.map(\.id) == [bodyNote.id])

        // Snippet prefers query context and includes speaker + timestamp.
        let snippets = try await repository.searchMeetingSnippets(
            for: [meetingNote.id, bodyNote.id],
            matching: "orcamento"
        )
        let snippet = try #require(snippets[meetingNote.id])
        #expect(snippet.contains(" 0:05 — "))
        #expect(snippet.contains("orçamento"))
        #expect(snippets[bodyNote.id] == nil)

        // Discarding removes meeting note from search & metadata immediately.
        let receipt = try #require(try await repository.delete(id: meetingNote.id))
        #expect(try await repository.search("orcamento", limit: 10, scope: .all).isEmpty)
        #expect(try await repository.searchMeetingSnippets(for: [meetingNote.id], matching: "orcamento").isEmpty)
        #expect(try await repository.fetchMeeting(noteID: meetingNote.id) == nil)
        #expect(try await repository.fetchMeetingSegments(noteID: meetingNote.id).isEmpty)

        // Undo restores note and FTS visibility.
        _ = try await repository.restoreDiscard(receipt)
        #expect(try await repository.search("orcamento", limit: 10, scope: .meetings).map(\.id) == [meetingNote.id])
        #expect(try await repository.fetchMeetingSegments(noteID: meetingNote.id).count == 2)
    }

    @Test
    func purgeCascadesMeetingsSegmentsAndFTSAndBackupPreservesThem() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let repository = try NoteRepository(databaseURL: fixture.databaseURL)
        defer { try? repository.closeForTesting() }

        let now = Date()
        let (expired, _) = try await repository.createMeetingNote(startedAt: now.addingTimeInterval(-10 * 86_400), initialText: "Expired meeting")
        _ = try await repository.appendMeetingSegment(
            noteID: expired.id, track: .others, startMs: 1_000, endMs: 4_000, text: "Palavra expirada exclusiva"
        )

        let (active, _) = try await repository.createMeetingNote(startedAt: now.addingTimeInterval(-600), initialText: "Active meeting")
        _ = try await repository.appendMeetingSegment(
            noteID: active.id, track: .you, startMs: 2_000, endMs: 5_000, text: "Palavra ativa exclusiva"
        )
        _ = try await repository.finalizeMeeting(noteID: active.id, endedAt: now)

        // Verify backup preserves meetings, segments, and FTS searchability before purge.
        let backupURL = fixture.root.appending(path: "backup.sqlite")
        try await repository.backup(to: backupURL)
        let restoredRepo = try NoteRepository(databaseURL: backupURL)
        defer { try? restoredRepo.closeForTesting() }
        #expect(try await restoredRepo.fetchMeetingSegments(noteID: active.id).count == 1)
        #expect(try await restoredRepo.fetchMeeting(noteID: active.id)?.duration != nil)
        #expect(try await restoredRepo.search("expirada", limit: 10, scope: .all).map(\.id) == [expired.id])

        // Soft-delete expired meeting and backdate deleted_at past 7 days.
        _ = try await repository.delete(id: expired.id)
        let rawDB = try DatabaseQueue(path: fixture.databaseURL.path)
        defer { try? rawDB.close() }
        try await rawDB.write { db in
            try db.execute(
                sql: "UPDATE notes SET deleted_at = ? WHERE id = ?",
                arguments: [now.addingTimeInterval(-8 * 86_400), expired.id]
            )
        }

        let purged = try await repository.purgeExpiredSoftDeletedNotes(olderThanDays: 7, now: now)
        #expect(purged == 1)

        let counts = try await rawDB.read { db in
            (
                expiredMeetings: try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM meetings WHERE note_id = ?", arguments: [expired.id]),
                expiredSegments: try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM meeting_segments WHERE note_id = ?", arguments: [expired.id]),
                expiredFTS: try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM meeting_segments_fts WHERE meeting_segments_fts MATCH 'expirada'"),
                activeMeetings: try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM meetings WHERE note_id = ?", arguments: [active.id]),
                activeSegments: try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM meeting_segments WHERE note_id = ?", arguments: [active.id]),
                fkViolations: try Row.fetchAll(db, sql: "PRAGMA foreign_key_check").count
            )
        }
        #expect(counts.expiredMeetings == 0)
        #expect(counts.expiredSegments == 0)
        #expect(counts.expiredFTS == 0)
        #expect(counts.activeMeetings == 1)
        #expect(counts.activeSegments == 1)
        #expect(counts.fkViolations == 0)
        try await rawDB.write { db in
            try db.execute(sql: "INSERT INTO meeting_segments_fts(meeting_segments_fts) VALUES('integrity-check')")
        }
    }

    @Test
    func exportSnapshotPopulatesMeetingSegmentsAndFormatterHandlesTimestamps() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let repository = try NoteRepository(databaseURL: fixture.databaseURL)
        defer { try? repository.closeForTesting() }

        let (meeting, _) = try await repository.createMeetingNote(initialText: "Weekly sync")
        let s1 = try await repository.appendMeetingSegment(
            noteID: meeting.id, track: .you, startMs: 65_000, endMs: 68_000, text: "Check roadmap"
        )
        let s2 = try await repository.appendMeetingSegment(
            noteID: meeting.id, track: .others, startMs: 3_723_000, endMs: 3_728_000, text: "Confirmed"
        )
        let scratch = try await repository.createScratch(content: "Plain thought")

        let snapshots = try await repository.exportSnapshot(for: .selected([meeting.id, scratch.id]))
        let meetingSnapshot = try #require(snapshots.first { $0.note.id == meeting.id })
        let scratchSnapshot = try #require(snapshots.first { $0.note.id == scratch.id })
        #expect(meetingSnapshot.meetingSegments == [s1, s2])
        #expect(scratchSnapshot.meetingSegments.isEmpty)

        #expect(MeetingTranscriptFormatter.formatTimestamp(milliseconds: 0) == "00:00")
        #expect(MeetingTranscriptFormatter.formatTimestamp(milliseconds: 65_000) == "01:05")
        #expect(MeetingTranscriptFormatter.formatTimestamp(milliseconds: 3_723_000) == "1:02:03")

        let nonMeeting = "  Keep verbatim  \r\n"
        #expect(MeetingTranscriptFormatter.appendingMarkdownSection(to: nonMeeting, segments: []) == nonMeeting)

        let emptyBodyRendered = MeetingTranscriptFormatter.appendingMarkdownSection(to: "   \n", segments: [s1])
        #expect(emptyBodyRendered == "## Transcript\n\nYou 01:05 — Check roadmap")

        let withBodyRendered = MeetingTranscriptFormatter.appendingMarkdownSection(to: "Weekly sync", segments: [s1, s2])
        #expect(withBodyRendered == """
        Weekly sync

        ## Transcript

        You 01:05 — Check roadmap

        Others 1:02:03 — Confirmed
        """)

        let multiline = MeetingSegment(
            noteID: meeting.id,
            track: .you,
            startMs: 9_000,
            endMs: 12_000,
            text: "  First line\r\nSecond line\n\nThird line\rFourth line  "
        )
        #expect(MeetingTranscriptFormatter.formatLine(multiline) == "You 00:09 — First line Second line Third line Fourth line")
    }

    @Test
    func consecutiveLinesFromOneSpeakerReadAsOneTurn() {
        let noteID = UUID()
        func segment(_ track: MeetingTrack, _ start: Int64, _ text: String) -> MeetingSegment {
            MeetingSegment(noteID: noteID, track: track, startMs: start, endMs: start + 1_000, text: text)
        }
        let turns = MeetingTranscriptFormatter.turns(for: [
            segment(.others, 0, "One."), segment(.others, 2_000, "Two."),
            segment(.you, 4_000, "Three."), segment(.others, 6_000, "Four."),
            segment(.others, 90_000, "Much later.")
        ])
        #expect(turns.map(\.text) == ["One. Two.", "Three.", "Four.", "Much later."])
        #expect(turns.map(\.startMs) == [0, 4_000, 6_000, 90_000])
        #expect(MeetingTranscriptFormatter.turns(for: []).isEmpty)
    }

    @Test
    func discardRefusesNewSegmentsAndFinalizesAsNoOp() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let repository = try NoteRepository(databaseURL: fixture.databaseURL)
        defer { try? repository.closeForTesting() }

        let (meeting, _) = try await repository.createMeetingNote(
            startedAt: Date(timeIntervalSince1970: 1_760_000_000),
            initialText: "Active call"
        )
        _ = try await repository.delete(id: meeting.id)

        // Appending to a discarded or missing meeting must throw staleContent.
        await #expect(throws: NoteRepository.PersistenceError.staleContent) {
            try await repository.appendMeetingSegment(
                noteID: meeting.id, track: .you, startMs: 0, endMs: 1_000, text: "Late line"
            )
        }
        await #expect(throws: NoteRepository.PersistenceError.staleContent) {
            try await repository.appendMeetingSegment(
                noteID: UUID(), track: .others, startMs: 0, endMs: 1_000, text: "Orphan line"
            )
        }

        // Finalizing a discarded or missing meeting is a safe no-op returning nil.
        #expect(try await repository.finalizeMeeting(noteID: meeting.id, endedAt: Date()) == nil)
        #expect(try await repository.finalizeMeeting(noteID: UUID(), endedAt: Date()) == nil)
    }

    @Test
    func aRevisedSegmentIsFoundByItsNewWordsOnly() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "RascRevise-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let repository = try NoteRepository(databaseURL: directory.appending(path: "rasc.sqlite"))
        let (note, _) = try await repository.createMeetingNote()
        let segment = try await repository.appendMeetingSegment(
            noteID: note.id, track: .others, startMs: 0, endMs: 900, text: "zebra"
        )
        let id = try #require(segment.id)
        #expect(try await repository.reviseMeetingSegment(id: id, noteID: note.id, text: "girafa"))
        #expect(try await repository.search("zebra", limit: 5, scope: .meetings).isEmpty)
        #expect(try await repository.search("girafa", limit: 5, scope: .meetings).map(\.id) == [note.id])

        _ = try await repository.delete(id: note.id)
        #expect(try await !repository.reviseMeetingSegment(id: id, noteID: note.id, text: "leão"))
    }

    @Test
    func undoingADiscardDuringAMeetingRestoresItsEndTime() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let repository = try NoteRepository(databaseURL: fixture.databaseURL)
        let start = Date(timeIntervalSince1970: 1_750_000_000)
        let (note, _) = try await repository.createMeetingNote(startedAt: start)
        let receipt = try #require(try await repository.delete(id: note.id))
        #expect(try await repository.finalizeMeeting(noteID: note.id, endedAt: start.addingTimeInterval(90)) == nil)
        _ = try await repository.restoreDiscard(receipt)
        #expect(try await repository.fetchMeeting(noteID: note.id)?.duration == 90)
    }

    @Test
    func meetingsStayOutOfThoughtsOlderThanAWeekAndDictationHistory() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let repository = try NoteRepository(databaseURL: fixture.databaseURL)
        defer { try? repository.closeForTesting() }

        let now = Date(timeIntervalSince1970: 1_760_000_000)
        let eightDaysAgo = now.addingTimeInterval(-8 * 86_400)
        let cutoff = now.addingTimeInterval(-7 * 86_400)

        let (oldUnkept, _) = try await repository.createMeetingNote(startedAt: eightDaysAgo, initialText: "Old unkept meeting")
        let (oldKept, _) = try await repository.createMeetingNote(startedAt: eightDaysAgo, initialText: "Old kept meeting")
        _ = try await repository.keep(id: oldKept.id)
        let (recentUnkept, _) = try await repository.createMeetingNote(startedAt: now, initialText: "Recent meeting")

        let dictation = try await repository.createScratch(content: "Old dictation", origin: .dictation)
        let rawDB = try DatabaseQueue(path: fixture.databaseURL.path)
        defer { try? rawDB.close() }
        try await rawDB.write { db in
            try db.execute(sql: "UPDATE notes SET created_at = ? WHERE id = ?", arguments: [eightDaysAgo, dictation.id])
        }

        let older = try await repository.fetchUnkeptCreatedBefore(cutoff)
        #expect(older.isEmpty)

        let dictationHistory = try await repository.fetchAllNonDeleted(scope: .dictationHistory)
        #expect(dictationHistory.map(\.id) == [dictation.id])

        let thoughts = try await repository.fetchAllNonDeleted(scope: .thoughts)
        #expect(thoughts.isEmpty)

        let meetings = try await repository.fetchAllNonDeleted(scope: .meetings)
        #expect(Set(meetings.map(\.id)) == [oldUnkept.id, oldKept.id, recentUnkept.id])
    }

    @Test
    func rowInfoReturnsDurationAndEarliestLinePerLiveMeeting() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let repository = try NoteRepository(databaseURL: fixture.databaseURL)
        defer { try? repository.closeForTesting() }

        let start = Date(timeIntervalSince1970: 1_760_000_000)
        let (finished, _) = try await repository.createMeetingNote(startedAt: start)
        _ = try await repository.appendMeetingSegment(
            noteID: finished.id, track: .you, startMs: 5_000, endMs: 6_000, text: "Second"
        )
        _ = try await repository.appendMeetingSegment(
            noteID: finished.id, track: .others, startMs: 1_000, endMs: 2_000, text: "First"
        )
        _ = try await repository.finalizeMeeting(noteID: finished.id, endedAt: start.addingTimeInterval(2_520))
        let (running, _) = try await repository.createMeetingNote(startedAt: start)
        let (discarded, _) = try await repository.createMeetingNote(startedAt: start)
        _ = try await repository.delete(id: discarded.id)
        let scratch = try await repository.createScratch(content: "Plain thought")

        let info = try await repository.fetchMeetingRowInfo(
            noteIDs: [finished.id, running.id, discarded.id, scratch.id]
        )

        #expect(info == [
            finished.id: MeetingRowInfo(duration: 2_520, firstTrack: .others, firstText: "First"),
            running.id: MeetingRowInfo(duration: nil),
        ])
        #expect(try await repository.fetchMeetingRowInfo(noteIDs: []).isEmpty)
    }

    @Test
    func transcriptSnippetsAreOmittedWhenTheNoteTextAlreadyMatches() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let repository = try NoteRepository(databaseURL: fixture.databaseURL)
        defer { try? repository.closeForTesting() }

        let (typed, _) = try await repository.createMeetingNote(initialText: "Budget review")
        let (spoken, _) = try await repository.createMeetingNote()
        for id in [typed.id, spoken.id] {
            _ = try await repository.appendMeetingSegment(
                noteID: id, track: .others, startMs: 1_000, endMs: 2_000, text: "The budget is approved"
            )
        }

        let snippets = try await repository.searchMeetingSnippets(for: [typed.id, spoken.id], matching: "budg")
        #expect(snippets == [spoken.id: "Others 0:01 — The budget is approved"])
        // A match that exists only in the transcript of a meeting with typed notes is still shown.
        let other = try await repository.searchMeetingSnippets(for: [typed.id], matching: "approved")
        #expect(other[typed.id] != nil)
    }

    @Test
    func meetingsRecordedBeforeNotesAndSpeakersKeepEverything() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let id = UUID()
        let start = Date(timeIntervalSince1970: 1_750_000_000)
        do {
            let queue = try DatabaseQueue(path: fixture.databaseURL.path)
            try AppDatabase.migrator.migrate(queue, upTo: "v13_meeting_notes")
            try await queue.write { db in
                try db.execute(
                    sql: "INSERT INTO notes (id, content, created_at, updated_at, origin) VALUES (?, 'Weekly', ?, ?, 'meeting')",
                    arguments: [id, start, start]
                )
                try db.execute(
                    sql: "INSERT INTO meetings (note_id, started_at, ended_at) VALUES (?, ?, ?)",
                    arguments: [id, start, start.addingTimeInterval(60)]
                )
                try db.execute(
                    sql: "INSERT INTO meeting_segments (note_id, track, start_ms, end_ms, text) VALUES (?, 'others', 0, 900, 'Good morning')",
                    arguments: [id]
                )
            }
            try queue.close()
        }

        let repository = try NoteRepository(databaseURL: fixture.databaseURL)
        defer { try? repository.closeForTesting() }
        let meeting = try #require(try await repository.fetchMeeting(noteID: id))
        #expect(meeting.duration == 60)
        #expect(meeting.notes.isEmpty)
        #expect(meeting.callApp == nil)
        let segments = try await repository.fetchMeetingSegments(noteID: id)
        #expect(segments.map(\.text) == ["Good morning"])
        #expect(segments.map(\.speaker) == [nil])
        #expect(try await repository.setMeetingNotes("Ask about the budget", noteID: id))
        #expect(try await repository.search("budget", limit: 10).map(\.id) == [id])
    }

    @Test
    func ownNotesAreSearchedExportedAndNeverMixedIntoTheTranscript() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let repository = try NoteRepository(databaseURL: fixture.databaseURL)
        defer { try? repository.closeForTesting() }
        let (note, _) = try await repository.createMeetingNote(callApp: "Zoom")
        try await repository.appendMeetingSegment(
            noteID: note.id, track: .others, startMs: 1_000, endMs: 2_000, text: "Hello there"
        )

        #expect(try await repository.setMeetingNotes("Pergunte sobre o orçamento", noteID: note.id))
        #expect(try await repository.search("orcamento", limit: 10).map(\.id) == [note.id])
        let snippets = try await repository.searchMeetingSnippets(for: [note.id], matching: "orcamento")
        #expect(snippets[note.id] == "Notes — Pergunte sobre o orçamento")
        #expect(try await repository.fetchMeetingRowInfo(noteIDs: [note.id])[note.id]?.callApp == "Zoom")

        let snapshot = try #require(try await repository.exportSnapshot(for: .selected([note.id])).first)
        #expect(MeetingTranscriptFormatter.markdownSection(
            for: snapshot.meetingSegments, speakers: snapshot.meetingSpeakers, notes: snapshot.meetingNotes
        ) == "## Notes\n\nPergunte sobre o orçamento\n\n## Transcript\n\nOthers 00:01 — Hello there")

        _ = try await repository.delete(id: note.id)
        #expect(try await repository.setMeetingNotes("Late", noteID: note.id) == false)
    }

    @Test
    func namingAVoiceNamesItEverywhereAndAnEmptyNameTakesItBack() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let repository = try NoteRepository(databaseURL: fixture.databaseURL)
        defer { try? repository.closeForTesting() }
        let (note, _) = try await repository.createMeetingNote()
        let first = try await repository.appendMeetingSegment(
            noteID: note.id, track: .others, startMs: 0, endMs: 900, text: "Hello"
        )
        let second = try await repository.appendMeetingSegment(
            noteID: note.id, track: .others, startMs: 1_000, endMs: 2_000, text: "Goodbye"
        )
        let mine = try await repository.appendMeetingSegment(
            noteID: note.id, track: .you, startMs: 3_000, endMs: 4_000, text: "Thanks"
        )
        #expect(try await repository.nameMeetingSpeaker(MeetingSpeakers.everyoneElse, as: "  Ana   Lima ", noteID: note.id))
        var segments = try await repository.fetchMeetingSegments(noteID: note.id)
        var speakers = try await repository.fetchMeetingSpeakers(noteID: note.id)
        #expect(MeetingTranscriptFormatter.plainText(for: segments, speakers: speakers)
            == "Ana Lima 00:00 — Hello Goodbye\n\nYou 00:03 — Thanks")

        let ids = try [first, second, mine].map { try #require($0.id) }
        #expect(try await repository.assignMeetingSpeakers([ids[0]: 1, ids[1]: 2, ids[2]: 1], noteID: note.id))
        #expect(try await repository.nameMeetingSpeaker(2, as: "Bruno", noteID: note.id))
        segments = try await repository.fetchMeetingSegments(noteID: note.id)
        speakers = try await repository.fetchMeetingSpeakers(noteID: note.id)
        #expect(segments.map(\.speaker) == [1, 2, nil])
        #expect(MeetingTranscriptFormatter.plainText(for: segments, speakers: speakers)
            == "Others 00:00 — Hello\n\nBruno 00:01 — Goodbye\n\nYou 00:03 — Thanks")

        #expect(try await repository.nameMeetingSpeaker(2, as: " ", noteID: note.id))
        #expect(try await repository.fetchMeetingSpeakers(noteID: note.id).names[2] == nil)
        // A voice without a name is one of the others again.
        #expect(try await repository.fetchMeetingSegments(noteID: note.id).map(\.speaker) == [1, nil, nil])
        #expect(try await repository.unassignMeetingSpeakers([ids[0]], noteID: note.id))
        #expect(try await repository.fetchMeetingSegments(noteID: note.id).map(\.speaker) == [nil, nil, nil])
        #expect(try await repository.fetchMeetingRowInfo(noteIDs: [note.id])[note.id]?.firstName == "Ana Lima")
    }

    private struct Fixture {
        let root: URL
        let databaseURL: URL

        init() throws {
            root = FileManager.default.temporaryDirectory
                .appending(path: "RascMeetingTests-\(UUID().uuidString)", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            databaseURL = root.appending(path: "test.sqlite")
        }

        func remove() {
            try? FileManager.default.removeItem(at: root)
        }
    }
}
