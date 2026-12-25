import Accelerate
import FluidAudio
import Foundation
import Testing
@testable import Rasc
@testable import RascCore

/// How a meeting on speakers comes out when this person talks over the others: what the app's own pipeline and
/// speech model write under You and under Others. It runs only when asked, with clips and a model on this Mac, in
/// the package that `Scripts/test-domain.py` makes:
///
///     RASC_MEETING_BENCH_OTHERS=clips.json RASC_MEETING_BENCH_YOU=clips.json RASC_MEETING_BENCH_MODEL=folder \
///     swift test --package-path .derivedData/DomainVerification --filter MeetingOverlapBench
///
/// A clip list is `[{"audio": "path.wav", "reference": "what is said"}]`, 16 kHz mono 16-bit, paths relative to
/// it or absolute. Only counts are printed, never words.
struct MeetingOverlapBenchTests {
    private static let environment = ProcessInfo.processInfo.environment
    private static let isAsked = ["OTHERS", "YOU", "MODEL"].allSatisfy { environment["RASC_MEETING_BENCH_" + $0] != nil }

    @Test(.enabled(if: isAsked))
    func talkingOverTheOthersOnSpeakers() async throws {
        let others = try Self.clips("OTHERS"), you = try Self.clips("YOU")
        let models = try await AsrModels.loadLocalOnly(
            from: URL(fileURLWithPath: Self.environment["RASC_MEETING_BENCH_MODEL"]!), version: .fluidParakeetPro
        )
        let decoder = Decoder(manager: AsrManager())
        try await decoder.manager.initialize(models: models)
        let cases = Int(Self.environment["RASC_MEETING_BENCH_CASES"] ?? "") ?? 12

        print("bench  echo   You words kept   others' words under You   echo alone under You   Others' words wrong")
        for echo in [Float?.none, -30, -18, -12, -6, 0] {
            var tally = Tally()
            for index in 0..<cases {
                for talks in [true, false] where echo != nil || talks {
                    tally += try await Self.run(index, echo: echo, talks: talks, others: others, you: you, decoder: decoder)
                }
            }
            let level = echo.map { String(format: "%4.0f dB", $0) } ?? "phones "
            print("bench ", level, tally.summary)
        }
    }

    // MARK: - One meeting

    private static func run(
        _ index: Int, echo: Float?, talks: Bool, others: [Clip], you: [Clip], decoder: Decoder
    ) async throws -> Tally {
        // They speak alone first, so their usual level is known, as it is a minute into any meeting.
        let opening = you[(index + 7) % you.count].samples + silence(1.5)
        let first = others[index % others.count], second = others[(index + 5) % others.count]
        let speech = first.samples + silence(0.3) + second.samples
        let reply = you[index % you.count]

        var random = Random(state: UInt64(index + 1))
        var microphone = echo.map { room(speech, level: $0, &random) } ?? [Float](repeating: 0, count: speech.count)
        if talks {
            let start = max(0, (speech.count - reply.samples.count) / 2)
            for offset in reply.samples.indices where start + offset < microphone.count {
                microphone[start + offset] += reply.samples[offset]
            }
        }
        let theirs = silence(Double(opening.count) / 16_000) + speech + silence(2)
        let mine = (opening + microphone + silence(2)).map { $0 + random.next() * 0.0005 }

        let transcriber = MeetingTranscriber(decoder: decoder, config: .init(useDeveloperVocabulary: false))
        try await transcriber.start()
        await transcriber.outputChanged(reachesTheRoom: echo != nil)
        var lines: [MeetingTranscriptEmission] = []
        for start in stride(from: 0, to: mine.count, by: 1_600) {
            let end = min(mine.count, start + 1_600), now = end / 16
            await transcriber.pushAudio(Array(theirs[start..<end]), track: .others, enqueuedAtMs: now)
            await transcriber.pushAudio(Array(mine[start..<end]), track: .you, enqueuedAtMs: now)
            lines += await transcriber.processReady(nowMs: now)
        }
        lines += await transcriber.stop(nowMs: mine.count / 16 + 10_000)

        let began = opening.count / 16 - 750
        func words(_ track: MeetingSpeaker) -> [String] {
            lines.filter { $0.track == track && !$0.droppedByEcho && $0.startMs >= began }
                .sorted { $0.startMs < $1.startMs }.flatMap { Self.words($0.text) }
        }
        let othersSaid = Self.words(first.reference) + Self.words(second.reference)
        let iSaid = talks ? Self.words(reply.reference) : []
        let underYou = words(.you), kept = matches(iSaid, underYou)
        return Tally(
            said: iSaid.count, kept: kept, leakedOver: talks ? underYou.count - kept : 0, leakedAlone: talks ? 0 : underYou.count,
            othersSaid: othersSaid.count, othersWrong: edits(othersSaid, words(.others))
        )
    }

    private struct Tally {
        var said = 0, kept = 0, leakedOver = 0, leakedAlone = 0, othersSaid = 0, othersWrong = 0

