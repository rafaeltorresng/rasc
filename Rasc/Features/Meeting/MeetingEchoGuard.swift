import Accelerate
import Foundation

/// Layered acoustic + text echo guard for speaker bleed on calls without headphones.
///
/// Layer 1 (acoustic, runs before ASR decode to save CPU and catch garbled bleed):
///   - Maintains a fixed-size circular buffer of recent `Others` 16 kHz mono audio
///     (default 35 s ≈ 2.24 MB, flat memory, zero allocations on steady-state writes).
///   - Tracks a rolling median of the user's clean speaking RMS (updated only when
///     `Others` is silent during the `You` segment).
///   - When `Others` is actively speaking during a `You` segment:
///     1. Computes peak absolute normalized cross-correlation (`vDSP_dotpr`) on a
///        decimated 4 kHz representation across lags `0 ... maxLagMs` (default 250 ms).
///        Peak `>= correlationThreshold` (default `0.35`) drops as `.acousticCorrelation`,
///        unless what the echo does not explain is as loud as the user usually is.
///     2. Energy ratio gate: if `userCleanRMS` is established, `youRMS < weakUserRMSFactor * userCleanRMS`
///        (default `0.25`), and `youRMS / othersRMS < energyRatioThreshold` (default `0.35`),
///        drops as `.energyRatio`. Strong `You` speech (`>= bargeInRMSFactor * userCleanRMS`)
///        with low correlation is always preserved as real barge-in.
///
///     3. `MeetingEchoCanceller` finds how much of `You` the speakers and the room explain. It catches what the
///        reflections hide from the correlation, and takes the echo out of what is kept.
///
/// Layer 2 (text similarity fallback, runs after `Others` and `You` decode):
///   - Compares normalized `You` text against the chronologically concatenated normalized
///     text of overlapping non-dropped `Others` segments (slack `overlapToleranceMs`).
///   - Similarity `>= similarityThreshold` (default `0.8`) drops as `.textSimilarity`.
///
/// Contains zero logging and retains zero audio beyond the bounded reference ring. macOS's own echo cancellation is
/// not a layer here: see `MeetingMicSource`.
struct MeetingEchoGuard: Sendable {
    struct Config: Equatable, Sendable {
        let sampleRate: Int
        let maxReferenceSeconds: Int
        let correlationSampleRate: Int
        let maxLagMs: Int
        /// Peak absolute normalized cross-correlation (`0...1`) above which `You` is dropped as acoustic echo.
        let correlationThreshold: Float
        /// Maximum `youRMS / othersRMS` ratio considered weak bleed in Layer 1 energy gate.
        let energyRatioThreshold: Float
        /// Fraction of `userCleanRMS` below which `You` is eligible for energy-ratio echo dropping.
        let weakUserRMSFactor: Float
        /// Explicit barge-in safeguard: `You` at or above this fraction of `userCleanRMS` is never dropped by energy ratio.
        let bargeInRMSFactor: Float
        /// The same, for what is left of a segment that does correlate with `Others`. Higher, because a
        /// room's reverberation is echo the correlation cannot explain.
        let talkOverRMSFactor: Float = 0.7
        /// Below this two voices have nothing in common; an echo is well above it.
        let unrelatedCorrelation: Float = 0.25
        /// Share of a segment's energy the others explain above which it is their echo. In simulated rooms an echo
        /// is above 0.3 and a voice of its own below 0.05.
        let explainedThreshold: Float = 0.2
        /// The same share above which their echo is taken out of it.
        let removableEcho: Float = 0.01
        /// Minimum RMS considered active speech (matches `MeetingEnergyActivityEstimator.absoluteFloorRMS`).
        let speechFloorRMS: Float
        /// Minimum overlap duration required before running correlation or treating `Others` as active.
        let minOverlapMs: Int
        /// Layer 2 normalized Levenshtein similarity threshold.
        let similarityThreshold: Double
        /// Layer 2 overlap tolerance in milliseconds on both ends of a segment.
        let overlapToleranceMs: Int
        /// Rolling retention horizon for Layer 2 normalized `Others` text entries.
        let textHistoryWindowMs: Int
        /// Maximum number of clean `You` RMS observations kept for the rolling median.
        let cleanRMSHistorySize: Int

        static let `default` = Config()

