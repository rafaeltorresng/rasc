import RascCore
import AVFoundation
import Accelerate
import CoreAudio
import Foundation

enum VoiceAudioIssue: LocalizedError {
    case noInput, noFrames, conversion
    var errorDescription: String? {
        switch self {
        case .noInput: String(localized: "Rasc couldn’t open a microphone. Check the input in System Settings.")
        case .noFrames: String(localized: "Rasc didn’t receive any microphone audio.")
        case .conversion: String(localized: "Rasc couldn’t prepare this recording for transcription.")
        }
    }
}

struct VoiceAudio: Sendable {
    let samples: [Float]
    let rate: Double
    let peak: Float
    let activitySeconds: Double
    private let isFiniteVerified: Bool
    var seconds: Double { Double(samples.count) / rate }

    init(
        samples: [Float],
        rate: Double,
        peak: Float,
        activitySeconds: Double,
        isFiniteVerified: Bool = false
    ) {
        self.samples = samples
        self.rate = rate
        self.peak = peak
        self.activitySeconds = activitySeconds
        self.isFiniteVerified = isFiniteVerified
    }

    // Conversion runs outside the real-time audio callback, streaming fixed-size blocks so
    // long captures keep a bounded buffer footprint and preserve FIR filter state.
    func mono16k() throws -> [Float] {
        guard !samples.isEmpty else { throw VoiceAudioIssue.noFrames }
        guard rate.isFinite, (8000...192000).contains(rate) else { throw VoiceAudioIssue.conversion }
        if rate == 16000 {
            return isFiniteVerified ? samples : Self.finite(samples)
        }

        let resampler = try PCMResampler(inputRate: rate, maxBlockFrames: min(samples.count, max(1600, Int(rate * 15.0))))
        var converted: [Float] = []
        converted.reserveCapacity(Int(ceil(seconds * 16000)) + 256)

        let blockFrames = max(1600, Int(rate * 15.0))
        try samples.withUnsafeBufferPointer { source in
            var offset = 0
            while offset < source.count {
                let count = min(blockFrames, source.count - offset)
                try resampler.append(UnsafeBufferPointer(rebasing: source[offset..<(offset + count)]), into: &converted)
                offset += count
            }
        }
        try resampler.finish(into: &converted)

        guard !converted.isEmpty else { throw VoiceAudioIssue.conversion }
        return converted
    }

    private static func finite(_ frames: [Float]) -> [Float] {
        if frames.allSatisfy(\.isFinite) { return frames }
        return frames.map { $0.isFinite ? $0 : 0 }
    }
}

private final class PCMResampler: @unchecked Sendable {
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

    private let converter: AVAudioConverter
    private let feedBox: FeedBox
    private let outputBuffer: AVAudioPCMBuffer

    init(inputRate: Double, outputRate: Double = 16_000, maxBlockFrames: Int) throws {
        guard inputRate.isFinite, (8000...192000).contains(inputRate),
              let inputFormat = AVAudioFormat(standardFormatWithSampleRate: inputRate, channels: 1),
              let outputFormat = AVAudioFormat(standardFormatWithSampleRate: outputRate, channels: 1),
              let converter = AVAudioConverter(from: inputFormat, to: outputFormat) else {
            throw VoiceAudioIssue.conversion
        }
        let clampedIn = max(1600, maxBlockFrames)
        let outCap = AVAudioFrameCount(ceil(Double(clampedIn) * (outputRate / inputRate)) + 1024)
        guard let inputBuffer = AVAudioPCMBuffer(pcmFormat: inputFormat, frameCapacity: AVAudioFrameCount(clampedIn)),
              let outputBuffer = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: outCap) else {
            throw VoiceAudioIssue.conversion
        }
        self.converter = converter
        self.feedBox = FeedBox(inputBuffer: inputBuffer)
        self.outputBuffer = outputBuffer
    }

    func append(_ frames: UnsafeBufferPointer<Float>, into destination: inout [Float]) throws {
        let feedBox = self.feedBox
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
                guard result != .error else { throw VoiceAudioIssue.conversion }
                drainOutputBuffer(into: &destination)
                if result == .inputRanDry || result == .endOfStream {
                    exhaustedChunk = true
                }
            }
            if exhaustedChunk { break }
        }
    }

    func finish(into destination: inout [Float]) throws {
        while true {
            var done = false
            try autoreleasepool {
                outputBuffer.frameLength = 0
                var error: NSError?
                let result = converter.convert(to: outputBuffer, error: &error) { _, status in
                    status.pointee = .endOfStream
                    return nil
                }
                guard result != .error else { throw VoiceAudioIssue.conversion }
                drainOutputBuffer(into: &destination)
                if result == .endOfStream || outputBuffer.frameLength == 0 {
                    done = true
                }
            }
            if done { break }
        }
    }

    private func drainOutputBuffer(into destination: inout [Float]) {
        guard let values = outputBuffer.floatChannelData?[0], outputBuffer.frameLength > 0 else { return }
        let count = Int(outputBuffer.frameLength)
        for index in 0..<count {
            let sample = values[index]
            destination.append(sample.isFinite ? sample : 0)
        }
    }
}

/// Brings a microphone that joined a recording midway to the rate the recording started with.
final class VoiceRateConverter: @unchecked Sendable {
    // Used only from the input tap, one block at a time.
    private let resampler: PCMResampler
    private var converted: [Float] = []

