import RascCore
import AppKit
import SwiftUI

private enum OnboardingLayout {
    static let contentMaxWidth: CGFloat = 540
    static let welcomeMaxWidth: CGFloat = 480
    static let cardMaxWidth: CGFloat = 480
    static let completionMaxWidth: CGFloat = 500
    static let ctaMinWidth: CGFloat = 176
    static let commandTitleWidth: CGFloat = 180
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
        case welcomeVoice
        case welcomeNotes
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
    /// Looked at when a step appears: it reads the disk.
    @State private var modelsHere: [VoiceReader] = []

    init(coordinator: OnboardingCoordinator) {
        self.coordinator = coordinator
        _voiceCapture = ObservedObject(wrappedValue: coordinator.voiceCaptureSession)
        _globalShortcuts = ObservedObject(wrappedValue: coordinator.shortcutStoreInstance)
    }

    var body: some View {
        let _ = shortcutRevision
        let _ = voiceCapture.enabled
        let _ = voiceCapture.voiceSetup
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

                Text(verbatim: "Rasc")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(palette.noteText(for: colorScheme))

                VStack(spacing: 8) {
                    Text("Put it into words.")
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
                if coordinator.environment.isVoiceSupported {
                    welcomeChoices
                    if modelsHere.isEmpty, VoiceLanguage.notRead() == nil { welcomeModel }
                } else {
                    Button("Get started") {
                        coordinator.continueFromWelcome()
                    }
                    .buttonStyle(OnboardingProminentButtonStyle(fullWidth: false))
                    .frame(minWidth: OnboardingLayout.ctaMinWidth)
                    .keyboardShortcut(.defaultAction)
                    .focused($focusedTarget, equals: .welcomePrimary)
                    .accessibilityLabel("Get started")
                }

                HStack(spacing: 8) {
                    Text("Free")
                    Text(verbatim: "·")
                    Text("Private on this Mac")
                    Text(verbatim: "·")
                    Text("No account")
                }
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(metadataText)
                .padding(.top, coordinator.environment.isVoiceSupported ? 8 : 0)
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Free. Private on this Mac. No account required.")
            }
        }
        .frame(maxWidth: OnboardingLayout.welcomeMaxWidth)
        .accessibilityElement(children: .contain)
    }

    /// Neither choice is the default: starting with Voice downloads the speech model, so it takes a
    /// deliberate press. Return first shows where it will land, then chooses.
    private var welcomeChoices: some View {
        HStack(alignment: .top, spacing: 12) {
            welcomeChoice(
                title: String(localized: "Start with Voice"),
                detail: speechModelIsHere
                    ? String(localized: "The speech model is here.\nSpeech stays on this Mac.")
                    : String(localized: "One download of \(VoiceModelSize.text(coordinator.voiceDownloadSizeBytes)).\nSpeech stays on this Mac."),
                target: .welcomeVoice
            ) { coordinator.startWithVoice() }

            welcomeChoice(
                title: String(localized: "Just notes"),
                detail: String(localized: "Nothing to download.\nAdd Voice later in Settings."),
                target: .welcomeNotes
            ) { coordinator.startWithNotes() }
        }
        .fixedSize(horizontal: false, vertical: true)
        .onMoveCommand { direction in
            if direction == .left { focusedTarget = .welcomeVoice }
            if direction == .right { focusedTarget = .welcomeNotes }
        }
        .background {
            Button("") {
                switch focusedTarget {
                case .welcomeVoice: coordinator.startWithVoice()
                case .welcomeNotes: coordinator.startWithNotes()
                default: focusedTarget = .welcomeVoice
                }
            }
            .keyboardShortcut(.defaultAction)
            .opacity(0)
            .accessibilityHidden(true)
        }
        .onAppear { lookForModel() }
    }

    private func lookForModel() {
        modelsHere = VoiceReader.allCases.filter(voiceCapture.isReady)
    }

    /// The one that Voice would use, so a download is never a surprise.
    private var speechModelIsHere: Bool { modelsHere.contains(voiceCapture.chosenReader) }

    /// Before anything is downloaded, for who wants only the small model. The Voice step has both side by side.
    private var welcomeModel: some View {
        let isLight = voiceCapture.chosenReader == .light
        let other = voiceCapture.chosenReader.other
        let size = VoiceModelSize.text(voiceCapture.downloadBytes(of: other))
        return HStack(spacing: 5) {
            Text(isLight ? "Makes about twice as many mistakes." : "Prefer a smaller download?")
                .foregroundStyle(secondaryText)
            Button { voiceCapture.choose(other) } label: {
                Text(isLight ? "Use the accurate model (\(size))" : "Use the light model (\(size))")
                    .fontWeight(.medium)
                    .underline()
                    .foregroundStyle(palette.noteText(for: colorScheme))
            }
            .buttonStyle(.plain)
        }
        .font(.system(size: 12))
    }

    private func welcomeChoice(
        title: String,
        detail: String,
        target: FocusTarget,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Text(title)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(palette.noteText(for: colorScheme))
                Text(detail)
                    .font(.system(size: 12))
                    .lineSpacing(1.5)
                    .foregroundStyle(secondaryText)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .buttonStyle(OnboardingChoiceButtonStyle(isFocused: focusedTarget == target))
        .focusable()
        .focusEffectDisabled()
        .focused($focusedTarget, equals: target)
        .accessibilityLabel(title)
        .accessibilityHint(detail)
    }

    private var welcomeSubtitle: String {
        if coordinator.environment.isVoiceSupported {
            return String(localized: "Write or speak in a quick floating scratchpad, or dictate into any app.")
        }
        return String(localized: "Summon a quiet floating scratchpad over anything you’re working on, and pick up anytime.")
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
                        title: String(localized: "Single-modifier triggers need Accessibility access outside Rasc."),
                        buttonTitle: String(localized: "Allow Accessibility…"),
                        secondaryTitle: String(localized: "Settings…"),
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
                    title: String(localized: "Keep in Home"),
                    detail: String(localized: "Mark a finished thought so it stands out from rough scraps"),
                    shortcut: keepShortcut,
                    isAccent: true
                )

                if coordinator.environment.isRefineAvailable {
                    completionCommandRow(
                        title: String(localized: "Refine writing"),
                        detail: String(localized: "Light on-device polish with a word-level diff before applying"),
                        shortcut: refineShortcut
                    )
                }

                if coordinator.environment.isVoiceSupported, globalShortcuts.trigger(for: .voiceScratchpad) != nil {
                    completionCommandRow(
                        title: String(localized: "Voice to Scratchpad", comment: "Voice to Scratchpad is a product name; do not translate"),
                        detail: String(localized: "Speak a thought directly into a fresh scratch anytime"),
                        shortcut: voiceScratchShortcut
                    )
                } else {
                    completionCommandRow(
                        title: String(localized: "Command Palette", comment: "Command Palette is a product name; do not translate"),
                        detail: String(localized: "Search notes, switch Voice, or open Settings"),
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
                    title: String(localized: "Voice to Scratchpad", comment: "Voice to Scratchpad is a product name; do not translate"),
                    subtitle: String(localized: "Speak a rough thought and open it in Rasc to revisit or Keep."),
                    action: .voiceScratchpad
                )

                voiceModeRow(
                    title: String(localized: "Dictate anywhere"),
                    subtitle: String(localized: "Types at your cursor in any app and keeps a copy in Dictation History."),
                    action: .voiceDictate
                )

                if voiceCapture.enabled && !coordinator.environment.isMicrophoneAuthorized {
                    if coordinator.environment.isMicrophoneDenied {
                        contextualPermissionRow(
                            title: String(localized: "Microphone access is off in System Settings. Allow Rasc under Privacy & Security → Microphone."),
                            buttonTitle: String(localized: "Open Microphone Settings…"),
                            action: { coordinator.openMicrophoneSettings() }
                        )
                    } else {
                        contextualPermissionRow(
                            title: String(localized: "Allow Microphone so Rasc can listen when you press a voice shortcut."),
                            buttonTitle: coordinator.isRequestingMicrophone ? String(localized: "Waiting…") : String(localized: "Allow Microphone…"),
                            secondaryTitle: String(localized: "Settings…"),
                            action: {
                                Task { await coordinator.requestMicrophonePermission() }
                            },
                            secondaryAction: { coordinator.openMicrophoneSettings() }
                        )
                    }
                }

                // One thing at a time: the model first.
                if coordinator.needsAccessibilityForVoiceSetup, !offersModels {
                    contextualPermissionRow(
                        title: String(localized: "Allow Accessibility so Dictate can type at your cursor or respond to one-key triggers."),
                        buttonTitle: String(localized: "Allow Accessibility…"),
                        secondaryTitle: String(localized: "Settings…"),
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
                if voiceCapture.enabled || voiceCapture.voiceSetup == .installed {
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
                Text(dictatePracticeTitle)
                    .font(.system(size: 24, weight: .medium))
                    .tracking(-0.4)
                    .foregroundStyle(palette.noteText(for: colorScheme))
                    .accessibilityAddTraits(.isHeader)

                Text(
                    globalShortcuts.trigger(for: .voiceDictate) != nil
                        ? "Rasc detects the language. Tap \(dictateShortcut) to start and stop, or hold it."
                        : "Rasc detects the language. Set a Dictate shortcut below to try it."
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
                        title: String(localized: "Dictate anywhere"),
                        subtitle: String(localized: "Pick a shortcut so you can dictate right here."),
                        action: .voiceDictate
                    )
                }

                if !coordinator.environment.isMicrophoneAuthorized {
                    if coordinator.environment.isMicrophoneDenied {
                        contextualPermissionRow(
                            title: String(localized: "Microphone access is off in System Settings. Allow Rasc under Privacy & Security → Microphone."),
                            buttonTitle: String(localized: "Open Microphone Settings…"),
                            action: { coordinator.openMicrophoneSettings() }
                        )
                    } else {
                        contextualPermissionRow(
                            title: globalShortcuts.trigger(for: .voiceDictate) != nil
                                ? String(localized: "Allow Microphone so Rasc can hear you when you press \(dictateShortcut).")
                                : String(localized: "Allow Microphone so Rasc can hear you when you speak."),
                            buttonTitle: coordinator.isRequestingMicrophone ? String(localized: "Waiting…") : String(localized: "Allow Microphone…"),
                            secondaryTitle: String(localized: "Settings…"),
                            action: {
                                Task { await coordinator.requestMicrophonePermission() }
                            },
                            secondaryAction: { coordinator.openMicrophoneSettings() }
                        )
                    }
                }

                if coordinator.needsAccessibilityForVoiceSetup {
                    contextualPermissionRow(
                        title: String(localized: "Allow Accessibility so Dictate can insert text right here."),
                        buttonTitle: String(localized: "Allow Accessibility…"),
                        secondaryTitle: String(localized: "Settings…"),
                        action: { coordinator.requestAccessibilityPermission() },
                        secondaryAction: { coordinator.openAccessibilitySettings() }
                    )
                }

                VoiceModelStatusView(capture: voiceCapture)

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

                Text("Audio never leaves your Mac.")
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

    private var dictatePracticeTitle: String {
        voiceCapture.reader == .light ? String(localized: "Speak naturally.") : String(localized: "Speak naturally, in 25 languages.")
    }

    private var dictatePlaygroundPlaceholder: String {
        if globalShortcuts.trigger(for: .voiceDictate) == nil {
            return String(localized: "Set a Dictate shortcut above, then click here and speak.")
        }
        if voiceCapture.voiceSetup != .installed {
            return String(localized: "Your words appear here once the speech model is ready.")
        }
        if voiceCapture.reader == .light { return String(localized: "Click here and speak. Your words appear right here.") }
        return String(localized: "Try English, Português, Español, Français, Deutsch…\nYour words appear right here.", comment: "Keep the language names in their own language")
    }

    private var isDictatePlaygroundReadyForFocus: Bool {
        coordinator.environment.isMicrophoneAuthorized
            && !coordinator.needsAccessibilityForVoiceSetup
            && globalShortcuts.trigger(for: .voiceDictate) != nil
            && voiceCapture.voiceSetup == .installed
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

    private var voiceActivationHeader: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("On-device Voice")
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(palette.noteText(for: colorScheme))
                    if let voiceModelStatusSubtitle {
                        Text(voiceModelStatusSubtitle)
                            .font(.caption)
                            .foregroundStyle(secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                Spacer(minLength: 8)

                switch voiceCapture.voiceSetup {
                // Each model says its own.
                case _ where offersModels:
                    EmptyView()
                // The status below says what works and what is still to come.
                case _ where voiceCapture.setup(of: voiceCapture.chosenReader).isDownloading:
                    Button("Cancel") { voiceCapture.cancelDownload(of: voiceCapture.chosenReader) }
                        .buttonStyle(.bordered)
                        .accessibilityLabel("Cancel the download of the model \(voiceCapture.chosenReader.title)")
                case .installed where voiceCapture.canUseLightMeanwhile:
                    EmptyView()
                case .installed:
                    statusCapsule(voiceCapture.enabled ? String(localized: "Ready", comment: "Status of the speech model and Voice") : String(localized: "Installed", comment: "Status of the speech model"))
                case .unchecked:
                    if !voiceCapture.enabled { statusCapsule(String(localized: "Installed", comment: "Status of the speech model")) }
                default:
                    EmptyView()
                }
            }

            if offersModels {
                VoiceModelOptions(capture: voiceCapture, isInGuide: true)
            } else {
                VoiceModelStatusView(capture: voiceCapture)
            }
        }
        .onAppear { lookForModel() }
    }

    /// Until one is on its way. Canceling the download brings the choice back.
    private var offersModels: Bool {
        voiceCapture.enabled ? voiceCapture.voiceSetup == .missing : !speechModelIsHere
    }

    private func statusCapsule(_ text: String) -> some View {
        Text(text)
            .font(.caption.weight(.medium).monospacedDigit())
            .foregroundStyle(secondaryText)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(palette.subtleFill(for: colorScheme), in: Capsule())
    }

    private var voiceModelStatusSubtitle: String? {
        switch voiceCapture.voiceSetup {
        case .installed where voiceCapture.canUseLightMeanwhile:
            voiceCapture.setup.isDownloading ? String(localized: "Downloading the speech model. You can keep going.") : nil
        case _ where offersModels: String(localized: "Choose a speech model. You can change it later in Settings.")
        case .installed: String(localized: "The speech model is on this Mac.")
        case .downloading: String(localized: "Downloading the speech model. You can keep going.")
        case .unchecked:
            voiceCapture.enabled ? String(localized: "Checking for the speech model…") : String(localized: "The speech model is on this Mac.")
        case .missing, .importing, .preparing, .downloadFailed, .failed, .lowDiskSpace: nil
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
            .fixedSize()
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
                Text(coordinator.completionTitle)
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

            if coordinator.voiceIsPending {
                VStack(alignment: .leading, spacing: 9) {
                    Text(voiceCapture.voiceSetup.isProblem ? "Voice isn’t ready" : "Voice is on its way")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(palette.noteText(for: colorScheme))
                    if voiceCapture.voiceSetup == .missing {
                        contextualPermissionRow(
                            title: String(localized: "The speech model is not on this Mac."),
                            buttonTitle: String(localized: "Download (\(VoiceModelSize.text(coordinator.voiceDownloadSizeBytes)))"),
                            action: { coordinator.downloadVoiceModel() }
                        )
                    } else {
                        VoiceModelStatusView(capture: voiceCapture)
                    }
                }
                .padding(16)
                .frame(maxWidth: OnboardingLayout.completionMaxWidth, alignment: .leading)
                .onboardingFeatureSurface()
            }

            VStack(spacing: 10) {
                completionCommandRow(
                    title: String(localized: "Open Scratchpad"),
                    detail: voiceIsReady ? String(localized: "Write or speak, then Esc to park") : String(localized: "Capture anywhere and Esc to park"),
                    shortcut: GlobalShortcutFormatting.currentToggleShortcutDisplay()
                )

                if voiceIsReady, globalShortcuts.trigger(for: .voiceScratchpad) != nil {
                    completionCommandRow(
                        title: String(localized: "Voice to Scratchpad", comment: "Voice to Scratchpad is a product name; do not translate"),
                        detail: String(localized: "Speak a rough thought straight into Rasc"),
                        shortcut: globalShortcuts.displayString(for: .voiceScratchpad)
                    )
                }

                if voiceIsReady, globalShortcuts.trigger(for: .voiceDictate) != nil {
                    completionCommandRow(
                        title: String(localized: "Dictate", comment: "Dictate is a product name; do not translate"),
                        detail: String(localized: "Speak into any text field at your cursor"),
                        shortcut: globalShortcuts.displayString(for: .voiceDictate)
                    )
                }

                completionCommandRow(
                    title: String(localized: "Open Home"),
                    detail: voiceCapture.enabled
                        ? String(localized: "Browse thoughts and Dictation History")
                        : String(localized: "Browse Kept notes and unfinished drafts"),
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
            return String(localized: "Your first thought is Kept in Home.")
        }
        let keepShortcut = InternalShortcutStore.shared.displayString(for: .keep)
        return String(localized: "Your draft stays saved. Press \(keepShortcut) anytime to Keep a thought.")
    }

    private var voiceIsReady: Bool {
        voiceCapture.enabled && voiceCapture.voiceSetup == .installed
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

    private func focusCurrentStep() {
        switch coordinator.presentedStep {
        case .welcome:
            focusedTarget = coordinator.environment.isVoiceSupported ? nil : .welcomePrimary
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
            message = String(localized: "Welcome to Rasc. Put it into words.")
        case .shortcut, .capturePractice, .refinePractice:
            if coordinator.captureSubstep == .waitingToResume {
                message = String(localized: "Draft parked and saved automatically. Continue when ready.")
            } else if coordinator.captureSubstep == .waitingForShortcut {
                message = String(localized: "Summon Scratchpad anywhere with \(GlobalShortcutFormatting.currentToggleShortcutDisplay()).")
            } else {
                return
            }
        case .voiceSetup:
            message = String(localized: "Voice, where you need it.")
        case .dictatePractice:
            message = dictatePracticeTitle
        case .completion:
            message = coordinator.completionTitle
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

private struct OnboardingChoiceButtonStyle: ButtonStyle {
    let isFocused: Bool

    @Environment(\.rascPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.horizontal, 14)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(
                isHovered || configuration.isPressed
                    ? palette.subtleFill(for: colorScheme)
                    : palette.raisedFill(for: colorScheme),
                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(
                        isFocused
                            ? palette.focus(for: colorScheme)
                            : contrast == .increased ? palette.secondaryText(for: colorScheme) : palette.border(for: colorScheme),
                        lineWidth: isFocused ? 2 : 1
                    )
            }
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.985 : 1)
            .onHover { isHovered = $0 }
    }
}