        init(
            sampleRate: Int = 16_000,
            maxReferenceSeconds: Int = 35,
            correlationSampleRate: Int = 4_000,
            maxLagMs: Int = 250,
            correlationThreshold: Float = 0.35,
            energyRatioThreshold: Float = 0.35,
            weakUserRMSFactor: Float = 0.25,
            bargeInRMSFactor: Float = 0.5,
            speechFloorRMS: Float = 0.008,
            minOverlapMs: Int = 200,
            similarityThreshold: Double = 0.8,
            overlapToleranceMs: Int = 500,
            textHistoryWindowMs: Int = 60_000,
            cleanRMSHistorySize: Int = 16
        ) {
            self.sampleRate = max(1_000, sampleRate)
            self.maxReferenceSeconds = max(1, maxReferenceSeconds)
            let validCorrRate = max(1_000, min(self.sampleRate, correlationSampleRate))
            let factor = max(1, self.sampleRate / validCorrRate)
            self.correlationSampleRate = self.sampleRate / factor
            self.maxLagMs = max(0, maxLagMs)
            self.correlationThreshold = correlationThreshold
            self.energyRatioThreshold = energyRatioThreshold
            self.weakUserRMSFactor = weakUserRMSFactor
            self.bargeInRMSFactor = max(weakUserRMSFactor, bargeInRMSFactor)
            self.speechFloorRMS = max(1e-5, speechFloorRMS)
            self.minOverlapMs = max(50, minOverlapMs)
            self.similarityThreshold = similarityThreshold
            self.overlapToleranceMs = max(0, overlapToleranceMs)
            self.textHistoryWindowMs = max(10_000, textHistoryWindowMs)
            self.cleanRMSHistorySize = max(1, cleanRMSHistorySize)
        }

        var decimationFactor: Int { max(1, sampleRate / correlationSampleRate) }
        var maxReferenceSamples: Int { sampleRate * maxReferenceSeconds }
        /// While speech waits to be read, as when the model is loading (38 MB).
        var maxWaitingReferenceSamples: Int { max(maxReferenceSamples, sampleRate * 600) }
        var maxLagSamples: Int { sampleRate * maxLagMs / 1_000 }
        var minOverlapSamples: Int { sampleRate * minOverlapMs / 1_000 }
    }

    /// Privacy-safe aggregate echo-guard counters (zero transcript text or audio).
    struct Metrics: Equatable, Sendable {
        var droppedByCorrelation: Int = 0
        var droppedByEnergy: Int = 0
        var droppedByText: Int = 0
        var keptYou: Int = 0
        var keptOthers: Int = 0

        var totalDropped: Int {
            droppedByCorrelation + droppedByEnergy + droppedByText
        }
    }

    private struct OthersTextEntry: Sendable {
        let startMs: Int
        let endMs: Int
        let normalizedText: String
    }

    /// Fixed-capacity circular buffer storing recent `Others` 16 kHz mono samples.
    /// Allocates once; writes and pruning perform zero heap allocations.
    private struct ReferenceRing: Sendable {
        private(set) var capacity: Int
        private var storage: [Float]
        private(set) var startSample: Int64 = 0
        private(set) var endSample: Int64 = 0

        var count: Int { Int(endSample - startSample) }

        init(capacity: Int) {
            self.capacity = max(1, capacity)
            self.storage = [Float](repeating: 0, count: self.capacity)
        }

        /// Keeps the newest audio that fits.
        mutating func resize(to newCapacity: Int) {
            guard newCapacity != capacity, newCapacity > 0 else { return }
            let end = endSample
            let kept = readSlice(from: max(startSample, end - Int64(newCapacity)), to: end)
            capacity = newCapacity
            storage = []
            startSample = 0
            endSample = 0
            if let kept { write(kept.samples, startSample: kept.startSample) }
        }

        mutating func write(_ samples: [Float], startSample newStart: Int64) {
            guard !samples.isEmpty, newStart >= 0 else { return }
            let cap = Int64(capacity)
            let newEnd = newStart + Int64(samples.count)

            if count == 0 {
                let keep = min(samples.count, capacity)
                let srcOffset = samples.count - keep
                let writeStart = newEnd - Int64(keep)
                copyIntoRing(samples, srcOffset: srcOffset, count: keep, dstGlobalStart: writeStart)
                startSample = writeStart
                endSample = newEnd
                return
            }

            if newStart >= endSample {
                let gap = newStart - endSample
                if gap >= cap || samples.count >= capacity {
                    let keep = min(samples.count, capacity)
                    let srcOffset = samples.count - keep
                    let writeStart = newEnd - Int64(keep)
                    copyIntoRing(samples, srcOffset: srcOffset, count: keep, dstGlobalStart: writeStart)
                    startSample = writeStart
                    endSample = newEnd
                    return
                }
                if gap > 0 {
                    zeroRing(from: endSample, count: Int(gap))
                }
                copyIntoRing(samples, srcOffset: 0, count: samples.count, dstGlobalStart: newStart)
                endSample = newEnd
                if endSample - startSample > cap {
                    startSample = endSample - cap
                }
                return
            }

            // Overlaps or precedes endSample (e.g., an out-of-order `Others` segment).
            if newEnd <= startSample { return }
            let targetEnd = max(endSample, newEnd)
            let minAllowedStart = max(0, targetEnd - cap)
            let writeStart = max(newStart, minAllowedStart)
            guard writeStart < newEnd else { return }
            let srcOffset = Int(writeStart - newStart)
            let copyCount = Int(newEnd - writeStart)
            copyIntoRing(samples, srcOffset: srcOffset, count: copyCount, dstGlobalStart: writeStart)
            startSample = min(max(startSample, minAllowedStart), writeStart)
            endSample = targetEnd
        }

