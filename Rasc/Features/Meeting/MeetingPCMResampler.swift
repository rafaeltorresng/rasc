import Accelerate
import AVFoundation
import CoreAudio
import Foundation

enum MeetingPCMResamplerError: Error, LocalizedError {
    case invalidFormat(sampleRate: Double)
    case conversionFailed

    var errorDescription: String? {
        switch self {
        case .invalidFormat(let rate):
            String(localized: "Unsupported audio format (sample rate: \(rate.formatted()) Hz).")
        case .conversionFailed:
            String(localized: "Audio resampling to 16 kHz mono failed.")
        }
    }
}

/// Pure helper that extracts ONLY the process tap's own trailing channels from a Core Audio
/// aggregate device `AudioBufferList` and downmixes them to mono `Float`.
///
/// An aggregate device can include the output device's own input streams (e.g. a headset
/// microphone) before the tap stream. Earlier buffers must never be mixed into the Others track.
enum MeetingTapStreamExtractor {
    struct ChannelSelection: Equatable, Sendable {
        let bufferIndex: Int
        let startChannel: Int
        let channelCount: Int
    }

    /// Selects the trailing buffer/channel ranges corresponding to the tap's `tapChannelCount`.
    /// Works identically for non-interleaved (`[1, 1, 1]`), interleaved (`[2]`), mixed
    /// (`[1, 2]`), and over-wide single-buffer (`[3]` with `tapChannelCount == 2`) layouts.
    static func selectTapChannels(
        bufferChannelCounts: [Int],
        tapChannelCount: Int
    ) -> [ChannelSelection] {
        let targetChannels = max(1, tapChannelCount)
        var needed = targetChannels
        var reversed: [ChannelSelection] = []

        for index in bufferChannelCounts.indices.reversed() {
            guard needed > 0 else { break }
            let available = bufferChannelCounts[index]
            guard available > 0 else { continue }
            let take = min(available, needed)
            let startChannel = available - take
            reversed.append(
                ChannelSelection(
                    bufferIndex: index,
                    startChannel: startChannel,
                    channelCount: take
                )
            )
            needed -= take
        }

        return reversed.reversed()
    }

    /// Real-time-safe (zero-allocation) extraction and mono downmix of only the tap's trailing
    /// `tapChannelCount` channels into `destination`.
    ///
    /// Returns the number of mono frames written (0 if the buffer list lacks valid tap audio).
    static func downmixToMono(
        bufferList: UnsafeMutableAudioBufferListPointer,
        tapChannelCount: Int,
        destination: UnsafeMutableBufferPointer<Float>
    ) -> Int {
        guard !bufferList.isEmpty,
              let dstBase = destination.baseAddress,
              !destination.isEmpty else {
            return 0
        }

        let targetChannels = max(1, tapChannelCount)
        var needed = targetChannels
        var selectedChannels = 0
        var frameCount = destination.count
        var foundAnyBuffer = false

        // Pass 1: find trailing tap buffers and determine common frame count.
        for index in bufferList.indices.reversed() {
            guard needed > 0 else { break }
            let buffer = bufferList[index]
            let bufChannels = Int(buffer.mNumberChannels)
            guard bufChannels > 0 else { continue }
            guard buffer.mData != nil, buffer.mDataByteSize > 0 else { return 0 }
            let bufferFrames = (Int(buffer.mDataByteSize) / MemoryLayout<Float>.size) / bufChannels
            guard bufferFrames > 0 else { return 0 }

            let take = min(bufChannels, needed)
            selectedChannels += take
            needed -= take
            frameCount = min(frameCount, bufferFrames)
            foundAnyBuffer = true
        }

        guard foundAnyBuffer, selectedChannels > 0, frameCount > 0 else {
            return 0
        }

        // Pass 2: sum only the selected trailing channels into destination with vDSP.
        vDSP_vclr(dstBase, 1, vDSP_Length(frameCount))
        needed = targetChannels
        for index in bufferList.indices.reversed() {
            guard needed > 0 else { break }
            let buffer = bufferList[index]
            let bufChannels = Int(buffer.mNumberChannels)
            guard bufChannels > 0 else { continue }
            guard let data = buffer.mData else { return 0 }

            let take = min(bufChannels, needed)
            let startChannel = bufChannels - take
            let src = data.assumingMemoryBound(to: Float.self)
            for ch in startChannel..<(startChannel + take) {
                vDSP_vadd(
                    dstBase,
                    1,
                    src.advanced(by: ch),
                    vDSP_Stride(bufChannels),
                    dstBase,
                    1,
                    vDSP_Length(frameCount)
                )
            }
            needed -= take
        }

        if selectedChannels > 1 {
            var scale = 1.0 / Float(selectedChannels)
            vDSP_vsmul(dstBase, 1, &scale, dstBase, 1, vDSP_Length(frameCount))
        }
        return frameCount
    }
}

