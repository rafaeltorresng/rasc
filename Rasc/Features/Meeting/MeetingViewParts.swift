import AppKit
import RascCore
import SwiftUI

// MARK: - Margin

/// The transcript is the page, or the moments made from it. The margin sits beside it, or takes its place when
/// the window is narrow.
struct MeetingSplit<Main: View, Margin: View>: View {
    let model: MeetingWindowModel
    let width: MeetingWidth
    var hasMoments = false
    @ViewBuilder let main: Main
    @ViewBuilder let margin: Margin

    @Environment(\.rascPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        if width.fitsMargin {
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    if hasMoments { tabs }
                    main.frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                if !model.isMarginCollapsed {
                    Rectangle().fill(palette.border(for: colorScheme).opacity(0.6)).frame(width: 1)
                    margin.frame(width: MeetingLayout.marginWidth)
                }
            }
        } else {
            VStack(spacing: 0) {
                tabs
                if model.showsNotesTab {
                    margin.frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    main.frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
    }

    private var tabs: some View {
        HStack(spacing: 2) {
            if hasMoments {
                tab(MeetingCopy.momentsTitle, isSelected: !showsNotes && model.showsMoments) {
                    model.showMoments()
                }
                .keyboardShortcut("1", modifiers: .command)
                .help("Your notes, with what was said around them (⌘1)")
            }
            tab(MeetingCopy.transcriptTitle, isSelected: !showsNotes && !model.showsMoments) {
                model.showsNotesTab = false
                model.showsTranscript = true
            }
            .keyboardShortcut("2", modifiers: .command)
            .help(hasMoments ? "The whole transcript (⌘2)" : "The whole transcript")
            if !width.fitsMargin {
                tab(MeetingCopy.marginTab, isSelected: showsNotes) { model.showsNotesTab = true }
                    .help("Your notes (⌥⌘N)")
            }
        }
        .padding(2)
        .background(palette.subtleFill(for: colorScheme), in: Capsule(style: .continuous))
        .padding(.top, MeetingLayout.top)
        .padding(.bottom, 2)
    }

    private var showsNotes: Bool { model.showsNotesTab && !width.fitsMargin }

    private func tab(_ title: String, isSelected: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(isSelected ? palette.noteText(for: colorScheme) : palette.secondaryText(for: colorScheme))
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 8)
                .frame(minWidth: 96)
                .frame(height: 24)
                .background(isSelected ? palette.raisedFill(for: colorScheme) : .clear, in: Capsule(style: .continuous))
                .overlay {
                    if isSelected { Capsule(style: .continuous).strokeBorder(palette.border(for: colorScheme), lineWidth: 1) }
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// A plain column to write in, lighter than what was said.
struct MeetingMarginView: View {
    let notes: MeetingNotes
    let onEdit: (String) -> Void
    /// Shows what was being said when a line was written.
    let onShow: (Int64) -> Void
    var error: String?

    @Environment(\.rascPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(MeetingCopy.marginTitle)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(palette.secondaryText(for: colorScheme))
                .padding(.horizontal, 5)
                .accessibilityAddTraits(.isHeader)
            MeetingNotesEditor(notes: notes, onEdit: onEdit, onShow: onShow)
                .overlay(alignment: .topLeading) {
                    if notes.text.isEmpty {
                        Text(MeetingCopy.marginPlaceholder)
                            .font(.system(size: 13.5))
                            .foregroundStyle(palette.metadataText(for: colorScheme))
                            // The editor's own inset, so the words start where the placeholder was.
                            .padding(.leading, 5)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
            if let error {
                Text(error)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(palette.noteText(for: colorScheme))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 5)
            }
        }
        .padding(.horizontal, 13)
        .padding(.top, 16)
        .padding(.bottom, 12)
    }
}

// MARK: - Speakers

/// A small drawn mark that tells named voices apart without color.
struct RascInkSpeakerMark: View {
    let number: Int
    let ink: Color

    var body: some View {
        InkSpeakerStrokes(shape: (number - 1) % 4)
            .stroke(ink, style: StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round))
            .frame(width: 8, height: 8)
            .accessibilityHidden(true)
    }
}

private struct InkSpeakerStrokes: Shape {
    let shape: Int

    func path(in rect: CGRect) -> Path {
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + x / 8 * rect.width, y: rect.minY + y / 8 * rect.height)
        }
        var path = Path()
        switch shape {
        case 0: // ring
            path.move(to: p(4, 0.8))
            path.addQuadCurve(to: p(7.2, 4.1), control: p(7.3, 0.9))
            path.addQuadCurve(to: p(3.9, 7.2), control: p(7.0, 7.1))
            path.addQuadCurve(to: p(0.8, 4.0), control: p(0.8, 7.0))
            path.addQuadCurve(to: p(4, 0.8), control: p(1.0, 1.0))
        case 1: // triangle
            path.move(to: p(4.1, 0.9))
            path.addQuadCurve(to: p(7.3, 6.8), control: p(5.9, 3.6))
            path.addQuadCurve(to: p(0.8, 6.9), control: p(4.0, 6.5))
            path.addQuadCurve(to: p(4.1, 0.9), control: p(2.1, 3.7))
        case 2: // square
            path.move(to: p(1.2, 1.3))
            path.addQuadCurve(to: p(6.9, 1.1), control: p(4.0, 0.8))
            path.addQuadCurve(to: p(6.8, 6.8), control: p(7.2, 4.0))
            path.addQuadCurve(to: p(1.1, 6.7), control: p(4.0, 7.1))
            path.addQuadCurve(to: p(1.2, 1.3), control: p(0.8, 4.0))
        default: // two strokes
            path.move(to: p(1.0, 2.6))
            path.addQuadCurve(to: p(7.0, 2.3), control: p(4.0, 1.7))
            path.move(to: p(1.1, 5.8))
            path.addQuadCurve(to: p(6.9, 5.5), control: p(4.1, 6.4))
        }
        return path
    }
}

/// Names a voice by hand. Return saves, Esc cancels, and an empty name gives back Others.
struct MeetingSpeakerEditor: View {
    let turn: MeetingTurn
    let speakers: MeetingSpeakers
    let offersSingleLines: Bool
    let onSave: (String, MeetingSpeakerScope) -> Void
    let onCancel: () -> Void

