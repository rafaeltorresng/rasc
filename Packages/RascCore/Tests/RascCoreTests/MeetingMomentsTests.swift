import Foundation
import GRDB
import Testing
@testable import RascCore

/// When each line of the notes was first written, however the text gets there.
struct MeetingNoteTimesTests {
    /// Types one character at a time, as an editor reports it.
    private func type(_ text: String, into notes: inout MeetingNotes, atMs now: Int64?) {
        for character in text { notes.edit(to: notes.text + String(character), atMs: now) }
    }

    private func written(_ lines: (String, Int64)...) -> MeetingNotes {
        var notes = MeetingNotes()
        for (index, line) in lines.enumerated() {
            type((index == 0 ? "" : "\n") + line.0, into: &notes, atMs: line.1)
        }
        return notes
    }

    @Test
    func aLineRemembersItsFirstCharacter() {
        var notes = MeetingNotes()
        type("bud", into: &notes, atMs: 1_000)
        type("get", into: &notes, atMs: 9_000)
        type("\n\n", into: &notes, atMs: 10_000)
        #expect(notes.times == [1_000, nil, nil])
        type("Ana", into: &notes, atMs: 20_000)
        #expect(notes.text == "budget\n\nAna")
        #expect(notes.times == [1_000, nil, 20_000])
        #expect(notes.timeByLine == [0: 1_000, 2: 20_000])
    }

    @Test
    func editingKeepsTheFirstTime() {
        var notes = written(("budget", 1_000), ("Ana", 5_000))
        notes.edit(to: "budget: ask\nAna", atMs: 30_000)
        #expect(notes.times == [1_000, 5_000])
        // Autocorrection replaces the word, and typing over a selected line starts from one letter.
        notes.edit(to: "budget: ask\nEva", atMs: 31_000)
        notes.edit(to: "budget: ask\nx", atMs: 32_000)
        #expect(notes.times == [1_000, 5_000])
    }

    @Test
    func emptyingALineAndWritingAgainIsANewNote() {
        var notes = written(("budget", 1_000), ("Ana", 5_000))
        for text in ["budget\nAn", "budget\nA", "budget\n"] { notes.edit(to: text, atMs: 6_000) }
        #expect(notes.times == [1_000, nil])
        type("Ana", into: &notes, atMs: 60_000)
        #expect(notes.times == [1_000, 60_000])
    }

    @Test
    func deletingALineLeavesTheOthersAlone() {
        var notes = written(("one", 1_000), ("two", 2_000), ("three", 3_000))
        notes.edit(to: "one\nthree", atMs: 9_000)
        #expect(notes.times == [1_000, 3_000])
        notes.edit(to: "", atMs: 9_000)
        #expect(notes.times == [nil])
    }

    @Test
    func undoBringsBackTheTimesWithTheWords() {
        var notes = written(("one", 1_000), ("two", 2_000), ("three", 3_000))
        let whole = notes.text
        // Several lines at once.
        notes.edit(to: "one", atMs: 9_000)
        notes.edit(to: whole, atMs: 10_000)
        #expect(notes.times == [1_000, 2_000, 3_000])
        // One letter at a time, brought back in one step.
        for text in ["one\ntwo\nthre", "one\ntwo\nthr", "one\ntwo\n"] { notes.edit(to: text, atMs: 11_000) }
        notes.edit(to: whole, atMs: 12_000)
        #expect(notes.times == [1_000, 2_000, 3_000])
        // Joined, then separated again.
        notes.edit(to: "onetwo\nthree", atMs: 13_000)
        #expect(notes.times == [1_000, 3_000])
        notes.edit(to: whole, atMs: 14_000)
        #expect(notes.times == [1_000, 2_000, 3_000])
        // Everything replaced, then Undo and Redo.
        notes.edit(to: "x", atMs: 15_000)
        notes.edit(to: whole, atMs: 16_000)
        #expect(notes.times == [1_000, 2_000, 3_000])
    }

