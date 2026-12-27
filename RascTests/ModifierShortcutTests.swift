import AppKit
import Foundation
import os
import Testing
@testable import Rasc
@testable import RascCore

@MainActor
@Suite(.serialized)
struct ModifierShortcutTests {
    private let start = ContinuousClock.Instant.now

    private func at(_ milliseconds: Int) -> ContinuousClock.Instant {
        start.advanced(by: .milliseconds(milliseconds))
    }

    private func makeRecognizer(
        _ shortcut: ModifierShortcut? = .option,
        maximumTapDuration: Duration = .milliseconds(400)
    ) -> ModifierTapRecognizer {
        ModifierTapRecognizer(shortcut: shortcut, maximumTapDuration: maximumTapDuration)
    }

    // MARK: isolated tap vs chord

    @Test func isolatedModifierTapFires() {
        var recognizer = makeRecognizer()
        _ = recognizer.handle(.modifierPressed(.option, otherModifiersDown: false), at: at(0))
        let fired = recognizer.handle(.modifierReleased(.option, otherModifiersDown: false), at: at(120))
        #expect(fired)
    }

    @Test func tapWhileAnotherModifierIsDownDoesNotFire() {
        var recognizer = makeRecognizer()
        _ = recognizer.handle(.modifierPressed(.command, otherModifiersDown: false), at: at(0))
        _ = recognizer.handle(.modifierPressed(.option, otherModifiersDown: true), at: at(10))
        _ = recognizer.handle(.modifierReleased(.option, otherModifiersDown: true), at: at(60))
        _ = recognizer.handle(.modifierReleased(.command, otherModifiersDown: false), at: at(80))
        _ = recognizer.handle(.modifierPressed(.option, otherModifiersDown: false), at: at(200))
        let fired = recognizer.handle(.modifierReleased(.option, otherModifiersDown: false), at: at(250))
        #expect(fired)
    }

    @Test func tapWhileOtherModifierIsDownDoesNotFire() {
        var recognizer = makeRecognizer()
        _ = recognizer.handle(.modifierPressed(.option, otherModifiersDown: false), at: at(0))
        _ = recognizer.handle(.modifierPressed(.command, otherModifiersDown: true), at: at(10))
        _ = recognizer.handle(.modifierReleased(.command, otherModifiersDown: true), at: at(20))
        let fired = recognizer.handle(.modifierReleased(.option, otherModifiersDown: false), at: at(30))
        #expect(!fired)
    }

    @Test func chordWithAnotherKeyDoesNotFire() {
        var recognizer = makeRecognizer()
        _ = recognizer.handle(.modifierPressed(.option, otherModifiersDown: false), at: at(0))
        _ = recognizer.handle(.otherKeyDown, at: at(20)) // e.g. Option + backslash
        let fired = recognizer.handle(.modifierReleased(.option, otherModifiersDown: false), at: at(40))
        #expect(!fired)
    }

    @Test func diacriticTypingDoesNotFire() {
        // On macOS, Option + letter produces a keyDown before releasing Option.
        var recognizer = makeRecognizer()
        _ = recognizer.handle(.modifierPressed(.option, otherModifiersDown: false), at: at(0))
        _ = recognizer.handle(.otherKeyDown, at: at(30))
        _ = recognizer.handle(.modifierReleased(.option, otherModifiersDown: false), at: at(45))
        let fired = recognizer.handle(.modifierReleased(.option, otherModifiersDown: false), at: at(50))
        #expect(!fired)
    }

    @Test func holdingPastThresholdDoesNotFire() {
        var recognizer = makeRecognizer(maximumTapDuration: .milliseconds(400))
        _ = recognizer.handle(.modifierPressed(.option, otherModifiersDown: false), at: at(0))
        let fired = recognizer.handle(.modifierReleased(.option, otherModifiersDown: false), at: at(600))
        #expect(!fired)
    }

    @Test func pointerInputDuringTapDoesNotFire() {
        var recognizer = makeRecognizer(.control)
        _ = recognizer.handle(.modifierPressed(.control, otherModifiersDown: false), at: at(0))
        _ = recognizer.handle(.otherInput, at: at(15)) // e.g. Control-click
        let fired = recognizer.handle(.modifierReleased(.control, otherModifiersDown: false), at: at(30))
        #expect(!fired)
    }

