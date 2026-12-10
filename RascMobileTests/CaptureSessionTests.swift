import Foundation
import RascCore
import Testing
@testable import RascMobile

@MainActor
@Suite(.serialized)
struct CaptureSessionTests {
    @Test func launchOpensABlankScratch() async throws {
        let store = try TemporaryNotes()
        defer { store.cleanup() }
        _ = try await store.repository.createScratch(content: "already saved")

        let session = store.session()

        #expect(session.text == "")
        #expect(session.noteID == nil)
        #expect(session.editorFocusToken == 1)
        #expect(try await store.repository.fetchAllNonDeleted().count == 1)
    }

    @Test func autosavePersistsTextInTheSameNote() async throws {
        let store = try TemporaryNotes()
        defer { store.cleanup() }
        let session = store.session()

        session.replaceText("   \n")
        try await session.flush()
        #expect(try await store.repository.fetchAllNonDeleted().isEmpty)
        #expect(session.noteID == nil)

        session.replaceText("buy oat milk")
        let saved = try await store.waitUntil {
            let notes = try await store.repository.fetchAllNonDeleted()
            return notes.contains { $0.content == "buy oat milk" }
        }
        #expect(saved)
        let noteID = try #require(session.noteID)

        session.replaceText("buy oat milk tomorrow")
        try await session.flush()
        #expect(session.noteID == noteID)
        #expect(try await store.repository.fetch(id: noteID)?.content == "buy oat milk tomorrow")
        #expect(try await store.repository.fetchAllNonDeleted().count == 1)
    }

    @Test func keepUsesRepositoryAndClearsTheScratch() async throws {
        let store = try TemporaryNotes()
        defer { store.cleanup() }
        let session = store.session()
        session.replaceText("worth keeping")

        try await session.keep()

        #expect(session.text == "")
        #expect(session.noteID == nil)
        #expect(session.editorFocusToken > 1)
        let notes = try await store.repository.fetchAllNonDeleted(scope: .thoughts)
        #expect(notes.count == 1)
        #expect(notes[0].content == "worth keeping")
        #expect(notes[0].isKept)
        #expect(notes[0].keptAt != nil)
    }

    @Test func discardUndoRestoresTextWithoutLosingANewScratch() async throws {
        let store = try TemporaryNotes()
        defer { store.cleanup() }
        let session = store.session()
        session.replaceText("not yet flushed")

        let receipt = try #require(try await session.discard())
        #expect(session.text == "")
        #expect(try await store.repository.fetch(id: receipt.noteID) == nil)

        await session.undoDiscard()
        let restored = try #require(try await store.repository.fetch(id: receipt.noteID))
        #expect(restored.content == "not yet flushed")
        #expect(restored.deletedAt == nil)
        #expect(session.text == "not yet flushed")
        #expect(session.noteID == receipt.noteID)

        let createdAt = restored.createdAt
        try await session.keep()
        let keptAt = try #require(try await store.repository.fetch(id: receipt.noteID)?.keptAt)
        try await session.open(id: receipt.noteID)
        _ = try await session.discard()
        #expect(try await store.repository.fetch(id: receipt.noteID) == nil)
        await session.undoDiscard()
        let keptAgain = try #require(try await store.repository.fetch(id: receipt.noteID))
        #expect(keptAgain.content == "not yet flushed")
        #expect(keptAgain.createdAt == createdAt)
        #expect(keptAgain.keptAt == keptAt)

        _ = try await session.discard()
        session.replaceText("newer scratch")
        try await session.flush()
        let newerID = try #require(session.noteID)
        #expect(newerID != receipt.noteID)
        await session.undoDiscard()
        #expect(session.text == "newer scratch")
        #expect(session.noteID == newerID)
        let broughtBack = try #require(try await store.repository.fetch(id: receipt.noteID))
        #expect(broughtBack.content == "not yet flushed")
        #expect(broughtBack.isKept)
        #expect(try await store.repository.fetch(id: newerID)?.content == "newer scratch")
    }

    @Test func staleUndoDoesNotRestoreAnOlderDiscard() async throws {
        let store = try TemporaryNotes()
        defer { store.cleanup() }
        let session = store.session()
        session.replaceText("first draft")
        try await session.flush()
        let first = try #require(try await session.discard())

        await session.undoDiscard(first)
        #expect(session.text == "first draft")
        let second = try #require(try await session.discard())

        await session.undoDiscard(first)
        #expect(session.actionError == "Couldn't restore this thought.")
        #expect(try await store.repository.fetch(id: first.noteID) == nil)
        #expect(session.text == "")

        await session.undoDiscard(second)
        #expect(try await store.repository.fetch(id: second.noteID)?.content == "first draft")
        #expect(session.text == "first draft")
    }

