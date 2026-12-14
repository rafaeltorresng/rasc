@preconcurrency import AVFoundation
import Darwin
import Foundation
import Metal

// ASRBench: one batch=1 harness for three engines, same audio loader, same timers, same metrics.
//
//   ASRBench eval --engine fluid|cohere-metal|cohere-metal-ane|nanoattention --model <dir>
//                 --manifest <manifest.json> --out <rows.jsonl>
//                 [--lang auto|fixed|<code>] [--chunk native|pause20] [--limit N]
//                 [--gap <s>] [--keep-warm-ms <ms>] [--idle-probe <s>]
//   ASRBench stress --seconds <s> --out <log>     GPU compute load in its own process (contention runs)
//
// Rows match the CohereNano / Round 5 JSONL shape so Round5/scripts/score_round5.py scores them unchanged.

struct CorpusEntry: Decodable {
    let id: String
    let audio: String?
    let reference: String?
    let spoken_text: String?
    let intended_text: String?
    let locale: String?
    let language: String?
    let scenario: String?
    let category: String?
    let durationSeconds: Double?
}

struct Row: Encodable {
    let id: String
    let language: String?
    let category: String?
    let reference: String?
    let spoken_text: String?
    let intended_text: String?
    let transcript: String
    let audioSeconds: Double
    let coldFirstClip: Bool
    let promptLanguage: String
    let chunking: String
    let gapSeconds: Double
    let transcribeTotalMs: Double
    let realTimeFactor: Double?
    let physFootprintMiB: Double
    let residentMiB: Double
    let error: String?
}

struct Meta: Encodable {
    let engine: String
    let model: String
    let modelBytes: Int64
    let manifest: String
    let lang: String
    let chunking: String
    let gapSeconds: Double
    let keepWarmMs: Int
    let clips: Int
    let audioSeconds: Double
    let os: String
    let footprintBeforeLoadMiB: Double
    let coldLoadMs: Double
    let firstInferMs: Double?
    let footprintAfterLoadMiB: Double
    let residentAfterLoadMiB: Double
    let gpuAllocatedAfterLoadMiB: Double?
    let footprintPeakMiB: Double
    let residentPeakMiB: Double
    let gpuAllocatedPeakMiB: Double?
    let footprintPostReleaseMiB: Double?
    let residentPostReleaseMiB: Double?
    let idleProbeSeconds: Double?
    let postIdleReloadMs: Double?
    let postIdleFirstInferMs: Double?
    /// System-wide used memory (active + inactive anonymous + wired + compressor) relative to before load.
    /// Captures what the process footprint cannot: Core ML/ANE memory held by system daemons, GPU-mapped weights.
    let systemUsedDeltaAfterLoadMiB: Double
    let systemUsedDeltaPeakMiB: Double
    /// Timed clip loop only (load excluded). Epochs let scripts/power.py integrate macmon samples.
    let loopStartEpoch: Double
    let loopEndEpoch: Double
    let loopWallSeconds: Double
    let loopCpuSeconds: Double
}

// MARK: - Process counters

func taskVM() -> (footprint: Double, resident: Double) {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
    let kr = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
    }
    guard kr == KERN_SUCCESS else { return (-1, -1) }
    return (Double(info.phys_footprint) / 1_048_576, Double(info.resident_size) / 1_048_576)
}

/// Wired + active + inactive + compressor-occupied pages, system-wide.
func systemUsedMiB() -> Double {
    var stats = vm_statistics64()
    var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
    let kr = withUnsafeMutablePointer(to: &stats) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count) }
    }
    guard kr == KERN_SUCCESS else { return -1 }
    let pages = UInt64(stats.wire_count) + UInt64(stats.active_count) + UInt64(stats.inactive_count)
        + UInt64(stats.compressor_page_count) - UInt64(stats.purgeable_count) - UInt64(stats.external_page_count)
    return Double(pages) * Double(vm_kernel_page_size) / 1_048_576
}

func cpuSeconds() -> Double {
    var usage = rusage()
    getrusage(RUSAGE_SELF, &usage)
    func s(_ t: timeval) -> Double { Double(t.tv_sec) + Double(t.tv_usec) / 1e6 }
    return s(usage.ru_utime) + s(usage.ru_stime)
}

func ms(_ d: Duration) -> Double { Double(d.components.seconds) * 1000 + Double(d.components.attoseconds) / 1e15 }

func arg(_ name: String, _ args: [String]) -> String? {
    guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
    return args[i + 1]
}

func folderBytes(_ url: URL) -> Int64 {
    let e = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey])
    var total: Int64 = 0
    while let f = e?.nextObject() as? URL {
        let v = try? f.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
        if v?.isRegularFile == true { total += Int64(v?.fileSize ?? 0) }
    }
    return total
}