    @Test
    func aMovedLineTakesItsTimeAlong() {
        // Cut and paste.
        var cut = written(("one", 1_000), ("two", 2_000), ("three", 3_000))
        cut.edit(to: "two\nthree", atMs: 9_000)
        cut.edit(to: "two\nthree\none", atMs: 9_500)
        #expect(cut.times == [2_000, 3_000, 1_000])
        // Dragged: the copy may arrive before the original leaves.
        var dragged = written(("one", 1_000), ("two", 2_000), ("three", 3_000))
        dragged.edit(to: "one\ntwo\nthree\none", atMs: 9_000)
        dragged.edit(to: "two\nthree\none", atMs: 9_000)
        #expect(dragged.times == [2_000, 3_000, 1_000])
        // Or both in one change.
        var swapped = written(("one", 1_000), ("two", 2_000), ("three", 3_000))
        swapped.edit(to: "three\ntwo\none", atMs: 9_000)
        #expect(swapped.times == [3_000, 2_000, 1_000])
    }

    @Test
    func splittingAndJoiningKeepTheEarlierTime() {
        var notes = written(("budget ask Ana", 1_000), ("later", 8_000))
        notes.edit(to: "budget\n ask Ana\nlater", atMs: 9_000)
        #expect(notes.times == [1_000, 1_000, 8_000])
        notes.edit(to: "budget\n ask Analater", atMs: 9_500)
        #expect(notes.times == [1_000, 1_000])
    }

    @Test
    func anEmptyLineAboveMovesNothing() {
        var notes = written(("one", 1_000), ("two", 2_000))
        notes.edit(to: "one\n\ntwo", atMs: 9_000)
        #expect(notes.times == [1_000, nil, 2_000])
        notes.edit(to: "\none\n\ntwo", atMs: 9_000)
        #expect(notes.times == [nil, 1_000, nil, 2_000])
    }

    @Test
    func pastingSeveralLinesGivesNoTimeUntilOneIsWrittenIn() {
        var notes = written(("one", 1_000))
        notes.edit(to: "one\nBudget:\nHiring:", atMs: 5_000)
        #expect(notes.times == [1_000, nil, nil])
        notes.edit(to: "one\nBudget: 40\nHiring:", atMs: 50_000)
        #expect(notes.times == [1_000, 50_000, nil])
    }

    @Test
    func pastingOrDictatingOneLineIsWritingIt() {
        var notes = written(("one", 1_000))
        notes.edit(to: "one\n", atMs: 4_000)
        notes.edit(to: "one\nhttps://example.com", atMs: 5_000)
        #expect(notes.times == [1_000, 5_000])
        // Put before a line that starts with the same letter.
        notes.edit(to: "obs\none\nhttps://example.com", atMs: 7_000)
        #expect(notes.times == [7_000, 1_000, 5_000])
    }

    @Test
    func nothingWrittenOutsideTheMeetingGetsATime() {
        var notes = MeetingNotes()
        type("before", into: &notes, atMs: nil)
        type("\nduring", into: &notes, atMs: 3_000)
        type("\nafter", into: &notes, atMs: nil)
        #expect(notes.times == [nil, 3_000, nil])
        notes.edit(to: "before\nduring it\nafter", atMs: nil)
        #expect(notes.times == [nil, 3_000, nil])
    }

    @Test
    func theTimesAlwaysMatchTheLines() {
        // Whatever the edits, there is one time for each line and none for an empty one.
        var random = SystemRandomNumberGenerator()
        var notes = MeetingNotes()
        let pieces = ["a", " ", "\n", "ação", "\r\n", "ana\nbia\n", "👩‍👩‍👧", "\n\n", "\u{2028}"]
        for step in 0..<3_000 {
            var characters = Array(notes.text)
            let lower = Int.random(in: 0...characters.count, using: &random)
            let upper = min(characters.count, lower + Int.random(in: 0...4, using: &random))
            characters.replaceSubrange(lower..<upper, with: Bool.random() ? Array(pieces.randomElement()!) : [])
            notes.edit(to: String(characters), atMs: step.isMultiple(of: 5) ? nil : Int64(step))
            let lines = MeetingNotes.lines(of: notes.text)
            #expect(lines.count == notes.times.count)
            for (line, time) in zip(lines, notes.times) {
                if line.text.allSatisfy(\.isWhitespace) { #expect(time == nil) }
                let units = Array(notes.text.utf16)[line.range]
                #expect(String(decoding: units, as: UTF16.self) == line.text)
            }
            if notes.text.count > 200 { notes = MeetingNotes() }
        }
    }
}

struct MeetingMomentsTests {
    private let note = UUID()

