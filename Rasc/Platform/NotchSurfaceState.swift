import Foundation
import SwiftUI

/// Shared motion timings for the notch surface.
/// Every transition stays strictly within the 250 ms budget; Reduce Motion fades in place.
enum NotchSurfaceMotion {
    static let morphDuration: Double = 0.25
    /// Reduce Motion: the surface fades in place instead of growing.
    static let fadeDuration: Double = 0.12
    static let reduceMotionFadeDuration: Double = 0.12
    /// When the spring has visibly settled and the panel can shrink to the silhouette.
    static let settleDuration: Double = 0.42
    /// A pointer crossing the menu bar must not open the controls.
    static let hoverOpenDelay: Double = 0.10
    static let hoverCloseDelay: Double = 0.22

    static func animation(reduceMotion: Bool) -> Animation {
        reduceMotion
            ? .easeOut(duration: reduceMotionFadeDuration)
            // No bounce: the window ends where the shape ends, so an overshoot would be cut flat.
            : .spring(duration: morphDuration, bounce: 0)
    }

    /// What leaves is gone before what arrives shows, so two labels are never read on top of each other.
    @MainActor static let swap = AnyTransition.asymmetric(
        insertion: .opacity.animation(.easeOut(duration: 0.14).delay(0.045)),
        removal: .opacity.animation(.easeOut(duration: 0.06))
    )
}

/// Interactive callbacks kept separate from the Equatable display model so SwiftUI diffs cleanly.
struct NotchSurfaceActions {
    var onTapBody: (@MainActor () -> Void)?
    var onPrimaryAction: (@MainActor () -> Void)?
    var onSecondaryAction: (@MainActor () -> Void)?
    /// Runs when the warning line itself is clicked, e.g. to open System Settings.
    var onWarningAction: (@MainActor () -> Void)?
    var onDismiss: (@MainActor () -> Void)?
    var onHoverChanged: (@MainActor (Bool) -> Void)?

    static let none = Self()

    var hasInteractiveAction: Bool {
        onTapBody != nil || onPrimaryAction != nil
    }

    init(
        onTapBody: (@MainActor () -> Void)? = nil,
        onPrimaryAction: (@MainActor () -> Void)? = nil,
        onSecondaryAction: (@MainActor () -> Void)? = nil,
        onWarningAction: (@MainActor () -> Void)? = nil,
        onDismiss: (@MainActor () -> Void)? = nil,
        onHoverChanged: (@MainActor (Bool) -> Void)? = nil
    ) {
        self.onTapBody = onTapBody
        self.onPrimaryAction = onPrimaryAction
        self.onSecondaryAction = onSecondaryAction
        self.onWarningAction = onWarningAction
        self.onDismiss = onDismiss
        self.onHoverChanged = onHoverChanged
    }
}

/// Equatable display model for Voice to Scratchpad, Dictate, and Meeting transient states.
enum NotchSurfaceDisplayState: Equatable, Sendable {
    case idle
    /// The microphone is not open yet. The clock appears only once it is.
    case preparing(statusLabel: String)
    case listening(
        modeLabel: String,
        elapsedSeconds: Int,
        level: Double,
        liveText: String?,
        isSecureInput: Bool,
        timeLimitWarningSeconds: Int? = nil
    )
    case transcribing(elapsedSeconds: Int, statusLabel: String = String(localized: "Transcribing"))
    case confirmation(label: String)
    case error(message: String, actionTitle: String?, secondaryTitle: String? = nil)
    /// A question about a call: two short lines and two answers.
    case callPrompt(title: String, detail: String, decline: String, accept: String)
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

    /// Text beside the notch that decides how wide the wings must be.
    var trailingLabel: String? {
        switch self {
        case let .transcribing(_, statusLabel): return Self.wingLabel(statusLabel)
        case let .confirmation(label): return label
        default: return nil
        }
    }

