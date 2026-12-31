import RascCore
import AppKit
import Combine
import SwiftUI

/// Presentation rules for insertion fallbacks. Kept pure so the honesty of the
/// capsule copy and the visibility of the Accessibility action can be tested
/// without rendering the HUD.
enum VoiceFallbackPresentation {
    static func showsAccessibilityAction(
        reason: VoiceTextInsertion.Reason?,
        hasAccessibilityAccess: Bool
    ) -> Bool {
        reason == .noAccessibilityPermission && !hasAccessibilityAccess
    }

    static func fallbackTitle(
        reason: VoiceTextInsertion.Reason?,
        hasAccessibilityAccess: Bool,
        reachedLimit: Bool,
        needsManualGrant: Bool = false
    ) -> String {
        if showsAccessibilityAction(reason: reason, hasAccessibilityAccess: hasAccessibilityAccess) {
            return needsManualGrant ? String(localized: "Enable Rasc in Accessibility") : String(localized: "Accessibility needed — copied")
        }
        let detail: String? = switch reason {
        case .noFocusedTextField: String(localized: "No field focused — copied")
        case .insertionFailed: String(localized: "Can't insert here — copied")
        case .deliveryUnconfirmed: String(localized: "Check field — copied")
        case .noTargetApplication: String(localized: "No target app — copied")
        case .targetNotResponding: String(localized: "App not responding — copied")
        case .noAccessibilityPermission, .emptyText, .secureInput, .none: nil
        }
        if let detail {
            return detail
        }
        return reachedLimit ? String(localized: "30 min limit — ⌘V to paste") : String(localized: "Copied — press ⌘V")
    }
}

/// Shared title, confirmation, and primary-action rules for Voice HUD surfaces
/// (`VoiceStatusView` and `NotchSurfaceView`).
enum VoiceHUDPresentation {
    struct PrimaryAction: Equatable, Sendable {
        enum Kind: Equatable, Sendable {
            case open
            case discard
            case copyClipboard
            case openAccessibilitySettings
            case requestAccessibility
            case openMicrophoneSettings
            case setUpSpeech
            case retry
            case retrySave
            case tryAgain
        }

        let title: String
        let accessibilityLabel: String
        let kind: Kind
        let isProminent: Bool
    }

    static func showsConfirmation(
        phase: VoiceCapture.Phase,
        isConfirmingCancel: Bool
    ) -> Bool {
        guard isConfirmingCancel else { return false }
        switch phase {
        case .listening, .finishing, .waitingForModel, .transcribing:
            return true
        default:
            return false
        }
    }

    static func title(
        phase: VoiceCapture.Phase,
        intent: VoiceCaptureIntent,
        showsConfirmation: Bool,
        confirmCancelDurationSeconds: Int,
        interruptionReason: VoiceCaptureInterruptionReason,
        lastFallbackReason: VoiceTextInsertion.Reason?,
        hasAccessibilityAccess: Bool,
        fallbackNeedsCopy: Bool,
        accessibilitySetupGuidance: Bool,
        awaitingMicrophonePermission: Bool,
        modelDownloadPercent: Int? = nil,
        microphoneNotice: VoiceCapture.MicrophoneNotice? = nil,
        canRetryAudio: Bool = false,
        isStillReading: Bool = false
    ) -> String {
        if showsConfirmation {
            return String(localized: "Discard \(formattedDuration(confirmCancelDurationSeconds))?")
        }
        let reachedLimit = interruptionReason == .timeLimit
        switch phase {
        case .finishing where isStillReading, .waitingForModel where isStillReading, .transcribing where isStillReading:
            return String(localized: "Still transcribing…")
        case .checking where awaitingMicrophonePermission:
            return String(localized: "Allow microphone access")
        case .idle, .checking, .starting:
            return String(localized: "Getting ready…")
        case .listening:
            return microphoneNotice?.title ?? (intent == .dictate ? String(localized: "Dictating") : String(localized: "Listening"))
        case .finishing:
            return String(localized: "Transcribing…")
        case .waitingForModel:
            return String(localized: "Preparing speech…")
        case .transcribing:
            return String(localized: "Transcribing…")
        case .stopping:
            return String(localized: "Cancelling…")
        case .ready:
            if let title = interruptionReason.savedTitle { return title }
            return reachedLimit ? String(localized: "Saved (30 min limit)") : String(localized: "Thought saved")
        case .copied:
            if let title = interruptionReason.copiedTitle { return title }
            return reachedLimit ? String(localized: "Copied (30 min limit)") : String(localized: "Copied")
        case .inserted, .insertedAndCopied:
            if let title = interruptionReason.insertedTitle { return title }
            if reachedLimit {
                return String(localized: "Inserted (30 min limit)")
            }
            return phase == .inserted ? String(localized: "Inserted") : String(localized: "Inserted & copied")
        case .copiedFallback:
            if fallbackNeedsCopy { return String(localized: "Text ready — Copy") }
            return VoiceFallbackPresentation.fallbackTitle(
                reason: lastFallbackReason,
                hasAccessibilityAccess: hasAccessibilityAccess,
                reachedLimit: reachedLimit,
                needsManualGrant: accessibilitySetupGuidance
            )
        case .saving:
            return String(localized: "Saving thought…")
        case .opening:
            return String(localized: "Opening Scratchpad…")
        case .issue(.permission), .issue(.microphone):
            return phase == .issue(.permission) ? String(localized: "Microphone access needed") : String(localized: "Microphone unavailable")
        case .issue(.noSpeech):
            return String(localized: "No speech heard")
        case .issue(.modelUnavailable):
            return String(localized: "Speech model unavailable")
        case .issue(.modelTimeout):
            return canRetryAudio ? String(localized: "Speech is slow — recording kept") : String(localized: "Speech is taking too long")
        case .issue(.lowDiskSpace):
            return String(localized: "Free up disk space")
        case .issue(.transcription):
            return canRetryAudio ? String(localized: "Couldn’t transcribe — recording kept") : String(localized: "Couldn’t transcribe")
        case .issue(.persistence):
            return String(localized: "Couldn’t save thought")
        case .issue(.blocked):
            return String(localized: "Close the open dialog")
        case .issue(.secureInputBlocked):
            return String(localized: "Secure field active")
        case .issue(.speechModelNeeded):
            if let modelDownloadPercent { return String(localized: "Downloading speech model, \(modelDownloadPercent)%") }
            return String(localized: "Speech model needed")
        }
    }

    /// The answer to "Discard 0:42?" that keeps it. After Stop the microphone is closed: nothing resumes.
    static func keepTitle(phase: VoiceCapture.Phase) -> String {
        phase == .listening ? String(localized: "Resume") : String(localized: "Don’t Discard")
    }

    static func closeTitle(issue: VoiceCapture.Issue, canRetryAudio: Bool) -> String {
        if canRetryAudio { return String(localized: "Discard recording") }
        return issue == .persistence ? String(localized: "Discard capture") : String(localized: "Dismiss")
    }

    static func accessibilityFallbackAction(
        lastFallbackReason: VoiceTextInsertion.Reason?,
        hasAccessibilityAccess: Bool,
        accessibilitySetupGuidance: Bool
    ) -> PrimaryAction? {
        guard VoiceFallbackPresentation.showsAccessibilityAction(
            reason: lastFallbackReason,
            hasAccessibilityAccess: hasAccessibilityAccess
        ) else {
            return nil
        }
        if accessibilitySetupGuidance {
            return PrimaryAction(
                title: String(localized: "Settings…"),
                accessibilityLabel: String(localized: "Open Accessibility Settings for Rasc"),
                kind: .openAccessibilitySettings,
                isProminent: true
            )
        }
        return PrimaryAction(
            title: String(localized: "Allow…"),
            accessibilityLabel: String(localized: "Grant Accessibility access to Rasc"),
            kind: .requestAccessibility,
            isProminent: true
        )
    }