    private func said(_ start: Double, _ end: Double, _ text: String, _ track: MeetingTrack = .others) -> MeetingSegment {
        MeetingSegment(id: Int64(start * 10), noteID: note, track: track, startMs: Int64(start * 1_000), endMs: Int64(end * 1_000), text: text)
    }

    /// One short sentence every five seconds, one voice then the other.
    private var talk: [MeetingSegment] {
        (0..<60).map { said(Double($0) * 5, Double($0) * 5 + 4, "Sentence \($0).", $0.isMultiple(of: 2) ? .others : .you) }
    }

    @Test
    func notesWithoutTimesMakeNoMoments() {
        #expect(MeetingMoments.moments(for: MeetingNotes(text: "budget"), in: talk).isEmpty)
        #expect(MeetingMoments.moments(for: MeetingNotes(), in: talk).isEmpty)
        #expect(MeetingMoments.moments(for: MeetingNotes(text: "-", times: [0: 60_000]), in: talk).isEmpty)
    }

    @Test
    func aMomentIsWhatWasSaidAroundTheNote() throws {
        let moment = try #require(MeetingMoments.moments(for: MeetingNotes(text: "- budget", times: [0: 100_000]), in: talk).first)
        #expect(moment.notes == [.init(line: 0, text: "budget", timeMs: 100_000)])
        #expect(moment.turns.first?.startMs == 75_000)
        #expect(moment.turns.last?.startMs == 105_000)
        #expect(moment.turns.map(\.text) == (15...21).map { "Sentence \($0)." })
    }

    @Test
    func itEndsWhereTheSentenceEnds() throws {
        let segments = [
            said(0, 5, "Before."), said(80, 95, "We looked at it and"), said(95.5, 108, "the budget is forty"),
            said(108.5, 118, "thousand a month."), said(119, 125, "Next topic."),
        ]
        let moment = try #require(MeetingMoments.moments(for: MeetingNotes(text: "budget", times: [0: 100_000]), in: segments).first)
        #expect(moment.turns.map(\.text) == ["We looked at it and the budget is forty thousand a month."])
    }

    @Test
    func aLongMonologueStartsAtASentenceAndNotAtItsBeginning() throws {
        let segments = (0..<20).map { said(Double($0) * 6, Double($0) * 6 + 5.8, $0.isMultiple(of: 2) ? "First half \($0)" : "second half \($0).") }
        let moment = try #require(MeetingMoments.moments(for: MeetingNotes(text: "x", times: [0: 90_000]), in: segments).first)
        let words = moment.turns.map(\.text).joined(separator: " ")
        #expect(words.hasPrefix("First half 10"))
        #expect(words.hasSuffix("."))
    }

    @Test
    func aShortParagraphIsShownWhole() throws {
        let segments = [
            said(0, 60, "Long ago.", .you), said(68, 73, "It starts here."), said(74, 90, "It goes on."), said(91, 99, "And ends."),
        ]
        let moment = try #require(MeetingMoments.moments(for: MeetingNotes(text: "x", times: [0: 100_000]), in: segments).first)
        #expect(moment.turns.map(\.text) == ["It starts here. It goes on. And ends."])
    }

    @Test
    func notesOverTheSameWordsShareThemAndNoLineIsShownTwice() {
        let notes = MeetingNotes(text: "one\ntwo\nthree\nfour", times: [0: 100_000, 1: 104_000, 2: 130_000, 3: 250_000])
        let moments = MeetingMoments.moments(for: notes, in: talk)
        #expect(moments.map { $0.notes.map(\.text) } == [["one", "two"], ["three"], ["four"]])
        let shown = moments.flatMap(\.turns).flatMap(\.segmentIDs)
        #expect(Set(shown).count == shown.count)
        #expect(shown == shown.sorted())
    }