    init(from inputRate: Double, to outputRate: Double) throws {
        resampler = try PCMResampler(inputRate: inputRate, outputRate: outputRate, maxBlockFrames: Int(inputRate / 4))
    }

    func convert(_ frames: UnsafeBufferPointer<Float>, _ body: (UnsafeBufferPointer<Float>) -> Void) {
        converted.removeAll(keepingCapacity: true)
        guard (try? resampler.append(frames, into: &converted)) != nil else { return }
        converted.withUnsafeBufferPointer(body)
    }
}

private final class StreamingResampler16k: @unchecked Sendable {
    private final class ReusableChunk: @unchecked Sendable {
        var samples: [Float] = []
    }

    private let queue = DispatchQueue(label: "app.rasc.voice.resample", qos: .userInitiated)
    private let poolLock = NSLock()
    private var spareChunks: [ReusableChunk] = []
    private var resampler: PCMResampler
    private let makeResampler: () throws -> PCMResampler
    private let outputPerInputRatio: Double
    private let maxOutputFrames: Int
    private var output: [Float] = []

    init(inputRate: Double, maxBlockFrames: Int, maxOutputFrames: Int) throws {
        makeResampler = { try PCMResampler(inputRate: inputRate, maxBlockFrames: maxBlockFrames) }
        resampler = try makeResampler()
        outputPerInputRatio = 16_000.0 / inputRate
        self.maxOutputFrames = max(1_600, maxOutputFrames)
    }

    func takeReusableChunk(capacity: Int) -> [Float] {
        if let recycled = poolLock.withLock({ spareChunks.popLast() }) {
            var chunk: [Float] = []
            swap(&chunk, &recycled.samples)
            return chunk
        }
        var chunk: [Float] = []
        chunk.reserveCapacity(capacity)
        return chunk
    }

    func enqueue(_ chunk: inout [Float]) {
        guard !chunk.isEmpty else { return }
        let holder = ReusableChunk()
        swap(&holder.samples, &chunk)
        queue.async { [self] in
            appendSync(holder.samples)
            recycle(holder)
        }
    }

    func finalize(trailingChunks: inout [[Float]]) -> [Float] {
        var holders: [ReusableChunk] = []
        holders.reserveCapacity(trailingChunks.count)
        for index in trailingChunks.indices where !trailingChunks[index].isEmpty {
            let holder = ReusableChunk()
            swap(&holder.samples, &trailingChunks[index])
            holders.append(holder)
        }
        trailingChunks = []

        return queue.sync { [self] in
            for holder in holders {
                appendSync(holder.samples)
                holder.samples = []
            }
            poolLock.withLock { spareChunks = [] }
            ensureCapacity(forAdditional: 1_024)
            // Only the filter's last few milliseconds are left in it.
            try? resampler.finish(into: &output)
            var result: [Float] = []
            swap(&result, &output)
            return result
        }
    }

    /// Output produced so far after `offset`; nil once finalized.
    func output(from offset: Int) -> [Float]? {
        queue.sync {
            guard offset <= output.count else { return nil }
            return Array(output[offset...])
        }
    }

    private func recycle(_ holder: ReusableChunk) {
        holder.samples.removeAll(keepingCapacity: true)
        poolLock.withLock {
            if spareChunks.count < 2 {
                spareChunks.append(holder)
            } else {
                holder.samples = []
            }
        }
    }

    private func appendSync(_ chunk: [Float]) {
        let expectedAdd = Int(ceil(Double(chunk.count) * outputPerInputRatio)) + 128
        ensureCapacity(forAdditional: expectedAdd)
        let count = output.count
        for attempt in 0..<2 {
            do {
                // A converter that failed is replaced: one block must not cost the recording.
                if attempt > 0 { resampler = try makeResampler() }
                return try chunk.withUnsafeBufferPointer { try resampler.append($0, into: &output) }
            } catch {
                output.removeLast(output.count - count)
            }
        }
        output.append(contentsOf: repeatElement(0, count: Int(Double(chunk.count) * outputPerInputRatio)))
    }

    private var shortOutputFrames: Int { Int(MicBuffer.shortRecordingSeconds * 16_000) + 1_024 }

    private func ensureCapacity(forAdditional additional: Int) {
        let needed = output.count + additional
        guard output.capacity < needed else { return }
        // Below 15 s (<= 240k floats, < 1 MiB) grow in compact small-zone steps;
        // once a capture crosses 15 s reserve maxOutputFrames once to avoid
        // repeated >1 MiB reallocations stalling in libmalloc's large-region cache.
        let smallStepLimit = min(maxOutputFrames, 240_000)
        // A recording that stays short reserves what a short one needs; a longer one reserves the rest once.
        let shortLimit = min(maxOutputFrames, shortOutputFrames)
        let target: Int
        if needed <= smallStepLimit {
            target = max(needed, min(smallStepLimit, output.capacity + 80_000))
        } else if needed <= shortLimit {
            target = shortLimit
        } else {
            target = max(needed, maxOutputFrames)
        }
        output.reserveCapacity(target)
    }
}

