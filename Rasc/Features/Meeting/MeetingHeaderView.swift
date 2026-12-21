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
    let onToggleTranscript: () -> Void
    let onStop: () -> Void
    var onOpenAudioSettings: (() -> Void)? = nil

    @Environment(\.rascPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Button(action: onToggleTranscript) {
                    HStack(spacing: 6) {
                        Text(primaryStatusLabel)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(palette.noteText(for: colorScheme))

                        separatorDot

                        Text(MeetingHeaderFormatting.elapsed(elapsedSeconds))
                            .font(.system(size: 12, weight: .medium))
                            .monospacedDigit()
                            .foregroundStyle(palette.metadataText(for: colorScheme))

                        separatorDot

                        speakerLevelChip(label: MeetingCopy.speakerYou, level: levels.you)
                        speakerLevelChip(label: MeetingCopy.speakerOthers, level: levels.others)

                        Image(systemName: isTranscriptOpen ? "chevron.right" : "chevron.left")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(palette.metadataText(for: colorScheme))
                            .padding(.leading, 2)
                            .accessibilityHidden(true)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .keyboardShortcut("t", modifiers: .command)
                .accessibilityLabel(
                    "\(primaryStatusLabel), \(MeetingHeaderFormatting.elapsed(elapsedSeconds)), \(MeetingCopy.transcriptTitle) \(isTranscriptOpen ? "open" : "closed")"
                )
                .accessibilityHint("Toggles the live transcript drawer (⌘T)")
                .help("\(MeetingCopy.transcriptTitle) (⌘T)")

                if let remainingWarningMinutes {
                    Text(MeetingCopy.remainingWarning(minutes: remainingWarningMinutes))
                        .font(.system(size: 11.5, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(palette.metadataText(for: colorScheme))
                        .lineLimit(1)
                }

                Spacer(minLength: 8)

                Button(action: onStop) {
                    Text(MeetingCopy.stopButtonTitle)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(palette.secondaryText(for: colorScheme))
                        .padding(.horizontal, 8)
                        .frame(height: 22)
                        .background {
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(palette.subtleFill(for: colorScheme))
                        }
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.return, modifiers: [.command, .shift])
                .accessibilityLabel(MeetingCopy.stopCommand)
                .accessibilityHint("Stops Meeting Notes without confirmation (⌘⇧⏎)")
                .help("\(MeetingCopy.stopCommand) (⌘⇧⏎)")
            }

            if let warningCopy = activeAudioWarningCopy {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.circle")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(palette.secondaryText(for: colorScheme))
                        .accessibilityHidden(true)

                    Button {
                        if let onOpenAudioSettings {
                            onOpenAudioSettings()
                        } else if let url = MeetingUIConstants.screenRecordingSettingsURL {
                            NSWorkspace.shared.open(url)
                        }
                    } label: {
                        Text(warningCopy)
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(palette.secondaryText(for: colorScheme))
                            .underline()
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(warningCopy)
                    .accessibilityHint("Opens Privacy & Security, Screen & System Audio Recording")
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
        if isSystemAudioDenied {
            return MeetingCopy.systemAudioDeniedBanner
        }
        if showsSilentOthersWarning {
            return MeetingCopy.silentOthersWarning
        }
        return nil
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

    private var separatorDot: some View {
        Text("·")
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(palette.metadataText(for: colorScheme))
            .accessibilityHidden(true)
    }

    private func speakerLevelChip(label: String, level: Double) -> some View {
        HStack(spacing: 3) {
            Text(label)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(palette.secondaryText(for: colorScheme))

            MeetingNeutralLevelBar(level: level, reduceMotion: reduceMotion)
                .accessibilityHidden(true)
        }
    }
}

/// Tiny neutral monochrome level bar used for `You` and `Others` in the Meeting header.
/// Completely still at rest.
private struct MeetingNeutralLevelBar: View {
    let level: Double
    let reduceMotion: Bool

    @Environment(\.rascPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let clamped = min(1, max(0, level))
        let height = 3.0 + clamped * 9.0
        RoundedRectangle(cornerRadius: 1, style: .continuous)
            .fill(palette.secondaryText(for: colorScheme).opacity(0.32 + clamped * 0.68))
            .frame(width: 3, height: height)
            .frame(width: 3, height: 12, alignment: .bottom)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.08), value: clamped)
    }
}
