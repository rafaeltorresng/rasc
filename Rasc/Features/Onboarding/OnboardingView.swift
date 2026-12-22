import RascCore
import AppKit
import SwiftUI

private enum OnboardingLayout {
    static let contentMaxWidth: CGFloat = 540
    static let welcomeMaxWidth: CGFloat = 480
    static let cardMaxWidth: CGFloat = 480
    static let completionMaxWidth: CGFloat = 500
    static let ctaMinWidth: CGFloat = 176
    static let commandTitleWidth: CGFloat = 138
}

struct OnboardingView: View {
    @Bindable var coordinator: OnboardingCoordinator

    @ObservedObject private var voiceCapture: VoiceCapture
    @ObservedObject private var globalShortcuts: GlobalShortcutStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.rascPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    private enum FocusTarget: Hashable {
        case welcomePrimary
        case shortcutContinue
        case resumeOpen
        case voiceContinue
        case dictateContinue
        case completionFinish
    }
    @FocusState private var focusedTarget: FocusTarget?
    @FocusState private var dictationPracticeFocused: Bool
    @State private var dictationPracticeDraft = ""
    @State private var dictationDelivered = false
    @State private var shortcutRevision = 0

    init(coordinator: OnboardingCoordinator) {
        self.coordinator = coordinator
        _voiceCapture = ObservedObject(wrappedValue: coordinator.voiceCaptureSession)
        _globalShortcuts = ObservedObject(wrappedValue: coordinator.shortcutStoreInstance)
    }

