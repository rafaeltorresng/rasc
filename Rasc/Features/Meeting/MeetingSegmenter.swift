import Accelerate
import Foundation

/// Evaluates whether a 16 kHz mono frame chunk contains speech, returning a probability in `[0, 1]`.
protocol MeetingSpeechActivityEstimator: Sendable {
    mutating func speechProbability(for chunk: ArraySlice<Float>) -> Float
}

/// Pure offline adaptive-energy VAD estimator. Zero network access or model files required.
/// Tracks a slow-rising / fast-falling noise floor in RMS and triggers when energy exceeds
/// both an absolute floor and a relative SNR threshold.
struct MeetingEnergyActivityEstimator: MeetingSpeechActivityEstimator, Sendable {
    var absoluteFloorRMS: Float
    var snrMultiplier: Float
    private var noiseFloorRMS: Float
    private var initialized = false

    init(absoluteFloorRMS: Float = 0.008, snrMultiplier: Float = 3.0) {
        self.absoluteFloorRMS = absoluteFloorRMS
        self.snrMultiplier = snrMultiplier
        self.noiseFloorRMS = absoluteFloorRMS * 0.5
    }

    mutating func speechProbability(for chunk: ArraySlice<Float>) -> Float {
        let rms = MeetingSegmenter.rms(of: chunk)
        if !initialized {
            noiseFloorRMS = min(max(rms, 0.001), absoluteFloorRMS)
            initialized = true
        }
        let threshold = max(absoluteFloorRMS, noiseFloorRMS * snrMultiplier)
        if rms < threshold {
            if rms < noiseFloorRMS {
                noiseFloorRMS = 0.7 * noiseFloorRMS + 0.3 * rms
            } else {
                noiseFloorRMS = 0.98 * noiseFloorRMS + 0.02 * rms
            }
            return min(0.49, rms / max(threshold, 1e-6) * 0.45)
        }
        return min(1.0, 0.6 + (rms - threshold) / max(threshold * 2.0, 1e-6) * 0.4)
    }
}

/// Per-track streaming segmenter enforcing:
/// - cuts at speech pauses (`silenceHangoverMs`)
/// - minimum segment duration (`minDurationMs`, default 1_000 ms)
/// - maximum segment duration (`maxDurationMs`, default 30_000 ms), force-cutting at the
///   midpoint of the quietest 300 ms window within `cutSearchTailMs` near 30 s
/// - clean trailing speech flush on stop with zero retained audio afterward
struct MeetingSegmenter: Sendable {
    struct Config: Sendable, Equatable {
        let sampleRate: Int
        let frameSize: Int
        let minDurationMs: Int
        let maxDurationMs: Int
        let silenceHangoverMs: Int
        let preRollMs: Int
        let speechThreshold: Float
        let silenceThreshold: Float
        let quietWindowMs: Int
        let cutSearchTailMs: Int
        let minFlushSpeechMs: Int
        let minSpeechMs: Int

        static let `default` = Config()

        init(
            sampleRate: Int = 16_000,
            frameSize: Int = 4_096, // 256 ms at 16 kHz
            minDurationMs: Int = 1_000,
            maxDurationMs: Int = 30_000,
            silenceHangoverMs: Int = 700,
            preRollMs: Int = 256,
            speechThreshold: Float = 0.5,
            silenceThreshold: Float = 0.35,
            quietWindowMs: Int = 300,
            cutSearchTailMs: Int = 4_000,
            minFlushSpeechMs: Int = 250,
            minSpeechMs: Int = 500
        ) {
            self.sampleRate = sampleRate
            self.frameSize = max(160, frameSize)
            self.minDurationMs = max(0, minDurationMs)
            self.maxDurationMs = max(minDurationMs + 1_000, maxDurationMs)
            self.silenceHangoverMs = max(100, silenceHangoverMs)
            self.preRollMs = max(0, preRollMs)
            self.speechThreshold = speechThreshold
            self.silenceThreshold = silenceThreshold
            self.quietWindowMs = max(50, quietWindowMs)
            self.cutSearchTailMs = max(quietWindowMs, cutSearchTailMs)
            self.minFlushSpeechMs = max(0, minFlushSpeechMs)
            self.minSpeechMs = max(0, minSpeechMs)
        }

        var minSamples: Int { sampleRate * minDurationMs / 1_000 }
        var maxSamples: Int { sampleRate * maxDurationMs / 1_000 }
        var silenceHangoverSamples: Int { sampleRate * silenceHangoverMs / 1_000 }
        var preRollSamples: Int { sampleRate * preRollMs / 1_000 }
        var quietWindowSamples: Int { sampleRate * quietWindowMs / 1_000 }
        var cutSearchTailSamples: Int { sampleRate * cutSearchTailMs / 1_000 }
        var minFlushSpeechSamples: Int { sampleRate * minFlushSpeechMs / 1_000 }
        var minSpeechSamples: Int { sampleRate * minSpeechMs / 1_000 }
    }