        /// Copies the requested global sample range `[reqStart, reqEnd)` clamped to available audio.
        /// Returns `nil` if there is no overlap.
        func readSlice(from reqStart: Int64, to reqEnd: Int64) -> (startSample: Int64, samples: [Float])? {
            guard count > 0, reqEnd > reqStart else { return nil }
            let lo = max(reqStart, startSample)
            let hi = min(reqEnd, endSample)
            guard hi > lo else { return nil }
            let length = Int(hi - lo)
            var out = [Float](repeating: 0, count: length)
            let firstIndex = Int(lo % Int64(capacity))
            let firstChunk = min(length, capacity - firstIndex)
            storage.withUnsafeBufferPointer { src in
                out.withUnsafeMutableBufferPointer { dst in
                    guard let s = src.baseAddress, let d = dst.baseAddress else { return }
                    d.update(from: s + firstIndex, count: firstChunk)
                    let remaining = length - firstChunk
                    if remaining > 0 {
                        (d + firstChunk).update(from: s, count: remaining)
                    }
                }
            }
            return (lo, out)
        }

        mutating func clear(releaseMemory: Bool = false) {
            startSample = 0
            endSample = 0
            if releaseMemory {
                storage.removeAll(keepingCapacity: false)
            } else if storage.count == capacity {
                storage.withUnsafeMutableBufferPointer { buffer in
                    guard let base = buffer.baseAddress else { return }
                    base.update(repeating: 0, count: buffer.count)
                }
            } else {
                storage = [Float](repeating: 0, count: capacity)
            }
        }

        private mutating func ensureAllocated() {
            if storage.count != capacity {
                storage = [Float](repeating: 0, count: capacity)
                startSample = 0
                endSample = 0
            }
        }

        private mutating func copyIntoRing(_ samples: [Float], srcOffset: Int, count: Int, dstGlobalStart: Int64) {
            ensureAllocated()
            guard count > 0 else { return }
            let firstIndex = Int(dstGlobalStart % Int64(capacity))
            let firstChunk = min(count, capacity - firstIndex)
            samples.withUnsafeBufferPointer { src in
                storage.withUnsafeMutableBufferPointer { dst in
                    guard let s = src.baseAddress, let d = dst.baseAddress else { return }
                    (d + firstIndex).update(from: s + srcOffset, count: firstChunk)
                    let remaining = count - firstChunk
                    if remaining > 0 {
                        d.update(from: s + srcOffset + firstChunk, count: remaining)
                    }
                }
            }
        }

        private mutating func zeroRing(from dstGlobalStart: Int64, count: Int) {
            ensureAllocated()
            guard count > 0 else { return }
            let firstIndex = Int(dstGlobalStart % Int64(capacity))
            let firstChunk = min(count, capacity - firstIndex)
            storage.withUnsafeMutableBufferPointer { dst in
                guard let d = dst.baseAddress else { return }
                (d + firstIndex).update(repeating: 0, count: firstChunk)
                let remaining = count - firstChunk
                if remaining > 0 {
                    d.update(repeating: 0, count: remaining)
                }
            }
        }
    }

    let config: Config
    private var canceller: MeetingEchoCanceller
    private var referenceRing: ReferenceRing
    /// When the oldest `You` speech that has not been read yet began, `nil` when none waits.
    var oldestWaitingMs: Int?
    private var othersTextHistory: [OthersTextEntry] = []
    private var cleanYouRMSHistory: [Float] = []
    private var latestKnownTimeMs = 0
    private(set) var metrics = Metrics()
    /// False with headphones. Then a voice is never taken for an echo only because it is soft.
    var expectsEcho = true

    /// Current rolling median estimate of the user's clean speaking RMS (nil until clean `You` speech is observed).
    var userCleanRMS: Float? {
        guard !cleanYouRMSHistory.isEmpty else { return nil }
        let sorted = cleanYouRMSHistory.sorted()
        let mid = sorted.count / 2
        if sorted.count.isMultiple(of: 2) {
            return (sorted[mid - 1] + sorted[mid]) * 0.5
        }
        return sorted[mid]
    }

    var referenceSampleCount: Int { referenceRing.count }
    var referenceCapacity: Int { referenceRing.capacity }

    init(config: Config = .default) {
        self.config = config
        self.canceller = MeetingEchoCanceller(sampleRate: config.sampleRate)
        self.referenceRing = ReferenceRing(capacity: config.maxReferenceSamples)
    }

