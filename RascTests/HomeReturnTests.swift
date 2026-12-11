import Foundation
import Testing
@testable import Rasc
@testable import RascCore

@Suite(.serialized)
struct HomeReturnSelectionTests {
    private let now = Date(timeIntervalSinceReferenceDate: 800_000_000)

    private var cutoff: Date {
        now.addingTimeInterval(-HomeReturnSelection.minimumAge)
    }

    @Test
    func sevenDayBoundaryKeepsOnlyNotesCreatedEarlier() {
        let exactly = makeNote(createdAt: cutoff)
        let older = makeNote(createdAt: cutoff.addingTimeInterval(-1))
        let younger = makeNote(createdAt: cutoff.addingTimeInterval(1))

        let selected = HomeReturnSelection.select(from: [exactly, younger, older], now: now)

        #expect(selected.map(\.id) == [older.id])
    }

    @Test
    func keptAndDiscardedNotesAreExcluded() {
        let open = makeNote(createdAt: cutoff.addingTimeInterval(-10))
        let kept = makeNote(createdAt: cutoff.addingTimeInterval(-20), keptAt: cutoff)
        let discarded = makeNote(createdAt: cutoff.addingTimeInterval(-30), deletedAt: cutoff)

        let selected = HomeReturnSelection.select(from: [kept, discarded, open], now: now)

        #expect(selected.map(\.id) == [open.id])
    }

    @Test
    func dismissedIdentifiersStayOut() {
        let open = makeNote(createdAt: cutoff.addingTimeInterval(-10))
        let dismissed = makeNote(createdAt: cutoff.addingTimeInterval(-20))

        let selected = HomeReturnSelection.select(
            from: [dismissed, open],
            dismissedIDs: [dismissed.id],
            now: now
        )

        #expect(selected.map(\.id) == [open.id])
    }

    @Test
    func oldestComesFirstAndEqualDatesBreakByIdentifier() throws {
        let newest = makeNote(createdAt: cutoff.addingTimeInterval(-10))
        let middle = makeNote(createdAt: cutoff.addingTimeInterval(-20))
        let oldest = makeNote(createdAt: cutoff.addingTimeInterval(-30))
        let sameDateLater = makeNote(
            id: try #require(UUID(uuidString: "00000000-0000-0000-0000-00000000000B")),
            createdAt: cutoff.addingTimeInterval(-40)
        )
        let sameDateEarlier = makeNote(
            id: try #require(UUID(uuidString: "00000000-0000-0000-0000-00000000000A")),
            createdAt: sameDateLater.createdAt
        )

        let selected = HomeReturnSelection.select(
            from: [newest, sameDateLater, oldest, middle, sameDateEarlier],
            now: now
        )

        #expect(selected.map(\.id) == [sameDateEarlier.id, sameDateLater.id, oldest.id, middle.id, newest.id])
    }

    @Test
    func visibleListStopsAtFiveOldest() {
        let notes = (0..<6).map { index in
            makeNote(createdAt: cutoff.addingTimeInterval(TimeInterval(-100 + index)))
        }

        let selected = HomeReturnSelection.select(from: notes.reversed(), now: now)

        #expect(selected.map(\.id) == notes.prefix(HomeReturnSelection.visibleLimit).map(\.id))
        #expect(selected.count == 5)
        #expect(!selected.contains { $0.id == notes[5].id })
    }

    private func makeNote(
        id: UUID = UUID(),
        content: String = "unfinished thought",
        createdAt: Date,
        deletedAt: Date? = nil,
        keptAt: Date? = nil,
        origin: Note.Origin = .scratch
    ) -> Note {
        Note(
            id: id,
            content: content,
            createdAt: createdAt,
            updatedAt: createdAt,
            deletedAt: deletedAt,
            keptAt: keptAt,
            origin: origin
        )
    }
}

@Suite(.serialized)
struct HomeReturnStoreTests {
    @Test
    func dismissStoresTheUUIDAndNothingFromTheNote() throws {
        let (defaults, suite) = try isolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let secret = "weekly look private phrase"
        let noteID = UUID()
        let store = HomeReturnStore(userDefaults: defaults)

        store.dismiss(noteID: noteID)

        let domain = try #require(defaults.persistentDomain(forName: suite))
        #expect(domain[HomeReturnStore.dismissedIDsKey] as? [String] == [noteID.uuidString])
        #expect(store.dismissedNoteIDs() == [noteID])
        #expect(!String(describing: domain).contains(secret))

        store.dismiss(noteID: noteID)
        #expect(defaults.stringArray(forKey: HomeReturnStore.dismissedIDsKey) == [noteID.uuidString])
    }

