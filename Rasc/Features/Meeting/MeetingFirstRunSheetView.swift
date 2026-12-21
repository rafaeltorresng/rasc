import SwiftUI

/// First-start plain-language disclosure for Meeting Notes.
/// Uses neutral graphite/paper surfaces only (no copper, no orb, no decorative animation).
struct MeetingFirstRunSheetView: View {
    let onContinue: () -> Void
    let onCancel: () -> Void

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

            VStack(alignment: .leading, spacing: 10) {
                Text(MeetingCopy.firstRunBody)
                    .font(.system(size: 13))
                    .foregroundStyle(palette.noteText(for: colorScheme))
                    .fixedSize(horizontal: false, vertical: true)

                Text(MeetingCopy.firstRunNoBotNote)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(palette.secondaryText(for: colorScheme))
                    .fixedSize(horizontal: false, vertical: true)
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
            .padding(.top, 4)
        }
        .padding(20)
        .frame(width: 396)
        .background(palette.canvas(for: colorScheme))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(MeetingCopy.featureName)
    }
}
