@preconcurrency import AVFoundation
import CoreML
import Darwin
import Foundation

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

struct EvalRow: Encodable {
    let id: String
    let language: String?
    let category: String?
    let reference: String?
    let spoken_text: String?
    let intended_text: String?
    let transcript: String
    let audioSeconds: Double
    let inputSampleRate: Double
    let coldFirstClip: Bool
    let promptLanguage: String
    let transcriptMode: String
    let encoderMs: Double
    let decoderMs: Double
    let transcribeTotalMs: Double
    let realTimeFactor: Double?
    let tokenCount: Int
    let cappedWindows: Int
    let physFootprintMiB: Double
    let error: String?
}

struct RunMeta: Encodable {
    let modelsDir: String
    let manifest: String
    let langMode: String
    let transcriptMode: String
    let computeUnits: String
    let clips: Int
    let coldLoadMs: Double
    let warmCheckMs: Double
    let footprintAfterLoadMiB: Double
    let footprintPeakAfterRunMiB: Double
    let footprintPostReleaseMiB: Double?
    let postIdleReloadMs: Double?
    let postIdleFirstInferMs: Double?
}

enum BenchErr: Error, CustomStringConvertible {
    case usage(String)
    case audio(String)

    var description: String {
        switch self {
        case .usage(let msg): return "Usage error: \(msg)"
        case .audio(let msg): return "Audio error: \(msg)"
        }
    }
}

func arg(_ name: String, in args: [String]) -> String? {
    guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
    return args[i + 1]
}

func hasFlag(_ name: String, in args: [String]) -> Bool {
    args.contains(name)
}

func ms(_ duration: Duration) -> Double {
    Double(duration.components.seconds) * 1000.0 + Double(duration.components.attoseconds) / 1e15
}

func physFootprintMiB() -> Double {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
    let kr = withUnsafeMutablePointer(to: &info) { ptr in
        ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
            task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), intPtr, &count)
        }
    }
    guard kr == KERN_SUCCESS else { return -1 }
    return Double(info.phys_footprint) / (1024.0 * 1024.0)
}

func parseComputeUnits(_ raw: String) throws -> MLComputeUnits {
    switch raw.lowercased() {
    case "ane", "cpu_and_ane", "cpuandane": return .cpuAndNeuralEngine
    case "gpu", "cpu_and_gpu", "cpuandgpu": return .cpuAndGPU
    case "cpu", "cpuonly": return .cpuOnly
    case "all": return .all
    default: throw BenchErr.usage("Unknown compute units: \(raw)")
    }
}

func parseLanguage(_ raw: String?) -> CohereAsrConfig.Language? {
    guard let raw = raw?.lowercased() else { return nil }
    if raw.hasPrefix("en") { return .english }
    if raw.hasPrefix("pt") { return .portuguese }
    if raw.hasPrefix("es") { return .spanish }
    if raw.hasPrefix("fr") { return .french }
    if raw.hasPrefix("de") { return .german }
    if raw.hasPrefix("it") { return .italian }
    if raw.hasPrefix("nl") { return .dutch }
    if raw.hasPrefix("pl") { return .polish }
    if raw.hasPrefix("el") { return .greek }
    if raw.hasPrefix("ar") { return .arabic }
    if raw.hasPrefix("ja") { return .japanese }
    if raw.hasPrefix("zh") { return .chinese }
    if raw.hasPrefix("vi") { return .vietnamese }
    if raw.hasPrefix("ko") { return .korean }
    return nil
}

func rmsPower(_ samples: [Float]) -> Double {
    guard !samples.isEmpty else { return 0 }
    var sum: Double = 0
    for s in samples { sum += Double(s) * Double(s) }
    return sum / Double(samples.count)
}