    @Test
    func theyFollowTheMeetingAndNotTheOrderOfTheText() {
        let notes = MeetingNotes(text: "late\nearly", times: [0: 200_000, 1: 50_000])
        #expect(MeetingMoments.moments(for: notes, in: talk).map(\.id) == [1, 0])
    }

    @Test
    func aNoteWrittenInSilenceGetsTheLastWordsBeforeIt() throws {
        let segments = [said(0, 5, "First."), said(10, 15, "Last words.")]
        let soon = try #require(MeetingMoments.moments(for: MeetingNotes(text: "x", times: [0: 55_000]), in: segments).first)
        #expect(soon.turns.map(\.text) == ["Last words."])
        let muchLater = try #require(MeetingMoments.moments(for: MeetingNotes(text: "x", times: [0: 500_000]), in: segments).first)
        #expect(muchLater.turns.isEmpty)
        #expect(muchLater.notes.map(\.text) == ["x"])
    }

    @Test
    func everyWordComesFromTheTranscript() {
        let notes = MeetingNotes(text: "a\nb\nc", times: [0: 12_000, 1: 140_000, 2: 299_000])
        let transcript = Set(talk.map(\.text))
        for turn in MeetingMoments.moments(for: notes, in: talk).flatMap(\.turns) {
            #expect(transcript.contains(turn.text))
        }
    }

