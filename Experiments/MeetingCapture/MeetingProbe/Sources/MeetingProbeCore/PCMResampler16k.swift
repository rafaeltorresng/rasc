import AVFoundation
import Foundation

public enum PCMResamplerError: Error, LocalizedError {
    case invalidFormat(sampleRate: Double)
    case conversionFailed

    public var errorDescription: String? {
        switch self {
        case .invalidFormat(let rate):
            "Unsupported audio format (sample rate: \(rate) Hz)."
        case .conversionFailed:
            "Audio resampling to 16 kHz mono failed."
        }
    }
}

/// Stateful streaming resampler from any mono Float32 sample rate (8–192 kHz) to 16 kHz mono.
/// Preserves AVAudioConverter FIR filter state across calls so chunk boundaries remain seamless.
public final class PCMResampler16k: @unchecked Sendable {
    private final class FeedBox: @unchecked Sendable {
        var baseAddress: UnsafePointer<Float>?
        var count = 0
        var offset = 0
        let inputBuffer: AVAudioPCMBuffer

        init(inputBuffer: AVAudioPCMBuffer) {
            self.inputBuffer = inputBuffer
        }

        func reset(baseAddress: UnsafePointer<Float>?, count: Int) {
            self.baseAddress = baseAddress
            self.count = count
            self.offset = 0
        }
    }

    public let inputRate: Double
    private let converter: AVAudioConverter?
    private let feedBox: FeedBox?
    private let outputBuffer: AVAudioPCMBuffer?

    public init(inputRate: Double, maxBlockFrames: Int = 16_384) throws {
        guard inputRate.isFinite, (8_000...192_000).contains(inputRate) else {
            throw PCMResamplerError.invalidFormat(sampleRate: inputRate)
        }
        self.inputRate = inputRate
        if abs(inputRate - 16_000) < 1 {
            self.converter = nil
            self.feedBox = nil
            self.outputBuffer = nil
            return
        }
        guard let inputFormat = AVAudioFormat(standardFormatWithSampleRate: inputRate, channels: 1),
              let outputFormat = AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1),
              let converter = AVAudioConverter(from: inputFormat, to: outputFormat) else {
            throw PCMResamplerError.invalidFormat(sampleRate: inputRate)
        }
        let clampedIn = max(1_600, maxBlockFrames)
        let outCap = AVAudioFrameCount(ceil(Double(clampedIn) * (16_000.0 / inputRate)) + 1_024)
        guard let inputBuffer = AVAudioPCMBuffer(pcmFormat: inputFormat, frameCapacity: AVAudioFrameCount(clampedIn)),
              let outputBuffer = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: outCap) else {
            throw PCMResamplerError.conversionFailed
        }
        self.converter = converter
        self.feedBox = FeedBox(inputBuffer: inputBuffer)
        self.outputBuffer = outputBuffer
    }

    public func convert(_ samples: [Float]) throws -> [Float] {
        guard !samples.isEmpty else { return [] }
        if converter == nil {
            return samples.map { $0.isFinite ? $0 : 0 }
        }
        var out: [Float] = []
        out.reserveCapacity(Int(ceil(Double(samples.count) * (16_000.0 / inputRate))) + 64)
        try samples.withUnsafeBufferPointer { source in
            try append(source, into: &out)
        }
        return out
    }

    public func append(_ frames: UnsafeBufferPointer<Float>, into destination: inout [Float]) throws {
        guard !frames.isEmpty else { return }
        guard let converter, let feedBox, let outputBuffer else {
            for sample in frames {
                destination.append(sample.isFinite ? sample : 0)
            }
            return
        }
        feedBox.reset(baseAddress: frames.baseAddress, count: frames.count)
        while feedBox.offset < feedBox.count {
            var exhaustedChunk = false
            try autoreleasepool {
                outputBuffer.frameLength = 0
                var error: NSError?
                let result = converter.convert(to: outputBuffer, error: &error) { requestedPackets, status in
                    let remaining = feedBox.count - feedBox.offset
                    guard remaining > 0 else {
                        status.pointee = .noDataNow
                        return nil
                    }
                    let count = min(max(1, Int(requestedPackets)), min(Int(feedBox.inputBuffer.frameCapacity), remaining))
                    feedBox.inputBuffer.frameLength = AVAudioFrameCount(count)
                    if let address = feedBox.baseAddress {
                        feedBox.inputBuffer.floatChannelData?[0].update(
                            from: address.advanced(by: feedBox.offset),
                            count: count
                        )
                    }
                    feedBox.offset += count
                    status.pointee = .haveData
                    return feedBox.inputBuffer
                }
                guard result != .error else { throw PCMResamplerError.conversionFailed }
                drain(outputBuffer, into: &destination)
                if result == .inputRanDry || result == .endOfStream {
                    exhaustedChunk = true
                }
            }
            if exhaustedChunk { break }
        }
    }

    public func finish() throws -> [Float] {
        guard let converter, let outputBuffer else { return [] }
        var destination: [Float] = []
        while true {
            var done = false
            try autoreleasepool {
                outputBuffer.frameLength = 0
                var error: NSError?
                let result = converter.convert(to: outputBuffer, error: &error) { _, status in
                    status.pointee = .endOfStream
                    return nil
                }
                guard result != .error else { throw PCMResamplerError.conversionFailed }
                drain(outputBuffer, into: &destination)
                if result == .endOfStream || outputBuffer.frameLength == 0 {
                    done = true
                }
            }
            if done { break }
        }
        return destination
    }

    private func drain(_ buffer: AVAudioPCMBuffer, into destination: inout [Float]) {
        guard let values = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return }
        let count = Int(buffer.frameLength)
        for index in 0..<count {
            let sample = values[index]
            destination.append(sample.isFinite ? sample : 0)
        }
    }
}
