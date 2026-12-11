import AVFoundation
import CoreML
import Darwin
import FluidAudio
import Foundation

// Round 6 bench. Never reads Rasc user data: --models must point at a scratch copy of the pack,
// and manifests point at synthetic or public corpora. Transcripts are written only to --out.

struct Clip: Decodable {
    let id: String
    let set: String
    let group: String
    let audio: String
    let reference: String
    let seconds: Double
}

struct Glossary: Decodable {
    let core: [GlossaryCorrector.Term]
    let distractors: [GlossaryCorrector.Term]
}

// MARK: - Arguments

var arguments: [String: String] = [:]
var flags: Set<String> = []
let argv = Array(CommandLine.arguments.dropFirst())
let command = argv.first ?? "help"
var index = 1
while index < argv.count {
    let key = argv[index]
    if key.hasPrefix("--"), index + 1 < argv.count, !argv[index + 1].hasPrefix("--") {
        arguments[String(key.dropFirst(2))] = argv[index + 1]; index += 2
    } else {
        flags.insert(String(key.dropFirst(2))); index += 1
    }
}

func required(_ key: String) -> String {
    guard let value = arguments[key] else {
        FileHandle.standardError.write("missing --\(key)\n".data(using: .utf8)!); exit(2)
    }
    return value
}

// MARK: - Measurement helpers

func footprint() -> (current: Double, peak: Double) {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
    let result = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
            task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
        }
    }
    guard result == KERN_SUCCESS else { return (0, 0) }
    return (Double(info.phys_footprint) / 1_048_576, Double(info.ledger_phys_footprint_peak) / 1_048_576)
}

func cpuSeconds() -> Double {
    var usage = rusage()
    getrusage(RUSAGE_SELF, &usage)
    func seconds(_ t: timeval) -> Double { Double(t.tv_sec) + Double(t.tv_usec) / 1_000_000 }
    return seconds(usage.ru_utime) + seconds(usage.ru_stime)
}

func ms(_ duration: Duration) -> Double {
    Double(duration.components.seconds) * 1000 + Double(duration.components.attoseconds) / 1e15
}

func loadSamples(_ path: String) throws -> [Float] {
    let file = try AVAudioFile(forReading: URL(fileURLWithPath: path))
    let format = file.processingFormat
    guard format.sampleRate == 16_000, format.channelCount == 1 else {
        throw NSError(domain: "Round6", code: 1, userInfo: [NSLocalizedDescriptionKey: "need 16 kHz mono: \(path)"])
    }
    let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(file.length))!
    try file.read(into: buffer)
    return Array(UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength)))
}

final class JSONLines {
    private let handle: FileHandle
    init(_ path: String) {
        FileManager.default.createFile(atPath: path, contents: nil)
        handle = FileHandle(forWritingAtPath: path)!
    }
    func write(_ object: [String: Any]) {
        var data = try! JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        data.append(0x0A)
        handle.write(data)
    }
}

func clips() throws -> [Clip] {
    var all = try JSONDecoder().decode([Clip].self, from: Data(contentsOf: URL(fileURLWithPath: required("manifest"))))
    if let sets = arguments["sets"] { all = all.filter { sets.split(separator: ",").map(String.init).contains($0.set) } }
    if let ids = arguments["ids"] { all = all.filter { ids.split(separator: ",").map(String.init).contains($0.id) } }
    if let limit = arguments["limit"].flatMap(Int.init) { all = Array(all.prefix(limit)) }
    return all
}

func loadModels() async throws -> (AsrModels, Double) {
    let start = ContinuousClock.now
    let models = try await AsrModels.loadLocalOnly(from: URL(fileURLWithPath: required("models")), version: .fluidParakeetPro)
    return (models, ms(start.duration(to: .now)))
}

/// Same steps as VoiceModel.transcribe: pad to 1 s, fresh AsrManager, Rasc windowing, sanitizer.
func rascBatch(_ input: [Float], models: AsrModels, configure: ((AsrManager) async throws -> Void)? = nil)
    async throws -> (text: String, ms: Double)
{
    var samples = input
    if samples.count < 16_000 { samples.append(contentsOf: repeatElement(0, count: 16_000 - samples.count)) }
    let manager = AsrManager()
    try await manager.initialize(models: models)
    if let configure { try await configure(manager) }
    let start = ContinuousClock.now
    let raw = try await VoiceRecordingTranscription.transcribe(samples, using: manager)
    let elapsed = ms(start.duration(to: .now))
    await manager.cleanup()
    return (VoiceTranscriptSanitizer.clean(raw), elapsed)
}

