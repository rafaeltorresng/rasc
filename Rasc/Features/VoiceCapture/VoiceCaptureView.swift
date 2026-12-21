import RascCore
import AppKit
#if DEBUG
import Combine
#endif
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
            return needsManualGrant ? "Enable Rasc in Accessibility" : "Accessibility needed — copied"
        }
        let detail: String? = switch reason {
        case .noFocusedTextField: "No field focused — copied"
        case .insertionFailed: "Can't insert here — copied"
        case .deliveryUnconfirmed: "Check field — copied"
        case .noTargetApplication: "No target app — copied"
        case .noAccessibilityPermission, .emptyText, .none: nil
        }
        if let detail {
            return detail
        }
        return reachedLimit ? "5 min limit — ⌘V to paste" : "Copied — press ⌘V"
    }
}

/// Shared title, confirmation, and primary-action rules for Voice HUD surfaces
/// (`VoiceStatusView` and the Debug-gated `NotchSurface`).
enum VoiceHUDPresentation {
    struct PrimaryAction: Equatable, Sendable {
        enum Kind: Equatable, Sendable {
            case open
            case discard
            case copyClipboard
            case openAccessibilitySettings
            case requestAccessibility
            case openMicrophoneSettings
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
        awaitingMicrophonePermission: Bool
    ) -> String {
        if showsConfirmation {
            return "Discard \(formattedDuration(confirmCancelDurationSeconds))?"
        }
        let reachedLimit = interruptionReason == .timeLimit
        switch phase {
        case .checking where awaitingMicrophonePermission:
            return "Allow microphone access"
        case .idle, .checking, .starting:
            return "Getting ready…"
        case .listening:
            return intent == .dictate ? "Dictating" : "Listening"
        case .finishing:
            return "Finishing…"
        case .waitingForModel:
            return "Preparing speech…"
        case .transcribing:
            return "Transcribing…"
        case .stopping:
            return "Cancelling…"
        case .ready:
            return reachedLimit ? "Saved (5 min limit)" : "Thought saved"
        case .copied:
            return reachedLimit ? "Copied (5 min limit)" : "Copied"
        case .inserted, .insertedAndCopied:
            if reachedLimit {
                return "Inserted (5 min limit)"
            }
            return phase == .inserted ? "Inserted" : "Inserted & copied"
        case .copiedFallback:
            if fallbackNeedsCopy { return "Text ready — Copy" }
            return VoiceFallbackPresentation.fallbackTitle(
                reason: lastFallbackReason,
                hasAccessibilityAccess: hasAccessibilityAccess,
                reachedLimit: reachedLimit,
                needsManualGrant: accessibilitySetupGuidance
            )
        case .saving:
            return "Saving thought…"
        case .opening:
            return "Opening Scratchpad…"
        case .issue(.permission), .issue(.microphone):
            return phase == .issue(.permission) ? "Microphone access needed" : "Microphone unavailable"
        case .issue(.noSpeech):
            return "No speech heard"
        case .issue(.modelUnavailable):
            return "Speech model unavailable"
        case .issue(.modelTimeout):
            return "Speech is taking too long"
        case .issue(.lowDiskSpace):
            return "Free up disk space"
        case .issue(.transcription):
            return "Couldn’t transcribe"
        case .issue(.persistence):
            return "Couldn’t save thought"
        case .issue(.blocked):
            return "Close the open dialog"
        case .issue(.secureInputBlocked):
            return "Secure field active"
        }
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
                title: "Settings…",
                accessibilityLabel: "Open Accessibility Settings for Rasc",
                kind: .openAccessibilitySettings,
                isProminent: true
            )
        }
        return PrimaryAction(
            title: "Allow…",
            accessibilityLabel: "Grant Accessibility access to Rasc",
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
        canRetryAudio: Bool
    ) -> PrimaryAction? {
        if showsConfirmation {
            return PrimaryAction(
                title: "Discard ↵",
                accessibilityLabel: "Discard recording, press Return or Escape to confirm",
                kind: .discard,
                isProminent: false
            )
        }
        switch phase {
        case .ready:
            return PrimaryAction(
                title: "Open",
                accessibilityLabel: "Open Captured Thought in Scratchpad",
                kind: .open,
                isProminent: true
            )
        case .issue(let issue):
            if issue == .secureInputBlocked {
                return nil
            }
            if issue == .permission {
                return PrimaryAction(
                    title: "Settings",
                    accessibilityLabel: "Open Microphone Settings",
                    kind: .openMicrophoneSettings,
                    isProminent: true
                )
            } else if canRetryAudio {
                return PrimaryAction(
                    title: "Retry",
                    accessibilityLabel: "Retry transcription",
                    kind: .retry,
                    isProminent: true
                )
            } else if issue == .persistence {
                return PrimaryAction(
                    title: "Retry save",
                    accessibilityLabel: "Retry saving thought",
                    kind: .retrySave,
                    isProminent: true
                )
            } else {
                return PrimaryAction(
                    title: "Try again",
                    accessibilityLabel: "Try again",
                    kind: .tryAgain,
                    isProminent: true
                )
            }
        case .copiedFallback:
            if fallbackNeedsCopy {
                return PrimaryAction(
                    title: "Copy",
                    accessibilityLabel: "Copy",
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
    #if DEBUG
    private var notchCancellables = Set<AnyCancellable>()
    private var usesNotchSurface: Bool { NotchSurfaceFeatureFlag.isEnabled() }
    #endif

    private var isStatusSurfaceVisible: Bool {
        #if DEBUG
        if usesNotchSurface && NotchSurfaceController.shared.isVisible {
            return true
        }
        #endif
        return status?.isVisible == true
    }

    init(capture: VoiceCapture) {
        self.capture = capture
    }

    var hasBlockingSheet: Bool { NSApp.modalWindow != nil || NSApp.keyWindow?.attachedSheet != nil }

    func showStatus() {
        #if DEBUG
        if usesNotchSurface {
            let wasVisible = NotchSurfaceController.shared.isVisible
            if !wasVisible {
                capturePreviousFocus()
            }
            visibilityGeneration &+= 1
            showNotchSurface()
            restoreKeyboardFocusIfNeeded()
            return
        }
        #endif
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
            let capture = self.capture
            panel.contentView = NSHostingView(rootView: RascAppearanceView { VoiceStatusView(capture: capture) })
            panel.title = "Voice Capture"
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
        if let frame = screenFrame {
            panel.setFrameOrigin(CGPoint(x: frame.midX - panel.frame.width / 2, y: frame.minY + 18))
        }
        visibilityGeneration &+= 1
        if !wasVisible && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            panel.alphaValue = 0
            panel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { context in
                context.duration = RascMotion.microDuration
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().alphaValue = 1
            }
        } else {
            panel.alphaValue = 1
            panel.orderFrontRegardless()
        }
        restoreKeyboardFocusIfNeeded()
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
        #if DEBUG
        if !notchCancellables.isEmpty || NotchSurfaceController.shared.isVisible {
            hideNotchSurface()
            if status == nil { return }
        }
        #endif

        guard let panel = status, panel.isVisible else {
            status?.orderOut(nil)
            scheduleDeferredStatusRelease(generation: visibilityGeneration)
            return
        }
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            panel.orderOut(nil)
            panel.alphaValue = 1
            scheduleDeferredStatusRelease(generation: visibilityGeneration)
            return
        }

        let generation = visibilityGeneration
        NSAnimationContext.runAnimationGroup { context in
            context.duration = RascMotion.microDuration * 0.85
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            panel.animator().alphaValue = 0
        } completionHandler: { [weak self, weak panel] in
            MainActor.assumeIsolated {
                guard let self, let panel, self.visibilityGeneration == generation else { return }
                panel.orderOut(nil)
                panel.alphaValue = 1
                self.scheduleDeferredStatusRelease(generation: generation)
            }
        }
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

    #if DEBUG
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
        NotchSurfaceController.shared.hide()
    }

    private func syncNotchSurface() {
        let state = NotchSurfaceVoiceMapper.displayState(
            phase: capture.phase,
            intent: capture.activeIntent,
            elapsedSeconds: capture.recordingElapsedSeconds,
            inputLevelRMS: capture.inputLevel.rms,
            livePartial: capture.livePartial,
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
            awaitingMicrophonePermission: capture.awaitingMicrophonePermission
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
            canRetryAudio: capture.canRetryAudio
        )

        let onTapBody: (@MainActor () -> Void)?
        let primaryAction: (@MainActor () -> Void)?
        if let resolvedAction, resolvedAction.kind == .open {
            onTapBody = { VoiceHUDPresentation.perform(resolvedAction.kind, on: capture) }
            primaryAction = nil
        } else if let resolvedAction {
            onTapBody = nil
            primaryAction = { VoiceHUDPresentation.perform(resolvedAction.kind, on: capture) }
        } else {
            onTapBody = nil
            primaryAction = nil
        }
        let actions = NotchSurfaceActions(
            onTapBody: onTapBody,
            onPrimaryAction: primaryAction,
            onDismiss: { capture.requestCancel(fromEscape: false) }
        )
        NotchSurfaceController.shared.update(displayState: state, actions: actions)
    }
    #endif

    func announce(_ phase: VoiceCapture.Phase) {
        guard isStatusSurfaceVisible, let app = NSApp else { return }
        let message: String
        switch phase {
        case .checking where capture.awaitingMicrophonePermission:
            message = "Allow microphone access"
        case .listening:
            message = capture.activeIntent == .dictate ? "Dictating" : "Listening"
        case .waitingForModel:
            message = "Preparing speech"
        case .transcribing:
            message = "Transcribing"
        case .saving:
            message = "Saving thought"
        case .opening:
            message = "Opening Scratchpad"
        case .ready:
            message = "Thought saved. Open Scratchpad."
        case .copied:
            message = "Transcript copied."
        case .inserted:
            message = "Inserted at cursor."
        case .insertedAndCopied:
            message = "Inserted at cursor and copied."
        case .copiedFallback:
            if VoiceFallbackPresentation.showsAccessibilityAction(
                reason: capture.lastFallbackReason,
                hasAccessibilityAccess: capture.hasAccessibilityAccess
            ) {
                message = "Accessibility permission needed. Transcript copied. Paste with Command V, or allow Accessibility."
            } else {
                message = capture.fallbackNeedsCopy
                    ? "Transcript ready. Choose Copy to replace the clipboard."
                    : "Insertion unavailable. Transcript copied. Paste with Command V."
            }
        case .issue(let issue):
            message = issue.message
        default:
            return
        }
        NSAccessibility.post(
            element: app,
            notification: .announcementRequested,
            userInfo: [.announcement: message, .priority: NSAccessibilityPriorityLevel.medium.rawValue]
        )
    }

    func announceCancelConfirmation(seconds: Int) {
        guard isStatusSurfaceVisible, let app = NSApp else { return }
        NSAccessibility.post(
            element: app,
            notification: .announcementRequested,
            userInfo: [
                .announcement: "Discard \(seconds) second recording? Press Return or Escape to discard, or choose Keep.",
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
                .announcement: "Recording stops in \(seconds) seconds",
                .priority: NSAccessibilityPriorityLevel.high.rawValue
            ]
        )
    }
}

private final class VoiceStatusPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

struct VoiceStatusView: View {
    @ObservedObject var capture: VoiceCapture
    @Environment(\.rascPalette) private var palette
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let outline = Capsule(style: .circular)

    private var showsConfirmation: Bool {
        VoiceHUDPresentation.showsConfirmation(
            phase: capture.phase,
            isConfirmingCancel: capture.isConfirmingCancel
        )
    }

    private var isDrawnActive: Bool {
        guard !showsConfirmation else { return false }
        switch capture.phase {
        case .listening, .finishing, .waitingForModel, .transcribing, .checking, .starting, .saving, .opening:
            return true
        default:
            return false
        }
    }

    private var surfaceAnimationKey: String {
        "\(showsConfirmation)-\(capture.phase)-\(capture.fallbackNeedsCopy)"
    }

    private var actionSlotTransition: AnyTransition {
        reduceMotion
            ? .opacity
            : .opacity.combined(with: .scale(scale: 0.94, anchor: .trailing))
    }

    var body: some View {
        HStack(spacing: 10) {
            leadingBadge

            if let partial = livePartial {
                // Display-only, newest words last; the committed text comes on Stop.
                Text(partial)
                    .font(.system(size: 12))
                    .foregroundStyle(palette.secondaryText(for: scheme))
                    .lineLimit(2)
                    .truncationMode(.head)
                    .layoutPriority(0)
                    .accessibilityHidden(true)
            } else {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(palette.noteText(for: scheme))
                    .monospacedDigit()
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .layoutPriority(0)
                    .contentTransition(reduceMotion ? .identity : .opacity)
                    .animation(RascMotion.micro(reduceMotion: reduceMotion), value: title)
            }

            Spacer(minLength: 4)

            actions
                .layoutPriority(1)
        }
        .padding(.horizontal, 10)
        .frame(minWidth: 288, maxWidth: 440, minHeight: 48, maxHeight: 48)
        .fixedSize(horizontal: true, vertical: false)
        .clipShape(outline)
        .background {
            outline
                .fill(palette.raisedFill(for: scheme))
                .shadow(color: .black.opacity(scheme == .dark ? 0.34 : 0.13), radius: 10, y: 4)
        }
        .overlay {
            outline
                .inset(by: 1)
                .strokeBorder(innerHighlightGradient, lineWidth: 1)
                .allowsHitTesting(false)
        }
        .overlay {
            outline.strokeBorder(
                borderColor,
                lineWidth: contrast == .increased ? 2 : 1
            )
            .allowsHitTesting(false)
        }
        .animation(RascMotion.morph(reduceMotion: reduceMotion), value: surfaceAnimationKey)
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(capture.activeIntent == .dictate ? "Dictation" : "Voice Capture")
        .accessibilityValue(livePartial == nil ? "" : capture.livePartialAccessibilityValue)
    }

    /// Partial text replaces the title only while listening and outside the discard prompt.
    private var livePartial: String? {
        guard capture.phase == .listening, !showsConfirmation, !capture.livePartial.isEmpty else { return nil }
        return capture.livePartial
    }

    private var leadingBadge: some View {
        ZStack {
            if isDrawnActive {
                VoiceDrawnBadge(
                    phase: capture.phase,
                    input: capture.inputLevel
                )
                .transition(.opacity)
                .accessibilityHidden(true)
            } else {
                Image(systemName: icon)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(badgeForeground)
                    .frame(width: 28, height: 28)
                    .background(badgeFill, in: Circle())
                    .overlay {
                        Circle().strokeBorder(badgeStroke, lineWidth: 1)
                    }
                    .transition(.opacity)
                    .accessibilityHidden(true)
            }
        }
        .frame(width: 28, height: 28)
        .animation(RascMotion.micro(reduceMotion: reduceMotion), value: isDrawnActive)
    }

    private var badgeForeground: Color {
        if showsConfirmation {
            return palette.focus(for: scheme)
        }
        switch capture.phase {
        case .ready, .copied, .inserted, .insertedAndCopied:
            return palette.focus(for: scheme)
        case .issue:
            return palette.destructiveText(for: scheme)
        default:
            return palette.secondaryText(for: scheme)
        }
    }

    private var badgeFill: Color {
        if showsConfirmation {
            return palette.focus(for: scheme).opacity(scheme == .dark ? 0.18 : 0.11)
        }
        switch capture.phase {
        case .ready, .copied, .inserted, .insertedAndCopied:
            return palette.focus(for: scheme).opacity(scheme == .dark ? 0.18 : 0.11)
        case .issue:
            return palette.destructiveText(for: scheme).opacity(scheme == .dark ? 0.18 : 0.10)
        default:
            return palette.subtleFill(for: scheme)
        }
    }

    private var badgeStroke: Color {
        if showsConfirmation {
            return palette.focus(for: scheme).opacity(0.24)
        }
        switch capture.phase {
        case .ready, .copied, .inserted, .insertedAndCopied:
            return palette.focus(for: scheme).opacity(0.22)
        case .issue:
            return palette.destructiveText(for: scheme).opacity(0.20)
        default:
            return palette.border(for: scheme).opacity(0.45)
        }
    }

    private var innerHighlightGradient: LinearGradient {
        LinearGradient(
            colors: [
                Color.white.opacity(scheme == .dark ? 0.09 : 0.55),
                Color.white.opacity(0)
            ],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    private var borderColor: Color {
        if showsConfirmation {
            return palette.focus(for: scheme).opacity(0.75)
        }
        if case .issue = capture.phase {
            return palette.destructiveText(for: scheme).opacity(scheme == .dark ? 0.36 : 0.28)
        }
        return palette.border(for: scheme)
    }

    @ViewBuilder private var actions: some View {
        if showsConfirmation {
            Group {
                action(
                    "Keep",
                    accessibilityLabel: "Keep recording",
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
                action("Dismiss", icon: "xmark") { capture.cancel() }
                    .id("voice-hud-close")
            case .listening:
                HStack(spacing: 10) {
                    HStack(spacing: 8) {
                        if let remaining = capture.timeLimitWarningSeconds {
                            Text("\(remaining)s left")
                                .font(.system(size: 11.5, weight: .semibold))
                                .monospacedDigit()
                                .foregroundStyle(palette.focus(for: scheme))
                                .contentTransition(reduceMotion ? .identity : .numericText())
                                .accessibilityLabel("\(remaining) seconds remaining")
                        } else {
                            Text(formattedDuration(capture.recordingElapsedSeconds))
                                .font(.system(size: 11.5, weight: .medium))
                                .monospacedDigit()
                                .foregroundStyle(palette.metadataText(for: scheme))
                                .contentTransition(reduceMotion ? .identity : .numericText())
                                .accessibilityLabel("Recording duration \(capture.recordingElapsedSeconds) seconds")
                        }
                        VoiceLevelMeter(input: capture.inputLevel)
                    }
                    .padding(.trailing, 2)
                    action(
                        "Finish recording",
                        icon: "stop.fill",
                        accessibilityLabel: "Finish recording",
                        foreground: palette.noteText(for: scheme),
                        restingFill: palette.subtleFill(for: scheme)
                    ) {
                        capture.finish()
                    }
                }
                .transition(actionSlotTransition)
                action("Cancel recording", icon: "xmark") { capture.requestCancel(fromEscape: false) }
                    .id("voice-hud-close")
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
                action(issue == .persistence ? "Discard capture" : "Dismiss", icon: "xmark") { capture.cancel() }
                    .id("voice-hud-close")
            case .checking, .starting, .finishing, .waitingForModel, .transcribing:
                action("Cancel recording", icon: "xmark") { capture.requestCancel(fromEscape: false) }
                    .id("voice-hud-close")
            case .copied, .inserted, .insertedAndCopied:
                action("Dismiss", icon: "xmark") { capture.cancel() }
                    .id("voice-hud-close")
            case .copiedFallback:
                if capture.fallbackNeedsCopy {
                    action("Copy", isProminent: true) {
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
                action("Dismiss", icon: "xmark") { capture.cancel() }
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
            canRetryAudio: capture.canRetryAudio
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
            awaitingMicrophonePermission: capture.awaitingMicrophonePermission
        )
    }

    private var icon: String {
        if showsConfirmation {
            return "exclamationmark"
        }
        switch capture.phase {
        case .ready, .copied, .inserted, .insertedAndCopied:
            return "checkmark"
        case .copiedFallback:
            return "doc.on.clipboard"
        case .listening, .finishing:
            return capture.activeIntent == .dictate ? "waveform" : "mic.fill"
        case .waitingForModel, .transcribing, .saving, .opening:
            return "ellipsis"
        case .issue(.permission), .issue(.microphone):
            return "mic.slash"
        case .issue(.noSpeech):
            return "waveform.slash"
        case .issue(.secureInputBlocked):
            return "lock.fill"
        case .issue:
            return "exclamationmark"
        default:
            return "mic"
        }
    }

    private func formattedDuration(_ seconds: Int) -> String {
        VoiceHUDPresentation.formattedDuration(seconds)
    }

    private func action(
        _ title: String,
        icon: String? = nil,
        accessibilityLabel: String? = nil,
        foreground: Color? = nil,
        isProminent: Bool = false,
        restingFill: Color? = nil,
        hoverFill: Color? = nil,
        call: @escaping () -> Void
    ) -> some View {
        Button(action: call) {
            Group {
                if let icon {
                    Image(systemName: icon)
                        .font(.system(size: 10.5, weight: .semibold))
                        .frame(width: 28, height: 28)
                } else {
                    Text(title)
                        .font(.system(size: 12, weight: isProminent ? .semibold : .medium))
                        .padding(.horizontal, 11)
                        .frame(height: 28)
                }
            }
            .foregroundStyle(
                foreground
                    ?? (isProminent
                        ? palette.actionPrimaryLabel(for: scheme)
                        : (icon == nil ? palette.noteText(for: scheme) : palette.secondaryText(for: scheme)))
            )
            .background {
                Capsule(style: .continuous)
                    .fill(
                        isProminent
                            ? palette.actionPrimaryFill(for: scheme)
                            : (restingFill ?? .clear)
                    )
            }
            .frame(minWidth: icon == nil ? 44 : 30, minHeight: 34)
            .contentShape(Capsule())
        }
        .buttonStyle(
            VoiceStatusButton(
                hoverFill: hoverFill ?? (
                    isProminent
                        ? palette.actionPrimaryFill(for: scheme).opacity(0.86)
                        : palette.subtleFill(for: scheme)
                ),
                reduceMotion: reduceMotion
            )
        )
        .accessibilityLabel(accessibilityLabel ?? title)
        .help(accessibilityLabel ?? title)
    }
}

private struct VoiceStatusButton: ButtonStyle {
    let hoverFill: Color
    let reduceMotion: Bool
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background {
                if configuration.isPressed || isHovered {
                    Capsule(style: .continuous)
                        .fill(hoverFill)
                        .frame(height: 28)
                }
            }
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.96 : 1)
            .animation(RascMotion.micro(reduceMotion: reduceMotion), value: isHovered)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.08), value: configuration.isPressed)
            .onHover { isHovered = $0 }
    }
}

@MainActor
final class VoiceInputLevel: ObservableObject {
    @Published private(set) var rms: Float = 0

    func update(_ level: Float) {
        if rms != level { rms = level }
    }
}

private struct VoiceDrawnBadge: View {
    let phase: VoiceCapture.Phase
    @ObservedObject var input: VoiceInputLevel

    @Environment(\.rascPalette) private var palette
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var smoothedLevel: Double = 0

    private var rawNormalizedLevel: Double {
        min(1, max(0, Double((20 * log10(max(input.rms, 0.00001)) + 56) / 40)))
    }

    private var drawnPhase: RascDrawnPhase {
        let level = smoothedLevel > 0 || rawNormalizedLevel == 0 ? smoothedLevel : rawNormalizedLevel
        switch phase {
        case .listening, .finishing:
            return .listening(level: level)
        case .waitingForModel, .transcribing:
            return .shaping
        default:
            return .preparing
        }
    }

    var body: some View {
        ZStack {
            Circle()
                .fill(palette.subtleFill(for: scheme))
            Circle()
                .strokeBorder(palette.border(for: scheme).opacity(0.55), lineWidth: 1)
            RascDrawnMark(phase: drawnPhase)
        }
        .frame(width: 28, height: 28)
        .onChange(of: input.rms) { _, _ in
            let next = rawNormalizedLevel
            let duration = next > smoothedLevel ? 0.065 : 0.14
            if reduceMotion {
                smoothedLevel = next
            } else {
                withAnimation(.easeOut(duration: duration)) {
                    smoothedLevel = next
                }
            }
        }
    }
}

private struct VoiceLevelMeter: View {
    @ObservedObject var input: VoiceInputLevel
    @Environment(\.rascPalette) private var palette
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var smoothedLevel: Double = 0

    // Organic cadence echoing `voice-wave` drawn ink strokes from rasc.app
    private static let barWeights: [Double] = [0.36, 0.68, 0.94, 0.72, 1.0, 0.62, 0.34]
    private static let restingHeights: [Double] = [2.2, 2.9, 3.5, 3.0, 3.8, 2.8, 2.2]

    var body: some View {
        let normalized = min(1, max(0, Double((20 * log10(max(input.rms, 0.00001)) + 56) / 40)))
        let level = smoothedLevel > 0 || normalized == 0 ? smoothedLevel : normalized
        let isSpeaking = level > 0.14

        HStack(spacing: 2) {
            ForEach(0..<Self.barWeights.count, id: \.self) { index in
                let weight = Self.barWeights[index]
                let shaped = pow(level, 0.85) * weight
                let barHeight = Self.restingHeights[index] + shaped * 13.5
                Capsule(style: .continuous)
                    .fill(isSpeaking ? palette.noteText(for: scheme) : palette.secondaryText(for: scheme))
                    .frame(width: 1.75, height: barHeight)
                    .opacity(isSpeaking ? 0.36 + shaped * 0.60 : 0.36)
            }
        }
        .frame(width: 26, height: 18)
        .onChange(of: input.rms) { _, _ in
            let next = normalized
            let duration = next > smoothedLevel ? 0.065 : 0.14
            if reduceMotion {
                smoothedLevel = next
            } else {
                withAnimation(.easeOut(duration: duration)) {
                    smoothedLevel = next
                }
            }
        }
        .accessibilityHidden(true)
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
                SettingsSectionCard(title: "Voice Capture") {
                    SettingsRow(
                        title: "Enable Voice",
                        subtitle: "On-device speech recognition. Audio stays in memory and is never sent off this Mac."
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
                    }
                }

                if capture.enabled {
                    SettingsSectionCard(title: "Voice to Scratchpad") {
                        RascDrawnBadgeGlyph(kind: .inkLine)
                            .accessibilityHidden(true)
                    } content: {
                        UnifiedShortcutRow(
                            action: .voiceScratchpad,
                            title: "Shortcut",
                            subtitle: "Record directly into a new thought in Scratchpad. Tap to start and stop, or hold while you talk.",
                            showsRestoreDefault: false
                        )
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                    }

                    SettingsSectionCard(title: "Dictate") {
                        RascDrawnBadgeGlyph(kind: .voiceStroke)
                            .accessibilityHidden(true)
                    } content: {
                        UnifiedShortcutRow(
                            action: .voiceDictate,
                            title: "Shortcut",
                            subtitle: "Dictate where you’re typing without opening Rasc. Tap to start and stop, or hold while you talk.",
                            showsRestoreDefault: false
                        )
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)

                        SettingsRowDivider()

                        SettingsRow(
                            title: "After dictating",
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
                                title: "Also keep on clipboard",
                                subtitle: "Keep the dictated text on the clipboard after inserting so you can paste again with ⌘V."
                            ) {
                                Toggle("Also keep on clipboard", isOn: Binding(
                                    get: { capture.dictationAlsoCopiesToClipboard },
                                    set: { capture.setDictationAlsoCopiesToClipboard($0) }
                                ))
                                .labelsHidden()
                                .toggleStyle(.switch)
                                .accessibilityHint("Keep the dictated text on the clipboard after inserting so you can paste again with Command V.")
                            }
                        }

                        SettingsRowDivider()

                        SettingsRow(
                            title: "Save a copy in Rasc",
                            subtitle: "Keep dictated transcripts as unfinished thoughts inside Rasc."
                        ) {
                            Toggle("Save a copy in Rasc", isOn: Binding(
                                get: { capture.standaloneKeepsHistory },
                                set: { capture.setStandaloneKeepsHistory($0) }
                            ))
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .accessibilityHint("Keep dictated transcripts as unfinished thoughts inside Rasc.")
                        }
                    }

                    VoiceCustomWordsSection(capture: capture)

                    if needsContextualAccessibilityPrompt {
                        SettingsSectionCard(title: "Permissions") {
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

                    if showsStatusSection {
                        SettingsSectionCard(title: "Session") {
                            recordingActions
                                .padding(.horizontal, 14)
                                .padding(.vertical, 11)
                        }
                    }

                    SettingsSectionCard(title: "Speech Model") {
                        setupRows
                    }
                }
            } else {
                SettingsSectionCard(title: "Voice Capture") {
                    detail("Voice requires an Apple silicon Mac with macOS 15 or later.")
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

    private var savedInputDeviceIsMissing: Bool {
        guard let uid = capture.inputDeviceUID else { return false }
        return !inputDevices.devices.contains { $0.uid == uid }
    }

    private var microphoneSubtitle: String {
        if savedInputDeviceIsMissing {
            return "\(capture.inputDeviceName ?? "The chosen microphone") isn’t connected. Rasc uses the system default until it is."
        }
        return "Used by Voice to Scratchpad and Dictate."
    }

    private var microphoneRow: some View {
        SettingsRow(title: "Microphone", subtitle: microphoneSubtitle) {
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
                    Text("\(capture.inputDeviceName ?? "Saved microphone") (not connected)").tag(Optional(uid))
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
            return "Needed to insert text at your cursor and detect single-modifier shortcuts outside Rasc."
        case (true, false):
            return "Needed to insert dictated text directly into other apps. Without it, Rasc copies to the clipboard instead."
        case (false, true):
            return "Single-modifier triggers work inside Rasc now. Allow Accessibility to use them globally across macOS."
        case (false, false):
            return ""
        }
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
                detail("Thought ready in Scratchpad.")
                Spacer(minLength: 8)
                Button("Open Scratchpad") { capture.activate() }
                    .buttonStyle(SettingsPillButtonStyle(tone: .prominent))
            }
        case .copied:
            detail("Copied to clipboard.")
        case .inserted:
            detail("Inserted at cursor.")
        case .insertedAndCopied:
            detail("Inserted at cursor and copied to clipboard.")
        case .copiedFallback:
            if capture.fallbackNeedsCopy {
                HStack(spacing: 10) {
                    detail("Text ready — clipboard kept unchanged until you copy.")
                    Spacer(minLength: 8)
                    Button("Copy") { capture.copyPendingClipboardTranscript() }
                        .buttonStyle(SettingsPillButtonStyle(tone: .prominent))
                }
            } else {
                detail("Insertion unavailable; copied to clipboard. Press Command V.")
            }
        case .saving, .opening:
            detail("Opening your thought in Scratchpad…")
        case .checking, .starting:
            HStack(spacing: 10) {
                detail(capture.awaitingMicrophonePermission
                    ? "Allow microphone access in the macOS prompt."
                    : "Getting the microphone ready…")
                Spacer(minLength: 8)
                Button("Cancel") { capture.requestCancel() }
                    .buttonStyle(SettingsPillButtonStyle())
            }
        case .finishing, .waitingForModel, .transcribing:
            HStack(spacing: 10) {
                detail("Preparing your transcript…")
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
                        ? "Open Microphone Settings…"
                        : capture.canRetryAudio
                            ? "Retry Transcription"
                            : (issue == .persistence ? "Retry Save" : "Try Again")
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
            modelProgress("Checking…")
                .padding(.horizontal, 14)
                .padding(.vertical, 11)
        case .missing:
            VStack(alignment: .leading, spacing: 10) {
                detail("Downloads once for offline, on-device transcription. Nothing leaves this Mac.")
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
        case .downloading(let downloaded, let total):
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Text("Downloading Speech Model")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(palette.noteText(for: scheme))
                    Spacer(minLength: 8)
                    Text("\(formattedSize(downloaded)) of \(formattedSize(total))")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(palette.secondaryText(for: scheme))
                        .monospacedDigit()
                }
                ProgressView(value: Double(min(downloaded, max(total, 1))), total: Double(max(total, 1)))
                    .accessibilityLabel("Downloading speech model")
                    .accessibilityValue("\(formattedSize(downloaded)) of \(formattedSize(total))")
                HStack {
                    Spacer(minLength: 0)
                    Button("Cancel Download") { capture.cancelModelDownload() }
                        .buttonStyle(SettingsPillButtonStyle())
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
        case .importing:
            modelProgress("Verifying…")
                .padding(.horizontal, 14)
                .padding(.vertical, 11)
        case .preparing:
            VStack(alignment: .leading, spacing: 6) {
                modelProgress("Preparing…")
                detail("The first preparation may take 20 seconds or more.")
            }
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

                        Text("On-device Model")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(palette.noteText(for: scheme))

                        Spacer(minLength: 8)

                        SettingsStatusBadge(
                            text: capture.canRemoveInstalledModel
                                ? "Ready (\(formattedSize(capture.modelDownloadSizeBytes)))"
                                : "Ready",
                            tone: .positive
                        )
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 11)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("On-device Model")
                .accessibilityValue(
                    "\(capture.canRemoveInstalledModel ? "Ready, \(formattedSize(capture.modelDownloadSizeBytes))" : "Ready"), \(modelDisclosureExpanded ? "Expanded" : "Collapsed")"
                )

                if modelDisclosureExpanded {
                    SettingsRowDivider()
                    if capture.canRemoveInstalledModel {
                        SettingsRow(
                            title: "Disk Space",
                            subtitle: formattedSize(capture.modelDownloadSizeBytes)
                        ) {
                            Button("Remove Speech Model", role: .destructive) {
                                capture.removeInstalledModel()
                            }
                            .buttonStyle(SettingsPillButtonStyle(tone: .destructive))
                            .disabled(capture.phase != .idle)
                        }
                    } else {
                        detail("Managed locally inside Application Support.")
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                    }
                }
            }
        case .downloadFailed:
            VStack(alignment: .leading, spacing: 10) {
                detail("Rasc couldn’t finish downloading the speech model. Check your connection and try again.")
                HStack(spacing: 8) {
                    Button("Retry Download") { capture.downloadModel() }
                        .buttonStyle(SettingsPillButtonStyle(tone: .prominent))
                    Button("Choose Model Folder…") { importModel() }
                        .buttonStyle(SettingsPillButtonStyle())
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
        case .failed:
            VStack(alignment: .leading, spacing: 10) {
                detail("Rasc couldn’t prepare the speech model.")
                HStack(spacing: 8) {
                    Button("Check Model Again") { capture.checkSetup(prepare: true) }
                        .buttonStyle(SettingsPillButtonStyle(tone: .prominent))
                    Button("Choose Model Folder…") { importModel() }
                        .buttonStyle(SettingsPillButtonStyle())
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
        case .lowDiskSpace:
            VStack(alignment: .leading, spacing: 10) {
                detail("Free up disk space to install and prepare the speech model.")
                Button("Check Model Again") { capture.checkSetup(prepare: true) }
                    .buttonStyle(SettingsPillButtonStyle())
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
        }
    }

    private func formattedSize(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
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
        panel.title = "Choose Voice Capture Model"
        panel.prompt = "Use Model"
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
private struct VoiceCustomWordsSection: View {
    @ObservedObject var capture: VoiceCapture
    @Environment(\.rascPalette) private var palette
    @Environment(\.colorScheme) private var scheme
    @State private var term = ""
    @State private var alias = ""
    @State private var problem: String?
    @FocusState private var focusedField: Field?

    private enum Field {
        case term
        case alias
    }

    private var canAdd: Bool {
        term.contains { $0.isLetter || $0.isNumber }
    }

    var body: some View {
        SettingsSectionCard(
            title: "Custom Words",
            footer: "If Rasc keeps hearing a word differently, add how it sounds. Your list stays on this Mac."
        ) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Names and terms Rasc should spell your way.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(palette.secondaryText(for: scheme))
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    TextField("Word or phrase", text: limited($term))
                        .focused($focusedField, equals: .term)
                        .onSubmit { focusedField = .alias }
                        .accessibilityLabel("Word or phrase")
                    TextField("Sounds like (optional)", text: limited($alias))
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

                if let problem {
                    Text(problem)
                        .font(.system(size: 11.5))
                        .foregroundStyle(palette.secondaryText(for: scheme))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)

            ForEach(capture.customWords) { word in
                SettingsRowDivider()
                row(word)
            }
        }
    }

    private func row(_ word: VoiceCustomWord) -> some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(word.term)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(palette.noteText(for: scheme))
                    .lineLimit(1)
                if let alias = word.alias {
                    Text("Sounds like “\(alias)”")
                        .font(.system(size: 11.5))
                        .foregroundStyle(palette.secondaryText(for: scheme))
                        .lineLimit(1)
                }
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 8)
            Button {
                remove(word)
            } label: {
                Image(systemName: "minus.circle")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(palette.secondaryText(for: scheme))
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Remove")
            .accessibilityLabel("Remove \(word.term)")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    private func limited(_ binding: Binding<String>) -> Binding<String> {
        Binding(
            get: { binding.wrappedValue },
            set: { binding.wrappedValue = String($0.prefix(VoiceCustomWord.maximumLength)) }
        )
    }

    private func add() {
        guard canAdd else { return }
        let newTerm = term
        let newAlias = alias
        Task {
            problem = await capture.addCustomWord(term: newTerm, alias: newAlias)
            if problem == nil {
                term = ""
                alias = ""
                focusedField = .term
            }
        }
    }

    private func remove(_ word: VoiceCustomWord) {
        Task {
            problem = await capture.removeCustomWord(id: word.id)
        }
    }
}
