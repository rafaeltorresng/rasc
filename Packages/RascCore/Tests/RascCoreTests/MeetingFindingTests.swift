import Foundation
import Testing
@testable import RascCore

/// Finding a meeting afterwards: by what was said, written and named in it, on the day it was held.
struct MeetingFindingTests {
    private struct Fixture {
        let root = FileManager.default.temporaryDirectory.appending(path: "RascFinding-\(UUID().uuidString)", directoryHint: .isDirectory)
        let repository: NoteRepository

        init() throws {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            repository = try NoteRepository(databaseURL: root.appending(path: "test.sqlite"))
        }

        func remove() {
            try? repository.closeForTesting()
            try? FileManager.default.removeItem(at: root)
        }

        func meeting(_ name: String = "", daysAgo: Double = 0, says lines: String...) async throws -> UUID {
            let (note, _) = try await repository.createMeetingNote(
                startedAt: Date().addingTimeInterval(-daysAgo * 86_400), initialText: name, callApp: "Chrome"
            )
            for (index, line) in lines.enumerated() {
                try await repository.appendMeetingSegment(
                    noteID: note.id, track: index.isMultiple(of: 2) ? .others : .you,
                    startMs: Int64(index) * 4_000, endMs: Int64(index) * 4_000 + 3_000, text: line
                )
            }
            return note.id
        }

        func found(_ query: String, limit: Int = 10, scope: NoteBrowseScope = .all) async throws -> [UUID] {
            try await repository.search(query, limit: limit, scope: scope).map(\.id)
        }
    }

    @Test
    func everyWordMayStandInAnotherPlaceOfTheSameMeeting() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let id = try await fixture.meeting("Acme weekly", says: "Vamos falar do orçamento.", "Fica para sexta.")
        _ = try await fixture.meeting("Other", says: "Sexta é feriado.")
        try await fixture.repository.setMeetingNotes("ask about invoices", noteID: id)
        try await fixture.repository.nameMeetingSpeaker(MeetingSpeakers.everyoneElse, as: "José Lima", noteID: id)

        for query in ["orcamento sexta", "acme sexta", "invoices orçamento", "jose fica", "lima acme invoices sexta", "sexta — orçamento", "JOSÉ"] {
            #expect(try await fixture.found(query) == [id], "\(query)")
            #expect(try await fixture.found(query, scope: .meetings) == [id], "\(query)")
            #expect(try await fixture.found(query, scope: .thoughts).isEmpty, "\(query)")
        }
        #expect(try await fixture.found("j", scope: .meetings) == [id])
        for query in ["orçamento zebra", "ose", "acme feriado"] {
            #expect(try await fixture.found(query).isEmpty, "\(query)")
        }

