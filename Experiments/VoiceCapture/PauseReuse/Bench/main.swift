import AVFoundation
import Accelerate
import FluidAudio
import Foundation

// Pause reuse bench. VoiceModel, MicBuffer, VoicePauseDetector and VoicePauseReuse are the app's own files
// (generated copies). This file replaces the microphone with a feeder of 512-frame 48 kHz blocks and repeats
// VoiceCapture's sequence. No microphone, no UI, no Rasc user data; transcripts go only to --out.
//
//   Clip selection: [--language pt-BR] [--every N] [--limit N]. Room tone after the last word: the clip's own
//   quietest 200 ms, repeated back and forth.
//   accuracy --models DIR --manifest M --out F [--pauses 0,120,...] [--variants base,quiet20,...]
//       Logical time: blocks are appended at once and a pause decode is made as soon as the detector asks.
//       Per clip, variant and pause P before Stop: "today" decodes the recording to P + 120 ms tail;
//       "reuse" streams it, follows VoicePauseReuse and commits the kept decode or decodes as today.
//   latency --models DIR --manifest M --out F [--pauses ...] [--seconds 3,10] [--variant base]
//       Wall-clock pace, previews every 500 ms, the app's 40 ms loop; Stop -> raw text for both flows.

enum VoiceModelAssets {
    static func availableFolder() throws -> URL { URL(fileURLWithPath: required("models")) }
}

struct Clip: Decodable { let id, set, audio, language, category, reference: String; let seconds: Double }

let argv = Array(CommandLine.arguments.dropFirst())
let command = argv.first ?? "help"
let arguments: [String: String] = {
    var out: [String: String] = [:]
    var i = 1
    while i < argv.count {
        guard argv[i].hasPrefix("--") else { i += 1; continue }
        let key = String(argv[i].dropFirst(2))
        if i + 1 < argv.count, !argv[i + 1].hasPrefix("--") { out[key] = argv[i + 1]; i += 2 } else { out[key] = "1"; i += 1 }
    }
    return out
}()
func required(_ key: String) -> String {
    guard let value = arguments[key] else { FileHandle.standardError.write(Data("missing --\(key)\n".utf8)); exit(2) }
    return value
}
func now() -> Double { Double(DispatchTime.now().uptimeNanoseconds) / 1e6 }
func list(_ key: String, _ fallback: String) -> [String] { (arguments[key] ?? fallback).split(separator: ",").map(String.init) }

func loadSamples(_ path: String) throws -> [Float] {
    let file = try AVAudioFile(forReading: URL(fileURLWithPath: path))
    let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))!
    try file.read(into: buffer)
    precondition(file.processingFormat.sampleRate == 16_000 && file.processingFormat.channelCount == 1)
    return Array(UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength)))
}