    @Test
    func dismissKeepsTheHundredMostRecentIdentifiersInDismissalOrder() throws {
        let (defaults, suite) = try isolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let secret = "weekly look private phrase"
        let store = HomeReturnStore(userDefaults: defaults)
        var ids: [UUID] = []
        ids.reserveCapacity(HomeReturnStore.dismissedIDLimit + 1)
        for index in 0..<(HomeReturnStore.dismissedIDLimit + 1) {
            let suffix = String(format: "%012X", 0x200 - index)
            ids.append(try #require(UUID(uuidString: "00000000-0000-0000-0000-\(suffix)")))
        }

        for id in ids {
            store.dismiss(noteID: id)
        }

        let stored = try #require(defaults.stringArray(forKey: HomeReturnStore.dismissedIDsKey))
        let kept = ids.dropFirst().map(\.uuidString)
        #expect(stored == kept)
        #expect(stored.count == HomeReturnStore.dismissedIDLimit)
        #expect(stored.allSatisfy { UUID(uuidString: $0) != nil })
        #expect(!store.dismissedNoteIDs().contains(ids[0]))
        #expect(store.dismissedNoteIDs() == Set(ids.dropFirst()))
        #expect(!String(describing: defaults.persistentDomain(forName: suite) ?? [:]).contains(secret))

        store.dismiss(noteID: ids[1])
        #expect(defaults.stringArray(forKey: HomeReturnStore.dismissedIDsKey) == kept)
    }

    @Test
    func hidingTheSectionStoresABoolean() throws {
        let (defaults, suite) = try isolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = HomeReturnStore(userDefaults: defaults)

        #expect(!store.isSectionHidden)
        store.hideSection()

        #expect(store.isSectionHidden)
        #expect(defaults.object(forKey: HomeReturnStore.sectionHiddenKey) as? Bool == true)

        store.showSection()
        #expect(!store.isSectionHidden)
        #expect(defaults.object(forKey: HomeReturnStore.sectionHiddenKey) == nil)
    }

    private func isolatedDefaults() throws -> (UserDefaults, String) {
        let suite = "RascTests.HomeReturn.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        return (defaults, suite)
    }
}

@Suite(.serialized)
struct HomeReturnRepositoryTests {
    @Test
    func queryCutoffIsExclusiveAndSkipsKeptAndDiscardedNotes() async throws {
        let repository = try makeRepository()
        let open = try await repository.createScratch(content: "still open")
        let kept = try await repository.createScratch(content: "already kept")
        _ = try await repository.keep(id: kept.id)
        let discarded = try await repository.createScratch(content: "already discarded")
        _ = try await repository.delete(id: discarded.id)

        let atCreation = try await repository.fetchUnkeptCreatedBefore(open.createdAt)
        #expect(atCreation.isEmpty)

        let justAfter = try await repository.fetchUnkeptCreatedBefore(open.createdAt.addingTimeInterval(60))
        #expect(justAfter.map(\.id) == [open.id])
    }

    @Test
    func dictationCopiesExcludedAndLimitAndExclusionsApply() async throws {
        let repository = try makeRepository()
        let first = try await repository.createScratch(content: "first")
        try await Task.sleep(for: .milliseconds(10))
        let second = try await repository.createScratch(content: "second")
        _ = try await repository.createScratch(content: "dictated", origin: .dictation)
        let cutoff = Date().addingTimeInterval(60)

        #expect(try await repository.fetchUnkeptCreatedBefore(cutoff).map(\.id) == [first.id, second.id])
        #expect(try await repository.fetchUnkeptCreatedBefore(cutoff, limit: 1).map(\.id) == [first.id])
        #expect(try await repository.fetchUnkeptCreatedBefore(cutoff, excluding: [first.id], limit: 1).map(\.id) == [second.id])
    }

    @Test
    func queryReturnsOldestFirst() async throws {
        let repository = try makeRepository()
        let first = try await repository.createScratch(content: "older thought")
        try await Task.sleep(for: .milliseconds(30))
        let second = try await repository.createScratch(content: "newer thought")

        let matches = try await repository.fetchUnkeptCreatedBefore(Date().addingTimeInterval(60))

        #expect(first.createdAt < second.createdAt)
        #expect(matches.map(\.id) == [first.id, second.id])
    }

