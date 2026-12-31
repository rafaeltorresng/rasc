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
        try await model.transcribeMeetingSegment(samples).text.text
    }

    func transcribe(_ samples: [Float], after earlier: [[Float]], track: MeetingSpeaker) async throws -> MeetingDecodedSegment {
        try await model.transcribeMeetingSegment(samples, after: earlier)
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
    private var outputReachesTheRoom = true
    /// An echo was heard although the output looks like headphones: it is a Bluetooth speaker.
    private var hasHeardEcho = false

    private var othersQueue: [MeetingSpeechSegment] = []
    private var youQueue: [MeetingSpeechSegment] = [] {
        didSet { echoGuard.oldestWaitingMs = youQueue.first?.startMs }
    }
    private var isStarted = false
    private var metricsState = MeetingTranscriptionMetrics()
    /// Utterances in a row that could not be read, each after its second try.
    private(set) var consecutiveFailures = 0
    private var rawOthersSampleCursor: Int64 = 0
    /// The latest utterances of each track, at most one model window, so short ones are heard in context.
    private var conversation: [MeetingSpeaker: [HeardUtterance]] = [:]

    /// The words of utterances still being said, and how much of each was heard for them.
    private var previews: [MeetingSpeaker: (startMs: Int, samples: Int, line: MeetingTranscriptEmission?)] = [:]

    private struct HeardUtterance {
        let segment: MeetingSpeechSegment
        var text: String
        var readings: [String]
    }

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

    /// Counts signs of life from the speech model, so that slow can be told from stuck. Readable while a read is stuck.
    nonisolated let signsOfLife = OSAllocatedUnfairLock(initialState: 0)

    // MARK: - Snapshot Diagnostics (no text, no audio)

    var metrics: MeetingTranscriptionMetrics { metricsState }
    var echoReferenceSampleCount: Int { echoGuard.referenceSampleCount }
    var echoReferenceCapacity: Int { echoGuard.referenceCapacity }
    var pendingSegmentCount: Int { othersQueue.count + youQueue.count }
    /// Speech heard and still waiting to be read.
    var waitingSeconds: Int {
        (othersQueue.reduce(0) { $0 + $1.samples.count } + youQueue.reduce(0) { $0 + $1.samples.count }) / config.sampleRate
    }
    var bufferedSegmenterSampleCount: Int {
        youSegmenter.bufferedSampleCount + othersSegmenter.bufferedSampleCount
    }

    // MARK: - Configuration

    func setCustomWords(_ words: [VoiceCustomWord]) {
        glossary = Self.makeGlossary(customWords: words, useDeveloperVocabulary: config.useDeveloperVocabulary)
    }

    /// Another microphone, or the same one with echo cancellation switched, hears the voice at another level.
    func microphoneChanged() {
        echoGuard.forgetUsualLevel()
        hasHeardEcho = false
        listenForEcho()
    }

    func outputChanged(reachesTheRoom: Bool) {
        outputReachesTheRoom = reachesTheRoom
        hasHeardEcho = false
        echoGuard.forgetRoom()
        listenForEcho()
    }

    /// Only speakers put the others in the microphone. With headphones, everything it hears is this
    /// person, so a voice counts however soft it is.
    private func listenForEcho() {
        let expectsEcho = outputReachesTheRoom || hasHeardEcho
        echoGuard.expectsEcho = expectsEcho
        youEstimator.absoluteFloorRMS = (expectsEcho ? MeetingEnergyActivityEstimator.microphone : .init()).absoluteFloorRMS
    }

    // MARK: - Lifecycle

    /// Resets per-session buffers and metrics, then loads the model.
    func start() async throws {
        resetSessionState(releaseAudioMemory: false)
        try await load()
    }

    /// Loads the model and holds it for the meeting. Audio may already be coming in: it waits its turn.
    func load() async throws {
        try await decoder.acquire()
        signsOfLife.withLock { $0 += 1 }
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
    /// `config.youDeferralMs`.
    @discardableResult
    func processReady(nowMs: Int) async -> [MeetingTranscriptEmission] {
        var emissions: [MeetingTranscriptEmission] = []
        await drainOthersQueue(into: &emissions)
        while let segment = nextYouSegment(where: { nowMs - $0.enqueuedAtMs >= config.youDeferralMs }) {
            if let emission = await processYouSegment(segment) { emissions.append(emission) }
            await drainOthersQueue(into: &emissions)
        }
        syncEchoMetrics()
        return emissions
    }

    /// Reads what is being said right now, so words need not wait for the person to pause. Only for
    /// showing: the line that is kept comes from the whole utterance.
    func previewSpeech() async {
        for track in [MeetingSpeaker.others, .you] {
            guard let said = track == .you ? youSegmenter.utteranceInProgress : othersSegmenter.utteranceInProgress else { continue }
            let before = previews[track].flatMap { $0.startMs == said.startMs ? $0 : nil }
            guard said.samples.count - (before?.samples ?? 0) >= Self.previewStep else { continue }
            previews[track] = (said.startMs, said.samples.count, before?.line)
            var segment = said
            var isOwnVoice = false
            if track == .you {
                // A copy, so that half an utterance teaches the guard nothing.
                var guardCopy = echoGuard
                let acoustic = guardCopy.evaluateAcoustic(segment: said)
                guard !acoustic.shouldDrop else { continue }
                isOwnVoice = acoustic.isOwnVoice
                if let samples = acoustic.samplesWithoutEcho { segment = segment.replacing(samples) }
                if let own = acoustic.ownParts { segment = segment.keeping(own, sampleRate: config.sampleRate) }
            }
            guard let decoded = try? await decoder.transcribe(
                segment.samples, after: context(of: segment).map(\.segment.samples), track: track
            ) else { continue }
            var text = await cleanTranscript(decoded.text)
            // The model closes every reading with a period; this sentence is still going.
            if text.hasSuffix("."), !text.hasSuffix("..") { text.removeLast() }
            guard !text.isEmpty, previews[track]?.startMs == said.startMs else { continue }
            if track == .you, !isOwnVoice, echoGuard.evaluateText(text: text, startMs: segment.startMs, endMs: segment.endMs).shouldDrop { continue }
            previews[track]?.line = MeetingTranscriptEmission(track: track, startMs: said.startMs, endMs: said.endMs, text: text)
        }
    }

    /// The previews whose utterance has not become a line yet.
    var speechInProgress: [MeetingTranscriptEmission] {
        previews.values.compactMap(\.line).filter { line in
            let segmenter = line.track == .you ? youSegmenter : othersSegmenter
            let queue = line.track == .you ? youQueue : othersQueue
            return segmenter.utteranceInProgress?.startMs == line.startMs || queue.contains { $0.startMs == line.startMs }
        }
        .sorted { $0.startMs < $1.startMs }
    }

    /// Takes one at a time: audio keeps arriving while a segment is decoded, and may add to the queue.
    private func nextYouSegment(where isReady: (MeetingSpeechSegment) -> Bool) -> MeetingSpeechSegment? {
        let next = youQueue.indices.filter { isReady(youQueue[$0]) }.min {
            (youQueue[$0].startMs, youQueue[$0].endMs) < (youQueue[$1].startMs, youQueue[$1].endMs)
        }
        return next.map { youQueue.remove(at: $0) }
    }

    /// Ends what is being said without ending the meeting. Nothing is decoded here; the cut utterances
    /// wait for the next `processReady`. Both tracks carry on from the same moment.
    func interrupt(nowMs: Int) {
        let behind = othersSegmenter.position - youSegmenter.position
        var missing = Int(abs(behind))
        while missing > 0 {
            let block = min(missing, config.sampleRate)
            pushAudio([Float](repeating: 0, count: block), track: behind > 0 ? .you : .others, enqueuedAtMs: nowMs)
            missing -= block
        }
        for segment in othersSegmenter.cut(enqueuedAtMs: nowMs) {
            echoGuard.recordOthersAudio(segment.samples, startMs: segment.startMs)
            othersQueue.append(segment)
        }
        // Past their deferral, those already waiting too: the meeting's clock stands still while it is paused.
        youQueue = youQueue.map { $0.enqueued(atMs: min($0.enqueuedAtMs, nowMs - config.youDeferralMs)) }
        youQueue += youSegmenter.cut(enqueuedAtMs: nowMs - config.youDeferralMs)
        previews.removeAll()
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
        while let segment = nextYouSegment(where: { _ in true }) {
            if let emission = await processYouSegment(segment) { emissions.append(emission) }
            await drainOthersQueue(into: &emissions)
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
        conversation.removeAll()
        previews.removeAll()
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
        conversation.removeAll()
        previews.removeAll()
        await decoder.release()
    }

    /// Releases the ASR model and clears retained reference audio immediately on system sleep.
    func handleSystemSleep() async {
        echoGuard.releaseAudioBuffer()
        youSegmenter.reset()
        othersSegmenter.reset()
        othersQueue.removeAll(keepingCapacity: false)
        youQueue.removeAll(keepingCapacity: false)
        conversation.removeAll()
        previews.removeAll()
        await decoder.release()
    }

    // MARK: - Internal Processing

    /// Long utterances carry their own context, and joining them only adds places to go wrong.
    private static let longSamples = 16_000 * 6
    /// One model window, the same Dictate uses.
    private static let windowSamples = 16_000 * 15
    private static let conversationGapMs = 30_000

    /// A preview is read again after this much more speech.
    private static let previewStep = 16_000 * 3 / 2

    private func context(of segment: MeetingSpeechSegment) -> [HeardUtterance] {
        var heard = conversation[segment.track] ?? []
        if segment.samples.count >= Self.longSamples
            || heard.last.map({ segment.startMs - $0.segment.endMs > Self.conversationGapMs }) == true { heard = [] }
        // A forced cut can return a little more than one window, with nothing left to drop.
        while !heard.isEmpty, heard.reduce(segment.samples.count, { $0 + $1.segment.samples.count }) > Self.windowSamples {
            heard.removeFirst()
        }
        return heard
    }

    private func decode(_ segment: MeetingSpeechSegment) async throws -> MeetingDecodedSegment {
        let heard = context(of: segment)
        conversation[segment.track] = heard
        let earlier = heard.map(\.segment.samples)
        defer { signsOfLife.withLock { $0 += 1 } }
        do {
            return try await decoder.transcribe(segment.samples, after: earlier, track: segment.track)
        } catch {
            // The model rebuilds itself after a failure, and these words exist nowhere else.
            Self.logger.warning("Segment decode failed; trying again")
            return try await decoder.transcribe(segment.samples, after: earlier, track: segment.track)
        }
    }

    /// The reading the others agree with most. Each one hears the same words next to different ones, so
    /// a mistake rarely repeats and the right word does. Between equals the latest, which heard the most.
    static func consensus(of readings: [String]) -> String? {
        let words = readings.map { $0.lowercased().split { !$0.isLetter && !$0.isNumber } }
        let disagreement = words.map { one in words.reduce(0) { $0 + one.difference(from: $1).count } }
        guard let least = disagreement.min() else { return nil }
        // Two readings always tie. The later one wins, unless it lost a phrase: two words or more. One
        // word fewer is often the correction itself ("come on" → "como").
        let tied = readings.indices.filter { disagreement[$0] == least }
        guard let latest = tied.last, let fullest = tied.max(by: { words[$0].count < words[$1].count }) else { return nil }
        return readings[words[fullest].count - words[latest].count >= 2 ? fullest : latest]
    }

    private static let negations: Set<String> = [
        "não", "nem", "nunca", "nenhum", "nenhuma", "jamais", "not", "no", "never", "cannot",
    ]

    private static func negationCount(_ text: String) -> Int {
        text.lowercased().split(whereSeparator: \.isWhitespace).count { word in
            let word = word.trimmingCharacters(in: .punctuationCharacters)
            return negations.contains(word) || word.hasSuffix("n't") || word.hasSuffix("n’t")
        }
    }

    /// A second reading corrects words; one that loses many of them, or any negation, is a worse reading.
    static func keepsTheWords(of old: String, in new: String) -> Bool {
        guard negationCount(new) >= negationCount(old) else { return false }
        let before = old.split(whereSeparator: \.isWhitespace).count
        let after = new.split(whereSeparator: \.isWhitespace).count
        return after > 0 && before - after <= max(1, before * 2 / 5)
    }

    /// Weighs the new reading of earlier lines against the ones before it, then remembers the new line.
    private func revise(with readings: [VoiceReading?], adding segment: MeetingSpeechSegment, text: String) async {
        var heard = conversation[segment.track] ?? []
        for (index, reading) in readings.enumerated() where heard.indices.contains(index) {
            guard let reading else { continue }
            let latest = await cleanTranscript(reading)
            guard Self.keepsTheWords(of: heard[index].text, in: latest) else { continue }
            heard[index].readings.append(latest)
            guard let revised = Self.consensus(of: heard[index].readings), revised != heard[index].text,
                  Self.negationCount(revised) >= Self.negationCount(heard[index].text)
            else { continue }
            heard[index].text = revised
            let earlier = heard[index].segment
            if earlier.track == .others { echoGuard.reviseOthersTranscript(text: revised, startMs: earlier.startMs) }
            await onEmission?(MeetingTranscriptEmission(
                track: earlier.track, startMs: earlier.startMs, endMs: earlier.endMs, text: revised, isRevision: true
            ))
        }
        conversation[segment.track] = heard + [HeardUtterance(segment: segment, text: text, readings: [text])]
    }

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
        let decoded: MeetingDecodedSegment
        do {
            decoded = try await decode(segment)
        } catch {
            metricsState.failedSegments += 1
            consecutiveFailures += 1
            Self.logger.error("Others segment decode failed")
            return nil
        }
        consecutiveFailures = 0
        let decodeMs = Self.ms(start.duration(to: .now))
        let rtf = decodeMs / audioMs
        recordDecodeTiming(decodeMs: decodeMs, audioMs: audioMs, rtf: rtf)

        let cleaned = await cleanTranscript(decoded.text)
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
        await revise(with: decoded.earlier, adding: segment, text: cleaned)
        return emission
    }

    private func processYouSegment(_ whole: MeetingSpeechSegment) async -> MeetingTranscriptEmission? {
        metricsState.totalSegments += 1
        var segment = whole

        // Layer 1: acoustic echo guard runs BEFORE ASR decode to drop speaker bleed cheaply.
        let acoustic = echoGuard.evaluateAndRecordAcoustic(segment: segment)
        if acoustic.reason == .acousticCorrelation, !outputReachesTheRoom, !hasHeardEcho {
            hasHeardEcho = true
            listenForEcho()
        }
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
        if let samples = acoustic.samplesWithoutEcho { segment = segment.replacing(samples) }
        // The rest of it is the others, coming out of the speakers.
        if let own = acoustic.ownParts { segment = segment.keeping(own, sampleRate: config.sampleRate) }

        let audioMs = max(1.0, Double(segment.samples.count) * 1_000.0 / Double(config.sampleRate))
        let start = ContinuousClock.now
        let decoded: MeetingDecodedSegment
        do {
            decoded = try await decode(segment)
        } catch {
            metricsState.failedSegments += 1
            consecutiveFailures += 1
            Self.logger.error("You segment decode failed")
            return nil
        }
        consecutiveFailures = 0
        let decodeMs = Self.ms(start.duration(to: .now))
        let rtf = decodeMs / audioMs
        recordDecodeTiming(decodeMs: decodeMs, audioMs: audioMs, rtf: rtf)

        let cleaned = await cleanTranscript(decoded.text)
        guard !cleaned.isEmpty else {
            metricsState.emptyDecodedSegments += 1
            return nil
        }

        // Layer 2: text similarity fallback against chronologically concatenated overlapping `Others`.
        // Answering "Tudo bem?" with "Tudo bem" is not an echo when the voice is plainly this person's.
        let textEval = acoustic.isOwnVoice
            ? .keep
            : echoGuard.evaluateText(text: cleaned, startMs: segment.startMs, endMs: segment.endMs)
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
        await revise(with: decoded.earlier, adding: segment, text: cleaned)
        return emission
    }

    /// Applies the exact Voice Capture cleanup pipeline: filler/artifact removal via
    /// `VoiceTranscriptSanitizer.clean`, followed by `VoiceGlossary` (Custom Words + optional
    /// `VoiceDeveloperVocabulary`).
    func cleanTranscript(_ raw: VoiceReading) async -> String {
        let sanitized = VoiceTranscriptSanitizer.clean(raw.text)
        guard !sanitized.isEmpty else { return sanitized }
        guard let glossary else { return VoiceAddresses.format(sanitized) }
        let lookup = await dictionaryLookupProvider(sanitized)
        return await Task.detached(priority: .userInitiated) {
            VoiceAddresses.format(glossary.correct(sanitized, heard: raw.words, isDictionaryWord: lookup))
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
        hasHeardEcho = false
        listenForEcho()
        othersEstimator = MeetingEnergyActivityEstimator()
        echoGuard.reset(releaseAudioMemory: releaseAudioMemory)
        othersQueue.removeAll(keepingCapacity: false)
        youQueue.removeAll(keepingCapacity: false)
        conversation.removeAll()
        previews.removeAll()
        rawOthersSampleCursor = 0
        consecutiveFailures = 0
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