// MARK: - batch: baseline + deterministic post-correction (+ optional CTC boosting)

func runBatch() async throws {
    let out = JSONLines(required("out"))
    let glossary = try JSONDecoder().decode(Glossary.self, from: Data(contentsOf: URL(fileURLWithPath: required("glossary"))))
    let core = GlossaryCorrector(terms: glossary.core)
    let full = GlossaryCorrector(terms: glossary.core + glossary.distractors)
    var unguarded = GlossaryCorrector.Options(); unguarded.dictionaryGuard = false
    let fullUnguarded = GlossaryCorrector(terms: glossary.core + glossary.distractors, options: unguarded)
    var strict = GlossaryCorrector.Options(); strict.strict = true
    let coreStrict = GlossaryCorrector(terms: glossary.core, options: strict)
    let fullStrict = GlossaryCorrector(terms: glossary.core + glossary.distractors, options: strict)

    let (models, loadMs) = try await loadModels()
    var ctc: CtcModels?
    var ctcLoadMs = 0.0
    var vocabulary: CustomVocabularyContext?
    if let dir = arguments["ctc-dir"] {
        let start = ContinuousClock.now
        ctc = try await CtcModels.loadDirect(from: URL(fileURLWithPath: dir))
        ctcLoadMs = ms(start.duration(to: .now))
        let terms = arguments["ctc-glossary"] == "full" ? glossary.core + glossary.distractors : glossary.core
        vocabulary = CustomVocabularyContext(terms: terms.map { CustomVocabularyTerm(text: $0.text, aliases: $0.aliases) })
    }
    let before = footprint()
    let cpuStart = cpuSeconds()
    out.write(["event": "setup", "modelLoadMs": loadMs, "ctcLoadMs": ctcLoadMs, "footprintMiB": before.current])

    for clip in try clips() {
        let samples = try loadSamples(clip.audio)
        var row: [String: Any] = ["event": "clip", "id": clip.id, "set": clip.set, "group": clip.group,
                                  "seconds": Double(samples.count) / 16_000]
        if let ctc, let vocabulary {
            let boosted = try await rascBatch(samples, models: models) { manager in
                try await manager.configureVocabularyBoosting(vocabulary: vocabulary, ctcModels: ctc)
            }
            row["ctcText"] = boosted.text
            row["ctcMs"] = boosted.ms
        } else {
            let base = try await rascBatch(samples, models: models)
            row["baseline"] = base.text
            row["baselineMs"] = base.ms
            for (name, corrector) in [("pcCore", core), ("pcFull", full), ("pcFullNoGuard", fullUnguarded),
                                    ("pcCoreStrict", coreStrict), ("pcFullStrict", fullStrict)] {
                let start = ContinuousClock.now
                let corrected = corrector.correct(base.text)
                row[name] = corrected.text
                row[name + "Ms"] = ms(start.duration(to: .now))
                row[name + "Replacements"] = corrected.replacements.map { ["from": $0.from, "to": $0.to, "score": $0.score] }
            }
        }
        row["footprintMiB"] = footprint().current
        out.write(row)
    }
    let after = footprint()
    out.write(["event": "summary", "peakFootprintMiB": after.peak, "footprintMiB": after.current,
               "cpuSeconds": cpuSeconds() - cpuStart])
}

// MARK: - stream: live partials from ParakeetIncrementalSession, then hybrid commit