    static func primaryAction(
        phase: VoiceCapture.Phase,
        showsConfirmation: Bool,
        lastFallbackReason: VoiceTextInsertion.Reason?,
        hasAccessibilityAccess: Bool,
        fallbackNeedsCopy: Bool,
        accessibilitySetupGuidance: Bool,
        canRetryAudio: Bool,
        isDownloadingModel: Bool = false
    ) -> PrimaryAction? {
        if showsConfirmation {
            return PrimaryAction(
                title: String(localized: "Discard Esc", comment: "Button: discard. Esc is the key that confirms it"),
                accessibilityLabel: String(localized: "Discard recording, press Escape to confirm"),
                kind: .discard,
                isProminent: false
            )
        }
        switch phase {
        case .ready:
            return PrimaryAction(
                title: String(localized: "Open", comment: "Button: opens the captured thought"),
                accessibilityLabel: String(localized: "Open Captured Thought in Scratchpad"),
                kind: .open,
                isProminent: true
            )
        case .issue(let issue):
            if issue == .secureInputBlocked {
                return nil
            }
            if issue == .speechModelNeeded {
                return isDownloadingModel ? nil : PrimaryAction(
                    title: String(localized: "Set up"),
                    accessibilityLabel: String(localized: "Set up the speech model in Settings"),
                    kind: .setUpSpeech,
                    isProminent: true
                )
            }
            if issue == .permission {
                return PrimaryAction(
                    title: String(localized: "Settings"),
                    accessibilityLabel: String(localized: "Open Microphone Settings"),
                    kind: .openMicrophoneSettings,
                    isProminent: true
                )
            } else if canRetryAudio {
                return PrimaryAction(
                    title: String(localized: "Retry"),
                    accessibilityLabel: String(localized: "Retry transcription"),
                    kind: .retry,
                    isProminent: true
                )
            } else if issue == .persistence {
                return PrimaryAction(
                    title: String(localized: "Retry save"),
                    accessibilityLabel: String(localized: "Retry saving thought"),
                    kind: .retrySave,
                    isProminent: true
                )
            } else {
                return PrimaryAction(
                    title: String(localized: "Try again"),
                    accessibilityLabel: String(localized: "Try again"),
                    kind: .tryAgain,
                    isProminent: true
                )
            }
        case .copiedFallback:
            if fallbackNeedsCopy {
                return PrimaryAction(
                    title: String(localized: "Copy"),
                    accessibilityLabel: String(localized: "Copy"),
                    kind: .copyClipboard,
                    isProminent: true
                )
            }
            return accessibilityFallbackAction(
                lastFallbackReason: lastFallbackReason,
                hasAccessibilityAccess: hasAccessibilityAccess,
                accessibilitySetupGuidance: accessibilitySetupGuidance
            )
        default:
            return nil
        }
    }

    @MainActor
    static func perform(_ kind: PrimaryAction.Kind, on capture: VoiceCapture) {
        switch kind {
        case .open:
            capture.activate()
        case .discard:
            capture.confirmDiscard()
        case .copyClipboard:
            capture.copyPendingClipboardTranscript()
        case .openAccessibilitySettings:
            capture.openAccessibilitySettings()
        case .requestAccessibility:
            capture.requestAccessibilityForInsertion()
        case .openMicrophoneSettings:
            capture.openMicrophoneSettings()
        case .setUpSpeech:
            capture.cancel()
            SettingsNavigation.revealVoiceCapture()
        case .retry, .retrySave, .tryAgain:
            capture.recover()
        }
    }

    static func formattedDuration(_ seconds: Int) -> String {
        let clamped = max(0, seconds)
        return "\(clamped / 60):\(String(format: "%02d", clamped % 60))"
    }
}

@MainActor
final class VoiceCaptureWindows {
    private unowned let capture: VoiceCapture
    private(set) var status: NSPanel?
    private var previousApp: NSRunningApplication?
    private var previousKeyWindow: NSWindow?
    private var previousFirstResponder: NSResponder?
    private var screenFrame: CGRect?
    private var visibilityGeneration = 0
    private var deferredReleaseTask: Task<Void, Never>?
    private var notchCancellables = Set<AnyCancellable>()
    private var isLeaving = false
    private let session = VoiceStatusSession()
    private static let rise: CGFloat = 8

    private var isStatusSurfaceVisible: Bool {
        // A notch session counts from its start: the surface itself appears on the next run-loop turn.
        !notchCancellables.isEmpty || status?.isVisible == true
    }

    init(capture: VoiceCapture) {
        self.capture = capture
    }

    var hasBlockingSheet: Bool { NSApp.modalWindow != nil || NSApp.keyWindow?.attachedSheet != nil }

    func showStatus() {
        // A recording keeps the surface it started on, even if the setting changes meanwhile.
        let isOnNotch = !notchCancellables.isEmpty
        if isOnNotch || (capture.recorderPosition == .top && status?.isVisible != true) {
            if !isOnNotch { capturePreviousFocus() }
            visibilityGeneration &+= 1
            showNotchSurface()
            restoreKeyboardFocusIfNeeded()
            return
        }
        deferredReleaseTask?.cancel()
        deferredReleaseTask = nil
        let panel: NSPanel
        if let status {
            panel = status
        } else {
            let rect = CGRect(origin: .zero, size: CGSize(width: 472, height: 78))
            panel = VoiceStatusPanel(
                contentRect: rect,
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: true
            )
            let (capture, session) = (self.capture, self.session)
            panel.contentView = NSHostingView(rootView: RascAppearanceView { VoiceStatusView(capture: capture, session: session) })
            panel.title = String(localized: "Voice")
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = false
            panel.hidesOnDeactivate = false
            panel.isReleasedWhenClosed = false
            panel.level = .screenSaver
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
            status = panel
        }
        let wasVisible = panel.isVisible
        if !wasVisible {
            capturePreviousFocus()
            let target = NSApp.isActive ? NSApp.keyWindow?.screen : nil
            screenFrame = (target ?? WindowFramePlacement.targetPresentationScreen(
                excludingProcessID: NSRunningApplication.current.processIdentifier
            ))?.visibleFrame
        }
        let visibleFrames = NSScreen.screens.map(\.visibleFrame)
        if screenFrame == nil || !visibleFrames.contains(where: { $0 == screenFrame }) {
            screenFrame = NSScreen.main?.visibleFrame ?? visibleFrames.first
        }
        let origin = screenFrame.map { CGPoint(x: ($0.midX - panel.frame.width / 2).rounded(), y: $0.minY + 18) }
            ?? panel.frame.origin
        let animates = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        visibilityGeneration &+= 1
        if animates && (!wasVisible || isLeaving) {
            if !wasVisible {
                panel.alphaValue = 0
                panel.setFrameOrigin(CGPoint(x: origin.x, y: origin.y - Self.rise))
            }
            panel.orderFrontRegardless()
            move(panel, to: origin, alpha: 1, duration: 0.2, timing: .easeOut)
        } else {
            panel.setFrameOrigin(origin)
            panel.alphaValue = 1
            panel.orderFrontRegardless()
        }
        isLeaving = false
        restoreKeyboardFocusIfNeeded()
    }