// MARK: - Audio (same loader as CohereNanoBench: most active channel, AVAudioConverter to 16 kHz)

func loadAudio16kMono(_ url: URL) throws -> [Float] {
    let file = try AVAudioFile(forReading: url)
    let format = file.processingFormat
    guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(file.length)) else {
        throw BenchError.audio("buffer \(url.lastPathComponent)")
    }
    try file.read(into: buffer)
    let n = Int(buffer.frameLength), channels = Int(format.channelCount)
    guard n > 0, let ptrs = buffer.floatChannelData else { throw BenchError.audio("empty \(url.lastPathComponent)") }
    func power(_ c: Int) -> Double { (0..<n).reduce(0) { $0 + Double(ptrs[c][$1] * ptrs[c][$1]) } }
    let best = channels == 1 ? 0 : (0..<channels).max(by: { power($0) < power($1) })!
    let mono = Array(UnsafeBufferPointer(start: ptrs[best], count: n))
    if abs(format.sampleRate - 16_000) < 0.5 { return mono }

    guard let inFmt = AVAudioFormat(standardFormatWithSampleRate: format.sampleRate, channels: 1),
          let outFmt = AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1),
          let converter = AVAudioConverter(from: inFmt, to: outFmt),
          let inBuf = AVAudioPCMBuffer(pcmFormat: inFmt, frameCapacity: AVAudioFrameCount(n)),
          let outBuf = AVAudioPCMBuffer(pcmFormat: outFmt, frameCapacity: AVAudioFrameCount(Double(n) * 16_000 / format.sampleRate) + 4096)
    else { throw BenchError.audio("converter") }
    inBuf.frameLength = AVAudioFrameCount(n)
    mono.withUnsafeBufferPointer { inBuf.floatChannelData![0].update(from: $0.baseAddress!, count: n) }
    final class Fed: @unchecked Sendable { var done = false }
    let fed = Fed()
    var error: NSError?
    let status = converter.convert(to: outBuf, error: &error) { _, outStatus in
        if fed.done { outStatus.pointee = .endOfStream; return nil }
        fed.done = true
        outStatus.pointee = .haveData
        return inBuf
    }
    guard status != .error else { throw BenchError.audio("convert \(error?.localizedDescription ?? "?")") }
    return Array(UnsafeBufferPointer(start: outBuf.floatChannelData![0], count: Int(outBuf.frameLength)))
}

// MARK: - Pause-aligned 20 s chunks (same as CohereNanoBench --pause-chunks)

func pauseChunks(_ s: [Float], maxChunk: Int = 20 * 16_000, search: Int = 8 * 16_000) -> [Range<Int>] {
    guard s.count > maxChunk else { return [0..<s.count] }
    var ranges: [Range<Int>] = [], start = 0
    while start < s.count {
        let end = min(s.count, start + maxChunk)
        var cut = end
        if end < s.count {
            var best = Double.infinity, pos = max(start + maxChunk / 2, end - search)
            let win = 1_600
            while pos + win <= end {
                var e = 0.0
                for i in pos..<(pos + win) { e += Double(s[i] * s[i]) }
                if e < best { best = e; cut = pos + win / 2 }
                pos += win / 2
            }
        }
        ranges.append(start..<cut)
        start = cut
    }
    return ranges
}

func promptLanguage(_ mode: String, _ entry: CorpusEntry) -> String {
    switch mode {
    case "auto": return "auto"
    case "fixed":
        let raw = (entry.language ?? entry.locale ?? "en").lowercased()
        return String(raw.prefix(2))
    default: return mode
    }
}

// MARK: - eval

func makeEngine(_ name: String, model: URL) throws -> BenchEngine {
    switch name {
    case "fluid": return FluidEngine(folder: model)
    case "cohere-metal": return CohereMetalEngine(folder: model)
    case "cohere-metal-ane": return CohereMetalEngine(folder: model, useANEEncoder: true)
    case "cohere-metal-compact": return CohereMetalCompactEngine(folder: model)
    case "nanoattention": return NanoAttentionEngine(folder: model)
    default: throw BenchError.usage("unknown engine \(name)")
    }
}