        let receipt = try #require(try await fixture.repository.delete(id: id))
        #expect(try await fixture.found("orcamento sexta").isEmpty)
        #expect(try await fixture.found("jose").isEmpty)
        _ = try await fixture.repository.restoreDiscard(receipt)
        #expect(try await fixture.found("orcamento sexta") == [id])
    }

    @Test
    func wordsSaidTogetherComeBeforeWordsSaidApart() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let apartOld = try await fixture.meeting(daysAgo: 9, says: "The contract is ready.", "Pricing is not.")
        let together = try await fixture.meeting(daysAgo: 8, says: "The contract has the pricing.")
        let apartNew = try await fixture.meeting(daysAgo: 1, says: "Pricing first.", "Then the contract.")
        let thought = try await fixture.repository.createScratch(content: "contract pricing").id
        _ = try await fixture.repository.createScratch(content: "only the contract")

        let found = try await fixture.found("contract pricing")
        #expect(Set(found.prefix(2)) == [together, thought])
        #expect(Array(found.dropFirst(2)) == [apartNew, apartOld])
        #expect(try await fixture.found("contract pricing", limit: 3).count == 3)

        let snippets = try await fixture.repository.searchMeetingSnippets(for: [apartOld, together], matching: "pricing contract")
        #expect(snippets[apartOld] == "Others 00:00 — The contract is ready.")
        #expect(snippets[together] == "Others 00:00 — The contract has the pricing.")
        // The longest word is only in the name, so the line shown is one with another.
        try await fixture.repository.update(id: apartOld, content: "Quarterly")
        #expect(try await fixture.repository.searchMeetingSnippets(for: [apartOld], matching: "quarterly pricing")[apartOld]
            == "You 00:04 — Pricing is not.")
    }

    @Test
    func aPastedPassageIsStillAnOrdinarySearch() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let words = (0..<400).map { "word\($0)" }
        let thought = try await fixture.repository.createScratch(content: words.joined(separator: " ")).id
        _ = try await fixture.meeting(says: "word1", "word2")
        #expect(try await fixture.found(words.joined(separator: " ")) == [thought])
        #expect(try await fixture.found(words.joined(separator: " "), scope: .meetings).isEmpty)
    }

    @Test
    func editingAMeetingLeavesItOnTheDayItWasHeld() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let old = try await fixture.meeting(daysAgo: 9, says: "Alpha.")
        let recent = try await fixture.meeting(daysAgo: 2, says: "Alpha.")
        let thought = try await fixture.repository.createScratch(content: "Alpha").id
        try await fixture.repository.update(id: old, content: "Named today")
        _ = try await fixture.repository.keep(id: old)

        #expect(try await fixture.repository.fetchAllNonDeleted(scope: .meetings).map(\.id) == [recent, old])
        #expect(try await fixture.repository.recent(limit: 1, scope: .meetings).map(\.id) == [recent])
        #expect(try await fixture.repository.fetchAllNonDeleted().map(\.id) == [thought, recent, old])
        #expect(try await fixture.found("a") == [thought, recent, old])
        #expect(try await fixture.found("a", limit: 2) == [thought, recent])
        let note = try #require(try await fixture.repository.fetch(id: old))
        #expect(note.listDate == note.createdAt)
        #expect(note.updatedAt > note.createdAt)
    }

    @Test
    func aMeetingWithOnlyNotesCanBeKept() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let id = try await fixture.meeting()
        try await fixture.repository.setMeetingNotes(" \n", noteID: id)
        #expect(try await fixture.repository.fetchMeetingRowInfo(noteIDs: [id])[id]?.hasNotes == false)
        await #expect(throws: NoteRepository.PersistenceError.emptyContent) { try await fixture.repository.keep(id: id) }

        try await fixture.repository.setMeetingNotes("Ask about the contract", noteID: id)
        #expect(try await fixture.repository.fetchMeetingRowInfo(noteIDs: [id])[id]?.hasNotes == true)
        #expect(try await fixture.repository.keep(id: id).isKept)
    }

    @Test
    func aRunningMeetingCanBeExportedWhileItGainsLines() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let id = try await fixture.meeting("Weekly", says: "First.")
        let running = try #require(try await fixture.repository.exportSnapshot(for: .selected([id])).first)
        try await fixture.repository.appendMeetingSegment(noteID: id, track: .you, startMs: 9_000, endMs: 9_900, text: "Second.")
        #expect(try await fixture.repository.documentForExport(running).text == "Weekly")
        #expect(running.meetingSegments.map(\.text) == ["First."])

        // Renamed meanwhile, or no longer running, it is not the one that was chosen.
        try await fixture.repository.update(id: id, content: "Monthly")
        await #expect(throws: NoteExportError.thoughtChanged) { try await fixture.repository.documentForExport(running) }
        _ = try await fixture.repository.finalizeMeeting(noteID: id, endedAt: Date())
        let ended = try #require(try await fixture.repository.exportSnapshot(for: .selected([id])).first)
        try await fixture.repository.setMeetingNotes("late", noteID: id)
        await #expect(throws: NoteExportError.thoughtChanged) { try await fixture.repository.documentForExport(ended) }
    }
}
