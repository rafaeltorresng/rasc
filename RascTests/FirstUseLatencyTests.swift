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

    @Test func theFirstKeySearchesAtOnceAndABurstWaits() {
        var pace = SearchPace()
        check(pace.delay(at: at(0)) == nil)
        // Ordinary typing.
        check(pace.delay(at: at(120)) == nil)
        // A held Delete repeats every 30 ms.
        check(pace.delay(at: at(150)) == .milliseconds(30))
        check(pace.delay(at: at(180)) == .milliseconds(30))
        check(pace.delay(at: at(300)) == nil)
    }

    // MARK: Microphone before capsule

    private func makeCapture(
        _ defaults: UserDefaults, input: VoiceCapture.Input, available: Bool = true
    ) throws -> (VoiceCapture, () -> Void) {
        defaults.set(true, forKey: VoiceCapture.preferenceKey)
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let repository = try NoteRepository(databaseURL: directory.appending(path: "rasc.sqlite"))
        let capture = VoiceCapture(
            preferences: defaults, supported: true, input: input, presentWindows: false,
            speech: .init(assetsAvailable: { available }, prepare: {}, transcribe: { _, _ in "" }, release: {}),
            accessibilityTrusted: { false }
        )
        capture.connect(repository: repository)
        return (capture, {
            capture.cancel()
            try? repository.closeForTesting()
            try? FileManager.default.removeItem(at: directory)
        })
    }

    @Test func theMicrophoneOpensWhileTheCapsuleIsStillBeingDrawn() async throws {
        try await withDefaults { defaults in
            let opening = DispatchSemaphore(value: 0)
            let (capture, cleanUp) = try makeCapture(defaults, input: .init(
                authorization: { .authorized }, requestAccess: { true },
                start: { _, _ in opening.signal(); return MicBuffer(rate: 16_000) }, stop: { _ in }
            ))
            defer { cleanUp() }
            var openedBeforeDrawingEnded: Bool?
            // Blocks the main thread like a slow first draw: the microphone must not wait for it.
            capture.onShowStatus = { openedBeforeDrawingEnded = opening.wait(timeout: .now() + 20) == .success }
            capture.activate(intent: .scratchpad)
            try await wait { openedBeforeDrawingEnded != nil }
            #expect(openedBeforeDrawingEnded == true)
        }
    }

    @Test func aStartThatFailsStillShowsTheCapsuleAndNeverOpensTheMicrophone() async throws {
        for (authorization, available, issue) in [
            (AVAuthorizationStatus.denied, true, VoiceCapture.Issue.permission),
            (.authorized, false, .speechModelNeeded),
        ] {
            try await withDefaults { defaults in
                let starts = OSAllocatedUnfairLock(initialState: 0)
                let (capture, cleanUp) = try makeCapture(defaults, input: .init(
                    authorization: { authorization }, requestAccess: { false },
                    start: { _, _ in starts.withLock { $0 += 1 }; return MicBuffer(rate: 16_000) }, stop: { _ in }
                ), available: available)
                defer { cleanUp() }
                var shown = 0
                capture.onShowStatus = { shown += 1 }
                capture.activate(intent: .scratchpad)
                try await wait { capture.phase == .issue(issue) }
                #expect(shown == 1)
                #expect(starts.withLock { $0 } == 0)
            }
        }
    }

    // MARK: Model upkeep

    @Test func theModelIsPreparedOncePerSystemAndOnlyAtAGoodMoment() async throws {
        try await withDefaults { defaults in
            var idle = false, asked = 0, ready = false, prepared = 0
            @MainActor func upkeep(_ system: String) -> VoiceModelUpkeep {
                VoiceModelUpkeep(preferences: defaults, system: system, isGoodMoment: { asked += 1; return idle }, interval: .milliseconds(5))
            }
            let first = upkeep("Version 26.5.1 (Build 25F80)")
            first.start { @MainActor in
                guard ready else { return false }
                prepared += 1
                first.modelLoaded()
                return true
            }
            try await wait { asked >= 3 }
            #expect(prepared == 0)
            // Idle, but a recording or a meeting is running: asked again later.
            idle = true
            let before = asked
            try await wait { asked >= before + 3 }
            #expect(prepared == 0)
            ready = true
            try await wait { prepared == 1 }

            // The same system again: nothing to do, not even a timer.
            asked = 0
            let again = upkeep("Version 26.5.1 (Build 25F80)")
            #expect(!again.isNeeded)
            again.start { prepared += 1; return true }
            try await Task.sleep(for: .milliseconds(60))
            #expect(asked == 0 && prepared == 1)

            // A new build prepares it again.
            let updated = upkeep("Version 26.6 (Build 25G10)")
            updated.start { prepared += 1; updated.modelLoaded(); return true }
            try await wait { prepared == 2 }
        }
    }

    @Test func anyModelLoadCountsAsPrepared() async throws {
        try await withDefaults { defaults in
            let (capture, cleanUp) = try makeCapture(defaults, input: .init(
                authorization: { .authorized }, requestAccess: { true },
                start: { _, _ in MicBuffer(rate: 16_000) }, stop: { _ in }
            ))
            defer { cleanUp() }
            try await wait { capture.setup == .installed }
            #expect(VoiceModelUpkeep(preferences: defaults).isNeeded)
            capture.prepareModel()
            try await wait { !VoiceModelUpkeep(preferences: defaults).isNeeded }
        }
    }

    // MARK: Text fitting

    @Test func warmingLeavesTheSameVerdictAsAskingLater() async {
        await VoiceTextInsertion.warmTextFitting()
        let warmed = VoiceTextInsertion.nameTaggerVerdicts[.english]
        #expect(warmed != nil)
        #expect(warmed == VoiceTextInsertion.probeNameTagger(for: .english))
    }
}
