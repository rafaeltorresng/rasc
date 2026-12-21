import Foundation

/// Minimal 16-bit PCM WAV writer used ONLY when `--keep-audio` is explicitly passed.
public final class WavWriter: @unchecked Sendable {
    private let fileHandle: FileHandle
    private let sampleRate: UInt32
    private var totalSamples: UInt32 = 0
    private let lock = NSLock()
    private var closed = false

    public init(url: URL, sampleRate: UInt32 = 16_000) throws {
        self.sampleRate = sampleRate
        FileManager.default.createFile(atPath: url.path, contents: nil)
        let handle = try FileHandle(forWritingTo: url)
        self.fileHandle = handle
        try writeHeader(dataBytes: 0)
    }

    public func append(_ samples: [Float]) {
        guard !samples.isEmpty else { return }
        var pcm = Data(capacity: samples.count * 2)
        for sample in samples {
            let clamped = max(-1.0, min(1.0, sample.isFinite ? sample : 0))
            let int16 = Int16((clamped * Float(Int16.max)).rounded()).littleEndian
            withUnsafeBytes(of: int16) { pcm.append(contentsOf: $0) }
        }
        lock.withLock {
            guard !closed else { return }
            try? fileHandle.write(contentsOf: pcm)
            totalSamples &+= UInt32(samples.count)
        }
    }

    public func close() {
        lock.withLock {
            guard !closed else { return }
            closed = true
            let dataBytes = totalSamples &* 2
            try? fileHandle.seek(toOffset: 0)
            try? writeHeader(dataBytes: dataBytes)
            try? fileHandle.close()
        }
    }

    private func writeHeader(dataBytes: UInt32) throws {
        var header = Data(capacity: 44)
        func appendASCII(_ s: String) { header.append(contentsOf: s.utf8) }
        func appendLE<T: FixedWidthInteger>(_ value: T) {
            var v = value.littleEndian
            withUnsafeBytes(of: &v) { header.append(contentsOf: $0) }
        }
        let channels: UInt16 = 1
        let bitsPerSample: UInt16 = 16
        let byteRate = sampleRate * UInt32(channels) * UInt32(bitsPerSample / 8)
        let blockAlign = channels * (bitsPerSample / 8)

        appendASCII("RIFF")
        appendLE(36 &+ dataBytes)
        appendASCII("WAVE")
        appendASCII("fmt ")
        appendLE(UInt32(16))
        appendLE(UInt16(1)) // PCM
        appendLE(channels)
        appendLE(sampleRate)
        appendLE(byteRate)
        appendLE(blockAlign)
        appendLE(bitsPerSample)
        appendASCII("data")
        appendLE(dataBytes)
        try fileHandle.write(contentsOf: header)
    }
}
