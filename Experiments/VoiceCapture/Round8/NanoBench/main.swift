import Foundation

// Round 8: Whisper Notes' Core ML runtime for Cohere Transcribe 2 Nano, in process, same rows as Round8Bench.
// Compiled with their unmodified Runtime.swift and Sources/ (Apache-2.0) and Round8Bench's Support.swift.
// One session per language, because the runtime takes the language per session and does not detect it.
//   eval|load  --root RUN_DIR [--wrong-language xx]

func session(_ language: String) throws -> NanoRuntime {
    try NanoRuntime(root: URL(fileURLWithPath: required("root")), mode: .init(rawValue: arguments["mode"] ?? "single")!, language: language)
}

/// Rasc's 15 s windows do not apply; the runtime takes up to 35 s. Longer audio is cut at the quietest
/// 50 ms between 26 and 30 s, as in their CLI.
func windows(_ samples: [Float]) -> [[Float]] {
    var out: [[Float]] = [], rest = samples[...]
    while rest.count > 560_000 {
        let base = rest.startIndex
        let cut = stride(from: 480_000, through: 416_000, by: -160).min { a, b in
            func energy(_ c: Int) -> Float { rest[(base + c - 400)..<(base + c + 400)].reduce(0) { $0 + $1 * $1 } }
            return energy(a) < energy(b)
        }!
        out.append(Array(rest[..<(base + cut)]))
        rest = rest[(base + cut)...]
    }
    out.append(Array(rest))
    return out
}

func nanoText(_ samples: [Float], _ runtime: NanoRuntime) -> String {
    do { return try runtime.transcribe(windows(samples)).map(\.text).joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines) }
    catch { return "<error: \(error)>" }
}

@main enum NanoBench {
    static func main() throws {
        if command == "load" {
            let samples = try loadSamples(required("wav"))
            let before = footprint().current
            var start = now()
            var runtime: NanoRuntime? = try session(arguments["language"] ?? "en")
            let load = now() - start
            start = now()
            _ = nanoText(samples, runtime!)
            let first = now() - start
            for s in [3, 8, 14] where samples.count >= s * 16_000 { _ = nanoText(Array(samples[..<(s * 16_000)]), runtime!) }
            let idle = footprint()
            runtime = nil
            Thread.sleep(forTimeInterval: 2)
            let line: [String: Any] = ["event": "load", "loadMs": load, "firstDecodeMs": first, "beforeMiB": before,
                                      "idleMiB": idle.current, "peakMiB": idle.peak, "releasedMiB": footprint().current]
            print(String(decoding: try JSONSerialization.data(withJSONObject: line, options: [.sortedKeys]), as: UTF8.self))
            return
        }
        let out = JSONLines(required("out"))
        let gap = Double(arguments["gap-ms"] ?? "0")!, repeats = Int(arguments["repeat"] ?? "1")!
        var sessions: [String: NanoRuntime] = [:]
        let all = try clips()
        var first = true
        for run in 0..<repeats {
            for clip in all {
                let language = arguments["wrong-language"] ?? String(clip.language.prefix(2))
                if sessions[language] == nil {
                    let runtime = try session(language)
                    sessions = [language: runtime]
                    // Every window length loads its own graphs on first use (about 300 ms); load them here.
                    for seconds in [3, 10, 20] { _ = nanoText((0..<(seconds * 16_000)).map { _ in .random(in: -0.01...0.01) }, runtime) }
                }
                let samples = try loadSamples(clip.audio)
                if gap > 0 { Thread.sleep(forTimeInterval: gap / 1000) }
                let start = now()
                let text = nanoText(samples, sessions[language]!)
                out.write(row(clip, text: text, ms: now() - start, run: run, first: first))
                first = false
            }
        }
        out.write(["event": "summary", "footprintMiB": footprint().current, "peakMiB": footprint().peak])
    }
}
