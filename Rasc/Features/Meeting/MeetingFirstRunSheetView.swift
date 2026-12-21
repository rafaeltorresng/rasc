import AppKit
import SwiftUI

/// First-start plain-language disclosure and live permissions checklist for Meeting Notes.
/// Uses neutral graphite/paper surfaces only (no copper, no orb, no decorative animation).
struct MeetingFirstRunSheetView: View {
    var permissionStatus: MeetingPermissionStatus = .unknown
    let onContinue: () -> Void
    let onCancel: () -> Void
    var onOpenSettings: ((URL) -> Void)? = nil

    @Environment(\.rascPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 8) {
                Image(systemName: "waveform.and.mic")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(palette.secondaryText(for: colorScheme))
                    .accessibilityHidden(true)

                Text(MeetingCopy.featureName)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(palette.noteText(for: colorScheme))
                    .accessibilityAddTraits(.isHeader)
            }

            VStack(alignment: .leading, spacing: 8) {
                Text(MeetingCopy.firstRunBody)
                    .font(.system(size: 13))
                    .foregroundStyle(palette.noteText(for: colorScheme))
                    .fixedSize(horizontal: false, vertical: true)

                Text(MeetingCopy.firstRunNoBotNote)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(palette.secondaryText(for: colorScheme))
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(spacing: 0) {
                permissionRow(
                    title: MeetingCopy.permissionMicrophone,
                    state: permissionStatus.microphone,
                    settingsURL: MeetingUIConstants.microphoneSettingsURL,
                    accessibilityHint: "Opens Privacy & Security, Microphone"
                )

                Rectangle()
                    .fill(palette.border(for: colorScheme).opacity(0.65))
                    .frame(height: 1)
                    .accessibilityHidden(true)

                permissionRow(
                    title: MeetingCopy.permissionSystemAudio,
                    state: permissionStatus.systemAudio,
                    settingsURL: MeetingUIConstants.screenRecordingSettingsURL,
                    accessibilityHint: "Opens Privacy & Security, Screen & System Audio Recording"
                )
            }
            .background {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(palette.subtleFill(for: colorScheme))
            }
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(palette.border(for: colorScheme).opacity(0.75), lineWidth: 1)
            }

            HStack(spacing: 10) {
                Spacer(minLength: 0)

                Button(action: onCancel) {
                    Text(MeetingCopy.firstRunCancel)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(palette.secondaryText(for: colorScheme))
                        .padding(.horizontal, 12)
                        .frame(height: 28)
                        .background {
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(palette.subtleFill(for: colorScheme))
                        }
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
                .accessibilityLabel(MeetingCopy.firstRunCancel)

                Button(action: onContinue) {
                    Text(MeetingCopy.firstRunContinue)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(palette.actionPrimaryLabel(for: colorScheme))
                        .padding(.horizontal, 14)
                        .frame(height: 28)
                        .background {
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(palette.actionPrimaryFill(for: colorScheme))
                        }
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.defaultAction)
                .accessibilityLabel(MeetingCopy.firstRunContinue)
            }
            .padding(.top, 2)
        }
        .padding(20)
        .frame(width: 416)
        .background(palette.canvas(for: colorScheme))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(MeetingCopy.featureName)
    }

    private func permissionRow(
        title: String,
        state: MeetingPermissionState,
        settingsURL: URL?,
        accessibilityHint: String
    ) -> some View {
        HStack(spacing: 10) {
            Image(systemName: state.systemImageName)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(
                    state == .granted
                        ? palette.noteText(for: colorScheme)
                        : palette.secondaryText(for: colorScheme)
                )
                .frame(width: 16)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(palette.noteText(for: colorScheme))
                Text(state.statusLabel)
                    .font(.system(size: 11.5))
                    .foregroundStyle(palette.metadataText(for: colorScheme))
            }

            Spacer(minLength: 8)

            if state.needsSettingsLink, let settingsURL {
                Button {
                    if let onOpenSettings {
                        onOpenSettings(settingsURL)
                    } else {
                        NSWorkspace.shared.open(settingsURL)
                    }
                } label: {
                    Text(MeetingCopy.openSettingsButton)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(palette.secondaryText(for: colorScheme))
                        .padding(.horizontal, 9)
                        .frame(height: 24)
                        .background {
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(palette.raisedFill(for: colorScheme))
                        }
                        .overlay {
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .strokeBorder(palette.border(for: colorScheme).opacity(0.75), lineWidth: 1)
                        }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(MeetingCopy.openSettingsButton) for \(title)")
                .accessibilityHint(accessibilityHint)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .accessibilityElement(children: .contain)
    }
}
