import Foundation
import GRDB
import Testing
@testable import Rasc
@testable import RascCore

/// Ways a thought could be lost, or seem lost, without anyone asking for it.
@MainActor
struct NoteSafetyTests {
    @Test(arguments: [50, 51, 60], [false, true])
    func aDiscardOfAnySizeCanBeUndone(count: Int, throughMenu: Bool) async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        for index in 0..<count { _ = try await fixture.repository.createScratch(content: "thought \(index)") }
        let home = HomeSession(repository: fixture.repository)
        await home.reloadImmediately()
        home.selectAllVisible()
        let undoManager = UndoManager()
        #expect(try await home.discardSelected(undoManager: undoManager).count == count)

        if throughMenu {
            #expect(undoManager.canUndo)
            undoManager.undo()
        } else {
            await home.undoDiscardBatch()
        }
        let deadline = ContinuousClock.now.advanced(by: .seconds(30))
        while try await fixture.repository.fetchAllNonDeleted().count < count, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(try await fixture.repository.fetchAllNonDeleted().count == count)
        #expect(home.actionErrorMessage == nil)
    }

    /// Opened at login and restarted, without the Scratchpad in between.
    @Test func quittingWithoutOpeningTheScratchpadKeepsTheCurrentThought() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let first = fixture.session()
        first.text = "current thought"
        try await first.flush()

        try await fixture.session().flushForTermination()

        let relaunched = fixture.session()
        try await relaunched.restore()
        #expect(relaunched.text == "current thought")
    }

    /// Retry after a failed save tries the save again: it must not read the old text back.
    @Test func retryNeverReplacesTextThatCouldNotBeSaved() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let session = fixture.session()
        session.text = "old"
        try await session.flush()
        let database = try await fixture.rejectingUpdates()
        defer { try? database.close() }

        // The notes could not be read a moment ago, and the text typed since could not be saved either.
        session.markLoadFailed()
        session.text = "old and an hour of writing"
        await #expect(throws: (any Error).self) { try await session.flush() }
        #expect(session.saveErrorMessage != nil)
        await session.retrySave()
        #expect(session.text == "old and an hour of writing")

        try await database.write { try $0.execute(sql: "DROP TRIGGER full_disk") }
        await session.retrySave()
        #expect(session.saveErrorMessage == nil)
        #expect(try await fixture.repository.fetchAllNonDeleted().map(\.content).contains("old and an hour of writing"))
    }

    @Test func typingWhileANewScratchStartsMakesNoSecondCopy() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let session = fixture.session()
        session.text = "first"
        let gate = NoteRepositoryTestGate()
        await fixture.repository.installTestGate(gate)
        let starting = Task { try await session.startNewScratch() }
        await gate.waitForFirstEntry()
        session.text = "first!"
        session.scheduleAutosave()
        gate.release()
        try await starting.value
        // Longer than the pause before an autosave.
        try await Task.sleep(for: .milliseconds(500))
        #expect(session.text.isEmpty)
        #expect(try await fixture.repository.fetchAllNonDeleted().map(\.content) == ["first!"])
    }

    @Test func refineGoesBackToTheTextWhenItCannotBeSaved() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let session = fixture.session()
        session.text = "old"
        try await session.flush()
        let database = try await fixture.rejectingUpdates()
        defer { try? database.close() }
        session.text = "old and new words to refine"
        session.startRefinement()
        let deadline = ContinuousClock.now.advanced(by: .seconds(30))
        while session.saveErrorMessage == nil, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        #expect(session.saveErrorMessage != nil)
        #expect(session.surface == .editor)
        #expect(session.text == "old and new words to refine")
    }

    @MainActor
    private struct Fixture {
        let url = FileManager.default.temporaryDirectory.appending(path: "NoteSafety-\(UUID()).sqlite")
        let suite = "NoteSafety.\(UUID())"
        let repository: NoteRepository
        let defaults: UserDefaults

        init() throws {
            repository = try NoteRepository(databaseURL: url)
            defaults = UserDefaults(suiteName: suite)!
        }

        func session() -> ScratchpadSession { ScratchpadSession(repository: repository, userDefaults: defaults) }

        /// Every later save fails, as on a full disk, until the trigger is dropped.
        func rejectingUpdates() async throws -> DatabaseQueue {
            let database = try DatabaseQueue(path: url.path)
            try await database.write {
                try $0.execute(sql: "CREATE TRIGGER full_disk BEFORE UPDATE ON notes BEGIN SELECT RAISE(ABORT, 'full'); END")
            }
            return database
        }

        func remove() {
            defaults.removePersistentDomain(forName: suite)
            try? repository.closeForTesting()
            for suffix in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: url.path + suffix) }
        }
    }
}
