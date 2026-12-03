import AVFoundation
import Accelerate
import Foundation

enum VoiceAudioIssue: LocalizedError {
    case noInput, noFrames, conversion
    var errorDescription: String? {
        switch self {
        case .noInput: "Rasc couldn’t open a microphone. Check the input in System Settings."
        case .noFrames: "Rasc didn’t receive any microphone audio."
        case .conversion: "Rasc couldn’t prepare this recording for transcription."
        }
    }
}

struct VoiceAudio: Sendable {
    let samples: [Float]
    let rate: Double
    let peak: Float
    let activitySeconds: Double
    var seconds: Double { Double(samples.count) / rate }

    // Conversion runs outside the real-time audio callback, streaming fixed-size blocks so
    // long captures (e.g. 300 s at 48 kHz) keep a bounded buffer footprint and preserve FIR filter state.
    func mono16k() throws -> [Float] {
        guard !samples.isEmpty else { throw VoiceAudioIssue.noFrames }
        guard rate.isFinite, (8000...192000).contains(rate) else { throw VoiceAudioIssue.conversion }
        if rate == 16000 { return Self.finite(samples) }
        guard let inputFormat = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1),
              let outputFormat = AVAudioFormat(standardFormatWithSampleRate: 16000, channels: 1),
              let converter = AVAudioConverter(from: inputFormat, to: outputFormat) else {
            throw VoiceAudioIssue.conversion
        }

        let inputChunkFrames = min(samples.count, max(1600, Int(rate * 15.0)))
        let outputChunkCapacity = AVAudioFrameCount(ceil(Double(inputChunkFrames) * (16000.0 / rate)) + 1024)
        guard let input = AVAudioPCMBuffer(pcmFormat: inputFormat, frameCapacity: AVAudioFrameCount(inputChunkFrames)),
              let output = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: outputChunkCapacity) else {
            throw VoiceAudioIssue.conversion
        }

        let feeder = Feeder(samples: samples, inputBuffer: input)
        var converted: [Float] = []
        converted.reserveCapacity(Int(ceil(seconds * 16000)) + 256)

        while !feeder.done {
            var shouldStop = false
            try autoreleasepool {
                output.frameLength = 0
                var error: NSError?
                let result = converter.convert(to: output, error: &error) { requestedPackets, status in
                    feeder.supply(requestedPackets: requestedPackets, status: status)
                }
                guard result != .error else { throw VoiceAudioIssue.conversion }
                if let values = output.floatChannelData?[0], output.frameLength > 0 {
                    let count = Int(output.frameLength)
                    for index in 0..<count {
                        let sample = values[index]
                        converted.append(sample.isFinite ? sample : 0)
                    }
                }
                if result == .endOfStream || (result == .inputRanDry && feeder.offset >= samples.count) {
                    shouldStop = true
                }
            }
            if shouldStop { break }
        }

        guard !converted.isEmpty else { throw VoiceAudioIssue.conversion }
        return converted
    }

    private static func finite(_ frames: [Float]) -> [Float] {
        if frames.allSatisfy(\.isFinite) { return frames }
        return frames.map { $0.isFinite ? $0 : 0 }
    }

    private final class Feeder: @unchecked Sendable {
        let samples: [Float]
        let inputBuffer: AVAudioPCMBuffer
        var offset = 0
        var done: Bool { false }

        init(samples: [Float], inputBuffer: AVAudioPCMBuffer) {
            self.samples = samples
            self.inputBuffer = inputBuffer
        }

        func supply(requestedPackets: AVAudioPacketCount, status: UnsafeMutablePointer<AVAudioConverterInputStatus>) -> AVAudioBuffer? {
            let remaining = samples.count - offset
            guard remaining > 0 else {
                status.pointee = .endOfStream
                return nil
            }
            let maxCapacity = Int(inputBuffer.frameCapacity)
            let count = min(max(1, Int(requestedPackets)), min(maxCapacity, remaining))
            inputBuffer.frameLength = AVAudioFrameCount(count)
            samples.withUnsafeBufferPointer { source in
                if let address = source.baseAddress {
                    inputBuffer.floatChannelData?[0].update(from: address.advanced(by: offset), count: count)
                }
            }
            offset += count
            status.pointee = .haveData
            return inputBuffer
        }
    }
}

final class MicBuffer: @unchecked Sendable {
    // Verified through 300 s across gain-stress, multilingual, and 48 kHz mono/stereo captures.
    static let defaultMaxDurationSeconds: Double = 300

    struct Status {
        let count: Int
        let rms: Float
        let first: ContinuousClock.Instant?
        let last: ContinuousClock.Instant?
        let full: Bool
        let elapsedSeconds: Double
        let remainingSeconds: Double
    }

