import AppKit
import Foundation
import Testing
@testable import Rasc
@testable import RascCore

@Suite(.serialized) @MainActor
struct HomeKeyboardTests {
    @Test func actionsNeedSomethingToActOn() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let session = fixture.session()
        await session.reloadImmediately()
        #expect(NoteMenuActions.home(session) == .none)
        session.request(.discard)
        #expect(session.actionRequest == nil)

        let draft = try await fixture.repository.createScratch(content: "Rascunho")
        let kept = try await fixture.repository.createScratch(content: "Guardado")
        _ = try await fixture.repository.keep(id: kept.id)
        await session.reloadImmediately()

        session.selectNote(draft.id)
        #expect(NoteMenuActions.home(session) == NoteMenuActions(keep: true, copy: true, share: false, discard: true))
        session.selectNote(kept.id)
        #expect(NoteMenuActions.home(session) == NoteMenuActions(keep: false, copy: true, share: false, discard: true))

        // The bar above a multiple selection has no Keep either.
        session.selectAllVisible()
        #expect(!session.canPerform(.keep))
        #expect(session.canPerform(.discard))
    }

    @Test func askingTwiceForTheSameActionRunsItTwice() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        _ = try await fixture.repository.createScratch(content: "Uma ideia")
        let session = fixture.session()
        await session.reloadImmediately()
        session.request(.copy)
        let first = session.actionRequest
        session.request(.copy)
        #expect(first?.action == .copy)
        #expect(session.actionRequest != first)
    }

    @Test func discardingMovesToTheNextThoughtAndUndoComesBack() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        for index in 1...4 { _ = try await fixture.repository.createScratch(content: "Ideia \(index)") }
        let session = fixture.session()
        await session.reloadImmediately()
        let order = session.displayedNotes.map(\.id)
        try #require(order.count == 4)

        let undo = UndoManager()
        session.selectNote(order[1])
        try await session.discardNote(id: order[1], undoManager: undo)
        #expect(session.selectedNoteID == order[2])

        // The last one hands over to the one before it.
        session.selectNote(order[3])
        try await session.discardNote(id: order[3], undoManager: undo)
        #expect(session.selectedNoteID == order[2])

        // Discarding something else leaves the selection alone.
        try await session.discardNote(id: order[0], undoManager: undo)
        #expect(session.selectedNoteID == order[2])

        #expect(undo.canUndo)
        await session.undoDiscard()
        #expect(session.selectedNoteID == order[0])
    }

    @Test func scratchpadMenuFollowsTheText() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let scratch = ScratchpadSession(repository: fixture.repository, userDefaults: fixture.defaults)
        let menu = NoteMenuState { .scratchpad(scratch) }
        #expect(menu.actions == .none)
        scratch.text = "Uma ideia"
        let everything = NoteMenuActions(keep: true, copy: true, share: true, discard: true)
        try await wait { menu.actions == everything }
        scratch.text = ""
        try await wait { menu.actions == .none }

        // Extra refreshes, as when windows change, never leave it stuck.
        for _ in 0..<5 { menu.refresh() }
        scratch.text = "Outra"
        try await wait { menu.actions == everything }
    }

    private func wait(
        until predicate: () -> Bool, sourceLocation: SourceLocation = #_sourceLocation
    ) async throws {
        let deadline = ContinuousClock.now + .seconds(60)
        while !predicate(), ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(8)) }
        try #require(predicate(), "Timed out waiting for the state", sourceLocation: sourceLocation)
    }

    private struct Fixture {
        let repository: NoteRepository
        let defaults: UserDefaults
        private let url = FileManager.default.temporaryDirectory.appending(path: "home-keyboard-\(UUID()).sqlite")
        private let suite = "HomeKeyboardTests.\(UUID())"

        init() throws {
            repository = try NoteRepository(databaseURL: url)
            defaults = UserDefaults(suiteName: suite)!
        }

        @MainActor func session() -> HomeSession {
            HomeSession(
                repository: repository,
                discoveryStore: OnboardingStore(userDefaults: defaults),
                returnStore: HomeReturnStore(userDefaults: defaults)
            )
        }

        func remove() {
            defaults.removePersistentDomain(forName: suite)
            try? repository.closeForTesting()
            try? FileManager.default.removeItem(at: url)
        }
    }
}
