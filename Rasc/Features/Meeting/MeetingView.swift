import AppKit
import RascCore
import SwiftUI

/// The meeting window: a transcript that writes itself, then stays, with a margin for the person's own notes.
/// The transcript is a record: words can be spelled right and lines removed, but not written, so there is no Refine.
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
            MeetingMessageView(text: String(localized: "This transcript isn't available. It may have been discarded.")) { EmptyView() }
        case .needsModel:
            if let voice = model.voice {
                MeetingModelView(
                    capture: voice,
                    title: model.needsModelForFile ? FileTranscriptionCopy.modelTitle : MeetingCopy.modelTitle,
                    startTitle: model.needsModelForFile ? FileTranscriptionCopy.startAfterDownload : MeetingCopy.startCommand,
                    onStart: { model.startAfterDownload() }
                )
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
        case .file:
            if let files = model.files { FileTranscriptionView(model: model, files: files) }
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
                    Button("Settings") { SettingsNavigation.revealVoiceCapture() }.buttonStyle(MeetingButtonStyle(isOn: true))
                }
                Button("Try Again") { model.start() }.buttonStyle(MeetingButtonStyle(isProminent: true))
            }
        case .preparing, .recording, .finishing:
            MeetingLiveTranscriptView(model: model, width: width)
        case .idle, .saved:
            MeetingMessageView(text: idleMessage) {
                if model.endedWithoutSpeech, let unheard = model.session.unheardSource {
                    Button(MeetingCopy.openMicrophoneSettings) {
                        let url = unheard == .you ? MeetingUIConstants.microphoneSettingsURL : MeetingUIConstants.systemAudioSettingsURL
                        if let url { NSWorkspace.shared.open(url) }
                    }
                    .buttonStyle(MeetingButtonStyle(isOn: true))
                }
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
        guard model.endedWithoutSpeech else { return MeetingCopy.transcriptEmptyState }
        return switch model.session.unheardSource {
        case .others: MeetingCopy.othersNotHeard
        case .you: MeetingCopy.microphoneNotHeard
        case nil: MeetingCopy.nothingHeard
        }
    }

    private var returnToLiveBar: some View {
        HStack(spacing: 10) {
            MeetingVoiceLine(session: model.session, level: \.loudest, weight: 1.5)
            .frame(width: 34, height: 16)
            .accessibilityHidden(true)
            Text(model.session.isPaused ? String(localized: "Meeting paused") : MeetingCopy.returnToLive)
                .font(.system(size: 12, weight: .medium))
                .lineLimit(1)
            Text(MeetingHeaderFormatting.elapsed(model.session.elapsedSeconds))
                .font(.system(size: 12))
                .monospacedDigit()
                .foregroundStyle(palette.metadataText(for: colorScheme))
            Spacer(minLength: 8)
            Button(String(localized: "Show", comment: "Button, verb: show the running meeting")) { model.showSession() }.buttonStyle(MeetingButtonStyle(isOn: true))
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
    static let columnGap: CGFloat = 14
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
                MeetingMarginView(
                    notes: session.writtenNotes, onEdit: { session.setOwnNotes($0) }, onShow: { model.show(atMs: $0) }
                )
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
            Text(model.session.isLoadingModel ? MeetingCopy.transcriptLoading : MeetingCopy.transcriptEmptyState)
                .font(.system(size: 14))
                .foregroundStyle(palette.metadataText(for: colorScheme))
                .multilineTextAlignment(.center)
                .padding(.horizontal, width.horizontalPadding)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            // A page that touches the title bar would scroll its text under the traffic lights.
            MeetingTurnList(
                turns: turns, width: width, speakers: session.speakers, followsLatest: true,
                jump: model.jump, onJumped: { model.jumped() },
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
                    // The narrow bar has no room for the word: the glyph, the dashes and Resume say it.
                    if !width.isCompact { Text(MeetingCopy.paused).font(.system(size: 13.5, weight: .semibold)).fixedSize() }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(MeetingCopy.paused)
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
        .help(Text(verbatim: "\(model.isMarginCollapsed ? MeetingCopy.showMargin : MeetingCopy.hideMargin) (⌥⌘N)"))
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
            .lineLimit(width.isCompact ? 2 : 1)
            Spacer(minLength: 0)
            Button(MeetingCopy.discardKeep) { model.isConfirmingDiscard = false }
                .buttonStyle(MeetingButtonStyle(isOn: true, height: 30))
                .keyboardShortcut(.cancelAction)
            Button(MeetingCopy.discardConfirm) { model.discardLive() }
                .buttonStyle(MeetingButtonStyle(isDestructive: true, height: 30))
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

    @Environment(\.undoManager) private var undoManager

    private var showsMatches: Bool { model.isFinding && !model.findShowsAll }
    private var visibleTurns: [MeetingTurn] { showsMatches ? saved.matching(model.findQuery) : saved.turns }

    var body: some View {
        VStack(spacing: 0) {
            header
            Rectangle().fill(palette.border(for: colorScheme).opacity(0.6)).frame(height: 1)
            MeetingSplit(model: model, width: width, hasMoments: !saved.moments.isEmpty) {
                Group {
                    if model.showsMoments {
                        MeetingMomentsView(
                            moments: saved.moments, speakers: saved.speakers, width: width, actions: lineActions,
                            onRename: rename, onShow: { model.show(atMs: $0) }
                        )
                    } else {
                        transcript
                    }
                }
                .overlay(alignment: .bottom) {
                    if model.lastEdit != nil || model.editFailed { MeetingEditBar(model: model) }
                }
            } margin: {
                MeetingMarginView(
                    notes: model.draft, onEdit: { model.editNotes($0) }, onShow: { model.show(atMs: $0) },
                    error: model.notesError ? String(localized: "Couldn't save your notes. Keep this window open and try again.") : nil
                )
            }
        }
        .onDisappear { Task { await model.flush() } }
    }

    @ViewBuilder
    private var transcript: some View {
        if saved.segments.isEmpty, saved.olderNotes == nil {
            centered(speechWasNotRead ? MeetingCopy.speechNotRead : MeetingCopy.nothingSaved)
        } else if visibleTurns.isEmpty, showsMatches {
            centered(String(localized: "No matches."))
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
                if showsMatches, !RascSearchMatch.queryWords(model.findQuery).isEmpty {
                    Text(MeetingCopy.matches(visibleTurns.count))
                        .font(.system(size: 12))
                        .monospacedDigit()
                        .foregroundStyle(palette.metadataText(for: colorScheme))
                        .frame(maxWidth: MeetingLayout.readingWidth, alignment: .leading)
                        .padding(.horizontal, width.horizontalPadding)
                        .padding(.top, 14)
                        .frame(maxWidth: .infinity)
                }
                MeetingTurnList(
                    turns: visibleTurns, width: width, speakers: saved.speakers,
                    olderNotes: showsMatches ? nil : saved.olderNotes,
                    query: model.isFinding ? model.findQuery : "",
                    offersSingleLines: true,
                    actions: lineActions,
                    jump: model.jump, onJumped: { model.jumped() },
                    onShow: showsMatches ? { model.show(atMs: $0) } : nil,
                    onRename: rename
                )
            }
        }
    }

    private func rename(_ turn: MeetingTurn, _ name: String, _ scope: MeetingSpeakerScope) {
        Task { await model.rename(turn, to: name, scope: scope) }
    }

    private var lineActions: MeetingLineActions {
        MeetingLineActions(
            count: { model.count(of: $0) },
            correct: { await model.correct($0, to: $1, undoManager: undoManager) },
            remove: { turn in Task { await model.removeLine(turn, undoManager: undoManager) } }
        )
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
                        TextField(String(), text: $model.titleDraft)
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

                Text(model.titleError ? String(localized: "Couldn't save the name. Try again.") : metadata)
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
                    Button(String()) { copy() }.keyboardShortcut("c", modifiers: [.command, .shift])
                    Button(String()) { beginSearch() }.keyboardShortcut("f", modifiers: .command)
                    Button(String()) { Task { await model.toggleKeep() } }.keyboardShortcut("k", modifiers: [.command, .shift])
                    if !width.fitsMargin {
                        Button(String()) { model.toggleNotes(isWide: false) }.keyboardShortcut("n", modifiers: [.command, .option])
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
                ThoughtSearchField(text: $model.findQuery, prompt: String(localized: "Find in transcript…"), isFocused: $searchIsFocused)
                    .onExitCommand { endSearch() }
                if model.findShowsAll {
                    Button(MeetingCopy.allMatches) { model.findShowsAll = false }
                        .buttonStyle(MeetingButtonStyle(isOn: true))
                        .help("Show only the matches again")
                }
                Button(String(localized: "Done", comment: "Button: leave the search")) { endSearch() }.buttonStyle(MeetingButtonStyle())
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
                Button(String(localized: "Find", comment: "Button, verb: search in the transcript")) { beginSearch() }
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
                    .help(Text(verbatim: "\(model.isMarginCollapsed ? MeetingCopy.showMargin : MeetingCopy.hideMargin) (⌥⌘N)"))
                    .accessibilityLabel(model.isMarginCollapsed ? MeetingCopy.showMargin : MeetingCopy.hideMargin)
                }
                MeetingMoreMenu {
                    if width.isCompact {
                        Button(MeetingCopy.transcriptExport) { Task { await model.export() } }
                        Divider()
                    }
                    Button(saved.isFromFile ? FileTranscriptionCopy.discardCommand : MeetingCopy.discardCommand, role: .destructive) {
                        discard()
                    }
                }
            }
        }
    }

    private var speechWasNotRead: Bool {
        model.session.activeNoteID == saved.noteID && model.session.endedWithFailedTranscription
            || model.files?.incompleteNoteID == saved.noteID
    }

    private var keepButton: some View {
        Button { Task { await model.toggleKeep() } } label: {
            HStack(spacing: 5) {
                if saved.isKept {
                    Circle().fill(palette.keepAccent(for: colorScheme)).frame(width: 5, height: 5)
                }
                Text(saved.isKept
                    ? String(localized: "Kept", comment: "Kept is a product name; do not translate")
                    : String(localized: "Keep", comment: "Keep is a product name; do not translate. Button, verb"))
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
        RascAccessibility.announce(String(localized: "Transcript copied"))
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.6))
            didCopy = false
        }
    }

    private func discard() {
        Task {
            await model.discardSaved()
            if case .discarded = model.page { RascAccessibility.announce(String(localized: "\(MeetingCopy.discarded) Undo is available.", comment: "VoiceOver: what just changed, then that it can be undone")) }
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
                        Text(model.retryFailed ? MeetingCopy.retrySaveFailed : MeetingCopy.notSavedDetail)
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
                            RascAccessibility.announce(String(localized: "Transcript copied"))
                        }
                        .buttonStyle(MeetingButtonStyle(isOn: true))
                        Spacer(minLength: 0)
                        Button(MeetingCopy.discardConfirmEllipsis) { model.isConfirmingDiscard = true }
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
                            .buttonStyle(MeetingButtonStyle(isDestructive: true))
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
    var actions: MeetingLineActions?
    var jump: MeetingJump?
    var onJumped: () -> Void = {}
    /// Shows a paragraph among the ones around it, when they are not already here.
    var onShow: ((Int64) -> Void)?
    var onRename: ((MeetingTurn, String, MeetingSpeakerScope) -> Void)?

    @State private var tracker = MeetingTranscriptScrollTracker()
    /// The paragraph just jumped to, marked for a moment so the eye finds it.
    @State private var found: MeetingTurn.ID?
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
                            offersSingleLines: offersSingleLines, actions: actions, onRename: onRename, onShow: onShow
                        )
                        .background {
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(palette.subtleFill(for: colorScheme))
                                .padding(.horizontal, -10)
                                .padding(.vertical, -8)
                                .opacity(found == turn.id ? 1 : 0)
                        }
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
            .task(id: jump) { await show(jump, proxy) }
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

    private func show(_ jump: MeetingJump?, _ proxy: ScrollViewProxy) async {
        guard let jump, let turn = turns.first(where: { $0.id == jump.turn }) else { return }
        // New words must not pull the page back down.
        if turn.id != turns.last?.id { tracker.isFollowingBottom = false }
        found = turn.id
        let anchor = UnitPoint(x: 0.5, y: 0.3)
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) { proxy.scrollTo(turn.id, anchor: anchor) }
        let time = MeetingHeaderFormatting.transcriptTimestamp(milliseconds: Int(turn.startMs))
        RascAccessibility.announce("\(MeetingCopy.transcriptTitle), \(time). \(turn.text)")
        // Paragraphs never shown before are measured on the way, which moves the ones after them.
        try? await Task.sleep(for: .milliseconds(260))
        guard !Task.isCancelled else { return }
        proxy.scrollTo(turn.id, anchor: anchor)
        try? await Task.sleep(for: .seconds(1.8))
        guard !Task.isCancelled else { return }
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.4)) { found = nil }
        onJumped()
    }

    private func scrollToLatest(_ proxy: ScrollViewProxy) {
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
            proxy.scrollTo(Self.bottomID, anchor: .bottom)
        }
    }
}