func clips() throws -> [Clip] {
    var all = try JSONDecoder().decode([Clip].self, from: Data(contentsOf: URL(fileURLWithPath: required("manifest"))))
    all = all.filter { !$0.reference.isEmpty }
    if let language = arguments["language"] { all = all.filter { $0.language == language } }
    if let every = arguments["every"].flatMap(Int.init) { all = all.enumerated().filter { $0.offset % every == 0 }.map(\.element) }
    if let limit = arguments["limit"].flatMap(Int.init) { all = Array(all.prefix(limit)) }
    return all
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

func rms(_ samples: ArraySlice<Float>) -> Float { samples.isEmpty ? 0 : samples.withUnsafeBufferPointer { vDSP.rootMeanSquare($0) } }

/// Round 8's whole-clip end of speech (20 ms frames, 10 dB over the 10th percentile, above -64 dBFS). Used only
/// to place the Stop press; the app's detector never sees it.
func frames20(_ s: [Float]) -> [Float] { stride(from: 0, to: s.count - 320 + 1, by: 320).map { rms(s[$0..<($0 + 320)]) } }
func speechBounds(_ s: [Float]) -> (start: Int, end: Int)? {
    let f = frames20(s)
    guard !f.isEmpty else { return nil }
    let threshold = max(f.sorted()[f.count / 10] * 3.16, 0.00063)
    guard let first = f.firstIndex(where: { $0 > threshold }), let last = f.lastIndex(where: { $0 > threshold }) else { return nil }
    return (first * 320, (last + 1) * 320)
}

/// Deterministic noise so runs repeat.
struct Noise { var state: UInt64; mutating func next() -> Float {
    state = state &* 6364136223846793005 &+ 1442695040888963407
    return Float(Int64(bitPattern: state >> 11) % 2_000_001 - 1_000_000) / 1_000_000 } }

/// The variant of a 16 kHz clip a speaker might produce. Speech bounds are those of the base clip.
func variant(_ name: String, _ base: [Float], end: Int, start: Int) -> [Float] {
    switch name {
    case "base": return base
    case "quiet20": return base.map { $0 * 0.1 }
    case "quiet30": return base.map { $0 * 0.0316 }
    case "noise10", "noise5":
        // White noise 10 (5) dB under the speech's RMS, over the whole recording: a fan or a cafe.
        let speech = rms(base[start..<end])
        let level = speech / Float(name == "noise10" ? 3.16 : 1.78) * 1.732
        var noise = Noise(state: 8)
        return base.map { $0 + noise.next() * level }
    case "room", "roomquiet", "roomfade":
        // A quiet room on a laptop microphone: steady noise 40 dB under the speech, over the whole recording.
        // roomquiet: the speaker 20 dB quieter in the same room; roomfade: the last second fades 20 dB.
        var noise = Noise(state: 11)
        let level = rms(base[start..<end]) * 0.01 * 1.732
        let speech = name == "roomquiet" ? base.map { $0 * 0.1 } : name == "roomfade" ? variant("fade", base, end: end, start: start) : base
        return speech.map { $0 + noise.next() * level }
    case "fade":
        // The last second of speech falls 20 dB: a trailing-off final phrase.
        var out = base
        let from = max(start, end - 16_000)
        for i in from..<out.count {
            let t = min(1, Float(i - from) / Float(max(1, end - from)))
            out[i] *= 1 - 0.9 * t
        }
        return out
    default: fatalError("variant \(name)")
    }
}

/// A recording that stops `pauseMs` after the last speech, plus `extraMs` (the tail): the clip's own trailing
/// audio, then its quietest 200 ms repeated back and forth as room tone. Starts 100 ms before speech.
func recording(_ s: [Float], start: Int, end: Int, pauseMs: Int, extraMs: Int) -> [Float] {
    let window = 3_200
    let quiet = stride(from: 0, to: max(1, s.count - window), by: 1_600).min { a, b in
        vDSP.sumOfSquares(s[a..<min(s.count, a + window)]) < vDSP.sumOfSquares(s[b..<min(s.count, b + window)])
    } ?? 0
    let tone = Array(s[quiet..<min(s.count, quiet + window)])
    var audio = Array(s[max(0, start - 1_600)...])
    let stop = (end - max(0, start - 1_600)) + (pauseMs + extraMs) * 16
    var forward = false
    while audio.count < stop { audio += forward ? tone : tone.reversed(); forward.toggle() }
    return Array(audio[..<stop])
}

func to48k(_ samples: [Float]) throws -> [Float] {
    let from = AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1)!
    let to = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1)!
    let input = AVAudioPCMBuffer(pcmFormat: from, frameCapacity: AVAudioFrameCount(samples.count))!
    input.frameLength = input.frameCapacity
    input.floatChannelData![0].update(from: samples, count: samples.count)
    let output = AVAudioPCMBuffer(pcmFormat: to, frameCapacity: AVAudioFrameCount(samples.count * 3 + 4_096))!
    var fed = false
    var error: NSError?
    AVAudioConverter(from: from, to: to)!.convert(to: output, error: &error) { _, status in
        status.pointee = fed ? .endOfStream : .haveData
        defer { fed = true }
        return fed ? nil : input
    }
    if let error { throw error }
    return Array(UnsafeBufferPointer(start: output.floatChannelData![0], count: Int(output.frameLength)))
}

func newBuffer() -> MicBuffer {
    let buffer = MicBuffer(rate: 16_000, compactTo16kDuringCapture: true)
    _ = buffer.resetRateIfEmpty(48_000)
    return buffer
}

func feed(_ samples: [Float], from: Int, to: Int, into buffer: MicBuffer) {
    var offset = from
    while offset < to {
        let count = min(512, to - offset)
        samples.withUnsafeBufferPointer { buffer.append(UnsafeBufferPointer(rebasing: $0[offset..<(offset + count)])) }
        offset += count
    }
}