func runEval(_ args: [String]) async throws {
    guard let engineName = arg("--engine", args), let modelPath = arg("--model", args),
          let manifestPath = arg("--manifest", args), let outPath = arg("--out", args)
    else { throw BenchError.usage("--engine --model --manifest --out are required") }
    let lang = arg("--lang", args) ?? "auto"
    let chunking = arg("--chunk", args) ?? "native"
    let limit = Int(arg("--limit", args) ?? "0") ?? 0
    let gap = Double(arg("--gap", args) ?? "0") ?? 0
    let keepWarmMs = Int(arg("--keep-warm-ms", args) ?? "0") ?? 0
    let idleProbe = arg("--idle-probe", args).flatMap(Double.init)

    let modelURL = URL(fileURLWithPath: modelPath)
    let manifestURL = URL(fileURLWithPath: manifestPath)
    let root = manifestURL.deletingLastPathComponent()
    var entries = try JSONDecoder().decode([CorpusEntry].self, from: Data(contentsOf: manifestURL))
    if limit > 0 { entries = Array(entries.prefix(limit)) }

    // Decode all audio first so file I/O never lands inside a timed region.
    let audio = try entries.map { try loadAudio16kMono(root.appending(path: $0.audio ?? "\($0.id).wav")) }

    let engine = try makeEngine(engineName, model: modelURL)
    let before = taskVM()
    let systemBefore = systemUsedMiB()
    let t0 = ContinuousClock.now
    try await engine.load()
    let coldLoadMs = ms(t0.duration(to: .now))
    let afterLoad = taskVM()
    let gpuAfterLoad = engine.gpuAllocatedBytes()
    var peak = afterLoad
    var gpuPeak = gpuAfterLoad ?? 0
    let systemAfterLoad = systemUsedMiB()
    var systemPeak = systemAfterLoad

    let outURL = URL(fileURLWithPath: outPath)
    try FileManager.default.createDirectory(at: outURL.deletingLastPathComponent(), withIntermediateDirectories: true)
    FileManager.default.createFile(atPath: outURL.path, contents: nil)
    let out = try FileHandle(forWritingTo: outURL)
    defer { try? out.close() }
    let encoder = JSONEncoder()

    var firstInferMs: Double?
    let loopStart = Date().timeIntervalSince1970, loopClock = ContinuousClock.now, cpuStart = cpuSeconds()
    for (i, entry) in entries.enumerated() {
        let samples = audio[i]
        let prompt = promptLanguage(lang, entry)

        if gap > 0 {
            // Idle between dictations. With --keep-warm-ms, ping the engine as cohere-metal recommends
            // while the person is speaking; otherwise the accelerator is left to clock down.
            let until = ContinuousClock.now + .milliseconds(Int(gap * 1000))
            while ContinuousClock.now < until {
                if keepWarmMs > 0 { try await engine.keepWarm() }
                try await Task.sleep(for: .milliseconds(keepWarmMs > 0 ? keepWarmMs : Int(gap * 1000)))
            }
        }

        var text = "", err: String?
        let t = ContinuousClock.now
        do {
            if chunking == "pause20", engineName != "fluid", samples.count > 20 * 16_000 {
                var parts: [String] = []
                for r in pauseChunks(samples) {
                    let p = try await engine.transcribe(Array(samples[r]), language: prompt)
                    if !p.isEmpty { parts.append(p) }
                }
                text = parts.joined(separator: " ")
            } else {
                text = try await engine.transcribe(samples, language: prompt)
            }
        } catch { err = String(describing: error) }
        let total = ms(t.duration(to: .now))
        if i == 0 { firstInferMs = total }
        let vm = taskVM()
        peak = (max(peak.footprint, vm.footprint), max(peak.resident, vm.resident))
        gpuPeak = max(gpuPeak, engine.gpuAllocatedBytes() ?? 0)
        systemPeak = max(systemPeak, systemUsedMiB())
        let seconds = Double(samples.count) / 16_000
        let row = Row(id: entry.id, language: entry.language ?? entry.locale, category: entry.category ?? entry.scenario,
                      reference: entry.reference, spoken_text: entry.spoken_text, intended_text: entry.intended_text,
                      transcript: text, audioSeconds: seconds, coldFirstClip: i == 0, promptLanguage: prompt,
                      chunking: engineName == "fluid" ? "rasc" : chunking, gapSeconds: gap,
                      transcribeTotalMs: total, realTimeFactor: seconds > 0 ? total / 1000 / seconds : nil,
                      physFootprintMiB: vm.footprint, residentMiB: vm.resident, error: err)
        try out.write(contentsOf: encoder.encode(row) + Data([0x0A]))
        if (i + 1) % 25 == 0 { FileHandle.standardError.write(Data("\(engine.label): \(i + 1)/\(entries.count)\n".utf8)) }
    }
    let loopEnd = Date().timeIntervalSince1970, loopWall = ms(loopClock.duration(to: .now)) / 1000, cpuEnd = cpuSeconds()

    var postRelease: (footprint: Double, resident: Double)?
    var reloadMs: Double?, reloadInferMs: Double?
    if let idle = idleProbe {
        await engine.release()
        try await Task.sleep(for: .milliseconds(500))
        postRelease = taskVM()
        try await Task.sleep(for: .milliseconds(Int(idle * 1000)))
        let r = ContinuousClock.now
        try await engine.load()
        reloadMs = ms(r.duration(to: .now))
        if let first = audio.first, let entry = entries.first {
            let f = ContinuousClock.now
            _ = try await engine.transcribe(first, language: promptLanguage(lang, entry))
            reloadInferMs = ms(f.duration(to: .now))
        }
    }

    let mib = { (b: Int?) in b.map { Double($0) / 1_048_576 } }
    let meta = Meta(
        engine: engine.label, model: modelURL.lastPathComponent, modelBytes: folderBytes(modelURL),
        manifest: manifestURL.path, lang: lang, chunking: chunking, gapSeconds: gap, keepWarmMs: keepWarmMs,
        clips: entries.count, audioSeconds: audio.reduce(0) { $0 + Double($1.count) / 16_000 },
        os: ProcessInfo.processInfo.operatingSystemVersionString,
        footprintBeforeLoadMiB: before.footprint, coldLoadMs: coldLoadMs, firstInferMs: firstInferMs,
        footprintAfterLoadMiB: afterLoad.footprint, residentAfterLoadMiB: afterLoad.resident,
        gpuAllocatedAfterLoadMiB: mib(gpuAfterLoad), footprintPeakMiB: peak.footprint, residentPeakMiB: peak.resident,
        gpuAllocatedPeakMiB: gpuAfterLoad == nil ? nil : mib(gpuPeak),
        footprintPostReleaseMiB: postRelease?.footprint, residentPostReleaseMiB: postRelease?.resident,
        idleProbeSeconds: idleProbe, postIdleReloadMs: reloadMs, postIdleFirstInferMs: reloadInferMs,
        systemUsedDeltaAfterLoadMiB: systemAfterLoad - systemBefore, systemUsedDeltaPeakMiB: systemPeak - systemBefore,
        loopStartEpoch: loopStart, loopEndEpoch: loopEnd, loopWallSeconds: loopWall, loopCpuSeconds: cpuEnd - cpuStart
    )
    let metaEncoder = JSONEncoder()
    metaEncoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    try metaEncoder.encode(meta).write(to: outURL.deletingPathExtension().appendingPathExtension("meta.json"))
    FileHandle.standardError.write(Data("\(engine.label): done \(entries.count) clips -> \(outURL.lastPathComponent)\n".utf8))
}