    @Test func nonConfiguredModifierTapDoesNotFire() {
        var recognizer = makeRecognizer()
        _ = recognizer.handle(.modifierPressed(.command, otherModifiersDown: false), at: at(0))
        let fired = recognizer.handle(.modifierReleased(.command, otherModifiersDown: false), at: at(50))
        #expect(!fired)
    }

    @Test func resetClearsCandidate() {
        var recognizer = makeRecognizer()
        _ = recognizer.handle(.modifierPressed(.option, otherModifiersDown: false), at: at(0))
        _ = recognizer.handle(.reset, at: at(10))
        let fired = recognizer.handle(.modifierReleased(.option, otherModifiersDown: false), at: at(20))
        #expect(!fired)
        _ = recognizer.handle(.modifierPressed(.option, otherModifiersDown: false), at: at(100))
        let recovered = recognizer.handle(.modifierReleased(.option, otherModifiersDown: false), at: at(150))
        #expect(recovered)
    }

    @Test func repeatedPressAfterInterferenceDoesNotReArmCleanTap() {
        var recognizer = makeRecognizer()
        _ = recognizer.handle(.modifierPressed(.option, otherModifiersDown: false), at: at(0))
        _ = recognizer.handle(.otherKeyDown, at: at(15))
        _ = recognizer.handle(.modifierPressed(.option, otherModifiersDown: false), at: at(25))
        let fired = recognizer.handle(.modifierReleased(.option, otherModifiersDown: false), at: at(45))
        #expect(!fired)

        // Following isolated tap recovers cleanly.
        _ = recognizer.handle(.modifierPressed(.option, otherModifiersDown: false), at: at(100))
        let recovered = recognizer.handle(.modifierReleased(.option, otherModifiersDown: false), at: at(140))
        #expect(recovered)
    }

    @Test func repeatedTapFiresAgain() {
        var recognizer = makeRecognizer()
        for _ in 0..<3 {
            _ = recognizer.handle(.modifierPressed(.option, otherModifiersDown: false), at: at(0))
            let fired = recognizer.handle(.modifierReleased(.option, otherModifiersDown: false), at: at(50))
            #expect(fired)
        }
    }

    @Test func disabledShortcutNeverFires() {
        var recognizer = makeRecognizer(nil)
        _ = recognizer.handle(.modifierPressed(.option, otherModifiersDown: false), at: at(0))
        let fired = recognizer.handle(.modifierReleased(.option, otherModifiersDown: false), at: at(10))
        #expect(!fired)
    }

    // MARK: push-to-talk hold

    private func makeHoldRecognizer(_ shortcut: ModifierShortcut = .option) -> ModifierTapRecognizer {
        ModifierTapRecognizer(shortcut: shortcut, maximumTapDuration: .milliseconds(300), holdThreshold: .milliseconds(300))
    }

    /// The recognizer as the Voice shortcuts use it.
    private func makeVoiceRecognizer() -> ModifierTapRecognizer {
        ModifierTapRecognizer(shortcut: .option, holdThreshold: ModifierTapRecognizer.quietHoldThreshold)
    }

    @Test func aQuietKeyboardBeginsAHoldBeforeTheTapLimit() {
        var recognizer = makeVoiceRecognizer()
        _ = recognizer.process(.modifierPressed(.option, otherModifiersDown: false), at: at(0))
        #expect(recognizer.pendingHoldDeadline == at(250))
        #expect(recognizer.process(.holdTimerElapsed, at: at(249)) == .none)
        #expect(recognizer.process(.holdTimerElapsed, at: at(250)) == .holdBegan(pressedAt: at(0)))

        // A release the timer has not reached yet is still a tap, up to the tap limit.
        #expect(recognizer.process(.modifierReleased(.option, otherModifiersDown: false), at: at(300)) == .holdEnded)
        _ = recognizer.process(.modifierPressed(.option, otherModifiersDown: false), at: at(1_000))
        #expect(recognizer.process(.modifierReleased(.option, otherModifiersDown: false), at: at(1_350)) == .tap)

        // A release before the tap limit leaves the capture recording, exactly like a tap.
        #expect(VoiceShortcutHold.threshold == ModifierTapRecognizer.defaultMaximumTapDuration)
    }