    /// Which piece of content is on screen, without the ticking numbers inside it.
    var contentKey: String {
        switch self {
        case .idle: "idle"
        case .preparing: "preparing"
        case .listening: visibleLiveText == nil ? "listening" : "words"
        case let .transcribing(_, label): "transcribing \(label)"
        case let .confirmation(label): "confirmation \(label)"
        case let .error(message, _, _): "error \(message)"
        case let .callPrompt(title, _, _, _): "prompt \(title)"
        case let .meetingCompact(_, _, _, warning): "meeting \(warning)"
        case let .meetingExpanded(_, _, _, _, line, warning): "meeting \(line ?? "") \(warning ?? "")"
        }
    }

    /// Keeps whole recent words that fit in `limit` characters, so live text never breaks mid-word.
    static func recentWords(of text: String, limit: Int) -> [String] {
        let words = text.split(whereSeparator: \.isWhitespace).map(String.init)
        var kept: [String] = []
        var length = 0
        for word in words.reversed() {
            guard kept.isEmpty || length + word.count + 1 <= limit else { break }
            kept.append(word)
            length += word.count + 1
        }
        kept.reverse()
        if kept.count < words.count, !kept.isEmpty { kept[0] = "…" + kept[0] }
        return kept
    }

    /// The settling ink already says "in progress", so the wing drops the ellipsis.
    static func wingLabel(_ label: String) -> String {
        label.hasSuffix("…") ? String(label.dropLast()) : label
    }

    /// States whose controls open when the pointer rests on the surface.
    func opensOnHover(with actions: NotchSurfaceActions) -> Bool {
        if case .meetingCompact = self { return true }
        return hasHoverControls(with: actions)
    }

    /// Voice states that offer Cancel, Finish, Dismiss or Open below the notch.
    func hasHoverControls(with actions: NotchSurfaceActions) -> Bool {
        switch self {
        case .listening: return actions.onPrimaryAction != nil
        case .preparing, .transcribing: return actions.onDismiss != nil
        case .confirmation: return actions.onTapBody != nil
        default: return false
        }
    }

    /// The filled button that hover brings out.
    var controlTitle: String? {
        switch self {
        case .listening: String(localized: "Finish", comment: "Button: finishes the recording")
        case .confirmation: String(localized: "Open", comment: "Button: opens the captured thought")
        default: nil
        }
    }

    /// Where the capsule's words start, counted from its mark.
    var capsuleLabelOffset: CGFloat {
        let metrics = NotchSurfaceMetrics.standard
        if case .confirmation = self { return metrics.checkWidth + 8 }
        return metrics.inkWidth + 12
    }

