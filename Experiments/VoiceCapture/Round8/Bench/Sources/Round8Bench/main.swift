import Accelerate
import CoreML
import FluidAudio
import Foundation

// Round 8: Rasc's own batch/live code (generated from VoiceModel.swift by build_bench.py) over Parakeet-family
// Core ML packs, optionally with shorter encoder windows ("ladder").
//   eval  clip -> text, whole recording decoded after Stop (today's path for clips up to 15 s)
//   stop  audio fed to VoiceIncrementalTranscription first, as while recording; only finish() is timed
//   cuts  same clip ended at several points after the detected end of speech (pause reuse / tail experiments)
//   load  load, first decode, idle and released footprint

func loadModels() async throws -> AsrModels {
    if let hidden = arguments["hidden"].flatMap(Int.init) { Round8.encoderHidden = hidden }
    if let layers = arguments["layers"].flatMap(Int.init) { Round8.decoderLayers = layers }
    let folder = URL(fileURLWithPath: required("models"))
    var models = try await AsrModels.loadLocalOnly(from: folder, version: .fluidParakeetPro)
    if arguments["cpu-decode"] != nil {  // the per-token models are tiny; skip the Neural Engine round trip
        let config = AsrModels.defaultConfiguration()
        config.computeUnits = .cpuOnly
        models = AsrModels(
            encoder: models.encoder, preprocessor: models.preprocessor,
            decoder: try await MLModel.load(contentsOf: folder.appendingPathComponent("Decoder.mlmodelc"), configuration: config),
            joint: try await MLModel.load(contentsOf: folder.appendingPathComponent("JointDecision.mlmodelc"), configuration: config),
            configuration: models.configuration, vocabulary: models.vocabulary, version: models.version)
    }
    if let path = arguments["ladder"] { Round8.ladder = try await loadLadder(URL(fileURLWithPath: path)) }
    return models
}

/// Every `enc_<ms>ms` function of a multifunction encoder, shortest first.
func loadLadder(_ url: URL) async throws -> [Round8.Function] {
    let wanted = arguments["functions"]?.split(separator: ",").map(String.init)
    let names = try await MLModelAsset(url: url).functionNames.filter { $0.hasPrefix("enc_") && (wanted?.contains($0) ?? true) }
    var ladder: [Round8.Function] = []
    for name in names {
        let config = AsrModels.defaultConfiguration()
        config.functionName = name
        let start = now()
        let model = try await MLModel.load(contentsOf: url, configuration: config)
        let frames = model.modelDescription.inputDescriptionsByName["mel"]!.multiArrayConstraint!.shape[2].intValue
        ladder.append(.init(melFrames: frames, model: model))
        loadTimes[name] = now() - start
    }
    return ladder.sorted { $0.melFrames < $1.melFrames }
}
nonisolated(unsafe) var loadTimes: [String: Double] = [:]

/// Default config, except the blank id for packs whose vocabulary is not 8192 pieces.
func newManager() -> AsrManager {
    guard let blank = arguments["blank"].flatMap(Int.init) else { return AsrManager() }
    return AsrManager(config: ASRConfig(tdtConfig: TdtConfig(blankId: blank)))
}

func padded(_ samples: [Float]) -> [Float] {
    samples.count < 16_000 ? samples + [Float](repeating: 0, count: 16_000 - samples.count) : samples
}

/// VoiceModel.transcribe: pad to 1 s, fresh AsrManager, Rasc windowing, sanitizer.
func transcribe(_ input: [Float], _ models: AsrModels) async throws -> (text: String, ms: Double) {
    let samples = padded(input)
    let manager = newManager()
    try await manager.initialize(models: models)
    Round8.reset()
    let start = now()
    let raw = try await VoiceRecordingTranscription.transcribe(samples, using: manager)
    let text = VoiceTranscriptSanitizer.clean(raw)
    let elapsed = now() - start
    await manager.cleanup()
    return (text, elapsed)
}

func runEval() async throws {
    let out = JSONLines(required("out"))
    let gap = Double(arguments["gap-ms"] ?? "0")!
    let repeats = Int(arguments["repeat"] ?? "1")!
    let start = now()
    let models = try await loadModels()
    out.write(["event": "setup", "loadMs": now() - start, "ladder": Round8.ladder.map(\.melFrames), "footprintMiB": footprint().current])
    _ = try await transcribe([Float](repeating: 0, count: 32_000), models)
    var first = true
    for run in 0..<repeats {
        for clip in try clips() {
            let samples = try loadSamples(clip.audio)
            if gap > 0 { try await Task.sleep(for: .milliseconds(Int(gap))) }
            let result = try await transcribe(samples, models)
            var line = row(clip, text: result.text, ms: result.ms, run: run, first: first)
            line["stages"] = Round8.stageMs
            line["encoderCalls"] = Round8.encoderCalls
            out.write(line)
            first = false
        }
    }
    out.write(["event": "summary", "footprintMiB": footprint().current, "peakMiB": footprint().peak])
}