/// Where speech ended, tracked causally on 10 ms windows as audio arrives, so Stop can
/// reuse the decode made at a pause. Built to err towards "speech": a window is sound
/// 3 dB over the noise floor (the quietest 50 ms of the last 1.5 s) unless it is 40 dB
/// under the speech, and the estimate is `reliable` only when the speech stands 20 dB
/// over the average noise. When it is not, Stop takes the ordinary path, which never
/// depends on this detector. Round 8's corpus with faded, quiet and noisy endings set
/// these values.
struct VoicePauseDetector: Sendable {
    struct Snapshot: Sendable, Equatable {
        /// 16 kHz samples analyzed so far: whole 10 ms windows × 160.
        var analyzed = 0
        /// 16 kHz sample count just after the last speech window; nil before any speech.
        var speechEnd: Int?
        /// Enough speech, loud enough and clear of the noise, to trust `speechEnd`.
        var reliable = false

        /// 16 kHz samples of silence since the last speech.
        var silence: Int { speechEnd.map { analyzed - $0 } ?? 0 }
    }

    static let samplesPerWindow = 160
    /// Power that is never sound (-100 dBFS). Exact digital silence never sets the floor.
    static let minimumSound: Float = 0.000_000_000_1
    /// Speech starts when 3 of the last 5 windows are sound: a key click is shorter.
    static let onsetWindows = 3
    /// Reliable with 150 ms of speech 15 dB over the floor, a speech level of -60 dBFS
    /// and 20 dB between the speech level and the average noise.
    static let reliableSpeechWindows = 15
    static let reliableLevel: Float = 0.000_001
    static let reliableClearance: Float = 100
    private static let smoothingWindows = 5
    private static let windowsPerBlock = 10
    private static let floorBlocks = 15

    private(set) var snapshot = Snapshot()
    private var recentPowers: [Float]
    private var blockMinimums: [Float]
    private var blockMinimum = Float.infinity
    private var blockWindows = 0
    private var recent: UInt8 = 0
    private var loudWindows = 0
    /// Mean dB of loud speech windows (the last 100), and mean power of non-sound windows.
    private var levelDB: Float = -200
    private var noise: Float?

    init() {
        recentPowers = []
        recentPowers.reserveCapacity(Self.smoothingWindows)
        blockMinimums = []
        blockMinimums.reserveCapacity(Self.floorBlocks + 1)
    }

    /// The current noise floor's power; infinite until 50 ms of non-silent audio arrived.
    var floor: Float { min(blockMinimum, blockMinimums.min() ?? .infinity) }

    /// Adds one 10 ms window by its mean power (sum of squares / frames).
    mutating func add(power raw: Float) {
        let power = raw.isFinite ? max(0, raw) : 0
        let audible = power > 0.000_000_000_001
        if audible {
            if recentPowers.count == Self.smoothingWindows { recentPowers.removeFirst() }
            recentPowers.append(power)
            if recentPowers.count == Self.smoothingWindows {
                blockMinimum = min(blockMinimum, recentPowers.reduce(0, +) / Float(Self.smoothingWindows))
            }
        }
        // Nothing is sound before 50 ms of audio give a floor; then 6 dB over it, or 3 dB
        // when that is within 40 dB of the speech, and never under -100 dBFS.
        let floor = self.floor
        let quietSpeech = loudWindows > 0 ? Float(pow(10, Double(levelDB - 40) / 10)) : Float.infinity
        let sound = floor.isFinite && power > max(min(floor * 4, quietSpeech), floor * 2, Self.minimumSound)
        recent = ((recent << 1) | (sound ? 1 : 0)) & 0b1_1111
        snapshot.analyzed += Self.samplesPerWindow
        if sound, recent.nonzeroBitCount >= Self.onsetWindows {
            snapshot.speechEnd = snapshot.analyzed
            if power > floor * 31.6 {
                loudWindows += 1
                let dB = 10 * log10(power)
                levelDB = loudWindows == 1 ? dB : levelDB + (dB - levelDB) / Float(min(loudWindows, 100))
            }
        } else if !sound, audible {
            noise = noise.map { $0 + (power - $0) / 50 } ?? power
        }
        let level = Float(pow(10, Double(levelDB) / 10))
        snapshot.reliable = loudWindows >= Self.reliableSpeechWindows
            && level >= Self.reliableLevel
            && noise.map { level >= $0 * Self.reliableClearance } == true
        blockWindows += 1
        if blockWindows == Self.windowsPerBlock {
            if blockMinimums.count == Self.floorBlocks { blockMinimums.removeFirst() }
            blockMinimums.append(blockMinimum)
            blockMinimum = .infinity
            blockWindows = 0
        }
    }
}

/// When the decode made at a pause can stand in for the decode after Stop. The committed
/// text is never shown before Stop, so a reused decode does not change visible text.
enum VoicePauseReuse {
    /// Decode once 450 ms of silence follow speech. A last word that fades out is only
    /// transcribed with ~330 ms of audio after it, and a causal detector can end speech
    /// up to ~100 ms early on such a word, so 300 ms dropped it where Stop today keeps it.
    static let decodeAfter = 7_200
    /// A decode is committed only when it holds 410 ms of silence after the last speech;
    /// the 40 ms under `decodeAfter` absorb the resampler's output lagging the detector.
    static let minimumTrailing = 6_560

    enum StopPlan: Equatable {
        /// The pause decode holds every word heard: wait only for sound still on its way.
        case skipTail
        /// Speech resumed after the last pause decode and has paused again long enough: decode
        /// what is recorded now while the tail records; keep it if the tail is silent.
        case decodeDuringTail
        /// Today's path: tail, then decode.
        case ordinary
    }