func runStream() async throws {
    let out = JSONLines(required("out"))
    let realtime = flags.contains("realtime")
    let previewMs = Double(arguments["preview-ms"] ?? "500")!
    let skipBatch = flags.contains("no-batch")
    let engine = arguments["engine"] ?? "library"
    let (models, loadMs) = try await loadModels()
    out.write(["event": "setup", "modelLoadMs": loadMs, "realtime": realtime, "previewMs": previewMs,
               "footprintMiB": footprint().current])
    let cpuAll = cpuSeconds()

    for clip in try clips() {
        let samples = try loadSamples(clip.audio)
        let manager = AsrManager()
        try await manager.initialize(models: models)
        let session = try await Streamer(engine: engine, manager: manager)
        let step = Int(previewMs / 1000 * 16_000)
        var fed = 0
        var partials: [[String: Any]] = []
        let cpuStart = cpuSeconds()
        let wallStart = ContinuousClock.now
        var tick = 1
        var maxAppendMs = 0.0
        // Audio "arrives" at real time. Each tick takes everything that has arrived, appends it,
        // and asks for a preview. Slow previews delay the next tick, exactly as a UI loop would.
        while fed < samples.count {
            let target = min(samples.count, tick * step)
            if realtime {
                let due = wallStart + .milliseconds(Int(Double(target) / 16.0))
                if ContinuousClock.now < due { try await Task.sleep(until: due, clock: .continuous) }
                let arrived = Int(ms(wallStart.duration(to: .now)) * 16)
                let available = min(samples.count, max(target, arrived))
                let appendStart = ContinuousClock.now
                try await session.append(Array(samples[fed..<available]))
                maxAppendMs = max(maxAppendMs, ms(appendStart.duration(to: .now)))
                fed = available
            } else {
                let appendStart = ContinuousClock.now
                try await session.append(Array(samples[fed..<target]))
                maxAppendMs = max(maxAppendMs, ms(appendStart.duration(to: .now)))
                fed = target
            }
            tick = fed / step + 1
            guard fed >= 16_000 else { continue }
            let start = ContinuousClock.now
            let preview = try await session.preview()
            let computeMs = ms(start.duration(to: .now))
            partials.append(["audioSec": Double(fed) / 16_000, "wallSec": ms(wallStart.duration(to: .now)) / 1000,
                             "computeMs": computeMs, "text": VoiceTranscriptSanitizer.clean(preview)])
        }
        let streamCpu = cpuSeconds() - cpuStart
        let streamWall = ms(wallStart.duration(to: .now)) / 1000

        // Stop: (a) finish the incremental session, (b) run today's batch path on the whole recording.
        var row: [String: Any] = ["event": "clip", "id": clip.id, "set": clip.set, "group": clip.group,
                                  "seconds": Double(samples.count) / 16_000, "partials": partials,
                                  "streamCpuSec": streamCpu, "streamWallSec": streamWall,
                                  "maxAppendMs": maxAppendMs, "finalizedWindows": await session.windows, "engine": engine]
        if samples.count >= 16_000 {
            let finishStart = ContinuousClock.now
            let finished = try await session.finish()
            row["finishMs"] = ms(finishStart.duration(to: .now))
            row["incrementalFinal"] = VoiceTranscriptSanitizer.clean(finished)
        }
        await manager.cleanup()
        if !skipBatch {
            let batch = try await rascBatch(samples, models: models)
            row["batch"] = batch.text
            row["batchMs"] = batch.ms
        }
        row["footprintMiB"] = footprint().current
        out.write(row)
    }
    let after = footprint()
    out.write(["event": "summary", "peakFootprintMiB": after.peak, "cpuSeconds": cpuSeconds() - cpuAll])
}

/// Wraps FluidAudio's ParakeetIncrementalSession ("library") or the Rasc-window prototype ("rasc").
actor Streamer {
    private let manager: AsrManager
    private let library: ParakeetIncrementalSession?
    private var rasc: RascIncremental?

    init(engine: String, manager: AsrManager) async throws {
        self.manager = manager
        if engine == "rasc" {
            library = nil
            rasc = RascIncremental()
        } else {
            library = try await manager.makeIncrementalSession(source: .microphone)
            rasc = nil
        }
    }

    func append(_ samples: [Float]) async throws {
        if let library { try await library.append(samples); return }
        var state = rasc!
        try await state.append(samples, using: manager)
        rasc = state
    }

    func preview() async throws -> String {
        if let library { return try await library.preview().text }
        return try await rasc!.preview(using: manager)
    }

    func finish() async throws -> String {
        if let library { return try await library.finish().text }
        var state = rasc!
        let text = try await state.finish(using: manager)
        rasc = state
        return text
    }

    var windows: Int {
        get async {
            if let library { return await library.finalizedWindowCount }
            return rasc!.finalizedWindowCount
        }
    }
}

