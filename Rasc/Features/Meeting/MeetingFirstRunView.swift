import AppKit
import SwiftUI

/// First-start plain-language disclosure and live permissions checklist, shown inside the meeting window.
/// Uses neutral graphite/paper surfaces only (no copper, no orb, no decorative animation).
struct MeetingFirstRunView: View {
    var permissionStatus: MeetingPermissionStatus = .unknown
    let onContinue: () -> Void
    let onCancel: () -> Void
    var onOpenSettings: ((URL) -> Void)? = nil

    @Environment(\.rascPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme

    private var ink: Color { palette.noteText(for: colorScheme) }
    private var ghost: Color { palette.secondaryText(for: colorScheme) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 12) {
                VStack(spacing: 0) {
                    RascInkLine(level: 0.62, ink: ink, ghost: ghost, weight: 1.9).frame(height: 20)
                    RascInkLine(level: 0.3, ink: ink, ghost: ghost, seed: 1.9, weight: 1.9).frame(height: 20)
                }
                .frame(width: 92)
                .rascDrawnFrozenTime(0.78)

                Text(MeetingCopy.featureName)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(ink)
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

                Text(MeetingCopy.firstRunAskNote)
                    .font(.system(size: 12))
                    .foregroundStyle(palette.metadataText(for: colorScheme))
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(spacing: 0) {
                permissionRow(
                    title: MeetingCopy.permissionMicrophone,
                    state: permissionStatus.microphone,
                    settingsURL: MeetingUIConstants.microphoneSettingsURL,
                    accessibilityHint: String(localized: "Opens Privacy & Security, Microphone")
                )

                Rectangle()
                    .fill(palette.border(for: colorScheme).opacity(0.65))
                    .frame(height: 1)
                    .accessibilityHidden(true)

                permissionRow(
                    title: MeetingCopy.permissionSystemAudio,
                    state: permissionStatus.systemAudio,
                    settingsURL: MeetingUIConstants.systemAudioSettingsURL,
                    accessibilityHint: String(localized: "Opens Privacy & Security, Screen & System Audio Recording")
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

                Button(MeetingCopy.firstRunCancel, action: onCancel)
                    .buttonStyle(MeetingButtonStyle())
                    .keyboardShortcut(.cancelAction)
                Button(MeetingCopy.firstRunContinue, action: onContinue)
                    .buttonStyle(MeetingButtonStyle(isProminent: true))
                    .keyboardShortcut(.defaultAction)
            }
            .padding(.top, 2)
        }
        .padding(20)
        .frame(maxWidth: 416)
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
            Group {
                switch state {
                case .granted: RascInkGlyph(kind: .check, ink: ink, size: 14)
                case .denied: RascInkGlyph(kind: .alert, ink: ink, size: 14)
                case .needsPrompt: Circle().strokeBorder(ghost.opacity(0.7), lineWidth: 1.4).frame(width: 11, height: 11)
                }
            }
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
                .accessibilityLabel(String(localized: "Open Settings for \(title)", comment: "VoiceOver; the placeholder is a permission name"))
                .accessibilityHint(accessibilityHint)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .accessibilityElement(children: .contain)
    }
}