    private(set) var rate: Double
    let maxDurationSeconds: Double
    private var limit: Int
    private var chunkCapacity: Int
    private let lock = NSLock()
    private var chunks: [[Float]] = []
    private var frameCount = 0
    private var level: Float = 0
    private var peak: Float = 0
    private var activeFrames = 0
    private var windowFrames = 0
    private var windowEnergy: Float = 0
    private var sealed = false
    private var first: ContinuousClock.Instant?
    private var last: ContinuousClock.Instant?

    init(rate: Double, maxDurationSeconds: Double = defaultMaxDurationSeconds) {
        self.rate = rate
        self.maxDurationSeconds = maxDurationSeconds
        limit = max(1, Int(rate * maxDurationSeconds))
        chunkCapacity = max(1, min(limit, Int(rate * 5)))
    }

    func append(_ block: AVAudioPCMBuffer) {
        let frameLength = Int(block.frameLength)
        guard frameLength > 0, let channelData = block.floatChannelData else { return }
        let channelCount = Int(block.format.channelCount)
        guard channelCount > 0 else { return }

        if channelCount == 1 {
            append(UnsafeBufferPointer(start: channelData[0], count: frameLength))
            return
        }

        var selectedChannel = 0
        var bestMagnitude: Float = 0
        for channelIndex in 0..<channelCount {
            let channelBuffer = UnsafeBufferPointer(start: channelData[channelIndex], count: frameLength)
            let channelPeak = vDSP.maximumMagnitude(channelBuffer)
            if channelPeak.isFinite, channelPeak > bestMagnitude {
                bestMagnitude = channelPeak
                selectedChannel = channelIndex
            }
        }
        append(UnsafeBufferPointer(start: channelData[selectedChannel], count: frameLength))
    }

    func append(_ frames: UnsafeBufferPointer<Float>) {
        let timestamp = ContinuousClock.now
        lock.withLock {
            guard !sealed else { return }
            let count = min(frames.count, limit - frameCount)
            guard count > 0, let base = frames.baseAddress else { return }
            if first == nil { first = timestamp }
            last = timestamp
            frameCount += count
            var appended = 0
            while appended < count {
                if chunks.isEmpty || chunks[chunks.count - 1].count >= chunkCapacity {
                    var nextChunk: [Float] = []
                    nextChunk.reserveCapacity(chunkCapacity)
                    chunks.append(nextChunk)
                }
                let lastIndex = chunks.count - 1
                let room = chunkCapacity - chunks[lastIndex].count
                let sliceLength = min(room, count - appended)
                let slice = UnsafeBufferPointer(start: base.advanced(by: appended), count: sliceLength)
                chunks[lastIndex].append(contentsOf: slice)
                appended += sliceLength
            }
            let values = UnsafeBufferPointer(start: base, count: count)
            let rms = vDSP.rootMeanSquare(values)
            let blockPeak = vDSP.maximumMagnitude(values)
            level = rms.isFinite ? rms : 0
            if blockPeak.isFinite { peak = max(peak, blockPeak) }
            // Keep fixed 10 ms windows across callback boundaries. Small tap
            // blocks must not change how many windows a transient can count.
            let step = max(1, Int(rate / 100))
            var offset = 0
            while offset < count {
                let length = min(step - windowFrames, count - offset)
                let window = UnsafeBufferPointer(start: base.advanced(by: offset), count: length)
                let energy = vDSP.sumOfSquares(window)
                if energy.isFinite { windowEnergy += energy }
                windowFrames += length
                if windowFrames == step {
                    if windowEnergy > Float(step) * 0.000004 { activeFrames += step }
                    windowFrames = 0
                    windowEnergy = 0
                }
                offset += length
            }
        }
    }

    func status() -> Status {
        lock.withLock {
            let elapsed = Double(frameCount) / rate
            let remaining = max(0, Double(limit - frameCount) / rate)
            return Status(
                count: frameCount,
                rms: level,
                first: first,
                last: last,
                full: frameCount == limit,
                elapsedSeconds: elapsed,
                remainingSeconds: remaining
            )
        }
    }

    func audio() -> VoiceAudio {
        lock.withLock {
            sealed = true
            let remainder = windowEnergy > Float(windowFrames) * 0.000004 ? windowFrames : 0
            let finalSamples: [Float]
            if chunks.isEmpty {
                finalSamples = []
            } else if chunks.count == 1 {
                let only = chunks[0]
                if only.count < only.capacity / 2 {
                    finalSamples = only.withUnsafeBufferPointer { Array($0) }
                } else {
                    finalSamples = only
                }
            } else {
                var flattened: [Float] = []
                flattened.reserveCapacity(frameCount)
                for chunk in chunks {
                    flattened.append(contentsOf: chunk)
                }
                finalSamples = flattened
            }
            chunks = []
            return VoiceAudio(samples: finalSamples, rate: rate, peak: peak,
                              activitySeconds: Double(activeFrames + remainder) / rate)
        }
    }