func runAccuracy() async throws {
    let out = JSONLines(required("out"))
    let pauses = list("pauses", "0,120,200,300,500,1000").map { Int($0)! }
    let variants = list("variants", "base,quiet20,quiet30,noise10,noise5,fade")
    let model = VoiceModel()
    try await model.prepare()
    for clip in try clips() {
        let source = try loadSamples(clip.audio)
        guard let bounds = speechBounds(source), bounds.end - bounds.start > 8_000 else { continue }
        for name in variants where clip.set == "fleurs" || name == "base" {
            let audio16 = variant(name, source, end: bounds.end, start: bounds.start)
            for pause in pauses {
                let full48 = try to48k(recording(audio16, start: bounds.start, end: bounds.end, pauseMs: pause, extraMs: 120))
                let stopAt = full48.count - 120 * 48
                // Today: tail, then the batch decode (identical to the live finish by design).
                let todayBuffer = newBuffer()
                feed(full48, from: 0, to: full48.count, into: todayBuffer)
                let todayText = VoiceTranscriptSanitizer.clean(try await model.transcribe(todayBuffer.audio()) {})

                let buffer = newBuffer()
                let token = UUID()
                guard await model.startLive(id: token) else { fatalError("live") }
                var decodedEnd: Int?
                var pauseDecodes = 0
                var offset = 0
                while offset < stopAt {
                    let next = min(stopAt, offset + 512)
                    feed(full48, from: offset, to: next, into: buffer)
                    offset = next
                    let state = buffer.pauseState()
                    if VoicePauseReuse.shouldDecode(state, decodedSpeechEnd: decodedEnd) {
                        decodedEnd = state.speechEnd
                        if await model.decodeLive(id: token, from: buffer) != nil { pauseDecodes += 1 }
                    }
                }
                let atStop = buffer.pauseState()
                let plan = VoicePauseReuse.plan(atStop, decodedSpeechEnd: decodedEnd, interrupted: false)
                if plan == .decodeDuringTail { _ = await model.decodeLive(id: token, from: buffer) }
                if plan != .skipTail { feed(full48, from: stopAt, to: full48.count, into: buffer) }
                let recorded = buffer.audio()
                let sealed = buffer.pauseState()
                var reused = false
                var raw: String
                if plan != .ordinary, let required = VoicePauseReuse.requiredCount(sealed),
                   let kept = await model.commitLive(id: token, audio: recorded, minimumCount: required) {
                    raw = kept
                    reused = true
                } else {
                    raw = try await model.transcribe(recorded) {}
                }
                let text = VoiceTranscriptSanitizer.clean(raw)
                let trueEnd = (bounds.end - max(0, bounds.start - 1_600))
                out.write(["event": "clip", "id": clip.id, "set": clip.set, "language": clip.language, "category": clip.category,
                           "variant": name, "pause": pause, "reference": clip.reference, "today": todayText, "reuse": text,
                           "plan": "\(plan)", "reused": reused, "pauseDecodes": pauseDecodes,
                           "reliable": sealed.reliable, "detectedEndMs": (sealed.speechEnd ?? -16) / 16, "trueEndMs": trueEnd / 16,
                           "analyzedMs": sealed.analyzed / 16])
            }
        }
    }
}

/// Wall-clock feeder: a 512-frame block exists once its last frame has been recorded.
final class Feeder: @unchecked Sendable {
    private let lock = NSLock()
    private var running = true
    private(set) var started = 0.0
    func stop() { lock.withLock { running = false } }
    private var active: Bool { lock.withLock { running } }
    init(_ samples: [Float], into buffer: MicBuffer) {
        let thread = Thread { [self] in
            let block = 512, start = DispatchTime.now().uptimeNanoseconds
            var offset = 0
            while active, offset < samples.count {
                let count = min(block, samples.count - offset)
                let due = start + UInt64(Double(offset + count) / 48_000 * 1e9), time = DispatchTime.now().uptimeNanoseconds
                if due > time { usleep(UInt32((due - time) / 1_000)) }
                samples.withUnsafeBufferPointer { buffer.append(UnsafeBufferPointer(rebasing: $0[offset..<(offset + count)])) }
                offset += count
            }
        }
        thread.qualityOfService = .userInteractive
        thread.start()
    }
}

/// VoiceCapture's listening loop and Stop, on the main actor, with or without pause reuse.
@MainActor final class Flow {
    let model: VoiceModel
    var listening = false
    var decodedEnd: Int?
    var pauseDecodes = 0
    var previews = 0
    init(_ model: VoiceModel) { self.model = model }