func loadAudio16kMono(at url: URL) throws -> (samples: [Float], inputRate: Double) {
    let file = try AVAudioFile(forReading: url)
    let format = file.processingFormat
    let frameCount = AVAudioFrameCount(file.length)
    guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount) else {
        throw BenchErr.audio("Failed buffer allocation for \(url.path)")
    }
    try file.read(into: buffer)
    let count = Int(buffer.frameLength)
    let chCount = Int(format.channelCount)
    guard count > 0, chCount > 0, let ptrs = buffer.floatChannelData else {
        throw BenchErr.audio("Empty audio buffer for \(url.path)")
    }
    var channels: [[Float]] = []
    channels.reserveCapacity(chCount)
    for ch in 0..<chCount {
        channels.append(Array(UnsafeBufferPointer(start: ptrs[ch], count: count)))
    }
    let selected: [Float]
    if channels.count == 1 {
        selected = channels[0]
    } else {
        // Select most active channel (matches Rasc's MicBuffer behavior on stereo feeds).
        selected = channels.max(by: { rmsPower($0) < rmsPower($1) }) ?? channels[0]
    }

    let rate = format.sampleRate
    if abs(rate - 16000.0) < 0.5 {
        return (selected, rate)
    }

    guard let inFmt = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1),
          let outFmt = AVAudioFormat(standardFormatWithSampleRate: 16000.0, channels: 1),
          let converter = AVAudioConverter(from: inFmt, to: outFmt)
    else {
        throw BenchErr.audio("Failed AVAudioConverter setup for rate \(rate)")
    }

    let blockFrames = max(1600, Int(rate * 15.0))
    let outCapacity = AVAudioFrameCount(ceil(Double(blockFrames) * (16000.0 / rate)) + 2048)
    guard let inBuf = AVAudioPCMBuffer(pcmFormat: inFmt, frameCapacity: AVAudioFrameCount(blockFrames)),
          let outBuf = AVAudioPCMBuffer(pcmFormat: outFmt, frameCapacity: outCapacity)
    else {
        throw BenchErr.audio("Failed converter buffer setup")
    }

    var out: [Float] = []
    out.reserveCapacity(Int(ceil(Double(selected.count) * (16000.0 / rate))) + 256)
    var offset = 0
    while offset < selected.count {
        let len = min(blockFrames, selected.count - offset)
        inBuf.frameLength = AVAudioFrameCount(len)
        selected.withUnsafeBufferPointer { src in
            if let base = src.baseAddress {
                inBuf.floatChannelData?[0].update(from: base.advanced(by: offset), count: len)
            }
        }
        offset += len
        converter.reset()
        final class OneShotBox: @unchecked Sendable {
            var fed = false
            let buf: AVAudioPCMBuffer
            init(_ buf: AVAudioPCMBuffer) { self.buf = buf }
        }
        let box = OneShotBox(inBuf)
        var err: NSError?
        let status = converter.convert(to: outBuf, error: &err) { _, outStatus in
            if box.fed {
                outStatus.pointee = .endOfStream
                return nil
            }
            box.fed = true
            outStatus.pointee = .haveData
            return box.buf
        }
        guard status != .error, let outPtr = outBuf.floatChannelData?[0] else {
            throw BenchErr.audio("Conversion failed: \(err?.localizedDescription ?? "unknown")")
        }
        out.append(contentsOf: UnsafeBufferPointer(start: outPtr, count: Int(outBuf.frameLength)))
    }
    return (out, rate)
}

func findPauseCut(in samples: [Float], from start: Int, maxChunkSamples: Int, searchSamples: Int) -> Int {
    let endLimit = min(samples.count, start + maxChunkSamples)
    if endLimit == samples.count { return samples.count }
    let searchStart = max(start + maxChunkSamples / 2, endLimit - searchSamples)
    let win = 1_600  // 100ms
    var bestPos = endLimit
    var bestEnergy = Double.infinity
    var pos = searchStart
    while pos + win <= endLimit {
        var e = 0.0
        for i in pos..<(pos + win) {
            let s = Double(samples[i])
            e += s * s
        }
        if e < bestEnergy {
            bestEnergy = e
            bestPos = pos + win / 2
        }
        pos += win / 2
    }
    return bestPos
}

func pauseChunkWindows(in samples: [Float], maxChunkSamples: Int = 20 * 16_000, searchSamples: Int = 8 * 16_000) -> [Range<Int>] {
    if samples.count <= maxChunkSamples { return [0..<samples.count] }
    var ranges: [Range<Int>] = []
    var start = 0
    while start < samples.count {
        let cut = findPauseCut(in: samples, from: start, maxChunkSamples: maxChunkSamples, searchSamples: searchSamples)
        ranges.append(start..<cut)
        start = cut
    }
    return ranges
}

@main
enum CohereNanoBenchMain {
    static func main() async {
        let args = Array(ProcessInfo.processInfo.arguments.dropFirst())
        do {
            try await run(args: args)
        } catch {
            fputs("CohereNanoBench failed: \(error)\n", stderr)
            exit(1)
        }
    }

