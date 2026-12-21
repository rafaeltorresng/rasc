import Foundation
import Testing
@testable import Rasc

/// The pause detector works on 10 ms windows as audio arrives; these tests feed it window powers
/// (or samples through MicBuffer) and check where it puts the end of speech and when it trusts it.
@Suite
struct VoicePauseReuseTests {
    private static func power(dB: Double) -> Float { Float(pow(10, dB / 10)) }

    /// Window powers: `ms` of a level in dBFS.
    private static func windows(_ dB: Double, ms: Int) -> [Float] {
        Array(repeating: power(dB: dB), count: ms / 10)
    }

    private static func detect(_ parts: [[Float]]) -> VoicePauseDetector.Snapshot {
        var detector = VoicePauseDetector()
        for power in parts.joined() { detector.add(power: power) }
        return detector.snapshot
    }

    @Test func noiseAloneIsNeverSpeech() {
        let state = Self.detect([Self.windows(-70, ms: 2_000)])
        #expect(state.speechEnd == nil)
        #expect(!state.reliable)
        #expect(state.analyzed == 200 * 160)
        #expect(state.silence == 0)
    }

    @Test func speechEndIsTheLastSpeechWindowAndSilenceGrowsAfterIt() {
        let state = Self.detect([Self.windows(-70, ms: 300), Self.windows(-25, ms: 800), Self.windows(-70, ms: 400)])
        #expect(state.speechEnd == 110 * 160)
        #expect(state.silence == 40 * 160)
        #expect(state.reliable)
    }

    @Test func aQuietFinalWordStillCountsAsSpeech() {
        // The last word is 30 dB under the sentence but 10 dB over the room: it is not silence.
        let state = Self.detect([
            Self.windows(-70, ms: 300), Self.windows(-20, ms: 800), Self.windows(-70, ms: 250),
            Self.windows(-50, ms: 300), Self.windows(-70, ms: 300),
        ])
        #expect(state.speechEnd == 165 * 160)
        #expect(state.reliable)
    }

    @Test func aKeyClickDoesNotRestartSpeech() {
        let state = Self.detect([
            Self.windows(-70, ms: 300), Self.windows(-25, ms: 800), Self.windows(-70, ms: 300),
            Self.windows(-10, ms: 20), Self.windows(-70, ms: 100),
        ])
        #expect(state.speechEnd == 110 * 160)
        #expect(state.silence == 42 * 160)
    }

    @Test func speechCloseToTheNoiseIsNotTrusted() {
        // A loud fan 12 dB under the speech: too close to tell a quiet word from noise.
        let noisy = Self.detect([Self.windows(-37, ms: 300), Self.windows(-25, ms: 800), Self.windows(-37, ms: 400)])
        #expect(!noisy.reliable)
        // Speech below -60 dBFS is too quiet to trust, however clean the room.
        let quiet = Self.detect([Self.windows(-95, ms: 300), Self.windows(-65, ms: 800), Self.windows(-95, ms: 400)])
        #expect(quiet.speechEnd != nil)
        #expect(!quiet.reliable)
        // Under 150 ms of speech is not enough to trust either.
        let short = Self.detect([Self.windows(-70, ms: 300), Self.windows(-25, ms: 100), Self.windows(-70, ms: 400)])
        #expect(!short.reliable)
    }

    @Test func digitallySilentStartAndNonFiniteInputDoNotBreakTheFloor() {
        var detector = VoicePauseDetector()
        for power in Self.windows(-300, ms: 500) { detector.add(power: power) }
        detector.add(power: .nan)
        detector.add(power: .infinity)
        for power in Self.windows(-70, ms: 1_600) + Self.windows(-25, ms: 600) + Self.windows(-70, ms: 300) {
            detector.add(power: power)
        }
        #expect(detector.snapshot.speechEnd == 272 * 160)
        #expect(detector.snapshot.silence == 30 * 160)
        #expect(detector.snapshot.reliable)
    }