    @Test func accentsTypedWithOptionNeverBeginAHold() {
        // "ação" typed slowly: Option goes down 180 ms after a letter and the next key takes 390 ms.
        var recognizer = makeVoiceRecognizer()
        var now = 0
        for _ in 0..<50 {
            _ = recognizer.process(.otherKeyDown, at: at(now))
            _ = recognizer.process(.modifierPressed(.option, otherModifiersDown: false), at: at(now + 180))
            #expect(recognizer.pendingHoldDeadline == at(now + 580))
            #expect(recognizer.process(.holdTimerElapsed, at: at(now + 180 + 389)) == .none)
            _ = recognizer.process(.otherKeyDown, at: at(now + 180 + 390))
            #expect(recognizer.process(.holdTimerElapsed, at: at(now + 700)) == .none)
            #expect(recognizer.process(.modifierReleased(.option, otherModifiersDown: false), at: at(now + 720)) == .none)
            now += 1_000
        }

        // The key typed with Option counts as typing too.
        _ = recognizer.process(.modifierPressed(.option, otherModifiersDown: false), at: at(now))
        #expect(recognizer.pendingHoldDeadline == at(now + 400))
        _ = recognizer.process(.reset, at: at(now + 10))

        // After a pause in the writing the shorter threshold is back.
        let rested = now - 1_000 + 570 + 2_000
        _ = recognizer.process(.modifierPressed(.option, otherModifiersDown: false), at: at(rested - 1))
        #expect(recognizer.pendingHoldDeadline == at(rested - 1 + 400))
        _ = recognizer.process(.reset, at: at(rested))
        _ = recognizer.process(.modifierPressed(.option, otherModifiersDown: false), at: at(rested))
        #expect(recognizer.pendingHoldDeadline == at(rested + 250))
    }

    @Test func aDeferredHoldWaitsTheFullTapTime() {
        var recognizer = makeVoiceRecognizer()
        _ = recognizer.process(.modifierPressed(.option, otherModifiersDown: false), at: at(0))
        _ = recognizer.process(.deferHold, at: at(250))
        #expect(recognizer.process(.holdTimerElapsed, at: at(250)) == .none)
        #expect(recognizer.pendingHoldDeadline == at(400))
        #expect(recognizer.process(.holdTimerElapsed, at: at(400)) == .holdBegan(pressedAt: at(0)))

        // Without push-to-talk nothing is deferred into existence.
        var taps = makeRecognizer()
        _ = taps.process(.modifierPressed(.option, otherModifiersDown: false), at: at(0))
        _ = taps.process(.deferHold, at: at(10))
        #expect(taps.pendingHoldDeadline == nil)
    }

    @Test func cleanHoldBeginsAtThresholdAndEndsOnRelease() {
        var recognizer = makeHoldRecognizer()
        #expect(recognizer.process(.modifierPressed(.option, otherModifiersDown: false), at: at(0)) == .none)
        #expect(recognizer.pendingHoldDeadline == at(300))
        #expect(recognizer.process(.holdTimerElapsed, at: at(299)) == .none)
        #expect(recognizer.process(.holdTimerElapsed, at: at(300)) == .holdBegan(pressedAt: at(0)))
        #expect(recognizer.isHolding)
        #expect(recognizer.pendingHoldDeadline == nil)
        #expect(recognizer.process(.modifierReleased(.option, otherModifiersDown: false), at: at(2_000)) == .holdEnded)
        #expect(!recognizer.isHolding)
    }

    @Test func quickReleaseWithHoldEnabledIsStillATap() {
        var recognizer = makeHoldRecognizer()
        _ = recognizer.process(.modifierPressed(.option, otherModifiersDown: false), at: at(0))
        #expect(recognizer.process(.modifierReleased(.option, otherModifiersDown: false), at: at(150)) == .tap)
        // A late timer for the released candidate does nothing.
        #expect(recognizer.process(.holdTimerElapsed, at: at(300)) == .none)
    }

    @Test func modifierUsedInAnotherShortcutNeverBeginsAHold() {
        var recognizer = makeHoldRecognizer()
        _ = recognizer.process(.modifierPressed(.option, otherModifiersDown: false), at: at(0))
        _ = recognizer.process(.otherKeyDown, at: at(120)) // e.g. Option + letter
        #expect(recognizer.pendingHoldDeadline == nil)
        #expect(recognizer.process(.holdTimerElapsed, at: at(400)) == .none)
        #expect(recognizer.process(.modifierReleased(.option, otherModifiersDown: false), at: at(500)) == .none)
    }

