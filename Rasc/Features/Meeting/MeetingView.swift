import AppKit
import RascCore
import SwiftUI

/// The meeting window: a transcript that writes itself, then stays.
/// Nothing here is a note, so there is no editor, no Refine and no Keep.
struct MeetingView: View {
    @Bindable var model: MeetingWindowModel

    @Environment(\.rascPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(spacing: 0) {
            if model.showsReturnToLive { returnToLiveBar }
            page
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .rascWindowSurface()
        .registersSettingsOpenAction()
        .onChange(of: model.session.state) { old, new in
            Task { await model.sessionChanged(from: old, to: new) }
        }
    }

    @ViewBuilder
    private var page: some View {
        switch model.page {
        case let .saved(saved):
            MeetingSavedTranscriptView(model: model, saved: saved).id(saved.noteID)
        case .unavailable:
            MeetingMessageView(text: "This transcript isn't available. It may have been discarded.") { EmptyView() }
        case .session:
            switch model.session.state {
            case .firstRunConsent:
                MeetingFirstRunView(
                    permissionStatus: model.session.permissionStatus,
                    onContinue: { model.session.confirmFirstRunConsent() },
                    onCancel: { model.session.cancelFirstRunConsent() }
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            case let .failed(message):
                MeetingMessageView(text: message, glyph: .alert) {
                    Button("Settings") { SettingsWindowPresentation.present() }.buttonStyle(MeetingButtonStyle(isOn: true))
                    Button("Try Again") { model.start() }.buttonStyle(MeetingButtonStyle(isProminent: true))
                }
            case .preparing, .recording, .finishing:
                MeetingLiveTranscriptView(session: model.session, turns: model.liveTurns)
            case .idle, .saved:
                MeetingMessageView(text: model.endedWithoutSpeech ? MeetingCopy.nothingHeard : MeetingCopy.transcriptEmptyState) {
                    Button(MeetingCopy.startCommand) { model.start() }.buttonStyle(MeetingButtonStyle(isProminent: true))
                }
            }
        }
    }

    private var returnToLiveBar: some View {
        HStack(spacing: 10) {
            MeetingVoiceLine(session: model.session, level: \.loudest, weight: 1.5)
            .frame(width: 34, height: 16)
            .accessibilityHidden(true)
            Text(MeetingCopy.returnToLive).font(.system(size: 12, weight: .medium))
            Text(MeetingHeaderFormatting.elapsed(model.session.elapsedSeconds))
                .font(.system(size: 12))
                .monospacedDigit()
                .foregroundStyle(palette.metadataText(for: colorScheme))
            Spacer(minLength: 8)
            Button("Show") { model.showSession() }.buttonStyle(MeetingButtonStyle(isOn: true))
        }
        .foregroundStyle(palette.noteText(for: colorScheme))
        .padding(.leading, MeetingLayout.horizontal)
        .padding(.trailing, 14)
        .frame(height: 36)
        .background { palette.subtleFill(for: colorScheme).ignoresSafeArea(.container, edges: .top) }
    }
}

enum MeetingLayout {
    static let horizontal: CGFloat = 28
    static let readingWidth: CGFloat = 640
    static let speakerColumn: CGFloat = 58
    /// The window keeps the page below its traffic lights; this is the air under them.
    static let top: CGFloat = 12
}

// MARK: - Live

struct MeetingLiveTranscriptView: View {
    let session: any MeetingSessionControlling
    let turns: [MeetingTurn]

    @Environment(\.rascPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(spacing: 0) {
            if let warning = MeetingCopy.activeWarning(capture: session.captureWarning, isSystemAudioDenied: session.isSystemAudioDenied) {
                MeetingWarningRow(text: warning, offersSettings: session.captureWarning == nil)
                    .padding(.horizontal, 14)
                    .padding(.top, MeetingLayout.top)
            }
            if turns.isEmpty {
                Text(MeetingCopy.transcriptEmptyState)
                    .font(.system(size: 14))
                    .foregroundStyle(palette.metadataText(for: colorScheme))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                // A page that touches the title bar would scroll its text under the traffic lights.
                MeetingTurnList(turns: turns, followsLatest: true).padding(.top, 1)
            }
            MeetingDock(session: session)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(MeetingCopy.transcriptTitle)
    }
}

/// Apart from the transcript, which would otherwise be laid out again with every change in loudness.
private struct MeetingDock: View {
    let session: any MeetingSessionControlling

    @Environment(\.rascPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: 18) {
            ViewThatFits(in: .horizontal) {
                voices(lineWidth: 54)
                voices(lineWidth: 26)
            }
            Spacer(minLength: 0)
            if let minutes = session.remainingWarningMinutes {
                Text(MeetingCopy.remainingWarning(minutes: minutes))
                    .font(.system(size: 12, weight: .semibold))
                    .fixedSize()
            }
            Text(status)
                .font(.system(size: 13, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(palette.secondaryText(for: colorScheme))
                .fixedSize()
            Button { session.stop() } label: {
                HStack(spacing: 6) {
                    RascInkGlyph(kind: .stop, ink: palette.actionPrimaryLabel(for: colorScheme), size: 10)
                    Text(MeetingCopy.stopButtonTitle)
                }
            }
            .buttonStyle(MeetingButtonStyle(isProminent: true, height: 30))
            .keyboardShortcut(.return, modifiers: [.command, .shift])
            .disabled(session.state == .finishing)
            .accessibilityLabel(MeetingCopy.stopCommand)
            .help("\(MeetingCopy.stopCommand) (⌘⇧⏎)")
        }
        .foregroundStyle(palette.noteText(for: colorScheme))
        .padding(.leading, 18)
        .padding(.trailing, 11)
        .frame(height: 52)
        .background(palette.raisedFill(for: colorScheme), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(palette.border(for: colorScheme), lineWidth: 1)
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 14)
    }

    private var status: String {
        switch session.state {
        case .preparing: MeetingCopy.preparingStatus
        case .finishing: MeetingCopy.finishingStatus
        default: MeetingHeaderFormatting.elapsed(session.elapsedSeconds)
        }
    }

    private func voices(lineWidth: CGFloat) -> some View {
        HStack(spacing: 16) {
            voice(MeetingCopy.speakerYou, level: \.you, seed: 0, width: lineWidth)
            voice(MeetingCopy.speakerOthers, level: \.others, seed: 1.9, width: lineWidth)
        }
    }

    private func voice(_ label: String, level: KeyPath<MeetingAudioLevels, Double>, seed: Double, width: CGFloat) -> some View {
        HStack(spacing: 8) {
            Text(label)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(palette.secondaryText(for: colorScheme))
                .fixedSize()
            MeetingVoiceLine(session: session, level: level, seed: seed, weight: 1.7).frame(width: width, height: 22)
        }
        .accessibilityHidden(true)
    }
}

/// Reads the loudness, which changes ten times a second, so that nothing around it has to.
private struct MeetingVoiceLine: View {
    let session: any MeetingSessionControlling
    let level: KeyPath<MeetingAudioLevels, Double>
    var seed = 0.0
    let weight: Double

    @Environment(\.rascPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        RascInkLine(
            level: session.levels[keyPath: level],
            ink: palette.noteText(for: colorScheme),
            ghost: palette.secondaryText(for: colorScheme),
            seed: seed,
            weight: weight
        )
    }
}

private struct MeetingWarningRow: View {
    let text: String
    let offersSettings: Bool

    @Environment(\.rascPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            RascInkGlyph(kind: .alert, ink: palette.noteText(for: colorScheme), size: 14).padding(.top, 1)
            VStack(alignment: .leading, spacing: 2) {
                Text(text).font(.system(size: 13, weight: .semibold))
                if offersSettings {
                    Text(MeetingCopy.systemAudioDeniedDetail)
                        .font(.system(size: 12))
                        .foregroundStyle(palette.secondaryText(for: colorScheme))
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            if offersSettings {
                Button(MeetingCopy.openSettingsButton) {
                    if let url = MeetingUIConstants.systemAudioSettingsURL { NSWorkspace.shared.open(url) }
                }
                .buttonStyle(MeetingButtonStyle(isOn: true))
                .accessibilityHint("Opens Privacy & Security, Screen & System Audio Recording")
            }
        }
        .foregroundStyle(palette.noteText(for: colorScheme))
        .padding(12)
        .background(palette.subtleFill(for: colorScheme), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityElement(children: .contain)
    }
}

// MARK: - Saved

struct MeetingSavedTranscriptView: View {
    @Bindable var model: MeetingWindowModel
    let saved: SavedMeetingTranscript
    @State var query = ""
    @State var isSearching = false
    @State private var didCopy = false
    @FocusState private var titleIsFocused: Bool
    @FocusState private var searchIsFocused: Bool

    @Environment(\.rascPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme

    private var visibleTurns: [MeetingTurn] { isSearching ? saved.matching(query) : saved.turns }

    var body: some View {
        VStack(spacing: 0) {
            header
            Rectangle().fill(palette.border(for: colorScheme).opacity(0.6)).frame(height: 1)
            if saved.segments.isEmpty, saved.olderNotes == nil {
                centered(MeetingCopy.nothingSaved)
            } else if visibleTurns.isEmpty, isSearching {
                centered("No matches.")
            } else {
                MeetingTurnList(turns: visibleTurns, olderNotes: isSearching ? nil : saved.olderNotes, query: isSearching ? query : "")
            }
        }
        .onDisappear { Task { await model.saveTitle() } }
    }

    private func centered(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 14))
            .foregroundStyle(palette.metadataText(for: colorScheme))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 5) {
                Group {
                    if saved.olderNotes == nil {
                        TextField("", text: $model.titleDraft)
                        .textFieldStyle(.plain)
                        .background(alignment: .leading) {
                            if model.titleDraft.isEmpty {
                                Text(MeetingCopy.titlePlaceholder)
                                    .foregroundStyle(palette.metadataText(for: colorScheme))
                                    .accessibilityHidden(true)
                            }
                        }
                        .focused($titleIsFocused)
                        .onSubmit { titleIsFocused = false }
                        .onExitCommand {
                            model.titleDraft = saved.title
                            titleIsFocused = false
                        }
                        .onChange(of: titleIsFocused) { _, focused in
                            if !focused { Task { await model.saveTitle() } }
                        }
                        .accessibilityLabel("Meeting name")
                    } else {
                        Text(MeetingCopy.featureName)
                    }
                }
                .font(.system(size: 21, weight: .semibold))
                .foregroundStyle(palette.noteText(for: colorScheme))

                Text(model.titleError ? "Couldn't save the name. Try again." : metadata)
                    .font(.system(size: 12.5))
                    .monospacedDigit()
                    .foregroundStyle(palette.metadataText(for: colorScheme))
            }

            HStack(spacing: 8) {
                if isSearching {
                    ThoughtSearchField(text: $query, prompt: "Find in transcript…", isFocused: $searchIsFocused)
                        .onExitCommand { endSearch() }
                    Button("Done") { endSearch() }.buttonStyle(MeetingButtonStyle())
                } else {
                    Button(didCopy ? MeetingCopy.transcriptCopied : MeetingCopy.transcriptCopy) { copy() }
                        .buttonStyle(MeetingButtonStyle(isProminent: true))
                        .help("Copy the whole transcript (⌘⇧C)")
                        .accessibilityLabel("Copy transcript")
                    Button(MeetingCopy.transcriptExport) { Task { await model.export() } }
                        .buttonStyle(MeetingButtonStyle(isOn: true))
                        .help("Save the transcript as a Markdown file")
                    Button("Find") { beginSearch() }
                        .buttonStyle(MeetingButtonStyle(isOn: true))
                        .help("Find in transcript (⌘F)")
                    Spacer(minLength: 0)
                }
            }
            .frame(height: 32)
            // The shortcuts outlive the buttons, which make room for the search field.
            .background {
                Group {
                    Button("") { copy() }.keyboardShortcut("c", modifiers: [.command, .shift])
                    Button("") { beginSearch() }.keyboardShortcut("f", modifiers: .command)
                }
                .buttonStyle(.plain)
                .opacity(0)
                .accessibilityHidden(true)
            }
            .disabled(saved.segments.isEmpty)
        }
        .frame(maxWidth: MeetingLayout.readingWidth, alignment: .leading)
        .padding(.horizontal, MeetingLayout.horizontal)
        .padding(.top, model.showsReturnToLive ? 18 : MeetingLayout.top)
        .padding(.bottom, 14)
        .frame(maxWidth: .infinity)
    }

    private var metadata: String {
        let day = saved.startedAt.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
        let time = saved.startedAt.formatted(date: .omitted, time: .shortened)
        return "\(day) · \(time) · \(MeetingHeaderFormatting.duration(saved.durationSeconds))"
    }

    private func beginSearch() {
        isSearching = true
        // The field has to exist before it can take the keyboard.
        DispatchQueue.main.async { searchIsFocused = true }
    }

    private func endSearch() {
        isSearching = false
        query = ""
    }

    private func copy() {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(MeetingTranscriptFormatter.plainText(for: saved.segments), forType: .string)
        didCopy = true
        RascAccessibility.announce("Transcript copied")
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.6))
            didCopy = false
        }
    }
}