    private func makeRepository() throws -> NoteRepository {
        let databaseURL = FileManager.default.temporaryDirectory
            .appending(path: "HomeReturn.\(UUID().uuidString)")
            .appendingPathExtension("sqlite")
        return try NoteRepository(databaseURL: databaseURL)
    }
}

@Suite(.serialized)
@MainActor
struct HomeReturnSessionTests {
    @Test
    func freshNotesLeaveTheSectionAbsent() async throws {
        let repository = try makeRepository()
        _ = try await repository.createScratch(content: "written just now")
        let (defaults, suite) = try isolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let session = HomeSession(repository: repository, returnStore: HomeReturnStore(userDefaults: defaults))

        await session.reloadImmediately()

        #expect(session.returnNotes.isEmpty)
        #expect(!session.showsReturnSection)
    }

    @Test
    func sevenDayBoundaryFollowsCreatedAt() async throws {
        let repository = try makeRepository()
        let note = try await repository.createScratch(content: "edge thought")
        let (defaults, suite) = try isolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = HomeReturnStore(userDefaults: defaults)

        let exactly = HomeSession(
            repository: repository,
            returnStore: store,
            clock: { note.createdAt.addingTimeInterval(HomeReturnSelection.minimumAge) }
        )
        await exactly.reloadImmediately()
        #expect(exactly.returnNotes.isEmpty)
        #expect(!exactly.showsReturnSection)

        let past = HomeSession(
            repository: repository,
            returnStore: store,
            clock: { note.createdAt.addingTimeInterval(HomeReturnSelection.minimumAge + 1) }
        )
        await past.reloadImmediately()
        #expect(past.returnNotes.map(\.id) == [note.id])
        #expect(past.showsReturnSection)
    }

    @Test
    func keptAndDiscardedNotesAreExcludedAndDiscardUsesTheHomeUndoReceipt() async throws {
        let repository = try makeRepository()
        let open = try await repository.createScratch(content: "leave this")
        let kept = try await repository.createScratch(content: "keep this")
        let discarded = try await repository.createScratch(content: "discard this")
        let (defaults, suite) = try isolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let session = agedSession(repository: repository, defaults: defaults)

        await session.reloadImmediately()
        #expect(session.returnNotes.map(\.id).contains(open.id))

        try await session.keepNote(id: kept.id)
        #expect(!session.returnNotes.contains { $0.id == kept.id })
        #expect(session.returnNotes.contains { $0.id == open.id })

        let undoManager = UndoManager()
        try await session.discardNote(id: discarded.id, undoManager: undoManager)
        let receipt = try #require(session.lastDiscard)
        #expect(type(of: receipt) == NoteDiscardReceipt.self)
        #expect(receipt.noteID == discarded.id)
        #expect(session.hasUndoableDiscard)
        #expect(!session.returnNotes.contains { $0.id == discarded.id })

        await session.undoDiscard(receipt)
        #expect(session.returnNotes.contains { $0.id == discarded.id })
        let restored = try #require(try await repository.fetch(id: discarded.id))
        #expect(restored.deletedAt == nil)
        #expect(restored.content == "discard this")
    }

    @Test
    func visibleListIsTheFiveOldestAndADismissedIDStaysDismissed() async throws {
        let repository = try makeRepository()
        var created: [Note] = []
        for index in 0..<6 {
            created.append(try await repository.createScratch(content: "aged thought \(index)"))
            try await Task.sleep(for: .milliseconds(20))
        }
        let (defaults, suite) = try isolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let session = agedSession(repository: repository, defaults: defaults)

        await session.reloadImmediately()
        #expect(created[0].createdAt < created[5].createdAt)
        #expect(session.returnNotes.map(\.id) == created.prefix(5).map(\.id))

        let secret = created[0].content
        await session.dismissReturnNote(id: created[0].id)

        #expect(session.returnNotes.map(\.id) == Array(created.dropFirst().map(\.id)))
        let domain = try #require(defaults.persistentDomain(forName: suite))
        #expect(domain[HomeReturnStore.dismissedIDsKey] as? [String] == [created[0].id.uuidString])
        #expect(!String(describing: domain).contains(secret))

        let again = agedSession(repository: repository, defaults: defaults)
        await again.reloadImmediately()
        #expect(!again.returnNotes.contains { $0.id == created[0].id })
    }