    let track: MeetingSpeaker
    let config: Config

    private var pendingSamples: [Float] = []
    private var pendingReadOffset = 0
    private var pendingStartSampleIndex: Int64 = 0

    private var preRoll: [Float] = []
    private var activeBuffer: [Float] = []
    private var activeStartSampleIndex: Int64 = 0
    private var isSpeaking = false
    private var trailingSilenceSamples = 0
    private var activeSpeechSamples = 0

    init(track: MeetingSpeaker, config: Config = .default) {
        self.track = track
        self.config = config
    }

    /// Number of audio samples currently retained in memory across all internal buffers.
    var bufferedSampleCount: Int {
        (pendingSamples.count - pendingReadOffset) + preRoll.count + activeBuffer.count
    }

    /// Feeds new 16 kHz mono samples and returns any completed segments.
    mutating func push(
        _ samples: [Float],
        enqueuedAtMs: Int = 0,
        estimator: inout some MeetingSpeechActivityEstimator
    ) -> [MeetingSpeechSegment] {
        guard !samples.isEmpty else { return [] }
        pendingSamples.append(contentsOf: samples)

        var emitted: [MeetingSpeechSegment] = []
        let step = config.frameSize
        while pendingSamples.count - pendingReadOffset >= step {
            let range = pendingReadOffset..<(pendingReadOffset + step)
            let probability = estimator.speechProbability(for: pendingSamples[range])
            let chunk = Array(pendingSamples[range])
            pendingReadOffset += step
            if let segment = consumeFrame(
                chunk,
                frameStartSample: pendingStartSampleIndex,
                probability: probability,
                enqueuedAtMs: enqueuedAtMs
            ) {
                emitted.append(segment)
            }
            pendingStartSampleIndex += Int64(step)
        }
        compactPendingIfNeeded()
        return emitted
    }

    /// Flushes any remaining buffered speech at end-of-session and discards all retained audio.
    mutating func flush(enqueuedAtMs: Int = 0) -> [MeetingSpeechSegment] {
        var emitted: [MeetingSpeechSegment] = []
        if pendingReadOffset < pendingSamples.count {
            let tail = pendingSamples[pendingReadOffset...]
            if isSpeaking {
                activeBuffer.append(contentsOf: tail)
            }
            pendingStartSampleIndex += Int64(tail.count)
        }
        pendingSamples.removeAll(keepingCapacity: false)
        pendingReadOffset = 0

        if isSpeaking && !activeBuffer.isEmpty {
            while activeBuffer.count > config.maxSamples {
                emitted.append(forceCut(enqueuedAtMs: enqueuedAtMs))
            }
            let hasEnoughSpeech = activeSpeechSamples >= config.minFlushSpeechSamples
            if activeBuffer.count >= config.minSamples {
                emitted.append(makeSegment(from: activeBuffer, startSample: activeStartSampleIndex, enqueuedAtMs: enqueuedAtMs))
            } else if hasEnoughSpeech {
                // Pad short trailing speech up to minDurationMs so ASR receives >= 1 s.
                var padded = activeBuffer
                let padCount = config.minSamples - padded.count
                if padCount > 0 {
                    padded.append(contentsOf: repeatElement(0, count: padCount))
                }
                emitted.append(makeSegment(from: padded, startSample: activeStartSampleIndex, enqueuedAtMs: enqueuedAtMs))
            }
        }
        reset()
        return emitted
    }

    /// Drops all retained audio and resets VAD state immediately.
    mutating func reset() {
        pendingSamples.removeAll(keepingCapacity: false)
        pendingReadOffset = 0
        pendingStartSampleIndex = 0
        resetActiveState(releaseCapacity: true)
        preRoll.removeAll(keepingCapacity: false)
    }

    private mutating func consumeFrame(
        _ chunk: [Float],
        frameStartSample: Int64,
        probability: Float,
        enqueuedAtMs: Int
    ) -> MeetingSpeechSegment? {
        let isSpeech = isSpeaking
            ? probability >= config.silenceThreshold
            : probability >= config.speechThreshold

        if !isSpeaking {
            if isSpeech {
                isSpeaking = true
                activeStartSampleIndex = max(0, frameStartSample - Int64(preRoll.count))
                activeBuffer = preRoll
                activeBuffer.append(contentsOf: chunk)
                preRoll.removeAll(keepingCapacity: false)
                trailingSilenceSamples = 0
                activeSpeechSamples = chunk.count
            } else {
                appendPreRoll(chunk)
            }
            return nil
        }

        activeBuffer.append(contentsOf: chunk)
        if isSpeech {
            trailingSilenceSamples = 0
            activeSpeechSamples += chunk.count
        } else {
            trailingSilenceSamples += chunk.count
        }

        if activeBuffer.count >= config.maxSamples {
            return forceCut(enqueuedAtMs: enqueuedAtMs)
        }

        if trailingSilenceSamples >= config.silenceHangoverSamples {
            if activeBuffer.count >= config.minSamples && activeSpeechSamples >= config.minSpeechSamples {
                let segment = makeSegment(
                    from: activeBuffer,
                    startSample: activeStartSampleIndex,
                    enqueuedAtMs: enqueuedAtMs
                )
                resetActiveState(releaseCapacity: true)
                return segment
            } else {
                // Too short (< minDurationMs or < minSpeechMs); drop transient blip cleanly.
                resetActiveState(releaseCapacity: true)
                return nil
            }
        }

        return nil
    }

