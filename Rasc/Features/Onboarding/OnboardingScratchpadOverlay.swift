import RascCore
import SwiftUI

struct OnboardingScratchpadActions: @unchecked Sendable {
    var dismissRefineUnavailable: @Sendable () -> Void = {}
    var openRefineSystemSettings: @Sendable () -> Void = {}
}

private struct OnboardingScratchpadActionsKey: EnvironmentKey {
    static let defaultValue = OnboardingScratchpadActions()
}

extension EnvironmentValues {
    var onboardingScratchpadActions: OnboardingScratchpadActions {
        get { self[OnboardingScratchpadActionsKey.self] }
        set { self[OnboardingScratchpadActionsKey.self] = newValue }
    }
}

struct OnboardingScratchpadOverlay: View {
    let guidance: OnboardingScratchpadGuidance
    let editorText: String

    @Environment(\.onboardingScratchpadActions) private var actions
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.rascPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    @State private var showDelayedEmptyHint = false
    @State private var emptyHintTask: Task<Void, Never>?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let unavailable = guidance.unavailablePresentation {
                unavailableView(unavailable)
                    .transition(.opacity)
            } else if guidance.isResumeBeat {
                resumeGuidanceView
                    .transition(hintTransition)
            } else if guidance.showEmptyHint && editorText.isEmpty && showDelayedEmptyHint {
                emptyHint
                    .transition(hintTransition)
            } else if (guidance.canShowRefineHint && guidance.showRefineHint) || guidance.showEscapeHint {
                VStack(alignment: .leading, spacing: 6) {
                    if guidance.canShowRefineHint && guidance.showRefineHint {
                        hintRow(
                            symbol: InternalShortcutStore.shared.displayString(for: .refine),
                            text: String(localized: "Refine (optional)")
                        )
                    }
                    if guidance.showEscapeHint {
                        hintRow(
                            symbol: RascShortcutCatalog.hideScratchpad.shortcut,
                            text: String(localized: "Autosaved — hide and continue later")
                        )
                    }
                }
                .transition(hintTransition)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, RascSurfaceLayout.horizontalInset)
        .padding(.vertical, 10)
        .allowsHitTesting(guidance.unavailablePresentation != nil)
        .animation(RascMotion.surface(reduceMotion: reduceMotion), value: guidance)
        .onAppear {
            scheduleEmptyHintIfNeeded()
        }
        .onChange(of: guidance.showEmptyHint) {
            scheduleEmptyHintIfNeeded()
        }
        .onChange(of: editorText) {
            if editorText.isEmpty {
                scheduleEmptyHintIfNeeded()
            } else {
                showDelayedEmptyHint = false
            }
        }
    }

    private var hintTransition: AnyTransition {
        if reduceMotion {
            return .opacity
        }
        return .opacity.combined(with: .offset(y: 5))
    }

    private var emptyHint: some View {
        Group {
            if guidance.isVoiceSupported {
                let hasVoiceShortcut = GlobalShortcutStore.shared.trigger(for: .voiceScratchpad) != nil
                let voiceShortcut = GlobalShortcutStore.shared.displayString(for: .voiceScratchpad)
                Text(
                    guidance.isVoiceEnabled && hasVoiceShortcut
                        ? "Anything unfinished is enough. Type a fragment, or use \(voiceShortcut) to speak."
                        : "Anything unfinished is enough. Type a fragment — you can set up Voice next."
                )
            } else {
                Text("Anything unfinished is enough. Type a fragment to try it.")
            }
        }
        .font(.caption)
        .foregroundStyle(palette.metadataText(for: colorScheme))
        .accessibilityLabel("Anything unfinished is enough. Type or speak a fragment to try it.")
    }

    private var resumeGuidanceView: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Still right where you left it.")
                .font(.caption.weight(.medium))
                .foregroundStyle(palette.secondaryText(for: colorScheme))

            HStack(spacing: 12) {
                if guidance.showKeepHint {
                    HStack(spacing: 6) {
                        ShortcutKeycapView(
                            label: InternalShortcutStore.shared.displayString(for: .keep),
                            style: .compact
                        )
                        Text("Keep")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(palette.keepAccent(for: colorScheme))
                    }
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(palette.keepFill(for: colorScheme), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("Keep, \(InternalShortcutStore.shared.displayString(for: .keep))")
                }

                hintRow(
                    symbol: RascShortcutCatalog.hideScratchpad.shortcut,
                    text: String(localized: "Park & save")
                )
            }
        }
    }

    @ViewBuilder
    private func unavailableView(_ presentation: OnboardingRefineUnavailablePresentation) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            switch presentation {
            case .appleIntelligenceDisabled:
                Text("Refine needs Apple Intelligence.")
                    .font(.caption.weight(.semibold))
                Text("Rasc still works without it.")
                    .font(.caption2)
                    .foregroundStyle(palette.secondaryText(for: colorScheme))
                HStack(spacing: 12) {
                    Button("Open System Settings") {
                        actions.openRefineSystemSettings()
                    }
                    .buttonStyle(.plain)
                    .font(.caption.weight(.medium))
                    Button("Not now") {
                        actions.dismissRefineUnavailable()
                    }
                    .buttonStyle(.plain)
                    .font(.caption.weight(.medium))
                }
            case .modelPreparing:
                Text("Refine is getting ready on your Mac.")
                    .font(.caption.weight(.semibold))
                Text("You can start using Rasc now.")
                    .font(.caption2)
                    .foregroundStyle(palette.secondaryText(for: colorScheme))
                Button("Continue") {
                    actions.dismissRefineUnavailable()
                }
                .buttonStyle(.plain)
                .font(.caption.weight(.medium))
            case .requiresNewerMacOS, .deviceNotEligible, .unsupported:
                Text(presentation.unsupportedCopy?.headline ?? "")
                    .font(.caption.weight(.semibold))
                Text(presentation.unsupportedCopy?.detail ?? "")
                    .font(.caption2)
                    .foregroundStyle(palette.secondaryText(for: colorScheme))
                Button("Continue") {
                    actions.dismissRefineUnavailable()
                }
                .buttonStyle(.plain)
                .font(.caption.weight(.medium))
            }
        }
        .accessibilityElement(children: .contain)
    }

    private func hintRow(symbol: String, text: String) -> some View {
        HStack(spacing: 8) {
            ShortcutKeycapView(label: symbol, style: .compact)
            Text(text)
                .font(.caption)
                .foregroundStyle(palette.secondaryText(for: colorScheme))
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(verbatim: "\(text), \(symbol)"))
    }

    private func scheduleEmptyHintIfNeeded() {
        emptyHintTask?.cancel()

        guard guidance.showEmptyHint, editorText.isEmpty else {
            showDelayedEmptyHint = false
            return
        }

        if reduceMotion {
            showDelayedEmptyHint = true
            return
        }

        guard !showDelayedEmptyHint else { return }

        emptyHintTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled, guidance.showEmptyHint, editorText.isEmpty else { return }
            withAnimation(RascMotion.surface(reduceMotion: reduceMotion)) {
                showDelayedEmptyHint = true
            }
        }
    }
}