    @State private var name: String
    @State private var scope: MeetingSpeakerScope
    @FocusState private var isFocused: Bool
    @Environment(\.rascPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme

    init(
        turn: MeetingTurn, speakers: MeetingSpeakers, offersSingleLines: Bool,
        onSave: @escaping (String, MeetingSpeakerScope) -> Void, onCancel: @escaping () -> Void
    ) {
        self.turn = turn
        self.speakers = speakers
        self.offersSingleLines = offersSingleLines
        self.onSave = onSave
        self.onCancel = onCancel
        _name = State(initialValue: speakers.names[turn.speaker ?? MeetingSpeakers.everyoneElse] ?? "")
        _scope = State(initialValue: Self.defaultScope(turn: turn, speakers: speakers, offersSingleLines: offersSingleLines))
    }

    /// Naming everyone comes first; once someone has a name, a stray paragraph is more likely someone else.
    static func defaultScope(turn: MeetingTurn, speakers: MeetingSpeakers, offersSingleLines: Bool) -> MeetingSpeakerScope {
        let isNumbered = (turn.speaker ?? MeetingSpeakers.everyoneElse) != MeetingSpeakers.everyoneElse
        return isNumbered || speakers.names.isEmpty || !offersSingleLines ? .sameVoice : .onlyHere
    }

    /// Names already used in this meeting, other than the one this voice has.
    static func choices(turn: MeetingTurn, speakers: MeetingSpeakers) -> [String] {
        let current = speakers.names[turn.speaker ?? MeetingSpeakers.everyoneElse]
        return speakers.names.sorted { $0.key < $1.key }.map(\.value).reduce(into: []) { names, name in
            if name != current, !names.contains(name) { names.append(name) }
        }
    }

    private var isNumbered: Bool { (turn.speaker ?? MeetingSpeakers.everyoneElse) != MeetingSpeakers.everyoneElse }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            TextField(String(), text: $name)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .background(alignment: .leading) {
                    if name.isEmpty {
                        Text("Name").foregroundStyle(palette.metadataText(for: colorScheme)).accessibilityHidden(true)
                    }
                }
                .focused($isFocused)
                .onSubmit { onSave(name, scope) }
                .onExitCommand(perform: onCancel)
                .padding(.horizontal, 9)
                .frame(height: 28)
                .background(palette.subtleFill(for: colorScheme), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(palette.border(for: colorScheme), lineWidth: 1)
                }
                .accessibilityLabel("Speaker name")

            let choices = Self.choices(turn: turn, speakers: speakers)
            if !choices.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(choices, id: \.self) { choice in
                            Button(choice) { onSave(choice, scope) }
                                .buttonStyle(MeetingButtonStyle(isOn: true, height: 24))
                        }
                    }
                }
            }

            if offersSingleLines {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 6) { scopeButtons }
                    VStack(alignment: .leading, spacing: 6) { scopeButtons }
                }
            }

            Text(speakers.isSingleVoice ? "Leave empty to show no name." : "Leave empty to show Others.")
                .font(.system(size: 11))
                .foregroundStyle(palette.metadataText(for: colorScheme))
        }
        .foregroundStyle(palette.noteText(for: colorScheme))
        .padding(12)
        .frame(width: 244)
        .onAppear { DispatchQueue.main.async { isFocused = true } }
    }

    @ViewBuilder private var scopeButtons: some View {
        scopeButton(
            isNumbered ? String(localized: "All their lines")
                : speakers.isSingleVoice ? String(localized: "All lines") : String(localized: "Everyone else"),
            .sameVoice
        )
        scopeButton(String(localized: "Only here", comment: "Rename only this paragraph"), .onlyHere)
    }

    private func scopeButton(_ title: String, _ value: MeetingSpeakerScope) -> some View {
        Button { scope = value } label: {
            HStack(spacing: 5) {
                if scope == value { RascInkGlyph(kind: .check, ink: palette.noteText(for: colorScheme), size: 10) }
                Text(title)
            }
        }
        .buttonStyle(MeetingButtonStyle(isOn: scope == value, isRaised: false, height: 24))
        .accessibilityAddTraits(scope == value ? .isSelected : [])
    }
}