    @Test
    func theExportPutsMomentsBetweenTheNotesAndTheTranscript() {
        let segments = [said(4, 9, "Forty thousand."), said(10, 12, "Fine.", .you)]
        let notes = MeetingNotes(text: "- budget", times: [0: 11_000])
        let moments = MeetingMoments.moments(for: notes, in: segments)
        let speakers = MeetingSpeakers(names: [0: "Ana"])
        #expect(MeetingTranscriptFormatter.markdownSection(for: segments, speakers: speakers, notes: notes.text, moments: moments) == """
            ## Notes

            - budget

            ## Moments

            ### 00:11 — budget

            Ana 00:04 — Forty thousand.

            You 00:10 — Fine.

            ## Transcript

            Ana 00:04 — Forty thousand.

            You 00:10 — Fine.
            """)
        #expect(MeetingTranscriptFormatter.plainText(for: moments, speakers: speakers) == """
            00:11 — budget

            Ana 00:04 — Forty thousand.

            You 00:10 — Fine.
            """)
    }
}

struct MeetingCorrectionTests {
    private let note = UUID()

    private func corrected(_ text: String, _ heard: String, _ spelling: String) -> String {
        let segment = MeetingSegment(id: 1, noteID: note, track: .you, startMs: 0, endMs: 1, text: text)
        return MeetingTranscriptChange.correcting(heard, to: spelling, in: [segment])?.after.first?.text ?? text
    }

    @Test
    func onlyWholeWordsAreReplaced() {
        #expect(corrected("Ana, banana e Ana's. (Ana)", "Ana", "Hanna") == "Hanna, banana e Hanna's. (Hanna)")
        #expect(corrected("esta está estar", "esta", "essa") == "essa está estar")
        #expect(corrected("a nata e a ata", "ata", "minuta") == "a nata e a minuta")
        #expect(corrected("use cube flow and cube  flow now", "cube flow", "Kubeflow") == "use Kubeflow and Kubeflow now")
        #expect(corrected("a.b axb", "a.b", "c") == "c axb")
        #expect(corrected("pay $1", "pay", "$2 \\1") == "$2 \\1 $1")
    }

    @Test
    func aNameLeavesTheCommonWordAlone() {
        #expect(corrected("Mark will mark it", "Mark", "Marc") == "Marc will mark it")
        #expect(corrected("Deploy it. We deploy.", "deploy", "ship") == "Ship it. We ship.")
    }

    @Test
    func aSpellingWithItsOwnCapitalsIsKeptAsTyped() {
        #expect(corrected("I phone sales. The i phone.", "i phone", "iPhone") == "iPhone sales. The iPhone.")
        #expect(corrected("Mac OS ships.", "mac os", "macOS") == "macOS ships.")
        #expect(corrected("Cloud Code, cloud code.", "cloud code", "Claude Code") == "Claude Code, Claude Code.")
        #expect(corrected("Marina called.", "Marina", "maria") == "Maria called.")
        // The capital itself is what is being corrected.
        #expect(corrected("Npm install.", "Npm", "npm") == "npm install.")
    }

    @Test
    func aSelectionGrowsToWholeWords() {
        let text = "Olá, Mariana!"
        let part = (text as NSString).range(of: "ria")
        #expect((text as NSString).substring(with: MeetingWord.wholeWords(around: part, in: text)) == "Mariana")
    }
}

struct MeetingNoteTimesPersistenceTests {
    private struct Fixture {
        let root = FileManager.default.temporaryDirectory.appending(path: "RascMoments-\(UUID().uuidString)", directoryHint: .isDirectory)
        var databaseURL: URL { root.appending(path: "test.sqlite") }
        init() throws { try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true) }
        func remove() { try? FileManager.default.removeItem(at: root) }
    }

    @Test
    func meetingsMadeByTheVersionBeforeKeepEverything() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let id = UUID()
        let start = Date(timeIntervalSince1970: 1_750_000_000)
        do {
            let queue = try DatabaseQueue(path: fixture.databaseURL.path)
            try AppDatabase.migrator.migrate(queue, upTo: "v14_meeting_notes_and_speakers")
            try await queue.write { db in
                try db.execute(
                    sql: "INSERT INTO notes (id, content, created_at, updated_at, origin) VALUES (?, 'Weekly', ?, ?, 'meeting')",
                    arguments: [id, start, start]
                )
                try db.execute(
                    sql: "INSERT INTO meetings (note_id, started_at, ended_at, notes, call_app) VALUES (?, ?, ?, ?, 'Zoom')",
                    arguments: [id, start, start.addingTimeInterval(60), "budget\n\nask Ana"]
                )
                try db.execute(sql: """
                    INSERT INTO meeting_segments (note_id, track, start_ms, end_ms, text, speaker)
                    VALUES (?, 'others', 0, 900, 'Good morning', 1), (?, 'you', 1000, 1900, 'Hello', NULL)
                    """, arguments: [id, id])
                try db.execute(sql: "INSERT INTO meeting_speakers (note_id, speaker, name) VALUES (?, 1, 'Ana')", arguments: [id])
            }
            try queue.close()
        }

        let repository = try NoteRepository(databaseURL: fixture.databaseURL)
        defer { try? repository.closeForTesting() }
        #expect(try await repository.fetch(id: id)?.content == "Weekly")
        let meeting = try #require(try await repository.fetchMeeting(noteID: id))
        #expect(meeting == MeetingRecord(
            noteID: id, startedAt: start, endedAt: start.addingTimeInterval(60), notes: "budget\n\nask Ana", callApp: "Zoom"
        ))
        #expect(try await repository.fetchMeetingSegments(noteID: id).map(\.text) == ["Good morning", "Hello"])
        #expect(try await repository.fetchMeetingSpeakers(noteID: id).names == [1: "Ana"])
        let notes = try #require(try await repository.fetchMeetingNotes(noteID: id))
        #expect(notes == MeetingNotes(text: "budget\n\nask Ana"))
        let export = try #require(try await repository.exportSnapshot(for: .selected([id])).first)
        #expect(export.meetingMoments.isEmpty)
        #expect(try await repository.search("budget", limit: 10).map(\.id) == [id])
    }

    @Test
    func timesAreSavedWithTheTextAndSurviveTextSavedWithoutThem() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let repository = try NoteRepository(databaseURL: fixture.databaseURL)
        defer { try? repository.closeForTesting() }
        let (note, _) = try await repository.createMeetingNote()
        try await repository.appendMeetingSegment(noteID: note.id, track: .others, startMs: 1_000, endMs: 2_000, text: "Forty.")
        var notes = MeetingNotes()
        notes.edit(to: "budget", atMs: 1_500)
        #expect(try await repository.setMeetingNotes(notes, noteID: note.id))
        #expect(try await repository.fetchMeetingNotes(noteID: note.id) == notes)
        #expect(try await repository.exportSnapshot(for: .selected([note.id])).first?.meetingMoments.first?.turns.map(\.text) == ["Forty."])

        #expect(try await repository.setMeetingNotes("agenda\nbudget", noteID: note.id))
        #expect(try await repository.fetchMeetingNotes(noteID: note.id)?.times == [nil, 1_500])
        // Discard and Undo.
        let receipt = try #require(try await repository.delete(id: note.id))
        _ = try await repository.restoreDiscard(receipt)
        #expect(try await repository.fetchMeetingNotes(noteID: note.id)?.times == [nil, 1_500])
    }

    @Test
    func aCorrectionIsOneWriteThatUndoRestoresExactly() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let repository = try NoteRepository(databaseURL: fixture.databaseURL)
        defer { try? repository.closeForTesting() }
        let (note, _) = try await repository.createMeetingNote()
        for index in 0..<40 {
            try await repository.appendMeetingSegment(
                noteID: note.id, track: index.isMultiple(of: 2) ? .you : .others,
                startMs: Int64(index) * 1_000, endMs: Int64(index) * 1_000 + 900, text: "Ask Cooper  about item \(index)."
            )
        }
        let original = try await repository.fetchMeetingSegments(noteID: note.id)
        #expect(MeetingWord("Cooper")?.count(in: original.map(\.text)) == 40)

        let change = try #require(MeetingTranscriptChange.correcting("Cooper", to: " Kuper ", in: original))
        #expect(change.before.count == 40)
        #expect(try await repository.applyMeetingChange(change))
        #expect(try await repository.search("Kuper", limit: 10).map(\.id) == [note.id])
        #expect(try await repository.search("Cooper", limit: 10).isEmpty)
        // Made for words that are no longer there: nothing is written.
        #expect(try await repository.applyMeetingChange(change) == false)

        #expect(try await repository.applyMeetingChange(change.reversed))
        #expect(try await repository.fetchMeetingSegments(noteID: note.id) == original)
        #expect(try await repository.search("Cooper", limit: 10).map(\.id) == [note.id])
    }

    @Test
    func aRemovedLineIsGoneAndUndoPutsItBackInItsPlace() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let repository = try NoteRepository(databaseURL: fixture.databaseURL)
        defer { try? repository.closeForTesting() }
        let (note, _) = try await repository.createMeetingNote()
        for (index, text) in ["Hello.", "My door code is private.", "Bye."].enumerated() {
            try await repository.appendMeetingSegment(
                noteID: note.id, track: .others, startMs: Int64(index) * 1_000, endMs: Int64(index) * 1_000 + 900, text: text
            )
        }
        let original = try await repository.fetchMeetingSegments(noteID: note.id)
        let change = try #require(MeetingTranscriptChange.removing([original[1].id!], from: original))
        #expect(try await repository.applyMeetingChange(change))
        #expect(try await repository.fetchMeetingSegments(noteID: note.id).map(\.text) == ["Hello.", "Bye."])
        #expect(try await repository.search("private", limit: 10).isEmpty)
        #expect(try await repository.applyMeetingChange(change.reversed))
        #expect(try await repository.fetchMeetingSegments(noteID: note.id) == original)
        #expect(try await repository.search("private", limit: 10).map(\.id) == [note.id])
    }

    @Test
    func aChangeThatFindsOneLineDifferentWritesNothing() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let repository = try NoteRepository(databaseURL: fixture.databaseURL)
        defer { try? repository.closeForTesting() }
        let (note, _) = try await repository.createMeetingNote()
        for index in 0..<2 {
            try await repository.appendMeetingSegment(noteID: note.id, track: .you, startMs: Int64(index), endMs: 9, text: "Cooper \(index)")
        }
        let segments = try await repository.fetchMeetingSegments(noteID: note.id)
        let change = try #require(MeetingTranscriptChange.correcting("Cooper", to: "Kuper", in: segments))
        _ = try await repository.reviseMeetingSegment(id: segments[1].id!, noteID: note.id, text: "Something else")
        #expect(try await repository.applyMeetingChange(change) == false)
        #expect(try await repository.fetchMeetingSegments(noteID: note.id).map(\.text) == ["Cooper 0", "Something else"])
    }
}