    /// The capsule comes up a little as it appears and sinks the same way as it leaves.
    private func move(
        _ panel: NSPanel, to origin: CGPoint, alpha: CGFloat, duration: Double,
        timing: CAMediaTimingFunctionName, completion: (@MainActor @Sendable () -> Void)? = nil
    ) {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = duration
            context.timingFunction = CAMediaTimingFunction(name: timing)
            panel.animator().alphaValue = alpha
            panel.animator().setFrame(CGRect(origin: origin, size: panel.frame.size), display: false)
        } completionHandler: {
            MainActor.assumeIsolated { completion?() }
        }
    }

    /// Captures the frontmost app, key window, and editable field editor before ordering
    /// either the legacy capsule or the notch surface in front.
    private func capturePreviousFocus() {
        previousApp = NSWorkspace.shared.frontmostApplication
        previousKeyWindow = NSApp.keyWindow
        if let responder = previousKeyWindow?.firstResponder {
            // Restore the editable field editor, not just the NSTextField
            // that SwiftUI places in the responder chain.
            previousFirstResponder = (responder as? NSTextField)?.currentEditor() ?? responder
        } else {
            previousFirstResponder = nil
        }
    }

    /// Ordering a borderless panel in front must not displace the text field
    /// the user was typing in, including the onboarding Dictate practice field.
    private func restoreKeyboardFocusIfNeeded() {
        guard NSApp.isActive,
              let window = previousKeyWindow,
              let responder = previousFirstResponder,
              window.firstResponder !== responder
        else {
            return
        }
        window.makeFirstResponder(responder)
    }

    func restorePreviousApplicationAfterPermission() {
        if NSApp.isActive, let previousApp, previousApp != .current, !previousApp.isTerminated {
            previousApp.activate()
        } else if NSApp.isActive {
            restoreKeyboardFocusIfNeeded()
        }
    }

    func hideStatus() {
        visibilityGeneration &+= 1
        previousApp = nil
        previousKeyWindow = nil
        previousFirstResponder = nil
        if !notchCancellables.isEmpty {
            hideNotchSurface()
            if status == nil { return }
        }

        guard let panel = status, panel.isVisible else {
            status?.orderOut(nil)
            scheduleDeferredStatusRelease(generation: visibilityGeneration)
            return
        }
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            panel.orderOut(nil)
            panel.alphaValue = 1
            session.number += 1
            scheduleDeferredStatusRelease(generation: visibilityGeneration)
            return
        }

        let generation = visibilityGeneration
        isLeaving = true
        let origin = CGPoint(x: panel.frame.minX, y: panel.frame.minY - Self.rise / 2)
        move(panel, to: origin, alpha: 0, duration: 0.14, timing: .easeIn) { [weak self, weak panel] in
            self?.finishHiding(panel, generation: generation)
        }
        // AppKit does not always deliver the animation completion, which left the
        // capsule on screen at alpha 0: gone to the eye, still ordered in.
        Task { @MainActor [weak self, weak panel] in
            try? await Task.sleep(for: .milliseconds(280))
            self?.finishHiding(panel, generation: generation)
        }
    }

    private func finishHiding(_ panel: NSPanel?, generation: Int) {
        guard let panel, visibilityGeneration == generation, isLeaving else { return }
        isLeaving = false
        panel.orderOut(nil)
        // Out of sight, so the next recording never opens on the last one's words.
        session.number += 1
        panel.alphaValue = 1
        scheduleDeferredStatusRelease(generation: generation)
    }

    private func scheduleDeferredStatusRelease(generation: Int) {
        deferredReleaseTask?.cancel()
        deferredReleaseTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
            guard let self, self.visibilityGeneration == generation else { return }
            self.status?.contentView = nil
            self.status?.orderOut(nil)
            self.status = nil
            self.deferredReleaseTask = nil
        }
    }

    private func showNotchSurface() {
        if notchCancellables.isEmpty {
            capture.objectWillChange
                .receive(on: DispatchQueue.main)
                .sink { [weak self] _ in
                    self?.syncNotchSurface()
                }
                .store(in: &notchCancellables)
            capture.inputLevel.objectWillChange
                .receive(on: DispatchQueue.main)
                .sink { [weak self] _ in
                    self?.syncNotchSurface()
                }
                .store(in: &notchCancellables)
        }
        syncNotchSurface()
    }

    private func hideNotchSurface() {
        notchCancellables.removeAll()
        NotchSurfaceController.shared.hide(owner: .voice)
    }

    private func syncNotchSurface() {
        let state = NotchSurfaceVoiceMapper.displayState(
            phase: capture.phase,
            intent: capture.activeIntent,
            elapsedSeconds: capture.recordingElapsedSeconds,
            inputLevelRMS: capture.inputLevel.rms,
            // On the notch a notice takes the place of the words, the only line it shows.
            livePartial: capture.microphoneNotice?.title ?? (capture.recorderShowsWords ? capture.livePartial : ""),
            isSecureInput: VoiceTextInsertion.secureInputActive,
            timeLimitWarningSeconds: capture.timeLimitWarningSeconds,
            isConfirmingCancel: capture.isConfirmingCancel,
            confirmCancelDurationSeconds: capture.confirmCancelDurationSeconds,
            interruptionReason: capture.interruptionReason,
            lastFallbackReason: capture.lastFallbackReason,
            hasAccessibilityAccess: capture.hasAccessibilityAccess,
            fallbackNeedsCopy: capture.fallbackNeedsCopy,
            accessibilitySetupGuidance: capture.accessibilitySetupGuidance,
            canRetryAudio: capture.canRetryAudio,
            awaitingMicrophonePermission: capture.awaitingMicrophonePermission,
            modelDownloadPercent: capture.modelDownloadPercent,
            isStillReading: capture.isStillReading
        )

        let capture = self.capture
        let showsConfirmation = VoiceHUDPresentation.showsConfirmation(
            phase: capture.phase,
            isConfirmingCancel: capture.isConfirmingCancel
        )
        let resolvedAction = VoiceHUDPresentation.primaryAction(
            phase: capture.phase,
            showsConfirmation: showsConfirmation,
            lastFallbackReason: capture.lastFallbackReason,
            hasAccessibilityAccess: capture.hasAccessibilityAccess,
            fallbackNeedsCopy: capture.fallbackNeedsCopy,
            accessibilitySetupGuidance: capture.accessibilitySetupGuidance,
            canRetryAudio: capture.canRetryAudio,
            isDownloadingModel: capture.modelDownloadPercent != nil
        )

        let onTapBody: (@MainActor () -> Void)?
        let primaryAction: (@MainActor () -> Void)?
        if let resolvedAction, resolvedAction.kind == .open {
            onTapBody = { VoiceHUDPresentation.perform(resolvedAction.kind, on: capture) }
            primaryAction = nil
        } else if let resolvedAction {
            onTapBody = nil
            primaryAction = { VoiceHUDPresentation.perform(resolvedAction.kind, on: capture) }
        } else if capture.phase == .listening {
            onTapBody = nil
            primaryAction = { capture.finish() }
        } else {
            onTapBody = nil
            primaryAction = nil
        }
        let isSettled: Bool = switch capture.phase {
        case .ready, .copied, .copiedFallback, .inserted, .insertedAndCopied, .issue: true
        default: false
        }
        var actions = NotchSurfaceActions(onTapBody: onTapBody, onPrimaryAction: primaryAction)
        if showsConfirmation { actions.onSecondaryAction = { capture.keepRecording() } }
        switch capture.phase {
        case .saving, .opening: break // Too late to cancel.
        default:
            actions.onDismiss = {
                if isSettled { capture.cancel() } else { capture.requestCancel(fromEscape: false) }
            }
        }
        NotchSurfaceController.shared.update(displayState: state, actions: actions, owner: .voice)
    }

    func announce(_ phase: VoiceCapture.Phase) {
        guard isStatusSurfaceVisible, let app = NSApp else { return }
        var message: String
        switch phase {
        case .checking where capture.awaitingMicrophonePermission:
            message = String(localized: "Allow microphone access")
        case .listening:
            message = capture.activeIntent == .dictate ? String(localized: "Dictating") : String(localized: "Listening")
        case .waitingForModel:
            message = String(localized: "Preparing speech")
        case .transcribing:
            message = String(localized: "Transcribing")
        case .saving:
            message = String(localized: "Saving thought")
        case .opening:
            message = String(localized: "Opening Scratchpad")
        case .ready:
            message = String(localized: "Thought saved. Open Scratchpad.")
        case .copied:
            message = String(localized: "Transcript copied.")
        case .inserted:
            message = String(localized: "Inserted at cursor.")
        case .insertedAndCopied:
            message = String(localized: "Inserted at cursor and copied.")
        case .copiedFallback:
            if !capture.fallbackNeedsCopy, VoiceFallbackPresentation.showsAccessibilityAction(
                reason: capture.lastFallbackReason,
                hasAccessibilityAccess: capture.hasAccessibilityAccess
            ) {
                message = String(localized: "Accessibility permission needed. Transcript copied. Paste with Command V, or allow Accessibility.")
            } else {
                message = capture.fallbackNeedsCopy
                    ? String(localized: "Transcript ready. Choose Copy to replace the clipboard.")
                    : String(localized: "Insertion unavailable. Transcript copied. Paste with Command V.")
            }
        case .issue(let issue):
            message = issue.message
        default:
            return
        }
        switch phase {
        case .ready, .copied, .inserted, .insertedAndCopied, .copiedFallback:
            if let warning = capture.interruptionReason.missingEndAnnouncement { message += " " + warning }
        default:
            break
        }
        NSAccessibility.post(
            element: app,
            notification: .announcementRequested,
            userInfo: [.announcement: message, .priority: NSAccessibilityPriorityLevel.medium.rawValue]
        )
    }

    func announce(_ notice: VoiceCapture.MicrophoneNotice) {
        guard isStatusSurfaceVisible, let app = NSApp else { return }
        NSAccessibility.post(
            element: app,
            notification: .announcementRequested,
            userInfo: [.announcement: notice.title, .priority: NSAccessibilityPriorityLevel.high.rawValue]
        )
    }

    func announceStillReading() {
        guard isStatusSurfaceVisible, let app = NSApp else { return }
        syncNotchSurface()
        NSAccessibility.post(
            element: app,
            notification: .announcementRequested,
            userInfo: [
                .announcement: String(localized: "Still transcribing…"),
                .priority: NSAccessibilityPriorityLevel.high.rawValue
            ]
        )
    }

    func announceCancelConfirmation(seconds: Int) {
        guard isStatusSurfaceVisible, let app = NSApp else { return }
        let keep = VoiceHUDPresentation.keepTitle(phase: capture.phase)
        NSAccessibility.post(
            element: app,
            notification: .announcementRequested,
            userInfo: [
                .announcement: String(localized: "Discard \(seconds) second recording? Press Escape again to discard, or choose \(keep)."),
                .priority: NSAccessibilityPriorityLevel.high.rawValue
            ]
        )
    }

    func announceTimeLimitWarning(seconds: Int) {
        guard isStatusSurfaceVisible, let app = NSApp else { return }
        NSAccessibility.post(
            element: app,
            notification: .announcementRequested,
            userInfo: [
                .announcement: String(localized: "Recording stops in \(seconds) seconds"),
                .priority: NSAccessibilityPriorityLevel.high.rawValue
            ]
        )
    }
}

