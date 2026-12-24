import AppKit
import AVFoundation
import Carbon.HIToolbox
import KeyboardShortcuts
import os
import Testing
@testable import Rasc
@testable import RascCore

/// What Rasc does before the first word, the first window and the first text of a day.
@MainActor
@Suite(.serialized)
struct FirstUseLatencyTests {
    private let start = ContinuousClock.now
    private func at(_ milliseconds: Int) -> ContinuousClock.Instant { start.advanced(by: .milliseconds(milliseconds)) }

    private func wait(until predicate: () -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(60))
        while !predicate(), ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(5)) }
        try #require(predicate(), "Timed out waiting for the state", sourceLocation: sourceLocation)
    }

    private func withDefaults(_ body: @MainActor (UserDefaults) async throws -> Void) async throws {
        let suite = "FirstUseLatencyTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        try await body(defaults)
    }

    /// `#expect` captures its operands as constants, so mutating calls are evaluated first.
    private func check(_ value: Bool, sourceLocation: SourceLocation = #_sourceLocation) {
        #expect(value, sourceLocation: sourceLocation)
    }

    // MARK: Window shortcuts

    @Test func aHeldChordActsOnceAndTheNextPressActsAgain() {
        var press = ChordPress()
        check(press.down(at: at(0)))
        // Repeats, should the system ever send them, from the longest delay to the fastest rate.
        for time in [1_800, 1_830, 1_860, 3_500] { check(!press.down(at: at(time))) }
        press.up()
        check(press.down(at: at(3_520)))
        press.up()
        check(press.down(at: at(3_560)))
        // A release that never arrived cannot leave the shortcut dead.
        check(press.down(at: at(5_600)))
    }

    @Test func aRegisteredChordActsOnPressAndNotOnRelease() throws {
        // A real hot key on a chord nobody types, driven by events sent only inside this process.
        let name = KeyboardShortcuts.Name("firstUseLatencyTests")
        KeyboardShortcuts.setShortcut(.init(.f20, modifiers: [.command, .option, .control, .shift]), for: name)
        defer {
            KeyboardShortcuts.removeHandler(for: name)
            KeyboardShortcuts.reset(name)
        }
        var opened = 0
        ChordPress.register(name) { opened += 1 }

        func send(_ kind: Int) {
            for id in 1...200 {
                var event: EventRef?
                CreateEvent(nil, OSType(kEventClassKeyboard), UInt32(kind), 0, 0, &event)
                var hotKey = EventHotKeyID(signature: 1_397_967_699, id: UInt32(id))
                SetEventParameter(event, UInt32(kEventParamDirectObject), UInt32(typeEventHotKeyID), MemoryLayout<EventHotKeyID>.size, &hotKey)
                SendEventToEventTarget(event, GetEventDispatcherTarget())
                ReleaseEvent(event)
            }
        }
        send(kEventHotKeyPressed)
        #expect(opened == 1)
        send(kEventHotKeyPressed)
        send(kEventHotKeyReleased)
        #expect(opened == 1)
        send(kEventHotKeyPressed)
        send(kEventHotKeyReleased)
        #expect(opened == 2)
    }

    @Test func theKeyThatOpenedTheWindowDoesNotTypeIntoIt() {
        var filter = HeldKeyFilter()
        let backslash = UInt16(kVK_ANSI_Backslash), a = UInt16(kVK_ANSI_A)
        check(filter.drops(keyCode: backslash, isRepeat: true))
        check(!filter.drops(keyCode: a, isRepeat: false))
        check(!filter.drops(keyCode: a, isRepeat: true))
        check(filter.drops(keyCode: backslash, isRepeat: true))
        check(!filter.drops(keyCode: backslash, isRepeat: false))
        check(!filter.drops(keyCode: backslash, isRepeat: true))
    }
}
