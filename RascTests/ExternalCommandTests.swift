import Foundation
import Testing
@testable import Rasc
@testable import RascCore

struct RascURLTests {
    @Test
    func newWithoutTextOpensABlankThought() {
        #expect(RascURL.command(from: "rasc://new") == .newThought(text: nil))
        #expect(RascURL.command(from: "rasc://new/") == .newThought(text: nil))
        #expect(RascURL.command(from: "RASC://NEW") == .newThought(text: nil))
    }

    @Test
    func newWithTextDecodesAndValidatesText() {
        #expect(RascURL.command(from: "rasc://new?text=call%20Ana%20at%203pm%0Aabout%20v2.1") == .newThought(text: "call Ana at 3pm\nabout v2.1"))
        #expect(RascURL.command(from: "rasc://new?text=%20%20") == .newThought(text: nil))
        #expect(RascURL.command(from: "rasc://new?text=first&text=second") == .newThought(text: "first"))
        #expect(RascURL.command(from: "rasc://new?unknown=1&text=kept") == .newThought(text: "kept"))
    }

    @Test
    func openAndSearchActions() {
        #expect(RascURL.command(from: "rasc://open") == .openScratchpad)
        #expect(RascURL.command(from: "rasc://search?q=retry%20queue") == .search(query: "retry queue"))
        #expect(RascURL.command(from: "rasc://search") == .search(query: ""))
        #expect(RascURL.command(from: "rasc://search?q=a%0Ab") == .search(query: "a b"))
    }

    @Test
    func unknownOrUnsafeURLsAreIgnored() {
        for string in [
            "rasc://keep", "rasc://delete?id=1", "rasc://discard", "rasc://", "rasc:new",
            "rasc://new/extra?text=x", "rasc://user:pw@new?text=x", "rasc://new:8080?text=x",
            "rasc://new?text=x#frag", "https://new?text=x", "file:///tmp/x", "rasc://voice",
        ] {
            #expect(RascURL.command(from: string) == nil, "\(string)")
        }
    }

    @Test
    func overlongInputIsIgnored() {
        let longText = String(repeating: "a", count: ExternalThoughtText.maxCharacters + 1)
        #expect(RascURL.command(from: "rasc://new?text=\(longText)") == nil)
        let longQuery = String(repeating: "q", count: ExternalSearchQuery.maxCharacters + 1)
        #expect(RascURL.command(from: "rasc://search?q=\(longQuery)") == nil)
        let maxText = String(repeating: "a", count: ExternalThoughtText.maxCharacters)
        #expect(RascURL.command(from: "rasc://new?text=\(maxText)") == .newThought(text: maxText))
    }
}

struct ExternalThoughtTextTests {
    @Test
    func normalizesLineEndingsAndDropsControlCharacters() throws {
        #expect(try ExternalThoughtText.validated("\n  a\r\nb\rc\u{0}\u{7}\td  \n") == "a\nb\nc\td")
    }

    @Test
    func preservesContentVerbatim() throws {
        let text = "Ação: ship v2.3.1 on 2026-12-09 — maybe? 🐟 `RASC-42`"
        #expect(try ExternalThoughtText.validated(text) == text)
    }

    @Test
    func emptyAndOverlongInput() {
        #expect((try? ExternalThoughtText.validated(" \n\t\u{0} ")) == .some(nil))
        #expect(throws: ExternalCommandError.textTooLong) {
            try ExternalThoughtText.validated(String(repeating: "é", count: ExternalThoughtText.maxCharacters + 1))
        }
        #expect(throws: ExternalCommandError.queryTooLong) {
            try ExternalSearchQuery.validated(String(repeating: "q", count: ExternalSearchQuery.maxCharacters + 1))
        }
    }
}

@Suite(.serialized)
struct ExternalThoughtCaptureTests {
    private func makeRepository() throws -> (NoteRepository, URL) {
        let url = FileManager.default.temporaryDirectory
            .appending(path: "RascExternal-\(UUID().uuidString)")
            .appendingPathExtension("sqlite")
        return (try NoteRepository(databaseURL: url), url)
    }

    @Test
    func createsAnUnfinishedScratchThought() async throws {
        let (repository, url) = try makeRepository()
        defer { try? FileManager.default.removeItem(at: url) }

        let note = try await ExternalThoughtCapture.createThought(from: "  selected text\r\nline two \n", in: repository)

        let stored = try #require(try await repository.fetch(id: note.id))
        #expect(stored.content == "selected text\nline two")
        #expect(stored.origin == .scratch)
        #expect(stored.keptAt == nil)
        #expect(stored.deletedAt == nil)
        #expect(try await repository.search("selected", limit: 5).map(\.id) == [note.id])
    }

    @Test
    func leavesExistingThoughtsUntouched() async throws {
        let (repository, url) = try makeRepository()
        defer { try? FileManager.default.removeItem(at: url) }
        let created = try await repository.createScratch(content: "existing thought")
        let existing = try #require(try await repository.fetch(id: created.id))

        _ = try await ExternalThoughtCapture.createThought(from: "new external thought", in: repository)

        let unchanged = try #require(try await repository.fetch(id: existing.id))
        #expect(unchanged.content == "existing thought")
        #expect(unchanged.updatedAt == existing.updatedAt)
        #expect(try await repository.fetchAllNonDeleted().count == 2)
    }

    @Test
    func rejectsEmptyAndOverlongTextWithoutSaving() async throws {
        let (repository, url) = try makeRepository()
        defer { try? FileManager.default.removeItem(at: url) }

        await #expect(throws: ExternalCommandError.emptyText) {
            _ = try await ExternalThoughtCapture.createThought(from: "  \n", in: repository)
        }
        await #expect(throws: ExternalCommandError.textTooLong) {
            _ = try await ExternalThoughtCapture.createThought(
                from: String(repeating: "x", count: ExternalThoughtText.maxCharacters + 1),
                in: repository
            )
        }
        #expect(try await repository.fetchAllNonDeleted().isEmpty)
    }
}

@MainActor
struct ExternalSearchSessionTests {
    @Test
    func openSearchWithQueryShowsMatchingThoughts() async throws {
        let url = FileManager.default.temporaryDirectory
            .appending(path: "RascExternalSearch-\(UUID().uuidString)")
            .appendingPathExtension("sqlite")
        let suite = "RascExternalSearch.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: url)
        }
        let repository = try NoteRepository(databaseURL: url)
        let match = try await repository.createScratch(content: "queue retry")
        _ = try await repository.createScratch(content: "window focus")
        let session = ScratchpadSession(repository: repository, userDefaults: defaults)

        try await session.openSearch(query: "queue")

        #expect(session.surface == .search)
        #expect(session.searchQuery == "queue")
        #expect(session.searchResults.map(\.id) == [match.id])
    }
}
