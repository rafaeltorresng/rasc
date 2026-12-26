import AVFoundation
import Foundation
import Testing
@testable import Rasc

@Suite(.serialized) @MainActor
struct VoiceModelDownloadTests {
    // MARK: Reasons

    @Test func everyFailureSaysWhyInPlainWords() {
        let offline = VoiceModelProblem(downloadError: URLError(.notConnectedToInternet))
        #expect(offline == .connection)
        // Errors from the helper cross XPC as plain NSErrors.
        #expect(VoiceModelProblem(downloadError: NSError(domain: NSURLErrorDomain, code: NSURLErrorTimedOut)) == .connection)
        #expect(VoiceModelProblem(downloadError: NSError(domain: "app.rasc.VoiceModelDownloader", code: 2)) == .download)
        #expect(VoiceModelProblem(downloadError: VoiceModelFile.NotEnoughSpace(needed: 852_304_885)) == .space(needed: 852_304_885))
        #expect(VoiceModelProblem(prepareError: VoiceModel.PreparationError.lowDiskSpace) == .space(needed: 1_000_000_000))
        #expect(VoiceModelProblem(prepareError: VoiceModel.PreparationError.unavailable) == .load)
        #expect(VoiceModelProblem(importError: VoiceModelAssets.Issue.invalid) == .folder)

        let all: [VoiceModelProblem] = [.connection, .download, .space(needed: 852_304_885), .load, .folder]
        #expect(Set(all.map(\.message)).count == all.count)
        #expect(all.filter { !$0.setup.isProblem }.isEmpty)
        #expect(VoiceModelProblem.space(needed: 852_304_885).message.contains("900 MB"))
        #expect(VoiceModelSize.roundedUp(1_504_609_770) == "\(1.6.formatted()) GB")
        #expect(VoiceModelSize.roundedUp(1_000_000_000) == "1 GB")
        #expect(VoiceModelSize.text(652_304_885) == "652 MB")
    }

    // MARK: Time left

    @Test func timeLeftWaitsForEvidenceAndIgnoresWhatWasAlreadyHere() throws {
        let start = ContinuousClock.now
        var pace = VoiceDownloadPace()
        pace.record(300_000_000, at: start)
        #expect(pace.secondsLeft(of: 652_000_000) == nil)
        for second in 1...10 { pace.record(300_000_000 + Int64(second) * 2_000_000, at: start + .seconds(second)) }
        let left = try #require(pace.secondsLeft(of: 652_000_000))
        #expect(abs(left - 166) < 1)
        #expect(VoiceDownloadPace.text(seconds: left) == "about 3 min left")
        #expect(VoiceDownloadPace.text(seconds: 40) == "less than a minute left")
        #expect(VoiceDownloadPace.text(seconds: 7_300) == "about 3 hours left")

        // A cached file arrives at once; it must not promise a fast finish.
        pace.record(600_000_000, at: start + .seconds(11))
        #expect(pace.secondsLeft(of: 652_000_000) == nil)
    }

    // MARK: Resuming

    @Test func droppedDownloadResumesByItselfWhenTheNetworkReturns() async throws {
        let model = FakeModel(failures: [URLError(.networkConnectionLost)])
        let capture = makeCapture(model)
        try await wait { capture.setup == .missing }
        capture.downloadModel()
        try await wait { capture.modelProblem == .connection }
        #expect(capture.setup == .downloadFailed)
        #expect(capture.modelMenuTitle == "Speech model: waiting for the internet")
        #expect(model.attempts == 1)

        model.networkReturns()
        try await wait { capture.setup == .installed && model.prepares == 1 }
        #expect(model.attempts == 2)
        #expect(capture.modelProblem == nil)
    }

    @Test func cancellingWhileWaitingStopsTheDownloadForGood() async throws {
        let model = FakeModel(failures: [URLError(.networkConnectionLost)])
        let capture = makeCapture(model)
        try await wait { capture.setup == .missing }
        capture.downloadModel()
        try await wait { capture.modelProblem == .connection }
        capture.cancelModelDownload()
        #expect(capture.setup == .missing)
        model.networkReturns()
        try await Task.sleep(for: .milliseconds(300))
        #expect(model.attempts == 1)
        #expect(capture.setup == .missing)
    }

    @Test func aServerErrorDoesNotRetryByItself() async throws {
        let model = FakeModel(failures: [NSError(domain: "app.rasc.VoiceModelDownloader", code: 2)])
        let capture = makeCapture(model)
        try await wait { capture.setup == .missing }
        model.networkReturns()
        capture.downloadModel()
        try await wait { capture.modelProblem == .download }
        try await Task.sleep(for: .milliseconds(300))
        #expect(model.attempts == 1)

        // Retry is the same call everywhere.
        capture.enableAndDownloadIfMissing()
        try await wait { capture.setup == .installed }
    }