    func record(_ audio48: [Float], stopAtFrames: Int, reuse: Bool) async throws -> [String: Any] {
        let buffer = newBuffer()
        let feeder = Feeder(audio48, into: buffer)
        while !buffer.hasReceivedFrames { try await Task.sleep(for: .milliseconds(32)) }
        let token = UUID()
        (listening, decodedEnd, pauseDecodes, previews) = (true, nil, 0, 0)
        let model = self.model
        let loop = Task { @MainActor in
            guard await model.startLive(id: token) else { return }
            var nextPreview = ContinuousClock.now
            while self.listening {
                let tick = ContinuousClock.now
                let state = buffer.pauseState()
                if reuse, VoicePauseReuse.shouldDecode(state, decodedSpeechEnd: self.decodedEnd), let end = state.speechEnd {
                    self.decodedEnd = end
                    guard await model.decodeLive(id: token, from: buffer) != nil else { break }
                    self.pauseDecodes += 1
                } else if tick >= nextPreview, self.decodedEnd == nil || self.decodedEnd != state.speechEnd {
                    guard await model.previewLive(id: token, from: buffer) != nil else { break }
                    self.previews += 1
                } else {
                    do { try await Task.sleep(for: .milliseconds(40)) } catch { return }
                    continue
                }
                nextPreview = tick.advanced(by: .milliseconds(500))
                do { try await Task.sleep(for: .milliseconds(40)) } catch { return }
            }
        }
        // The user presses Stop once the buffer holds the recording up to the press.
        while buffer.status().count < stopAtFrames { try await Task.sleep(for: .milliseconds(1)) }
        let stop = now()
        let plan = reuse ? VoicePauseReuse.plan(buffer.pauseState(), decodedSpeechEnd: decodedEnd, interrupted: false) : .ordinary
        listening = false
        loop.cancel()
        let tailDecode = plan == .decodeDuringTail ? Task { _ = await model.decodeLive(id: token, from: buffer) } : nil
        if plan != .skipTail { try await Task.sleep(for: .milliseconds(120)) }
        feeder.stop()
        let recorded = buffer.audio()
        await tailDecode?.value
        var reused = false
        let raw: String
        if plan != .ordinary, let required = VoicePauseReuse.requiredCount(buffer.pauseState()),
           let kept = await model.commitLive(id: token, audio: recorded, minimumCount: required) {
            raw = kept
            reused = true
        } else {
            raw = try await model.transcribe(recorded) {}
        }
        let text = VoiceTranscriptSanitizer.clean(raw)
        let ms = now() - stop
        await model.endLive(id: token)
        return ["stopToTextMs": ms, "plan": "\(plan)", "reused": reused, "pauseDecodes": pauseDecodes, "previews": previews,
                "transcript": text, "seconds": recorded.seconds]
    }
}

func runLatency() async throws {
    let out = JSONLines(required("out"))
    let pauses = list("pauses", "0,150,300,500").map { Int($0)! }
    let lengths = list("seconds", "3,10").map { Double($0)! }
    let model = VoiceModel()
    try await model.prepare()
    let flow = await Flow(model)
    _ = try await model.transcribe(VoiceAudio(samples: [Float](repeating: 0, count: 32_000), rate: 16_000, peak: 0, activitySeconds: 1)) {}
    for clip in try clips() where clip.set == "fleurs" {
        let original = try loadSamples(clip.audio)
        guard let bounds = speechBounds(original) else { continue }
        let source = variant(arguments["variant"] ?? "base", original, end: bounds.end, start: bounds.start)
        for length in lengths {
            // Cut the clip to about `length` s of speech at its quietest point near that length.
            let want = bounds.start + Int(length * 16_000)
            guard want < bounds.end else { continue }
            let f = frames20(source)
            let lo = max(bounds.start / 320 + 25, want / 320 - 25), hi = min(f.count - 1, want / 320 + 25)
            guard lo < hi, let cutFrame = (lo...hi).min(by: { f[$0] < f[$1] }) else { continue }
            let end = cutFrame * 320
            for pause in pauses {
                for reuse in [false, true] {
                    // Silence after the cut is room tone; 400 ms more than the press so the tail has audio.
                    let frames48 = try to48k(recording(Array(source[..<end]), start: bounds.start, end: end, pauseMs: pause, extraMs: 400))
                    let stopAt = (end - max(0, bounds.start - 1_600) + pause * 16) * 3
                    var row = try await flow.record(frames48, stopAtFrames: stopAt, reuse: reuse)
                    row["event"] = "clip"; row["id"] = clip.id; row["language"] = clip.language; row["reference"] = clip.reference
                    row["pause"] = pause; row["reuse"] = reuse; row["length"] = length; row["variant"] = arguments["variant"] ?? "base"
                    out.write(row)
                    try await Task.sleep(for: .milliseconds(600))
                }
            }
        }
    }
}

switch command {
case "accuracy": try await runAccuracy()
case "latency": try await runLatency()
default: print("usage: PauseBench accuracy|latency --models DIR --manifest M --out F")
}
