import CCohereASR
import CohereMetal
import FluidAudio
import Foundation
import Metal

/// One speech engine behind the same batch=1 call the harness times.
protocol BenchEngine: AnyObject {
    var label: String { get }
    func load() async throws
    func release() async
    /// `language` is "auto" or an ISO 639-1 code. Fluid Speech Pro takes no language hint.
    func transcribe(_ samples: [Float], language: String) async throws -> String
    /// Keeps the accelerator clocked up between clips. No-op where the engine has nothing comparable.
    func keepWarm() async throws
    /// Bytes the engine's Metal device reports as allocated, when the engine exposes its device.
    func gpuAllocatedBytes() -> Int?
}

// MARK: - Rasc Fluid Speech Pro (production path)

/// Mirrors `VoiceModel.transcribe`: Core ML models loaded once, a fresh `AsrManager` per call,
/// trailing-zero pad to 1 s, Rasc's pause-aligned windowing (`VoiceRecordingTranscription`,
/// copied verbatim by scripts/sync-rasc-sources.sh), then `VoiceTranscriptSanitizer`.
final class FluidEngine: BenchEngine {
    let label = "fluid-speech-pro"
    let folder: URL
    private var models: AsrModels?

    init(folder: URL) { self.folder = folder }

    func load() async throws {
        models = try await AsrModels.loadLocalOnly(from: folder, version: .fluidParakeetPro)
    }

    func release() async {
        models = nil
        malloc_zone_pressure_relief(nil, 0)
    }

    func transcribe(_ samples: [Float], language: String) async throws -> String {
        guard let models else { throw BenchError.notLoaded }
        var padded = samples
        if padded.count < 16_000 { padded.append(contentsOf: repeatElement(0, count: 16_000 - padded.count)) }
        let manager = AsrManager()
        try await manager.initialize(models: models)
        defer { Task { await manager.cleanup() } }
        let raw = try await VoiceRecordingTranscription.transcribe(padded, using: manager)
        return VoiceTranscriptSanitizer.clean(raw)
    }

    func keepWarm() async throws {}
    func gpuAllocatedBytes() -> Int? { nil }
}

// MARK: - BradleyFarquharson/cohere-metal (Swift + Metal 4)

final class CohereMetalEngine: BenchEngine {
    let label: String
    let folder: URL
    let useANEEncoder: Bool
    private var engine: Engine?

    init(folder: URL, useANEEncoder: Bool = false) {
        self.folder = folder
        self.useANEEncoder = useANEEncoder
        self.label = useANEEncoder ? "cohere-metal-ane" : "cohere-metal"
    }

    func load() async throws {
        let engine = try Engine(folder: folder, encoder: useANEEncoder ? .neuralEngine : .gpu)
        try engine.waitForNeuralEngine()
        self.engine = engine
    }

    func release() async {
        engine = nil
        malloc_zone_pressure_relief(nil, 0)
    }

    func transcribe(_ samples: [Float], language: String) async throws -> String {
        guard let engine else { throw BenchError.notLoaded }
        return try engine.transcribe(samples, mode: .clean, language: language).text
    }

    func keepWarm() async throws { try engine?.keepWarm() }
    func gpuAllocatedBytes() -> Int? { engine.map { $0.device.currentAllocatedSize } }
}

/// cohere-metal's optional 210 MB model: 3-bit GPTQ encoder (calibrated on LibriSpeech dev-clean), 4-bit decoder.
final class CohereMetalCompactEngine: BenchEngine {
    let label = "cohere-metal-compact"
    let folder: URL
    private var engine: CompactEngine?

    init(folder: URL) { self.folder = folder }

    func load() async throws { engine = try CompactEngine(folder: folder) }

    func release() async {
        engine = nil
        malloc_zone_pressure_relief(nil, 0)
    }

    func transcribe(_ samples: [Float], language: String) async throws -> String {
        guard let engine else { throw BenchError.notLoaded }
        return try engine.transcribe(samples, mode: .clean, language: language).text
    }

    func keepWarm() async throws {}
    func gpuAllocatedBytes() -> Int? { nil }
}

// MARK: - justrach/nanoattention (Zig + Metal 3, C ABI)

final class NanoAttentionEngine: BenchEngine {
    let label = "nanoattention"
    let folder: URL
    private var model: OpaquePointer?
    private let silence = [Float](repeating: 0, count: 16_000)

    init(folder: URL) { self.folder = folder }

    func load() async throws {
        guard let m = cohere_asr_open(folder.path) else {
            throw BenchError.engine(String(cString: cohere_asr_last_error()))
        }
        model = m
    }

    func release() async {
        if let model { cohere_asr_close(model) }
        model = nil
        malloc_zone_pressure_relief(nil, 0)
    }

    func transcribe(_ samples: [Float], language: String) async throws -> String {
        guard let model else { throw BenchError.notLoaded }
        return try language.withCString { lang in
            try "clean".withCString { mode in
                var options = CohereAsrOptions(language: lang, mode: mode, punctuation: 1)
                var out: UnsafeMutablePointer<CChar>?
                let status = samples.withUnsafeBufferPointer { pcm in
                    cohere_asr_transcribe(model, pcm.baseAddress, pcm.count, &options, &out)
                }
                guard status == 0, let out else { throw BenchError.engine(String(cString: cohere_asr_last_error())) }
                defer { cohere_asr_free_text(out) }
                return String(cString: out).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
    }

    /// nanoattention has no keep-warm call; emulate cohere-metal's (one second of silence).
    func keepWarm() async throws { _ = try await transcribe(silence, language: "en") }
    func gpuAllocatedBytes() -> Int? { nil }
}

enum BenchError: Error, CustomStringConvertible {
    case notLoaded
    case engine(String)
    case usage(String)
    case audio(String)

    var description: String {
        switch self {
        case .notLoaded: "engine not loaded"
        case .engine(let message): "engine: \(message)"
        case .usage(let message): "usage: \(message)"
        case .audio(let message): "audio: \(message)"
        }
    }
}