// MARK: - Shared pieces

/// Keeps a live transcript at its newest line until the reader scrolls away.
struct MeetingTranscriptScrollTracker: Equatable, Sendable {
    struct Position: Equatable, Sendable {
        var offset: CGFloat
        var contentHeight: CGFloat
        var viewHeight: CGFloat

        var distanceFromBottom: CGFloat { max(0, contentHeight - offset - viewHeight) }
    }

    var isFollowingBottom = true
    var bottomThreshold: CGFloat = 24

    /// Text that grows, a warning that appears and a window that is resized all move the bottom away;
    /// only the reader moves the page while its size stays the same. Returns whether to go back to the bottom.
    mutating func moved(from old: Position, to new: Position) -> Bool {
        // Text only ever pushes the page down, so going up while text arrives is the reader too.
        if new.offset < old.offset - 1, new.contentHeight >= old.contentHeight, new.viewHeight == old.viewHeight {
            isFollowingBottom = new.distanceFromBottom <= bottomThreshold
            return false
        }
        guard abs(old.contentHeight - new.contentHeight) < 0.5, abs(old.viewHeight - new.viewHeight) < 0.5 else {
            return isFollowingBottom && new.distanceFromBottom > 1
        }
        if new.distanceFromBottom <= bottomThreshold {
            isFollowingBottom = true
        } else if new.offset < old.offset {
            isFollowingBottom = false
        }
        return false
    }