    @Test func micBufferReportsSpeechEndIn16kSamplesAtAnyRate() {
        for rate in [16_000.0, 44_100.0, 48_000.0] {
            let buffer = MicBuffer(rate: rate, maxDurationSeconds: 10, compactTo16kDuringCapture: true)
            let quiet = (0..<Int(rate * 0.3)).map { Float(sin(Double($0) * 0.9) * 0.0003) }
            let speech = (0..<Int(rate * 0.8)).map { Float(sin(Double($0) * 2 * .pi * 220 / rate) * 0.1) }
            let after = (0..<Int(rate * 0.4)).map { Float(sin(Double($0) * 0.9) * 0.0003) }
            for part in [quiet, speech, after] {
                part.withUnsafeBufferPointer { samples in
                    stride(from: 0, to: samples.count, by: 512).forEach { start in
                        buffer.append(UnsafeBufferPointer(rebasing: samples[start..<min(samples.count, start + 512)]))
                    }
                }
            }
            let state = buffer.pauseState()
            #expect(abs((state.speechEnd ?? 0) - 17_600) <= 160, "rate \(rate)")
            #expect(abs(state.analyzed - 24_000) <= 160, "rate \(rate)")
            #expect(state.reliable, "rate \(rate)")
            _ = buffer.audio()
            #expect(buffer.pauseState() == state, "readable once sealed")
        }
    }

    @Test func decodesOnceAPauseHolds450MillisecondsAndOncePerPause() {
        var state = VoicePauseDetector.Snapshot(analyzed: 24_000, speechEnd: 17_000, reliable: true)
        #expect(!VoicePauseReuse.shouldDecode(state, decodedSpeechEnd: nil))
        state.analyzed = 24_200
        #expect(VoicePauseReuse.shouldDecode(state, decodedSpeechEnd: nil))
        #expect(!VoicePauseReuse.shouldDecode(state, decodedSpeechEnd: 17_000))
        #expect(VoicePauseReuse.shouldDecode(state, decodedSpeechEnd: 9_000))
        state.reliable = false
        #expect(!VoicePauseReuse.shouldDecode(state, decodedSpeechEnd: nil))
        #expect(!VoicePauseReuse.shouldDecode(.init(analyzed: 50_000, speechEnd: nil, reliable: true), decodedSpeechEnd: nil))
    }

    @Test func stopSkipsTheTailOnlyWhenThePauseDecodeHoldsEveryWord() {
        let paused = VoicePauseDetector.Snapshot(analyzed: 25_000, speechEnd: 17_000, reliable: true)
        #expect(VoicePauseReuse.plan(paused, decodedSpeechEnd: 17_000, interrupted: false) == .skipTail)
        // Speech came back after the pause decode and paused 450 ms again before the next
        // pause decode started: decode while the tail records.
        let resumed = VoicePauseDetector.Snapshot(analyzed: 25_000, speechEnd: 17_100, reliable: true)
        #expect(VoicePauseReuse.plan(resumed, decodedSpeechEnd: 17_000, interrupted: false) == .decodeDuringTail)
        // A shorter pause, still speaking at Stop, interrupted, or not trusted: today's path.
        let short = VoicePauseDetector.Snapshot(analyzed: 25_000, speechEnd: 19_000, reliable: true)
        #expect(VoicePauseReuse.plan(short, decodedSpeechEnd: 17_000, interrupted: false) == .ordinary)
        let speaking = VoicePauseDetector.Snapshot(analyzed: 21_000, speechEnd: 20_500, reliable: true)
        #expect(VoicePauseReuse.plan(speaking, decodedSpeechEnd: 17_000, interrupted: false) == .ordinary)
        #expect(VoicePauseReuse.plan(paused, decodedSpeechEnd: 17_000, interrupted: true) == .ordinary)
        var unreliable = paused
        unreliable.reliable = false
        #expect(VoicePauseReuse.plan(unreliable, decodedSpeechEnd: 17_000, interrupted: false) == .ordinary)
        #expect(VoicePauseReuse.plan(.init(), decodedSpeechEnd: nil, interrupted: false) == .ordinary)
    }

    @Test func aDecodeIsCommittedOnlyWith410MillisecondsAfterTheLastSpeech() {
        #expect(VoicePauseReuse.requiredCount(.init(analyzed: 30_000, speechEnd: 17_000, reliable: true)) == 23_560)
        #expect(VoicePauseReuse.requiredCount(.init(analyzed: 30_000, speechEnd: 17_000, reliable: false)) == nil)
        #expect(VoicePauseReuse.requiredCount(.init(analyzed: 30_000, speechEnd: nil, reliable: true)) == nil)
    }
}