    /// Whether to decode now, in place of the next preview. `decodedSpeechEnd` is the
    /// speech end the last pause decode was started for.
    static func shouldDecode(_ state: VoicePauseDetector.Snapshot, decodedSpeechEnd: Int?) -> Bool {
        state.reliable && state.speechEnd != nil && state.silence >= decodeAfter && state.speechEnd != decodedSpeechEnd
    }

    static func plan(
        _ state: VoicePauseDetector.Snapshot, decodedSpeechEnd: Int?, interrupted: Bool
    ) -> StopPlan {
        guard !interrupted, state.reliable, let end = state.speechEnd else { return .ordinary }
        if end == decodedSpeechEnd, state.silence >= decodeAfter { return .skipTail }
        return state.silence >= decodeAfter ? .decodeDuringTail : .ordinary
    }

    /// The fewest 16 kHz samples a decode must cover to be committed for the finished
    /// recording, or nil when it must be decoded as usual.
    static func requiredCount(_ sealed: VoicePauseDetector.Snapshot) -> Int? {
        guard sealed.reliable, let end = sealed.speechEnd else { return nil }
        return end + minimumTrailing
    }

    /// The model hears speech too soft for the detector. A long stretch after the decode made at the
    /// pause is read too, unless it is silent.
    static func leavesSoundUnread(_ rest: ArraySlice<Float>) -> Bool {
        rest.count > 2 * 16_000 && VoiceRecordingTranscription.signalFrames(in: Array(rest)) >= 10
    }
}

/// When the microphone may close after Stop. Sound arrives late, at least 100 ms at a time and later
/// still from a headset or on a busy Mac, so a fixed wait can close it before the last word arrives.
/// The end is judged by when the sound was heard, and a word still being said is let finish.
struct VoiceStopTail: Sendable {
    /// Sound kept after Stop.
    var least: Duration = .milliseconds(120)
    /// Speech has ended once it has been quiet for this long.
    var quiet: Duration = .milliseconds(200)
    /// Speech that goes on is cut this long after Stop.
    var most: Duration = .milliseconds(400)
    /// A microphone that sends nothing is not waited for any longer.
    var limit: Duration = .seconds(1)

    /// `isRead`: the decode made at the pause holds every word heard so far, so only sound still on its
    /// way could change the text.
    func isOver(
        _ status: MicBuffer.Status, _ speech: VoicePauseDetector.Snapshot, stoppedAt: ContinuousClock.Instant,
        isRead: Bool, now: ContinuousClock.Instant = .now
    ) -> Bool {
        if status.full || status.isSwitching || stoppedAt.duration(to: now) >= limit { return true }
        guard let heardUntil = status.heardUntil else { return false }
        let heard = stoppedAt.duration(to: heardUntil)
        if heard >= most { return true }
        let silence: Duration = .seconds(Double(speech.silence) / 16_000)
        guard speech.speechEnd == nil || silence >= quiet else { return false }
        return heard >= (isRead ? .zero : least)
    }
}

final class MicBuffer: @unchecked Sendable {
    /// Only a countdown in the last 15 seconds warns of it: the capsule and the macOS microphone dot stay visible, and the text is delivered.
    static let defaultMaxDurationSeconds: Double = 1_800
    /// A recording up to this long is held exactly as when it was the limit. Past it, more memory is
    /// reserved, the live engine lets go of audio it has read, and the recording is not dropped on its own.
    static let shortRecordingSeconds: Double = 300
    /// Below this no microphone is sending sound: hardware mute or a virtual device with no source.
    static let noSignal: Float = 0.000_001

    struct Status {
        let count: Int
        let rms: Float
        let first: ContinuousClock.Instant?
        let last: ContinuousClock.Instant?
        /// When the newest sample reached the microphone. It arrives here later, a whole block at a time.
        let heardUntil: ContinuousClock.Instant?
        let full: Bool
        let elapsedSeconds: Double
        let remainingSeconds: Double
        /// How long the microphone has sent digital silence, before its first real sample; then 0.
        let deadSeconds: Double
        /// The microphone changed and the new one has not sent anything yet.
        let isSwitching: Bool
    }

    private(set) var rate: Double
    let maxDurationSeconds: Double
    private let compactTo16kDuringCapture: Bool
    private var limit: Int
    private var chunkCapacity: Int
    private let lock = NSLock()
    private var chunks: [[Float]] = []
    private var streamingResampler: StreamingResampler16k?
    private var frameCount = 0
    private var level: Float = 0
    private var peak: Float = 0
    private var hasHeardSound = false
    private var isSwitching = false
    /// Where the current microphone's audio begins.
    private var microphoneStart = 0
    private var microphone: String?
    private var activeFrames = 0
    private var windowFrames = 0
    private var windowEnergy: Float = 0
    private var pause = VoicePauseDetector()
    private var sealed = false
    private var first: ContinuousClock.Instant?
    private var last: ContinuousClock.Instant?
    private var heardUntil: ContinuousClock.Instant?

    init(
        rate: Double,
        maxDurationSeconds: Double = defaultMaxDurationSeconds,
        compactTo16kDuringCapture: Bool = false
    ) {
        self.rate = rate
        self.maxDurationSeconds = maxDurationSeconds
        self.compactTo16kDuringCapture = compactTo16kDuringCapture
        limit = max(1, Int(rate * maxDurationSeconds))
        chunkCapacity = max(1, min(limit, Int(rate * 5)))
    }