    /// Whether anything drawn, now or on hover, can be clicked.
    func isInteractive(with actions: NotchSurfaceActions) -> Bool {
        guard !isIdle else { return false }
        if actions.hasInteractiveAction || hasHoverControls(with: actions) { return true }
        if case .error(_, _, nil) = self { return actions.onDismiss != nil }
        return false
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
        let resolvedWarning = warningText ?? (isMutedOrSilentWarning ? String(localized: "Check the meeting") : nil)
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
        case .preparing:
            return .listening
        case .listening:
            return visibleLiveText != nil ? .listeningWithLiveText : .listening
        case .transcribing:
            return .transcribing
        case .confirmation:
            return .confirmation
        case .error:
            return .error
        case .callPrompt:
            return .callPrompt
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
            return isSecureInput ? String(localized: "\(modeLabel), secure input active") : modeLabel
        case let .preparing(statusLabel), let .transcribing(_, statusLabel):
            return statusLabel
        case let .confirmation(label):
            return label
        case let .error(message, _, _):
            return message
        case let .callPrompt(title, _, _, _):
            return title
        case let .meetingCompact(_, _, _, isMutedOrSilentWarning):
            return isMutedOrSilentWarning ? String(localized: "Transcribing meeting, warning") : String(localized: "Transcribing meeting")
        case .meetingExpanded:
            return String(localized: "Transcribing meeting")
        }
    }

    /// What VoiceOver reads for the surface: a paused or troubled meeting says which.
    func accessibilityValue(isMeetingPaused: Bool, meetingWarning: String?) -> String {
        switch self {
        case let .meetingCompact(elapsedSeconds, _, _, hasWarning):
            var parts = [Self.spokenDuration(elapsedSeconds)]
            if isMeetingPaused { parts.insert(MeetingCopy.paused, at: 0) }
            if hasWarning, let meetingWarning { parts.append(meetingWarning) }
            return parts.joined(separator: ", ")
        case .meetingExpanded:
            return isMeetingPaused ? "\(MeetingCopy.paused), \(accessibilityValue)" : accessibilityValue
        default:
            return accessibilityValue
        }
    }

    var accessibilityValue: String {
        switch self {
        case .idle, .preparing:
            return ""
        case let .listening(_, elapsedSeconds, _, _, isSecureInput, warningSeconds):
            let duration = if let warningSeconds {
                String(localized: "\(max(0, warningSeconds)) seconds remaining")
            } else {
                Self.spokenDuration(elapsedSeconds)
            }
            if isSecureInput {
                return String(localized: "\(duration), live text hidden")
            }
            return duration
        case let .transcribing(elapsedSeconds, _):
            return elapsedSeconds > 0 ? Self.spokenDuration(elapsedSeconds) : ""
        case .confirmation:
            return ""
        case let .error(_, actionTitle, secondaryTitle):
            let titles = [actionTitle, secondaryTitle].compactMap { $0 }
            return titles.isEmpty ? "" : String(localized: "Action available: \(titles.joined(separator: ", "))")
        case let .callPrompt(_, detail, _, _):
            return detail
        case let .meetingCompact(elapsedSeconds, _, _, _):
            return Self.spokenDuration(elapsedSeconds)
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

    static func remainingLabel(_ seconds: Int) -> String {
        String(localized: "\(max(0, seconds))s left", comment: "Seconds of recording left; s is the abbreviation for seconds")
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
        // Each unit is its own plural, so "1 minute" and its translations come out right.
        if hours > 0 {
            return "\(String(localized: "\(hours) hours")) \(String(localized: "\(minutes) minutes"))"
        }
        if minutes > 0 {
            return "\(String(localized: "\(minutes) minutes")) \(String(localized: "\(secs) seconds"))"
        }
        return String(localized: "\(secs) seconds")
    }
}

/// Public presentation contract for transient Dictate, Voice to Scratchpad, and Meeting states.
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
                    statusLabel: String(localized: "Transcribing")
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
        awaitingMicrophonePermission: Bool,
        modelDownloadPercent: Int? = nil,
        isStillReading: Bool = false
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
            awaitingMicrophonePermission: awaitingMicrophonePermission,
            modelDownloadPercent: modelDownloadPercent,
            canRetryAudio: canRetryAudio,
            isStillReading: isStillReading
        )
        let primaryAction = VoiceHUDPresentation.primaryAction(
            phase: phase,
            showsConfirmation: showsConfirmation,
            lastFallbackReason: lastFallbackReason,
            hasAccessibilityAccess: hasAccessibilityAccess,
            fallbackNeedsCopy: fallbackNeedsCopy,
            accessibilitySetupGuidance: accessibilitySetupGuidance,
            canRetryAudio: canRetryAudio,
            isDownloadingModel: modelDownloadPercent != nil
        )

        if showsConfirmation {
            return .error(message: title, actionTitle: primaryAction?.title, secondaryTitle: VoiceHUDPresentation.keepTitle(phase: phase))
        }

        switch phase {
        case .idle, .stopping:
            return .idle
        case .checking where awaitingMicrophonePermission:
            return .error(message: title, actionTitle: nil)
        case .checking, .starting:
            return .preparing(statusLabel: title)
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
