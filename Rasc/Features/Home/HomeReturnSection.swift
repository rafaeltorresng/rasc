import RascCore
import SwiftUI

/// Not the note id. `scrollTo(note.id)` must land on the main list row, not this copy.
enum HomeReturnScrollID {
    static func row(_ noteID: UUID) -> String {
        "home-return-\(noteID.uuidString)"
    }
}

/// Quiet Home list for thoughts left unkept longer than a week.
struct HomeReturnSection: View {
    let notes: [Note]
    let meetingInfo: [UUID: MeetingRowInfo]
    let timestamp: (Note) -> String
    let onKeep: (UUID) -> Void
    let onRefine: (UUID) -> Void
    let onDiscard: (UUID) -> Void
    let onNotNow: (UUID) -> Void
    let onHide: () -> Void

    @Environment(\.rascPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            VStack(alignment: .leading, spacing: 0) {
                let rows = notes.map { ReturnRowIdentity(note: $0) }
                ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                    HomeReturnRow(
                        note: row.note,
                        meetingInfo: meetingInfo[row.note.id],
                        timestamp: timestamp(row.note),
                        onKeep: { onKeep(row.note.id) },
                        onRefine: { onRefine(row.note.id) },
                        onDiscard: { onDiscard(row.note.id) },
                        onNotNow: { onNotNow(row.note.id) }
                    )
                    .id(row.id)
                    if index < rows.count - 1 {
                        Rectangle()
                            .fill(palette.border(for: colorScheme).opacity(0.45))
                            .frame(height: 1)
                            .padding(.horizontal, 12)
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 8) {
            Text("Older than a week")
                .textCase(.uppercase)
                .font(.system(size: 10.5, weight: .semibold))
                .tracking(0.85)
                .foregroundStyle(palette.homeSectionLabel(for: colorScheme))
                .accessibilityAddTraits(.isHeader)
                .accessibilityLabel("Older than a week")

            Spacer(minLength: 8)

            Button("Hide", action: onHide)
                .buttonStyle(.plain)
                .focusable(true, interactions: .activate)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(palette.metadataText(for: colorScheme))
                .accessibilityLabel("Hide older than a week")
                .help("Hide this section")
        }
        .padding(.horizontal, 12)
    }
}

/// Scroll identity for the weekly row. Distinct from `Note.id`, which the main list uses.
private struct ReturnRowIdentity: Identifiable {
    let note: Note
    var id: String { HomeReturnScrollID.row(note.id) }
}

private struct HomeReturnRow: View {
    let note: Note
    let meetingInfo: MeetingRowInfo?
    let timestamp: String
    let onKeep: () -> Void
    let onRefine: () -> Void
    let onDiscard: () -> Void
    let onNotNow: () -> Void

    @Environment(\.rascPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.noteTextSize) private var noteTextSize

    private var canKeep: Bool {
        HomeMeetingPresentation.canKeep(note, info: meetingInfo)
    }

    private var title: String {
        HomeMeetingPresentation.title(for: note)
    }

    private var metadata: String? {
        HomeMeetingPresentation.metadata(for: meetingInfo)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 16) {
                VStack(alignment: .leading, spacing: 2.5) {
                    Text(title)
                        .font(.system(size: noteTextSize.points(13.5), weight: .semibold))
                        .foregroundStyle(palette.noteText(for: colorScheme, fallback: .primary.opacity(0.92)))
                        .lineLimit(1)
                        .truncationMode(.tail)

                    if let excerpt = HomeMeetingPresentation.excerpt(for: note, info: meetingInfo, otherwise: note.displayHomeExcerpt) {
                        Text(excerpt)
                            .font(.system(size: noteTextSize.points(12.5)))
                            .foregroundStyle(palette.noteText(for: colorScheme, fallback: palette.secondaryText(for: colorScheme)))
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }

                Spacer(minLength: 12)

                HStack(alignment: .center, spacing: 7) {
                    if note.hasImages {
                        Image(systemName: "photo")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(palette.metadataText(for: colorScheme))
                            .accessibilityLabel("Contains image")
                    }
                    if note.origin == .dictation {
                        Image(systemName: "mic")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(palette.metadataText(for: colorScheme))
                            .accessibilityLabel("Dictated")
                    }
                    if let metadata {
                        Text(metadata)
                            .font(.system(size: 11, weight: .medium))
                            .monospacedDigit()
                            .foregroundStyle(palette.metadataText(for: colorScheme))
                            .lineLimit(1)
                    }
                    Text(timestamp)
                        .font(.system(size: 11, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(palette.metadataText(for: colorScheme))
                        .lineLimit(1)
                }
            }

            HStack(spacing: 10) {
                Button(action: onKeep) {
                    Text("Keep", comment: "Keep is a product name; do not translate. Button, verb")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(palette.keepAccent(for: colorScheme))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(palette.keepFill(for: colorScheme), in: Capsule(style: .continuous))
                }
                .buttonStyle(.plain)
                .focusable(true, interactions: .activate)
                .disabled(!canKeep)
                .opacity(canKeep ? 1 : 0.4)
                .accessibilityLabel("Keep \(title)")
                .help("Keep")

                actionButton(String(localized: "Refine", comment: "Refine is a product name; do not translate"), action: onRefine)
                actionButton(String(localized: "Discard"), role: .destructive, action: onDiscard)
                actionButton(String(localized: "Not now"), action: onNotNow)
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, minHeight: noteTextSize == .large ? 54 : 48, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel([title, metadata].compactMap { $0 }.joined(separator: ", "))
    }

    private func actionButton(
        _ actionTitle: String,
        role: ButtonRole? = nil,
        action: @escaping () -> Void
    ) -> some View {
        Button(role: role, action: action) {
            Text(actionTitle)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(
                    role == .destructive
                        ? palette.destructiveText(for: colorScheme)
                        : palette.secondaryText(for: colorScheme)
                )
        }
        .buttonStyle(.plain)
        .focusable(true, interactions: .activate)
        .accessibilityLabel(Text(verbatim: "\(actionTitle) \(title)"))
        .help(actionTitle)
    }
}
