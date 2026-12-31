import AppKit
import AVFoundation
import Foundation
import RascCore
import Testing
@testable import Rasc

/// The accurate and the light model: which one reads, and what happens while one is not here.
@MainActor
@Suite(.serialized)
struct VoiceReaderTests {
    @Test func theAccurateModelIsTheOneUnlessThePersonChoosesTheOther() async throws {
        let bench = try Bench(accurate: true, light: true)
        defer { bench.cleanUp() }
        #expect(bench.capture.chosenReader == .recommended)
        #expect(try await bench.dictate() == "Accurate words.")
        bench.capture.choose(.light)
        #expect(try await bench.dictate() == "Light words.")
        #expect(bench.models.calls == ["accurate", "light"])
        #expect(VoiceReader.stored(in: bench.defaults) == .light)
    }

    @Test func whatTheLightModelReadsShowsWhileThePersonSpeaks() async throws {
        let bench = try Bench(accurate: false, light: true, chosen: .light)
        defer { bench.cleanUp() }
        bench.capture.activate(intent: .dictate)
        try await wait { bench.capture.livePartial == "Light so far" }
        bench.capture.cancel()
        try await wait { bench.models.forgotten == 1 }
    }

    @Test func theOldModelReadsUntilTheNewOneArrives() async throws {
        let bench = try Bench(accurate: true, light: false)
        defer { bench.cleanUp() }
        let capture = bench.capture
        capture.choose(.light)
        #expect(capture.chosenReader == .light)
        #expect(capture.reader == .recommended)
        #expect(try await bench.dictate() == "Accurate words.")
        bench.models.lightArrives()
        try await wait { capture.reader == .light }
        #expect(try await bench.dictate() == "Light words.")
    }

    /// One of its languages did not arrive: the others can be spoken, and Settings still offers Retry.
    @Test func theLightModelWorksWithoutOneOfItsLanguages() async throws {
        let bench = try Bench(accurate: false, light: true, chosen: .light, lightLacksOne: true)
        defer { bench.cleanUp() }
        try await wait { bench.capture.setup == .missing }
        bench.models.failsLight = true
        bench.capture.retry(.light)
        try await wait { bench.capture.setup(of: .light) == .downloadFailed }
        #expect(bench.capture.voiceSetup == .installed)
        #expect(try await bench.dictate() == "Light words.")
    }

    @Test func aFailedDownloadLeavesTheOldModelReading() async throws {
        let bench = try Bench(accurate: true, light: false)
        defer { bench.cleanUp() }
        bench.models.failsLight = true
        bench.capture.choose(.light)
        try await wait { bench.capture.setup(of: .light) == .downloadFailed }
        #expect(bench.capture.problem(of: .light) != nil)
        #expect(try await bench.dictate() == "Accurate words.")
    }

    @Test func cancelingGoesBackToTheModelThatIsHere() async throws {
        let bench = try Bench(accurate: true, light: false)
        defer { bench.cleanUp() }
        bench.capture.choose(.light)
        bench.capture.cancelDownload(of: .light)
        #expect(bench.capture.chosenReader == .recommended)
        #expect(bench.capture.setup(of: .light) == .missing)
        #expect(VoiceReader.stored(in: bench.defaults) == .recommended)
    }

    /// Onboarding: the large download was started, and the person wants only the small one after all.
    @Test func theLargeDownloadCanBeLeftForTheSmallOne() async throws {
        let bench = try Bench(accurate: false, light: false)
        defer { bench.cleanUp() }
        let capture = bench.capture
        capture.enableAndDownloadIfMissing()
        try await wait { capture.setup.isDownloading }
        capture.cancelDownload(of: .recommended)
        #expect(capture.voiceSetup == .missing, "Both are offered again")
        capture.choose(.light)
        bench.models.lightArrives()
        try await wait { capture.voiceSetup == .installed }
        #expect(capture.setup == .missing)
        #expect(try await bench.dictate() == "Light words.")
    }

    /// The large download takes minutes; the light model reads until it is ready, and is not chosen by that.
    @Test func theLightModelReadsWhileTheAccurateOneIsOnItsWay() async throws {
        let bench = try Bench(accurate: false, light: false)
        defer { bench.cleanUp() }
        let capture = bench.capture
        var notices = 0
        capture.onModelReady = { notices += 1 }
        capture.choose(.recommended)
        try await wait { capture.canUseLightMeanwhile }
        capture.languages.addForLight()
        bench.models.lightArrives()
        try await wait { capture.reader == .light && notices == 1 }
        #expect(capture.chosenReader == .recommended)
        #expect(try await bench.dictate() == "Light words.")
        bench.models.accurateArrives()
        try await wait { capture.reader == .recommended && capture.setup == .installed }
        #expect(try await bench.dictate() == "Accurate words.")
        #expect(notices == 1)
    }