    private mutating func forceCut(enqueuedAtMs: Int) -> MeetingSpeechSegment {
        let cutIndex = Self.findQuietestCutIndex(
            in: activeBuffer,
            minSamples: config.minSamples,
            searchTailSamples: config.cutSearchTailSamples,
            quietWindowSamples: config.quietWindowSamples
        )
        let clampedCut = max(1, min(cutIndex, activeBuffer.count))
        let piece = Array(activeBuffer[0..<clampedCut])
        let segment = makeSegment(from: piece, startSample: activeStartSampleIndex, enqueuedAtMs: enqueuedAtMs)

        let remainder = Array(activeBuffer[clampedCut...])
        activeStartSampleIndex += Int64(clampedCut)
        activeBuffer = remainder
        isSpeaking = !remainder.isEmpty
        trailingSilenceSamples = 0
        activeSpeechSamples = remainder.count
        return segment
    }

    private mutating func compactPendingIfNeeded() {
        let remaining = pendingSamples.count - pendingReadOffset
        if remaining == 0 {
            if pendingSamples.capacity > config.frameSize * 4 {
                pendingSamples.removeAll(keepingCapacity: false)
            } else {
                pendingSamples.removeAll(keepingCapacity: true)
            }
            pendingReadOffset = 0
        } else if pendingReadOffset >= config.frameSize * 4 {
            pendingSamples.removeFirst(pendingReadOffset)
            pendingReadOffset = 0
        }
    }

    /// Finds the midpoint of the quietest `quietWindowSamples` window in the trailing
    /// `searchTailSamples` of `buffer`, never cutting earlier than `minSamples`.
    static func findQuietestCutIndex(
        in buffer: [Float],
        minSamples: Int,
        searchTailSamples: Int,
        quietWindowSamples: Int
    ) -> Int {
        guard !buffer.isEmpty else { return 0 }
        let total = buffer.count
        let win = max(1, min(quietWindowSamples, total))
        let searchStart = max(minSamples - win / 2, total - searchTailSamples)
        let clampedStart = max(0, min(searchStart, total - win))

        let strideStep = max(1, win / 10) // ~30 ms hop for 300 ms window
        var bestMid = total
        var bestEnergy = Float.infinity

        var start = clampedStart
        while start + win <= total {
            let energy = rms(of: buffer[start..<(start + win)])
            if energy < bestEnergy {
                bestEnergy = energy
                bestMid = start + win / 2
            }
            start += strideStep
        }

        return max(min(minSamples, total), min(bestMid, total))
    }

    static func rms(of slice: ArraySlice<Float>) -> Float {
        slice.withUnsafeBufferPointer { buffer in
            guard buffer.baseAddress != nil, !buffer.isEmpty else { return 0 }
            let value = vDSP.rootMeanSquare(buffer)
            return value.isFinite ? value : 0
        }
    }

    private mutating func appendPreRoll(_ chunk: [Float]) {
        guard config.preRollSamples > 0 else { return }
        preRoll.append(contentsOf: chunk)
        if preRoll.count > config.preRollSamples {
            preRoll.removeFirst(preRoll.count - config.preRollSamples)
        }
    }

    private mutating func resetActiveState(releaseCapacity: Bool) {
        activeBuffer.removeAll(keepingCapacity: !releaseCapacity)
        activeStartSampleIndex = 0
        isSpeaking = false
        trailingSilenceSamples = 0
        activeSpeechSamples = 0
    }

    private func makeSegment(from samples: [Float], startSample: Int64, enqueuedAtMs: Int) -> MeetingSpeechSegment {
        let startMs = Int((Double(startSample) * 1_000.0 / Double(config.sampleRate)).rounded())
        let endSample = startSample + Int64(samples.count)
        let endMs = Int((Double(endSample) * 1_000.0 / Double(config.sampleRate)).rounded())
        let energy = Self.rms(of: samples[...])
        return MeetingSpeechSegment(
            track: track,
            startMs: startMs,
            endMs: endMs,
            samples: samples,
            rms: energy,
            enqueuedAtMs: enqueuedAtMs
        )
    }
}