    static func run(args: [String]) async throws {
        guard let modelsDirPath = arg("--models-dir", in: args),
              let manifestPath = arg("--manifest", in: args),
              let outPath = arg("--out", in: args)
        else {
            throw BenchErr.usage("--models-dir, --manifest, and --out are required")
        }
        let langMode = arg("--lang-mode", in: args) ?? "auto"  // auto | fixed | en | pt
        let modeRaw = arg("--transcript-mode", in: args) ?? "clean"  // clean | verbatim
        let transcriptMode: CohereAsrConfig.TranscriptMode = (modeRaw == "verbatim") ? .verbatim : .clean
        let computeUnits = try parseComputeUnits(arg("--compute", in: args) ?? "ane")
        let limit = Int(arg("--limit", in: args) ?? "0") ?? 0
        let idleProbe = hasFlag("--idle-probe", in: args)
        let pauseChunks = hasFlag("--pause-chunks", in: args)

        let modelsDir = URL(fileURLWithPath: modelsDirPath)
        let manifestURL = URL(fileURLWithPath: manifestPath)
        let corpusRoot = manifestURL.deletingLastPathComponent()
        var entries = try JSONDecoder().decode([CorpusEntry].self, from: Data(contentsOf: manifestURL))
        if limit > 0 { entries = Array(entries.prefix(limit)) }

        let outURL = URL(fileURLWithPath: outPath)
        try FileManager.default.createDirectory(at: outURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: outURL.path, contents: nil)
        let handle = try FileHandle(forWritingTo: outURL)
        defer { try? handle.close() }

        let tColdLoad = ContinuousClock.now
        var loaded: CoherePipeline.LoadedModels? = try await CoherePipeline.loadModels(
            encoderDir: modelsDir,
            decoderDir: modelsDir,
            vocabDir: modelsDir,
            model: .transcribe2Nano,
            decoderVariant: .v3,
            computeUnits: computeUnits
        )
        let coldLoadMs = ms(tColdLoad.duration(to: .now))
        let footprintAfterLoad = physFootprintMiB()

        let tWarmCheck = ContinuousClock.now
        _ = loaded?.cacheLength
        let warmCheckMs = ms(tWarmCheck.duration(to: .now))

        let pipeline = CoherePipeline()
        let encoder = JSONEncoder()
        var peakFootprint = footprintAfterLoad

        var firstAudio: [Float]? = nil
        var firstLang: CohereAsrConfig.Language? = nil

        for (idx, entry) in entries.enumerated() {
            let rel = entry.audio ?? "\(entry.id).wav"
            let url = corpusRoot.appending(path: rel)
            let targetLang: CohereAsrConfig.Language?
            switch langMode {
            case "auto":
                targetLang = nil
            case "fixed":
                targetLang = parseLanguage(entry.language ?? entry.locale)
            default:
                targetLang = parseLanguage(langMode)
            }
            let promptLabel = targetLang?.rawValue ?? "auto"

            do {
                let (rawSamples, inputRate) = try loadAudio16kMono(at: url)
                // Guard very tiny clips (< 400 samples = 25ms) so mel extraction has >= 1 frame.
                let samples = rawSamples.count < 480 ? rawSamples + Array(repeating: Float(0), count: 480 - rawSamples.count) : rawSamples
                if idx == 0 {
                    firstAudio = samples
                    firstLang = targetLang
                }
                guard let currentModels = loaded else {
                    throw BenchErr.usage("Models unexpectedly released")
                }

                let tTotal = ContinuousClock.now
                let textOut: String
                let encMsOut: Double
                let decMsOut: Double
                let tokCountOut: Int
                let cappedOut: Int
                if pauseChunks && samples.count > 20 * 16_000 {
                    var parts: [String] = []
                    var encSum = 0.0
                    var decSum = 0.0
                    var tokSum = 0
                    var capSum = 0
                    for r in pauseChunkWindows(in: samples) {
                        let chunkRes = try await pipeline.transcribe(
                            audio: Array(samples[r]),
                            models: currentModels,
                            language: targetLang,
                            transcriptMode: transcriptMode
                        )
                        let trimmed = chunkRes.text.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !trimmed.isEmpty { parts.append(trimmed) }
                        encSum += chunkRes.encoderSeconds * 1000.0
                        decSum += chunkRes.decoderSeconds * 1000.0
                        tokSum += chunkRes.tokenIds.count
                        capSum += chunkRes.cappedWindows
                    }
                    textOut = parts.joined(separator: " ")
                    encMsOut = encSum
                    decMsOut = decSum
                    tokCountOut = tokSum
                    cappedOut = capSum
                } else {
                    let res = try await pipeline.transcribeLong(
                        audio: samples,
                        models: currentModels,
                        language: targetLang,
                        transcriptMode: transcriptMode
                    )
                    textOut = res.text
                    encMsOut = res.encoderSeconds * 1000.0
                    decMsOut = res.decoderSeconds * 1000.0
                    tokCountOut = res.tokenIds.count
                    cappedOut = res.cappedWindows
                }
                let totalMs = ms(tTotal.duration(to: .now))
                let audioSec = Double(rawSamples.count) / 16000.0
                let rtf = audioSec > 0 ? (totalMs / 1000.0) / audioSec : nil
                let fp = physFootprintMiB()
                if fp > peakFootprint { peakFootprint = fp }

                let row = EvalRow(
                    id: entry.id,
                    language: entry.language ?? entry.locale,
                    category: entry.category ?? entry.scenario,
                    reference: entry.reference,
                    spoken_text: entry.spoken_text,
                    intended_text: entry.intended_text,
                    transcript: textOut,
                    audioSeconds: audioSec,
                    inputSampleRate: inputRate,
                    coldFirstClip: idx == 0,
                    promptLanguage: promptLabel,
                    transcriptMode: modeRaw,
                    encoderMs: encMsOut,
                    decoderMs: decMsOut,
                    transcribeTotalMs: totalMs,
                    realTimeFactor: rtf,
                    tokenCount: tokCountOut,
                    cappedWindows: cappedOut,
                    physFootprintMiB: fp,
                    error: nil
                )
                let data = try encoder.encode(row)
                try handle.write(contentsOf: data)
                try handle.write(contentsOf: Data([0x0A]))
            } catch {
                let row = EvalRow(
                    id: entry.id,
                    language: entry.language ?? entry.locale,
                    category: entry.category ?? entry.scenario,
                    reference: entry.reference,
                    spoken_text: entry.spoken_text,
                    intended_text: entry.intended_text,
                    transcript: "",
                    audioSeconds: entry.durationSeconds ?? 0,
                    inputSampleRate: 0,
                    coldFirstClip: idx == 0,
                    promptLanguage: promptLabel,
                    transcriptMode: modeRaw,
                    encoderMs: 0,
                    decoderMs: 0,
                    transcribeTotalMs: 0,
                    realTimeFactor: nil,
                    tokenCount: 0,
                    cappedWindows: 0,
                    physFootprintMiB: physFootprintMiB(),
                    error: String(describing: error)
                )
                let data = try encoder.encode(row)
                try handle.write(contentsOf: data)
                try handle.write(contentsOf: Data([0x0A]))
            }

            if (idx + 1) % 25 == 0 {
                print("CohereNanoBench: \(idx + 1)/\(entries.count)")
            }
        }

        var postReleaseMiB: Double? = nil
        var postIdleReloadMs: Double? = nil
        var postIdleFirstInferMs: Double? = nil
        if idleProbe {
            loaded = nil
            malloc_zone_pressure_relief(nil, 0)
            try await Task.sleep(for: .milliseconds(300))
            postReleaseMiB = physFootprintMiB()

            let tReload = ContinuousClock.now
            let reloaded = try await CoherePipeline.loadModels(
                encoderDir: modelsDir,
                decoderDir: modelsDir,
                vocabDir: modelsDir,
                model: .transcribe2Nano,
                decoderVariant: .v3,
                computeUnits: computeUnits
            )
            postIdleReloadMs = ms(tReload.duration(to: .now))

            if let clip = firstAudio {
                let tInfer = ContinuousClock.now
                _ = try await pipeline.transcribeLong(
                    audio: clip,
                    models: reloaded,
                    language: firstLang,
                    transcriptMode: transcriptMode
                )
                postIdleFirstInferMs = ms(tInfer.duration(to: .now))
            }
        }

        let meta = RunMeta(
            modelsDir: modelsDir.path,
            manifest: manifestURL.path,
            langMode: langMode,
            transcriptMode: modeRaw,
            computeUnits: CoherePipeline.describe(computeUnits),
            clips: entries.count,
            coldLoadMs: coldLoadMs,
            warmCheckMs: warmCheckMs,
            footprintAfterLoadMiB: footprintAfterLoad,
            footprintPeakAfterRunMiB: peakFootprint,
            footprintPostReleaseMiB: postReleaseMiB,
            postIdleReloadMs: postIdleReloadMs,
            postIdleFirstInferMs: postIdleFirstInferMs
        )
        let metaEncoder = JSONEncoder()
        metaEncoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let metaURL = outURL.deletingPathExtension().appendingPathExtension("meta.json")
        try metaEncoder.encode(meta).write(to: metaURL)
        print("Finished \(entries.count) clips -> \(outURL.path)")
    }
}
