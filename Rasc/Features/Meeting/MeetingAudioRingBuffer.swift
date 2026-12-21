import Foundation
import os

/// Bounded, real-time-safe circular buffer for mono Float32 audio samples with host-time tracking.
///
/// Storage is allocated once at initialization and stays strictly flat for the entire session.
/// When incoming samples exceed free capacity, the oldest unread samples are overwritten and
/// `overflowSamples` / `overflowEvents` are incremented explicitly.
final class MeetingAudioRingBuffer: @unchecked Sendable {
    struct Stats: Sendable, Equatable {
        let capacity: Int
        let availableSamples: Int
        let totalWrittenSamples: UInt64
        let totalReadSamples: UInt64
        let overflowSamples: UInt64
        let overflowEvents: UInt64
    }

    struct PopResult: Sendable {
        let samples: [Float]
        let startHostTimeNs: UInt64
        let sampleRate: Double
        let droppedBeforeThisPop: UInt64
    }

    private var lock = os_unfair_lock_s()
    private var sampleRateStorage: Double
    private var storage: [Float]
    private var head: Int = 0
    private var count: Int = 0
    private var totalWritten: UInt64 = 0
    private var totalRead: UInt64 = 0
    private var overflowSamples: UInt64 = 0
    private var overflowEvents: UInt64 = 0
    private var unconsumedDrops: UInt64 = 0
    private var headHostTimeNs: UInt64 = 0
    private var hasTimestamp: Bool = false

    let capacity: Int

    init(capacity: Int, sampleRate: Double = 16_000) {
        let clampedCapacity = max(1, capacity)
        let clampedRate = (sampleRate.isFinite && sampleRate > 0) ? sampleRate : 16_000
        self.capacity = clampedCapacity
        self.sampleRateStorage = clampedRate
        self.storage = [Float](repeating: 0, count: clampedCapacity)
    }

    var sampleRate: Double {
        os_unfair_lock_lock(&lock)
        defer { os_unfair_lock_unlock(&lock) }
        return sampleRateStorage
    }

    var availableCount: Int {
        os_unfair_lock_lock(&lock)
        defer { os_unfair_lock_unlock(&lock) }
        return count
    }

    /// Updates the sample rate used for host-time advancement without reallocating storage.
    func updateSampleRate(_ newRate: Double) {
        guard newRate.isFinite, newRate > 0 else { return }
        os_unfair_lock_lock(&lock)
        defer { os_unfair_lock_unlock(&lock) }
        sampleRateStorage = newRate
    }

    /// Writes samples into the ring buffer without allocating. If `samples.count` exceeds
    /// available space, the oldest unread samples are dropped and counted in overflow metrics.
    /// Returns the number of oldest samples dropped by this write.
    @discardableResult
    func push(_ samples: [Float], hostTimeNs: UInt64) -> Int {
        samples.withUnsafeBufferPointer { push($0, hostTimeNs: hostTimeNs) }
    }

    @discardableResult
    func push(_ buffer: UnsafeBufferPointer<Float>, hostTimeNs: UInt64) -> Int {
        guard let base = buffer.baseAddress, !buffer.isEmpty else { return 0 }

        os_unfair_lock_lock(&lock)
        defer { os_unfair_lock_unlock(&lock) }

        let nsPerSample = 1_000_000_000.0 / sampleRateStorage
        var src = base
        var remaining = buffer.count
        var chunkStartHostTime = hostTimeNs
        var dropped = 0

        if remaining > capacity {
            let skip = remaining - capacity
            src = src.advanced(by: skip)
            remaining = capacity
            let skipNs = (Double(skip) * nsPerSample).rounded()
            if skipNs.isFinite, skipNs > 0 {
                chunkStartHostTime = hostTimeNs &+ UInt64(skipNs)
            }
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
                    let overflowNs = (Double(overflow) * nsPerSample).rounded()
                    if overflowNs.isFinite, overflowNs > 0 {
                        headHostTimeNs = headHostTimeNs &+ UInt64(overflowNs)
                    }
                }
            }
            if count == 0 {
                head = 0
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
    func pop(maxCount: Int? = nil) -> PopResult? {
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
        let currentRate = sampleRateStorage
        unconsumedDrops = 0

        head = (head + toRead) % capacity
        count -= toRead
        totalRead &+= UInt64(toRead)
        if count > 0 {
            let advanceNs = (Double(toRead) * (1_000_000_000.0 / currentRate)).rounded()
            if advanceNs.isFinite, advanceNs > 0 {
                headHostTimeNs = headHostTimeNs &+ UInt64(advanceNs)
            }
        } else {
            head = 0
            hasTimestamp = false
        }

        return PopResult(
            samples: out,
            startHostTimeNs: startHostTime,
            sampleRate: currentRate,
            droppedBeforeThisPop: dropped
        )
    }

    /// Empties queued samples and resets timestamp tracking. Cumulative write/read/overflow
    /// counters are preserved for session diagnostics.
    func clear() {
        os_unfair_lock_lock(&lock)
        defer { os_unfair_lock_unlock(&lock) }
        head = 0
        count = 0
        headHostTimeNs = 0
        hasTimestamp = false
        unconsumedDrops = 0
    }

    func stats() -> Stats {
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
