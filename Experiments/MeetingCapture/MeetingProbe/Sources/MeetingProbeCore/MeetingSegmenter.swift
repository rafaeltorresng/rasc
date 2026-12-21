import Accelerate
import Foundation

/// Evaluates whether a 16 kHz mono frame chunk contains speech, returning a probability in [0, 1].
public protocol SpeechActivityEstimator: Sendable {
    mutating func speechProbability(for chunk: ArraySlice<Float>) -> Float
}

/// Async counterpart for ML-backed estimators such as FluidAudio's Silero `VadManager`.
public protocol AsyncSpeechActivityEstimator: Sendable {
    func speechProbability(for chunk: [Float]) async -> Float
}

/// Pure offline adaptive-energy VAD estimator. Zero network access or model files required.
/// Tracks a slow-rising / fast-falling noise floor in RMS and fires when energy exceeds
/// both an absolute floor and a relative SNR threshold.
public struct EnergyActivityEstimator: SpeechActivityEstimator, Sendable {
    public var absoluteFloorRMS: Float
    public var snrMultiplier: Float
    private var noiseFloorRMS: Float
    private var initialized = false

    public init(absoluteFloorRMS: Float = 0.008, snrMultiplier: Float = 3.0) {
        self.absoluteFloorRMS = absoluteFloorRMS
        self.snrMultiplier = snrMultiplier
        self.noiseFloorRMS = absoluteFloorRMS * 0.5
    }