    /// Feeds 16 kHz mono `Others` audio into the bounded rolling reference ring.
    mutating func recordOthersAudio(_ samples: [Float], startMs: Int) {
        guard !samples.isEmpty, startMs >= 0 else { return }
        let startSample = Int64((Double(startMs) * Double(config.sampleRate) / 1_000.0).rounded())
        makeRoom(until: startSample + Int64(samples.count))
        referenceRing.write(samples, startSample: startSample)
        let endMs = startMs + Int((Double(samples.count) * 1_000.0 / Double(config.sampleRate)).rounded())
        if endMs > latestKnownTimeMs {
            latestKnownTimeMs = endMs
        }
    }

    /// The reference reaches back to the oldest speech still waiting to be compared with it.
    private mutating func makeRoom(until endSample: Int64) {
        var needed = 0
        if let oldestWaitingMs {
            let start = Int64(Double(oldestWaitingMs) * Double(config.sampleRate) / 1_000.0) - Int64(config.maxLagSamples)
            needed = Int(clamping: endSample - max(0, start))
        }
        if needed <= config.maxReferenceSamples {
            referenceRing.resize(to: config.maxReferenceSamples)
        } else if needed > referenceRing.capacity {
            referenceRing.resize(to: min(max(needed, referenceRing.capacity * 2), config.maxWaitingReferenceSamples))
        }
    }

    /// Records a kept `Others` transcript entry for Layer 2 text-similarity fallback.
    mutating func recordOthersTranscript(text: String, startMs: Int, endMs: Int) {
        let normalized = Self.normalize(text)
        guard !normalized.isEmpty else { return }
        othersTextHistory.append(OthersTextEntry(startMs: startMs, endMs: endMs, normalizedText: normalized))
        metrics.keptOthers += 1
        if endMs > latestKnownTimeMs {
            latestKnownTimeMs = endMs
        }
        pruneTextHistory()
    }

    /// A corrected `Others` line is also what its echo has to be compared with.
    mutating func reviseOthersTranscript(text: String, startMs: Int) {
        guard let index = othersTextHistory.lastIndex(where: { $0.startMs == startMs }) else { return }
        let normalized = Self.normalize(text)
        guard !normalized.isEmpty else { return }
        othersTextHistory[index] = OthersTextEntry(
            startMs: startMs, endMs: othersTextHistory[index].endMs, normalizedText: normalized
        )
    }

    /// Layer 1 acoustic evaluation for a candidate `You` segment.
    /// Does not mutate metrics; call `evaluateAndRecordAcoustic` inside the pipeline.
    mutating func evaluateAcoustic(segment: MeetingSpeechSegment) -> MeetingEchoEvaluation {
        guard segment.track == .you else { return .keep }
        var samplesWithoutEcho: [Float]?
        var evaluation = judge(segment, samplesWithoutEcho: &samplesWithoutEcho)
        if !evaluation.shouldDrop { evaluation.samplesWithoutEcho = samplesWithoutEcho }
        return evaluation
    }