    private var shouldLiveResample: Bool {
        compactTo16kDuringCapture && rate.isFinite && (8000...192000).contains(rate) && rate != 16_000
    }

    /// `age`: how long ago the end of the block reached the microphone.
    func append(_ block: AVAudioPCMBuffer, age: Duration = .zero, through converter: VoiceRateConverter? = nil) {
        let frameLength = Int(block.frameLength)
        guard frameLength > 0, let channelData = block.floatChannelData else { return }
        let channelCount = Int(block.format.channelCount)
        guard channelCount > 0 else { return }

        var selectedChannel = 0
        var bestMagnitude: Float = 0
        for channelIndex in 0..<channelCount where channelCount > 1 {
            let channelBuffer = UnsafeBufferPointer(start: channelData[channelIndex], count: frameLength)
            let channelPeak = vDSP.maximumMagnitude(channelBuffer)
            if channelPeak.isFinite, channelPeak > bestMagnitude {
                bestMagnitude = channelPeak
                selectedChannel = channelIndex
            }
        }
        let frames = UnsafeBufferPointer(start: channelData[selectedChannel], count: frameLength)
        if let converter {
            converter.convert(frames) { append($0, age: age) }
        } else {
            append(frames, age: age)
        }
    }

    func append(_ frames: UnsafeBufferPointer<Float>, age: Duration = .zero) {
        let timestamp = ContinuousClock.now
        lock.withLock {
            guard !sealed else { return }
            let count = min(frames.count, limit - frameCount)
            guard count > 0, let base = frames.baseAddress else { return }
            if first == nil { first = timestamp }
            isSwitching = false
            last = timestamp
            let heard = timestamp - age
            heardUntil = heardUntil.map { max($0, heard) } ?? heard
            frameCount += count
            var appended = 0
            while appended < count {
                if chunks.isEmpty || chunks[chunks.count - 1].count >= chunkCapacity {
                    if shouldLiveResample, !chunks.isEmpty {
                        if streamingResampler == nil {
                            let maxOut = Int(ceil(maxDurationSeconds * 16_000)) + 1_024
                            streamingResampler = try? StreamingResampler16k(
                                inputRate: rate,
                                maxBlockFrames: chunkCapacity,
                                maxOutputFrames: maxOut
                            )
                        }
                        if let streamingResampler {
                            var fullChunk: [Float] = []
                            swap(&fullChunk, &chunks[0])
                            chunks.removeFirst()
                            streamingResampler.enqueue(&fullChunk)
                        }
                    }
                    let nextChunk: [Float]
                    if shouldLiveResample, let streamingResampler {
                        nextChunk = streamingResampler.takeReusableChunk(capacity: chunkCapacity)
                    } else {
                        var fresh: [Float] = []
                        fresh.reserveCapacity(chunkCapacity)
                        nextChunk = fresh
                    }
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
            if blockPeak > Self.noSignal { hasHeardSound = true }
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
                    pause.add(power: windowEnergy / Float(step))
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
                heardUntil: heardUntil,
                full: frameCount == limit,
                elapsedSeconds: elapsed,
                remainingSeconds: remaining,
                deadSeconds: hasHeardSound ? 0 : Double(frameCount - microphoneStart) / rate,
                isSwitching: isSwitching
            )
        }
    }

    /// The microphone changed under a running recording. A short silence stands for what was
    /// missed, so the words on either side are not run together.
    func beginSwitch() {
        let pause = [Float](repeating: 0, count: Int(rate / 5))
        pause.withUnsafeBufferPointer { append($0) }
        lock.withLock {
            isSwitching = true
            hasHeardSound = false
            microphoneStart = frameCount
        }
    }

    /// The name of the microphone being recorded, when macOS gives one.
    var microphoneName: String? {
        get { lock.withLock { microphone } }
        set { lock.withLock { microphone = newValue } }
    }

    /// Where speech ended so far, in 16 kHz samples; still readable once sealed.
    func pauseState() -> VoicePauseDetector.Snapshot {
        lock.withLock { pause.snapshot }
    }

    func audio() -> VoiceAudio {
        var remainingChunks: [[Float]] = []
        let snapshot: (
            rate: Double,
            peak: Float,
            activitySeconds: Double,
            frameCount: Int,
            chunkCapacity: Int,
            liveResample: Bool,
            resampler: StreamingResampler16k?
        ) = lock.withLock {
            sealed = true
            let remainder = windowEnergy > Float(windowFrames) * 0.000004 ? windowFrames : 0
            remainingChunks = chunks
            chunks = []
            let activeResampler = streamingResampler
            streamingResampler = nil
            return (
                rate: rate,
                peak: peak,
                activitySeconds: Double(activeFrames + remainder) / rate,
                frameCount: frameCount,
                chunkCapacity: chunkCapacity,
                liveResample: shouldLiveResample,
                resampler: activeResampler
            )
        }

        if snapshot.liveResample, snapshot.frameCount > 0 {
            let maxOut = Int(ceil(maxDurationSeconds * 16_000)) + 1_024
            let activeResampler = snapshot.resampler
                ?? (try? StreamingResampler16k(
                    inputRate: snapshot.rate,
                    maxBlockFrames: snapshot.chunkCapacity,
                    maxOutputFrames: maxOut
                ))
            if let converted = activeResampler?.finalize(trailingChunks: &remainingChunks) {
                return VoiceAudio(
                    samples: converted,
                    rate: 16_000,
                    peak: snapshot.peak,
                    activitySeconds: snapshot.activitySeconds,
                    isFiniteVerified: true
                )
            }
        }

        let finalSamples: [Float]
        if remainingChunks.isEmpty {
            finalSamples = []
        } else if remainingChunks.count == 1 {
            let only = remainingChunks[0]
            remainingChunks = []
            if only.count < only.capacity / 2 {
                finalSamples = only.withUnsafeBufferPointer { Array($0) }
            } else {
                finalSamples = only
            }
        } else {
            var flattened: [Float] = []
            flattened.reserveCapacity(snapshot.frameCount)
            for index in remainingChunks.indices {
                flattened.append(contentsOf: remainingChunks[index])
                remainingChunks[index] = []
            }
            remainingChunks = []
            finalSamples = flattened
        }
        return VoiceAudio(
            samples: finalSamples,
            rate: snapshot.rate,
            peak: snapshot.peak,
            activitySeconds: snapshot.activitySeconds
        )
    }

    /// The 16 kHz samples `audio().mono16k()` will hold after `offset`, so far; nil
    /// once sealed or when they cannot be read. A partly filled chunk goes to the
    /// streaming resampler first: its output does not depend on block size, so the
    /// final recording is unchanged.
    func liveSamples(from offset: Int) -> [Float]? {
        let source: (resampler: StreamingResampler16k?, samples: [Float]?) = lock.withLock {
            guard !sealed else { return (nil, nil) }
            guard shouldLiveResample else {
                return (nil, rate == 16_000 ? directSamples(from: offset) : nil)
            }
            if streamingResampler == nil, chunks.last?.isEmpty == false {
                streamingResampler = try? StreamingResampler16k(
                    inputRate: rate,
                    maxBlockFrames: chunkCapacity,
                    maxOutputFrames: Int(ceil(maxDurationSeconds * 16_000)) + 1_024
                )
                if streamingResampler == nil { return (nil, nil) }
            }
            if let streamingResampler, !chunks.isEmpty {
                var pending = chunks
                chunks.removeAll()
                for index in pending.indices where !pending[index].isEmpty {
                    streamingResampler.enqueue(&pending[index])
                }
            }
            return (streamingResampler, streamingResampler == nil ? [] : nil)
        }
        if let resampler = source.resampler { return resampler.output(from: offset) }
        return source.samples
    }

    /// Captured 16 kHz samples after `offset`, with non-finite values zeroed as `mono16k()` does.
    private func directSamples(from offset: Int) -> [Float]? {
        var result: [Float] = []
        var skip = offset
        for chunk in chunks {
            if skip >= chunk.count {
                skip -= chunk.count
                continue
            }
            result.append(contentsOf: chunk[skip...].lazy.map { $0.isFinite ? $0 : 0 })
            skip = 0
        }
        return skip == 0 ? result : nil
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

/// A Core Audio input device offered in Settings → Voice. Persisted by `uid`,
/// which stays stable across reconnects and restarts; `id` does not.
struct VoiceInputDevice: Identifiable, Equatable, Sendable {
    let uid: String
    let name: String
    let deviceID: AudioDeviceID

    var id: String { uid }
}

enum VoiceInputDevices {
    static let uidPreferenceKey = "voiceInputDeviceUID"
    static let namePreferenceKey = "voiceInputDeviceName"

    /// Connected devices that can record, in Core Audio order.
    static func available() -> [VoiceInputDevice] {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        let system = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &ids) == noErr else { return [] }
        return ids.compactMap { id in
            guard hasInput(id), let uid = string(kAudioDevicePropertyDeviceUID, of: id) else { return nil }
            let name = string(kAudioObjectPropertyName, of: id) ?? uid
            return VoiceInputDevice(uid: uid, name: name, deviceID: id)
        }
    }

    /// The connected input device for a saved UID, or nil to use the system default.
    static func deviceID(forUID uid: String?) -> AudioDeviceID? {
        guard let uid, !uid.isEmpty else { return nil }
        return available().first { $0.uid == uid }?.deviceID
    }

    private static func hasInput(_ id: AudioDeviceID) -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamConfiguration,
            mScope: kAudioDevicePropertyScopeInput,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &address, 0, nil, &size) == noErr, size > 0 else { return false }
        let raw = UnsafeMutableRawPointer.allocate(
            byteCount: Int(size),
            alignment: MemoryLayout<AudioBufferList>.alignment
        )
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, raw) == noErr else { return false }
        let buffers = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
        return buffers.contains { $0.mNumberChannels > 0 }
    }

    /// The name of the device an input unit records from.
    static func name(of unit: AudioUnit) -> String? {
        var device = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioUnitGetProperty(
            unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &device, &size
        ) == noErr else { return nil }
        return string(kAudioObjectPropertyName, of: device)
    }

    private static func string(_ selector: AudioObjectPropertySelector, of id: AudioObjectID) -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr,
              let value else { return nil }
        return value.takeRetainedValue() as String
    }
}