// MARK: - stress: a steady GPU compute load, logged as passes/s so its own slowdown is visible too

let stressSource = """
#include <metal_stdlib>
using namespace metal;
kernel void burn(device float4 *buf [[buffer(0)]], uint id [[thread_position_in_grid]]) {
    float4 v = buf[id];
    for (int i = 0; i < 2048; i++) { v = fma(v, float4(1.0001), float4(0.0001)); v = sin(v); }
    buf[id] = v;
}
"""

func runStress(_ args: [String]) throws {
    let seconds = Double(arg("--seconds", args) ?? "60") ?? 60
    let logPath = arg("--out", args) ?? "/dev/stderr"
    guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { throw BenchError.engine("no Metal") }
    let lib = try device.makeLibrary(source: stressSource, options: nil)
    let pso = try device.makeComputePipelineState(function: lib.makeFunction(name: "burn")!)
    let n = 1 << 18
    let buf = device.makeBuffer(length: n * 16, options: .storageModePrivate)!
    FileManager.default.createFile(atPath: logPath, contents: nil)
    let log = FileHandle(forWritingAtPath: logPath)!
    let end = ContinuousClock.now + .milliseconds(Int(seconds * 1000))
    var windowStart = ContinuousClock.now, passes = 0
    while ContinuousClock.now < end {
        let cb = queue.makeCommandBuffer()!
        let enc = cb.makeComputeCommandEncoder()!
        enc.setComputePipelineState(pso)
        enc.setBuffer(buf, offset: 0, index: 0)
        enc.dispatchThreads(MTLSize(width: n, height: 1, depth: 1), threadsPerThreadgroup: MTLSize(width: 256, height: 1, depth: 1))
        enc.endEncoding()
        cb.commit()
        cb.waitUntilCompleted()
        passes += 1
        if windowStart.duration(to: .now) >= .seconds(1) {
            let line = "\(Date().timeIntervalSince1970) \(passes)\n"
            log.write(Data(line.utf8))
            passes = 0
            windowStart = .now
        }
    }
}

let args = Array(CommandLine.arguments.dropFirst())
do {
    switch args.first {
    case "eval": try await runEval(Array(args.dropFirst()))
    case "stress": try runStress(Array(args.dropFirst()))
    default: throw BenchError.usage("ASRBench eval|stress …")
    }
} catch {
    FileHandle.standardError.write(Data("ASRBench failed: \(error)\n".utf8))
    exit(1)
}