    var hasReceivedFrames: Bool {
        lock.withLock { first != nil }
    }

    @discardableResult
    func resetRateIfEmpty(_ newRate: Double) -> Bool {
        guard (8000...192000).contains(newRate) else { return false }
        return lock.withLock {
            guard !sealed, frameCount == 0, chunks.isEmpty else { return false }
            rate = newRate
            limit = max(1, Int(newRate * maxDurationSeconds))
            chunkCapacity = max(1, min(limit, Int(newRate * 5)))
            return true
        }
    }
}

actor VoiceMicrophone {
    private static let startupBackoffMs: [Int] = [0, 140, 220, 300, 380]
    private static let maxHandshakeReconfigures = 4

    private var engine: AVAudioEngine?
    private var input: AVAudioInputNode?
    private var changes: (any NSObjectProtocol)?
    private var owner: UUID?
    private var activeBuffer: MicBuffer?
    private var activeRouteChange: (@Sendable () -> Void)?
    private var handshakeReconfigureCount = 0

    func start(id: UUID, onRouteChange: @escaping @Sendable () -> Void) async throws -> MicBuffer {
        try Task.checkCancellation()
        guard owner == nil else { throw VoiceAudioIssue.noInput }

        owner = id
        activeRouteChange = onRouteChange
        handshakeReconfigureCount = 0

        let buffer = MicBuffer(rate: 16_000)
        activeBuffer = buffer

        for delayMs in Self.startupBackoffMs {
            if delayMs > 0 {
                try await Task.sleep(for: .milliseconds(delayMs))
            }
            try Task.checkCancellation()
            guard owner == id else { throw VoiceAudioIssue.noInput }

            if tryStartEngine(id: id, buffer: buffer, onRouteChange: onRouteChange) {
                return buffer
            }
        }

        stop(id: id)
        throw VoiceAudioIssue.noInput
    }

    func stop(id: UUID) {
        guard owner == id else { return }
        tearDownEngine()
        activeBuffer = nil
        activeRouteChange = nil
        handshakeReconfigureCount = 0
        owner = nil
    }

    private func tryStartEngine(
        id: UUID,
        buffer: MicBuffer,
        onRouteChange: @escaping @Sendable () -> Void
    ) -> Bool {
        tearDownEngine()

        let engine = AVAudioEngine()
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard isSupportedInputFormat(format) else {
            return false
        }

        // If frames arrived right before a retry/reconfigure, keep the established rate.
        if buffer.hasReceivedFrames {
            guard abs(buffer.rate - format.sampleRate) < 1 else { return false }
        } else {
            _ = buffer.resetRateIfEmpty(format.sampleRate)
        }

        self.engine = engine
        self.input = input
        changes = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange,
            object: engine,
            queue: nil
        ) { [weak self] _ in
            Task { await self?.handleConfigurationChange(for: id) }
        }

        input.installTap(onBus: 0, bufferSize: 512, format: format) { block, _ in
            buffer.append(block)
        }

        do {
            engine.prepare()
            try engine.start()
            return true
        } catch {
            tearDownEngine()
            return false
        }
    }

    private func handleConfigurationChange(for id: UUID) async {
        guard owner == id, let onRouteChange = activeRouteChange else { return }

        // Bluetooth headsets (e.g. AirPods switching A2DP -> HFP/SCO) commonly fire
        // configuration-change notifications before delivering any valid input frames.
        // Rebuild the audio graph cleanly during handshake instead of failing immediately.
        guard let buffer = activeBuffer,
              !buffer.hasReceivedFrames,
              handshakeReconfigureCount < Self.maxHandshakeReconfigures
        else {
            onRouteChange()
            return
        }

        handshakeReconfigureCount += 1
        for delayMs in [120, 220, 320] {
            try? await Task.sleep(for: .milliseconds(delayMs))
            guard owner == id else { return }
            if tryStartEngine(id: id, buffer: buffer, onRouteChange: onRouteChange) {
                return
            }
        }

        if owner == id {
            onRouteChange()
        }
    }

    private func tearDownEngine() {
        if let changes { NotificationCenter.default.removeObserver(changes) }
        input?.removeTap(onBus: 0)
        engine?.stop()
        changes = nil
        engine = nil
        input = nil
    }

    private func isSupportedInputFormat(_ format: AVAudioFormat) -> Bool {
        (8000...192000).contains(format.sampleRate)
            && format.channelCount > 0
            && format.commonFormat == .pcmFormatFloat32
            && !format.isInterleaved
    }
}