// MARK: - pronunciation: FluidAudio acoustic enrollment (TDT-native, no extra model)

struct Enrollment: Decodable {
    let term: String
    let voice: String
    let audio: String
    let focal: [Int]
}

func runPronunciation() async throws {
    let out = JSONLines(required("out"))
    let enrollments = try JSONDecoder().decode([Enrollment].self, from: Data(contentsOf: URL(fileURLWithPath: required("enroll"))))
    let threshold = Float(arguments["threshold"] ?? "") ?? PronunciationCustomizationDefaults.acceptanceThreshold
    let (models, loadMs) = try await loadModels()
    let manager = AsrManager()
    try await manager.initialize(models: models)

    let enrollStart = ContinuousClock.now
    var terms: [String] = []
    var prototypes: [PronunciationEmbedding] = []
    for (term, group) in Dictionary(grouping: enrollments, by: \.term).sorted(by: { $0.key < $1.key }) {
        var embeddings: [PronunciationEmbedding] = []
        for item in group {
            let samples = try loadSamples(item.audio)
            embeddings.append(try await manager.pronunciationEmbedding(
                audioSamples: samples, focalSampleRange: item.focal[0]..<min(samples.count, item.focal[1])))
        }
        if let prototype = PronunciationEmbeddingMatcher.prototype(from: embeddings) {
            terms.append(term); prototypes.append(prototype)
        }
    }
    out.write(["event": "setup", "modelLoadMs": loadMs, "prototypes": terms.count, "threshold": threshold,
               "enrollMs": ms(enrollStart.duration(to: .now)), "footprintMiB": footprint().current])

    for clip in try clips() {
        var samples = try loadSamples(clip.audio)
        if samples.count < 16_000 { samples.append(contentsOf: repeatElement(0, count: 16_000 - samples.count)) }
        let start = ContinuousClock.now
        let session = try await manager.makeIncrementalSession(
            source: .microphone, pronunciationPrototypes: prototypes, pronunciationThreshold: threshold)
        try await session.append(samples)
        let result = try await session.finish()
        let matches = await session.pronunciationMatches
        let elapsed = ms(start.duration(to: .now))
        var words = WordAudioChunkExtractor.words(from: result.tokenTimings ?? []).map(\.text)
        let timed = WordAudioChunkExtractor.words(from: result.tokenTimings ?? [])
        var applied: [[String: Any]] = []
        var owned = Set<Int>()
        for match in matches.sorted(by: { $0.score > $1.score }) {
            let startTime = Double(match.frameRange.lowerBound) * 0.08
            let endTime = Double(match.frameRange.upperBound) * 0.08
            let indices = WordAudioChunkExtractor.substantiallyOverlappingWordIndices(
                in: timed, startTime: startTime, endTime: endTime)
            guard let first = indices.first, owned.isDisjoint(with: indices) else { continue }
            owned.formUnion(indices)
            let original = indices.map { words[$0] }.joined(separator: " ")
            let trailing = String(original.reversed().prefix(while: { ".,?!;:".contains($0) }).reversed())
            words[first] = terms[match.prototypeIndex] + trailing
            for i in indices.dropFirst() { words[i] = "" }
            applied.append(["from": original, "to": terms[match.prototypeIndex], "score": match.score])
        }
        out.write(["event": "clip", "id": clip.id, "set": clip.set, "group": clip.group,
                   "unboosted": VoiceTranscriptSanitizer.clean(result.text),
                   "pronunciation": words.filter { !$0.isEmpty }.joined(separator: " "),
                   "applied": applied, "ms": elapsed, "footprintMiB": footprint().current])
    }
    out.write(["event": "summary", "peakFootprintMiB": footprint().peak])
}

// MARK: - Entry

do {
    switch command {
    case "batch": try await runBatch()
    case "stream": try await runStream()
    case "pronunciation": try await runPronunciation()
    case "vocab": try await runVocab()
    default:
        print("usage: round6 batch|stream|pronunciation|vocab --manifest M --models DIR --out OUT.jsonl [...]")
    }
} catch {
    FileHandle.standardError.write("error: \(error)\n".data(using: .utf8)!)
    exit(1)
}
