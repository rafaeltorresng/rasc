import AppKit
import Testing
@testable import Rasc
@testable import RascCore

@MainActor
@Suite(.serialized)
struct DictateCapsuleLifecycleTests {
    @Test func hidingTheCapsuleOrdersThePanelOutAfterTheFade() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let capture = fixture.capture()
        let windows = VoiceCaptureWindows(capture: capture)
        windows.showStatus()
        let status = try #require(windows.status)
        #expect(status.isVisible)
        windows.hideStatus()
        try await wait { !status.isVisible }
        #expect(!status.isVisible)
    }

    @Test func toggleAndLongHoldSayWhenNothingWasHeard() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let capture = fixture.capture(presentWindows: true, audible: false)
        defer { capture.cancel() }
        capture.setDictationDelivery(.clipboard)
        capture.setStandaloneKeepsHistory(false)

        #expect(capture.enabled)
        try await waitUntilDictationCanStart()
        capture.activate(intent: .dictate, fromShortcut: true)
        try await wait(for: capture) { capture.phase != .idle }
        try await wait(for: capture) {
            switch capture.phase {
            case .listening, .issue: true
            default: false
            }
        }
        #expect(capture.phase == .listening)
        try await wait(for: capture) { Self.visibleVoiceCapsule() }
        capture.finish()
        try await wait(for: capture) { capture.phase == .issue(.noSpeech) && Self.visibleVoiceCapsule() }

        capture.cancel()
        try await wait(for: capture) { capture.phase == .idle && !Self.visibleVoiceCapsule() }

        let shortPress = ContinuousClock.now
        try await press(capture, at: shortPress)
        capture.shortcutReleased(at: shortPress.advanced(by: .milliseconds(600)))
        try await wait(for: capture) { capture.phase == .idle && !Self.visibleVoiceCapsule() }

        let longPress = ContinuousClock.now
        try await press(capture, at: longPress)
        try await wait(for: capture) { capture.recordingElapsedSeconds >= 3 }
        capture.shortcutReleased(at: longPress.advanced(by: .seconds(4)))
        try await wait(for: capture) { capture.phase == .issue(.noSpeech) && Self.visibleVoiceCapsule() }
        #expect(VoiceHUDPresentation.title(
            phase: capture.phase,
            intent: .dictate,
            showsConfirmation: false,
            confirmCancelDurationSeconds: 0,
            interruptionReason: .none,
            lastFallbackReason: nil,
            hasAccessibilityAccess: true,
            fallbackNeedsCopy: false,
            accessibilitySetupGuidance: false,
            awaitingMicrophonePermission: false
        ) == "No speech heard")
    }

    @Test func pushToTalkAndToggleBothInsertThenTheCapsuleLeaves() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let capture = fixture.capture(presentWindows: true, pasteboard: pasteboard)
        defer { capture.cancel() }
        capture.setDictationDelivery(.clipboard)
        capture.setStandaloneKeepsHistory(false)

        try await waitUntilDictationCanStart()
        capture.activate(intent: .dictate, fromShortcut: true)
        try await wait(for: capture) { capture.phase == .listening && Self.visibleVoiceCapsule() }
        capture.finish()
        try await wait(for: capture) { capture.phase == .copied && Self.visibleVoiceCapsule() }
        try await wait(for: capture) { capture.phase == .idle && !Self.visibleVoiceCapsule() }

        let pressed = ContinuousClock.now
        try await press(capture, at: pressed)
        capture.shortcutReleased(at: pressed.advanced(by: .milliseconds(800)))
        try await wait(for: capture) { capture.phase == .copied && Self.visibleVoiceCapsule() }
        #expect(pasteboard.string(forType: .string) == "Hello.")
        try await wait(for: capture) { capture.phase == .idle && !Self.visibleVoiceCapsule() }

        try await wait(for: capture) {
            if capture.phase == .idle { capture.activate(intent: .dictate, fromShortcut: true) }
            return capture.phase == .listening && Self.visibleVoiceCapsule()
        }
    }

    @Test func microphoneFailureKeepsTheDictateCapsuleVisible() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        fixture.defaults.set(true, forKey: VoiceCapture.preferenceKey)
        let failing = VoiceCapture(
            preferences: fixture.defaults,
            supported: true,
            input: .init(
                authorization: { .authorized },
                requestAccess: { true },
                start: { _, _ in throw VoiceAudioIssue.noInput },
                stop: { _ in }
            ),
            presentWindows: true,
            speech: .init(
                assetsAvailable: { true },
                prepare: {},
                transcribe: { _, ready in await ready(); return "Hello." },
                release: {}
            ),
            issueDismissDelay: .seconds(60),
            pasteboard: fixture.pasteboard
        )
        failing.connect(repository: fixture.repository)
        defer { failing.cancel() }
        try await waitUntilDictationCanStart()
        failing.activate(intent: .dictate, fromShortcut: true)
        try await wait(for: failing) { failing.phase == .issue(.microphone) && Self.visibleVoiceCapsule() }
    }

    @Test func cancellingASilentToggleDictationHidesTheCapsule() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let capture = fixture.capture(presentWindows: true, audible: false)
        defer { capture.cancel() }
        try await waitUntilDictationCanStart()
        capture.activate(intent: .dictate, fromShortcut: true)
        try await wait(for: capture) { capture.phase == .listening && Self.voiceCapsule()?.isVisible == true }
        capture.finish()
        try await wait(for: capture) { capture.phase == .issue(.noSpeech) }
        #expect(Self.voiceCapsule()?.isVisible == true)
        capture.cancel()
        try await wait(for: capture) { capture.phase == .idle }
        try await wait(for: capture) { Self.voiceCapsule()?.isVisible != true }
        #expect(Self.voiceCapsule()?.alphaValue == 1 || Self.voiceCapsule() == nil)
    }

    /// Presses until Rasc listens. Two presses within 180 ms count as one, and without the closing
    /// animation (Reduce Motion, as on the test servers) the last dictation can be that recent.
    private func press(_ capture: VoiceCapture, at instant: ContinuousClock.Instant) async throws {
        try await wait(for: capture) {
            if capture.phase == .idle { capture.shortcutPressed(intent: .dictate, at: instant) }
            return capture.phase == .listening && Self.visibleVoiceCapsule()
        }
    }

    /// Other window tests in the full suite can leave a sheet up; Dictate then refuses to start.
    private func waitUntilDictationCanStart() async throws {
        try await wait {
            NSApp.modalWindow == nil && NSApp.keyWindow?.attachedSheet == nil
        }
    }

    private static func visibleVoiceCapsule() -> Bool {
        NSApp.windows.contains { $0.isVisible && $0.level == .screenSaver && $0.title == String(localized: "Voice") }
    }

    private static func voiceCapsule() -> NSWindow? {
        NSApp.windows.first { $0.level == .screenSaver && $0.title == String(localized: "Voice") && $0.isVisible }
            ?? NSApp.windows.first { $0.level == .screenSaver && $0.title == String(localized: "Voice") }
    }

    private func wait(until predicate: () -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(60))
        while !predicate(), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(8))
        }
        try #require(predicate(), "Timed out waiting for the capsule state")
    }

    private func wait(
        for capture: VoiceCapture,
        until predicate: () -> Bool
    ) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(60))
        while !predicate(), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(8))
        }
        try #require(
            predicate(),
            "Timed out in \(capture.phase), elapsed \(capture.recordingElapsedSeconds)s, capsule visible: \(Self.visibleVoiceCapsule())"
        )
    }

    private struct Fixture {
        let directory: URL
        let repository: NoteRepository
        let microphone = FeedingMicrophone()
        let pasteboard = NSPasteboard.withUniqueName()
        let suite = "DictateCapsuleLifecycleTests.\(UUID())"
        var defaults: UserDefaults { UserDefaults(suiteName: suite)! }

        init() throws {
            _ = NSApplication.shared
            directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            repository = try NoteRepository(databaseURL: directory.appending(path: "rasc.sqlite"))
        }

        func cleanUp() {
            pasteboard.releaseGlobally()
            try? repository.closeForTesting()
            UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: directory)
        }

        @MainActor
        func capture(
            presentWindows: Bool = false,
            audible: Bool = true,
            pasteboard: NSPasteboard? = nil
        ) -> VoiceCapture {
            defaults.set(true, forKey: VoiceCapture.preferenceKey)
            let capture = VoiceCapture(
                preferences: defaults,
                supported: true,
                input: microphone.input(audible: audible),
                presentWindows: presentWindows,
                speech: .init(
                    assetsAvailable: { true },
                    prepare: {},
                    transcribe: { _, ready in await ready(); return "Hello." },
                    release: {}
                ),
                issueDismissDelay: .seconds(60),
                pasteboard: pasteboard ?? self.pasteboard
            )
            capture.connect(repository: repository)
            return capture
        }
    }
}

/// Keeps sending samples for as long as the capture is open, so a hold of several
/// seconds is not mistaken for a microphone that stopped.
private final class FeedingMicrophone: @unchecked Sendable {
    private let lock = NSLock()
    private var running = false

    func input(audible: Bool) -> VoiceCapture.Input {
        .init(
            authorization: { .authorized },
            requestAccess: { true },
            start: { [self] _, _ in start(audible: audible) },
            stop: { [self] _ in lock.withLock { running = false } }
        )
    }

    private func start(audible: Bool) -> MicBuffer {
        let buffer = MicBuffer(rate: 16_000)
        lock.withLock { running = true }
        let sample: Float = audible ? 0.05 : 0
        // The first block has to be there before the capture decides the microphone opened.
        Array(repeating: sample, count: 1600).withUnsafeBufferPointer { buffer.append($0) }
        Task.detached { [self] in
            var frame = 1600
            let started = ContinuousClock.now
            while lock.withLock({ running }) {
                let chunk = Array(repeating: sample, count: 320)
                chunk.withUnsafeBufferPointer { buffer.append($0) }
                frame += 320
                try? await Task.sleep(until: started.advanced(by: .milliseconds((frame - 1600) / 16)))
            }
        }
        return buffer
    }
}
