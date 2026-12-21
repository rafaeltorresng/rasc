import Foundation

/// Fast detector for macOS Screen & System Audio Recording permission denial.
///
/// Core Audio returns all-zero buffers instead of an error when permission is denied.
/// This detector only triggers before any real non-zero system audio buffer has been seen
/// in the session, so muted remote participants mid-call never cause false alerts.
struct MeetingSilentTapDetector: Sendable, Equatable {
    static let defaultAlertThresholdSeconds: Double = 6.0

    let alertThresholdSeconds: Double
    private(set) var continuousSilentSeconds: Double = 0
    private(set) var didTriggerAlert: Bool = false
    private(set) var hasSeenNonZeroBuffer: Bool = false
    private(set) var zeroFilledBufferCount: UInt64 = 0
    /// True while no real audio has ever arrived and the default output device is actively
    /// playing while the tap delivers zero/near-zero buffers.
    private(set) var isOutputRunningWhileZero: Bool = false

    init(alertThresholdSeconds: Double = Self.defaultAlertThresholdSeconds) {
        self.alertThresholdSeconds = max(0.1, alertThresholdSeconds)
    }

    /// Feeds one system-audio buffer observation.
    /// Returns `true` only on the transition where `didTriggerAlert` flips from `false` to `true`.
    @discardableResult
    mutating func observe(
        isSilent: Bool,
        durationSeconds: Double,
        isOutputRunningSomewhere: Bool
    ) -> Bool {
        if isSilent {
            zeroFilledBufferCount &+= 1
        } else {
            hasSeenNonZeroBuffer = true
            continuousSilentSeconds = 0
            isOutputRunningWhileZero = false
            didTriggerAlert = false
            return false
        }

        // Once real audio has arrived at least once, silence is normal (e.g. muted call).
        guard !hasSeenNonZeroBuffer else {
            continuousSilentSeconds = 0
            isOutputRunningWhileZero = false
            return false
        }

        guard isOutputRunningSomewhere, durationSeconds.isFinite, durationSeconds > 0 else {
            continuousSilentSeconds = 0
            isOutputRunningWhileZero = false
            return false
        }

        isOutputRunningWhileZero = true
        continuousSilentSeconds += durationSeconds
        if !didTriggerAlert && continuousSilentSeconds >= alertThresholdSeconds {
            didTriggerAlert = true
            return true
        }
        return false
    }

    static let permissionInstructions: String = """
    System audio has been silent while output audio is playing.
    Allow Rasc in System Settings → Privacy & Security → Screen & System Audio Recording, then try again.
    """
}
