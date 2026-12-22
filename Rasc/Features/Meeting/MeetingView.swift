import AppKit
import RascCore
import SwiftUI

/// The meeting window: a transcript that writes itself, then stays, with a margin for the person's own notes.
/// The transcript is never edited, so there is no Refine.
struct MeetingView: View {
    @Bindable var model: MeetingWindowModel

    @Environment(\.rascPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        GeometryReader { proxy in
            VStack(spacing: 0) {
                if model.showsReturnToLive { returnToLiveBar }
                page(MeetingWidth(proxy.size.width))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .rascWindowSurface()
        .registersSettingsOpenAction()
        .onChange(of: model.session.state) { old, new in
            Task { await model.sessionChanged(from: old, to: new) }
        }
    }

    @ViewBuilder
    private func page(_ width: MeetingWidth) -> some View {
        switch model.page {
        case let .saved(saved):
            MeetingSavedTranscriptView(model: model, saved: saved, width: width).id(saved.noteID)
        case .unavailable:
            MeetingMessageView(text: "This transcript isn't available. It may have been discarded.") { EmptyView() }
        case .needsModel:
            if let voice = model.voice {
                MeetingModelView(capture: voice, onStart: { model.startAfterDownload() })
            }
        case .discarded:
            MeetingMessageView(text: MeetingCopy.discarded) {
                Button(MeetingCopy.undo) { Task { await model.undoDiscard() } }
                    .buttonStyle(MeetingButtonStyle(isOn: true))
                    .keyboardShortcut("z", modifiers: .command)
                Button(MeetingCopy.startCommand) { model.start() }.buttonStyle(MeetingButtonStyle(isProminent: true))
            }
        case .session:
            sessionPage(width)
        }
    }

    @ViewBuilder
    private func sessionPage(_ width: MeetingWidth) -> some View {
        if model.showsUnsaved {
            MeetingUnsavedView(model: model)
        } else {
            statePage(width)
        }
    }

    @ViewBuilder
    private func statePage(_ width: MeetingWidth) -> some View {
        switch model.session.state {
        case .firstRunConsent:
            ScrollView {
                MeetingFirstRunView(
                    permissionStatus: model.session.permissionStatus,
                    onContinue: { model.session.confirmFirstRunConsent() },
                    onCancel: { model.session.cancelFirstRunConsent() }
                )
                .frame(maxWidth: .infinity)
                .padding(.top, MeetingLayout.top)
            }
            .scrollBounceBehavior(.basedOnSize)
        case let .failed(message):
            MeetingMessageView(text: message, glyph: .alert) {
                if model.session.permissionStatus.microphone == .denied {
                    Button(MeetingCopy.openMicrophoneSettings) {
                        if let url = MeetingUIConstants.microphoneSettingsURL { NSWorkspace.shared.open(url) }
                    }
                    .buttonStyle(MeetingButtonStyle(isOn: true))
                    .accessibilityHint("Opens Privacy & Security, Microphone")
                } else {
                    Button("Settings") { SettingsWindowPresentation.present() }.buttonStyle(MeetingButtonStyle(isOn: true))
                }
                Button("Try Again") { model.start() }.buttonStyle(MeetingButtonStyle(isProminent: true))
            }
        case .preparing, .recording, .finishing:
            MeetingLiveTranscriptView(model: model, width: width)
        case .idle, .saved:
            MeetingMessageView(text: idleMessage) {
                if model.didDiscardLive, model.session.lastDiscardReceipt != nil {
                    Button(MeetingCopy.undo) { Task { await model.undoLiveDiscard() } }
                        .buttonStyle(MeetingButtonStyle(isOn: true))
                        .keyboardShortcut("z", modifiers: .command)
                }
                Button(MeetingCopy.startCommand) { model.start() }.buttonStyle(MeetingButtonStyle(isProminent: true))
            }
        }
    }

    private var idleMessage: String {
        if model.didDiscardLive { return MeetingCopy.discarded }
        return model.endedWithoutSpeech ? MeetingCopy.nothingHeard : MeetingCopy.transcriptEmptyState
    }

    private var returnToLiveBar: some View {
        HStack(spacing: 10) {
            MeetingVoiceLine(session: model.session, level: \.loudest, weight: 1.5)
            .frame(width: 34, height: 16)
            .accessibilityHidden(true)
            Text(model.session.isPaused ? "Meeting paused" : MeetingCopy.returnToLive)
                .font(.system(size: 12, weight: .medium))
                .lineLimit(1)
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
    static let speakerColumn: CGFloat = 74
    static let marginWidth: CGFloat = 256
    /// The window keeps the page below its traffic lights; this is the air under them.
    static let top: CGFloat = 12
}

/// How much room the window has: beside the transcript, over it, or barely enough.
struct MeetingWidth: Equatable {
    let points: CGFloat

    init(_ points: CGFloat) { self.points = points }

    var fitsMargin: Bool { points >= 700 }
    var isCompact: Bool { points < 540 }
    var horizontalPadding: CGFloat { isCompact ? 18 : MeetingLayout.horizontal }
}

// MARK: - Live

struct MeetingLiveTranscriptView: View {
    @Bindable var model: MeetingWindowModel
    let width: MeetingWidth

    @Environment(\.rascPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme

    private var session: any MeetingSessionControlling { model.session }

    var body: some View {
        VStack(spacing: 0) {
            if let warning = MeetingCopy.activeWarning(capture: session.captureWarning, isSystemAudioDenied: session.isSystemAudioDenied) {
                MeetingWarningRow(text: warning, offersSettings: session.captureWarning == nil)
                    .padding(.horizontal, 14)
                    .padding(.top, MeetingLayout.top)
            }
            MeetingSplit(model: model, width: width) {
                transcript
            } margin: {
                MeetingMarginView(text: Binding(get: { session.ownNotes }, set: { session.setOwnNotes($0) }))
            }
            MeetingDock(model: model, width: width)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(MeetingCopy.transcriptTitle)
    }

    @ViewBuilder
    private var transcript: some View {
        let turns = model.liveTurns
        if turns.isEmpty {
            Text(MeetingCopy.transcriptEmptyState)
                .font(.system(size: 14))
                .foregroundStyle(palette.metadataText(for: colorScheme))
                .multilineTextAlignment(.center)
                .padding(.horizontal, width.horizontalPadding)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            // A page that touches the title bar would scroll its text under the traffic lights.
            MeetingTurnList(
                turns: turns, width: width, speakers: session.speakers, followsLatest: true,
                onRename: { turn, name, scope in Task { await model.rename(turn, to: name, scope: scope) } }
            )
            .padding(.top, 1)
        }
    }
}

/// Apart from the transcript, which would otherwise be laid out again with every change in loudness.
private struct MeetingDock: View {
    let model: MeetingWindowModel
    let width: MeetingWidth

    @Environment(\.rascPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme

    private var session: any MeetingSessionControlling { model.session }
    private var isPaused: Bool { session.isPaused }

    var body: some View {
        Group {
            if model.isConfirmingDiscard { discardQuestion } else { controls }
        }
        .foregroundStyle(palette.noteText(for: colorScheme))
        .padding(.leading, width.isCompact ? 14 : 18)
        .padding(.trailing, 11)
        .frame(height: 52)
        .background(palette.raisedFill(for: colorScheme), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(
                    palette.border(for: colorScheme),
                    style: StrokeStyle(lineWidth: 1, dash: isPaused ? [5, 4] : [])
                )
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 14)
        .padding(.top, 4)
    }

    private var controls: some View {
        HStack(spacing: width.isCompact ? 8 : 12) {
            if isPaused {
                HStack(spacing: 7) {
                    RascInkGlyph(kind: .pause, ink: palette.noteText(for: colorScheme), size: 13)
                    Text(MeetingCopy.paused).font(.system(size: 13.5, weight: .semibold)).fixedSize()
                }
                .accessibilityElement(children: .combine)
            }
            ViewThatFits(in: .horizontal) {
                voices(lineWidth: 54)
                voices(lineWidth: 26)
                stackedVoices
                Color.clear.frame(width: 0, height: 0)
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
                .padding(.trailing, 2)
            HStack(spacing: 4) {
                if width.fitsMargin { notesToggle }
                moreMenu
                pauseButton
                stopButton
            }
        }
    }

    private var notesToggle: some View {
        Button { model.toggleNotes(isWide: true) } label: {
            RascInkGlyph(kind: .margin, ink: palette.noteText(for: colorScheme), size: 14)
        }
        .buttonStyle(MeetingButtonStyle(isOn: !model.isMarginCollapsed, height: 30))
        .keyboardShortcut("n", modifiers: [.command, .option])
        .help("\(model.isMarginCollapsed ? MeetingCopy.showMargin : MeetingCopy.hideMargin) (⌥⌘N)")
        .accessibilityLabel(model.isMarginCollapsed ? MeetingCopy.showMargin : MeetingCopy.hideMargin)
    }

    private var moreMenu: some View {
        MeetingMoreMenu {
            Button(MeetingCopy.copyCallNote) { copyCallNote() }
            Divider()
            Button(MeetingCopy.discardCommand + "…", role: .destructive) { model.isConfirmingDiscard = true }
        }
    }

    private var pauseButton: some View {
        Button { if isPaused { session.resume() } else { session.pause() } } label: {
            HStack(spacing: 6) {
                if isPaused {
                    Text(MeetingCopy.resumeButtonTitle)
                } else {
                    RascInkGlyph(kind: .pause, ink: palette.noteText(for: colorScheme), size: 11)
                    if !width.isCompact { Text(MeetingCopy.pauseButtonTitle) }
                }
            }
        }
        .buttonStyle(MeetingButtonStyle(isOn: !isPaused, isProminent: isPaused, height: 30))
        .disabled(session.state != .recording)
        .accessibilityLabel(isPaused ? MeetingCopy.resumeCommand : MeetingCopy.pauseCommand)
        .help(isPaused ? MeetingCopy.resumeCommand : MeetingCopy.pauseCommand)
    }

    private var stopButton: some View {
        Button { session.stop() } label: {
            HStack(spacing: 6) {
                RascInkGlyph(
                    kind: .stop,
                    ink: isPaused ? palette.noteText(for: colorScheme) : palette.actionPrimaryLabel(for: colorScheme),
                    size: 10
                )
                Text(MeetingCopy.stopButtonTitle)
            }
        }
        .buttonStyle(MeetingButtonStyle(isOn: isPaused, isProminent: !isPaused, height: 30))
        .keyboardShortcut(.return, modifiers: [.command, .shift])
        .disabled(session.state == .finishing)
        .accessibilityLabel(MeetingCopy.stopCommand)
        .help("\(MeetingCopy.stopCommand) (⌘⇧⏎)")
    }

    private var discardQuestion: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(MeetingCopy.discardQuestion).font(.system(size: 13, weight: .semibold))
                if !width.isCompact {
                    Text(MeetingCopy.discardDetail)
                        .font(.system(size: 11.5))
                        .foregroundStyle(palette.secondaryText(for: colorScheme))
                }
            }
            .lineLimit(1)
            Spacer(minLength: 0)
            Button(MeetingCopy.discardKeep) { model.isConfirmingDiscard = false }
                .buttonStyle(MeetingButtonStyle(isOn: true, height: 30))
                .keyboardShortcut(.cancelAction)
            Button(MeetingCopy.discardConfirm) { model.discardLive() }
                .buttonStyle(MeetingButtonStyle(isProminent: true, height: 30))
        }
    }

    private var status: String {
        switch session.state {
        case .preparing: MeetingCopy.preparingStatus
        case .finishing: MeetingCopy.finishingStatus
        default: MeetingHeaderFormatting.elapsed(session.elapsedSeconds)
        }
    }

    private func voices(lineWidth: CGFloat) -> some View {
        HStack(spacing: 14) {
            voice(MeetingCopy.speakerYou, level: \.you, seed: 0, width: lineWidth)
            voice(MeetingCopy.speakerOthers, level: \.others, seed: 1.9, width: lineWidth)
        }
    }

    private var stackedVoices: some View {
        VStack(spacing: 0) {
            MeetingVoiceLine(session: session, level: \.you, weight: 1.5).frame(width: 34, height: 12)
            MeetingVoiceLine(session: session, level: \.others, seed: 1.9, weight: 1.5).frame(width: 34, height: 12)
        }
        .accessibilityHidden(true)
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

    private func copyCallNote() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(MeetingCopy.callNote, forType: .string)
        RascAccessibility.announce(MeetingCopy.transcriptCopied)
    }
}

/// The few things that do not earn a button.
struct MeetingMoreMenu<Content: View>: View {
    @ViewBuilder let content: Content

    @Environment(\.rascPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered = false

    var body: some View {
        Menu { content } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(palette.noteText(for: colorScheme))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .frame(width: 30, height: 30)
        .background(isHovered ? palette.subtleFill(for: colorScheme) : .clear, in: Circle())
        .onHover { isHovered = $0 }
        .accessibilityLabel("More meeting actions")
        .help("More")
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
            level: session.isPaused ? 0 : session.levels[keyPath: level],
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
    let width: MeetingWidth
    @State private var didCopy = false
    @FocusState private var titleIsFocused: Bool
    @FocusState private var searchIsFocused: Bool

    @Environment(\.rascPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme

    private var visibleTurns: [MeetingTurn] { model.isFinding ? saved.matching(model.findQuery) : saved.turns }

    var body: some View {
        VStack(spacing: 0) {
            header
            Rectangle().fill(palette.border(for: colorScheme).opacity(0.6)).frame(height: 1)
            MeetingSplit(model: model, width: width) {
                transcript
            } margin: {
                MeetingMarginView(
                    text: Binding(get: { model.notesDraft }, set: { model.editNotes($0) }),
                    error: model.notesError ? "Couldn't save your notes. Keep this window open and try again." : nil
                )
            }
        }
        .onDisappear { Task { await model.flush() } }
    }

    @ViewBuilder
    private var transcript: some View {
        if saved.segments.isEmpty, saved.olderNotes == nil {
            centered(speechWasNotRead ? MeetingCopy.speechNotRead : MeetingCopy.nothingSaved)
        } else if visibleTurns.isEmpty, model.isFinding {
            centered("No matches.")
        } else {
            VStack(spacing: 0) {
                if speechWasNotRead {
                    Text(MeetingCopy.speechNotRead)
                        .font(.system(size: 12))
                        .foregroundStyle(palette.secondaryText(for: colorScheme))
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, width.horizontalPadding)
                        .padding(.top, 8)
                }
                MeetingTurnList(
                    turns: visibleTurns, width: width, speakers: saved.speakers,
                    olderNotes: model.isFinding ? nil : saved.olderNotes,
                    query: model.isFinding ? model.findQuery : "",
                    offersSingleLines: true,
                    onRename: { turn, name, scope in Task { await model.rename(turn, to: name, scope: scope) } }
                )
            }
        }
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
                                Text(saved.defaultTitle)
                                    .foregroundStyle(palette.secondaryText(for: colorScheme))
                                    .lineLimit(1)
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
                        .accessibilityHint(MeetingCopy.titlePlaceholder)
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
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }

            actions.frame(height: 32)
            // The shortcuts outlive the buttons, which make room for the search field.
            .background {
                Group {
                    Button("") { copy() }.keyboardShortcut("c", modifiers: [.command, .shift])
                    Button("") { beginSearch() }.keyboardShortcut("f", modifiers: .command)
                    Button("") { Task { await model.toggleKeep() } }.keyboardShortcut("k", modifiers: [.command, .shift])
                    if !width.fitsMargin {
                        Button("") { model.toggleNotes(isWide: false) }.keyboardShortcut("n", modifiers: [.command, .option])
                    }
                }
                .buttonStyle(.plain)
                .opacity(0)
                .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, width.horizontalPadding)
        .padding(.top, model.showsReturnToLive ? 18 : MeetingLayout.top)
        .padding(.bottom, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var actions: some View {
        HStack(spacing: width.isCompact ? 4 : 8) {
            if model.isFinding {
                ThoughtSearchField(text: $model.findQuery, prompt: "Find in transcript…", isFocused: $searchIsFocused)
                    .onExitCommand { endSearch() }
                Button("Done") { endSearch() }.buttonStyle(MeetingButtonStyle())
            } else {
                Button(didCopy ? MeetingCopy.transcriptCopied : MeetingCopy.transcriptCopy) { copy() }
                    .buttonStyle(MeetingButtonStyle(isProminent: true))
                    .help("Copy the whole transcript (⌘⇧C)")
                    .accessibilityLabel("Copy transcript")
                if !width.isCompact {
                    Button(MeetingCopy.transcriptExport) { Task { await model.export() } }
                        .buttonStyle(MeetingButtonStyle(isOn: true))
                        .help("Save the transcript as a Markdown file")
                }
                Button("Find") { beginSearch() }
                    .buttonStyle(MeetingButtonStyle(isOn: true))
                    .help("Find in transcript (⌘F)")
                keepButton
                Spacer(minLength: 0)
                if width.fitsMargin {
                    Button { model.toggleNotes(isWide: true) } label: {
                        RascInkGlyph(kind: .margin, ink: palette.noteText(for: colorScheme), size: 14)
                    }
                    .buttonStyle(MeetingButtonStyle(isOn: !model.isMarginCollapsed, height: 30))
                    .keyboardShortcut("n", modifiers: [.command, .option])
                    .help("\(model.isMarginCollapsed ? MeetingCopy.showMargin : MeetingCopy.hideMargin) (⌥⌘N)")
                    .accessibilityLabel(model.isMarginCollapsed ? MeetingCopy.showMargin : MeetingCopy.hideMargin)
                }
                MeetingMoreMenu {
                    if width.isCompact {
                        Button(MeetingCopy.transcriptExport) { Task { await model.export() } }
                        Divider()
                    }
                    Button(MeetingCopy.discardCommand, role: .destructive) { discard() }
                }
            }
        }
    }

    private var speechWasNotRead: Bool {
        model.session.activeNoteID == saved.noteID && model.session.endedWithFailedTranscription
    }

    private var keepButton: some View {
        Button { Task { await model.toggleKeep() } } label: {
            HStack(spacing: 5) {
                if saved.isKept {
                    Circle().fill(palette.keepAccent(for: colorScheme)).frame(width: 5, height: 5)
                }
                Text(saved.isKept ? "Kept" : "Keep")
            }
        }
        .buttonStyle(MeetingButtonStyle(isKeep: true, isOn: saved.isKept))
        .help(saved.isKept ? "Unkeep (⌘⇧K)" : "Keep (⌘⇧K)")
        .accessibilityLabel(saved.isKept ? "Kept. Unkeep" : "Keep")
    }

    private var metadata: String {
        var parts = [saved.dateLine]
        if !saved.title.isEmpty, let app = saved.callApp { parts.append(app) }
        if model.session.activeNoteID == saved.noteID {
            switch model.session.endReason {
            case .sleep: parts.append(MeetingCopy.endedBySleep)
            case .timeLimit: parts.append(MeetingCopy.endedByLimit)
            case .callEnded: parts.append(MeetingCopy.endedByCall)
            case .stopped, nil: break
            }
        }
        return parts.joined(separator: " · ")
    }

    private func beginSearch() {
        model.isFinding = true
        model.showsNotesTab = false
        // The field has to exist before it can take the keyboard.
        DispatchQueue.main.async { searchIsFocused = true }
    }

    private func endSearch() {
        model.isFinding = false
        model.findQuery = ""
    }

    private func copy() {
        guard let text = model.copyText() else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        didCopy = true
        RascAccessibility.announce("Transcript copied")
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.6))
            didCopy = false
        }
    }

    private func discard() {
        Task {
            await model.discardSaved()
            if case .discarded = model.page { RascAccessibility.announce("\(MeetingCopy.discarded) Undo is available.") }
        }
    }
}

/// Lines the database refused, still on screen until it takes them or they are copied out.
struct MeetingUnsavedView: View {
    let model: MeetingWindowModel

    @State private var didCopy = false
    @Environment(\.rascPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top, spacing: 10) {
                    RascInkGlyph(kind: .alert, ink: palette.noteText(for: colorScheme), size: 14).padding(.top, 1)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(MeetingCopy.notSavedTitle).font(.system(size: 13, weight: .semibold))
                        Text(model.retryFailed ? MeetingCopy.retrySaveFailed : MeetingCopy.notSavingWarning)
                            .font(.system(size: 12))
                            .foregroundStyle(palette.secondaryText(for: colorScheme))
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
                // One question at a time: asking about Discard takes the place of the other buttons.
                if !model.isConfirmingDiscard {
                    HStack(spacing: 8) {
                        Button(MeetingCopy.retrySave) { Task { await model.retrySaving() } }
                            .buttonStyle(MeetingButtonStyle(isProminent: true))
                        Button(didCopy ? MeetingCopy.transcriptCopied : MeetingCopy.transcriptCopy) {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(model.unsavedCopyText(), forType: .string)
                            didCopy = true
                            RascAccessibility.announce("Transcript copied")
                        }
                        .buttonStyle(MeetingButtonStyle(isOn: true))
                        Spacer(minLength: 0)
                        Button(MeetingCopy.discardConfirm + "…") { model.isConfirmingDiscard = true }
                            .buttonStyle(MeetingButtonStyle())
                    }
                    .padding(.leading, 24)
                } else {
                    HStack(spacing: 8) {
                        Text(MeetingCopy.discardQuestion + " " + MeetingCopy.discardUnsavedDetail)
                            .font(.system(size: 12))
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        Button(MeetingCopy.discardKeep) { model.isConfirmingDiscard = false }
                            .buttonStyle(MeetingButtonStyle(isOn: true))
                        Button(MeetingCopy.discardConfirm) { model.discardLive() }
                            .buttonStyle(MeetingButtonStyle(isProminent: true))
                    }
                    .padding(.leading, 24)
                }
            }
            .foregroundStyle(palette.noteText(for: colorScheme))
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(palette.subtleFill(for: colorScheme), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .padding(.horizontal, 14)
            .padding(.top, MeetingLayout.top)
            MeetingTurnList(
                emptyText: MeetingCopy.noWords,
                turns: MeetingTranscriptFormatter.turns(for: model.session.transcriptLines),
                width: MeetingWidth(MeetingWindowController.defaultSize.width), speakers: model.session.speakers
            )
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
    /// What a finished transcript with no words says.
    var emptyText = ""
    let turns: [MeetingTurn]
    var width = MeetingWidth(MeetingWindowController.defaultSize.width)
    var speakers = MeetingSpeakers()
    var followsLatest = false
    var olderNotes: String?
    var query = ""
    /// Whether one paragraph can be given to someone on its own.
    var offersSingleLines = false
    var onRename: ((MeetingTurn, String, MeetingSpeakerScope) -> Void)?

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
                    if turns.isEmpty, olderNotes == nil, !emptyText.isEmpty {
                        Text(emptyText)
                            .font(.system(size: 14))
                            .foregroundStyle(palette.metadataText(for: colorScheme))
                    }
                    ForEach(turns) { turn in
                        MeetingTurnRow(
                            turn: turn, speakers: speakers, query: query,
                            offersSingleLines: offersSingleLines, onRename: onRename
                        )
                    }
                    // The air under the last line is part of the bottom, so following it shows all of it.
                    Color.clear.frame(height: 17).id(Self.bottomID)
                }
                .foregroundStyle(palette.noteText(for: colorScheme))
                .frame(maxWidth: MeetingLayout.readingWidth, alignment: .leading)
                .padding(.horizontal, width.horizontalPadding)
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
    let speakers: MeetingSpeakers
    let query: String
    let offersSingleLines: Bool
    let onRename: ((MeetingTurn, String, MeetingSpeakerScope) -> Void)?

    @State private var isNaming = false
    @State private var isHovered = false
    @Environment(\.rascPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast

    private var time: String { MeetingHeaderFormatting.transcriptTimestamp(milliseconds: Int(turn.startMs)) }
    private var name: String { speakers.name(of: turn.track, speaker: turn.speaker) }
    private var canRename: Bool { turn.track == .others && onRename != nil }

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
                speaker
                HStack(spacing: 4) {
                    Text(time)
                        .font(.system(size: 11))
                        .monospacedDigit()
                        .foregroundStyle(palette.metadataText(for: colorScheme))
                    // Beside the time, so names of any length start on the same edge.
                    if let number = turn.speaker, number > 0, speakers.names[number] != nil {
                        RascInkSpeakerMark(number: number, ink: palette.secondaryText(for: colorScheme))
                    }
                }
                .accessibilityHidden(true)
            }
            .frame(width: MeetingLayout.speakerColumn, alignment: .leading)
            words
            .font(.system(size: 14.5))
            .lineSpacing(4.5)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityLabel("\(name), \(time). \(turn.text) \(turn.saying)")
        }
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private var speaker: some View {
        let label = Text(name)
            .font(.system(size: 12.5, weight: .semibold))
            .lineLimit(2)
            .multilineTextAlignment(.leading)
            .underline(isHovered || isNaming, color: palette.border(for: colorScheme))
            .foregroundStyle(turn.track == .you ? palette.noteText(for: colorScheme) : palette.secondaryText(for: colorScheme))
        if canRename {
            Button { isNaming = true } label: { label.contentShape(Rectangle()) }
                .buttonStyle(.plain)
                .onHover { isHovered = $0 }
                .help("Name this voice")
                .accessibilityLabel("\(name). Name this voice")
                .popover(isPresented: $isNaming, arrowEdge: .bottom) {
                    MeetingSpeakerEditor(
                        turn: turn, speakers: speakers, offersSingleLines: offersSingleLines,
                        onSave: { name, scope in
                            isNaming = false
                            onRename?(turn, name, scope)
                        },
                        onCancel: { isNaming = false }
                    )
                }
        } else {
            label.accessibilityHidden(true)
        }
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
    var isKeep = false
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
            .foregroundStyle(label)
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

    /// Copper is for Keep and Kept alone.
    private var label: Color {
        if isKeep { return palette.keepAccent(for: colorScheme) }
        return isProminent ? palette.actionPrimaryLabel(for: colorScheme) : palette.noteText(for: colorScheme)
    }

    private func fill(isPressed: Bool) -> Color {
        if isKeep { return isOn || isHovered || isPressed ? palette.keepFill(for: colorScheme) : palette.subtleFill(for: colorScheme) }
        if isProminent { return palette.actionPrimaryFill(for: colorScheme).opacity(isHovered || isPressed ? 0.86 : 1) }
        if isRaised { return palette.raisedFill(for: colorScheme) }
        if isPressed || (isHovered && isOn) { return palette.border(for: colorScheme) }
        return isOn || isHovered ? palette.subtleFill(for: colorScheme) : .clear
    }
}