    var body: some View {
        let _ = shortcutRevision
        let _ = voiceCapture.enabled
        let _ = voiceCapture.setup
        let _ = globalShortcuts.trigger(for: .toggleScratchpad)

        ZStack {
            OnboardingBackground()

            VStack(spacing: 0) {
                topChrome
                    .padding(.horizontal, 20)
                    .padding(.top, 14)

                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 0) {
                        stepBody
                            .frame(maxWidth: OnboardingLayout.contentMaxWidth)
                            .padding(.horizontal, 32)
                            .padding(.vertical, 26)
                            .transition(RascMotion.stageTransition(reduceMotion: reduceMotion))
                            .id(stageTransitionKey)
                    }
                    .frame(maxWidth: .infinity, minHeight: 540)
                }
            }
        }
        // Ideal size matches the standard onboarding frame; shrinks cleanly to
        // onboardingMinimum and scrolls when needed on smaller displays or larger text.
        .frame(
            minWidth: RascWindowMetrics.onboardingMinimum.width,
            idealWidth: RascWindowMetrics.onboarding.width,
            maxWidth: .infinity,
            minHeight: RascWindowMetrics.onboardingMinimum.height,
            idealHeight: RascWindowMetrics.onboarding.height,
            maxHeight: .infinity
        )
        .tint(Color.primary)
        .animation(RascMotion.surface(reduceMotion: reduceMotion), value: stageTransitionKey)
        .onAppear {
            focusCurrentStep()
            announceCurrentStep()
            coordinator.refreshEnvironmentSync()
            coordinator.beginAccessibilityTrustWatchIfNeeded()
        }
        .onDisappear {
            coordinator.stopAccessibilityTrustWatch()
        }
        .onChange(of: stageTransitionKey) {
            focusCurrentStep()
            announceCurrentStep()
            coordinator.beginAccessibilityTrustWatchIfNeeded()
        }
        .onChange(of: voiceCapture.hasAccessibilityAccess) { _, _ in
            coordinator.refreshEnvironmentSync()
        }
        .onGlobalShortcutChange {
            shortcutRevision += 1
            coordinator.refreshEnvironmentSync()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            coordinator.refreshEnvironmentSync()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
            coordinator.refreshEnvironmentSync()
        }
        .onExitCommand {
            if coordinator.presentedStep == .completion {
                coordinator.finish()
            } else if coordinator.isReplaying || coordinator.presentedStep == .welcome {
                coordinator.skipSetup()
            }
        }
    }

    private var stageTransitionKey: String {
        "\(coordinator.presentedStep.rawValue)-\(coordinator.captureSubstep.rawValue)"
    }

    @ViewBuilder
    private var topChrome: some View {
        // Progress is truly centered; Skip is layered on the trailing edge so
        // its presence (or absence) never shifts the dots.
        ZStack {
            if let progress = onboardingProgress {
                onboardingProgressIndicator(progress)
            }

            HStack {
                Spacer(minLength: 0)
                Group {
                    if showsOnboardingSkip {
                        Button("Skip") {
                            coordinator.skipSetup()
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(secondaryText)
                        .accessibilityLabel("Skip setup")
                        .help("Skip setup and open normal Rasc behavior")
                    } else {
                        Color.clear
                            .frame(width: 36, height: 16)
                    }
                }
                .frame(minWidth: 48, alignment: .trailing)
            }
        }
        .frame(height: 16)
    }

    @ViewBuilder
    private var stepBody: some View {
        switch coordinator.presentedStep {
        case .welcome:
            welcomeContent
        case .shortcut:
            waitingForShortcutContent
        case .capturePractice, .refinePractice:
            if coordinator.captureSubstep == .waitingToResume {
                waitingToResumeContent
            } else if coordinator.captureSubstep == .waitingForShortcut {
                waitingForShortcutContent
            } else {
                Color.clear
            }
        case .voiceSetup:
            voiceSetupContent
        case .dictatePractice:
            dictatePracticeContent
        case .completion:
            completionContent
        case .finished:
            Color.clear
        }
    }

    private var showsOnboardingSkip: Bool {
        switch coordinator.presentedStep {
        case .welcome, .shortcut, .capturePractice, .refinePractice, .voiceSetup, .dictatePractice:
            true
        case .completion, .finished:
            false
        }
    }

    private var onboardingProgress: (current: Int, total: Int)? {
        let total = coordinator.progressStepCount
        switch coordinator.presentedStep {
        case .welcome, .finished:
            return nil
        case .shortcut, .capturePractice, .refinePractice:
            return (1, total)
        case .voiceSetup:
            return (2, total)
        case .dictatePractice:
            return (3, total)
        case .completion:
            return (total, total)
        }
    }

    private var secondaryText: Color {
        palette.secondaryText(for: colorScheme)
    }

    private var metadataText: Color {
        palette.metadataText(for: colorScheme)
    }

    // MARK: - Welcome

    private var welcomeContent: some View {
        VStack(spacing: 28) {
            VStack(spacing: 14) {
                RascLogo(size: 56)

                Text("Rasc")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(palette.noteText(for: colorScheme))

                VStack(spacing: 8) {
                    Text("A place for unfinished thoughts.")
                        .font(.system(size: 26, weight: .medium))
                        .tracking(-0.45)
                        .foregroundStyle(palette.noteText(for: colorScheme))
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)

                    Text(welcomeSubtitle)
                        .font(.system(size: 14))
                        .lineSpacing(2)
                        .foregroundStyle(secondaryText)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            VStack(spacing: 12) {
                Button("Get started") {
                    coordinator.continueFromWelcome()
                }
                .buttonStyle(OnboardingProminentButtonStyle(fullWidth: false))
                .frame(minWidth: OnboardingLayout.ctaMinWidth)
                .keyboardShortcut(.defaultAction)
                .focused($focusedTarget, equals: .welcomePrimary)
                .accessibilityLabel("Get started")

                HStack(spacing: 8) {
                    Text("Free")
                    Text("·")
                    Text("Private on this Mac")
                    Text("·")
                    Text("No account")
                }
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(metadataText)
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Free. Private on this Mac. No account required.")
            }
        }
        .frame(maxWidth: OnboardingLayout.welcomeMaxWidth)
        .accessibilityElement(children: .contain)
    }

    private var welcomeSubtitle: String {
        if coordinator.environment.isVoiceSupported {
            return "Write or speak in a quick floating scratchpad, or dictate into any app."
        }
        return "Summon a quiet floating scratchpad over anything you’re working on, and pick up anytime."
    }

    // MARK: - Scratchpad Practice

    private var waitingForShortcutContent: some View {
        let shortcutLabel = GlobalShortcutFormatting.currentToggleShortcutDisplay()
        let hasVoiceScratchShortcut = globalShortcuts.trigger(for: .voiceScratchpad) != nil
        let voiceScratchShortcut = globalShortcuts.displayString(for: .voiceScratchpad)

        return VStack(spacing: 20) {
            VStack(spacing: 7) {
                Text("Summon Scratchpad anywhere.")
                    .font(.system(size: 24, weight: .medium))
                    .tracking(-0.4)
                    .foregroundStyle(palette.noteText(for: colorScheme))
                    .multilineTextAlignment(.center)
                    .accessibilityAddTraits(.isHeader)

                Text(
                    coordinator.environment.isVoiceSupported
                        ? "Press \(shortcutLabel), type or speak a quick thought, then press Esc to park it."
                        : "Press \(shortcutLabel), type a quick fragment, then press Esc to park it."
                )
                .font(.system(size: 13.5))
                .foregroundStyle(secondaryText)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            }

            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("OPEN SCRATCHPAD")
                            .font(.caption2.weight(.semibold))
                            .tracking(0.8)
                            .foregroundStyle(metadataText)

                        Text("Click shortcut to customize")
                            .font(.caption)
                            .foregroundStyle(secondaryText)
                    }

                    Spacer(minLength: 8)

                    UnifiedShortcutRecorder(
                        action: .toggleScratchpad,
                        store: globalShortcuts,
                        prominent: true,
                        showsValidationError: true,
                        showsClearButton: false
                    )
                    .scaleEffect(coordinator.shortcutKeycapPressed && !reduceMotion ? 0.96 : 1)
                    .animation(reduceMotion ? nil : RascMotion.keycapPress, value: coordinator.shortcutKeycapPressed)
                }

                if coordinator.needsAccessibilityForScratchpadShortcut {
                    contextualPermissionRow(
                        title: "Single-modifier triggers need Accessibility access outside Rasc.",
                        buttonTitle: "Allow Accessibility…",
                        secondaryTitle: "Settings…",
                        action: { coordinator.requestAccessibilityPermission() },
                        secondaryAction: { coordinator.openAccessibilitySettings() }
                    )
                    accessibilityGuidance
                }

                Divider().overlay(palette.border(for: colorScheme).opacity(0.45))

                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: coordinator.environment.isVoiceSupported ? "waveform.and.mic" : "keyboard")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(palette.homeSectionLabel(for: colorScheme))
                        .frame(width: 20, height: 20)
                        .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(coordinator.environment.isVoiceSupported ? "Write or speak in the same space" : "Autosaves on every keystroke")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(palette.noteText(for: colorScheme))

                        Text(
                            coordinator.environment.isVoiceSupported
                                ? (
                                    voiceCapture.enabled && hasVoiceScratchShortcut
                                        ? "Start typing right away, or press \(voiceScratchShortcut) to speak straight into Scratchpad."
                                        : "Start typing right away, or pair Scratchpad with Voice on the next step."
                                )
                                : "Closing with Esc never deletes your thought — reopen anytime to finish or Keep it."
                        )
                        .font(.caption)
                        .foregroundStyle(secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(18)
            .frame(maxWidth: OnboardingLayout.cardMaxWidth)
            .onboardingFeatureSurface()
            .opacity(coordinator.isYieldingForShortcut ? 0.94 : 1)
            .animation(RascMotion.surface(reduceMotion: reduceMotion), value: coordinator.isYieldingForShortcut)

            VStack(spacing: 9) {
                Button("Open Scratchpad") {
                    Task { await coordinator.openScratchpadForPracticeDirectly() }
                }
                .buttonStyle(OnboardingProminentButtonStyle(fullWidth: false))
                .frame(minWidth: OnboardingLayout.ctaMinWidth)
                .disabled(!GlobalShortcutFormatting.hasValidToggleShortcut())
                .focused($focusedTarget, equals: .shortcutContinue)
                .accessibilityLabel("Open Scratchpad")

                Button("Continue without trying") {
                    coordinator.skipScratchpadPractice()
                }
                .buttonStyle(.borderless)
                .font(.caption.weight(.medium))
                .foregroundStyle(secondaryText)
                .disabled(!GlobalShortcutFormatting.hasValidToggleShortcut())
            }
        }
        .frame(maxWidth: OnboardingLayout.cardMaxWidth)
        .accessibilityElement(children: .contain)
    }

    private var waitingToResumeContent: some View {
        let shortcutLabel = GlobalShortcutFormatting.currentToggleShortcutDisplay()
        let keepShortcut = InternalShortcutStore.shared.displayString(for: .keep)
        let refineShortcut = InternalShortcutStore.shared.displayString(for: .refine)
        let voiceScratchShortcut = globalShortcuts.displayString(for: .voiceScratchpad)

        return VStack(spacing: 20) {
            VStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .accessibilityHidden(true)
                    Text("Saved automatically")
                        .font(.caption.weight(.semibold))
                }
                .foregroundStyle(palette.homeSectionLabel(for: colorScheme))
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(palette.subtleFill(for: colorScheme), in: Capsule())

                Text("Parked — and still yours.")
                    .font(.system(size: 24, weight: .medium))
                    .tracking(-0.4)
                    .foregroundStyle(palette.noteText(for: colorScheme))
                    .multilineTextAlignment(.center)
                    .accessibilityAddTraits(.isHeader)

                Text("Press \(shortcutLabel) anytime to pick up where you left off.")
                    .font(.system(size: 13.5))
                    .foregroundStyle(secondaryText)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(alignment: .leading, spacing: 10) {
                completionCommandRow(
                    title: "Keep in Home",
                    detail: "Mark a finished thought so it stands out from rough scraps",
                    shortcut: keepShortcut,
                    isAccent: true
                )

                if coordinator.environment.isRefineAvailable {
                    completionCommandRow(
                        title: "Refine writing",
                        detail: "Light on-device polish with a word-level diff before applying",
                        shortcut: refineShortcut
                    )
                }

                if coordinator.environment.isVoiceSupported, globalShortcuts.trigger(for: .voiceScratchpad) != nil {
                    completionCommandRow(
                        title: "Voice to Scratchpad",
                        detail: "Speak a thought directly into a fresh scratch anytime",
                        shortcut: voiceScratchShortcut
                    )
                } else {
                    completionCommandRow(
                        title: "Command Palette",
                        detail: "Search notes, switch Voice, or open Settings",
                        shortcut: InternalShortcutStore.shared.displayString(for: .commandPalette)
                    )
                }
            }
            .padding(16)
            .frame(maxWidth: OnboardingLayout.cardMaxWidth)
            .onboardingFeatureSurface()

            VStack(spacing: 9) {
                Button("Continue") {
                    coordinator.continueFromResumeCard()
                }
                .buttonStyle(OnboardingProminentButtonStyle(fullWidth: false))
                .frame(minWidth: OnboardingLayout.ctaMinWidth)
                .keyboardShortcut(.defaultAction)
                .focused($focusedTarget, equals: .resumeOpen)

                Button("Open again (\(shortcutLabel))") {
                    Task { await coordinator.openScratchpadForPracticeDirectly() }
                }
                .buttonStyle(.borderless)
                .font(.caption.weight(.medium))
                .foregroundStyle(secondaryText)
            }
        }
        .frame(maxWidth: OnboardingLayout.cardMaxWidth)
        .accessibilityElement(children: .contain)
    }

    // MARK: - Voice & Dictate

    private var voiceSetupContent: some View {
        VStack(spacing: 16) {
            VStack(spacing: 6) {
                Text("Voice, where you need it.")
                    .font(.system(size: 24, weight: .medium))
                    .tracking(-0.4)
                    .foregroundStyle(palette.noteText(for: colorScheme))
                    .accessibilityAddTraits(.isHeader)

                Text("Two ways to speak. Audio stays on your Mac, even offline.")
                    .font(.system(size: 13.5))
                    .foregroundStyle(secondaryText)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(alignment: .leading, spacing: 13) {
                voiceActivationHeader

                Divider().overlay(palette.border(for: colorScheme).opacity(0.45))

                voiceModeRow(
                    title: "Voice to Scratchpad",
                    subtitle: "Speak a rough thought and open it in Rasc to revisit or Keep.",
                    action: .voiceScratchpad
                )

                voiceModeRow(
                    title: "Dictate anywhere",
                    subtitle: "Types straight at your cursor in any app, copies to clipboard, and logs locally.",
                    action: .voiceDictate
                )

                if voiceCapture.enabled && !coordinator.environment.isMicrophoneAuthorized {
                    if coordinator.environment.isMicrophoneDenied {
                        contextualPermissionRow(
                            title: "Microphone access is off in System Settings. Allow Rasc under Privacy & Security → Microphone.",
                            buttonTitle: "Open Microphone Settings…",
                            action: { coordinator.openMicrophoneSettings() }
                        )
                    } else {
                        contextualPermissionRow(
                            title: "Allow Microphone so Rasc can listen when you press a voice shortcut.",
                            buttonTitle: coordinator.isRequestingMicrophone ? "Waiting…" : "Allow Microphone…",
                            secondaryTitle: "Settings…",
                            action: {
                                Task { await coordinator.requestMicrophonePermission() }
                            },
                            secondaryAction: { coordinator.openMicrophoneSettings() }
                        )
                    }
                }

                if coordinator.needsAccessibilityForVoiceSetup {
                    contextualPermissionRow(
                        title: "Allow Accessibility so Dictate can type at your cursor or respond to one-key triggers.",
                        buttonTitle: "Allow Accessibility…",
                        secondaryTitle: "Settings…",
                        action: { coordinator.requestAccessibilityPermission() },
                        secondaryAction: { coordinator.openAccessibilitySettings() }
                    )
                    accessibilityGuidance
                }
            }
            .padding(16)
            .frame(maxWidth: OnboardingLayout.completionMaxWidth)
            .onboardingFeatureSurface()

            VStack(spacing: 9) {
                if voiceCapture.enabled || voiceCapture.setup == .installed {
                    Button("Continue") {
                        coordinator.continueFromVoiceSetup()
                    }
                    .buttonStyle(OnboardingProminentButtonStyle(fullWidth: false))
                    .frame(minWidth: OnboardingLayout.ctaMinWidth)
                    .keyboardShortcut(.defaultAction)
                    .focused($focusedTarget, equals: .voiceContinue)
                } else {
                    Button("Enable Voice") {
                        coordinator.enableVoiceSetup()
                    }
                    .buttonStyle(OnboardingProminentButtonStyle(fullWidth: false))
                    .frame(minWidth: OnboardingLayout.ctaMinWidth)
                    .keyboardShortcut(.defaultAction)
                    .focused($focusedTarget, equals: .voiceContinue)
                }

                Button("Set up later") {
                    coordinator.skipVoiceSetup()
                }
                .buttonStyle(.borderless)
                .font(.caption.weight(.medium))
                .foregroundStyle(secondaryText)
            }
        }
        .frame(maxWidth: OnboardingLayout.completionMaxWidth)
        .accessibilityElement(children: .contain)
    }

    private var dictatePracticeContent: some View {
        let dictateHasText = !dictationPracticeDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let dictateShortcut = globalShortcuts.displayString(for: .voiceDictate)

        return VStack(spacing: 16) {
            VStack(spacing: 6) {
                Text("Speak naturally. In any language.")
                    .font(.system(size: 24, weight: .medium))
                    .tracking(-0.4)
                    .foregroundStyle(palette.noteText(for: colorScheme))
                    .accessibilityAddTraits(.isHeader)

                Text(
                    globalShortcuts.trigger(for: .voiceDictate) != nil
                        ? "Auto-detects 25 languages on your Mac. Tap \(dictateShortcut) to start and stop, or hold it while you talk."
                        : "Auto-detects 25 languages on your Mac. Set a Dictate shortcut below to try it."
                )
                    .font(.system(size: 13.5))
                    .foregroundStyle(secondaryText)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .center, spacing: 8) {
                    RascDrawnBadgeGlyph(kind: .voiceStroke)
                    Text("Dictate playground")
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(palette.noteText(for: colorScheme))

                    Spacer(minLength: 8)

                    if dictateHasText {
                        HStack(spacing: 10) {
                            // Typed text is not a delivery.
                            if dictationDelivered {
                                Label("Inserted", systemImage: "checkmark.circle.fill")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(palette.noteText(for: colorScheme))
                            }

                            Button("Clear") {
                                dictationPracticeDraft = ""
                                dictationDelivered = false
                                dictationPracticeFocused = true
                            }
                            .buttonStyle(.borderless)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(secondaryText)
                        }
                    } else if globalShortcuts.trigger(for: .voiceDictate) != nil {
                        HStack(spacing: 5) {
                            Text("Press")
                                .font(.caption)
                                .foregroundStyle(secondaryText)
                            ShortcutKeycapView(label: dictateShortcut, style: .compact)
                        }
                    }
                }

                if globalShortcuts.trigger(for: .voiceDictate) == nil {
                    voiceModeRow(
                        title: "Dictate anywhere",
                        subtitle: "Pick a shortcut so you can dictate right here.",
                        action: .voiceDictate
                    )
                }

                if !coordinator.environment.isMicrophoneAuthorized {
                    if coordinator.environment.isMicrophoneDenied {
                        contextualPermissionRow(
                            title: "Microphone access is off in System Settings. Allow Rasc under Privacy & Security → Microphone.",
                            buttonTitle: "Open Microphone Settings…",
                            action: { coordinator.openMicrophoneSettings() }
                        )
                    } else {
                        contextualPermissionRow(
                            title: globalShortcuts.trigger(for: .voiceDictate) != nil
                                ? "Allow Microphone so Rasc can hear you when you press \(dictateShortcut)."
                                : "Allow Microphone so Rasc can hear you when you speak.",
                            buttonTitle: coordinator.isRequestingMicrophone ? "Waiting…" : "Allow Microphone…",
                            secondaryTitle: "Settings…",
                            action: {
                                Task { await coordinator.requestMicrophonePermission() }
                            },
                            secondaryAction: { coordinator.openMicrophoneSettings() }
                        )
                    }
                }

                if coordinator.needsAccessibilityForVoiceSetup {
                    contextualPermissionRow(
                        title: "Allow Accessibility so Dictate can insert text right here.",
                        buttonTitle: "Allow Accessibility…",
                        secondaryTitle: "Settings…",
                        action: { coordinator.requestAccessibilityPermission() },
                        secondaryAction: { coordinator.openAccessibilitySettings() }
                    )
                }

                switch voiceCapture.setup {
                case .downloading(let downloaded, let total):
                    HStack(spacing: 8) {
                        ProgressView()
                            .controlSize(.small)
                        Text(total > 0
                             ? "Downloading speech model (\(formattedSize(downloaded)) / \(formattedSize(total)))…"
                             : "Downloading speech model…")
                            .font(.caption)
                            .foregroundStyle(secondaryText)
                    }
                case .importing:
                    HStack(spacing: 8) {
                        ProgressView()
                            .controlSize(.small)
                        Text("Installing speech model…")
                            .font(.caption)
                            .foregroundStyle(secondaryText)
                    }
                case .preparing:
                    HStack(spacing: 8) {
                        ProgressView()
                            .controlSize(.small)
                        Text("Preparing the speech model…")
                            .font(.caption)
                            .foregroundStyle(secondaryText)
                    }
                case .failed, .downloadFailed, .lowDiskSpace:
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("The speech model couldn’t be prepared.")
                            .font(.caption)
                            .foregroundStyle(palette.destructiveText(for: colorScheme))
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 8)
                        Button("Retry") { voiceCapture.enableAndDownloadIfMissing() }
                            .buttonStyle(.borderless)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.noteText(for: colorScheme))
                    }
                case .unchecked, .missing, .installed:
                    EmptyView()
                @unknown default:
                    EmptyView()
                }

                if voiceCapture.dictationDelivery == .clipboard {
                    Text("Delivery is set to Clipboard — press \(dictateShortcut), then paste here with ⌘V.")
                        .font(.caption)
                        .foregroundStyle(secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }

                ZStack(alignment: .topLeading) {
                    if dictationPracticeDraft.isEmpty {
                        Text(dictatePlaygroundPlaceholder)
                            .font(.system(size: 14.5))
                            .foregroundStyle(secondaryText.opacity(0.68))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .fixedSize(horizontal: false, vertical: true)
                            .allowsHitTesting(false)
                    }

                    TextEditor(text: $dictationPracticeDraft)
                        .font(.system(size: 14.5))
                        .foregroundStyle(palette.noteText(for: colorScheme))
                        .scrollContentBackground(.hidden)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 8)
                        .focused($dictationPracticeFocused)
                        .accessibilityLabel("Dictate playground")
                        .onAppear {
                            DispatchQueue.main.async {
                                if isDictatePlaygroundReadyForFocus {
                                    dictationPracticeFocused = true
                                }
                            }
                        }
                        .onChange(of: voiceCapture.phase) { _, phase in
                            if phase == .inserted || phase == .insertedAndCopied { dictationDelivered = true }
                        }
                        .onChange(of: dictationPracticeFocused) { _, focused in
                            if focused { focusedTarget = nil }
                        }
                        .onChange(of: isDictatePlaygroundReadyForFocus) { _, ready in
                            if ready {
                                DispatchQueue.main.async {
                                    dictationPracticeFocused = true
                                }
                            }
                        }
                }
                .frame(height: 148)
                .background {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(palette.canvas(for: colorScheme))
                }
                .overlay {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(
                            dictationPracticeFocused
                                ? palette.focus(for: colorScheme).opacity(0.7)
                                : palette.border(for: colorScheme).opacity(0.65),
                            lineWidth: dictationPracticeFocused ? 1.5 : 1
                        )
                }

                Text("25 languages detected automatically · 100% on-device · Audio never leaves your Mac")
                    .font(.caption)
                    .foregroundStyle(secondaryText)
            }
            .padding(16)
            .frame(maxWidth: OnboardingLayout.completionMaxWidth)
            .onboardingFeatureSurface()

            VStack(spacing: 9) {
                Button("Continue") {
                    coordinator.continueFromDictatePractice()
                }
                .buttonStyle(OnboardingProminentButtonStyle(fullWidth: false))
                .frame(minWidth: OnboardingLayout.ctaMinWidth)
                .keyboardShortcut(dictationPracticeFocused ? nil : .defaultAction)
                .focused($focusedTarget, equals: .dictateContinue)

                Button("Set up later") {
                    coordinator.skipDictatePractice()
                }
                .buttonStyle(.borderless)
                .font(.caption.weight(.medium))
                .foregroundStyle(secondaryText)
            }
        }
        .frame(maxWidth: OnboardingLayout.completionMaxWidth)
        .accessibilityElement(children: .contain)
    }

    private var dictatePlaygroundPlaceholder: String {
        if globalShortcuts.trigger(for: .voiceDictate) == nil {
            return "Set a Dictate shortcut above, then click here and speak in any language."
        }
        return "Try English, Português, Español, Français, 日本語…\nYour words appear right here, processed locally on your Mac."
    }

    private var isDictatePlaygroundReadyForFocus: Bool {
        coordinator.environment.isMicrophoneAuthorized
            && !coordinator.needsAccessibilityForVoiceSetup
            && globalShortcuts.trigger(for: .voiceDictate) != nil
    }

    private func voiceModeRow(
        title: String,
        subtitle: String,
        action: GlobalShortcutAction
    ) -> some View {
        HStack(alignment: .center, spacing: 10) {
            RascDrawnBadgeGlyph(kind: action == .voiceScratchpad ? .inkLine : .voiceStroke)
                .frame(width: 24, height: 24)
                .background(palette.subtleFill(for: colorScheme), in: RoundedRectangle(cornerRadius: 6, style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(palette.noteText(for: colorScheme))
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 8)

            UnifiedShortcutRecorder(
                action: action,
                store: globalShortcuts,
                prominent: false,
                showsValidationError: true,
                showsClearButton: true
            )
        }
    }

    @ViewBuilder
    private var voiceActivationHeader: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("On-device Voice")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(palette.noteText(for: colorScheme))
                Text(voiceModelStatusSubtitle)
                    .font(.caption)
                    .foregroundStyle(secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 8)

            switch voiceCapture.setup {
            case .downloading(let downloaded, let total):
                VStack(alignment: .trailing, spacing: 3) {
                    Text("\(formattedSize(downloaded)) / \(formattedSize(total))")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(secondaryText)
                    ProgressView(value: Double(min(downloaded, max(total, 1))), total: Double(max(total, 1)))
                        .frame(width: 96)
                        .accessibilityLabel("Downloading speech model")
                        .accessibilityValue("\(formattedSize(downloaded)) of \(formattedSize(total))")
                }
            case .preparing, .importing:
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small).accessibilityHidden(true)
                    Text("Preparing…")
                        .font(.caption)
                        .foregroundStyle(secondaryText)
                }
                .accessibilityElement(children: .combine)
            case .installed:
                Text(voiceCapture.enabled ? "Ready" : "Installed")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(secondaryText)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(palette.subtleFill(for: colorScheme), in: Capsule())
            case .missing, .downloadFailed, .unchecked, .failed, .lowDiskSpace:
                if !voiceCapture.enabled {
                    Text(formattedSize(coordinator.voiceDownloadSizeBytes))
                        .font(.caption.monospacedDigit().weight(.medium))
                        .foregroundStyle(secondaryText)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(palette.subtleFill(for: colorScheme), in: Capsule())
                } else {
                    Button("Download (\(formattedSize(coordinator.voiceDownloadSizeBytes)))") {
                        coordinator.downloadVoiceModel()
                    }
                    .buttonStyle(.bordered)
                }
            }
        }
    }

    private var voiceModelStatusSubtitle: String {
        switch voiceCapture.setup {
        case .installed:
            return voiceCapture.enabled
                ? "Speech model ready on this Mac."
                : "Speech model installed."
        case .downloading:
            return "Downloading in the background — you can continue setup right now."
        case .preparing, .importing:
            return "Preparing the on-device speech model — you don’t have to wait here."
        case .missing, .unchecked:
            return "One-time \(formattedSize(coordinator.voiceDownloadSizeBytes)) download. Never blocks typing capture."
        case .downloadFailed, .failed, .lowDiskSpace:
            return "You can finish onboarding now and set up the model in Settings → Voice."
        }
    }

    private func contextualPermissionRow(
        title: String,
        buttonTitle: String,
        secondaryTitle: String? = nil,
        action: @escaping () -> Void,
        secondaryAction: (() -> Void)? = nil
    ) -> some View {
        HStack(alignment: .center, spacing: 10) {
            Text(title)
                .font(.caption)
                .foregroundStyle(secondaryText)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 8)

            HStack(spacing: 6) {
                Button(buttonTitle, action: action)
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                if let secondaryTitle, let secondaryAction {
                    Button(secondaryTitle, action: secondaryAction)
                        .buttonStyle(.borderless)
                        .controlSize(.small)
                        .foregroundStyle(secondaryText)
                }
            }
        }
        .padding(10)
        .background(palette.subtleFill(for: colorScheme), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    @ViewBuilder
    private var accessibilityGuidance: some View {
        if voiceCapture.accessibilitySetupGuidance {
            Text(voiceCapture.accessibilitySetupInstructions)
                .font(.caption)
                .foregroundStyle(secondaryText)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 4)
                .accessibilityLabel("Accessibility setup: \(voiceCapture.accessibilitySetupInstructions)")
        }
    }

    // MARK: - Completion

    private var completionContent: some View {
        VStack(spacing: 16) {
            RascDrawnVignette(kind: .unfinishedThought, size: CGSize(width: 108, height: 24))
                .padding(.bottom, -4)

            VStack(spacing: 6) {
                Text("You’re ready.")
                    .font(.system(size: 24, weight: .medium))
                    .tracking(-0.4)
                    .foregroundStyle(palette.noteText(for: colorScheme))
                    .accessibilityAddTraits(.isHeader)

                Text(completionSubtitle)
                    .font(.system(size: 13.5))
                    .foregroundStyle(secondaryText)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if showsBackgroundDownloadNotice {
                Text("Speech model is finishing setup in the background — Rasc works right now while it completes.")
                    .font(.caption)
                    .foregroundStyle(secondaryText)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(palette.subtleFill(for: colorScheme), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }

            VStack(spacing: 10) {
                completionCommandRow(
                    title: "Open Scratchpad",
                    detail: voiceCapture.enabled ? "Write or speak, then Esc to park" : "Capture anywhere and Esc to park",
                    shortcut: GlobalShortcutFormatting.currentToggleShortcutDisplay()
                )

                if voiceCapture.enabled, globalShortcuts.trigger(for: .voiceScratchpad) != nil {
                    completionCommandRow(
                        title: "Voice to Scratchpad",
                        detail: "Speak a rough thought straight into Rasc",
                        shortcut: globalShortcuts.displayString(for: .voiceScratchpad)
                    )
                }

                if voiceCapture.enabled, globalShortcuts.trigger(for: .voiceDictate) != nil {
                    completionCommandRow(
                        title: "Dictate",
                        detail: "Speak into any text field at your cursor",
                        shortcut: globalShortcuts.displayString(for: .voiceDictate)
                    )
                }

                completionCommandRow(
                    title: "Open Home",
                    detail: voiceCapture.enabled
                        ? "Browse Kept notes, drafts, and dictation log"
                        : "Browse Kept notes and unfinished drafts",
                    shortcut: GlobalShortcutFormatting.currentHomeShortcutDisplay()
                )
            }
            .padding(16)
            .frame(maxWidth: OnboardingLayout.completionMaxWidth)
            .onboardingFeatureSurface()

            VStack(spacing: 6) {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Start Rasc at login")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(palette.noteText(for: colorScheme))

                        Text(
                            coordinator.loginItemState == .requiresApproval
                                ? "Needs approval in System Settings → Login Items."
                                : "Keeps your global shortcuts ready in the background."
                        )
                        .font(.caption)
                        .foregroundStyle(secondaryText)
                    }

                    Spacer(minLength: 8)

                    Toggle(
                        "Start Rasc at login",
                        isOn: Binding(
                            get: { coordinator.loginItemState.isEnabled },
                            set: { coordinator.setLaunchAtLogin($0) }
                        )
                    )
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .disabled(coordinator.isUpdatingLoginItem)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 11)
                .frame(maxWidth: OnboardingLayout.completionMaxWidth)
                .onboardingFeatureSurface()

                if coordinator.loginItemState == .requiresApproval {
                    Button("Open Login Items Settings") {
                        LoginItemController().openSystemSettings()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

                if let loginError = coordinator.loginItemError {
                    Text(loginError)
                        .font(.caption)
                        .foregroundStyle(palette.destructiveText(for: colorScheme))
                }
            }

            VStack(spacing: 8) {
                Button("Finish") {
                    coordinator.finish()
                }
                .buttonStyle(OnboardingProminentButtonStyle(fullWidth: false))
                .frame(minWidth: OnboardingLayout.ctaMinWidth)
                .keyboardShortcut(.defaultAction)
                .focused($focusedTarget, equals: .completionFinish)
                .accessibilityLabel("Finish onboarding")

                Text("You can reopen this guide anytime from Settings → General.")
                    .font(.caption)
                    .foregroundStyle(metadataText)
            }
        }
        .frame(maxWidth: OnboardingLayout.completionMaxWidth)
    }

    private var completionSubtitle: String {
        if coordinator.practiceWasKept {
            return "Your first thought is Kept in Home."
        }
        let keepShortcut = InternalShortcutStore.shared.displayString(for: .keep)
        return "Your draft stays saved whenever you summon Rasc. Press \(keepShortcut) anytime to Keep a thought."
    }

    private var showsBackgroundDownloadNotice: Bool {
        guard voiceCapture.enabled else { return false }
        switch voiceCapture.setup {
        case .downloading, .importing, .preparing:
            return true
        default:
            return false
        }
    }

    private func completionCommandRow(
        title: String,
        detail: String,
        shortcut: String,
        isAccent: Bool = false
    ) -> some View {
        HStack(spacing: 12) {
            Text(title)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(isAccent ? palette.keepAccent(for: colorScheme) : palette.noteText(for: colorScheme))
                .frame(width: OnboardingLayout.commandTitleWidth, alignment: .leading)
                .lineLimit(1)

            Text(detail)
                .font(.system(size: 12))
                .foregroundStyle(secondaryText)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 8)

            ShortcutKeycapView(label: shortcut, style: .compact)
        }
        .accessibilityElement(children: .combine)
    }

    private func onboardingProgressIndicator(_ progress: (current: Int, total: Int)) -> some View {
        HStack(spacing: 6) {
            ForEach(1...progress.total, id: \.self) { step in
                Capsule(style: .continuous)
                    .fill(
                        step <= progress.current
                            ? palette.homeSectionLabel(for: colorScheme)
                            : palette.homeSectionLabel(for: colorScheme).opacity(0.24)
                    )
                    .frame(width: step == progress.current ? 18 : 6, height: 4)
            }
        }
        .animation(RascMotion.micro(reduceMotion: reduceMotion), value: progress.current)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Step \(progress.current) of \(progress.total)")
    }

    private func formattedSize(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    private func focusCurrentStep() {
        switch coordinator.presentedStep {
        case .welcome:
            focusedTarget = .welcomePrimary
        case .shortcut:
            focusedTarget = .shortcutContinue
        case .capturePractice, .refinePractice:
            if coordinator.captureSubstep == .waitingToResume {
                focusedTarget = .resumeOpen
            } else {
                focusedTarget = nil
            }
        case .voiceSetup:
            focusedTarget = .voiceContinue
        case .dictatePractice:
            if isDictatePlaygroundReadyForFocus {
                focusedTarget = nil
                DispatchQueue.main.async {
                    dictationPracticeFocused = true
                }
            } else {
                focusedTarget = .dictateContinue
            }
        case .completion:
            focusedTarget = .completionFinish
        case .finished:
            focusedTarget = nil
        }
    }

    private func announceCurrentStep() {
        let message: String
        switch coordinator.presentedStep {
        case .welcome:
            message = "Welcome to Rasc. A place for unfinished thoughts."
        case .shortcut, .capturePractice, .refinePractice:
            if coordinator.captureSubstep == .waitingToResume {
                message = "Draft parked and saved automatically. Continue when ready."
            } else if coordinator.captureSubstep == .waitingForShortcut {
                message = "Summon Scratchpad anywhere with \(GlobalShortcutFormatting.currentToggleShortcutDisplay())."
            } else {
                return
            }
        case .voiceSetup:
            message = "Voice, where you need it."
        case .dictatePractice:
            message = "Speak naturally. In any language."
        case .completion:
            message = "You're ready."
        case .finished:
            return
        }
        RascAccessibility.announce(message)
    }
}

private struct OnboardingBackground: View {
    @Environment(\.rascPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack {
            palette.canvas(for: colorScheme)

            RadialGradient(
                colors: [
                    palette.focus(for: colorScheme)
                        .opacity(colorScheme == .dark ? 0.07 : 0.04),
                    .clear,
                ],
                center: .center,
                startRadius: 24,
                endRadius: 320
            )
        }
        .ignoresSafeArea()
    }
}

private struct OnboardingProminentButtonStyle: ButtonStyle {
    var fullWidth = true

    @Environment(\.rascPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(palette.actionPrimaryLabel(for: colorScheme))
            .frame(maxWidth: fullWidth ? .infinity : nil)
            .padding(.horizontal, fullWidth ? 0 : 24)
            .padding(.vertical, 9)
            .background {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(palette.actionPrimaryFill(for: colorScheme))
                    .opacity(isEnabled ? 1 : 0.45)
            }
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(
                        palette.actionPrimaryLabel(for: colorScheme).opacity(0.18),
                        lineWidth: 1
                    )
            }
            .opacity(configuration.isPressed ? 0.9 : 1)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.985 : 1)
    }
}