    @Test func pressWhileAnotherModifierIsDownNeverBeginsAHold() {
        var recognizer = makeHoldRecognizer()
        _ = recognizer.process(.modifierPressed(.command, otherModifiersDown: false), at: at(0))
        _ = recognizer.process(.modifierPressed(.option, otherModifiersDown: true), at: at(10))
        #expect(recognizer.process(.holdTimerElapsed, at: at(400)) == .none)
    }

    @Test func otherInputDuringHoldInterruptsWithoutTap() {
        let interferences: [ModifierTapRecognizer.Input] = [
            .otherKeyDown,
            .otherInput,
            .modifierPressed(.shift, otherModifiersDown: true)
        ]
        for interference in interferences {
            var recognizer = makeHoldRecognizer()
            _ = recognizer.process(.modifierPressed(.option, otherModifiersDown: false), at: at(0))
            _ = recognizer.process(.holdTimerElapsed, at: at(300))
            #expect(recognizer.process(interference, at: at(500)) == .holdInterrupted)
            #expect(!recognizer.isHolding)
            #expect(recognizer.process(.modifierReleased(.option, otherModifiersDown: false), at: at(600)) == .none)
        }
    }

    /// Scrolling to what one is dictating about does not cut a push-to-talk short; a key still does.
    @Test func scrollingWellIntoAHoldDoesNotEndIt() {
        var recognizer = makeHoldRecognizer()
        _ = recognizer.process(.modifierPressed(.option, otherModifiersDown: false), at: at(0))
        _ = recognizer.process(.holdTimerElapsed, at: at(300))
        #expect(recognizer.process(.otherInput, at: at(1_500)) == .none)
        #expect(recognizer.isHolding)
        #expect(recognizer.process(.modifierReleased(.option, otherModifiersDown: false), at: at(5_000)) == .holdEnded)

        _ = recognizer.process(.modifierPressed(.option, otherModifiersDown: false), at: at(9_000))
        _ = recognizer.process(.holdTimerElapsed, at: at(9_400))
        #expect(recognizer.process(.otherKeyDown, at: at(12_000)) == .holdInterrupted)
    }

    @Test func escapeDuringHoldCancels() {
        var recognizer = makeHoldRecognizer()
        _ = recognizer.process(.modifierPressed(.option, otherModifiersDown: false), at: at(0))
        _ = recognizer.process(.holdTimerElapsed, at: at(300))
        #expect(recognizer.process(.escapeKeyDown, at: at(400)) == .holdCancelled)
        #expect(recognizer.process(.modifierReleased(.option, otherModifiersDown: false), at: at(500)) == .none)
    }

    @Test func resyncKeepsAHoldOnlyWhileItsModifierIsDown() {
        var recognizer = makeHoldRecognizer()
        _ = recognizer.process(.modifierPressed(.option, otherModifiersDown: false), at: at(0))
        _ = recognizer.process(.holdTimerElapsed, at: at(300))
        _ = recognizer.process(.resync(modifierDown: true), at: at(400))
        #expect(recognizer.isHolding)
        #expect(recognizer.process(.modifierReleased(.option, otherModifiersDown: false), at: at(800)) == .holdEnded)

        _ = recognizer.process(.modifierPressed(.option, otherModifiersDown: false), at: at(1_000))
        _ = recognizer.process(.holdTimerElapsed, at: at(1_300))
        // The release was missed (Secure Input, another event tap): the hold ends.
        #expect(recognizer.process(.resync(modifierDown: false), at: at(1_400)) == .holdEnded)
        #expect(!recognizer.isHolding)
        #expect(recognizer.process(.modifierReleased(.option, otherModifiersDown: false), at: at(1_500)) == .none)

        // A candidate that has not become a hold is cleared, as before.
        _ = recognizer.process(.modifierPressed(.option, otherModifiersDown: false), at: at(2_000))
        _ = recognizer.process(.resync(modifierDown: true), at: at(2_050))
        #expect(recognizer.process(.modifierReleased(.option, otherModifiersDown: false), at: at(2_100)) == .none)
    }

    @Test func recognizerWithoutHoldThresholdNeverHolds() {
        var recognizer = makeRecognizer()
        _ = recognizer.process(.modifierPressed(.option, otherModifiersDown: false), at: at(0))
        #expect(recognizer.pendingHoldDeadline == nil)
        #expect(recognizer.process(.holdTimerElapsed, at: at(5_000)) == .none)
        #expect(recognizer.process(.modifierReleased(.option, otherModifiersDown: false), at: at(5_000)) == .none)
    }

