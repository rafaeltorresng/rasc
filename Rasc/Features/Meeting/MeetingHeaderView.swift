import AppKit
import SwiftUI

/// Compact one-line Meeting Notes header shown above the Scratchpad body while a session is active.
/// Invariants: neutral graphite/paper only (no copper, no orb, no looping animation at rest).
struct MeetingHeaderView: View {
    let state: MeetingUIState
    let elapsedSeconds: Int
    let levels: MeetingAudioLevels
    let isTranscriptOpen: Bool
    var isSystemAudioDenied: Bool = false
    let showsSilentOthersWarning: Bool
    let remainingWarningMinutes: Int?
    var captureWarning: MeetingCaptureWarning? = nil
    let onToggleTranscript: () -> Void
    let onStop: () -> Void
    var onOpenAudioSettings: (() -> Void)? = nil

    @Environment(\.rascPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 14) {
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    Text(primaryStatusLabel)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(palette.noteText(for: colorScheme))
                    if state == .recording {
                        Text(MeetingHeaderFormatting.elapsed(elapsedSeconds))
                            .font(.system(size: 12, weight: .medium))
                            .monospacedDigit()
                            .foregroundStyle(palette.metadataText(for: colorScheme))
                    }
                }
                .fixedSize()
                .accessibilityElement(children: .combine)

                ViewThatFits(in: .horizontal) {
                    voices(showsLabels: true)
                    voices(showsLabels: false)
                    EmptyView()
                }

                Spacer(minLength: 0)

                if let remainingWarningMinutes {
                    Text(MeetingCopy.remainingWarning(minutes: remainingWarningMinutes))
                        .font(.system(size: 12, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(palette.noteText(for: colorScheme))
                        .fixedSize()
                }

                HStack(spacing: 6) {
                    Button(action: onToggleTranscript) {
                        Text(MeetingCopy.transcriptTitle)
                    }
                    .buttonStyle(MeetingBarButtonStyle(isOn: isTranscriptOpen))
                    .keyboardShortcut("t", modifiers: .command)
                    .accessibilityValue(isTranscriptOpen ? "Open" : "Closed")
                    .accessibilityHint("Shows or hides the live transcript (⌘T)")
                    .help("\(MeetingCopy.transcriptTitle) (⌘T)")

                    Button(action: onStop) {
                        HStack(spacing: 5) {
                            RascInkGlyph(kind: .stop, ink: palette.noteText(for: colorScheme), size: 10)
                            Text(MeetingCopy.stopButtonTitle)
                        }
                    }
                    .buttonStyle(MeetingBarButtonStyle(isOn: true))
                    .keyboardShortcut(.return, modifiers: [.command, .shift])
                    .disabled(state == .finishing)
                    .accessibilityLabel(MeetingCopy.stopCommand)
                    .accessibilityHint("Stops Meeting Notes without confirmation (⌘⇧⏎)")
                    .help("\(MeetingCopy.stopCommand) (⌘⇧⏎)")
                }
                .fixedSize()
            }

            if let warningCopy = activeAudioWarningCopy {
                HStack(spacing: 6) {
                    RascInkGlyph(kind: .alert, ink: palette.noteText(for: colorScheme), size: 12)

                    Button {
                        if let onOpenAudioSettings {
                            onOpenAudioSettings()
                        } else if let url = MeetingUIConstants.screenRecordingSettingsURL {
                            NSWorkspace.shared.open(url)
                        }
                    } label: {
                        Text(warningCopy)
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(palette.noteText(for: colorScheme))
                    }
                    .buttonStyle(.plain)
                    .allowsHitTesting(captureWarning == nil)
                    .accessibilityLabel(warningCopy)
                    .accessibilityHint(captureWarning == nil ? "Opens Privacy & Security, Screen & System Audio Recording" : "")
                }
            }
        }
        .padding(.horizontal, RascSurfaceLayout.horizontalInset)
        .padding(.vertical, 6)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(palette.border(for: colorScheme).opacity(0.65))
                .frame(height: 1)
                .allowsHitTesting(false)
        }
        .accessibilityElement(children: .contain)
    }

    private var activeAudioWarningCopy: String? {
        MeetingCopy.activeWarning(
            capture: captureWarning,
            isSystemAudioDenied: isSystemAudioDenied,
            isOthersSilent: showsSilentOthersWarning
        )
    }

    private var primaryStatusLabel: String {
        switch state {
        case .preparing:
            MeetingCopy.preparingStatus
        case .finishing:
            MeetingCopy.finishingStatus
        default:
            "Meeting"
        }
    }

    private func voices(showsLabels: Bool) -> some View {
        HStack(spacing: 12) {
            voice(MeetingCopy.speakerYou, level: levels.you, seed: 0, showsLabel: showsLabels)
            voice(MeetingCopy.speakerOthers, level: levels.others, seed: 1.9, showsLabel: showsLabels)
        }
        .fixedSize()
        .accessibilityHidden(true)
    }

    private func voice(_ label: String, level: Double, seed: Double, showsLabel: Bool) -> some View {
        HStack(spacing: 5) {
            if showsLabel {
                Text(label)
                    .font(.system(size: 11.5))
                    .foregroundStyle(palette.secondaryText(for: colorScheme))
            }
            RascInkLine(
                level: level,
                ink: palette.noteText(for: colorScheme),
                ghost: palette.secondaryText(for: colorScheme),
                seed: seed,
                weight: 1.5
            )
            .frame(width: 38, height: 16)
        }
    }
}

/// Quiet text button shared by the Meeting Notes bars.
struct MeetingBarButtonStyle: ButtonStyle {
    var isOn = false
    var isProminent = false

    @Environment(\.rascPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(isProminent ? palette.actionPrimaryLabel(for: colorScheme) : palette.noteText(for: colorScheme))
            .lineLimit(1)
            .padding(.horizontal, 10)
            .frame(height: 24)
            .background(fill(isPressed: configuration.isPressed), in: Capsule(style: .continuous))
            .contentShape(Capsule())
            .opacity(isEnabled ? 1 : 0.5)
            .onHover { isHovered = $0 }
    }

    private func fill(isPressed: Bool) -> Color {
        if isProminent { return palette.actionPrimaryFill(for: colorScheme).opacity(isHovered || isPressed ? 0.86 : 1) }
        if isPressed || (isHovered && isOn) { return palette.border(for: colorScheme) }
        return isOn || isHovered ? palette.subtleFill(for: colorScheme) : .clear
    }
}