    private mutating func judge(_ segment: MeetingSpeechSegment, samplesWithoutEcho: inout [Float]?) -> MeetingEchoEvaluation {
        let youStartSample = Int64((Double(segment.startMs) * Double(config.sampleRate) / 1_000.0).rounded())
        let youEndSample = youStartSample + Int64(segment.samples.count)
        let refStartReq = max(0, youStartSample - Int64(config.maxLagSamples))
        let youRMS = segment.rms

        let isUsualLevel = userCleanRMS.map { youRMS >= $0 * config.bargeInRMSFactor } ?? false
        guard let ref = referenceRing.readSlice(from: refStartReq, to: youEndSample) else {
            // What the others said then is no longer known, so this says nothing about how loud the person is.
            if referenceRing.count > 0, youEndSample <= referenceRing.startSample { return .keep }
            // No overlapping `Others` audio -> treat as clean `You` speech.
            recordCleanYouRMSIfSpeech(youRMS)
            return isUsualLevel || !expectsEcho ? .ownVoice : .keep
        }

        let (othersActiveRMS, activeSamples) = Self.activeRMS(
            of: ref.samples,
            blockSize: max(160, config.sampleRate / 10), // 100 ms blocks
            floorRMS: config.speechFloorRMS * 0.5
        )
        let minActiveForSpeech = max(config.minOverlapSamples, segment.samples.count / 5)
        let othersIsActive = othersActiveRMS >= config.speechFloorRMS && activeSamples >= minActiveForSpeech

        guard othersIsActive else {
            recordCleanYouRMSIfSpeech(youRMS)
            // With nobody else talking, "Bom dia" after "Bom dia" is an answer, however soft: a tenth of a
            // second is the end of their word at most. More may be what the speakers put here.
            return isUsualLevel || !expectsEcho || activeSamples <= config.sampleRate / 10 ? .ownVoice : .keep
        }

        let energyRatio = youRMS / max(othersActiveRMS, 1e-6)
        var peakCorrelation = Self.peakNormalizedCorrelation(
            you: segment.samples,
            youStartSample: youStartSample,
            othersRef: ref.samples,
            refStartSample: ref.startSample,
            decimationFactor: config.decimationFactor,
            maxLagSamples: config.maxLagSamples,
            minOverlapSamples: config.minOverlapSamples
        )
        // In a real room the reflections hide the direct echo, and the correlation with it. What the speakers
        // and the room together explain does not have that problem.
        let result = canceller.cancel(
            segment.samples, reference: reference(ref, from: youStartSample - Int64(canceller.taps), to: youEndSample)
        )
        let explained = result.explained
        let soundsLikeTheOthers = (peakCorrelation ?? 0) >= config.correlationThreshold || explained >= config.explainedThreshold
        peakCorrelation = max(peakCorrelation ?? 0, explained.squareRoot())
        if explained >= config.removableEcho { samplesWithoutEcho = result.samples }

        // What the echo cannot explain. As loud as this person usually is, it is this person talking
        // over the others, and dropping the segment would lose their words. Loud speakers also bend the sound,
        // which no filter explains: when most of it is echo, some moment has to stand out from it.
        let ownRMS = youRMS * max(0, 1 - pow(peakCorrelation ?? 0, 2)).squareRoot()
        let own = ownVoice(
            in: samplesWithoutEcho ?? segment.samples, startSample: youStartSample, reference: ref.samples, referenceStart: ref.startSample
        )
        let isAsLoudAsUsual = userCleanRMS.map { ownRMS >= $0 * config.talkOverRMSFactor } ?? false
        let talksOver = isAsLoudAsUsual && (explained < 0.5 || !own.parts.isEmpty)

        // A word begins and ends softer than its middle.
        func withMargins(_ parts: [Range<Int>]) -> [Range<Int>] {
            let block = config.sampleRate / 10
            return parts.map { max(0, $0.lowerBound - 3 * block)..<min(segment.samples.count, $0.upperBound + 4 * block) }
        }
        func correlation(of samples: [Float], from start: Int = 0, minOverlap: Int) -> Float {
            Self.peakNormalizedCorrelation(
                you: samples, youStartSample: youStartSample + Int64(start), othersRef: ref.samples, refStartSample: ref.startSample,
                decimationFactor: config.decimationFactor, maxLagSamples: config.maxLagSamples, minOverlapSamples: minOverlap
            ) ?? 0
        }

        // Someone who interrupts the others, or answers right after them, shares one segment with their echo.
        // What still sounds like the others is a loud moment of the echo and not a reply.
        func reply() -> MeetingEchoEvaluation? {
            let replies = own.parts.filter {
                correlation(of: Array(segment.samples[$0]), from: $0.lowerBound, minOverlap: config.sampleRate / 10) < config.correlationThreshold
            }
            guard !replies.isEmpty else { return nil }
            return MeetingEchoEvaluation(
                shouldDrop: false, reason: nil, correlation: peakCorrelation, energyRatio: energyRatio,
                textSimilarity: nil, ownParts: withMargins(replies)
            )
        }

        // A segment that is kept loses the echo around the voice, but only what is proven to be echo and
        // never from someone who talks for most of it or over an echo about as loud as they are.
        func partsWithoutEcho() -> [Range<Int>]? {
            let parts = withMargins(own.parts)
            guard !parts.isEmpty, parts.reduce(0, { $0 + $1.count }) * 2 < segment.samples.count,
                  userCleanRMS.map({ own.echoRMS <= $0 * 0.5 }) ?? true else { return nil }
            var rest = segment.samples
            for part in parts { rest.replaceSubrange(part, with: repeatElement(0, count: part.count)) }
            return correlation(of: rest, minOverlap: config.minOverlapSamples) >= 0.5 ? parts : nil
        }

        if soundsLikeTheOthers, !talksOver {
            if let reply = reply() { return reply }
            return MeetingEchoEvaluation(
                shouldDrop: true,
                reason: .acousticCorrelation,
                correlation: peakCorrelation,
                energyRatio: energyRatio,
                textSimilarity: nil
            )
        }

        // Energy ratio gate with explicit barge-in safeguard.
        if let cleanRMS = userCleanRMS {
            if youRMS >= cleanRMS * config.bargeInRMSFactor {
                return MeetingEchoEvaluation(
                    shouldDrop: false,
                    reason: nil,
                    correlation: peakCorrelation,
                    energyRatio: energyRatio,
                    textSimilarity: nil,
                    ownParts: partsWithoutEcho(),
                    isOwnVoice: (peakCorrelation ?? 0) < config.unrelatedCorrelation
                )
            }
            if expectsEcho, youRMS < cleanRMS * config.weakUserRMSFactor && energyRatio < config.energyRatioThreshold {
                if let reply = reply() { return reply }
                return MeetingEchoEvaluation(
                    shouldDrop: true,
                    reason: .energyRatio,
                    correlation: peakCorrelation,
                    energyRatio: energyRatio,
                    textSimilarity: nil
                )
            }
        }

        return MeetingEchoEvaluation(
            shouldDrop: false,
            reason: nil,
            correlation: peakCorrelation,
            energyRatio: energyRatio,
            textSimilarity: nil,
            ownParts: partsWithoutEcho(),
            isOwnVoice: !expectsEcho && (peakCorrelation ?? 0) < config.unrelatedCorrelation
        )
    }