    public mutating func speechProbability(for chunk: ArraySlice<Float>) -> Float {
        let rms = MeetingSegmenter.rms(of: chunk)
        if !initialized {
            noiseFloorRMS = min(max(rms, 0.001), absoluteFloorRMS)
            initialized = true
        }
        let threshold = max(absoluteFloorRMS, noiseFloorRMS * snrMultiplier)
        if rms < threshold {
            // Track noise floor conservatively when not in speech.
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
///   - cuts at speech pauses (`silenceHangoverMs`)
///   - minimum segment duration (`minDurationMs`, default 1_000 ms)
///   - maximum segment duration (`maxDurationMs`, default 30_000 ms), force-cutting at the
///     midpoint of the quietest 300 ms window within the trailing `cutSearchTailMs` near 30 s
///   - trailing speech flush on stop
public struct MeetingSegmenter: Sendable {
    public struct Config: Sendable, Equatable {
        public let sampleRate: Int
        public let frameSize: Int
        public let minDurationMs: Int
        public let maxDurationMs: Int
        public let silenceHangoverMs: Int
        public let preRollMs: Int
        public let speechThreshold: Float
        public let silenceThreshold: Float
        public let quietWindowMs: Int
        public let cutSearchTailMs: Int
        public let minFlushSpeechMs: Int

        public static let `default` = Config()

        public init(
            sampleRate: Int = 16_000,
            frameSize: Int = 4_096, // 256 ms at 16 kHz, matching Silero VAD chunk size
            minDurationMs: Int = 1_000,
            maxDurationMs: Int = 30_000,
            silenceHangoverMs: Int = 700,
            preRollMs: Int = 256,
            speechThreshold: Float = 0.5,
            silenceThreshold: Float = 0.35,
            quietWindowMs: Int = 300,
            cutSearchTailMs: Int = 4_000,
            minFlushSpeechMs: Int = 250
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
        }

        public var minSamples: Int { sampleRate * minDurationMs / 1_000 }
        public var maxSamples: Int { sampleRate * maxDurationMs / 1_000 }
        public var silenceHangoverSamples: Int { sampleRate * silenceHangoverMs / 1_000 }
        public var preRollSamples: Int { sampleRate * preRollMs / 1_000 }
        public var quietWindowSamples: Int { sampleRate * quietWindowMs / 1_000 }
        public var cutSearchTailSamples: Int { sampleRate * cutSearchTailMs / 1_000 }
        public var minFlushSpeechSamples: Int { sampleRate * minFlushSpeechMs / 1_000 }
    }

    public let track: Track
    public let config: Config

    private var pendingSamples: [Float] = []
    private var pendingStartSampleIndex: Int64 = 0
    private var totalFedSamples: Int64 = 0

    private var preRoll: [Float] = []
    private var activeBuffer: [Float] = []
    private var activeStartSampleIndex: Int64 = 0
    private var isSpeaking = false
    private var trailingSilenceSamples = 0
    private var activeSpeechSamples = 0

    public init(track: Track, config: Config = .default) {
        self.track = track
        self.config = config
    }

    /// Feeds new 16 kHz mono samples and returns any completed segments using a synchronous estimator.
    public mutating func push(
        _ samples: [Float],
        enqueuedAtMs: Int = 0,
        estimator: inout some SpeechActivityEstimator
    ) -> [SpeechSegment] {
        guard !samples.isEmpty else { return [] }
        pendingSamples.append(contentsOf: samples)
        totalFedSamples += Int64(samples.count)

        var emitted: [SpeechSegment] = []
        let step = config.frameSize
        while pendingSamples.count >= step {
            let probability = estimator.speechProbability(for: pendingSamples[0..<step])
            let chunk = Array(pendingSamples[0..<step])
            pendingSamples.removeFirst(step)
            if let segment = consumeFrame(chunk, frameStartSample: pendingStartSampleIndex, probability: probability, enqueuedAtMs: enqueuedAtMs) {
                emitted.append(segment)
            }
            pendingStartSampleIndex += Int64(step)
        }
        return emitted
    }

    /// Feeds one pre-scored frame chunk (used by async ML VAD estimators).
    public mutating func consumePreScoredFrame(
        _ chunk: [Float],
        frameStartSample: Int64,
        probability: Float,
        enqueuedAtMs: Int = 0
    ) -> SpeechSegment? {
        consumeFrame(chunk, frameStartSample: frameStartSample, probability: probability, enqueuedAtMs: enqueuedAtMs)
    }

    /// Pulls complete frame-sized chunks waiting to be scored by an async VAD estimator.
    public mutating func popPendingFrames(_ samples: [Float]) -> [(startSample: Int64, chunk: [Float])] {
        if !samples.isEmpty {
            pendingSamples.append(contentsOf: samples)
            totalFedSamples += Int64(samples.count)
        }
        var frames: [(Int64, [Float])] = []
        let step = config.frameSize
        while pendingSamples.count >= step {
            let chunk = Array(pendingSamples[0..<step])
            pendingSamples.removeFirst(step)
            frames.append((pendingStartSampleIndex, chunk))
            pendingStartSampleIndex += Int64(step)
        }
        return frames
    }

    /// Flushes any remaining buffered speech at end-of-session.
    public mutating func flush(enqueuedAtMs: Int = 0) -> [SpeechSegment] {
        var emitted: [SpeechSegment] = []
        if !pendingSamples.isEmpty {
            let tail = pendingSamples
            pendingSamples.removeAll(keepingCapacity: false)
            if isSpeaking {
                activeBuffer.append(contentsOf: tail)
            }
            pendingStartSampleIndex += Int64(tail.count)
        }

        if isSpeaking && !activeBuffer.isEmpty {
            // Drain forced cuts if the buffer somehow exceeds maxSamples.
            while activeBuffer.count > config.maxSamples {
                emitted.append(forceCut(enqueuedAtMs: enqueuedAtMs))
            }
            let hasEnoughSpeech = activeSpeechSamples >= config.minFlushSpeechSamples
            if activeBuffer.count >= config.minSamples {
                emitted.append(makeSegment(from: activeBuffer, startSample: activeStartSampleIndex, enqueuedAtMs: enqueuedAtMs))
            } else if hasEnoughSpeech {
                // Pad short trailing speech up to minDurationMs so the ASR decoder gets >= 1 s.
                var padded = activeBuffer
                let padCount = config.minSamples - padded.count
                if padCount > 0 {
                    padded.append(contentsOf: repeatElement(0, count: padCount))
                }
                emitted.append(makeSegment(from: padded, startSample: activeStartSampleIndex, enqueuedAtMs: enqueuedAtMs))
            }
        }
        resetActiveState()
        preRoll.removeAll(keepingCapacity: false)
        return emitted
    }

    private mutating func consumeFrame(
        _ chunk: [Float],
        frameStartSample: Int64,
        probability: Float,
        enqueuedAtMs: Int
    ) -> SpeechSegment? {
        let isSpeech = isSpeaking
            ? probability >= config.silenceThreshold
            : probability >= config.speechThreshold

        if !isSpeaking {
            if isSpeech {
                isSpeaking = true
                activeStartSampleIndex = max(0, frameStartSample - Int64(preRoll.count))
                activeBuffer = preRoll
                activeBuffer.append(contentsOf: chunk)
                preRoll.removeAll(keepingCapacity: true)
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
            if activeBuffer.count >= config.minSamples {
                let seg = makeSegment(from: activeBuffer, startSample: activeStartSampleIndex, enqueuedAtMs: enqueuedAtMs)
                resetActiveState()
                return seg
            } else {
                // Too short (< minDurationMs); drop transient blip cleanly.
                resetActiveState()
                return nil
            }
        }

        return nil
    }

    private mutating func forceCut(enqueuedAtMs: Int) -> SpeechSegment {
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
        // Remain in speaking state if there is trailing audio from the cut.
        isSpeaking = !remainder.isEmpty
        trailingSilenceSamples = 0
        activeSpeechSamples = remainder.count
        return segment
    }

    /// Finds the midpoint of the quietest `quietWindowSamples` window in the trailing
    /// `searchTailSamples` of `buffer`, never cutting earlier than `minSamples`.
    public static func findQuietestCutIndex(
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

    public static func rms(of slice: ArraySlice<Float>) -> Float {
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

    private mutating func resetActiveState() {
        activeBuffer.removeAll(keepingCapacity: true)
        activeStartSampleIndex = 0
        isSpeaking = false
        trailingSilenceSamples = 0
        activeSpeechSamples = 0
    }

    private func makeSegment(from samples: [Float], startSample: Int64, enqueuedAtMs: Int) -> SpeechSegment {
        let startMs = Int((Double(startSample) * 1_000.0 / Double(config.sampleRate)).rounded())
        let endSample = startSample + Int64(samples.count)
        let endMs = Int((Double(endSample) * 1_000.0 / Double(config.sampleRate)).rounded())
        return SpeechSegment(
            track: track,
            startMs: startMs,
            endMs: endMs,
            enqueuedAtMs: enqueuedAtMs,
            samples: samples
        )
    }
}
