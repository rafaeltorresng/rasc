import AppKit
import Foundation
import Testing
@testable import Rasc
@testable import RascCore

/// Private named pasteboards and temporary databases only. Serialized: the panel tests share the key window.
@Suite(.serialized)
@MainActor
struct ClipboardHistoryTests {
    private final class Fixture {
        let pasteboard = NSPasteboard.withUniqueName()
        let directory = FileManager.default.temporaryDirectory.appending(path: "clipboard-\(UUID().uuidString)")
        let suite = "clipboard-tests-\(UUID().uuidString)"
        let defaults: UserDefaults
        var url: URL { directory.appending(path: ClipboardStore.fileName) }

        init() throws {
            defaults = try #require(UserDefaults(suiteName: suite))
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }

        deinit {
            pasteboard.releaseGlobally()
            UserDefaults.standard.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: directory)
        }

        @MainActor
        func history(denied: @escaping () -> Bool = { false }) -> ClipboardHistory {
            let url = url
            return ClipboardHistory(defaults: defaults, pasteboard: pasteboard, databaseURL: { url }, accessDenied: denied)
        }

        func copy(_ text: String, marked type: String? = nil) {
            let item = NSPasteboardItem()
            item.setString(text, forType: .string)
            if let type { item.setData(Data(), forType: NSPasteboard.PasteboardType(type)) }
            pasteboard.clearContents()
            pasteboard.writeObjects([item])
        }
    }

    private final class Reads: NSObject, NSPasteboardItemDataProvider, @unchecked Sendable {
        var count = 0
        func pasteboard(_ pasteboard: NSPasteboard?, item: NSPasteboardItem, provideDataForType type: NSPasteboard.PasteboardType) {
            count += 1
            item.setString("secret", forType: type)
        }

        /// The older way of declaring types, the only one that takes a name that is not a UTI.
        @objc func pasteboard(_ sender: NSPasteboard, provideDataForType type: NSPasteboard.PasteboardType) {
            count += 1
            sender.setString("secret", forType: type)
        }
    }

    private func text(_ value: String) -> ClipboardCapture {
        ClipboardCapture(kind: .text, text: value)
    }

    // MARK: - What is never kept

    @Test func markedItemsAreSkippedWithoutReadingThem() throws {
        let fixture = try Fixture()
        for marker in ClipboardPasteboard.skippedTypes {
            let provider = Reads()
            fixture.pasteboard.declareTypes([.string, NSPasteboard.PasteboardType(marker)], owner: provider)

            #expect(ClipboardPasteboard.capture(from: fixture.pasteboard, frontApps: [], ignored: []) == nil, "\(marker)")
            #expect(provider.count == 0, "\(marker)")
            withExtendedLifetime(provider) {}
        }
    }

    @Test func passwordManagersAndIgnoredAppsAreSkippedWithoutReading() throws {
        let fixture = try Fixture()
        let provider = Reads()
        let item = NSPasteboardItem()
        item.setDataProvider(provider, forTypes: [.string])
        fixture.pasteboard.clearContents()
        fixture.pasteboard.writeObjects([item])

        for app in ["com.apple.Passwords", "com.apple.keychainaccess", "com.1password.1password", "com.bitwarden.desktop", "com.example.ignored"] {
            #expect(ClipboardPasteboard.capture(
                from: fixture.pasteboard, frontApps: [app, "com.apple.TextEdit"], ignored: ["com.example.ignored"]
            ) == nil, "\(app)")
        }
        #expect(provider.count == 0)
        #expect(ClipboardPasteboard.capture(from: fixture.pasteboard, frontApps: ["com.apple.TextEdit"], ignored: [])?.text == "secret")
        withExtendedLifetime(provider) {}
    }

    @Test func dictatesStagedPasteAndRestoreAreNotRecorded() async throws {
        for keepsCopy in [false, true] {
            let fixture = try Fixture()
            fixture.copy("before")
            let target = NSRunningApplication.current
            nonisolated(unsafe) var staged: ClipboardCapture?
            nonisolated(unsafe) var stagedSeen = false
            let pasteboard = fixture.pasteboard
            let result = await VoiceTextInsertion.atomicPaste(
                cleanText: "dictated",
                preparedText: " dictated",
                app: target,
                pasteboard: pasteboard,
                alsoCopyToClipboard: keepsCopy,
                initialChangeCount: pasteboard.changeCount,
                isSecureInputEnabled: { false },
                frontmostApplication: { target },
                modifierFlagsProvider: { [] },
                postCommandV: { _ in
                    MainActor.assumeIsolated {
                        staged = ClipboardPasteboard.capture(from: pasteboard, frontApps: [], ignored: [])
                    }
                    stagedSeen = true
                    // The target app reads it, not the history.
                    return pasteboard.string(forType: .string) == " dictated"
                },
                pasteSettleDelay: .milliseconds(5),
                modifierPollDelay: .milliseconds(1)
            )
            await VoiceTextInsertion.clipboardRestored()
            #expect(result == (keepsCopy ? .insertedAndCopied : .inserted))
            #expect(stagedSeen)
            #expect(staged == nil)
            #expect(ClipboardPasteboard.capture(from: pasteboard, frontApps: [], ignored: []) == nil)
            #expect(pasteboard.string(forType: .string) == (keepsCopy ? "dictated" : "before"))
        }
    }

    @Test func secretsAreNotKeptAndOrdinaryNumbersAre() {
        let secrets = [
            "-----BEGIN OPENSSH PRIVATE KEY-----\nabc\n-----END OPENSSH PRIVATE KEY-----",
            "-----BEGIN PRIVATE KEY-----\nabc",
            "export KEY=sk-ant-api03-" + String(repeating: "a1B2", count: 8),
            "ghp_" + String(repeating: "a", count: 36),
            "AKIAIOSFODNN7EXAMPLE",
            "sk_live_" + String(repeating: "4", count: 24),
            "eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjM0NSJ9.SflKxwRJSMeKKF2QT4fwpM",
            "4111 1111 1111 1111", "4111111111111111", "5555-5555-5555-4444", "3782 822463 10005",
        ]
        for secret in secrets {
            #expect(ClipboardSecrets.contains(secret), "\(secret)")
        }
        let ordinary = [
            "+55 11 98888-7777", "5511988887777", "(415) 555-0132", "1234567890123456", "4111 1111 1111 1112",
            "order 4111111111111111 shipped", "9f86d081884c7d659a2feaa0c55ad015a3bf4f1b", "06dfefe",
            "550e8400-e29b-41d4-a716-446655440000", "978-3-16-148410-0", "2026-12-26 14:00",
            "sk-short", "a task-force-of-many-words-that-keeps-going-and-going", "The BEGIN of a private key story",
        ]
        for value in ordinary {
            #expect(!ClipboardSecrets.contains(value), "\(value)")
        }
    }

    // MARK: - Kinds

    @Test func readsTheKindOfEachCopy() throws {
        let fixture = try Fixture()
        func capture() -> ClipboardCapture? {
            ClipboardPasteboard.capture(from: fixture.pasteboard, frontApps: ["com.apple.TextEdit"], ignored: [])
        }
        fixture.copy("https://rasc.app/a?b=1")
        #expect(capture()?.kind == .link)
        fixture.copy("#FF8800")
        #expect(capture()?.kind == .color)

        fixture.pasteboard.clearContents()
        let file = fixture.directory.appending(path: "a b.txt")
        try Data().write(to: file)
        fixture.pasteboard.writeObjects([file as NSURL])
        #expect(capture()?.kind == .file)
        #expect(capture()?.text.hasSuffix("a b.txt") == true)

        let item = NSPasteboardItem()
        item.setString("bold", forType: .string)
        item.setData(Data("{\\rtf1 bold}".utf8), forType: .rtf)
        fixture.pasteboard.clearContents()
        fixture.pasteboard.writeObjects([item])
        #expect(capture()?.rtf != nil)

        fixture.pasteboard.clearContents()
        fixture.pasteboard.setData(try png(), forType: .png)
        #expect(capture()?.kind == .image)
    }

    @Test func pastingFromHistoryKeepsRichTextAndPlainDropsIt() throws {
        let fixture = try Fixture()
        let content = ClipboardContent(kind: .text, text: "bold", rtf: Data("{\\rtf1 bold}".utf8))
        ClipboardPasteboard.write(content, plain: false, to: fixture.pasteboard)
        #expect(fixture.pasteboard.data(forType: .rtf) != nil)
        #expect(ClipboardPasteboard.capture(from: fixture.pasteboard, frontApps: [], ignored: []) == nil)
        ClipboardPasteboard.write(content, plain: true, to: fixture.pasteboard)
        #expect(fixture.pasteboard.data(forType: .rtf) == nil)
        #expect(fixture.pasteboard.string(forType: .string) == "bold")
    }

    // MARK: - Storage

    @Test func repeatsMoveToTheTopAndPinsStayFirst() async throws {
        let fixture = try Fixture()
        let store = try ClipboardStore(url: fixture.url)
        let start = Date.now
        try await store.add([text("one")], at: start)
        try await store.add([text("two")], at: start + 1)
        try await store.add([text("one")], at: start + 2)
        var entries = try await store.entries(limit: 10)
        #expect(entries.map(\.excerpt) == ["one", "two"])

        try await store.setPinned(true, id: entries[1].id)
        try await store.add([text("three")], at: start + 3)
        try await store.add([text("two")], at: start + 4)
        entries = try await store.entries(limit: 10)
        #expect(entries.map(\.excerpt) == ["two", "three", "one"])
        #expect(entries[0].isPinned)

        let permissions = try FileManager.default.attributesOfItem(atPath: fixture.url.path)[.posixPermissions] as? Int
        #expect(permissions == 0o600)
    }

    @Test func deletedTextLeavesNoTraceInTheFile() async throws {
        let fixture = try Fixture()
        let store = try ClipboardStore(url: fixture.url)
        try await store.add([text("kept words"), text("zzqxunmistakable " + String(repeating: "filler ", count: 2_000))])
        let entry = try #require(try await store.entries(matching: "zzqx", limit: 1).first)
        #expect(try Data(contentsOf: fixture.url).range(of: Data("zzqx".utf8)) != nil)
        try await store.delete(id: entry.id)
        try await store.close()
        #expect(try Data(contentsOf: fixture.url).range(of: Data("zzqx".utf8)) == nil)
    }

    @Test func returnRightAfterTypingActsOnTheSearchResult() async throws {
        let fixture = try Fixture()
        let history = fixture.history()
        await history.setEnabled(true)
        history.watcher.tick()
        for value in ["alpha", "beta"] {
            fixture.copy(value)
            history.watcher.tick()
            await history.waitForPendingCaptures()
        }
        let model = ClipboardPanelModel(history: history)
        model.refresh()
        await model.settle()
        #expect(model.selected?.excerpt == "beta")
        model.query = "alp"
        await model.settle()
        #expect(model.selected?.excerpt == "alpha")
        #expect(model.content?.text == "alpha")
        #expect(model.contentID == model.selected?.id)
        await history.setEnabled(false, deletingSaved: true)
    }

    @Test func oldAndOversizedItemsGoButPinsStay() async throws {
        let fixture = try Fixture()
        let store = try ClipboardStore(url: fixture.url, totalLimit: 25)
        let now = Date.now
        try await store.add([text("pinned....")], at: now - 100 * 86_400)
        let pinned = try #require(try await store.entries(limit: 1).first)
        try await store.setPinned(true, id: pinned.id)
        try await store.add([text("old.......")], at: now - 40 * 86_400)
        try await store.expire(olderThanDays: 30, now: now)
        #expect(try await store.entries(limit: 10).map(\.excerpt) == ["pinned...."])

        try await store.add([text("first.....")], at: now - 2)
        try await store.add([text("second....")], at: now - 1)
        #expect(try await store.entries(limit: 10).map(\.excerpt) == ["pinned....", "second...."])

        try await store.add([text(String(repeating: "x", count: ClipboardStore.maxItemBytes + 1))])
        #expect(try await store.entries(limit: 10).count == 2)
        try await store.clear()
        #expect(try await store.entries(limit: 10).isEmpty)
    }

    @Test func searchesByPrefixAccentsAndAppName() async throws {
        let fixture = try Fixture()
        let store = try ClipboardStore(url: fixture.url)
        var café = text("Reunião no café amanhã")
        café.appName = "Notas"
        try await store.add([café, text("something else"), text("a -> b")])
        for query in ["reun", "CAFE", "notas", "caf ama"] {
            #expect(try await store.entries(matching: query, limit: 10).map(\.excerpt) == [café.text], "\(query)")
        }
        #expect(try await store.entries(matching: "->", limit: 10).map(\.excerpt) == ["a -> b"])
        #expect(try await store.entries(matching: "\"(", limit: 10).isEmpty)
    }

    @Test func imagesRoundTripAsPNG() async throws {
        let fixture = try Fixture()
        let store = try ClipboardStore(url: fixture.url)
        try await store.add([ClipboardCapture(kind: .image, image: try tiff())])
        let entry = try #require(try await store.entries(limit: 1).first)
        #expect((entry.width, entry.height) == (4, 3))
        let image = try #require(try await store.content(id: entry.id)?.image)
        #expect(image.starts(with: [0x89, 0x50, 0x4E, 0x47]))
    }

    // MARK: - On, off, denied

    @Test func offMeansNoFileAndNoTimer() async throws {
        let fixture = try Fixture()
        let history = fixture.history()
        history.start()
        #expect(!history.isEnabled)
        #expect(!history.watcher.isPolling)
        #expect(await history.entries(matching: "", limit: 10).isEmpty)
        #expect(!FileManager.default.fileExists(atPath: fixture.url.path))
    }

    @Test func recordsWhatIsCopiedAfterItIsTurnedOn() async throws {
        let fixture = try Fixture()
        fixture.copy("copied before")
        let history = fixture.history()
        await history.setEnabled(true)
        history.watcher.tick()
        fixture.copy("copied after")
        history.watcher.tick()
        await history.waitForPendingCaptures()
        #expect(await history.entries(matching: "", limit: 10).map(\.excerpt) == ["copied after"])

        await history.setEnabled(false)
        #expect(!history.watcher.isPolling)
        #expect(history.hasSavedFile)
        await history.setEnabled(true)
        await history.setEnabled(false, deletingSaved: true)
        #expect(!history.hasSavedFile)
    }

    @Test func deniedAccessPausesWithoutReading() async throws {
        let fixture = try Fixture()
        let history = fixture.history(denied: { true })
        await history.setEnabled(true)
        #expect(history.isPaused)
        let provider = Reads()
        let item = NSPasteboardItem()
        item.setDataProvider(provider, forTypes: [.string])
        fixture.pasteboard.clearContents()
        fixture.pasteboard.writeObjects([item])
        history.watcher.tick()
        await history.waitForPendingCaptures()
        #expect(provider.count == 0)
        await history.setEnabled(false, deletingSaved: true)
        withExtendedLifetime(provider) {}
    }

    @Test func aDamagedFileIsReportedAndCanBeCleared() async throws {
        let fixture = try Fixture()
        try Data(repeating: 0x5A, count: 8_192).write(to: fixture.url)
        let history = fixture.history()
        await history.setEnabled(true)
        #expect(await history.entries(matching: "", limit: 10).isEmpty)
        #expect(history.isDamaged)
        await history.clear()
        #expect(!history.isDamaged)
        fixture.copy("fresh")
        history.watcher.tick()
        fixture.copy("fresh again")
        history.watcher.tick()
        await history.waitForPendingCaptures()
        #expect(await history.entries(matching: "", limit: 10).first?.excerpt == "fresh again")
        await history.setEnabled(false, deletingSaved: true)
    }

    private func panel(with history: ClipboardHistory) async -> ClipboardPanelController {
        _ = NSApplication.shared
        let controller = ClipboardPanelController(history: history, canPostPaste: { false })
        controller.open()
        // Not whatever window another test left with the keyboard.
        controller.targetWindow = nil
        await controller.model.settle()
        return controller
    }

    private func waitUntil(_ done: () -> Bool) async throws {
        let deadline = Date.now + 30
        while !done(), Date.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
        #expect(done())
    }

    private func historyWithOneCopy(_ fixture: Fixture) async -> ClipboardHistory {
        let history = fixture.history()
        await history.setEnabled(true)
        history.watcher.tick()
        fixture.copy("alpha")
        history.watcher.tick()
        await history.waitForPendingCaptures()
        return history
    }

    @Test func copiedMessageGivesUpTheKeyboardAndCloses() async throws {
        let fixture = try Fixture()
        let history = await historyWithOneCopy(fixture)
        let controller = await panel(with: history)
        controller.handle(.paste)
        try await waitUntil { controller.model.message != nil }
        let shown = try #require(controller.panel)
        #expect(shown.isVisible)
        #expect(!shown.canBecomeKey)
        #expect(!shown.isKeyWindow)
        try await waitUntil { !shown.isVisible }
        controller.open()
        #expect(shown.canBecomeKey)
        controller.close()
        await history.setEnabled(false, deletingSaved: true)
    }

    @Test func pastingIntoAWindowWithoutATextFieldSaysItIsCopied() async throws {
        let fixture = try Fixture()
        let history = await historyWithOneCopy(fixture)
        let controller = await panel(with: history)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.orderFront(nil)
        defer { window.close() }
        controller.targetWindow = window
        controller.handle(.paste)
        try await waitUntil { controller.model.message != nil }
        #expect(fixture.pasteboard.string(forType: .string) == "alpha")
        controller.close()
        await history.setEnabled(false, deletingSaved: true)
    }

    @Test func aKeptFileCanBeClearedWhileTheHistoryIsOff() async throws {
        let fixture = try Fixture()
        let history = await historyWithOneCopy(fixture)
        await history.setEnabled(false)
        #expect(history.canClear)
        await history.clear()
        #expect(!history.hasSavedFile)
        #expect(!history.canClear)
    }

    @Test func aFileThatCannotBeOpenedIsReported() async throws {
        let fixture = try Fixture()
        // A folder where the file belongs: it cannot open, and it is not damage.
        try FileManager.default.createDirectory(at: fixture.url, withIntermediateDirectories: true)
        let history = fixture.history()
        await history.setEnabled(true)
        #expect(await history.entries(matching: "", limit: 10).isEmpty)
        #expect(history.failure == .use)
        #expect(!history.isDamaged)
        await history.setEnabled(false)
        #expect(history.failure == nil)
    }

    @Test func aDeleteThatFailsIsReported() async throws {
        let fixture = try Fixture()
        let history = await historyWithOneCopy(fixture)
        await history.setEnabled(false)
        try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: fixture.url.path)
        defer { try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: fixture.url.path) }
        await history.clear()
        #expect(history.failure == .delete)
        #expect(history.hasSavedFile)
        try FileManager.default.setAttributes([.immutable: false], ofItemAtPath: fixture.url.path)
        await history.clear()
        #expect(history.failure == nil)
        #expect(!history.hasSavedFile)
    }

    @Test func panelKeys() throws {
        func key(_ code: UInt16, _ flags: NSEvent.ModifierFlags = [], _ characters: String = "") throws -> ClipboardKey? {
            let event = try #require(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil,
                characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code
            ))
            return ClipboardKey(event)
        }
        #expect(try key(125, [.function, .numericPad]) == .down)
        #expect(try key(36) == .paste)
        #expect(try key(36, .shift) == .pastePlain)
        #expect(try key(36, .command) == .copy)
        #expect(try key(47, .command, ".") == .pin)
        #expect(try key(7, .control, "x") == .delete)
        // Clears the search text, as in any field.
        #expect(try key(51, .command) == nil)
        #expect(try key(1, .command, "s") == .save)
        #expect(try key(18, .command, "1") == .pasteRow(0))
        #expect(try key(25, .command, "9") == .pasteRow(8))
        #expect(try key(53) == .close)
        #expect(try key(0, [], "a") == nil)
        #expect(try key(9, .command, "v") == nil)
    }

    private func bitmap() throws -> NSBitmapImageRep {
        try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 4, pixelsHigh: 3, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
    }

    private func png() throws -> Data {
        try #require(try bitmap().representation(using: .png, properties: [:]))
    }

    private func tiff() throws -> Data {
        try #require(try bitmap().tiffRepresentation)
    }
}