private final class VoiceStatusPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class VoiceStatusSession: ObservableObject {
    @Published var number = 0
}

struct VoiceStatusView: View {
    @ObservedObject var capture: VoiceCapture
    @ObservedObject var session = VoiceStatusSession()

    var body: some View {
        VoiceStatusCapsule(capture: capture, isEnding: capture.phase == .idle || capture.phase == .stopping)
            .equatable()
            .id(session.number)
    }
}

/// While the capsule fades away its recording is already over, so it keeps its last words instead of
/// drawing the state of a recording that has not started.
private struct VoiceStatusCapsule: View, @MainActor Equatable {
    let capture: VoiceCapture
    let isEnding: Bool

    static func == (_: Self, new: Self) -> Bool { new.isEnding }

    @Environment(\.rascPalette) private var palette
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isPointerInside = false
    @State private var isHovered = false

    /// Minimal shows only ink and time from start to transcript, until the pointer rests on it.
    private var isCollapsed: Bool {
        capture.recorderStyle == .minimal && isDrawnActive && !capture.awaitingMicrophonePermission && !isHovered
            && capture.microphoneNotice == nil && !capture.isStillReading
    }

    private var showsConfirmation: Bool {
        VoiceHUDPresentation.showsConfirmation(
            phase: capture.phase,
            isConfirmingCancel: capture.isConfirmingCancel
        )
    }

    private var isDrawnActive: Bool {
        guard !showsConfirmation else { return false }
        switch capture.phase {
        // Idle is only ever drawn as the first frame of a recording about to start.
        case .idle, .listening, .finishing, .waitingForModel, .transcribing, .checking, .starting, .saving, .opening:
            return true
        default:
            return false
        }
    }

    /// Good news needs no buttons: the capsule closes around it, and resting the pointer brings Dismiss back.
    private var isSettledQuietly: Bool {
        guard !showsConfirmation, !isHovered else { return false }
        switch capture.phase {
        case .copied, .inserted, .insertedAndCopied: return true
        default: return false
        }
    }

    private var isCompact: Bool { isCollapsed || isSettledQuietly }

    private var width: CGFloat? {
        if isCompact { return nil }
        return livePartial == nil ? nil : RecorderCapsuleMetrics.maximumWidth
    }

    private var surfaceAnimationKey: String {
        "\(showsConfirmation)-\(capture.phase)-\(capture.fallbackNeedsCopy)-\(isCompact)-\(isHovered)-\(livePartial == nil)-\(capture.microphoneNotice == nil)-\(capture.isStillReading)"
    }

    private var actionSlotTransition: AnyTransition { NotchSurfaceMotion.swap }

    var body: some View {
        HStack(spacing: 10) {
            leadingBadge

            if !isCollapsed {
                if let partial = livePartial {
                    // Display-only, newest words last; the committed text comes on Stop.
                    Text(partial)
                        .font(.system(size: RecorderCapsuleMetrics.wordsSize))
                        .foregroundStyle(palette.noteText(for: scheme))
                        .lineLimit(2)
                        .truncationMode(.head)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .transition(NotchSurfaceMotion.swap)
                        .accessibilityHidden(true)
                } else {
                    Text(title)
                        .font(.system(size: RecorderCapsuleMetrics.titleSize, weight: .semibold))
                        .foregroundStyle(palette.noteText(for: scheme))
                        .monospacedDigit()
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .contentTransition(.identity)
                        .id(title.filter { !$0.isNumber })
                        .transition(NotchSurfaceMotion.swap)
                    if !isCompact { Spacer(minLength: 4) }
                }
            }

            HStack(spacing: 6) { actions }
                .layoutPriority(1)
        }
        .padding(.leading, RecorderCapsuleMetrics.leading)
        .padding(.trailing, isCompact ? RecorderCapsuleMetrics.compactTrailing : RecorderCapsuleMetrics.trailing)
        .frame(minWidth: isCompact ? nil : 288, maxWidth: isCompact ? nil : RecorderCapsuleMetrics.maximumWidth)
        .frame(width: width)
        .frame(height: isCompact ? 40 : 48)
        .fixedSize(horizontal: true, vertical: false)
        // Children are placed inside the capsule as it is on this frame, not as it will end up.
        .geometryGroup()
        .recorderCapsuleChrome(borderColor: borderColor)
        .contentShape(Capsule())
        .onHover { isPointerInside = $0 }
        .task(id: isPointerInside) {
            // The same patience as the notch: crossing it does nothing, leaving it has a little grace.
            guard isHovered != isPointerInside else { return }
            let delay = isPointerInside ? NotchSurfaceMotion.hoverOpenDelay : NotchSurfaceMotion.hoverCloseDelay
            do { try await Task.sleep(for: .seconds(delay)) } catch { return }
            isHovered = isPointerInside
        }
        .animation(reduceMotion ? nil : NotchSurfaceMotion.animation(reduceMotion: false), value: surfaceAnimationKey)
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(capture.activeIntent == .dictate ? "Dictation" : "Voice")
        .accessibilityValue(livePartial == nil ? "" : capture.livePartialAccessibilityValue)
    }

    /// Partial text replaces the title only while listening and outside the discard prompt.
    private var livePartial: String? {
        guard capture.recorderShowsWords, capture.recorderStyle == .full,
              capture.phase == .listening, !showsConfirmation, !capture.livePartial.isEmpty,
              capture.microphoneNotice == nil
        else { return nil }
        return capture.livePartial
    }

    private var leadingBadge: some View {
        ZStack {
            if isDrawnActive {
                VoiceInkBadge(phase: capture.phase, input: capture.inputLevel)
            } else {
                RascInkGlyph(kind: settledGlyph, ink: settledInk, size: 16, drawsOn: true)
                    .id("\(settledGlyph)")
                    .transition(NotchSurfaceMotion.swap)
            }
        }
        // One column for every mark, so the title never moves from state to state.
        .frame(width: isSettledQuietly ? 18 : RecorderCapsuleMetrics.markWidth, height: 24)
        .accessibilityHidden(true)
    }

    private var settledGlyph: RascInkGlyph.Kind {
        if showsConfirmation { return .alert }
        switch capture.phase {
        case .ready, .copied, .inserted, .insertedAndCopied: return .check
        default: return .alert
        }
    }

    private var settledInk: Color {
        if !showsConfirmation, case .issue = capture.phase { return palette.destructiveText(for: scheme) }
        return palette.noteText(for: scheme)
    }

    private var borderColor: Color {
        if showsConfirmation {
            return palette.focus(for: scheme).opacity(0.75)
        }
        if case .issue = capture.phase {
            return palette.destructiveText(for: scheme).opacity(scheme == .dark ? 0.36 : 0.28)
        }
        return contrast == .increased ? palette.noteText(for: scheme) : palette.border(for: scheme)
    }

