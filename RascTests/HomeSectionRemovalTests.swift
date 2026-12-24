import AppKit
import Foundation
import GRDB
import SwiftUI
import Testing
@testable import Rasc
@testable import RascCore

/// Switching Home between tabs shortens the list while SwiftUI still redraws its old rows.
/// Looking up a neighboring section by position there closed the app.
@MainActor
@Suite(.serialized)
struct HomeSectionRemovalTests {
    @Test
    func switchingTabsSurvivesSectionsDisappearing() async throws {
        let databaseURL = FileManager.default.temporaryDirectory
            .appending(path: "HomeSectionRemovalTests.\(UUID().uuidString)")
            .appendingPathExtension("sqlite")
        let suite = "HomeSectionRemovalTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: databaseURL)
        }
        let repository = try NoteRepository(databaseURL: databaseURL)
        let kept = try await repository.createScratch(content: "kept thought")
        _ = try await repository.keep(id: kept.id)
        _ = try await repository.createScratch(content: "written today")
        let yesterday = try await repository.createScratch(content: "written yesterday")
        let earlier = try await repository.createScratch(content: "written last week")
        let writer = try DatabaseQueue(path: databaseURL.path)
        for (note, days) in [(yesterday, 1), (earlier, 5)] {
            let date = try #require(Calendar.current.date(byAdding: .day, value: -days, to: Date()))
            try await writer.write { database in
                try database.execute(
                    sql: "UPDATE notes SET created_at = ?, updated_at = ? WHERE id = ?",
                    arguments: [date, date, note.id]
                )
            }
        }

        let session = HomeSession(repository: repository, discoveryStore: OnboardingStore(userDefaults: defaults))
        await session.reloadImmediately()
        #expect(session.browseGroups.count == 4)

        let window = NSWindow(
            contentRect: NSRect(x: -20000, y: -20000, width: 760, height: 900),
            styleMask: [.borderless], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = NSHostingView(rootView: HomeView(
            session: session, onOpenNote: { _ in }, onNewScratch: {}, onNoteDiscarded: { _ in },
            onNoteUnkept: { _ in }, onExportThought: { _ in }
        ))
        runLoop(for: 0.3)

        // The crash needed the run loop, not a forced layout, to redraw the list.
        for _ in 0..<6 {
            for view in [HomeSession.BrowseView.dictationHistory, .thoughts, .meetings, .thoughts] {
                session.browseView = view
                runLoop(for: 0.02)
                await session.reloadImmediately()
                runLoop(for: 0.05)
            }
        }
        #expect(session.browseGroups.count == 4)
    }

    @Test
    func onlyTheSectionRightAfterKeptGetsExtraSpace() {
        let groups = [
            HomeBrowseGroup(kind: .kept, notes: []),
            HomeBrowseGroup(kind: .temporal(.today), notes: []),
            HomeBrowseGroup(kind: .temporal(.earlier), notes: [])
        ]
        #expect(HomeListSection.sections(for: groups).map(\.followsKept) == [false, true, false])
        #expect(HomeListSection.sections(for: Array(groups.dropFirst())).map(\.followsKept) == [false, false])
        #expect(HomeListSection.sections(for: []).isEmpty)
    }

    private func runLoop(for seconds: TimeInterval) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }
}
