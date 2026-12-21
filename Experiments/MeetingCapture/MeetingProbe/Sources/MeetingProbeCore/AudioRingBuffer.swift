import Foundation
import os

/// Bounded, thread-safe circular buffer for mono Float32 audio samples with host-time tracking.
///
/// Memory is allocated once at initialization and stays strictly flat for the full session.
/// When incoming samples exceed free capacity, the oldest samples are overwritten and
/// `overflowSamples` / `overflowEvents` are incremented explicitly.
public final class AudioRingBuffer: @unchecked Sendable {
    public struct Stats: Sendable, Equatable {
        public let capacity: Int
        public let availableSamples: Int
        public let totalWrittenSamples: UInt64
        public let totalReadSamples: UInt64
        public let overflowSamples: UInt64
        public let overflowEvents: UInt64
    }

    public struct PopResult: Sendable {
        public let samples: [Float]
        public let startHostTimeNs: UInt64
        public let sampleRate: Double
        public let droppedBeforeThisPop: UInt64
    }

    public let capacity: Int
    public let sampleRate: Double

    private var lock = os_unfair_lock_s()
    private var storage: [Float]
    private var head: Int = 0
    private var count: Int = 0

    private var totalWritten: UInt64 = 0
    private var totalRead: UInt64 = 0
    private var overflowSamples: UInt64 = 0
    private var overflowEvents: UInt64 = 0
    private var unconsumedDrops: UInt64 = 0

    private var headHostTimeNs: UInt64 = 0
    private var hasTimestamp = false

    public init(capacity: Int, sampleRate: Double = 16_000) {
        let clamped = max(1, capacity)
        self.capacity = clamped
        self.sampleRate = max(1, sampleRate)
        self.storage = [Float](repeating: 0, count: clamped)
    }

    /// Writes samples into the ring buffer without allocating. If `samples.count` exceeds
    /// available space, the oldest unread samples are dropped and counted in overflow metrics.
    /// Returns the number of oldest samples dropped by this write.
    @discardableResult
    public func push(_ samples: [Float], hostTimeNs: UInt64) -> Int {
        samples.withUnsafeBufferPointer { push($0, hostTimeNs: hostTimeNs) }
    }

    @discardableResult
    public func push(_ buffer: UnsafeBufferPointer<Float>, hostTimeNs: UInt64) -> Int {
        guard let base = buffer.baseAddress, !buffer.isEmpty else { return 0 }
        let nsPerSample = 1_000_000_000.0 / sampleRate

        os_unfair_lock_lock(&lock)
        defer { os_unfair_lock_unlock(&lock) }

        var src = base
        var remaining = buffer.count
        var chunkStartHostTime = hostTimeNs

        // If a single write is larger than total capacity, drop everything earlier in this write.
        var dropped = 0
        if remaining > capacity {
            let skip = remaining - capacity
            src = src.advanced(by: skip)
            remaining = capacity
            chunkStartHostTime = hostTimeNs &+ UInt64((Double(skip) * nsPerSample).rounded())
            dropped += count + skip
            head = 0
            count = 0
            headHostTimeNs = chunkStartHostTime
            hasTimestamp = true
        } else {
            let overflow = max(0, count + remaining - capacity)
            if overflow > 0 {
                head = (head + overflow) % capacity
                count -= overflow
                dropped += overflow
                if hasTimestamp {
                    headHostTimeNs = headHostTimeNs &+ UInt64((Double(overflow) * nsPerSample).rounded())
                }
            }
            if count == 0 {
                headHostTimeNs = chunkStartHostTime
                hasTimestamp = true
            }
        }

        if dropped > 0 {
            overflowSamples &+= UInt64(dropped)
            overflowEvents &+= 1
            unconsumedDrops &+= UInt64(dropped)
        }

        let writeIndex = (head + count) % capacity
        let firstPart = min(remaining, capacity - writeIndex)
        storage.withUnsafeMutableBufferPointer { dst in
            guard let dstBase = dst.baseAddress else { return }
            dstBase.advanced(by: writeIndex).update(from: src, count: firstPart)
            let secondPart = remaining - firstPart
            if secondPart > 0 {
                dstBase.update(from: src.advanced(by: firstPart), count: secondPart)
            }
        }

        count += remaining
        totalWritten &+= UInt64(buffer.count)
        return dropped
    }

    /// Reads and removes up to `maxCount` samples (or all available when `maxCount == nil`).
    public func pop(maxCount: Int? = nil) -> PopResult? {
        let nsPerSample = 1_000_000_000.0 / sampleRate

        os_unfair_lock_lock(&lock)
        defer { os_unfair_lock_unlock(&lock) }

        guard count > 0 else { return nil }
        let toRead = maxCount.map { min(max(0, $0), count) } ?? count
        guard toRead > 0 else { return nil }

        var out = [Float](repeating: 0, count: toRead)
        let firstPart = min(toRead, capacity - head)
        storage.withUnsafeBufferPointer { src in
            guard let srcBase = src.baseAddress else { return }
            out.withUnsafeMutableBufferPointer { dst in
                guard let dstBase = dst.baseAddress else { return }
                dstBase.update(from: srcBase.advanced(by: head), count: firstPart)
                let secondPart = toRead - firstPart
                if secondPart > 0 {
                    dstBase.advanced(by: firstPart).update(from: srcBase, count: secondPart)
                }
            }
        }

        let startHostTime = headHostTimeNs
        let dropped = unconsumedDrops
        unconsumedDrops = 0

        head = (head + toRead) % capacity
        count -= toRead
        totalRead &+= UInt64(toRead)
        if count > 0 {
            headHostTimeNs = headHostTimeNs &+ UInt64((Double(toRead) * nsPerSample).rounded())
        } else {
            hasTimestamp = false
        }

        return PopResult(
            samples: out,
            startHostTimeNs: startHostTime,
            sampleRate: sampleRate,
            droppedBeforeThisPop: dropped
        )
    }

    public func stats() -> Stats {
        os_unfair_lock_lock(&lock)
        defer { os_unfair_lock_unlock(&lock) }
        return Stats(
            capacity: capacity,
            availableSamples: count,
            totalWrittenSamples: totalWritten,
            totalReadSamples: totalRead,
            overflowSamples: overflowSamples,
            overflowEvents: overflowEvents
        )
    }
}