    @ViewBuilder private var actions: some View {
        if showsConfirmation {
            Group {
                action(
                    VoiceHUDPresentation.keepTitle(phase: capture.phase),
                    accessibilityLabel: capture.phase == .listening
                        ? String(localized: "Resume recording") : String(localized: "Don’t discard the recording"),
                    restingFill: palette.subtleFill(for: scheme)
                ) {
                    capture.keepRecording()
                }
                if let discard = VoiceHUDPresentation.primaryAction(
                    phase: capture.phase,
                    showsConfirmation: true,
                    lastFallbackReason: capture.lastFallbackReason,
                    hasAccessibilityAccess: capture.hasAccessibilityAccess,
                    fallbackNeedsCopy: capture.fallbackNeedsCopy,
                    accessibilitySetupGuidance: capture.accessibilitySetupGuidance,
                    canRetryAudio: capture.canRetryAudio
                ) {
                    action(
                        discard.title,
                        accessibilityLabel: discard.accessibilityLabel,
                        foreground: palette.destructiveText(for: scheme),
                        restingFill: palette.destructiveText(for: scheme).opacity(scheme == .dark ? 0.14 : 0.08),
                        hoverFill: palette.destructiveText(for: scheme).opacity(scheme == .dark ? 0.22 : 0.14)
                    ) {
                        VoiceHUDPresentation.perform(discard.kind, on: capture)
                    }
                }
            }
            .transition(actionSlotTransition)
        } else {
            switch capture.phase {
            case .ready:
                if let primary = resolvedPrimaryAction {
                    action(
                        primary.title,
                        accessibilityLabel: primary.accessibilityLabel,
                        isProminent: primary.isProminent
                    ) {
                        VoiceHUDPresentation.perform(primary.kind, on: capture)
                    }
                    .transition(actionSlotTransition)
                }
                action(String(localized: "Dismiss"), icon: .cross) { capture.cancel() }
                    .id("voice-hud-close")
            case .listening:
                HStack(spacing: 12) {
                    HStack(spacing: 8) {
                        if let remaining = capture.timeLimitWarningSeconds {
                            Text("\(remaining)s left", comment: "Seconds of recording left; s is the abbreviation for seconds")
                                .font(.system(size: 11.5, weight: .semibold))
                                .monospacedDigit()
                                .foregroundStyle(palette.focus(for: scheme))
                                .accessibilityLabel("\(remaining) seconds remaining")
                        } else {
                            Text(formattedDuration(capture.recordingElapsedSeconds))
                                .font(.system(size: RecorderCapsuleMetrics.timeSize, weight: .medium))
                                .monospacedDigit()
                                .foregroundStyle(palette.metadataText(for: scheme))
                                .accessibilityLabel("Recording duration \(capture.recordingElapsedSeconds) seconds")
                        }
                    }
                    if !isCollapsed {
                        action(
                            String(localized: "Finish recording"),
                            icon: .stop,
                            accessibilityLabel: String(localized: "Finish recording"),
                            foreground: palette.noteText(for: scheme),
                            restingFill: palette.subtleFill(for: scheme)
                        ) {
                            capture.finish()
                        }
                    }
                }
                .transition(actionSlotTransition)
                if !isCollapsed {
                    action(String(localized: "Cancel recording"), icon: .cross) { capture.requestCancel(fromEscape: false) }
                        .id("voice-hud-close")
                }
            case .issue(let issue):
                if let primary = resolvedPrimaryAction {
                    action(
                        primary.title,
                        accessibilityLabel: primary.accessibilityLabel,
                        isProminent: primary.isProminent
                    ) {
                        VoiceHUDPresentation.perform(primary.kind, on: capture)
                    }
                    .transition(actionSlotTransition)
                }
                action(VoiceHUDPresentation.closeTitle(issue: issue, canRetryAudio: capture.canRetryAudio), icon: .cross) { capture.cancel() }
                    .id("voice-hud-close")
            case .idle, .checking, .starting, .finishing, .waitingForModel, .transcribing:
                if !isCollapsed {
                    action(String(localized: "Cancel recording"), icon: .cross) { capture.requestCancel(fromEscape: false) }
                        .id("voice-hud-close")
                }
            case .copied, .inserted, .insertedAndCopied:
                if !isSettledQuietly {
                    action(String(localized: "Dismiss"), icon: .cross) { capture.cancel() }
                        .id("voice-hud-close")
                }
            case .copiedFallback:
                if capture.fallbackNeedsCopy {
                    action(String(localized: "Copy"), isProminent: true) {
                        VoiceHUDPresentation.perform(.copyClipboard, on: capture)
                    }
                    .transition(actionSlotTransition)
                }
                if let a11yAction = VoiceHUDPresentation.accessibilityFallbackAction(
                    lastFallbackReason: capture.lastFallbackReason,
                    hasAccessibilityAccess: capture.hasAccessibilityAccess,
                    accessibilitySetupGuidance: capture.accessibilitySetupGuidance
                ) {
                    action(
                        a11yAction.title,
                        accessibilityLabel: a11yAction.accessibilityLabel,
                        isProminent: !capture.fallbackNeedsCopy
                    ) {
                        VoiceHUDPresentation.perform(a11yAction.kind, on: capture)
                    }
                    .transition(actionSlotTransition)
                }
                action(String(localized: "Dismiss"), icon: .cross) { capture.cancel() }
                    .id("voice-hud-close")
            default:
                EmptyView()
            }
        }
    }

    private var resolvedPrimaryAction: VoiceHUDPresentation.PrimaryAction? {
        VoiceHUDPresentation.primaryAction(
            phase: capture.phase,
            showsConfirmation: showsConfirmation,
            lastFallbackReason: capture.lastFallbackReason,
            hasAccessibilityAccess: capture.hasAccessibilityAccess,
            fallbackNeedsCopy: capture.fallbackNeedsCopy,
            accessibilitySetupGuidance: capture.accessibilitySetupGuidance,
            canRetryAudio: capture.canRetryAudio,
            isDownloadingModel: capture.modelDownloadPercent != nil
        )
    }

    private var title: String {
        VoiceHUDPresentation.title(
            phase: capture.phase,
            intent: capture.activeIntent,
            showsConfirmation: showsConfirmation,
            confirmCancelDurationSeconds: capture.confirmCancelDurationSeconds,
            interruptionReason: capture.interruptionReason,
            lastFallbackReason: capture.lastFallbackReason,
            hasAccessibilityAccess: capture.hasAccessibilityAccess,
            fallbackNeedsCopy: capture.fallbackNeedsCopy,
            accessibilitySetupGuidance: capture.accessibilitySetupGuidance,
            awaitingMicrophonePermission: capture.awaitingMicrophonePermission,
            modelDownloadPercent: capture.modelDownloadPercent,
            microphoneNotice: capture.microphoneNotice,
            canRetryAudio: capture.canRetryAudio,
            isStillReading: capture.isStillReading
        )
    }

    private func formattedDuration(_ seconds: Int) -> String {
        VoiceHUDPresentation.formattedDuration(seconds)
    }

    private func action(
        _ title: String,
        icon: RascInkGlyph.Kind? = nil,
        accessibilityLabel: String? = nil,
        foreground: Color? = nil,
        isProminent: Bool = false,
        restingFill: Color? = nil,
        hoverFill: Color? = nil,
        call: @escaping () -> Void
    ) -> some View {
        let ink = foreground ?? (isProminent
            ? palette.actionPrimaryLabel(for: scheme)
            : (icon == nil ? palette.noteText(for: scheme) : palette.secondaryText(for: scheme)))
        return Button(action: call) {
            if let icon {
                RascInkGlyph(kind: icon, ink: ink, size: icon == .stop ? 12 : 11)
            } else {
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(ink)
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.horizontal, 12)
            }
        }
        .buttonStyle(RascCapsuleButtonStyle(
            fill: isProminent
                ? palette.actionPrimaryFill(for: scheme)
                : (restingFill ?? palette.subtleFill(for: scheme)),
            hoverFill: hoverFill ?? (isProminent
                ? palette.actionPrimaryFill(for: scheme).opacity(0.84)
                : palette.border(for: scheme))
        ))
        .transition(NotchSurfaceMotion.swap)
        .accessibilityLabel(accessibilityLabel ?? title)
        .help(accessibilityLabel ?? title)
    }
}

@MainActor
final class VoiceInputLevel: ObservableObject {
    @Published private(set) var rms: Float = 0

    func update(_ level: Float) {
        if rms != level { rms = level }
    }
}

private struct VoiceInkBadge: View {
    let phase: VoiceCapture.Phase
    @ObservedObject var input: VoiceInputLevel