func runStop() async throws {
    let out = JSONLines(required("out"))
    let gap = Double(arguments["gap-ms"] ?? "0")!
    let repeats = Int(arguments["repeat"] ?? "1")!
    let models = try await loadModels()
    _ = try await transcribe([Float](repeating: 0, count: 32_000), models)
    for run in 0..<repeats {
        for clip in try clips() {
            let samples = padded(try loadSamples(clip.audio))
            let manager = newManager()
            try await manager.initialize(models: models)
            let decode = VoiceRecordingTranscription.decoder(manager)
            var live = VoiceIncrementalTranscription()
            for start in stride(from: 0, to: samples.count, by: 8_000) {
                try await live.append(Array(samples[start..<min(samples.count, start + 8_000)]), decode: decode)
            }
            if gap > 0 { try await Task.sleep(for: .milliseconds(Int(gap))) }
            Round8.reset()
            let start = now()
            let text = VoiceTranscriptSanitizer.clean(try await live.finish(samples, decode: decode) ?? "PREFIX MISMATCH")
            let elapsed = now() - start
            await manager.cleanup()
            var line = row(clip, text: text, ms: elapsed, run: run, first: false)
            line["stages"] = Round8.stageMs
            line["encoderCalls"] = Round8.encoderCalls
            out.write(line)
        }
    }
}

/// 20 ms RMS frames; speech is 10 dB over the clip's 10th-percentile floor and above -64 dBFS.
/// Deliberately simple, no VAD model. It sees the whole clip, so it is not causal: an app version must track
/// the floor as audio arrives, and that version has not been tested.
func speechEnd(_ samples: [Float]) -> Int? {
    let frame = 320
    let rms = stride(from: 0, to: samples.count - frame + 1, by: frame).map { start in
        samples.withUnsafeBufferPointer { vDSP.rootMeanSquare(UnsafeBufferPointer(rebasing: $0[start..<(start + frame)])) }
    }
    guard !rms.isEmpty else { return nil }
    let floor = rms.sorted()[rms.count / 10]
    let threshold = max(floor * 3.16, 0.00063)
    guard let last = rms.lastIndex(where: { $0 > threshold }) else { return nil }
    return (last + 1) * frame
}

func runCuts() async throws {
    let out = JSONLines(required("out"))
    let offsets = (arguments["offsets"] ?? "0,120,200,300,500,1000").split(separator: ",").map { Int($0)! }
    let models = try await loadModels()
    _ = try await transcribe([Float](repeating: 0, count: 32_000), models)
    for clip in try clips() {
        let source = try loadSamples(clip.audio)
        guard let end = speechEnd(source), end > 8_000 else { continue }
        // Room tone for the silence after speech: the clip's own quietest 200 ms, repeated back and forth.
        let window = 3_200
        let quiet = stride(from: 0, to: source.count - window, by: 1_600).min { a, b in
            vDSP.sumOfSquares(source[a..<(a + window)]) < vDSP.sumOfSquares(source[b..<(b + window)])
        }!
        let tone = Array(source[quiet..<(quiet + window)])
        var audio = Array(source[..<end])
        let natural = Array(source[end...])
        audio += natural
        var forward = false
        while audio.count < end + 16_000 { audio += forward ? tone : tone.reversed(); forward.toggle() }
        var cuts: [String: Any] = [:]
        for offset in offsets {
            let result = try await transcribe(Array(audio[..<(end + offset * 16)]), models)
            cuts[String(offset)] = ["text": result.text, "ms": result.ms] as [String: Any]
        }
        out.write(["event": "clip", "id": clip.id, "set": clip.set, "language": clip.language, "category": clip.category,
                   "reference": clip.reference, "audioSeconds": clip.seconds, "speechEnd": Double(end) / 16_000,
                   "naturalTail": Double(natural.count) / 16_000, "cuts": cuts])
    }
}

func runLoad() async throws {
    let samples = try loadSamples(required("wav"))
    let before = footprint().current
    var start = now()
    var models: AsrModels? = try await loadModels()
    let load = now() - start
    start = now()
    _ = try await transcribe(samples, models!)
    let first = now() - start
    for seconds in [3, 8, 14] where samples.count >= seconds * 16_000 { _ = try await transcribe(Array(samples[..<(seconds * 16_000)]), models!) }
    let idle = footprint()
    models = nil
    Round8.ladder = []
    try await Task.sleep(for: .seconds(2))
    let line: [String: Any] = ["event": "load", "loadMs": load, "functionsMs": loadTimes, "firstDecodeMs": first,
                              "beforeMiB": before, "idleMiB": idle.current, "peakMiB": idle.peak, "releasedMiB": footprint().current]
    print(String(decoding: try JSONSerialization.data(withJSONObject: line, options: [.sortedKeys]), as: UTF8.self))
}

switch command {
case "eval": try await runEval()
case "stop": try await runStop()
case "cuts": try await runCuts()
case "load": try await runLoad()
default: print("usage: Round8Bench eval|stop|cuts|load --models DIR [--ladder Encoder.mlmodelc] [--hidden 640] --manifest M --out F")
}