    /// It is large, and may be for a meeting: only Cancel stops it.
    @Test func choosingTheLightModelLeavesTheLargeDownloadGoing() async throws {
        let bench = try Bench(accurate: false, light: false)
        defer { bench.cleanUp() }
        let capture = bench.capture
        capture.choose(.recommended)
        try await wait { capture.isFetchingModel }
        capture.choose(.light)
        bench.models.lightArrives()
        try await wait { capture.reader == .light }
        #expect(capture.isFetchingModel)
        bench.models.accurateArrives()
        try await wait { capture.hasSpeechModel && capture.setup == .installed }
        #expect(capture.reader == .light)
    }

    @Test func removingOneModelHandsOverToTheOther() async throws {
        let bench = try Bench(accurate: true, light: true)
        defer { bench.cleanUp() }
        try await wait { bench.capture.canRemoveInstalledModel }
        bench.capture.remove(.recommended)
        try await wait { bench.capture.chosenReader == .light }
        #expect(try await bench.dictate() == "Light words.")
        bench.models.isAccurateHere = true
        bench.capture.checkSetup()
        try await wait { bench.capture.setup == .installed }
        bench.capture.remove(.light)
        #expect(bench.capture.chosenReader == .recommended)
        #expect(try await bench.dictate() == "Accurate words.")
    }

    @Test func aFailureOfTheLightModelIsReadByTheAccurateOne() async throws {
        let bench = try Bench(accurate: true, light: true, chosen: .light)
        defer { bench.cleanUp() }
        bench.models.failsReading = true
        #expect(try await bench.dictate() == "Accurate words.")
        bench.models.failsReading = false
        bench.models.hearsNothing = true
        #expect(try await bench.dictate() == "Accurate words.")
    }

    @Test func aFailureOfTheLightModelAloneKeepsTheRecording() async throws {
        let bench = try Bench(accurate: false, light: true, chosen: .light)
        defer { bench.cleanUp() }
        let capture = bench.capture
        bench.models.failsReading = true
        try await bench.record()
        try await wait { capture.canRetryAudio }
        bench.models.failsReading = false
        capture.recover()
        try await wait { capture.phase == .copied }
        #expect(bench.pasteboard.string(forType: .string) == "Light words.")
    }

    /// Its files disappeared since they were last looked at.
    @Test func whenTheChosenModelIsGoneTheOtherReads() async throws {
        let bench = try Bench(accurate: true, light: true)
        defer { bench.cleanUp() }
        try await wait { bench.capture.setup == .installed }
        bench.models.isAccurateHere = false
        #expect(try await bench.dictate() == "Light words.")
    }

    @Test func withNoModelThePersonIsTold() async throws {
        let bench = try Bench(accurate: false, light: false, chosen: .light)
        defer { bench.cleanUp() }
        bench.capture.activate(intent: .dictate)
        try await wait { bench.capture.phase == .issue(.speechModelNeeded) }
    }

    @Test func turningVoiceOffStopsTheDownload() async throws {
        let bench = try Bench(accurate: true, light: false)
        defer { bench.cleanUp() }
        bench.capture.choose(.light)
        #expect(bench.capture.languages.download != nil)
        bench.capture.setEnabled(false)
        #expect(bench.capture.languages.download == nil)
    }

    /// The accurate model arrives while a recording is open: the light one reads until macOS has prepared it.
    @Test func theAccurateModelIsPreparedAfterTheRecordingItArrivedDuring() async throws {
        let bench = try Bench(accurate: false, light: true)
        defer { bench.cleanUp() }
        let capture = bench.capture
        bench.models.failsReading = true
        capture.choose(.recommended)
        try await wait { capture.isFetchingModel }
        try await bench.record()
        try await wait { capture.canRetryAudio }
        bench.models.accurateArrives()
        try await wait { capture.setup == .installed }
        #expect(capture.reader == .light)
        capture.cancel()
        try await wait { capture.reader == .recommended }
        #expect(bench.models.prepares == 1)
    }

    /// Only the accurate model reads meetings and files.
    @Test func theLightModelIsNotEnoughForAMeeting() async throws {
        let bench = try Bench(accurate: false, light: true, chosen: .light)
        defer { bench.cleanUp() }
        try await wait { bench.capture.setup == .missing }
        #expect(bench.capture.voiceSetup == .installed)
        #expect(!bench.capture.hasSpeechModel)
    }

    // MARK: Helpers

    private func wait(
        sourceLocation: SourceLocation = #_sourceLocation, until predicate: () -> Bool
    ) async throws {
        try await Bench.wait(sourceLocation: sourceLocation, until: predicate)
    }

    @MainActor
    private struct Bench {
        let models: FakeModels
        let capture: VoiceCapture
        let defaults: UserDefaults
        let pasteboard = NSPasteboard.withUniqueName()
        private let suite = "VoiceReaderTests.\(UUID())"
        private let folder = FileManager.default.temporaryDirectory.appending(path: "VoiceReaderTests-\(UUID())")
        private let repository: NoteRepository