    @Environment(\.rascPalette) private var palette
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        switch phase {
        case .listening, .finishing:
            RascInkLine(
                level: NotchSurfaceVoiceMapper.normalizedLevel(fromRMS: input.rms),
                ink: palette.noteText(for: scheme),
                ghost: palette.secondaryText(for: scheme)
            )
            .frame(width: RecorderCapsuleMetrics.markWidth, height: 22)
            .transition(NotchSurfaceMotion.swap)
        case .waitingForModel, .transcribing:
            RascDrawnMark(phase: .shaping, pointSize: 38, strokeScale: 0.58)
                .frame(width: RecorderCapsuleMetrics.markWidth, height: 22)
                .transition(NotchSurfaceMotion.swap)
        default:
            RascDrawnMark(phase: .preparing, pointSize: 20)
                .transition(NotchSurfaceMotion.swap)
        }
    }
}

struct VoiceCaptureSettings: View {
    @ObservedObject var capture: VoiceCapture
    @ObservedObject private var shortcutStore = GlobalShortcutStore.shared
    @Environment(\.rascPalette) private var palette
    @Environment(\.colorScheme) private var scheme
    @State private var modelDisclosureExpanded = false
    @StateObject private var inputDevices = VoiceInputDeviceList()

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if VoiceCapture.isSupported {
                SettingsSectionCard(title: String(localized: "Voice")) {
                    SettingsRow(
                        title: String(localized: "Enable Voice"),
                        subtitle: String(localized: "On-device speech recognition. Audio stays in memory and is never sent off this Mac.")
                    ) {
                        Toggle("Enable Voice", isOn: Binding(
                            get: { capture.enabled },
                            set: { capture.setEnabled($0) }
                        ))
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .disabled(!capture.canChangeEnabled)
                        .accessibilityHint("On-device speech recognition. Audio stays in memory and is never sent off this Mac.")
                    }

                    if capture.enabled {
                        SettingsRowDivider()
                        microphoneRow
                        SettingsRowDivider()
                        SettingsRow(title: String(localized: "Shortcuts"), subtitle: shortcutSummary) {
                            Button("Change Shortcuts…") { SettingsNavigation.revealKeyboardShortcuts() }
                                .buttonStyle(SettingsPillButtonStyle())
                        }
                    }
                }

                if capture.enabled {
                    if needsModel { modelSection }

                    if needsContextualAccessibilityPrompt { permissionsSection }

                    SettingsSectionCard(title: String(localized: "Dictate")) {
                        RascDrawnBadgeGlyph(kind: .voiceStroke)
                            .accessibilityHidden(true)
                    } content: {
                        SettingsRow(
                            title: String(localized: "After dictating"),
                            subtitle: capture.dictationDelivery.detail
                        ) {
                            Picker("After dictating", selection: Binding(
                                get: { capture.dictationDelivery },
                                set: { capture.setDictationDelivery($0) }
                            )) {
                                ForEach(VoiceDictationDelivery.allCases) { delivery in
                                    Text(delivery.title).tag(delivery)
                                }
                            }
                            .pickerStyle(.menu)
                            .labelsHidden()
                            .frame(maxWidth: 196, alignment: .trailing)
                            .accessibilityLabel("After dictating")
                            .accessibilityHint(capture.dictationDelivery.detail)
                        }

                        if capture.dictationDelivery == .insertAtCursor {
                            SettingsRowDivider()

                            SettingsRow(
                                title: String(localized: "Leave on clipboard too"),
                                subtitle: String(localized: "The dictated text stays on the clipboard after inserting, so you can paste it again with ⌘V.")
                            ) {
                                Toggle("Leave on clipboard too", isOn: Binding(
                                    get: { capture.dictationAlsoCopiesToClipboard },
                                    set: { capture.setDictationAlsoCopiesToClipboard($0) }
                                ))
                                .labelsHidden()
                                .toggleStyle(.switch)
                                .accessibilityHint("The dictated text stays on the clipboard after inserting, so you can paste it again with Command V.")
                            }
                        }

                        SettingsRowDivider()

                        SettingsRow(
                            title: String(localized: "Save a copy in Rasc"),
                            subtitle: String(localized: "Keep dictated text in Dictation History.")
                        ) {
                            Toggle("Save a copy in Rasc", isOn: Binding(
                                get: { capture.standaloneKeepsHistory },
                                set: { capture.setStandaloneKeepsHistory($0) }
                            ))
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .accessibilityHint("Keep dictated text in Dictation History.")
                        }
                    }

                    VoiceRecorderSettingsSection(capture: capture)

                    VoiceCustomWordsSection(capture: capture)
                        .id(SettingsNavigation.customWordsID)

                    VoiceLanguagesSection()

                    if showsStatusSection {
                        SettingsSectionCard(title: String(localized: "Session")) {
                            recordingActions
                                .padding(.horizontal, 14)
                                .padding(.vertical, 11)
                        }
                    }

                    if !needsModel { modelSection }
                }

                MeetingSettingsSection()
            } else {
                SettingsSectionCard(title: String(localized: "Voice")) {
                    detail(String(localized: "Voice requires an Apple silicon Mac with macOS 15 or later."))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)
                }
            }
        }
        .onAppear {
            capture.refreshShortcut()
            if capture.setup == .unchecked { capture.checkSetup() }
        }
        .onChange(of: capture.enabled) { _, enabled in
            if enabled, capture.setup == .unchecked { capture.checkSetup() }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            capture.refreshShortcut()
        }
    }

    /// A missing or failed model is the first thing to fix; once installed it rests at the bottom.
    private var needsModel: Bool {
        Self.needsModel(capture.setup)
    }

    static func needsModel(_ setup: VoiceCapture.Setup) -> Bool {
        switch setup {
        case .unchecked, .preparing, .installed: false
        case .missing, .downloading, .importing, .downloadFailed, .failed, .lowDiskSpace: true
        }
    }

    private var modelSection: some View {
        SettingsSectionCard(title: String(localized: "Speech Model")) {
            setupRows
        }
    }

    private var permissionsSection: some View {
        SettingsSectionCard(title: String(localized: "Permissions")) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Accessibility access required")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(palette.noteText(for: scheme))
                detail(accessibilityPromptReason)
                HStack(spacing: 8) {
                    Button("Allow Rasc…") {
                        capture.requestAccessibilityForInsertion()
                    }
                    .buttonStyle(SettingsPillButtonStyle(tone: .prominent))

                    Button("Open System Settings…") {
                        capture.openAccessibilitySettings()
                    }
                    .buttonStyle(SettingsPillButtonStyle())
                }
                if capture.accessibilitySetupGuidance {
                    detail(capture.accessibilitySetupInstructions)
                        .accessibilityLabel("Accessibility setup: \(capture.accessibilitySetupInstructions)")
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .onAppear { capture.beginAccessibilityTrustWatch() }
            .onDisappear { capture.stopAccessibilityTrustWatch() }
        }
        .onChange(of: capture.accessibilitySetupGuidance) { _, shown in
            if shown {
                RascAccessibility.announce(capture.accessibilitySetupInstructions)
            }
        }
    }

    private var savedInputDeviceIsMissing: Bool {
        guard let uid = capture.inputDeviceUID else { return false }
        return !inputDevices.devices.contains { $0.uid == uid }
    }

    private var microphoneSubtitle: String {
        if savedInputDeviceIsMissing {
            return String(localized: "\(capture.inputDeviceName ?? String(localized: "The chosen microphone")) isn’t connected. Rasc uses the system default until it is.")
        }
        return String(localized: "Used by Voice to Scratchpad, Dictate and Meetings.")
    }

    private var microphoneRow: some View {
        SettingsRow(title: String(localized: "Microphone"), subtitle: microphoneSubtitle) {
            Picker("Microphone", selection: Binding(
                get: { capture.inputDeviceUID },
                set: { uid in
                    guard uid != capture.inputDeviceUID else { return }
                    capture.setInputDevice(uid.flatMap { uid in inputDevices.devices.first { $0.uid == uid } })
                }
            )) {
                Text("System default").tag(String?.none)
                ForEach(inputDevices.devices) { device in
                    Text(device.name).tag(Optional(device.uid))
                }
                if savedInputDeviceIsMissing, let uid = capture.inputDeviceUID {
                    Text("\(capture.inputDeviceName ?? String(localized: "Saved microphone")) (not connected)").tag(Optional(uid))
                }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .frame(maxWidth: 196, alignment: .trailing)
            .accessibilityLabel("Microphone")
            .accessibilityHint(microphoneSubtitle)
        }
        .onAppear { inputDevices.start() }
        .onDisappear { inputDevices.stop() }
    }

    private var needsContextualAccessibilityPrompt: Bool {
        guard !capture.hasAccessibilityAccess else { return false }
        let dictateHasShortcut = shortcutStore.trigger(for: .voiceDictate) != nil
        let usesInsert = capture.dictationDelivery == .insertAtCursor && dictateHasShortcut
        let usesModifier =
            shortcutStore.trigger(for: .voiceScratchpad)?.needsAccessibilityPermission == true
            || shortcutStore.trigger(for: .voiceDictate)?.needsAccessibilityPermission == true
        return usesInsert || usesModifier
    }

    private var accessibilityPromptReason: String {
        let usesInsert = capture.dictationDelivery == .insertAtCursor
            && shortcutStore.trigger(for: .voiceDictate) != nil
        let usesModifier =
            shortcutStore.trigger(for: .voiceScratchpad)?.needsAccessibilityPermission == true
            || shortcutStore.trigger(for: .voiceDictate)?.needsAccessibilityPermission == true

        switch (usesInsert, usesModifier) {
        case (true, true):
            return String(localized: "Needed to insert text at your cursor and detect single-modifier shortcuts outside Rasc.")
        case (true, false):
            return String(localized: "Needed to insert dictated text directly into other apps. Without it, Rasc copies to the clipboard instead.")
        case (false, true):
            return String(localized: "Single-modifier triggers work inside Rasc now. Allow Accessibility to use them globally across macOS.")
        case (false, false):
            return ""
        }
    }

    /// The shortcuts are set in one place, the Shortcuts tab.
    private var shortcutSummary: String {
        [GlobalShortcutAction.voiceDictate, .voiceScratchpad].map { action in
            "\(action.title): \(shortcutStore.trigger(for: action)?.displayString ?? String(localized: "not set", comment: "No keyboard shortcut is assigned"))"
        }.joined(separator: "\n") + "\n" + String(localized: "Tap to start and stop, or hold while you talk.")
    }

    private var showsStatusSection: Bool {
        capture.phase != .idle
    }

    @ViewBuilder private var recordingActions: some View {
        switch capture.phase {
        case .listening:
            HStack(spacing: 10) {
                HStack(spacing: 7) {
                    RascDrawnMark(phase: .listening(level: 0.2))
                    Text(capture.activeIntent == .dictate ? "Dictating…" : "Listening…")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(palette.noteText(for: scheme))
                }
                Spacer(minLength: 8)
                Button("Finish") { capture.finish() }
                    .buttonStyle(SettingsPillButtonStyle(tone: .prominent))
                Button("Cancel", role: .cancel) { capture.requestCancel() }
                    .buttonStyle(SettingsPillButtonStyle())
            }
        case .ready:
            HStack {
                detail(String(localized: "Thought ready in Scratchpad."))
                Spacer(minLength: 8)
                Button("Open Scratchpad") { capture.activate() }
                    .buttonStyle(SettingsPillButtonStyle(tone: .prominent))
            }
        case .copied:
            detail(String(localized: "Copied to clipboard."))
        case .inserted:
            detail(String(localized: "Inserted at cursor."))
        case .insertedAndCopied:
            detail(String(localized: "Inserted at cursor and copied to clipboard."))
        case .copiedFallback:
            if capture.fallbackNeedsCopy {
                HStack(spacing: 10) {
                    detail(String(localized: "Text ready — clipboard kept unchanged until you copy."))
                    Spacer(minLength: 8)
                    Button("Copy") { capture.copyPendingClipboardTranscript() }
                        .buttonStyle(SettingsPillButtonStyle(tone: .prominent))
                }
            } else {
                detail(String(localized: "Insertion unavailable; copied to clipboard. Press Command V."))
            }
        case .saving, .opening:
            detail(String(localized: "Opening your thought in Scratchpad…"))
        case .checking, .starting:
            HStack(spacing: 10) {
                detail(capture.awaitingMicrophonePermission
                    ? String(localized: "Allow microphone access in the macOS prompt.")
                    : String(localized: "Getting the microphone ready…"))
                Spacer(minLength: 8)
                Button("Cancel") { capture.requestCancel() }
                    .buttonStyle(SettingsPillButtonStyle())
            }
        case .finishing, .waitingForModel, .transcribing:
            HStack(spacing: 10) {
                detail(String(localized: "Preparing your transcript…"))
                Spacer(minLength: 8)
                Button("Cancel") { capture.requestCancel() }
                    .buttonStyle(SettingsPillButtonStyle())
            }
        case .issue(let issue):
            HStack(spacing: 10) {
                detail(issue.message)
                Spacer(minLength: 8)
                if issue == .secureInputBlocked {
                    Button("Dismiss") { capture.cancel() }
                        .buttonStyle(SettingsPillButtonStyle())
                } else {
                    let actionTitle = capture.needsMicrophoneAccess
                        ? String(localized: "Open Microphone Settings…")
                        : capture.canRetryAudio
                            ? String(localized: "Retry Transcription")
                            : (issue == .persistence ? String(localized: "Retry Save") : String(localized: "Try Again"))
                    Button(actionTitle) {
                        capture.recover()
                    }
                    .buttonStyle(SettingsPillButtonStyle())
                }
            }
        default:
            EmptyView()
        }
    }

    @ViewBuilder private var setupRows: some View {
        switch capture.setup {
        case .unchecked:
            modelProgress(String(localized: "Checking…"))
                .padding(.horizontal, 14)
                .padding(.vertical, 11)
        case .missing:
            VStack(alignment: .leading, spacing: 10) {
                detail(String(localized: "Downloads once for offline, on-device transcription. Nothing leaves this Mac."))
                HStack(spacing: 8) {
                    Button("Download Speech Model (\(formattedSize(capture.modelDownloadSizeBytes)))") {
                        capture.downloadModel()
                    }
                    .buttonStyle(SettingsPillButtonStyle(tone: .prominent))

                    Button("Choose Model Folder…") { importModel() }
                        .buttonStyle(SettingsPillButtonStyle())
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
        case .downloading, .downloadFailed, .failed, .lowDiskSpace:
            VStack(alignment: .leading, spacing: 10) {
                VoiceModelStatusView(capture: capture)
                HStack(spacing: 8) {
                    if capture.isFetchingModel {
                        Button("Cancel Download") { capture.cancelModelDownload() }
                    } else {
                        Button("Choose Model Folder…") { importModel() }
                    }
                }
                .buttonStyle(SettingsPillButtonStyle())
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
        case .importing, .preparing:
            VoiceModelStatusView(capture: capture)
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
        case .installed:
            VStack(alignment: .leading, spacing: 0) {
                Button {
                    modelDisclosureExpanded.toggle()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(palette.metadataText(for: scheme))
                            .rotationEffect(.degrees(modelDisclosureExpanded ? 90 : 0))
                            .frame(width: 12)

                        Text("Speech model")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(palette.noteText(for: scheme))

                        Spacer(minLength: 8)

                        SettingsStatusBadge(
                            text: capture.canRemoveInstalledModel
                                ? String(localized: "Ready (\(formattedSize(capture.modelDownloadSizeBytes)))")
                                : String(localized: "Ready"),
                            tone: .positive
                        )
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 11)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Speech model")
                .accessibilityValue(modelDisclosureValue)

                if modelDisclosureExpanded {
                    SettingsRowDivider()
                    if capture.canRemoveInstalledModel {
                        SettingsRow(
                            title: String(localized: "Disk Space"),
                            subtitle: formattedSize(capture.modelDownloadSizeBytes)
                        ) {
                            Button("Remove Speech Model", role: .destructive) {
                                capture.removeInstalledModel()
                            }
                            .buttonStyle(SettingsPillButtonStyle(tone: .destructive))
                            .disabled(capture.phase != .idle)
                        }
                    } else {
                        detail(String(localized: "Managed locally inside Application Support."))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                    }
                }
            }
        }
    }

    private var modelDisclosureValue: String {
        [
            String(localized: "Ready"),
            capture.canRemoveInstalledModel ? formattedSize(capture.modelDownloadSizeBytes) : nil,
            modelDisclosureExpanded ? String(localized: "Expanded") : String(localized: "Collapsed")
        ].compactMap { $0 }.joined(separator: ", ")
    }

    private func formattedSize(_ bytes: Int64) -> String {
        VoiceModelSize.text(bytes)
    }

    private func modelProgress(_ text: String) -> some View {
        HStack(spacing: 8) {
            Text("Status")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(palette.noteText(for: scheme))
            Spacer(minLength: 8)
            ProgressView().controlSize(.small).accessibilityHidden(true)
            Text(text)
                .font(.system(size: 12))
                .foregroundStyle(palette.secondaryText(for: scheme))
        }
        .accessibilityElement(children: .combine)
    }

    private func detail(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11.5))
            .foregroundStyle(palette.secondaryText(for: scheme))
            .fixedSize(horizontal: false, vertical: true)
    }

    private func importModel() {
        let panel = NSOpenPanel()
        panel.title = String(localized: "Choose Speech Model Folder")
        panel.prompt = String(localized: "Use Model")
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        let selected: (NSApplication.ModalResponse) -> Void = { response in
            if response == .OK, let folder = panel.url { capture.importModel(from: folder) }
        }
        if let window = NSApp.keyWindow {
            panel.beginSheetModal(for: window, completionHandler: selected)
        } else {
            panel.begin(completionHandler: selected)
        }
    }
}

/// Settings → Voice → Custom Words: names and terms Voice to Scratchpad and Dictate spell the user's way.
struct VoiceCustomWordsSection: View {
    /// Past this many entries a filter helps more than it clutters.
    static let filterThreshold = 12

    @ObservedObject var capture: VoiceCapture
    @Environment(\.rascPalette) private var palette
    @Environment(\.colorScheme) private var scheme
    @State private var term = ""
    @State private var alias = ""
    @State private var filter = ""
    @State private var message: String?
    @State private var removed: VoiceCustomWord?
    @State private var editing: UUID?
    @State private var editTerm = ""
    @State private var editAlias = ""
    @State private var hovered: UUID?
    @FocusState private var focusedField: Field?

    private enum Field {
        case term, alias, editTerm, editAlias
    }

    init(capture: VoiceCapture, editing: VoiceCustomWord? = nil, removed: VoiceCustomWord? = nil, message: String? = nil) {
        self.capture = capture
        _editing = State(initialValue: editing?.id)
        _editTerm = State(initialValue: editing?.term ?? "")
        _editAlias = State(initialValue: editing?.alias ?? "")
        _removed = State(initialValue: removed)
        _message = State(initialValue: message)
    }

    private var canAdd: Bool {
        term.contains { $0.isLetter || $0.isNumber }
    }

    /// Newest first, so a word just taught is where the eye is.
    static func listed(_ words: [VoiceCustomWord], matching filter: String) -> [VoiceCustomWord] {
        let query = filter.trimmingCharacters(in: .whitespaces)
        return words.reversed().filter { word in
            query.isEmpty
                || word.term.localizedStandardContains(query)
                || word.alias?.localizedStandardContains(query) == true
        }
    }

    var body: some View {
        SettingsSectionCard(
            title: String(localized: "Custom Words"),
            footer: String(localized: "If Rasc keeps hearing a word differently, add how it sounds. Your list stays on this Mac.")
        ) {
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Use your own words")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(palette.noteText(for: scheme))
                    secondary(String(localized: "Names and terms Rasc should spell your way. You can paste a list."))
                }
                HStack(spacing: 8) {
                    TextField("Word or phrase", text: $term)
                        .focused($focusedField, equals: .term)
                        .onSubmit(add)
                        .accessibilityLabel("Word or phrase")
                        .accessibilityHint("Paste a list separated by new lines or commas to add several.")
                    TextField("Sounds like (optional)", text: $alias)
                        .focused($focusedField, equals: .alias)
                        .onSubmit(add)
                        .accessibilityLabel("Sounds like, optional")
                        .accessibilityHint("How the word sounds when Rasc mishears it.")
                    Button("Add", action: add)
                        .buttonStyle(SettingsPillButtonStyle(tone: .prominent))
                        .disabled(!canAdd)
                }
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 12.5))

                if let note = VoiceCustomWord.everydayWordNote(alias: alias, term: term) { secondary(note) }
                if let message { secondary(message) }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)

            if !capture.customWords.isEmpty || removed != nil {
                SettingsRowDivider()
                list
            }
        }
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 0) {
            if capture.customWords.count > Self.filterThreshold {
                TextField("Filter \(capture.customWords.count) words", text: $filter)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12.5))
                    .accessibilityLabel("Filter Custom Words")
                    .padding(.horizontal, 8)
                    .padding(.bottom, 4)
            }
            let shown = Self.listed(capture.customWords, matching: capture.customWords.count > Self.filterThreshold ? filter : "")
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(shown) { word in
                    if editing == word.id {
                        editor(word)
                        if let note = VoiceCustomWord.everydayWordNote(alias: editAlias, term: editTerm) {
                            secondary(note).padding(.horizontal, 8).padding(.bottom, 6)
                        }
                    } else {
                        row(word)
                    }
                }
            }
            if shown.isEmpty, !capture.customWords.isEmpty {
                secondary(String(localized: "No words match."))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 8)
            }
            if let removed {
                HStack(spacing: 8) {
                    secondary(String(localized: "Removed “\(removed.term)”."))
                    Spacer(minLength: 8)
                    Button("Undo") { restore(removed) }
                        .buttonStyle(SettingsPillButtonStyle())
                        .accessibilityLabel("Undo remove \(removed.term)")
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 6)
    }

    private func row(_ word: VoiceCustomWord) -> some View {
        HStack(spacing: 8) {
            Button {
                startEditing(word)
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(word.term)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(palette.noteText(for: scheme))
                        .lineLimit(1)
                        .layoutPriority(1)
                    if let alias = word.alias {
                        secondary(String(localized: "sounds like \(alias)"))
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Edits this word")

            Button {
                remove(word)
            } label: {
                RascInkGlyph(kind: .cross, ink: palette.secondaryText(for: scheme), size: 10)
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .opacity(hovered == word.id ? 1 : 0.55)
            .help("Remove")
            .accessibilityLabel("Remove \(word.term)")
        }
        .padding(.leading, 8)
        .padding(.trailing, 4)
        .frame(height: 36)
        .background {
            if hovered == word.id {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(palette.subtleFill(for: scheme))
            }
        }
        .onHover { inside in
            if inside { hovered = word.id } else if hovered == word.id { hovered = nil }
        }
    }

    private func editor(_ word: VoiceCustomWord) -> some View {
        HStack(spacing: 8) {
            TextField("Word or phrase", text: $editTerm)
                .focused($focusedField, equals: .editTerm)
                .onSubmit { save(word) }
                .accessibilityLabel("Word or phrase")
            TextField("Sounds like (optional)", text: $editAlias)
                .focused($focusedField, equals: .editAlias)
                .onSubmit { save(word) }
                .accessibilityLabel("Sounds like, optional")
            Button("Save") { save(word) }
                .buttonStyle(SettingsPillButtonStyle(tone: .prominent))
            Button("Cancel") { editing = nil }
                .buttonStyle(SettingsPillButtonStyle())
        }
        .textFieldStyle(.roundedBorder)
        .font(.system(size: 12.5))
        .padding(.horizontal, 8)
        .frame(height: 36)
        .onExitCommand { editing = nil }
    }

    private func secondary(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11.5))
            .foregroundStyle(palette.secondaryText(for: scheme))
            .fixedSize(horizontal: false, vertical: true)
    }

    private func add() {
        guard canAdd else { return }
        let newTerm = term
        let newAlias = alias
        Task {
            let result = await capture.addCustomWords(newTerm, alias: newAlias)
            message = result.message
            removed = nil
            if result.added > 0 || result.message == nil {
                term = ""
                alias = ""
                focusedField = .term
            }
            if let message { RascAccessibility.announce(message) }
        }
    }

    private func startEditing(_ word: VoiceCustomWord) {
        editing = word.id
        editTerm = word.term
        editAlias = word.alias ?? ""
        message = nil
        focusedField = .editTerm
    }

    private func save(_ word: VoiceCustomWord) {
        let newTerm = editTerm
        let newAlias = editAlias
        Task {
            message = await capture.updateCustomWord(id: word.id, term: newTerm, alias: newAlias)
            if message == nil, editing == word.id { editing = nil }
        }
    }

    private func remove(_ word: VoiceCustomWord) {
        Task {
            message = await capture.removeCustomWord(id: word.id)
            guard message == nil else { return }
            removed = word
            RascAccessibility.announce(String(localized: "Removed \(word.term). Undo is available."))
        }
    }

    private func restore(_ word: VoiceCustomWord) {
        Task {
            message = await capture.restoreCustomWord(word)
            if message == nil { removed = nil }
        }
    }
}