        static func += (left: inout Tally, right: Tally) {
            left.said += right.said; left.kept += right.kept
            left.leakedOver += right.leakedOver; left.leakedAlone += right.leakedAlone
            left.othersSaid += right.othersSaid; left.othersWrong += right.othersWrong
        }

        var summary: String {
            let percent = { (part: Int, whole: Int) in 100 * Double(part) / Double(max(1, whole)) }
            return String(
                format: "%4d of %4d (%3.0f%%) %14d %22d %17.1f%%",
                kept, said, percent(kept, said), leakedOver, leakedAlone, percent(othersWrong, othersSaid)
            )
        }
    }

    private struct Decoder: MeetingTranscriptDecoding {
        let manager: AsrManager

        func acquire() async throws {}
        func release() async {}

        func transcribe(_ samples: [Float], track: MeetingSpeaker) async throws -> String {
            try await transcribe(samples, after: [], track: track).text.text
        }

        func transcribe(_ samples: [Float], after earlier: [[Float]], track: MeetingSpeaker) async throws -> MeetingDecodedSegment {
            // Under a second is too short for the model, so the app pads it too.
            let padded = samples + [Float](repeating: 0, count: max(0, 16_000 - samples.count))
            return try await VoiceRecordingTranscription.transcribe(
                padded, after: earlier, decode: VoiceRecordingTranscription.decoder(manager)
            )
        }
    }

    // MARK: - Sound

    private struct Clip {
        let samples: [Float]
        let reference: String
    }

    private static func clips(_ name: String) throws -> [Clip] {
        struct Entry: Decodable { let audio: String, reference: String }
        let list = URL(fileURLWithPath: environment["RASC_MEETING_BENCH_" + name]!)
        return try JSONDecoder().decode([Entry].self, from: Data(contentsOf: list)).map { entry in
            let file = URL(fileURLWithPath: entry.audio, relativeTo: list.deletingLastPathComponent())
            let samples = try AudioConverter().resampleAudioFile(file)
            // Every voice at -30 dBFS while it speaks, about what a laptop's microphone gives.
            return Clip(samples: scaled(samples, to: -30), reference: entry.reference)
        }
    }

    private static func silence(_ seconds: Double) -> [Float] { [Float](repeating: 0, count: Int(seconds * 16_000)) }

    private static func scaled(_ samples: [Float], to level: Float) -> [Float] {
        let blocks = stride(from: 0, to: samples.count - 1_600, by: 1_600).map { MeetingSegmenter.rms(of: samples[$0..<$0 + 1_600]) }
        let spoken = blocks.filter { $0 > (blocks.max() ?? 0) / 10 }
        guard !spoken.isEmpty else { return samples }
        return vDSP.multiply(pow(10, level / 20) / vDSP.rootMeanSquare(spoken), samples)
    }

    /// A small loudspeaker without bass that bends loud sounds, and a room whose reflections together are louder
    /// than the direct sound, as on a MacBook at a volume that fills the room. `level` is how loud the echo is
    /// next to this person's voice.
    private static func room(_ speech: [Float], level: Float, _ random: inout Random) -> [Float] {
        let bent = vForce.tanh(vDSP.multiply(40, speech))
        var path = [Float](repeating: 0, count: 7_200)
        for step in 0..<40 { path[800 + step] = step == 0 ? 1 : 0.6 * random.next() * exp(-Float(step) / 12) }
        for step in 40..<6_400 { path[800 + step] = 0.075 * random.next() * pow(10, -3 * Float(step) / 6_400) }
        let speaker = path.indices.map { path[$0] - ($0 > 0 ? 0.9 * path[$0 - 1] : 0) }
        // The sound gets room to begin.
        let heard = vDSP.convolve([Float](repeating: 0, count: speaker.count) + bent, withKernel: speaker)
        return scaled(Array(heard.prefix(speech.count)), to: -30 + level)
    }

    private struct Random {
        var state: UInt64

        /// Evenly spread over -1...1.
        mutating func next() -> Float {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return Float((z ^ (z >> 31)) % 2_000_001) / 1_000_000 - 1
        }
    }

    // MARK: - Words

    private static func words(_ text: String) -> [String] {
        MeetingEchoGuard.normalize(text).split(separator: " ").map(String.init)
    }

    /// Words of `said` that appear in `heard` in the same order.
    private static func matches(_ said: [String], _ heard: [String]) -> Int {
        var row = [Int](repeating: 0, count: heard.count + 1)
        for word in said {
            var diagonal = 0
            for index in heard.indices {
                (diagonal, row[index + 1]) = (row[index + 1], word == heard[index] ? diagonal + 1 : max(row[index + 1], row[index]))
            }
        }
        return row[heard.count]
    }

    private static func edits(_ said: [String], _ heard: [String]) -> Int {
        var row = Array(0...heard.count)
        for (line, word) in said.enumerated() {
            var diagonal = row[0]
            row[0] = line + 1
            for index in heard.indices {
                let changed = diagonal + (word == heard[index] ? 0 : 1)
                diagonal = row[index + 1]
                row[index + 1] = min(changed, row[index + 1] + 1, row[index] + 1)
            }
        }
        return row[heard.count]
    }
}
