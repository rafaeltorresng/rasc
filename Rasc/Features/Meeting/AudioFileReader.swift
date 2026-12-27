import AVFoundation

/// Why the sound of a file cannot be read.
enum AudioFileProblem: Error, Equatable {
    case unreadable
    case noSound
    case protected
}

/// The sound of an audio or video file as 16 kHz mono, about a second at a time, so that a long file
/// takes no more memory than a short one. Channels, and every sound track of a video, are mixed
/// together. Nothing is copied or written.
actor AudioFileReader {
    static let sampleRate = 16_000
    static let extensions = ["m4a", "mp3", "wav", "aiff", "aif", "caf", "flac", "ogg", "opus", "mp4", "mov", "m4v"]

    static func accepts(_ url: URL) -> Bool {
        url.isFileURL && extensions.contains(url.pathExtension.lowercased())
    }

    /// Reading waits for Core Media, which must not hold one of the few threads that every task shares.
    private let queue = DispatchSerialQueue(label: "app.rasc.audio-file-reader", qos: .userInitiated)
    nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }

    private let url: URL
    private var reader: AVAssetReader?
    private var output: AVAssetReaderOutput?

    init(url: URL) {
        self.url = url
    }

    /// The length of the file in seconds, as far as the file says.
    func open() async throws(AudioFileProblem) -> Double {
        do {
            let asset = AVURLAsset(url: url)
            let (isProtected, duration) = try await asset.load(.hasProtectedContent, .duration)
            if isProtected { throw AudioFileProblem.protected }
            let tracks = try await asset.loadTracks(withMediaType: .audio)
            guard !tracks.isEmpty else { throw AudioFileProblem.noSound }
            let reader = try AVAssetReader(asset: asset)
            let output = AVAssetReaderAudioMixOutput(audioTracks: tracks, audioSettings: [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: Self.sampleRate,
                AVNumberOfChannelsKey: 1,
                AVLinearPCMBitDepthKey: 32,
                AVLinearPCMIsFloatKey: true,
                AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsNonInterleaved: false,
            ])
            output.alwaysCopiesSampleData = false
            guard reader.canAdd(output) else { throw AudioFileProblem.unreadable }
            reader.add(output)
            guard reader.startReading() else { throw AudioFileProblem.unreadable }
            self.reader = reader
            self.output = output
            return duration.isNumeric ? max(0, duration.seconds) : 0
        } catch let problem as AudioFileProblem {
            throw problem
        } catch {
            throw (error as? AVError)?.code == .contentIsProtected ? .protected : .unreadable
        }
    }

    /// The next piece, or `nil` at the end.
    func read() throws(AudioFileProblem) -> [Float]? {
        guard let reader, let output else { return nil }
        var samples: [Float] = []
        samples.reserveCapacity(Self.sampleRate * 2)
        while samples.count < Self.sampleRate {
            // Core Media buffers are autoreleased: without a pool they would pile up with the length.
            let more = autoreleasepool { () -> Bool in
                guard let buffer = output.copyNextSampleBuffer() else { return false }
                defer { CMSampleBufferInvalidate(buffer) }
                guard let block = CMSampleBufferGetDataBuffer(buffer) else { return true }
                let count = CMBlockBufferGetDataLength(block) / MemoryLayout<Float>.size
                guard count > 0 else { return true }
                let start = samples.count
                samples.append(contentsOf: repeatElement(0, count: count))
                _ = samples.withUnsafeMutableBytes { bytes in
                    CMBlockBufferCopyDataBytes(
                        block, atOffset: 0, dataLength: count * MemoryLayout<Float>.size,
                        destination: bytes.baseAddress! + start * MemoryLayout<Float>.size
                    )
                }
                return true
            }
            guard more else { break }
        }
        if reader.status == .failed { throw .unreadable }
        return samples.isEmpty ? nil : samples
    }
}
