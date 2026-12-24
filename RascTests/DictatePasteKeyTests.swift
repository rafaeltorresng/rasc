import Carbon.HIToolbox
import Foundation
import Testing
@testable import Rasc

@MainActor
struct DictatePasteKeyTests {
    /// Every keyboard layout macOS ships, installed or not.
    private static func layouts() -> [(id: String, source: TISInputSource)] {
        let filter = [kTISPropertyInputSourceType as String: kTISTypeKeyboardLayout as String] as CFDictionary
        let list = TISCreateInputSourceList(filter, true)?.takeRetainedValue() as? [TISInputSource] ?? []
        return list.compactMap { source in
            guard let id = TISGetInputSourceProperty(source, kTISPropertyInputSourceID) else { return nil }
            return (Unmanaged<CFString>.fromOpaque(id).takeUnretainedValue() as String, source)
        }
    }

    @Test func pasteUsesTheKeyThatMeansVOnEveryLayoutThatHasOne() throws {
        let layouts = Self.layouts()
        #expect(layouts.count > 50)
        for (id, source) in layouts {
            let key = VoiceTextInsertion.pasteKeyCode(in: source)
            let hasV = (0..<CGKeyCode(65)).contains { VoiceTextInsertion.commandCharacter(of: $0, in: source)?.lowercased() == "v" }
            if hasV {
                #expect(VoiceTextInsertion.commandCharacter(of: key, in: source)?.lowercased() == "v", "\(id)")
            } else {
                #expect(key == CGKeyCode(kVK_ANSI_V), "\(id)")
            }
        }
    }

    @Test func dvorakMovesTheKeyAndUSKeepsIt() throws {
        let layouts = Self.layouts()
        let dvorak = try #require(layouts.first { $0.id == "com.apple.keylayout.Dvorak" })
        let us = try #require(layouts.first { $0.id == "com.apple.keylayout.US" })
        #expect(VoiceTextInsertion.pasteKeyCode(in: dvorak.source) == CGKeyCode(kVK_ANSI_Period))
        #expect(VoiceTextInsertion.pasteKeyCode(in: us.source) == CGKeyCode(kVK_ANSI_V))
    }
}
