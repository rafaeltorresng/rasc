import Foundation

/// Detects the macOS silent-tap condition caused by denied Screen & System Audio Recording
/// permission (Core Audio returns all-zero buffers instead of an error).
///
/// Only triggers if **no non-zero buffer has ever appeared since session start**.
/// Mid-call silence when remote participants are muted (after real audio was already seen)
/// will never trigger a false alert.
public struct SilentTapDetector: Sendable, Equatable {
    public let alertThresholdSeconds: Double
    public private(set) var continuousSilentSeconds: Double = 0
    public private(set) var didTriggerAlert: Bool = false
    public private(set) var hasSeenNonZeroBuffer: Bool = false
    public private(set) var zeroFilledBufferCount: UInt64 = 0

    public init(alertThresholdSeconds: Double = 60.0) {
        self.alertThresholdSeconds = max(0.1, alertThresholdSeconds)
    }

    /// Feeds one system-audio buffer observation.
    /// Returns `true` only on the transition where the silent-tap alert triggers.
    @discardableResult
    public mutating func observe(
        isSilent: Bool,
        durationSeconds: Double,
        isOutputRunningSomewhere: Bool
    ) -> Bool {
        if isSilent {
            zeroFilledBufferCount &+= 1
        } else {
            hasSeenNonZeroBuffer = true
            continuousSilentSeconds = 0
            return false
        }

        // Once real audio has been seen at least once, silence is normal (e.g., muted call).
        guard !hasSeenNonZeroBuffer else {
            continuousSilentSeconds = 0
            return false
        }

        guard isOutputRunningSomewhere, durationSeconds > 0 else {
            continuousSilentSeconds = 0
            return false
        }

        continuousSilentSeconds += durationSeconds
        if !didTriggerAlert && continuousSilentSeconds >= alertThresholdSeconds {
            didTriggerAlert = true
            return true
        }
        return false
    }

    public static let permissionInstructions: String = """
    [MeetingProbe] System audio has been silent for 60s while output audio is playing.
    macOS returns silence (not an error) when Screen & System Audio Recording is denied.
    To fix:
      1. Open System Settings → Privacy & Security → Screen & System Audio Recording.
      2. Enable Terminal (or the terminal app running MeetingProbe).
      3. Quit and rerun MeetingProbe.
    """
}