/// Publishes connected input devices while Settings → Voice is visible, so
/// Rasc does not listen to Core Audio at rest.
@MainActor
final class VoiceInputDeviceList: ObservableObject {
    @Published private(set) var devices: [VoiceInputDevice] = []

    private nonisolated(unsafe) var listener: AudioObjectPropertyListenerBlock?
    private nonisolated(unsafe) var address = AudioObjectPropertyAddress(
        mSelector: kAudioHardwarePropertyDevices,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain
    )

    deinit {
        if let listener {
            AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main, listener)
        }
    }

    func start() {
        refresh()
        guard listener == nil else { return }
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        if AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main, block) == noErr {
            listener = block
        }
    }

    func stop() {
        guard let listener else { return }
        AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main, listener)
        self.listener = nil
    }

    private func refresh() {
        let next = VoiceInputDevices.available()
        if next != devices { devices = next }
    }
}

/// One opened input. `VoiceMicrophone` makes a new one for every attempt.
protocol VoiceInputEngine: AnyObject {
    var format: AVAudioFormat { get }
    /// False when macOS refused the chosen device and the system default is used instead.
    var usesChosenDevice: Bool { get }
    var microphoneName: String? { get }
    /// Each block comes with how long ago its end reached the microphone.
    func start(_ receive: @escaping @Sendable (AVAudioPCMBuffer, Duration) -> Void) throws
    func stop()
}

