import Foundation
import MeetingProbeCore
import Testing

private struct FixedEstimator: SpeechActivityEstimator {
    var probabilities: [Float]
    private var idx = 0

    init(_ probabilities: [Float]) {
        self.probabilities = probabilities
    }

    mutating func speechProbability(for chunk: ArraySlice<Float>) -> Float {
        guard idx < probabilities.count else { return 0 }
        defer { idx += 1 }
        return probabilities[idx]
    }
}

@Suite("MeetingSegmenter")
struct MeetingSegmenterTests {
    @Test("Drops transient speech shorter than minimum 1 s duration")
    func dropsShortBlip() {
        let config = MeetingSegmenter.Config(
            sampleRate: 16_000,
            frameSize: 4_000, // 250 ms
            minDurationMs: 1_000,
            maxDurationMs: 30_000,
            silenceHangoverMs: 500,
            preRollMs: 0
        )
        var segmenter = MeetingSegmenter(track: .you, config: config)
        // 1 frame speech (250 ms) + 2 frames silence (500 ms) -> total 750 ms < 1_000 ms
        var est = FixedEstimator([0.9, 0.0, 0.0])
        let audio = [Float](repeating: 0.2, count: 4_000 * 3)
        let emitted = segmenter.push(audio, enqueuedAtMs: 750, estimator: &est)
        #expect(emitted.isEmpty)
    }

    @Test("Emits segment >= 1 s after silence hangover")
    func emitsValidSegmentOnPause() {
        let config = MeetingSegmenter.Config(
            sampleRate: 16_000,
            frameSize: 4_000, // 250 ms
            minDurationMs: 1_000,
            maxDurationMs: 30_000,
            silenceHangoverMs: 500,
            preRollMs: 0
        )
        var segmenter = MeetingSegmenter(track: .others, config: config)
        // 4 frames speech (1 s) + 2 frames silence (500 ms)
        var est = FixedEstimator([0.9, 0.9, 0.9, 0.9, 0.1, 0.1])
        let audio = [Float](repeating: 0.3, count: 4_000 * 6)
        let emitted = segmenter.push(audio, enqueuedAtMs: 1_500, estimator: &est)
        #expect(emitted.count == 1)
        #expect(emitted[0].track == .others)
        #expect(emitted[0].durationMs == 1_500)
        #expect(emitted[0].startMs == 0)
        #expect(emitted[0].endMs == 1_500)
    }

    @Test("Force cuts at 30 s inside the quietest 300 ms window")
    func forceCutAtQuietest300ms() {
        let sr = 16_000
        let frameSize = 4_000 // 250 ms
        let config = MeetingSegmenter.Config(
            sampleRate: sr,
            frameSize: frameSize,
            minDurationMs: 1_000,
            maxDurationMs: 30_000,
            silenceHangoverMs: 700,
            preRollMs: 0,
            quietWindowMs: 300,
            cutSearchTailMs: 4_000
        )
        var segmenter = MeetingSegmenter(track: .you, config: config)
        let totalFrames = 30 * 4 // 120 frames = 30 s
        var audio = [Float](repeating: 0.25, count: sr * 30)

        // Carve a quiet 300 ms dip centered at 28.0 s (inside [26 s, 30 s] search tail).
        let dipStart = Int(27.85 * Double(sr))
        let dipEnd = Int(28.15 * Double(sr))
        for i in dipStart..<dipEnd {
            audio[i] = 0.001
        }

        var est = FixedEstimator([Float](repeating: 0.95, count: totalFrames))
        let emitted = segmenter.push(audio, enqueuedAtMs: 30_000, estimator: &est)
        #expect(emitted.count == 1)
        let cutMs = emitted[0].endMs
        // Should land very close to 28_000 ms (within one 30 ms hop tolerance).
        #expect(abs(cutMs - 28_000) <= 100)

        // Trailing ~2 s remains buffered and flushes on stop.
        let flushed = segmenter.flush(enqueuedAtMs: 30_100)
        #expect(flushed.count == 1)
        #expect(flushed[0].startMs == cutMs)
        #expect(flushed[0].endMs == 30_000)
    }

    @Test("Flush pads short trailing speech to minimum 1 s duration")
    func flushTrailingSpeech() {
        let config = MeetingSegmenter.Config(
            sampleRate: 16_000,
            frameSize: 4_000,
            minDurationMs: 1_000,
            maxDurationMs: 30_000,
            silenceHangoverMs: 700,
            preRollMs: 0,
            minFlushSpeechMs: 250
        )
        var segmenter = MeetingSegmenter(track: .you, config: config)
        var est = FixedEstimator([0.9, 0.9]) // 500 ms of speech
        let emitted = segmenter.push([Float](repeating: 0.2, count: 8_000), enqueuedAtMs: 500, estimator: &est)
        #expect(emitted.isEmpty)

        let flushed = segmenter.flush(enqueuedAtMs: 500)
        #expect(flushed.count == 1)
        #expect(flushed[0].samples.count == 16_000)
        #expect(flushed[0].durationMs == 1_000)
    }
}