    /// Exactly the asked samples, silent where nothing is known.
    private func reference(_ known: (startSample: Int64, samples: [Float]), from start: Int64, to end: Int64) -> [Float] {
        let before = max(0, Int(known.startSample - start)), skipped = max(0, Int(start - known.startSample))
        let samples = [Float](repeating: 0, count: before) + known.samples.dropFirst(skipped)
        return samples + [Float](repeating: 0, count: max(0, Int(end - start) - samples.count))
    }

    /// Where this person speaks, also over the others: at least 0.3 s within 0.5 s, much louder than the
    /// echo can be at that moment. A pause of up to 1.5 s belongs to it. `echoRMS` is how loud the echo usually is in this segment.
    private func ownVoice(
        in samples: [Float], startSample: Int64, reference: [Float], referenceStart: Int64
    ) -> (parts: [Range<Int>], echoRMS: Float) {
        let block = config.sampleRate / 10
        func level(_ samples: [Float], _ start: Int) -> Float {
            let from = max(0, start), to = min(samples.count, start + block)
            return from < to ? MeetingSegmenter.rms(of: samples[from..<to]) : 0
        }
        func median(_ values: [Float]) -> Float { values.isEmpty ? 0 : values.sorted()[(values.count - 1) / 2] }

        let starts = Array(stride(from: 0, to: samples.count - block + 1, by: block))
        let levels = starts.map { level(samples, $0) }
        // An echo arrives late and rings on, so what counts is the loudest of the last moments.
        let offset = Int(startSample - referenceStart)
        let others = starts.map { start in (0...3).map { level(reference, offset + start - $0 * block) }.max() ?? 0 }
        let isActive = others.map { $0 > config.speechFloorRMS * 0.5 }
        // How much of the others' voice the room gives back. An interruption is too short to move the median.
        let gain = median(starts.indices.filter { isActive[$0] }.map { levels[$0] / others[$0] })
        let isOwn = starts.indices.map { levels[$0] >= max(config.speechFloorRMS, 2.5 * gain * others[$0]) }

        var parts: [Range<Int>] = []
        for index in starts.indices where isOwn[index] {
            guard isOwn[max(0, index - 2)...min(isOwn.count - 1, index + 2)].count(where: { $0 }) >= 3 else { continue }
            let end = starts[index] + block
            if let last = parts.last, starts[index] - last.upperBound <= 15 * block {
                parts[parts.count - 1] = last.lowerBound..<end
            } else {
                parts.append(starts[index]..<end)
            }
        }
        return (parts, gain * median(starts.indices.filter { isActive[$0] }.map { others[$0] }))
    }

    /// The usual level belongs to one microphone.
    mutating func forgetUsualLevel() {
        cleanYouRMSHistory.removeAll()
        forgetRoom()
    }

    /// The echo comes from other speakers now.
    mutating func forgetRoom() {
        canceller.forget()
    }

    /// Evaluates Layer 1 acoustic rules and increments drop metrics when dropped.
    mutating func evaluateAndRecordAcoustic(segment: MeetingSpeechSegment) -> MeetingEchoEvaluation {
        let evaluation = evaluateAcoustic(segment: segment)
        if evaluation.shouldDrop {
            recordDropMetric(evaluation.reason)
        }
        return evaluation
    }

    /// Layer 2 text-similarity fallback for a candidate `You` transcript line.
    func evaluateText(text: String, startMs: Int, endMs: Int) -> MeetingEchoEvaluation {
        let normYou = Self.normalize(text)
        guard !normYou.isEmpty else { return .keep }

        let tolerance = config.overlapToleranceMs
        let overlapping = othersTextHistory
            .filter { other in
                (startMs - tolerance) < other.endMs && (other.startMs - tolerance) < endMs
            }
            .sorted {
                if $0.startMs != $1.startMs { return $0.startMs < $1.startMs }
                return $0.endMs < $1.endMs
            }

        guard !overlapping.isEmpty else { return .keep }
        let concatenatedOthers = overlapping.map(\.normalizedText).joined(separator: " ")
        guard !concatenatedOthers.isEmpty else { return .keep }

        let similarity = Self.normalizedSimilarity(normYou, concatenatedOthers)
        if similarity >= config.similarityThreshold {
            return MeetingEchoEvaluation(
                shouldDrop: true,
                reason: .textSimilarity,
                correlation: nil,
                energyRatio: nil,
                textSimilarity: similarity
            )
        }
        return MeetingEchoEvaluation(
            shouldDrop: false,
            reason: nil,
            correlation: nil,
            energyRatio: nil,
            textSimilarity: similarity
        )
    }