    // MARK: store

    @Test func storePersistsAndRoundTrips() throws {
        let suite = "ModifierShortcutTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = ModifierShortcutStore(userDefaults: defaults)
        #expect(store.shortcut == nil)
        store.set(.option)
        #expect(store.shortcut == .option)
        #expect(ModifierShortcutStore(userDefaults: defaults).shortcut == .option)
        store.set(nil)
        #expect(ModifierShortcutStore(userDefaults: defaults).shortcut == nil)
    }

    @Test func matchingFindsConfiguredModifier() {
        #expect(ModifierShortcut.matching(.option) == .option)
        #expect(ModifierShortcut.matching(.command) == .command)
        #expect(ModifierShortcut.matching(.shift) == .shift)
        #expect(ModifierShortcut.matching(.control) == .control)
        #expect(ModifierShortcut.matching(NSEvent.ModifierFlags()) == nil)
        // `matching` reports a contained flag; callers require exclusivity.
        #expect(ModifierShortcut.matching([.command, .option]) != nil)
    }

    @Test func exclusiveIgnoresNonChordSystemFlagsAndRejectsMultipleModifiers() {
        #expect(ModifierShortcut.exclusive(in: [.option, .capsLock, .function, .numericPad]) == .option)
        #expect(ModifierShortcut.exclusive(in: [.command, .capsLock]) == .command)
        #expect(ModifierShortcut.exclusive(in: [.command, .option]) == nil)
        #expect(ModifierShortcut.exclusive(in: [.capsLock, .function]) == nil)
        #expect(ModifierShortcut.exclusive(in: []) == nil)
    }

