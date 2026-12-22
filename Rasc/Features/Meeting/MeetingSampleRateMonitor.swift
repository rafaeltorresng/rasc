import Foundation

/// Estimates the real sample rate delivered by a Core Audio IOProc from host timestamps.
///
/// Bluetooth headsets can renegotiate rate (e.g. 48 → 24/16 kHz) when a call opens their
/// microphone, leaving the aggregate device's nominal sample rate out of sync with the
/// actual frames delivered. This monitor accumulates `(frames, hostTimeNs)` across fixed
/// windows, snaps to standard rates, and emits a `RateChange` only after consecutive
/// agreeing windows deviate by more than `deviationThreshold`.
struct MeetingSampleRateMonitor: Sendable, Equatable {
    struct RateChange: Sendable, Equatable {
        let from: Double
        let to: Double
    }

    static let standardRates: [Double] = [
        8_000, 16_000, 22_050, 24_000, 32_000, 44_100, 48_000, 96_000
    ]

    let windowDurationSeconds: Double
    let deviationThreshold: Double
    let snapTolerance: Double
    let requiredConsecutiveWindows: Int

    private(set) var activeSampleRate: Double
    private(set) var lastMeasuredSampleRate: Double = 0
    private(set) var rateChangeCount: UInt64 = 0

    private var windowStartNs: UInt64 = 0
    private var windowFrames: Int = 0
    private var pendingCandidateRate: Double?
    private var consecutiveMismatchWindows: Int = 0

    init(
        initialSampleRate: Double,
        windowDurationSeconds: Double = 1.0,
        deviationThreshold: Double = 0.03,
        snapTolerance: Double = 0.05,
        requiredConsecutiveWindows: Int = 2
    ) {
        self.activeSampleRate = (initialSampleRate.isFinite && initialSampleRate > 0) ? initialSampleRate : 48_000
        self.windowDurationSeconds = max(0.25, windowDurationSeconds)
        self.deviationThreshold = max(0.005, deviationThreshold)
        self.snapTolerance = max(0.01, snapTolerance)
        self.requiredConsecutiveWindows = max(1, requiredConsecutiveWindows)
    }

    /// Resets window accumulation and mismatch tracking for a newly attached device/rate.
    /// Preserves `rateChangeCount` for session-level diagnostics.
    mutating func reset(activeSampleRate: Double) {
        self.activeSampleRate = (activeSampleRate.isFinite && activeSampleRate > 0) ? activeSampleRate : 48_000
        windowStartNs = 0
        windowFrames = 0
        pendingCandidateRate = nil
        consecutiveMismatchWindows = 0
    }

    /// Observes one IOProc callback with `frames` delivered at `hostTimeNs`.
    /// Returns a `RateChange` only when `requiredConsecutiveWindows` consecutive windows
    /// agree on a standard rate that deviates from `activeSampleRate` by more than `deviationThreshold`.
    @discardableResult
    mutating func observe(frames: Int, hostTimeNs: UInt64) -> RateChange? {
        guard frames > 0, hostTimeNs > 0 else { return nil }

        if windowStartNs == 0 || hostTimeNs < windowStartNs {
            windowStartNs = hostTimeNs
            windowFrames = 0
            return nil
        }

        windowFrames += frames
        let elapsedSeconds = Double(hostTimeNs - windowStartNs) / 1_000_000_000.0
        guard elapsedSeconds >= windowDurationSeconds else { return nil }

        let measured = Double(windowFrames) / elapsedSeconds
        windowStartNs = hostTimeNs
        windowFrames = 0

        guard measured.isFinite,
              let snapped = Self.standardRates.min(by: { abs($0 - measured) < abs($1 - measured) }),
              abs(snapped - measured) / snapped < snapTolerance else {
            return nil
        }

        lastMeasuredSampleRate = snapped

        guard abs(snapped - activeSampleRate) / activeSampleRate > deviationThreshold else {
            pendingCandidateRate = nil
            consecutiveMismatchWindows = 0
            return nil
        }

        if pendingCandidateRate == snapped {
            consecutiveMismatchWindows += 1
        } else {
            pendingCandidateRate = snapped
            consecutiveMismatchWindows = 1
        }

        guard consecutiveMismatchWindows >= requiredConsecutiveWindows else {
            return nil
        }

        let change = RateChange(from: activeSampleRate, to: snapped)
        activeSampleRate = snapped
        pendingCandidateRate = nil
        consecutiveMismatchWindows = 0
        rateChangeCount &+= 1
        return change
    }
}
