import Foundation
import Testing
@testable import Rasc
@testable import RascCore

@Suite(.serialized)
struct AppReliabilityScaleTests {
    private struct BenchmarkSample: Codable {
        let noteCount: Int
        let bootstrapMs: Double
        let recentNoteLoadMs: Double
        let searchMs: Double
        let noteSwitchMs: Double
        let autosaveMs: Double
    }

    /// Timed only where nothing else runs: Xcode runs every suite at once, on as few as three cores.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil))
    func tenThousandClipboardItemsListAndSearchQuickly() async throws {
        let fixture = try makeFixture()
        defer { fixture.remove() }
        let store = try ClipboardStore(url: fixture.databaseURL)
        try await store.add((0..<10_000).map {
            ClipboardCapture(kind: .text, text: "item number \($0) " + String(repeating: "lorem ipsum ", count: 20))
        })
        let clock = ContinuousClock()
        var found: [ClipboardEntry] = []
        func quickest(_ query: String) async throws -> Duration {
            var best = Duration.seconds(60)
            for _ in 0..<10 {
                best = min(best, try await clock.measure { found = try await store.entries(matching: query, limit: 200) })
            }
            return best
        }
        let list = try await quickest("")
        #expect(found.count == 200)
        let search = try await quickest("lorem 99")
        #expect(!found.isEmpty)
        print("Clipboard history, 10,000 items: list \(list), search \(search)")
        #expect(list < .milliseconds(100))
        #expect(search < .milliseconds(100))
    }

    @Test(arguments: [10, 100, 1_000])
    @MainActor
    func scaleBenchmarksMeetLocalThresholds(noteCount: Int) async throws {
        let fixture = try makeFixture()
        defer { fixture.remove() }

        let bootstrapStart = CFAbsoluteTimeGetCurrent()
        let repository = try NoteRepository(databaseURL: fixture.databaseURL)
        let bootstrapMs = milliseconds(since: bootstrapStart)

        let seedStart = CFAbsoluteTimeGetCurrent()
        try await seedNotes(count: noteCount, in: repository)
        let seedMs = milliseconds(since: seedStart)

        let recentStart = CFAbsoluteTimeGetCurrent()
        _ = try await repository.fetchMostRecent()
        let recentNoteLoadMs = milliseconds(since: recentStart)

        let searchStart = CFAbsoluteTimeGetCurrent()
        _ = try await repository.search("retry queue logs", limit: 20)
        let searchMs = milliseconds(since: searchStart)

        let notes = try await repository.fetchAllNonDeleted()
        let suiteName = "RascScale.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let session = ScratchpadSession(repository: repository, userDefaults: defaults)
        #expect(notes.count >= 2)
        _ = try await session.openNote(id: notes[0].id)
        let switchStart = CFAbsoluteTimeGetCurrent()
        let opened = try await session.openNote(id: notes[1].id)
        let noteSwitchMs = milliseconds(since: switchStart)

        #expect(opened)
        #expect(session.text == notes[1].content)

        let autosaveStart = CFAbsoluteTimeGetCurrent()
        if let target = notes.first {
            try await repository.update(id: target.id, content: target.content + " edited")
        }
        let autosaveMs = milliseconds(since: autosaveStart)

        let sample = BenchmarkSample(
            noteCount: noteCount,
            bootstrapMs: bootstrapMs,
            recentNoteLoadMs: recentNoteLoadMs,
            searchMs: searchMs,
            noteSwitchMs: noteSwitchMs,
            autosaveMs: autosaveMs
        )

        print("M13A_BENCHMARK \(String(data: try JSONEncoder().encode(sample), encoding: .utf8) ?? "{}")")

        #expect(bootstrapMs < 2_000)
        // GitHub-hosted runners vary; keep a generous ceiling below user-visible regression.
        #expect(seedMs < Double(noteCount) * 6 + 1_000)
        #expect(recentNoteLoadMs < 100)
        #expect(searchMs < max(250, Double(noteCount) * 0.5))
        // Session-level switch includes flush and active-note bookkeeping, not just fetch.
        #expect(noteSwitchMs < 100)
        #expect(autosaveMs < 100)
    }

    private func seedNotes(count: Int, in repository: NoteRepository) async throws {
        for index in 0..<count {
            let body = """
            note \(index): revisar retry queue logs amanhã \
            talvez deploy onboarding fila notification \
            \(String(repeating: "context ", count: index % 12))
            """
            _ = try await repository.createScratch(content: body)
        }
    }

    private func makeFixture() throws -> ScaleFixture {
        let databaseURL = FileManager.default.temporaryDirectory
            .appending(path: UUID().uuidString)
            .appendingPathExtension("sqlite")
        return ScaleFixture(databaseURL: databaseURL)
    }

    private func milliseconds(since start: CFAbsoluteTime) -> Double {
        (CFAbsoluteTimeGetCurrent() - start) * 1_000
    }
}

private struct ScaleFixture {
    let databaseURL: URL

    func remove() {
        try? FileManager.default.removeItem(at: databaseURL)
        try? FileManager.default.removeItem(at: URL(fileURLWithPath: databaseURL.path + "-shm"))
        try? FileManager.default.removeItem(at: URL(fileURLWithPath: databaseURL.path + "-wal"))
    }
}
