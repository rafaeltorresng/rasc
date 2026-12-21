import Foundation
import SwiftUI

/// Debug-only gate for the shared notch surface prototype.
/// Debug and Release share the defaults domain `com.rafaeltorres.rasc`; Release always ignores this key.
enum NotchSurfaceFeatureFlag {
    static let defaultsKey = "debug.notchSurfaceEnabled"

    static func isEnabled(in defaults: UserDefaults = .standard) -> Bool {
        #if DEBUG
        return defaults.bool(forKey: defaultsKey)
        #else
        return false
        #endif
    }
}

/// Shared motion timings for the notch surface.
/// Every transition stays strictly within the 250 ms budget; Reduce Motion uses opacity cross-fade.
enum NotchSurfaceMotion {
    static let morphDuration: Double = 0.22
    static let reduceMotionFadeDuration: Double = 0.12

    static func animation(reduceMotion: Bool) -> Animation {
        reduceMotion
            ? .easeOut(duration: reduceMotionFadeDuration)
            : .easeOut(duration: morphDuration)
    }
}

/// Interactive callbacks kept separate from the Equatable display model so SwiftUI diffs cleanly.
struct NotchSurfaceActions {
    var onTapBody: (@MainActor () -> Void)?
    var onPrimaryAction: (@MainActor () -> Void)?
    var onDismiss: (@MainActor () -> Void)?
    var onHoverChanged: (@MainActor (Bool) -> Void)?

    static let none = Self()

    var hasInteractiveAction: Bool {
        onTapBody != nil || onPrimaryAction != nil
    }

    init(
        onTapBody: (@MainActor () -> Void)? = nil,
        onPrimaryAction: (@MainActor () -> Void)? = nil,
        onDismiss: (@MainActor () -> Void)? = nil,
        onHoverChanged: (@MainActor (Bool) -> Void)? = nil
    ) {
        self.onTapBody = onTapBody
        self.onPrimaryAction = onPrimaryAction
        self.onDismiss = onDismiss
        self.onHoverChanged = onHoverChanged
    }
}

/// Equatable display model for Voice to Scratchpad, Dictate, and Meeting Notes transient states.
enum NotchSurfaceDisplayState: Equatable, Sendable {
    case idle
    case listening(
        modeLabel: String,
        elapsedSeconds: Int,
        level: Double,
        liveText: String?,
        isSecureInput: Bool,
        timeLimitWarningSeconds: Int? = nil
    )
    case transcribing(elapsedSeconds: Int, statusLabel: String = "Transcribing")
    case confirmation(label: String)
    case error(message: String, actionTitle: String?)
    case meetingCompact(
        elapsedSeconds: Int,
        youLevel: Double = 0,
        othersLevel: Double = 0,
        isMutedOrSilentWarning: Bool
    )
    case meetingExpanded(
        elapsedSeconds: Int,
        youLevel: Double = 0,
        othersLevel: Double = 0,
        lastSpeakerLabel: String?,
        lastLine: String?,
        warningText: String?
    )

    static let levelQuantizationStep: Double = 0.05

    /// Quantizes normalized audio levels to `step` increments to suppress redundant UI/panel updates.
    static func quantizeLevel(_ level: Double, step: Double = levelQuantizationStep) -> Double {
        let clamped = min(1, max(0, level))
        guard step > 0 else { return clamped }
        let quantized = (clamped / step).rounded() * step
        return min(1, max(0, quantized))
    }

    var isIdle: Bool {
        if case .idle = self { return true }
        return false
    }