    @Test func searchUsesTheSameRepositoryAndSkipsDiscards() async throws {
        let store = try TemporaryNotes()
        defer { store.cleanup() }
        let session = store.session()

        _ = try await store.repository.createScratch(content: "unrelated rain")
        session.replaceText("copper kettle on the stove")
        try await session.keep()
        session.replaceText("hidden token")
        _ = try await session.discard()

        let found = try await session.search("kettle")
        #expect(found.map(\.content) == ["copper kettle on the stove"])

        let missed = try await session.search("hidden")
        #expect(missed.isEmpty)

        let recent = try await session.search(" ")
        #expect(recent.map(\.content).sorted() == ["copper kettle on the stove", "unrelated rain"])
    }

    @Test func keptStatusStaysVisibleWhileAnOlderDiscardCanBeUndone() async throws {
        let store = try TemporaryNotes()
        defer { store.cleanup() }
        let session = store.session()
        session.replaceText("first")
        let receipt = try #require(try await session.discard())

        session.replaceText("second")
        try await session.keep()

        #expect(session.statusText == "Kept")
        #expect(session.canUndoDiscard)
        #expect(try await store.repository.fetch(id: receipt.noteID) == nil)
    }

    @Test func bannerUndoRemovesTheSystemActionAfterRestore() async throws {
        let store = try TemporaryNotes()
        defer { store.cleanup() }
        let session = store.session()
        let manager = UndoManager()
        session.replaceText("bring me back")

        await session.discardForUndo(using: manager)

        #expect(manager.canUndo)
        #expect(session.canUndoDiscard)
        await session.undoFromBanner(using: manager)
        #expect(session.statusText == "Restored")
        #expect(session.text == "bring me back")
        #expect(!session.canUndoDiscard)
        #expect(!manager.canUndo)
    }

    @Test func openingAMissingThoughtSurfacesAnError() async throws {
        let store = try TemporaryNotes()
        defer { store.cleanup() }
        let session = store.session()

        let opened = try await session.open(id: UUID())

        #expect(!opened)
        #expect(session.actionError == "Couldn't open this thought.")
    }

    @Test func openingAfterTheDatabaseClosesSurfacesAnError() async throws {
        let store = try TemporaryNotes()
        defer { store.cleanup() }
        let session = store.session()
        session.replaceText("still here")
        try await session.flush()
        let id = try #require(session.noteID)
        try store.repository.closeForTesting()

        await #expect(throws: (any Error).self) {
            try await session.open(id: id)
        }
        #expect(session.actionError == "Couldn't open this thought.")
    }

    @Test func searchIncludesTextTypedInsideTheAutosaveWindow() async throws {
        let store = try TemporaryNotes()
        defer { store.cleanup() }
        let session = store.session()
        session.replaceText("fresh kettle")

        let found = try await session.search("kettle")

        #expect(found.map(\.content) == ["fresh kettle"])
        #expect(session.noteID != nil)
    }

    @Test func markdownExportSavesOneThought() async throws {
        let store = try TemporaryNotes()
        defer { store.cleanup() }
        let session = store.session()
        session.replaceText("line one\nline two")

        let destination = store.directory.appending(path: "out.md")
        try await session.exportMarkdown(to: destination)

        let saved = try String(contentsOf: destination, encoding: .utf8)
        #expect(saved == "line one\nline two")
        #expect(session.exportFilename == "line one")
        let notes = try await store.repository.fetchAllNonDeleted()
        #expect(notes.count == 1)
        #expect(notes[0].content == "line one\nline two")
    }
}

@MainActor
private final class TemporaryNotes {
    let directory: URL
    let repository: NoteRepository

    init() throws {
        directory = FileManager.default.temporaryDirectory
            .appending(path: "RascMobileTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let databaseURL = directory.appending(path: "notes.sqlite")
        let home = URL(fileURLWithPath: NSHomeDirectory()).standardizedFileURL.path
        precondition(
            !databaseURL.standardizedFileURL.path.hasPrefix(home + "/Library/Application Support/Rasc"),
            "Refusing to open personal Rasc storage"
        )
        repository = try NoteRepository(databaseURL: databaseURL)
    }

    func session() -> CaptureSession {
        let session = CaptureSession(repository: repository)
        session.launch()
        return session
    }

    func waitUntil(
        timeout: Duration = .seconds(3),
        _ condition: () async throws -> Bool
    ) async throws -> Bool {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: timeout)
        while clock.now < deadline {
            if try await condition() { return true }
            try await Task.sleep(for: .milliseconds(40))
        }
        return try await condition()
    }

    func cleanup() {
        #if DEBUG
        try? repository.closeForTesting()
        #endif
        try? FileManager.default.removeItem(at: directory)
    }
}
