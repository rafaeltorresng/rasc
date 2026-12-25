import Accelerate
import Foundation
import Testing
@testable import Rasc

struct MeetingEchoCancellerTests {
    @Test
    func theOthersAreFoundAndTakenOutThroughARoomThatHidesThem() {
        var canceller = MeetingEchoCanceller()
        let others = Self.voice(seconds: 4, seed: 1), heard = Self.room(others)
        let correlation = MeetingEchoGuard.peakNormalizedCorrelation(
            you: heard, youStartSample: 0, othersRef: others, refStartSample: 0,
            decimationFactor: 4, maxLagSamples: 4_000, minOverlapSamples: 3_200
        ) ?? 1
        #expect(correlation < 0.35, "the room has to be one the correlation alone misses")

        let result = canceller.cancel(heard, reference: Self.silence(canceller.taps) + others)
        #expect(result.explained > 0.7)
        #expect(Self.rms(result.samples) < Self.rms(heard) / 3)
    }

    @Test
    func aVoiceOfItsOwnIsLeftAlone() {
        var canceller = MeetingEchoCanceller()
        for seconds in [1.2, 4] {
            let mine = Self.voice(seconds: seconds, seed: 5), others = Self.voice(seconds: seconds, seed: 6)
            let result = canceller.cancel(mine, reference: Self.silence(canceller.taps) + others)
            #expect(result.explained < 0.05)
        }
    }

    /// A filter can bend one steady sound into another; that proves nothing about where it came from.
    @Test
    func aSteadySoundIsNotBentIntoAnother() {
        var canceller = MeetingEchoCanceller()
        func tone(_ frequency: Float) -> [Float] { (0..<19_200).map { 0.1 * sin(2 * .pi * frequency * Float($0) / 16_000) } }
        let result = canceller.cancel(tone(510), reference: Self.silence(canceller.taps) + tone(260))
        #expect(result.explained < MeetingEchoGuard.Config.default.explainedThreshold)
        #expect(Self.rms(result.samples) > Self.rms(tone(510)) * 0.9)
    }

    @Test
    func aVoiceOverTheEchoComesOutWithoutIt() {
        var canceller = MeetingEchoCanceller()
        let others = Self.voice(seconds: 4, seed: 2), echo = Self.room(others), mine = Self.voice(seconds: 4, seed: 3)
        let result = canceller.cancel(vDSP.add(mine, echo), reference: Self.silence(canceller.taps) + others)
        let left = vDSP.subtract(result.samples, mine)
        #expect(Self.rms(left) < Self.rms(echo) / 1.8)
    }

    @Test
    func tooLittleSoundIsReturnedAsItIs() {
        var canceller = MeetingEchoCanceller()
        let short = Self.voice(seconds: 0.05, seed: 1)
        #expect(canceller.cancel(short, reference: Self.silence(canceller.taps) + short).samples == short)
        let silent = Self.silence(32_000)
        #expect(canceller.cancel(silent, reference: Self.silence(canceller.taps) + silent).explained == 0)
    }

    /// The whole guard, in a room where the direct sound is lost among its reflections.
    @Test
    func anEchoHiddenByTheRoomIsNotTakenForThisPerson() {
        var guardState = MeetingEchoGuard()
        let others = Self.voice(seconds: 4, seed: 4)
        guardState.recordOthersAudio(others, startMs: 0)
        let evaluation = guardState.evaluateAcoustic(
            segment: MeetingSpeechSegment(track: .you, startMs: 0, endMs: 4_000, samples: Self.room(others))
        )
        #expect(evaluation.shouldDrop)
    }

    // MARK: - Sound

    private static func silence(_ count: Int) -> [Float] { [Float](repeating: 0, count: count) }
    private static func rms(_ samples: [Float]) -> Float { vDSP.rootMeanSquare(samples) }

    private static func noise(_ count: Int, seed: UInt64) -> [Float] {
        var state = seed &* 0xD134_2543_DE82_EF95 ^ 0x5851_F42D_4C95_7F2D
        return (0..<count).map { _ in
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return Float((z ^ (z >> 31)) % 2_000_001) / 1_000_000 - 1
        }
    }

    /// Noise with a voice's low end and syllables of a fifth of a second.
    private static func voice(seconds: Double, seed: UInt64) -> [Float] {
        let raw = noise(Int(seconds * 16_000), seed: seed), loudness = noise(Int(seconds * 5) + 2, seed: seed + 100)
        var last: Float = 0
        return raw.indices.map { index in
            last = 0.6 * last + 0.4 * raw[index]
            return last * 0.15 * (0.3 + abs(loudness[index / 3_200]))
        }
    }

    /// 50 ms away, with nothing direct standing out of 0.2 s of reflections.
    private static func room(_ speech: [Float]) -> [Float] {
        let reflections = noise(2_000, seed: 9)
        let path = silence(800) + reflections.enumerated().map { 0.05 * $1 * exp(-Float($0) / 500) }
        return Array(vDSP.convolve(silence(path.count) + speech, withKernel: path).prefix(speech.count))
    }
}