struct MeetingTurnRow: View {
    let turn: MeetingTurn
    let speakers: MeetingSpeakers
    let query: String
    let offersSingleLines: Bool
    var actions: MeetingLineActions?
    let onRename: ((MeetingTurn, String, MeetingSpeakerScope) -> Void)?
    var onShow: ((Int64) -> Void)?

    @State private var isNaming = false
    @State private var isHovered = false
    @State private var isRowHovered = false
    @FocusState private var nameIsFocused: Bool
    @Environment(\.rascPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast

    private var time: String { MeetingHeaderFormatting.transcriptTimestamp(milliseconds: Int(turn.startMs)) }
    private var name: String { speakers.name(of: turn.track, speaker: turn.speaker) }
    private var canRename: Bool { turn.track == .others && onRename != nil }
    private var spoken: String { name.isEmpty ? time : "\(name), \(time)" }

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
        HStack(alignment: .firstTextBaseline, spacing: MeetingLayout.columnGap) {
            VStack(alignment: .leading, spacing: 3) {
                if !name.isEmpty { speaker }
                HStack(spacing: 4) {
                    if let onShow {
                        MeetingTimeLink(timeMs: turn.startMs, onShow: onShow)
                    } else {
                        Text(time)
                            .font(.system(size: 11))
                            .monospacedDigit()
                            .foregroundStyle(palette.metadataText(for: colorScheme))
                            .accessibilityHidden(true)
                    }
                    // Beside the time, so names of any length start on the same edge.
                    if let number = turn.speaker, number > 0, speakers.names[number] != nil {
                        RascInkSpeakerMark(number: number, ink: palette.secondaryText(for: colorScheme))
                    }
                }
                if name.isEmpty, canRename {
                    speaker
                        .focused($nameIsFocused)
                        // Not quite zero, which would also hide it from VoiceOver.
                        .opacity(isRowHovered || nameIsFocused || isNaming ? 1 : 0.001)
                }
            }
            .frame(width: MeetingLayout.speakerColumn, alignment: .leading)
            if let actions {
                MeetingWordsView(turn: turn, label: spoken, query: query, actions: actions)
                    .alignmentGuide(.firstTextBaseline) { _ in MeetingWordsView.firstBaseline }
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                words
                    .font(.system(size: MeetingWordsView.fontSize))
                    .lineSpacing(MeetingWordsView.lineSpacing)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityLabel(Text(verbatim: "\(spoken). \(turn.text) \(turn.saying)"))
            }
        }
        .onHover { isRowHovered = $0 }
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private var speaker: some View {
        let label = (name.isEmpty ? Text("Name…") : Text(name))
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
                .accessibilityLabel(name.isEmpty ? "Name this voice" : "\(name). Name this voice")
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

struct MeetingMessageView<Actions: View>: View {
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
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { actions }
                VStack(spacing: 8) { actions }
            }
        }
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct MeetingButtonStyle: ButtonStyle {
    var isKeep = false
    var isOn = false
    var isProminent = false
    /// Destructive red text, never filled.
    var isDestructive = false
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
        if isDestructive { return palette.destructiveText(for: colorScheme) }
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