    /// Single source of truth for Secure Input redaction: live text is strictly hidden
    /// whenever Secure Input is enabled or when the text is blank.
    var visibleLiveText: String? {
        guard case let .listening(_, _, _, liveText, isSecureInput, _) = self else {
            return nil
        }
        guard !isSecureInput, let raw = liveText?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }
        return raw
    }

    var isMeetingState: Bool {
        switch self {
        case .meetingCompact, .meetingExpanded:
            return true
        default:
            return false
        }
    }

    /// Expands a compact Meeting state into its hover-expanded counterpart without losing state.
    func expandedForMeetingHover(
        isHovered: Bool,
        lastSpeakerLabel: String? = nil,
        lastLine: String? = nil,
        warningText: String? = nil
    ) -> NotchSurfaceDisplayState {
        guard isHovered,
              case let .meetingCompact(elapsedSeconds, youLevel, othersLevel, isMutedOrSilentWarning) = self
        else {
            return self
        }
        let resolvedWarning = warningText ?? (isMutedOrSilentWarning ? "Others aren't being recorded" : nil)
        return .meetingExpanded(
            elapsedSeconds: elapsedSeconds,
            youLevel: youLevel,
            othersLevel: othersLevel,
            lastSpeakerLabel: lastSpeakerLabel,
            lastLine: lastLine,
            warningText: resolvedWarning
        )
    }

    var layoutKind: NotchSurfaceLayoutKind {
        switch self {
        case .idle:
            return .idle
        case .listening:
            return visibleLiveText != nil ? .listeningWithLiveText : .listening
        case .transcribing:
            return .transcribing
        case .confirmation:
            return .confirmation
        case .error:
            return .error
        case .meetingCompact:
            return .meetingCompact
        case .meetingExpanded:
            return .meetingExpanded
        }
    }

    var accessibilityLabel: String {
        switch self {
        case .idle:
            return ""
        case let .listening(modeLabel, _, _, _, isSecureInput, _):
            return isSecureInput ? "\(modeLabel), secure input active" : modeLabel
        case let .transcribing(_, statusLabel):
            return statusLabel
        case let .confirmation(label):
            return label
        case let .error(message, _):
            return message
        case let .meetingCompact(_, _, _, isMutedOrSilentWarning):
            return isMutedOrSilentWarning ? "Meeting Notes recording, warning" : "Meeting Notes recording"
        case .meetingExpanded:
            return "Meeting Notes recording"
        }
    }

    var accessibilityValue: String {
        switch self {
        case .idle:
            return ""
        case let .listening(_, elapsedSeconds, _, _, isSecureInput, warningSeconds):
            let duration = if let warningSeconds {
                "\(max(0, warningSeconds)) seconds remaining"
            } else {
                Self.spokenDuration(elapsedSeconds)
            }
            if isSecureInput {
                return "\(duration), live text hidden"
            }
            return duration
        case let .transcribing(elapsedSeconds, _):
            return elapsedSeconds > 0 ? Self.spokenDuration(elapsedSeconds) : ""
        case .confirmation:
            return ""
        case let .error(_, actionTitle):
            return actionTitle.map { "Action available: \($0)" } ?? ""
        case let .meetingCompact(elapsedSeconds, _, _, isMutedOrSilentWarning):
            let duration = Self.spokenDuration(elapsedSeconds)
            return isMutedOrSilentWarning ? "\(duration), others aren't being recorded" : duration
        case let .meetingExpanded(elapsedSeconds, _, _, lastSpeakerLabel, lastLine, warningText):
            var parts = [Self.spokenDuration(elapsedSeconds)]
            if let warningText, !warningText.isEmpty {
                parts.append(warningText)
            }
            if let lastLine, !lastLine.isEmpty {
                if let lastSpeakerLabel, !lastSpeakerLabel.isEmpty {
                    parts.append("\(lastSpeakerLabel): \(lastLine)")
                } else {
                    parts.append(lastLine)
                }
            }
            return parts.joined(separator: ", ")
        }
    }

    static func formattedElapsed(_ seconds: Int) -> String {
        let clamped = max(0, seconds)
        let hours = clamped / 3600
        let minutes = (clamped % 3600) / 60
        let secs = clamped % 60
        if hours > 0 {
            return "\(hours):\(String(format: "%02d", minutes)):\(String(format: "%02d", secs))"
        }
        return "\(minutes):\(String(format: "%02d", secs))"
    }

    private static func spokenDuration(_ seconds: Int) -> String {
        let clamped = max(0, seconds)
        let hours = clamped / 3600
        let minutes = (clamped % 3600) / 60
        let secs = clamped % 60
        if hours > 0 {
            return "\(hours) hours \(minutes) minutes"
        }
        if minutes > 0 {
            return "\(minutes) minutes \(secs) seconds"
        }
        return "\(secs) seconds"
    }
}