/// Stateful streaming resampler from any mono Float32 sample rate (8–192 kHz) to 16 kHz mono.
/// Preserves `AVAudioConverter` FIR filter state across calls so chunk boundaries stay seamless.
/// Recreate only when the input sample rate actually changes.
final class MeetingPCMResampler: @unchecked Sendable {
    static let targetSampleRate: Double = 16_000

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

    let inputRate: Double
    private let converter: AVAudioConverter?
    private let feedBox: FeedBox?
    private let outputBuffer: AVAudioPCMBuffer?

    init(inputRate: Double, maxBlockFrames: Int = 16_384) throws {
        guard inputRate.isFinite, (8_000...192_000).contains(inputRate) else {
            throw MeetingPCMResamplerError.invalidFormat(sampleRate: inputRate)
        }
        self.inputRate = inputRate
        if abs(inputRate - Self.targetSampleRate) < 1 {
            self.converter = nil
            self.feedBox = nil
            self.outputBuffer = nil
            return
        }
        guard let inputFormat = AVAudioFormat(standardFormatWithSampleRate: inputRate, channels: 1),
              let outputFormat = AVAudioFormat(standardFormatWithSampleRate: Self.targetSampleRate, channels: 1),
              let converter = AVAudioConverter(from: inputFormat, to: outputFormat) else {
            throw MeetingPCMResamplerError.invalidFormat(sampleRate: inputRate)
        }
        let clampedIn = max(1_600, maxBlockFrames)
        let outCap = AVAudioFrameCount(ceil(Double(clampedIn) * (Self.targetSampleRate / inputRate)) + 1_024)
        guard let inputBuffer = AVAudioPCMBuffer(pcmFormat: inputFormat, frameCapacity: AVAudioFrameCount(clampedIn)),
              let outputBuffer = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: outCap) else {
            throw MeetingPCMResamplerError.conversionFailed
        }
        self.converter = converter
        self.feedBox = FeedBox(inputBuffer: inputBuffer)
        self.outputBuffer = outputBuffer
    }

    func convert(_ samples: [Float]) throws -> [Float] {
        guard !samples.isEmpty else { return [] }
        if converter == nil {
            return samples.map { $0.isFinite ? $0 : 0 }
        }
        var out: [Float] = []
        out.reserveCapacity(Int(ceil(Double(samples.count) * (Self.targetSampleRate / inputRate))) + 64)
        try samples.withUnsafeBufferPointer { source in
            try append(source, into: &out)
        }
        return out
    }

    func append(_ frames: UnsafeBufferPointer<Float>, into destination: inout [Float]) throws {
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
                    let count = min(
                        max(1, Int(requestedPackets)),
                        min(Int(feedBox.inputBuffer.frameCapacity), remaining)
                    )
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
                guard result != .error else { throw MeetingPCMResamplerError.conversionFailed }
                drain(outputBuffer, into: &destination)
                if result == .inputRanDry || result == .endOfStream {
                    exhaustedChunk = true
                }
            }
            if exhaustedChunk { break }
        }
    }

    func finish() throws -> [Float] {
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
                guard result != .error else { throw MeetingPCMResamplerError.conversionFailed }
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