    /// Full layered evaluation (Layer 1 acoustic + Layer 2 text similarity) for a decoded `You` segment,
    /// recording either the drop reason or `keptYou`.
    mutating func evaluateAndRecord(
        segment: MeetingSpeechSegment,
        text: String
    ) -> MeetingEchoEvaluation {
        guard segment.track == .you else {
            recordOthersTranscript(text: text, startMs: segment.startMs, endMs: segment.endMs)
            return .keep
        }

        let acoustic = evaluateAcoustic(segment: segment)
        if acoustic.shouldDrop {
            recordDropMetric(acoustic.reason)
            return acoustic
        }

        let textEval = acoustic.isOwnVoice ? .keep : evaluateText(text: text, startMs: segment.startMs, endMs: segment.endMs)
        if textEval.shouldDrop {
            metrics.droppedByText += 1
            return MeetingEchoEvaluation(
                shouldDrop: true,
                reason: .textSimilarity,
                correlation: acoustic.correlation,
                energyRatio: acoustic.energyRatio,
                textSimilarity: textEval.textSimilarity
            )
        }

        metrics.keptYou += 1
        return MeetingEchoEvaluation(
            shouldDrop: false,
            reason: nil,
            correlation: acoustic.correlation,
            energyRatio: acoustic.energyRatio,
            textSimilarity: textEval.textSimilarity
        )
    }

    /// Records a `keptYou` after Layer 1 passed and Layer 2 also passed.
    mutating func recordKeptYou() {
        metrics.keptYou += 1
    }

    /// Records a Layer 2 text drop.
    mutating func recordTextDrop() {
        metrics.droppedByText += 1
    }

    /// Clears all buffered audio, text history, clean-RMS history, and metrics.
    mutating func reset(releaseAudioMemory: Bool = false) {
        referenceRing.clear(releaseMemory: releaseAudioMemory)
        canceller.forget()
        othersTextHistory.removeAll(keepingCapacity: false)
        cleanYouRMSHistory.removeAll(keepingCapacity: false)
        latestKnownTimeMs = 0
        metrics = Metrics()
    }

    /// Drops retained `Others` audio (e.g., on memory pressure or sleep) while keeping numeric metrics.
    mutating func releaseAudioBuffer() {
        referenceRing.clear(releaseMemory: true)
    }

    private mutating func recordCleanYouRMSIfSpeech(_ rms: Float) {
        guard rms >= config.speechFloorRMS else { return }
        cleanYouRMSHistory.append(rms)
        if cleanYouRMSHistory.count > config.cleanRMSHistorySize {
            cleanYouRMSHistory.removeFirst(cleanYouRMSHistory.count - config.cleanRMSHistorySize)
        }
    }

    private mutating func recordDropMetric(_ reason: MeetingEchoDropReason?) {
        switch reason {
        case .acousticCorrelation: metrics.droppedByCorrelation += 1
        case .energyRatio: metrics.droppedByEnergy += 1
        case .textSimilarity: metrics.droppedByText += 1
        case nil: break
        }
    }

    private mutating func pruneTextHistory() {
        let cutoff = min(latestKnownTimeMs, oldestWaitingMs ?? .max) - config.textHistoryWindowMs
        guard cutoff > 0 else { return }
        othersTextHistory.removeAll { $0.endMs < cutoff }
    }

    // MARK: - Signal Processing (Accelerate / vDSP)