/// Public presentation contract for transient Dictate, Voice to Scratchpad, and Meeting Notes states.
enum NotchSurfacePresentation {
    case idle
    case listening(
        modeLabel: String,
        elapsed: TimeInterval,
        level: Double,
        liveText: String?,
        isSecureInput: Bool
    )
    case transcribing(elapsed: TimeInterval)
    case confirmation(label: String)
    case error(
        message: String,
        actionTitle: String?,
        action: (@MainActor () -> Void)?
    )
    case meetingCompact(
        elapsed: TimeInterval,
        youLevel: Double = 0,
        othersLevel: Double = 0,
        isMutedOrSilentWarning: Bool,
        onOpenNote: (@MainActor () -> Void)?,
        onStop: (@MainActor () -> Void)?
    )
    case meetingExpanded(
        elapsed: TimeInterval,
        youLevel: Double = 0,
        othersLevel: Double = 0,
        lastSpeaker: String?,
        lastLine: String?,
        warningText: String?,
        onOpenNote: (@MainActor () -> Void)?,
        onStop: (@MainActor () -> Void)?
    )

    func extract() -> (displayState: NotchSurfaceDisplayState, actions: NotchSurfaceActions) {
        switch self {
        case .idle:
            return (.idle, .none)
        case let .listening(modeLabel, elapsed, level, liveText, isSecureInput):
            let sanitizedLiveText = isSecureInput ? nil : liveText
            return (
                .listening(
                    modeLabel: modeLabel,
                    elapsedSeconds: max(0, Int(elapsed.rounded(.down))),
                    level: NotchSurfaceDisplayState.quantizeLevel(level),
                    liveText: sanitizedLiveText,
                    isSecureInput: isSecureInput,
                    timeLimitWarningSeconds: nil
                ),
                .none
            )
        case let .transcribing(elapsed):
            return (
                .transcribing(
                    elapsedSeconds: max(0, Int(elapsed.rounded(.down))),
                    statusLabel: "Transcribing"
                ),
                .none
            )
        case let .confirmation(label):
            return (.confirmation(label: label), .none)
        case let .error(message, actionTitle, action):
            return (
                .error(message: message, actionTitle: actionTitle),
                NotchSurfaceActions(onPrimaryAction: action)
            )
        case let .meetingCompact(elapsed, youLevel, othersLevel, isMutedOrSilentWarning, onOpenNote, onStop):
            return (
                .meetingCompact(
                    elapsedSeconds: max(0, Int(elapsed.rounded(.down))),
                    youLevel: NotchSurfaceDisplayState.quantizeLevel(youLevel),
                    othersLevel: NotchSurfaceDisplayState.quantizeLevel(othersLevel),
                    isMutedOrSilentWarning: isMutedOrSilentWarning
                ),
                NotchSurfaceActions(
                    onTapBody: onOpenNote,
                    onPrimaryAction: onStop
                )
            )
        case let .meetingExpanded(elapsed, youLevel, othersLevel, lastSpeaker, lastLine, warningText, onOpenNote, onStop):
            let trimmedSpeaker = lastSpeaker?.trimmingCharacters(in: .whitespacesAndNewlines)
            let trimmedLine = lastLine?.trimmingCharacters(in: .whitespacesAndNewlines)
            let trimmedWarning = warningText?.trimmingCharacters(in: .whitespacesAndNewlines)
            return (
                .meetingExpanded(
                    elapsedSeconds: max(0, Int(elapsed.rounded(.down))),
                    youLevel: NotchSurfaceDisplayState.quantizeLevel(youLevel),
                    othersLevel: NotchSurfaceDisplayState.quantizeLevel(othersLevel),
                    lastSpeakerLabel: (trimmedSpeaker?.isEmpty == false) ? trimmedSpeaker : nil,
                    lastLine: (trimmedLine?.isEmpty == false) ? trimmedLine : nil,
                    warningText: (trimmedWarning?.isEmpty == false) ? trimmedWarning : nil
                ),
                NotchSurfaceActions(
                    onTapBody: onOpenNote,
                    onPrimaryAction: onStop
                )
            )
        }
    }
}