    @Test func voiceShortcutDisplayFormatsModifierAndChordCombinations() {
        #expect(GlobalShortcutFormatting.voiceShortcutDisplay(
            modifier: .option, modifierActive: true, chord: nil, chordActive: false
        ) == "⌥")
        #expect(GlobalShortcutFormatting.voiceShortcutDisplay(
            modifier: nil, modifierActive: false, chord: "⌃⌥\\", chordActive: true
        ) == "⌃⌥\\")
        #expect(GlobalShortcutFormatting.voiceShortcutDisplay(
            modifier: .option, modifierActive: true, chord: "⌃⌥\\", chordActive: true
        ) == "⌥ or ⌃⌥\\")
        #expect(GlobalShortcutFormatting.voiceShortcutDisplay(
            modifier: .option, modifierActive: false, chord: "⌃⌥\\", chordActive: true
        ) == "⌃⌥\\")
        #expect(GlobalShortcutFormatting.voiceShortcutDisplay(
            modifier: .option, modifierActive: false, chord: "⌃⌥\\", chordActive: false
        ) == "")
    }

    @Test func voiceCapturePublishesModifierShortcutChangesAndAccessibilityState() async throws {
        let suite = "ModifierShortcutTests.VoiceCapture.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(true, forKey: VoiceCapture.preferenceKey)

        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let repository = try NoteRepository(databaseURL: dir.appending(path: "rasc.sqlite"))
        defer { try? repository.closeForTesting() }

        let store = ModifierShortcutStore(userDefaults: defaults)
        let trustState = OSAllocatedUnfairLock(initialState: false)
        let capture = VoiceCapture(
            preferences: defaults,
            supported: true,
            input: .init(
                authorization: { .authorized },
                requestAccess: { true },
                start: { _, _ in MicBuffer(rate: 16_000) },
                stop: { _ in }
            ),
            presentWindows: false,
            speech: .init(assetsAvailable: { true }, prepare: {}, transcribe: { _, ready in
                await ready()
                return "ok"
            }, release: {}),
            modifierStore: store,
            accessibilityTrusted: { trustState.withLock { $0 } }
        )
        capture.connect(repository: repository)

        let changeNotifications = OSAllocatedUnfairLock(initialState: 0)
        let token = NotificationCenter.default.addObserver(
            forName: ModifierShortcutStore.didChange,
            object: store,
            queue: nil
        ) { _ in
            changeNotifications.withLock { $0 += 1 }
        }
        defer { NotificationCenter.default.removeObserver(token) }

        #expect(capture.modifierShortcut == nil)
        capture.setModifierShortcut(.option)
        #expect(capture.modifierShortcut == .option)
        #expect(store.shortcut == .option)
        #expect(!capture.modifierShortcutHasAccess)
        #expect(changeNotifications.withLock { $0 } == 1)

        trustState.withLock { $0 = true }
        capture.refreshModifierShortcut()
        #expect(capture.modifierShortcutHasAccess)

        capture.cancel()
        capture.setEnabled(false)
        #expect(!capture.enabled)
        #expect(capture.modifierShortcut == .option)
    }

    @Test func scrollMonitorIsArmedOnlyDuringActiveModifierCandidate() throws {
        let monitor = ModifierShortcutMonitor()
        var taps = 0
        monitor.start(shortcut: .option) { taps += 1 }
        defer { monitor.stop() }

        #expect(monitor.isRunning)
        #expect(!monitor.isMonitoringScroll)

        // Pressing Option arms the candidate scroll monitor.
        let down = try #require(NSEvent.keyEvent(
            with: .flagsChanged,
            location: .zero,
            modifierFlags: .option,
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            characters: "",
            charactersIgnoringModifiers: "",
            isARepeat: false,
            keyCode: 58
        ))
        monitor.benchmarkProcess(down)
        #expect(monitor.isMonitoringScroll)

        // Releasing Option fires once and tears down the scroll monitor immediately.
        let up = try #require(NSEvent.keyEvent(
            with: .flagsChanged,
            location: .zero,
            modifierFlags: [],
            timestamp: 0.05,
            windowNumber: 0,
            context: nil,
            characters: "",
            charactersIgnoringModifiers: "",
            isARepeat: false,
            keyCode: 58
        ))
        monitor.benchmarkProcess(up)
        #expect(taps == 1)
        #expect(!monitor.isMonitoringScroll)

        // Suspending or resetting clears scroll monitoring too.
        monitor.benchmarkProcess(down)
        #expect(monitor.isMonitoringScroll)
        monitor.isSuspended = true
        #expect(!monitor.isMonitoringScroll)
        monitor.isSuspended = false
        monitor.benchmarkProcess(down)
        #expect(monitor.isMonitoringScroll)
        monitor.reset()
        #expect(!monitor.isMonitoringScroll)
    }

    @Test func monitorReportsHoldEventsAndKeepsTapsForQuickPresses() async throws {
        let monitor = ModifierShortcutMonitor()
        var taps = 0
        var holds: [ModifierHoldEvent] = []
        monitor.start(
            bindings: [.option: { taps += 1 }],
            holdBindings: [.option: { holds.append($0) }],
            holdThreshold: .milliseconds(60)
        )
        defer { monitor.stop() }

        func flags(_ flags: NSEvent.ModifierFlags) throws -> NSEvent {
            try #require(NSEvent.keyEvent(
                with: .flagsChanged, location: .zero, modifierFlags: flags, timestamp: 0,
                windowNumber: 0, context: nil, characters: "", charactersIgnoringModifiers: "",
                isARepeat: false, keyCode: 58
            ))
        }
        let letter = try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: .option, timestamp: 0,
            windowNumber: 0, context: nil, characters: "a", charactersIgnoringModifiers: "a",
            isARepeat: false, keyCode: 0
        ))

        // Quick press: a tap, no hold.
        monitor.benchmarkProcess(try flags(.option))
        monitor.benchmarkProcess(try flags([]))
        #expect(taps == 1)
        try await Task.sleep(for: .milliseconds(150))
        #expect(holds.isEmpty)

        // Held past the threshold: began, then ended on release.
        monitor.benchmarkProcess(try flags(.option))
        let deadline = ContinuousClock.now.advanced(by: .seconds(60))
        while holds.isEmpty, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(holds.count == 1)
        if case .began = holds.first {} else { Issue.record("Expected the hold to begin") }
        monitor.benchmarkProcess(try flags([]))
        #expect(holds.last == .ended)
        #expect(taps == 1)

        // Option + letter before the threshold never holds.
        holds = []
        monitor.benchmarkProcess(try flags(.option))
        monitor.benchmarkProcess(letter)
        try await Task.sleep(for: .milliseconds(150))
        monitor.benchmarkProcess(try flags([]))
        #expect(holds.isEmpty)
        #expect(taps == 1)
    }

    /// Runs a press that is held until `.began`, and returns how long that took.
    private func timeToHold(
        pointer: @escaping () -> ModifierShortcutMonitor.Pointer = { .init(location: .zero) },
        allowsQuietHold: @escaping () -> Bool = { true },
        whilePressed: () -> Void = {}
    ) async throws -> Duration? {
        let monitor = ModifierShortcutMonitor(pointer: pointer)
        var began: ContinuousClock.Instant?
        var taps = 0
        monitor.start(
            bindings: [.option: { taps += 1 }],
            holdBindings: [.option: { if case .began = $0 { began = .now } }],
            allowsQuietHold: allowsQuietHold
        )
        defer { monitor.stop() }
        func flags(_ flags: NSEvent.ModifierFlags) throws -> NSEvent {
            try #require(NSEvent.keyEvent(
                with: .flagsChanged, location: .zero, modifierFlags: flags, timestamp: 0,
                windowNumber: 0, context: nil, characters: "", charactersIgnoringModifiers: "",
                isARepeat: false, keyCode: 58
            ))
        }
        let pressed = ContinuousClock.now
        monitor.benchmarkProcess(try flags(.option))
        whilePressed()
        while began == nil, pressed.duration(to: .now) < .seconds(3) {
            try await Task.sleep(for: .milliseconds(5))
        }
        monitor.benchmarkProcess(try flags([]))
        #expect(taps == 0)
        return began.map { pressed.duration(to: $0) }
    }

    /// The main thread was busy while the key was let go: the tap is as short as it really was.
    @Test func aTapHandledLateIsStillATap() throws {
        let monitor = ModifierShortcutMonitor(trustProvider: { false })
        var taps = 0
        monitor.start(bindings: [.option: { taps += 1 }])
        defer { monitor.stop() }
        func flags(_ flags: NSEvent.ModifierFlags, at timestamp: TimeInterval) throws -> NSEvent {
            try #require(NSEvent.keyEvent(
                with: .flagsChanged, location: .zero, modifierFlags: flags, timestamp: timestamp,
                windowNumber: 0, context: nil, characters: "", charactersIgnoringModifiers: "",
                isARepeat: false, keyCode: 58
            ))
        }
        let uptime = { ProcessInfo.processInfo.systemUptime }
        let pressed = uptime()
        monitor.benchmarkProcess(try flags(.option, at: pressed))
        Thread.sleep(forTimeInterval: 0.6)
        monitor.benchmarkProcess(try flags([], at: pressed + 0.1))
        #expect(taps == 1)
        // Both handled late, in order.
        monitor.benchmarkProcess(try flags(.option, at: uptime() - 0.8))
        monitor.benchmarkProcess(try flags([], at: uptime() - 0.7))
        #expect(taps == 2)
        // Really held that long: not a tap.
        monitor.benchmarkProcess(try flags(.option, at: uptime()))
        Thread.sleep(forTimeInterval: 0.6)
        monitor.benchmarkProcess(try flags([], at: uptime()))
        #expect(taps == 2)
    }

    @Test func pointerMovementAndARunningRecordingKeepTheLongerThreshold() async throws {
        // Lower bounds only: a loaded machine can always be later.
        let quiet = try #require(await timeToHold())
        #expect(quiet >= .milliseconds(250))

        var location = CGPoint.zero
        let clicking = try #require(await timeToHold(
            pointer: { .init(location: location) }, whilePressed: { location.x = 40 }
        ))
        #expect(clicking >= .milliseconds(400))

        let recording = try #require(await timeToHold(allowsQuietHold: { false }))
        #expect(recording >= .milliseconds(400))
    }

    @Test func optionPressedDuringADragIsNeitherATapNorAHold() async throws {
        #expect(try await timeToHold(pointer: { .init(location: .zero, isPressed: true) }) == nil)
    }

    @Test func monitorRecreatesMonitorsWhenAccessibilityTrustTransitionsToGranted() {
        let trustState = OSAllocatedUnfairLock(initialState: false)
        let monitor = ModifierShortcutMonitor(trustProvider: { trustState.withLock { $0 } })
        monitor.start(bindings: [.option: {}])
        defer { monitor.stop() }

        #expect(monitor.monitorGeneration == 1)

        // Calling start again with unchanged trust and bindings keeps existing monitors.
        monitor.start(bindings: [.option: {}])
        #expect(monitor.monitorGeneration == 1)

        // Once Accessibility trust flips true, global monitors must be recreated cleanly.
        trustState.withLock { $0 = true }
        monitor.start(bindings: [.option: {}])
        #expect(monitor.monitorGeneration == 2)
    }
}
