import Foundation
import SwiftUI

/// Debug-only gate for the shared notch surface prototype.
/// Release builds never activate it and preserve existing capsule behavior unchanged.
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

/// Equatable display model shared across Voice to Scratchpad, Dictate, and Meeting Notes.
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
    case meetingCompact(elapsedSeconds: Int, isMutedOrSilentWarning: Bool)
    case meetingExpanded(
        elapsedSeconds: Int,
        lastSpeaker: String?,
        lastLine: String?,
        warningText: String?
    )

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
        case let .meetingCompact(_, isMutedOrSilentWarning):
            return isMutedOrSilentWarning
                ? "Meeting Notes recording, audio warning"
                : "Meeting Notes recording"
        case let .meetingExpanded(_, _, _, warningText):
            return warningText != nil
                ? "Meeting Notes recording, audio warning"
                : "Meeting Notes recording"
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
        case let .meetingCompact(elapsedSeconds, isMutedOrSilentWarning):
            let duration = Self.spokenDuration(elapsedSeconds)
            return isMutedOrSilentWarning ? "\(duration), check system audio" : duration
        case let .meetingExpanded(elapsedSeconds, lastSpeaker, lastLine, warningText):
            let duration = Self.spokenDuration(elapsedSeconds)
            if let warningText, !warningText.isEmpty {
                return "\(duration), \(warningText)"
            }
            if let line = lastLine?.trimmingCharacters(in: .whitespacesAndNewlines), !line.isEmpty {
                if let speaker = lastSpeaker?.trimmingCharacters(in: .whitespacesAndNewlines), !speaker.isEmpty {
                    return "\(duration), \(speaker): \(line)"
                }
                return "\(duration), \(line)"
            }
            return duration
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

/// Public presentation contract shared by Dictate, Voice to Scratchpad, and Meeting Notes (W4).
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
        isMutedOrSilentWarning: Bool,
        onOpenNote: (@MainActor () -> Void)?,
        onStop: (@MainActor () -> Void)?
    )
    case meetingExpanded(
        elapsed: TimeInterval,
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
            let clampedLevel = min(1, max(0, level))
            return (
                .listening(
                    modeLabel: modeLabel,
                    elapsedSeconds: max(0, Int(elapsed.rounded(.down))),
                    level: clampedLevel,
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
        case let .meetingCompact(elapsed, isMutedOrSilentWarning, onOpenNote, onStop):
            return (
                .meetingCompact(
                    elapsedSeconds: max(0, Int(elapsed.rounded(.down))),
                    isMutedOrSilentWarning: isMutedOrSilentWarning
                ),
                NotchSurfaceActions(
                    onTapBody: onOpenNote,
                    onPrimaryAction: onStop
                )
            )
        case let .meetingExpanded(elapsed, lastSpeaker, lastLine, warningText, onOpenNote, onStop):
            return (
                .meetingExpanded(
                    elapsedSeconds: max(0, Int(elapsed.rounded(.down))),
                    lastSpeaker: lastSpeaker,
                    lastLine: lastLine,
                    warningText: warningText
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
enum NotchSurfaceVoiceMapper {
    static func normalizedLevel(fromRMS rms: Float) -> Double {
        min(1, max(0, Double((20 * log10(max(rms, 0.00001)) + 56) / 40)))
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
        if isConfirmingCancel {
            switch phase {
            case .listening, .finishing, .waitingForModel, .transcribing:
                let duration = NotchSurfaceDisplayState.formattedElapsed(confirmCancelDurationSeconds)
                return .error(
                    message: "Discard \(duration) recording?",
                    actionTitle: "Discard"
                )
            default:
                break
            }
        }

        let reachedLimit = interruptionReason == .timeLimit
        switch phase {
        case .idle, .stopping:
            return .idle
        case .checking where awaitingMicrophonePermission:
            return .error(message: "Allow microphone access", actionTitle: nil)
        case .checking, .starting:
            return .transcribing(elapsedSeconds: 0, statusLabel: "Getting ready")
        case .listening:
            let modeLabel = intent == .dictate ? "Dictating" : "Listening"
            let rawLive = livePartial.trimmingCharacters(in: .whitespacesAndNewlines)
            return .listening(
                modeLabel: modeLabel,
                elapsedSeconds: max(0, elapsedSeconds),
                level: normalizedLevel(fromRMS: inputLevelRMS),
                liveText: isSecureInput || rawLive.isEmpty ? nil : rawLive,
                isSecureInput: isSecureInput,
                timeLimitWarningSeconds: timeLimitWarningSeconds
            )
        case .finishing:
            return .transcribing(elapsedSeconds: max(0, elapsedSeconds), statusLabel: "Finishing")
        case .waitingForModel:
            return .transcribing(elapsedSeconds: max(0, elapsedSeconds), statusLabel: "Preparing speech")
        case .transcribing:
            return .transcribing(elapsedSeconds: max(0, elapsedSeconds), statusLabel: "Transcribing")
        case .saving:
            return .transcribing(elapsedSeconds: 0, statusLabel: "Saving")
        case .opening:
            return .transcribing(elapsedSeconds: 0, statusLabel: "Opening")
        case .ready:
            return .confirmation(label: reachedLimit ? "Saved (5m)" : "Saved")
        case .copied:
            return .confirmation(label: reachedLimit ? "Copied (5m)" : "Copied")
        case .inserted:
            return .confirmation(label: reachedLimit ? "Inserted (5m)" : "Inserted")
        case .insertedAndCopied:
            return .confirmation(label: reachedLimit ? "Inserted (5m)" : "Inserted & copied")
        case .copiedFallback:
            let showsAccessibility = VoiceFallbackPresentation.showsAccessibilityAction(
                reason: lastFallbackReason,
                hasAccessibilityAccess: hasAccessibilityAccess
            )
            if fallbackNeedsCopy {
                return .error(message: "Text ready — clipboard kept", actionTitle: "Copy")
            }
            let message = VoiceFallbackPresentation.fallbackTitle(
                reason: lastFallbackReason,
                hasAccessibilityAccess: hasAccessibilityAccess,
                reachedLimit: reachedLimit,
                needsManualGrant: accessibilitySetupGuidance
            )
            if showsAccessibility {
                return .error(
                    message: message,
                    actionTitle: accessibilitySetupGuidance ? "Settings…" : "Allow…"
                )
            }
            return .error(message: message, actionTitle: nil)
        case .issue(let issue):
            switch issue {
            case .permission:
                return .error(message: "Microphone access needed", actionTitle: "Settings…")
            case .microphone:
                return .error(message: "Microphone unavailable", actionTitle: "Retry")
            case .noSpeech:
                return .error(message: "No speech heard", actionTitle: nil)
            case .modelUnavailable:
                return .error(message: "Speech model unavailable", actionTitle: "Retry")
            case .modelTimeout:
                return .error(message: "Speech is taking too long", actionTitle: "Retry")
            case .lowDiskSpace:
                return .error(message: "Free up disk space", actionTitle: canRetryAudio ? "Retry" : nil)
            case .transcription:
                return .error(message: "Couldn’t transcribe", actionTitle: "Retry")
            case .persistence:
                return .error(message: "Couldn’t save thought", actionTitle: "Retry save")
            case .blocked:
                return .error(message: "Close the open dialog", actionTitle: nil)
            case .secureInputBlocked:
                return .error(message: "Secure field active", actionTitle: nil)
            }
        }
    }
}