    mutating func jumpToLatest() { isFollowingBottom = true }
}

/// The transcript set like an interview: who and when in the margin, words in the column.
struct MeetingTurnList: View {
    let turns: [MeetingTurn]
    var followsLatest = false
    var olderNotes: String?
    var query = ""

    @State private var tracker = MeetingTranscriptScrollTracker()
    @Environment(\.rascPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let bottomID = "bottom"

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 18) {
                    if let olderNotes {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(MeetingCopy.olderNotes)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(palette.secondaryText(for: colorScheme))
                            Text(olderNotes)
                                .font(.system(size: 14))
                                .lineSpacing(4)
                                .textSelection(.enabled)
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(palette.subtleFill(for: colorScheme), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    ForEach(turns) { MeetingTurnRow(turn: $0, query: query) }
                    // The air under the last line is part of the bottom, so following it shows all of it.
                    Color.clear.frame(height: 17).id(Self.bottomID)
                }
                .foregroundStyle(palette.noteText(for: colorScheme))
                .frame(maxWidth: MeetingLayout.readingWidth, alignment: .leading)
                .padding(.horizontal, MeetingLayout.horizontal)
                .padding(.top, followsLatest ? 14 : 22)
                .frame(maxWidth: .infinity)
            }
            .defaultScrollAnchor(followsLatest ? .bottom : .top, for: .initialOffset)
            .onScrollGeometryChange(for: MeetingTranscriptScrollTracker.Position.self) { geometry in
                MeetingTranscriptScrollTracker.Position(
                    offset: geometry.contentOffset.y,
                    contentHeight: geometry.contentSize.height + geometry.contentInsets.bottom,
                    // The container leaves out what lies under the title bar.
                    viewHeight: geometry.containerSize.height + geometry.contentInsets.top + geometry.contentInsets.bottom
                )
            } action: { old, new in
                if tracker.moved(from: old, to: new), followsLatest { scrollToLatest(proxy) }
            }
            .overlay(alignment: .bottom) {
                if followsLatest, !tracker.isFollowingBottom {
                    Button(MeetingCopy.transcriptJumpToLatest) {
                        tracker.jumpToLatest()
                        scrollToLatest(proxy)
                    }
                    .buttonStyle(MeetingButtonStyle(isRaised: true))
                    .padding(.bottom, 10)
                    .accessibilityHint("Scrolls to the newest words")
                }
            }
        }
    }

    private func scrollToLatest(_ proxy: ScrollViewProxy) {
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
            proxy.scrollTo(Self.bottomID, anchor: .bottom)
        }
    }
}