// MARK: - Missing model

/// A meeting was asked for without the speech model: get it here, then start.
struct MeetingModelView: View {
    @ObservedObject var capture: VoiceCapture
    var title = MeetingCopy.modelTitle
    var startTitle = MeetingCopy.startCommand
    let onStart: () -> Void

    @Environment(\.rascPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(spacing: 14) {
            RascDrawnVignette(kind: .voiceWaves)
            VStack(spacing: 6) {
                Text(title)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(palette.noteText(for: colorScheme))
                    .accessibilityAddTraits(.isHeader)
                Text(message)
                    .font(.system(size: 13.5))
                    .foregroundStyle(palette.secondaryText(for: colorScheme))
            }
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: 340)

            if case let .downloading(downloaded, total) = capture.setup {
                progress(downloaded: downloaded, total: total)
            } else if capture.hasSpeechModel {
                Button(startTitle, action: onStart)
                    .buttonStyle(MeetingButtonStyle(isProminent: true, height: 32))
                    .keyboardShortcut(.defaultAction)
            } else {
                Button(downloadTitle) {
                    capture.downloadModel(forMeeting: true)
                }
                .buttonStyle(MeetingButtonStyle(isProminent: true, height: 32))
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onChange(of: capture.setup) { _, setup in
            if setup == .installed { RascAccessibility.announce(MeetingCopy.modelReady) }
        }
    }

    /// A download that stopped carries on where it was, so its full size would be wrong.
    private var downloadTitle: String {
        switch capture.setup {
        case .downloadFailed, .lowDiskSpace: String(localized: "Retry")
        default: String(localized: "Download \(Self.megabytes(capture.speechModelBytes))", comment: "Button: download the speech model; the placeholder is its size")
        }
    }

    private var message: String {
        switch capture.setup {
        case .downloadFailed, .lowDiskSpace: capture.modelProblem?.message ?? MeetingCopy.modelFailed
        case .downloading: MeetingCopy.modelBody
        default: capture.hasSpeechModel ? MeetingCopy.modelReady : MeetingCopy.modelBody
        }
    }

    private func progress(downloaded: Int64, total: Int64) -> some View {
        let fraction = total > 0 ? min(1, Double(downloaded) / Double(total)) : 0
        return VStack(spacing: 10) {
            Capsule()
                .fill(palette.subtleFill(for: colorScheme))
                .frame(width: 240, height: 6)
                .overlay(alignment: .leading) {
                    Capsule().fill(palette.noteText(for: colorScheme)).frame(width: 240 * fraction)
                }
                .accessibilityElement()
                .accessibilityLabel("Downloading the speech model")
                .accessibilityValue("\(Int(fraction * 100)) percent")
            Text("\(Self.megabytes(downloaded)) of \(Self.megabytes(total))")
                .font(.system(size: 12))
                .monospacedDigit()
                .foregroundStyle(palette.metadataText(for: colorScheme))
            Button(MeetingCopy.modelCancel) { capture.cancelModelDownload() }
                .buttonStyle(MeetingButtonStyle(isOn: true))
        }
    }

    static func megabytes(_ bytes: Int64) -> String {
        "\(max(0, bytes) / 1_000_000) MB"
    }
}

#if DEBUG
extension MeetingTurn {
    /// A paragraph for the gallery and previews.
    static func preview(speaker: Int?) -> MeetingTurn {
        MeetingTranscriptFormatter.turns(for: [
            MeetingSegment(id: 1, noteID: UUID(), track: .others, startMs: 4_000, endMs: 9_000, text: "Bom dia.", speaker: speaker),
        ])[0]
    }
}
#endif