    @Test func givesUpAfterRepeatedDropsWithoutProgress() async throws {
        let model = FakeModel(failures: Array(repeating: URLError(.timedOut), count: 20))
        let capture = makeCapture(model)
        try await wait { capture.setup == .missing }
        model.networkReturns()
        capture.downloadModel()
        try await wait { capture.modelProblem == .download }
        #expect(model.attempts == VoiceModelNetwork.maximumAttempts + 1)
    }

    // MARK: Ready notice

    @Test func readyIsToldOncePerDownloadAndWaitsForAMeeting() async throws {
        let model = FakeModel()
        let capture = makeCapture(model)
        var notices = 0
        var meeting = true
        capture.onModelReady = { notices += 1 }
        capture.isMeetingActive = { meeting }
        try await wait { capture.setup == .missing }
        capture.downloadModel()
        try await wait { capture.setup == .installed && model.prepares == 1 }
        try await Task.sleep(for: .milliseconds(700))
        #expect(notices == 0)
        meeting = false
        try await wait { notices == 1 }

        // Waking the model again is not news.
        capture.prepareModel()
        try await wait { model.prepares == 2 && capture.setup == .installed }
        try await Task.sleep(for: .milliseconds(700))
        #expect(notices == 1)
    }

    @Test func modelThatWasAlreadyHereIsNotNews() async throws {
        let model = FakeModel(isInstalled: true)
        let capture = makeCapture(model)
        var notices = 0
        capture.onModelReady = { notices += 1 }
        try await wait { capture.setup == .installed && model.prepares >= 1 }
        try await Task.sleep(for: .milliseconds(300))
        #expect(notices == 0)
    }

    @Test func readyNoticeNamesTheShortcutOnlyWhenItWorks() {
        #expect(VoiceReadyNotice.label(dictate: .modifier(.option), isTrusted: true) == "Dictate is ready · tap ⌥")
        #expect(VoiceReadyNotice.label(dictate: .modifier(.option), isTrusted: false) == "Voice is ready")
        #expect(VoiceReadyNotice.label(dictate: nil, isTrusted: true) == "Voice is ready")
        #expect(NotchSurfaceOwner.allCases.last == .notice)
    }

    // MARK: Helpers

    private func makeCapture(_ model: FakeModel) -> VoiceCapture {
        let suite = "VoiceModelDownloadTests.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.set(true, forKey: VoiceCapture.preferenceKey)
        let capture = VoiceCapture(
            preferences: defaults,
            supported: true,
            input: .init(
                authorization: { .notDetermined }, requestAccess: { false },
                start: { _, _ in MicBuffer(rate: 16_000) }, stop: { _ in }
            ),
            presentWindows: false,
            speech: .init(
                assetsAvailable: { model.isInstalled },
                hasInstalledAssets: { model.isInstalled },
                downloadSizeBytes: { 1_000 },
                download: { _ in try model.download() },
                waitForNetwork: { _ in await model.waitForNetwork() },
                prepare: { model.prepare() },
                transcribe: { _, _ in "" },
                release: {}
            ),
            accessibilityTrusted: { false }
        )
        defaults.removePersistentDomain(forName: suite)
        capture.checkSetup(prepare: true)
        return capture
    }

    private func wait(
        until predicate: () -> Bool, sourceLocation: SourceLocation = #_sourceLocation
    ) async throws {
        let deadline = ContinuousClock.now + .seconds(60)
        while !predicate(), ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(8)) }
        try #require(predicate(), "Timed out waiting for the state", sourceLocation: sourceLocation)
    }
}

private final class FakeModel: @unchecked Sendable {
    private let lock = NSLock()
    private var failures: [any Error]
    private var _attempts = 0
    private var _prepares = 0
    private var _isInstalled: Bool
    private var isOnline = false

    init(failures: [any Error] = [], isInstalled: Bool = false) {
        self.failures = failures
        _isInstalled = isInstalled
    }

    var attempts: Int { lock.withLock { _attempts } }
    var prepares: Int { lock.withLock { _prepares } }
    var isInstalled: Bool { lock.withLock { _isInstalled } }

    func networkReturns() { lock.withLock { isOnline = true } }
    func prepare() { lock.withLock { _prepares += 1 } }

    func waitForNetwork() async {
        while !Task.isCancelled, !lock.withLock({ isOnline }) { try? await Task.sleep(for: .milliseconds(8)) }
    }

    func download() throws {
        try lock.withLock {
            _attempts += 1
            if !failures.isEmpty { throw failures.removeFirst() }
            _isInstalled = true
        }
    }
}