private struct MeetingTurnRow: View {
    let turn: MeetingTurn
    let query: String

    @Environment(\.rascPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast

    private var time: String { MeetingHeaderFormatting.transcriptTimestamp(milliseconds: Int(turn.startMs)) }

    /// Words still being said can change, so they are lighter until the sentence ends.
    private var words: Text {
        let said = Text(RascSearchMatch.highlighted(
            turn.text,
            query: query,
            mark: palette.searchMark(for: colorScheme, increasedContrast: contrast == .increased),
            tokenStartOnly: true
        ))
        guard !turn.saying.isEmpty else { return said }
        let saying = Text(turn.saying).foregroundStyle(palette.secondaryText(for: colorScheme))
        return turn.text.isEmpty ? saying : Text("\(said) \(saying)")
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text(turn.track.displayName)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(turn.track == .you ? palette.noteText(for: colorScheme) : palette.secondaryText(for: colorScheme))
                Text(time)
                    .font(.system(size: 11))
                    .monospacedDigit()
                    .foregroundStyle(palette.metadataText(for: colorScheme))
            }
            .frame(width: MeetingLayout.speakerColumn, alignment: .leading)
            words
            .font(.system(size: 14.5))
            .lineSpacing(4.5)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(turn.track.displayName), \(time). \(turn.text) \(turn.saying)")
    }
}