final class SystemVoiceInputEngine: VoiceInputEngine {
    private let engine = AVAudioEngine()
    private let input: AVAudioInputNode
    private let onChange: @Sendable () -> Void
    private var changes: (any NSObjectProtocol)?
    let format: AVAudioFormat
    let usesChosenDevice: Bool

    init(device: AudioDeviceID?, onChange: @escaping @Sendable () -> Void) {
        input = engine.inputNode
        self.onChange = onChange
        usesChosenDevice = device.map { [input] in Self.select($0, on: input) } ?? true
        format = input.outputFormat(forBus: 0)
    }

    var microphoneName: String? { input.audioUnit.flatMap(VoiceInputDevices.name(of:)) }

    func start(_ receive: @escaping @Sendable (AVAudioPCMBuffer, Duration) -> Void) throws {
        let onChange = self.onChange
        changes = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil
        ) { _ in onChange() }
        let delay = DeviceDelay()
        // macOS sends at least 100 ms at a time, whatever size is asked for.
        input.installTap(onBus: 0, bufferSize: 512, format: format) { block, time in
            receive(block, Self.age(of: block, at: time, deviceDelay: delay.seconds))
        }
        engine.prepare()
        try engine.start()
        delay.seconds = input.presentationLatency
    }

    /// The device's own delay, known only once it runs.
    private final class DeviceDelay: @unchecked Sendable {
        private let lock = NSLock()
        private var value: TimeInterval = 0
        var seconds: TimeInterval {
            get { lock.withLock { value } }
            set { lock.withLock { value = newValue } }
        }
    }

    /// Zero when macOS gives no time for the block. A device that reports a delay no microphone has is
    /// not believed beyond half a second.
    static func age(of block: AVAudioPCMBuffer, at time: AVAudioTime, deviceDelay: TimeInterval) -> Duration {
        guard time.isHostTimeValid else { return .zero }
        let end = AVAudioTime.seconds(forHostTime: time.hostTime) + Double(block.frameLength) / block.format.sampleRate
        let age = AVAudioTime.seconds(forHostTime: mach_absolute_time()) - end + min(max(0, deviceDelay), 0.5)
        return age.isFinite ? .seconds(min(max(0, age), 2)) : .zero
    }

    func stop() {
        if let changes { NotificationCenter.default.removeObserver(changes) }
        changes = nil
        input.removeTap(onBus: 0)
        engine.stop()
    }

    /// Points the input node at a specific device before the graph is prepared. Returns false
    /// when Core Audio refuses, leaving the default.
    private static func select(_ device: AudioDeviceID, on input: AVAudioInputNode) -> Bool {
        guard let unit = input.audioUnit else { return false }
        var device = device
        return AudioUnitSetProperty(
            unit,
            kAudioOutputUnitProperty_CurrentDevice,
            kAudioUnitScope_Global,
            0,
            &device,
            UInt32(MemoryLayout<AudioDeviceID>.size)
        ) == noErr
    }
}

