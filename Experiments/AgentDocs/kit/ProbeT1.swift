import AppKit
import Foundation
import Testing
@testable import Rasc
@testable import RascCore

@Suite(.serialized) @MainActor
struct ProbeT1 {
    final class Box {
        let pasteboard = NSPasteboard.withUniqueName()
        let suite = "probe-\(UUID().uuidString)"
        let dir = FileManager.default.temporaryDirectory.appending(path: "probe-\(UUID().uuidString)")
        let defaults: UserDefaults
        var url: URL { dir.appending(path: ClipboardStore.fileName) }
        init() throws {
            defaults = try #require(UserDefaults(suiteName: suite))
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        deinit { pasteboard.releaseGlobally(); UserDefaults.standard.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: dir) }
        @MainActor func history() -> ClipboardHistory {
            let url = url
            return ClipboardHistory(defaults: defaults, pasteboard: pasteboard, databaseURL: { url }, accessDenied: { false })
        }
        func addOld() async throws {
            let store = try ClipboardStore(url: url)
            try await store.add([ClipboardCapture(kind: .text, text: "old")], at: .now - 400 * 86_400)
            try await store.close()
        }
    }
    @Test func pDefault() throws { let b = try Box(); #expect(b.history().days == 30) }
    @Test func pUnknown() throws { let b = try Box(); b.defaults.set(5, forKey: ClipboardHistory.daysKey); #expect(b.history().days == 30) }
    @Test func pOffered() { #expect(ClipboardHistory.dayChoices.last == 0); #expect(ClipboardHistory.dayChoices.count == 5) }
    @Test func pRelaunch() async throws { let b = try Box(); await b.history().setDays(0); #expect(b.history().days == 0) }
    @Test func pSurvives() async throws {
        let b = try Box(); try await b.addOld(); let h = b.history()
        await h.setDays(0); await h.setEnabled(true); await h.expire()
        #expect(await h.entries(matching: "", limit: 9).map(\.excerpt) == ["old"])
        await h.setEnabled(false)
    }
    @Test func pBack() async throws {
        let b = try Box(); try await b.addOld(); let h = b.history()
        await h.setDays(0); await h.setEnabled(true)
        #expect(await h.entries(matching: "", limit: 9).count == 1)
        await h.setDays(30)
        #expect(await h.entries(matching: "", limit: 9).isEmpty)
        await h.setEnabled(false)
    }
}
