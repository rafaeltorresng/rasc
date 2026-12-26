import RascCore
import SwiftUI

/// The person's own notes, each with the exact words said around it. The transcript is one tab away.
struct MeetingMomentsView: View {
    let moments: [MeetingMoment]
    let speakers: MeetingSpeakers
    let width: MeetingWidth
    let actions: MeetingLineActions
    let onRename: (MeetingTurn, String, MeetingSpeakerScope) -> Void
    let onShow: (Int64) -> Void

    @Environment(\.rascPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 40) {
                ForEach(moments) { moment in
                    VStack(alignment: .leading, spacing: 14) {
                        VStack(alignment: .leading, spacing: 5) {
                            ForEach(moment.notes, id: \.line, content: heading)
                        }
                        if moment.turns.isEmpty {
                            Text(MeetingCopy.noWordsAround)
                                .font(.system(size: 13))
                                .foregroundStyle(palette.metadataText(for: colorScheme))
                                .padding(.leading, MeetingLayout.speakerColumn + MeetingLayout.columnGap)
                        }
                        ForEach(moment.turns) { turn in
                            MeetingTurnRow(
                                turn: turn, speakers: speakers, query: "", offersSingleLines: true,
                                actions: actions, onRename: onRename, onShow: onShow
                            )
                        }
                    }
                }
                Color.clear.frame(height: 1)
            }
            .foregroundStyle(palette.noteText(for: colorScheme))
            .frame(maxWidth: MeetingLayout.readingWidth, alignment: .leading)
            .padding(.horizontal, width.horizontalPadding)
            .padding(.top, 22)
            .frame(maxWidth: .infinity)
        }
        .accessibilityLabel(MeetingCopy.momentsTitle)
    }

    private func heading(_ note: MeetingMoment.Note) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: MeetingLayout.columnGap) {
            MeetingTimeLink(timeMs: note.timeMs, onShow: onShow)
                .frame(width: MeetingLayout.speakerColumn, alignment: .leading)
            Text(note.text)
                .font(.system(size: 16, weight: .semibold))
                .lineSpacing(3)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
        }
    }
}

/// A time that shows its place in the transcript.
struct MeetingTimeLink: View {
    let timeMs: Int64
    let onShow: (Int64) -> Void

    @State private var isHovered = false
    @Environment(\.rascPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme

    private var time: String { MeetingHeaderFormatting.transcriptTimestamp(milliseconds: Int(timeMs)) }

    var body: some View {
        Button { onShow(timeMs) } label: {
            Text(time)
                .font(.system(size: 11))
                .monospacedDigit()
                .underline(isHovered)
                .foregroundStyle(palette.metadataText(for: colorScheme))
                .contentShape(Rectangle().inset(by: -4))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(MeetingCopy.showInTranscript)
        .accessibilityLabel(Text(verbatim: "\(time). \(MeetingCopy.showInTranscript)"))
    }
}

/// What the last correction did, with its Undo.
struct MeetingEditBar: View {
    let model: MeetingWindowModel

    static let staysFor: Duration = .seconds(12)

    @Environment(\.rascPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityVoiceOverEnabled) private var isVoiceOverOn

    /// Two lines removed one after the other say the same, and each stays its whole time.
    private var stamp: [String] { [model.lastEdit?.id.uuidString ?? "", message] }
    private var message: String { model.editFailed ? MeetingCopy.changeFailed : model.lastEdit?.message ?? "" }

    private var words: some View {
        Text(message)
            .font(.system(size: 12.5, weight: .medium))
            .foregroundStyle(palette.noteText(for: colorScheme))
            .lineLimit(2)
            .padding(.trailing, 6)
    }

    @ViewBuilder private var buttons: some View {
        if model.lastEdit != nil {
            Button(MeetingCopy.undo) { Task { await model.undoLastEdit() } }
                .buttonStyle(MeetingButtonStyle(isOn: true, height: 26))
            if model.lastEdit?.word != nil {
                Button(MeetingCopy.addToCustomWords) { Task { await model.teachCorrectedWord() } }
                    .buttonStyle(MeetingButtonStyle(isOn: true, height: 26))
            }
        }
        Button { model.dismissEdit() } label: {
            RascInkGlyph(kind: .cross, ink: palette.secondaryText(for: colorScheme), size: 9).frame(width: 22, height: 26)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Dismiss")
    }

    var body: some View {
        // The buttons move under the words when a narrow window can't hold both.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) {
                words.fixedSize()
                buttons
            }
            VStack(alignment: .leading, spacing: 4) {
                words
                HStack(spacing: 6) { buttons }
            }
            .padding(.vertical, 6)
        }
        .padding(.leading, 14)
        .padding(.trailing, 6)
        .frame(minHeight: 40)
        .background(palette.raisedFill(for: colorScheme), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(palette.border(for: colorScheme), lineWidth: 1)
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 14)
        .accessibilityElement(children: .contain)
        .onChange(of: stamp, initial: true) {
            RascAccessibility.announce(model.lastEdit == nil ? message : String(localized: "\(message) Undo is available.", comment: "VoiceOver: what just changed, then that it can be undone"))
        }
        // ⌘Z still works once it leaves.
        .task(id: stamp) {
            guard !isVoiceOverOn, (try? await Task.sleep(for: Self.staysFor)) != nil else { return }
            model.dismissEdit()
        }
    }
}
