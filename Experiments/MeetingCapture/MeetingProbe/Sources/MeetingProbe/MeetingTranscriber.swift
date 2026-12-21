import Accelerate
import Darwin
import FluidAudio
import Foundation
import MeetingProbeCore

/// Serial actor owning the local Fluid Speech Pro model for the entire meeting session.
/// Loads strictly from `--model` via `AsrModels.loadLocalOnly` — never downloads.
actor MeetingTranscriber {
    struct DecodeResult: Sendable {
        let text: String
        let decodeMs: Double
        let rtf: Double
    }

    private static let sampleRate = 16_000
    private static let maximumWindowSamples = ASRConstants.maxModelSamples // 240_000 (15 s)
    private static let encoderFrameSamples = ASRConstants.samplesPerEncoderFrame // 1_280 (80 ms)

    private let modelURL: URL
    private var models: AsrModels?
    private var manager: AsrManager?

    init(modelPath: String) {
        self.modelURL = URL(fileURLWithPath: modelPath, isDirectory: true)
    }

    func load() async throws -> Double {
        let start = ContinuousClock.now
        guard FileManager.default.fileExists(atPath: modelURL.path) else {
            throw NSError(
                domain: "MeetingProbe.Model",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "Model directory not found: \(modelURL.path)"]
            )
        }
        let loaded = try await AsrModels.loadLocalOnly(from: modelURL, version: .fluidParakeetPro)
        let manager = AsrManager()
        try await manager.initialize(models: loaded)
        self.models = loaded
        self.manager = manager
        return Self.ms(start.duration(to: .now))
    }

    func transcribe(_ segment: SpeechSegment) async throws -> DecodeResult {
        guard let manager else {
            throw NSError(
                domain: "MeetingProbe.Model",
                code: 2,
                userInfo: [NSLocalizedDescriptionKey: "ASR model is not loaded."]
            )
        }

        let start = ContinuousClock.now
        var samples = segment.samples
        if samples.count < Self.sampleRate {
            samples.append(contentsOf: repeatElement(0, count: Self.sampleRate - samples.count))
        }

        let source: AudioSource = segment.track == .you ? .microphone : .system
        let rawText: String
        if samples.count <= Self.maximumWindowSamples {
            rawText = try await manager.transcribe(samples, source: source).text
        } else {
            // Contiguous single-model windows split at quiet encoder-frame boundaries,
            // matching Rasc's VoiceRecordingTranscription.windows(in:).
            var parts: [String] = []
            for range in Self.windows(in: samples) {
                let text = try await manager.transcribe(Array(samples[range]), source: source).text
                if !text.isEmpty { parts.append(text) }
            }
            rawText = parts.joined(separator: " ")
        }

        let decodeMs = Self.ms(start.duration(to: .now))
        let audioMs = max(1.0, Double(segment.samples.count) * 1_000.0 / Double(Self.sampleRate))
        let rtf = decodeMs / audioMs
        let cleaned = TranscriptSanitizer.clean(rawText)
        return DecodeResult(text: cleaned, decodeMs: decodeMs, rtf: rtf)
    }

    func release() async {
        if let manager {
            await manager.cleanup()
        }
        manager = nil
        models = nil
        Task.detached(priority: .utility) {
            malloc_zone_pressure_relief(nil, 0)
        }
    }

    private static func windows(in samples: [Float]) -> [Range<Int>] {
        var ranges: [Range<Int>] = []
        var start = 0
        while samples.count - start > maximumWindowSamples {
            let latest = min(start + maximumWindowSamples - encoderFrameSamples, samples.count - sampleRate)
                / encoderFrameSamples * encoderFrameSamples
            let earliest = max(start + sampleRate, latest - 50 * encoderFrameSamples)
            let cut = quietCut(in: samples, from: earliest, through: latest)
            ranges.append(start..<cut)
            start = cut
        }
        ranges.append(start..<samples.count)
        return ranges
    }

    private static func quietCut(in samples: [Float], from earliest: Int, through latest: Int) -> Int {
        var cut = latest
        var bestEnergy = Float.infinity
        for candidate in stride(from: latest, through: earliest, by: -encoderFrameSamples) {
            let lo = max(0, candidate - encoderFrameSamples)
            let hi = min(samples.count, candidate + encoderFrameSamples)
            let energy = sliceSumSquares(samples[lo..<hi])
            if energy < bestEnergy {
                bestEnergy = energy
                cut = candidate
            }
        }
        return cut
    }

    private static func sliceSumSquares(_ slice: ArraySlice<Float>) -> Float {
        slice.withUnsafeBufferPointer { buf in
            guard buf.baseAddress != nil, !buf.isEmpty else { return 0 }
            let value = vDSP.sumOfSquares(buf)
            return value.isFinite ? value : 0
        }
    }

    private static func ms(_ duration: Duration) -> Double {
        Double(duration.components.seconds) * 1_000.0 + Double(duration.components.attoseconds) / 1e15
    }
}