actor VoiceMicrophone: VoiceRecordingDevice {
    typealias MakeEngine = @Sendable (AudioDeviceID?, @escaping @Sendable () -> Void) -> any VoiceInputEngine

    /// Core Audio can block its caller for good. Its own queue keeps that off Swift's shared threads.
    private let queue = DispatchSerialQueue(label: "app.rasc.voice.microphone", qos: .userInitiated)
    nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }

    private static let startupBackoffMs: [Int] = [0, 140, 220, 300, 380]
    private static let maxHandshakeReconfigures = 4
    /// A recording goes on through this many microphone changes, then ends with what it has.
    private static let maxSwitches = 3

    private var engine: (any VoiceInputEngine)?
    /// Tells a late notification from an engine already replaced.
    private var engineNumber = 0
    private var owner: UUID?
    private var activeBuffer: MicBuffer?
    private var activeRouteChange: (@Sendable () -> Void)?
    /// Frames recorded when the current engine opened: more than this means it is delivering.
    private var framesAtOpen = 0
    private var switches = 0
    private var handshakeReconfigureCount = 0
    private var reconfigureGeneration = 0
    private let preferredInputUID: @Sendable () -> String?
    private let makeEngine: MakeEngine
    private var preferredDevice: AudioDeviceID?

    /// `preferredInputUID` names the microphone chosen in Settings; nil, or a
    /// device that is not connected, records from the system default input.
    init(
        preferredInputUID: @escaping @Sendable () -> String? = { nil },
        makeEngine: @escaping MakeEngine = { SystemVoiceInputEngine(device: $0, onChange: $1) }
    ) {
        self.preferredInputUID = preferredInputUID
        self.makeEngine = makeEngine
    }

    func start(id: UUID, onRouteChange: @escaping @Sendable () -> Void) async throws -> MicBuffer {
        try Task.checkCancellation()
        guard owner == nil else { throw VoiceAudioIssue.noInput }

        owner = id
        activeRouteChange = onRouteChange
        handshakeReconfigureCount = 0
        switches = 0
        framesAtOpen = 0

        let buffer = MicBuffer(rate: 16_000, compactTo16kDuringCapture: true)
        activeBuffer = buffer
        // Resolved once per microphone; a missing device quietly means the
        // system default.
        preferredDevice = VoiceInputDevices.deviceID(forUID: preferredInputUID())

        for (attempt, delayMs) in Self.startupBackoffMs.enumerated() {
            if delayMs > 0 {
                try await Task.sleep(for: .milliseconds(delayMs))
            }
            try Task.checkCancellation()
            guard owner == id else { throw VoiceAudioIssue.noInput }

            // If the chosen microphone keeps refusing to start, make the last
            // attempt with the system default rather than failing the capture.
            if attempt == Self.startupBackoffMs.count - 1 {
                preferredDevice = nil
            }
            if tryStartEngine(id: id, buffer: buffer) {
                return buffer
            }
        }

        stop(id: id)
        throw VoiceAudioIssue.noInput
    }

    func stop(id: UUID) {
        guard owner == id else { return }
        reconfigureGeneration &+= 1
        tearDownEngine()
        activeBuffer = nil
        activeRouteChange = nil
        handshakeReconfigureCount = 0
        preferredDevice = nil
        owner = nil
    }

    private func tryStartEngine(id: UUID, buffer: MicBuffer) -> Bool {
        tearDownEngine()

        engineNumber += 1
        let number = engineNumber
        let engine = makeEngine(preferredDevice) { [weak self] in
            Task { await self?.handleConfigurationChange(for: id, engine: number) }
        }
        if !engine.usesChosenDevice { preferredDevice = nil }
        let format = engine.format
        guard isSupportedInputFormat(format) else {
            return false
        }

        // Once frames arrived the recording keeps its rate, and a microphone with another is converted.
        let converter: VoiceRateConverter?
        if buffer.hasReceivedFrames, abs(buffer.rate - format.sampleRate) >= 1 {
            guard let made = try? VoiceRateConverter(from: format.sampleRate, to: buffer.rate) else { return false }
            converter = made
        } else {
            _ = buffer.resetRateIfEmpty(format.sampleRate)
            converter = nil
        }

        self.engine = engine
        framesAtOpen = buffer.status().count
        do {
            try engine.start { buffer.append($0, age: $1, through: converter) }
            buffer.microphoneName = engine.microphoneName
            return true
        } catch {
            tearDownEngine()
            return false
        }
    }

    private func handleConfigurationChange(for id: UUID, engine number: Int) async {
        guard owner == id, number == engineNumber,
              let onRouteChange = activeRouteChange, let buffer = activeBuffer else { return }

        if buffer.status().count > framesAtOpen {
            // The microphone changed while recording: go on with the current one. Whatever was
            // chosen in Settings is looked up again, since it may be the one that came or went.
            guard switches < Self.maxSwitches else {
                onRouteChange()
                return
            }
            switches += 1
            handshakeReconfigureCount = 0
            tearDownEngine()
            buffer.beginSwitch()
            framesAtOpen = buffer.status().count
            preferredDevice = VoiceInputDevices.deviceID(forUID: preferredInputUID())
        } else {
            // Bluetooth headsets (e.g. AirPods switching A2DP -> HFP/SCO) commonly fire
            // configuration-change notifications before delivering any valid input frames.
            // Rebuild the audio graph cleanly during handshake instead of failing immediately.
            guard handshakeReconfigureCount < Self.maxHandshakeReconfigures else {
                onRouteChange()
                return
            }
            handshakeReconfigureCount += 1
        }

        reconfigureGeneration &+= 1
        let generation = reconfigureGeneration
        for delayMs in [120, 220, 320] {
            try? await Task.sleep(for: .milliseconds(delayMs))
            guard owner == id, reconfigureGeneration == generation else { return }
            if buffer.status().count > framesAtOpen {
                return
            }
            if tryStartEngine(id: id, buffer: buffer) {
                return
            }
        }

        if owner == id, reconfigureGeneration == generation {
            onRouteChange()
        }
    }

    private func tearDownEngine() {
        engine?.stop()
        engine = nil
    }

    private func isSupportedInputFormat(_ format: AVAudioFormat) -> Bool {
        (8000...192000).contains(format.sampleRate)
            && format.channelCount > 0
            && format.commonFormat == .pcmFormatFloat32
            && !format.isInterleaved
    }
}