private struct MeetingMessageView<Actions: View>: View {
    let text: String
    var glyph: RascInkGlyph.Kind?
    @ViewBuilder let actions: Actions

    @Environment(\.rascPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(spacing: 18) {
            if let glyph {
                RascInkGlyph(kind: glyph, ink: palette.noteText(for: colorScheme), size: 22)
            } else {
                RascDrawnVignette(kind: .voiceWaves)
            }
            Text(text)
                .font(.system(size: 14.5))
                .foregroundStyle(palette.secondaryText(for: colorScheme))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 340)
            HStack(spacing: 8) { actions }
        }
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct MeetingButtonStyle: ButtonStyle {
    var isOn = false
    var isProminent = false
    var isRaised = false
    var height: CGFloat = 28

    @Environment(\.rascPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12.5, weight: .medium))
            .foregroundStyle(isProminent ? palette.actionPrimaryLabel(for: colorScheme) : palette.noteText(for: colorScheme))
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 13)
            .frame(height: height)
            .background(fill(isPressed: configuration.isPressed), in: Capsule(style: .continuous))
            .overlay {
                if isRaised { Capsule(style: .continuous).strokeBorder(palette.border(for: colorScheme), lineWidth: 1) }
            }
            .contentShape(Capsule())
            .opacity(isEnabled ? 1 : 0.5)
            .onHover { isHovered = $0 }
    }

    private func fill(isPressed: Bool) -> Color {
        if isProminent { return palette.actionPrimaryFill(for: colorScheme).opacity(isHovered || isPressed ? 0.86 : 1) }
        if isRaised { return palette.raisedFill(for: colorScheme) }
        if isPressed || (isHovered && isOn) { return palette.border(for: colorScheme) }
        return isOn || isHovered ? palette.subtleFill(for: colorScheme) : .clear
    }
}