        init(accurate: Bool, light: Bool, chosen: VoiceReader? = nil, lightLacksOne: Bool = false) throws {
            let models = FakeModels(accurate: accurate, light: light)
            self.models = models
            defaults = UserDefaults(suiteName: suite)!
            defaults.set(true, forKey: VoiceCapture.preferenceKey)
            if let chosen { defaults.set(chosen.rawValue, forKey: VoiceCapture.readerPreferenceKey) }
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            repository = try NoteRepository(databaseURL: folder.appending(path: "notes.sqlite"))
            var speech = VoiceCapture.Speech(
                assetsAvailable: { models.isAccurateHere },
                hasInstalledAssets: { models.isAccurateHere },
                downloadSizeBytes: { 652_000_000 },
                download: { _ in try await models.downloadAccurate() },
                removeInstalled: { models.isAccurateHere = false },
                prepare: { models.prepare() },
                transcribe: { _, ready in
                    await ready()
                    models.add("accurate")
                    return "Accurate words."
                },
                release: {})
            speech.light = .init(
                isReady: { models.isLightHere },
                follow: { _, _ in "Light so far" },
                read: { _, _, _, working in
                    await working()
                    if models.failsReading { throw VoiceModel.PreparationError.unavailable }
                    models.add("light")
                    return models.hearsNothing ? "" : "Light words."
                },
                forget: { _ in models.forget() })
            capture = VoiceCapture(
                preferences: defaults, supported: true,
                input: .init(authorization: { .authorized }, requestAccess: { true }, start: { _, _ in
                    let buffer = MicBuffer(rate: 16_000)
                    [Float](repeating: 0.2, count: 32_000).withUnsafeBufferPointer { buffer.append($0) }
                    return buffer
                }, stop: { _ in }),
                presentWindows: false,
                speech: speech,
                languages: VoiceLanguageLibrary(files: .init(
                    // Another light download than this Mac's makes it ready too, with something left to download.
                    added: { !models.isLightHere ? [] : lightLacksOne ? Self.anotherOne : VoiceLanguage.needed() },
                    add: { _, _ in try await models.downloadLight() },
                    remove: { _ in models.isLightHere = false })),
                stopTail: VoiceStopTail(limit: .milliseconds(120)),
                issueDismissDelay: .seconds(60),
                pasteboard: pasteboard)
            capture.setOutput(.clipboard)
            capture.setStandaloneKeepsHistory(false)
            capture.connect(repository: repository)
        }

        nonisolated private static let anotherOne = VoiceLanguage.allCases.filter { $0.isAlreadyRead && !VoiceLanguage.needed().contains($0) }.prefix(1).map { $0 }

        func cleanUp() {
            capture.cancel()
            pasteboard.releaseGlobally()
            try? repository.closeForTesting()
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: folder)
        }

        func record() async throws {
            try await Self.wait { capture.phase == .idle }
            capture.activate(intent: .dictate)
            try await Self.wait { capture.phase == .listening }
            capture.finish()
        }

        func dictate() async throws -> String? {
            pasteboard.clearContents()
            try await record()
            try await Self.wait { capture.phase == .copied }
            capture.cancel()
            try await Self.wait { capture.phase == .idle }
            return pasteboard.string(forType: .string)
        }

        static func wait(sourceLocation: SourceLocation = #_sourceLocation, until predicate: () -> Bool) async throws {
            let deadline = ContinuousClock.now + .seconds(60)
            while !predicate(), ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(5)) }
            try #require(predicate(), "Timed out waiting for the state", sourceLocation: sourceLocation)
        }
    }
}

private final class FakeModels: @unchecked Sendable {
    private let lock = NSLock()
    private var _accurate: Bool, _light: Bool
    private var _failsLight = false, _failsReading = false, _hearsNothing = false
    private var _calls: [String] = []
    private var _forgotten = 0, _prepares = 0

    init(accurate: Bool, light: Bool) { (_accurate, _light) = (accurate, light) }

    var isAccurateHere: Bool { get { lock.withLock { _accurate } } set { lock.withLock { _accurate = newValue } } }
    var isLightHere: Bool { get { lock.withLock { _light } } set { lock.withLock { _light = newValue } } }
    var failsLight: Bool { get { lock.withLock { _failsLight } } set { lock.withLock { _failsLight = newValue } } }
    var failsReading: Bool { get { lock.withLock { _failsReading } } set { lock.withLock { _failsReading = newValue } } }
    var hearsNothing: Bool { get { lock.withLock { _hearsNothing } } set { lock.withLock { _hearsNothing = newValue } } }
    var calls: [String] { lock.withLock { _calls } }
    var forgotten: Int { lock.withLock { _forgotten } }
    func add(_ call: String) { lock.withLock { _calls.append(call) } }
    var prepares: Int { lock.withLock { _prepares } }
    func prepare() { lock.withLock { _prepares += 1 } }
    func forget() { lock.withLock { _forgotten += 1 } }
    func accurateArrives() { isAccurateHere = true }
    func lightArrives() { isLightHere = true }

    func downloadAccurate() async throws {
        while !isAccurateHere { try await Task.sleep(for: .milliseconds(5)) }
    }

    func downloadLight() async throws {
        if failsLight { throw URLError(.networkConnectionLost) }
        while !isLightHere { try await Task.sleep(for: .milliseconds(5)) }
    }
}