/// Pure mapper from VoiceCapture HUD state to the shared notch display state.
/// Reuses `VoiceHUDPresentation` so titles and actions match `VoiceStatusView` without duplication.
enum NotchSurfaceVoiceMapper {
    static func normalizedLevel(fromRMS rms: Float) -> Double {
        let raw = Double((20 * log10(max(rms, 0.00001)) + 56) / 40)
        return NotchSurfaceDisplayState.quantizeLevel(raw)
    }

    static func displayState(
        phase: VoiceCapture.Phase,
        intent: VoiceCaptureIntent,
        elapsedSeconds: Int,
        inputLevelRMS: Float,
        livePartial: String,
        isSecureInput: Bool,
        timeLimitWarningSeconds: Int?,
        isConfirmingCancel: Bool,
        confirmCancelDurationSeconds: Int,
        interruptionReason: VoiceCaptureInterruptionReason,
        lastFallbackReason: VoiceTextInsertion.Reason?,
        hasAccessibilityAccess: Bool,
        fallbackNeedsCopy: Bool,
        accessibilitySetupGuidance: Bool,
        canRetryAudio: Bool,
        awaitingMicrophonePermission: Bool
    ) -> NotchSurfaceDisplayState {
        let showsConfirmation = VoiceHUDPresentation.showsConfirmation(
            phase: phase,
            isConfirmingCancel: isConfirmingCancel
        )
        let title = VoiceHUDPresentation.title(
            phase: phase,
            intent: intent,
            showsConfirmation: showsConfirmation,
            confirmCancelDurationSeconds: confirmCancelDurationSeconds,
            interruptionReason: interruptionReason,
            lastFallbackReason: lastFallbackReason,
            hasAccessibilityAccess: hasAccessibilityAccess,
            fallbackNeedsCopy: fallbackNeedsCopy,
            accessibilitySetupGuidance: accessibilitySetupGuidance,
            awaitingMicrophonePermission: awaitingMicrophonePermission
        )
        let primaryAction = VoiceHUDPresentation.primaryAction(
            phase: phase,
            showsConfirmation: showsConfirmation,
            lastFallbackReason: lastFallbackReason,
            hasAccessibilityAccess: hasAccessibilityAccess,
            fallbackNeedsCopy: fallbackNeedsCopy,
            accessibilitySetupGuidance: accessibilitySetupGuidance,
            canRetryAudio: canRetryAudio
        )

        if showsConfirmation {
            return .error(message: title, actionTitle: primaryAction?.title)
        }

        switch phase {
        case .idle, .stopping:
            return .idle
        case .checking where awaitingMicrophonePermission:
            return .error(message: title, actionTitle: nil)
        case .checking, .starting:
            return .transcribing(elapsedSeconds: 0, statusLabel: title)
        case .listening:
            let rawLive = livePartial.trimmingCharacters(in: .whitespacesAndNewlines)
            return .listening(
                modeLabel: title,
                elapsedSeconds: max(0, elapsedSeconds),
                level: normalizedLevel(fromRMS: inputLevelRMS),
                liveText: isSecureInput || rawLive.isEmpty ? nil : rawLive,
                isSecureInput: isSecureInput,
                timeLimitWarningSeconds: timeLimitWarningSeconds
            )
        case .finishing, .waitingForModel, .transcribing:
            return .transcribing(elapsedSeconds: max(0, elapsedSeconds), statusLabel: title)
        case .saving, .opening:
            return .transcribing(elapsedSeconds: 0, statusLabel: title)
        case .ready, .copied, .inserted, .insertedAndCopied:
            return .confirmation(label: title)
        case .copiedFallback, .issue:
            return .error(message: title, actionTitle: primaryAction?.title)
        }
    }
}
