import FluidAudio
import Foundation

/// Live partials built from Rasc's own batch windowing, so the committed text can equal batch text
/// without re-decoding the whole recording on stop.
///
/// `VoiceRecordingTranscription.windows` cuts at a quiet frame inside
/// `[latest - 50 frames, latest]`, where `latest = min(start + max - frame, count - 1 s)`.
/// Once `count >= start + max - frame + 1 s`, that cut no longer depends on how much more audio
/// arrives, so the window (and its gap-recovery retry) can be decoded and frozen while recording.
/// On stop only the remaining tail (at most ~16 s) is decoded with the identical loop.
struct RascIncremental {
    private let sampleRate = 16_000
    private let maximum = ASRConstants.maxModelSamples
    private let frame = ASRConstants.samplesPerEncoderFrame

    private(set) var samples: [Float] = []
    private(set) var start = 0
    private(set) var finalized: [String] = []

    var finalizedWindowCount: Int { finalized.count }

    /// Appends audio and freezes every window whose cut can no longer move.
    mutating func append(_ chunk: [Float], using manager: AsrManager) async throws {
        samples.append(contentsOf: chunk)
        while samples.count - start > maximum, samples.count >= start + maximum - frame + sampleRate {
            let cut = nextCut()
            let range = start..<cut
            let result = try await manager.transcribe(Array(samples[range]), source: .microphone)
            let text = try await VoiceRecordingTranscription.recoveringGap(
                in: samples, range: range, result: result, decode: VoiceRecordingTranscription.decoder(manager))
            finalized.append(text)
            start = cut
        }
    }

    /// Frozen windows plus a plain decode of the current tail (no gap recovery for previews).
    func preview(using manager: AsrManager) async throws -> String {
        let end = min(samples.count, start + maximum)
        guard end - start >= sampleRate else { return finalized.filter { !$0.isEmpty }.joined(separator: " ") }
        let tail = try await manager.transcribe(Array(samples[start..<end]), source: .microphone).text
        return (finalized + [tail]).filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// Same result as `VoiceRecordingTranscription.transcribe(samples)` (after the 1 s pad VoiceModel applies).
    mutating func finish(using manager: AsrManager) async throws -> String {
        if samples.count < sampleRate { samples.append(contentsOf: repeatElement(0, count: sampleRate - samples.count)) }
        if finalized.isEmpty, samples.count <= maximum {
            return try await manager.transcribe(samples, source: .microphone).text
        }
        var components = finalized.filter { !$0.isEmpty }
        while true {
            let range: Range<Int>
            if samples.count - start > maximum {
                range = start..<nextCut()
            } else {
                range = start..<samples.count
            }
            let result = try await manager.transcribe(Array(samples[range]), source: .microphone)
            let text = try await VoiceRecordingTranscription.recoveringGap(
                in: samples, range: range, result: result, decode: VoiceRecordingTranscription.decoder(manager))
            if !text.isEmpty { components.append(text) }
            if range.upperBound == samples.count { break }
            start = range.upperBound
        }
        return components.joined(separator: " ")
    }

    private func nextCut() -> Int {
        let latest = min(start + maximum - frame, samples.count - sampleRate) / frame * frame
        return VoiceRecordingTranscription.quietCut(in: samples, from: latest - 50 * frame, through: latest)
    }
}
