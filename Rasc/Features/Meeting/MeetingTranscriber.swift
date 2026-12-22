import Foundation
import OSLog
import RascCore

/// Production decoder adapter backed by the app's shared `VoiceModel` actor.
struct VoiceModelMeetingDecoder: MeetingTranscriptDecoding {
    private let model: VoiceModel

    init(model: VoiceModel) {
        self.model = model
    }

    func acquire() async throws {
        try await model.acquireMeetingSession()
    }

    func transcribe(_ samples: [Float], track: MeetingSpeaker) async throws -> String {
        try await model.transcribeMeetingSegment(samples)
    }

    func release() async {
        await model.releaseMeetingSession()
    }
}

/// Serial meeting transcription pipeline owning per-track segmentation, layered echo guarding,
/// and Voice Capture transcript cleanup (`VoiceTranscriptSanitizer` + `VoiceGlossary` +
/// `VoiceDeveloperVocabulary`).
///
/// Ordering rules:
///   - `Others` segments are always decoded before `You` segments.
///   - `You` segments are deferred by `config.youDeferralMs` (default 2_000 ms) so overlapping
///     `Others` segments finish decoding first for Layer 2 text-similarity checking.
///   - Layer 1 acoustic echo checks run before calling the ASR decoder on `You`, dropping
///     speaker bleed without spending Core ML inference time.
///
/// Privacy invariants:
///   - Zero audio is written to disk.
///   - Logs contain only timings, RTF, segment counts, and echo-drop counts by reason —
///     never note content, transcript text, or audio.
actor MeetingTranscriber {
    typealias DictionaryLookupProvider = @Sendable (String) async -> @Sendable (String) -> Bool

    struct Config: Equatable, Sendable {
        let sampleRate: Int
        let youDeferralMs: Int
        let segmenterConfig: MeetingSegmenter.Config
        let echoGuardConfig: MeetingEchoGuard.Config
        let useDeveloperVocabulary: Bool

        static let `default` = Config()

        init(
            sampleRate: Int = 16_000,
            youDeferralMs: Int = 2_000,
            segmenterConfig: MeetingSegmenter.Config = .default,
            echoGuardConfig: MeetingEchoGuard.Config = .default,
            useDeveloperVocabulary: Bool = VoiceDeveloperVocabulary.isEnabled
        ) {
            self.sampleRate = sampleRate
            self.youDeferralMs = max(0, youDeferralMs)
            self.segmenterConfig = segmenterConfig
            self.echoGuardConfig = echoGuardConfig
            self.useDeveloperVocabulary = useDeveloperVocabulary
        }
    }

    private static let logger = Logger(subsystem: "app.rasc", category: "MeetingTranscriber")

    let config: Config
    private let decoder: any MeetingTranscriptDecoding
    private let onEmission: (@Sendable (MeetingTranscriptEmission) async -> Void)?
    private let dictionaryLookupProvider: DictionaryLookupProvider

    private var youSegmenter: MeetingSegmenter
    private var othersSegmenter: MeetingSegmenter
    private var youEstimator = MeetingEnergyActivityEstimator.microphone
    private var othersEstimator = MeetingEnergyActivityEstimator()
    private var echoGuard: MeetingEchoGuard
    private var glossary: VoiceGlossary?

    private var othersQueue: [MeetingSpeechSegment] = []
    private var youQueue: [MeetingSpeechSegment] = []
    private var isStarted = false
    private var metricsState = MeetingTranscriptionMetrics()
    private var rawOthersSampleCursor: Int64 = 0

    init(
        decoder: any MeetingTranscriptDecoding,
        config: Config = .default,
        customWords: [VoiceCustomWord] = [],
        onEmission: (@Sendable (MeetingTranscriptEmission) async -> Void)? = nil,
        dictionaryLookupProvider: @escaping DictionaryLookupProvider = { text in
            await MainActor.run { VoiceGlossary.dictionaryLookup(for: text) }
        }
    ) {
        self.decoder = decoder
        self.config = config
        self.onEmission = onEmission
        self.dictionaryLookupProvider = dictionaryLookupProvider
        self.youSegmenter = MeetingSegmenter(track: .you, config: config.segmenterConfig)
        self.othersSegmenter = MeetingSegmenter(track: .others, config: config.segmenterConfig)
        self.echoGuard = MeetingEchoGuard(config: config.echoGuardConfig)
        self.glossary = Self.makeGlossary(customWords: customWords, useDeveloperVocabulary: config.useDeveloperVocabulary)
    }

    // MARK: - Snapshot Diagnostics (no text, no audio)

    var metrics: MeetingTranscriptionMetrics { metricsState }
    var echoReferenceSampleCount: Int { echoGuard.referenceSampleCount }
    var echoReferenceCapacity: Int { echoGuard.referenceCapacity }
    var pendingSegmentCount: Int { othersQueue.count + youQueue.count }
    var bufferedSegmenterSampleCount: Int {
        youSegmenter.bufferedSampleCount + othersSegmenter.bufferedSampleCount
    }

    // MARK: - Configuration

    func setCustomWords(_ words: [VoiceCustomWord]) {
        glossary = Self.makeGlossary(customWords: words, useDeveloperVocabulary: config.useDeveloperVocabulary)
    }

    // MARK: - Lifecycle

    /// Acquires the ASR model for the meeting session and resets per-session buffers and metrics.
    func start() async throws {
        resetSessionState(releaseAudioMemory: false)
        try await decoder.acquire()
        isStarted = true
    }

    /// Feeds raw 16 kHz mono audio into the per-track segmenter and (for `.others`) into the
    /// bounded acoustic echo reference ring. Returns nothing; call `processReady(nowMs:)` to decode.
    func pushAudio(_ samples: [Float], track: MeetingSpeaker, enqueuedAtMs: Int) {
        guard !samples.isEmpty else { return }
        switch track {
        case .others:
            let startMs = Int((Double(rawOthersSampleCursor) * 1_000.0 / Double(config.sampleRate)).rounded())
            echoGuard.recordOthersAudio(samples, startMs: startMs)
            rawOthersSampleCursor += Int64(samples.count)
            let segments = othersSegmenter.push(samples, enqueuedAtMs: enqueuedAtMs, estimator: &othersEstimator)
            for segment in segments {
                othersQueue.append(segment)
            }
        case .you:
            let segments = youSegmenter.push(samples, enqueuedAtMs: enqueuedAtMs, estimator: &youEstimator)
            for segment in segments {
                youQueue.append(segment)
            }
        }
    }

    /// Directly feeds `Others` 16 kHz mono reference audio at an explicit timestamp.
    func recordOthersReferenceAudio(_ samples: [Float], startMs: Int) {
        echoGuard.recordOthersAudio(samples, startMs: startMs)
    }

    /// Enqueues a pre-segmented utterance. For `.others`, immediately updates the acoustic
    /// reference ring so Layer 1 sees it even before decoding finishes.
    func enqueue(_ segment: MeetingSpeechSegment) {
        switch segment.track {
        case .others:
            echoGuard.recordOthersAudio(segment.samples, startMs: segment.startMs)
            othersQueue.append(segment)
        case .you:
            youQueue.append(segment)
        }
    }

    /// Decodes all queued `Others` segments first, then any `You` segments deferred at least
    /// `config.youDeferralMs` (and not overlapping a pending `Others` segment).
    @discardableResult
    func processReady(nowMs: Int) async -> [MeetingTranscriptEmission] {
        var emissions: [MeetingTranscriptEmission] = []
        await drainOthersQueue(into: &emissions)

        youQueue.sort {
            if $0.startMs != $1.startMs { return $0.startMs < $1.startMs }
            return $0.endMs < $1.endMs
        }

        var remainingYou: [MeetingSpeechSegment] = []
        for segment in youQueue {
            let waitedMs = nowMs - segment.enqueuedAtMs
            guard waitedMs >= config.youDeferralMs else {
                remainingYou.append(segment)
                continue
            }
            if let emission = await processYouSegment(segment) {
                emissions.append(emission)
            }
        }
        youQueue = remainingYou
        syncEchoMetrics()
        return emissions
    }

    /// Flushes both segmenters and drains every queued segment (`Others` first, then `You`,
    /// ignoring deferral so trailing speech is never lost).
    @discardableResult
    func flush(nowMs: Int) async -> [MeetingTranscriptEmission] {
        for segment in othersSegmenter.flush(enqueuedAtMs: nowMs) {
            echoGuard.recordOthersAudio(segment.samples, startMs: segment.startMs)
            othersQueue.append(segment)
        }
        for segment in youSegmenter.flush(enqueuedAtMs: nowMs) {
            youQueue.append(segment)
        }

        var emissions: [MeetingTranscriptEmission] = []
        await drainOthersQueue(into: &emissions)

        youQueue.sort {
            if $0.startMs != $1.startMs { return $0.startMs < $1.startMs }
            return $0.endMs < $1.endMs
        }
        let pendingYou = youQueue
        youQueue.removeAll(keepingCapacity: false)
        for segment in pendingYou {
            if let emission = await processYouSegment(segment) {
                emissions.append(emission)
            }
        }

        syncEchoMetrics()
        return emissions
    }

    /// Flushes trailing speech, releases the held model session, clears all retained audio,
    /// and logs privacy-safe numeric session telemetry.
    @discardableResult
    func stop(nowMs: Int) async -> [MeetingTranscriptEmission] {
        let emissions = await flush(nowMs: nowMs)
        isStarted = false
        await decoder.release()
        echoGuard.releaseAudioBuffer()
        youSegmenter.reset()
        othersSegmenter.reset()
        othersQueue.removeAll(keepingCapacity: false)
        youQueue.removeAll(keepingCapacity: false)
        logSessionSummary()
        return emissions
    }

    /// Releases retained audio and the model under memory pressure. An active meeting keeps all of
    /// it: resetting would lose queued speech, restart timestamps at 0:00 and drop the model hold.
    func handleMemoryPressure() async {
        guard !isStarted else { return }
        echoGuard.releaseAudioBuffer()
        youSegmenter.reset()
        othersSegmenter.reset()
        othersQueue.removeAll(keepingCapacity: false)
        youQueue.removeAll(keepingCapacity: false)
        await decoder.release()
    }

    /// Releases the ASR model and clears retained reference audio immediately on system sleep.
    func handleSystemSleep() async {
        echoGuard.releaseAudioBuffer()
        youSegmenter.reset()
        othersSegmenter.reset()
        othersQueue.removeAll(keepingCapacity: false)
        youQueue.removeAll(keepingCapacity: false)
        await decoder.release()
    }

    // MARK: - Internal Processing

    private func drainOthersQueue(into emissions: inout [MeetingTranscriptEmission]) async {
        guard !othersQueue.isEmpty else { return }
        othersQueue.sort {
            if $0.startMs != $1.startMs { return $0.startMs < $1.startMs }
            return $0.endMs < $1.endMs
        }
        let batch = othersQueue
        othersQueue.removeAll(keepingCapacity: false)
        for segment in batch {
            if let emission = await processOthersSegment(segment) {
                emissions.append(emission)
            }
        }
    }

    private func processOthersSegment(_ segment: MeetingSpeechSegment) async -> MeetingTranscriptEmission? {
        metricsState.totalSegments += 1
        let audioMs = max(1.0, Double(segment.samples.count) * 1_000.0 / Double(config.sampleRate))
        let start = ContinuousClock.now
        let rawText: String
        do {
            rawText = try await decoder.transcribe(segment.samples, track: .others)
        } catch {
            metricsState.failedSegments += 1
            Self.logger.error("Others segment decode failed")
            return nil
        }
        let decodeMs = Self.ms(start.duration(to: .now))
        let rtf = decodeMs / audioMs
        recordDecodeTiming(decodeMs: decodeMs, audioMs: audioMs, rtf: rtf)

        let cleaned = await cleanTranscript(rawText)
        guard !cleaned.isEmpty else {
            metricsState.emptyDecodedSegments += 1
            return nil
        }

        echoGuard.recordOthersTranscript(text: cleaned, startMs: segment.startMs, endMs: segment.endMs)
        metricsState.emittedOthersSegments += 1
        let emission = MeetingTranscriptEmission(
            track: .others,
            startMs: segment.startMs,
            endMs: segment.endMs,
            text: cleaned,
            decodeMs: decodeMs,
            rtf: rtf,
            droppedByEcho: false,
            echoReason: nil
        )
        await onEmission?(emission)
        return emission
    }

    private func processYouSegment(_ segment: MeetingSpeechSegment) async -> MeetingTranscriptEmission? {
        metricsState.totalSegments += 1

        // Layer 1: acoustic echo guard runs BEFORE ASR decode to drop speaker bleed cheaply.
        let acoustic = echoGuard.evaluateAndRecordAcoustic(segment: segment)
        if acoustic.shouldDrop {
            let emission = MeetingTranscriptEmission(
                track: .you,
                startMs: segment.startMs,
                endMs: segment.endMs,
                text: "",
                decodeMs: 0,
                rtf: 0,
                droppedByEcho: true,
                echoReason: acoustic.reason
            )
            await onEmission?(emission)
            return emission
        }

        let audioMs = max(1.0, Double(segment.samples.count) * 1_000.0 / Double(config.sampleRate))
        let start = ContinuousClock.now
        let rawText: String
        do {
            rawText = try await decoder.transcribe(segment.samples, track: .you)
        } catch {
            metricsState.failedSegments += 1
            Self.logger.error("You segment decode failed")
            return nil
        }
        let decodeMs = Self.ms(start.duration(to: .now))
        let rtf = decodeMs / audioMs
        recordDecodeTiming(decodeMs: decodeMs, audioMs: audioMs, rtf: rtf)

        let cleaned = await cleanTranscript(rawText)
        guard !cleaned.isEmpty else {
            metricsState.emptyDecodedSegments += 1
            return nil
        }

        // Layer 2: text similarity fallback against chronologically concatenated overlapping `Others`.
        let textEval = echoGuard.evaluateText(text: cleaned, startMs: segment.startMs, endMs: segment.endMs)
        if textEval.shouldDrop {
            echoGuard.recordTextDrop()
            let emission = MeetingTranscriptEmission(
                track: .you,
                startMs: segment.startMs,
                endMs: segment.endMs,
                text: "",
                decodeMs: decodeMs,
                rtf: rtf,
                droppedByEcho: true,
                echoReason: .textSimilarity
            )
            await onEmission?(emission)
            return emission
        }

        echoGuard.recordKeptYou()
        metricsState.emittedYouSegments += 1
        let emission = MeetingTranscriptEmission(
            track: .you,
            startMs: segment.startMs,
            endMs: segment.endMs,
            text: cleaned,
            decodeMs: decodeMs,
            rtf: rtf,
            droppedByEcho: false,
            echoReason: nil
        )
        await onEmission?(emission)
        return emission
    }

    /// Applies the exact Voice Capture cleanup pipeline: filler/artifact removal via
    /// `VoiceTranscriptSanitizer.clean`, followed by `VoiceGlossary` (Custom Words + optional
    /// `VoiceDeveloperVocabulary`).
    func cleanTranscript(_ raw: String) async -> String {
        let sanitized = VoiceTranscriptSanitizer.clean(raw)
        guard !sanitized.isEmpty, let glossary else { return sanitized }
        let lookup = await dictionaryLookupProvider(sanitized)
        return await Task.detached(priority: .userInitiated) {
            glossary.correct(sanitized, isDictionaryWord: lookup)
        }.value
    }

    private func recordDecodeTiming(decodeMs: Double, audioMs: Double, rtf: Double) {
        metricsState.decodedSegments += 1
        metricsState.totalDecodeMs += decodeMs
        metricsState.totalAudioMs += audioMs
        if decodeMs > metricsState.maxDecodeMs { metricsState.maxDecodeMs = decodeMs }
        if rtf > metricsState.maxRTF { metricsState.maxRTF = rtf }
    }

    private func syncEchoMetrics() {
        metricsState.echo = echoGuard.metrics
    }

    private func resetSessionState(releaseAudioMemory: Bool) {
        youSegmenter.reset()
        othersSegmenter.reset()
        youEstimator = MeetingEnergyActivityEstimator.microphone
        othersEstimator = MeetingEnergyActivityEstimator()
        echoGuard.reset(releaseAudioMemory: releaseAudioMemory)
        othersQueue.removeAll(keepingCapacity: false)
        youQueue.removeAll(keepingCapacity: false)
        rawOthersSampleCursor = 0
        metricsState = MeetingTranscriptionMetrics()
    }

    private func logSessionSummary() {
        syncEchoMetrics()
        let m = metricsState
        Self.logger.debug(
            "Meeting transcription stopped: segments=\(m.totalSegments, privacy: .public) decoded=\(m.decodedSegments, privacy: .public) avgDecodeMs=\(m.averageDecodeMs, privacy: .public) avgRTF=\(m.averageRTF, privacy: .public) maxRTF=\(m.maxRTF, privacy: .public) echoCorr=\(m.echo.droppedByCorrelation, privacy: .public) echoEnergy=\(m.echo.droppedByEnergy, privacy: .public) echoText=\(m.echo.droppedByText, privacy: .public) keptYou=\(m.echo.keptYou, privacy: .public) keptOthers=\(m.echo.keptOthers, privacy: .public)"
        )
    }

    private static func makeGlossary(customWords: [VoiceCustomWord], useDeveloperVocabulary: Bool) -> VoiceGlossary? {
        let builtIn = useDeveloperVocabulary ? VoiceDeveloperVocabulary.builtIn(excluding: customWords) : []
        guard !customWords.isEmpty || !builtIn.isEmpty else { return nil }
        return VoiceGlossary(words: customWords, builtIn: builtIn)
    }

    private static func ms(_ duration: Duration) -> Double {
        Double(duration.components.seconds) * 1_000.0 + Double(duration.components.attoseconds) / 1e15
    }
}