    /// Peak absolute normalized cross-correlation across speaker-to-mic delays `0 ... maxLagSamples`
    /// evaluated on decimated mono signals using `vDSP_dotpr` and `Double` prefix-sum energies.
    static func peakNormalizedCorrelation(
        you: [Float],
        youStartSample: Int64,
        othersRef: [Float],
        refStartSample: Int64,
        decimationFactor: Int,
        maxLagSamples: Int,
        minOverlapSamples: Int
    ) -> Float? {
        let factor = max(1, decimationFactor)
        let yDec = decimateBoxcar(you, factor: factor)
        let oDec = decimateBoxcar(othersRef, factor: factor)
        let minOverlapDec = max(16, minOverlapSamples / factor)
        guard yDec.count >= minOverlapDec, oDec.count >= minOverlapDec else { return nil }

        let yStartDec = youStartSample / Int64(factor)
        let rStartDec = refStartSample / Int64(factor)
        let maxLagDec = max(0, maxLagSamples / factor)

        let yPrefix = squaredPrefixSum(yDec)
        let oPrefix = squaredPrefixSum(oDec)

        let yCount = yDec.count
        let oCount = oDec.count
        var bestCorrelation: Float = 0
        var evaluatedAnyLag = false

        yDec.withUnsafeBufferPointer { yBuf in
            oDec.withUnsafeBufferPointer { oBuf in
                guard let yPtr = yBuf.baseAddress, let oPtr = oBuf.baseAddress else { return }
                for lag in 0...maxLagDec {
                    // `you[i]` corresponds to `others` at global index `yStartDec + i - lag`.
                    let oOffset = Int(yStartDec - Int64(lag) - rStartDec)
                    let iStart = max(0, -oOffset)
                    let iEnd = min(yCount, oCount - oOffset)
                    let overlapLen = iEnd - iStart
                    guard overlapLen >= minOverlapDec else { continue }

                    let eY = yPrefix[iEnd] - yPrefix[iStart]
                    let eO = oPrefix[iEnd + oOffset] - oPrefix[iStart + oOffset]
                    let denomSq = eY * eO
                    guard denomSq > 1e-12 else { continue }

                    var dot: Float = 0
                    vDSP_dotpr(yPtr + iStart, 1, oPtr + iStart + oOffset, 1, &dot, vDSP_Length(overlapLen))
                    let ncc = abs(Double(dot)) / denomSq.squareRoot()
                    if ncc.isFinite {
                        evaluatedAnyLag = true
                        let value = Float(min(1.0, ncc))
                        if value > bestCorrelation {
                            bestCorrelation = value
                        }
                    }
                }
            }
        }
        return evaluatedAnyLag ? bestCorrelation : nil
    }

    static func decimateBoxcar(_ samples: [Float], factor: Int) -> [Float] {
        guard factor > 1 else { return samples }
        let outCount = samples.count / factor
        guard outCount > 0 else { return [] }
        let scale = 1.0 / Float(factor)
        var out = [Float](repeating: 0, count: outCount)
        samples.withUnsafeBufferPointer { src in
            guard let s = src.baseAddress else { return }
            out.withUnsafeMutableBufferPointer { dst in
                guard let d = dst.baseAddress else { return }
                for i in 0..<outCount {
                    var sum: Float = 0
                    let base = i * factor
                    for k in 0..<factor {
                        sum += s[base + k]
                    }
                    d[i] = sum * scale
                }
            }
        }
        return out
    }

    private static func squaredPrefixSum(_ samples: [Float]) -> [Double] {
        var prefix = [Double](repeating: 0, count: samples.count + 1)
        var acc: Double = 0
        for i in samples.indices {
            let v = Double(samples[i])
            acc += v * v
            prefix[i + 1] = acc
        }
        return prefix
    }

    private static func activeRMS(
        of samples: [Float],
        blockSize: Int,
        floorRMS: Float
    ) -> (rms: Float, activeSamples: Int) {
        guard !samples.isEmpty else { return (0, 0) }
        let step = max(1, blockSize)
        var weightedEnergy: Double = 0
        var activeCount = 0
        var offset = 0
        while offset < samples.count {
            let end = min(offset + step, samples.count)
            let blockRMS = MeetingSegmenter.rms(of: samples[offset..<end])
            if blockRMS >= floorRMS {
                let len = end - offset
                weightedEnergy += Double(blockRMS * blockRMS) * Double(len)
                activeCount += len
            }
            offset = end
        }
        guard activeCount > 0 else { return (0, 0) }
        let rms = Float((weightedEnergy / Double(activeCount)).squareRoot())
        return (rms.isFinite ? rms : 0, activeCount)
    }

    // MARK: - Text Normalization & Similarity

    static func normalize(_ text: String) -> String {
        let folded = text
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .lowercased()
        var out = ""
        out.reserveCapacity(folded.count)
        var lastWasSpace = true
        for scalar in folded.unicodeScalars {
            if CharacterSet.alphanumerics.contains(scalar) {
                out.unicodeScalars.append(scalar)
                lastWasSpace = false
            } else if !lastWasSpace {
                out.append(" ")
                lastWasSpace = true
            }
        }
        if out.last == " " { out.removeLast() }
        return out
    }

    /// `1.0 - (levenshteinDistance(a, b) / max(a.count, b.count))`, in `[0, 1]`.
    static func normalizedSimilarity(_ a: String, _ b: String) -> Double {
        if a.isEmpty || b.isEmpty { return 0 }
        if a == b { return 1 }
        let lhs = Array(a.unicodeScalars)
        let rhs = Array(b.unicodeScalars)
        let longest = max(lhs.count, rhs.count)
        var prev = Array(0...rhs.count)
        var curr = Array(repeating: 0, count: rhs.count + 1)
        for i in 1...lhs.count {
            curr[0] = i
            for j in 1...rhs.count {
                let cost = lhs[i - 1] == rhs[j - 1] ? 0 : 1
                curr[j] = min(
                    prev[j] + 1,
                    curr[j - 1] + 1,
                    prev[j - 1] + cost
                )
            }
            swap(&prev, &curr)
        }
        return 1.0 - (Double(prev[rhs.count]) / Double(longest))
    }
}