    @Test
    func hidingTheSectionRemovesItAcrossReloads() async throws {
        let repository = try makeRepository()
        _ = try await repository.createScratch(content: "old enough once the clock moves")
        let (defaults, suite) = try isolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let session = agedSession(repository: repository, defaults: defaults)

        await session.reloadImmediately()
        #expect(session.showsReturnSection)

        session.hideReturnSection()
        #expect(!session.showsReturnSection)
        #expect(session.returnNotes.isEmpty)
        #expect(defaults.bool(forKey: HomeReturnStore.sectionHiddenKey))

        await session.reloadImmediately()
        #expect(session.returnNotes.isEmpty)
        #expect(!session.showsReturnSection)
    }

    @Test
    func showingTheSectionBringsItBackAcrossReloads() async throws {
        let repository = try makeRepository()
        _ = try await repository.createScratch(content: "old enough once the clock moves")
        let (defaults, suite) = try isolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = HomeReturnStore(userDefaults: defaults)
        let session = HomeSession(
            repository: repository,
            returnStore: store,
            clock: { Date().addingTimeInterval(HomeReturnSelection.minimumAge + 120) }
        )

        await session.reloadImmediately()
        #expect(session.showsReturnSection)

        session.hideReturnSection()
        #expect(!session.showsReturnSection)

        store.showSection()
        await session.reloadImmediately()
        #expect(session.showsReturnSection)
        #expect(session.returnNotes.count == 1)
        #expect(!store.isSectionHidden)
        #expect(defaults.object(forKey: HomeReturnStore.sectionHiddenKey) == nil)
    }

    @Test
    func searchHidesTheSection() async throws {
        let repository = try makeRepository()
        _ = try await repository.createScratch(content: "searchable aged thought")
        let (defaults, suite) = try isolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let session = agedSession(repository: repository, defaults: defaults)

        await session.reloadImmediately()
        #expect(session.showsReturnSection)

        session.searchQuery = "searchable"
        await session.reloadImmediately()
        #expect(session.isSearching)
        #expect(!session.showsReturnSection)
        #expect(session.returnNotes.isEmpty)
    }

    @Test
    func dictationCopiesStayOutAndDictationHistoryHasNoSection() async throws {
        let repository = try makeRepository()
        let thought = try await repository.createScratch(content: "an old thought")
        _ = try await repository.createScratch(content: "an old dictation", origin: .dictation)
        let (defaults, suite) = try isolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let session = agedSession(repository: repository, defaults: defaults)

        await session.reloadImmediately()
        #expect(session.returnNotes.map(\.id) == [thought.id])

        await session.selectBrowseView(.dictationHistory)
        #expect(session.returnNotes.isEmpty)
        #expect(!session.showsReturnSection)
    }

    @Test
    func dismissedNotesDoNotShrinkTheVisibleFive() async throws {
        let repository = try makeRepository()
        var ids: [UUID] = []
        for index in 0..<8 {
            ids.append(try await repository.createScratch(content: "old thought \(index)").id)
            try await Task.sleep(for: .milliseconds(5))
        }
        let (defaults, suite) = try isolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let session = agedSession(repository: repository, defaults: defaults)

        await session.reloadImmediately()
        #expect(session.returnNotes.map(\.id) == Array(ids.prefix(5)))

        await session.dismissReturnNote(id: ids[0])
        await session.dismissReturnNote(id: ids[1])
        #expect(session.returnNotes.map(\.id) == Array(ids[2..<7]))
    }

    private func agedSession(repository: NoteRepository, defaults: UserDefaults) -> HomeSession {
        HomeSession(
            repository: repository,
            returnStore: HomeReturnStore(userDefaults: defaults),
            clock: { Date().addingTimeInterval(HomeReturnSelection.minimumAge + 120) }
        )
    }

    private func makeRepository() throws -> NoteRepository {
        let databaseURL = FileManager.default.temporaryDirectory
            .appending(path: "HomeReturnSession.\(UUID().uuidString)")
            .appendingPathExtension("sqlite")
        return try NoteRepository(databaseURL: databaseURL)
    }

    private func isolatedDefaults() throws -> (UserDefaults, String) {
        let suite = "RascTests.HomeReturnSession.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        return (defaults, suite)
    }
}
