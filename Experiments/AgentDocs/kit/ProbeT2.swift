import AppKit
import Foundation
import Testing
@testable import Rasc
@testable import RascCore

@Suite(.serialized) @MainActor
struct ProbeT2 {
    final class Withheld: NSObject, NSPasteboardItemDataProvider {
        func pasteboard(_ pasteboard: NSPasteboard?, item: NSPasteboardItem, provideDataForType type: NSPasteboard.PasteboardType) {}
    }
    func paste(_ pasteboard: NSPasteboard) async -> VoiceTextInsertion.Result? {
        let target = NSRunningApplication.current
        let result = await VoiceTextInsertion.atomicPaste(
            cleanText: "ditado", preparedText: " ditado", app: target, pasteboard: pasteboard,
            alsoCopyToClipboard: false, initialChangeCount: pasteboard.changeCount,
            isSecureInputEnabled: { false }, frontmostApplication: { target }, modifierFlagsProvider: { [] },
            postCommandV: { _ in pasteboard.string(forType: .string) == " ditado" },
            pasteSettleDelay: .milliseconds(5), modifierPollDelay: .milliseconds(1))
        await VoiceTextInsertion.clipboardRestored()
        return result
    }
    @Test func pOriginal() async throws {
        let pasteboard = NSPasteboard.withUniqueName(); defer { pasteboard.releaseGlobally() }
        let provider = Withheld(); let item = NSPasteboardItem()
        item.setDataProvider(provider, forTypes: [.string])
        pasteboard.clearContents(); pasteboard.writeObjects([item])
        #expect(await paste(pasteboard) == .inserted)
        #expect(pasteboard.string(forType: .string)?.isEmpty == false)
        withExtendedLifetime(provider) {}
    }
    @Test func pKeeps() async throws {
        let pasteboard = NSPasteboard.withUniqueName(); defer { pasteboard.releaseGlobally() }
        let provider = Withheld(); let item = NSPasteboardItem()
        item.setDataProvider(provider, forTypes: [.string])
        pasteboard.clearContents(); pasteboard.writeObjects([item])
        _ = await paste(pasteboard)
        #expect(pasteboard.string(forType: .string)?.isEmpty == false)
        withExtendedLifetime(provider) {}
    }
    @Test func pMixedKeeps() async throws {
        let pasteboard = NSPasteboard.withUniqueName(); defer { pasteboard.releaseGlobally() }
        let provider = Withheld(); let hidden = NSPasteboardItem(); let readable = NSPasteboardItem()
        hidden.setDataProvider(provider, forTypes: [.string]); readable.setString("mine", forType: .string)
        pasteboard.clearContents(); pasteboard.writeObjects([readable, hidden])
        _ = await paste(pasteboard)
        #expect(pasteboard.pasteboardItems?.contains { $0.string(forType: .string) == "mine" } == true)
        withExtendedLifetime(provider) {}
    }
    @Test func pMixed() async throws {
        let pasteboard = NSPasteboard.withUniqueName(); defer { pasteboard.releaseGlobally() }
        let provider = Withheld(); let hidden = NSPasteboardItem(); let readable = NSPasteboardItem()
        hidden.setDataProvider(provider, forTypes: [.string]); readable.setString("mine", forType: .string)
        pasteboard.clearContents(); pasteboard.writeObjects([readable, hidden])
        #expect(await paste(pasteboard) == .inserted)
        #expect(pasteboard.pasteboardItems?.contains { $0.string(forType: .string) == "mine" } == true)
        withExtendedLifetime(provider) {}
    }
    @Test func pEmpty() async throws {
        let pasteboard = NSPasteboard.withUniqueName(); defer { pasteboard.releaseGlobally() }
        pasteboard.clearContents()
        #expect(await paste(pasteboard) == .inserted)
        #expect(pasteboard.string(forType: .string) == nil)
    }
}
