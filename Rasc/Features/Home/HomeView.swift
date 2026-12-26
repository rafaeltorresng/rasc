import RascCore
import AppKit
import SwiftUI

private enum HomeLayout {
    static let contentMaxWidth: CGFloat = 1_200
    static let readingColumnMaxWidth: CGFloat = 880
    static let horizontalPadding: CGFloat = 32
    static let actionZoneTopPadding: CGFloat = 16
    static let actionZoneBottomPadding: CGFloat = 12
    static let contentTopPadding: CGFloat = 16
    static let contentBottomPadding: CGFloat = 44
    static let temporalGroupSpacing: CGFloat = 26
    static let temporalLabelSpacing: CGFloat = 10
    static let keptToTemporalExtraSpacing: CGFloat = 4
    static let searchMinWidth: CGFloat = 200
    static let searchMaxWidth: CGFloat = 420
    static let identitySpacing: CGFloat = 9
    static let actionZoneSpacing: CGFloat = 12
    static let quietStateMinHeight: CGFloat = 240
    static let emptyStateMaxWidth: CGFloat = 360
    static let emptyStateSpacing: CGFloat = 16
    static let emptyStateCTACornerRadius: CGFloat = 10
    static let gridItemMinWidth: CGFloat = 290
    static let gridSpacing: CGFloat = 12
    static let gridItemCornerRadius: CGFloat = 12
    static let cardExcerptLineLimit = 4
    static let cardTitleFontSize: CGFloat = 15
    static let cardExcerptFontSize: CGFloat = 12.5
}

struct HomeView: View {
    @Bindable var session: HomeSession
    let onOpenNote: (UUID) -> Void
    let onNewScratch: () -> Void
    let onNoteDiscarded: (UUID) -> Void
    var onNoteKept: (UUID) -> Void = { _ in }
    /// Opens the note in the existing Refine preview. The suggestion is not applied.
    var onRefineNote: (UUID) -> Void = { _ in }
    var onStartMeeting: () -> Void = {}
    /// `nil` asks for the file first.
    var onTranscribeFile: (URL?) -> Void = { _ in }
    let onNoteUnkept: (UUID) -> Void
    let onExportThought: (UUID) -> Void
    /// Batch export of an explicit selection.
    var onExportSelected: (Set<UUID>) -> Void = { _ in }
    @Environment(\.rascPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.undoManager) private var undoManager
    @ObservedObject private var internalShortcuts = InternalShortcutStore.shared
    private let updaterState = AppUpdaterState.shared
    @FocusState private var searchIsFocused: Bool
    @FocusState private var listIsFocused: Bool
    private var activeGridColumns: Int {
        viewMode == .cards ? max(1, gridColumns) : 1
    }

    /// Fixed column set derived solely from `gridColumns`, so keyboard navigation
    /// and rendering can never disagree — one formula, one source of truth. The
    /// flexible cells fill the width the window gives the grid.
    private var cardGridItems: [GridItem] {
        Array(
            repeating: GridItem(.flexible(), spacing: HomeLayout.gridSpacing),
            count: activeGridColumns
        )
    }
    @State private var retryAction: (() -> Void)?
    @State private var copyFeedback: String?
    @State private var copyFeedbackTask: Task<Void, Never>?
    @State private var viewMode: HomeViewMode = HomeViewModeStore().load()
    /// Column count for cards mode, measured from the content width (see the
    /// zero-height GeometryReader in the content column). Also drives keyboard
    /// navigation, so grid rendering and arrow keys always agree.
    @State private var gridColumns: Int = 3

    var body: some View {
        content
            // A dropped audio or video file is transcribed. Only the first of several is taken.
            .dropDestination(for: URL.self) { urls, _ in
                guard let file = urls.first(where: AudioFileReader.accepts) else { return false }
                onTranscribeFile(file)
                return true
            }
    }

    private func browseRow(summary: String?) -> some View {
        HStack(alignment: .center, spacing: 12) {
            browseTabs
            Spacer(minLength: 8)
            if let summary {
                Text(summary)
                    .font(.system(size: 11.5, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(palette.metadataText(for: colorScheme))
                    .lineLimit(1)
            }
            meetingActions
        }
    }

    private var browseTabs: some View {
        HomeBrowseScopeToggle(selection: $session.browseView)
            .fixedSize()
    }

    @ViewBuilder private var meetingActions: some View {
        if session.browseView == .meetings, !session.showsEmptyHome {
            Button(FileTranscriptionCopy.command) { onTranscribeFile(nil) }
                .buttonStyle(MeetingButtonStyle(isOn: true))
                .fixedSize()
            Button(MeetingCopy.startCommand, action: onStartMeeting)
                .buttonStyle(MeetingButtonStyle(isOn: true))
                .fixedSize()
        }
    }

    private var content: some View {
        VStack(spacing: 0) {
            homeContentColumn {
                actionZone
                    .padding(.top, HomeLayout.actionZoneTopPadding)
                    .padding(.bottom, HomeLayout.actionZoneBottomPadding)
            }

            homeContentColumn {
                // A long translation drops the count, then takes a second line, before it cuts anything.
                ViewThatFits(in: .horizontal) {
                    browseRow(summary: browseSummaryLabel)
                    browseRow(summary: nil)
                    VStack(alignment: .leading, spacing: 8) {
                        browseTabs
                        HStack(spacing: 12) { meetingActions }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.bottom, 10)
            }

            Rectangle()
                .fill(palette.border(for: colorScheme).opacity(0.60))
                .frame(height: 1)

            if session.showsEmptyHome && !session.showsReturnSection {
                homeContentColumn {
                    emptyHomeState
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { scrollProxy in
                    ScrollView {
                        homeContentColumn {
                            VStack(spacing: 0) {
                                GeometryReader { proxy in
                                    Color.clear
                                        .onChange(of: proxy.size.width, initial: true) { _, width in
                                            let columns = max(
                                                1,
                                                Int((width + HomeLayout.gridSpacing) / (HomeLayout.gridItemMinWidth + HomeLayout.gridSpacing))
                                            )
                                            if columns != gridColumns {
                                                gridColumns = columns
                                            }
                                        }
                                }
                                .frame(height: 0)

                                if session.showsHistoryHint, !session.isSearching {
                                    historyHint
                                        .padding(.top, HomeLayout.contentTopPadding)
                                        .transition(
                                            RascMotion.headerAccessoryTransition(reduceMotion: reduceMotion)
                                        )
                                }

                                VStack(alignment: .leading, spacing: 0) {
                                    if session.showsReturnSection {
                                        returnSection
                                            .padding(.bottom, session.showsEmptyHome ? 0 : HomeLayout.temporalGroupSpacing)
                                    }
                                    if !session.showsEmptyHome {
                                        contentBody
                                    }
                                }
                                .frame(
                                    maxWidth: viewMode == .cards ? HomeLayout.contentMaxWidth : HomeLayout.readingColumnMaxWidth,
                                    alignment: .leading
                                )
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.top, HomeLayout.contentTopPadding)
                                .padding(.bottom, HomeLayout.contentBottomPadding)
                            }
                        }
                    }
                    .focusable()
                    // Clicking empty space focuses the scroll view; without this,
                    // its focus ring draws two stray accent-colored lines across the window.
                    .focusEffectDisabled()
                    .focused($listIsFocused)
                    .onChange(of: session.selectedNoteID) { _, noteID in
                        guard let noteID else { return }
                        scrollProxy.scrollTo(noteID)
                    }
                }
            }
            if session.selectedCount > 0 {
                homeContentColumn {
                    HomeBatchActionsBar(
                        session: session,
                        undoManager: undoManager,
                        onNoteDiscarded: onNoteDiscarded,
                        onExportSelected: { ids in onExportSelected(ids) },
                        onCopy: { message in
                            session.actionErrorMessage = nil
                            retryAction = nil
                            showCopyFeedback(message)
                        },
                        onDiscardSucceeded: {
                            session.actionErrorMessage = nil
                            retryAction = nil
                        },
                        onError: { message in session.actionErrorMessage = message }
                    )
                }
                .padding(.bottom, 8)
            }
            if let error = session.actionErrorMessage {
                homeFeedbackBanner(error, foreground: palette.noteText(for: colorScheme)) {
                    if let retryAction { Button("Retry", action: retryAction) }
                    else if session.hasUndoableDiscard { Button("Undo") { Task { await session.undoDiscard() } } }
                    Button("Dismiss") { session.actionErrorMessage = nil; retryAction = nil }
                }
            } else if session.hasUndoableDiscard {
                homeFeedbackBanner(
                    session.lastDiscardBatch.count > 1
                        ? String(localized: "\(session.lastDiscardBatch.count) thoughts discarded.")
                        : discardedMessage,
                    foreground: palette.secondaryText(for: colorScheme)
                ) {
                    Button("Undo") { Task { await session.undoDiscard() } }
                    Button("Dismiss") { session.dismissDiscardBanner() }
                }
            } else if let copyFeedback {
                homeFeedbackBanner(
                    copyFeedback,
                    foreground: palette.secondaryText(for: colorScheme)
                ) {
                    EmptyView()
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .rascWindowSurface()
        .onAppear {
            if !session.showsEmptyHome {
                DispatchQueue.main.async { searchIsFocused = true }
            }
        }
        .onChange(of: session.focusSearchRequestID) { _, _ in
            searchIsFocused = false
            DispatchQueue.main.async { searchIsFocused = true }
        }
        .onChange(of: viewMode) { _, mode in
            HomeViewModeStore().save(mode)
        }
        .animation(RascMotion.surface(reduceMotion: reduceMotion), value: session.showsHistoryHint)
        .onChange(of: session.selectedNoteID) { _, selectedID in
            guard let selectedID,
                  let note = session.displayedNotes.first(where: { $0.id == selectedID }) else { return }
            RascAccessibility.announce(HomeMeetingPresentation.title(for: note, info: session.meetingInfo[note.id]))
        }
        .onChange(of: session.actionErrorMessage) { _, message in
            if let message { RascAccessibility.announce(message) }
        }
        .onChange(of: copyFeedback) { _, message in
            if let message { RascAccessibility.announce(message) }
        }
        .onChange(of: session.selectedCount) { oldCount, count in
            if count > 0 {
                RascAccessibility.announce(String(localized: "\(count) selected", comment: "How many thoughts are selected"))
            } else if oldCount > 0 && !session.hasUndoableDiscard {
                RascAccessibility.announce(String(localized: "Selection cleared"))
            }
        }
        .onChange(of: session.lastDiscard) { _, receipt in
            if receipt != nil { RascAccessibility.announce(discardedUndoMessage) }
        }
        .onChange(of: session.lastDiscardBatch) { _, batch in
            guard !batch.isEmpty else { return }
            let message = batch.count == 1
                ? discardedUndoMessage
                : String(localized: "\(batch.count) thoughts discarded. Undo is available.")
            RascAccessibility.announce(message)
        }
        .onKeyPress(keys: [.upArrow, .downArrow, .leftArrow, .rightArrow], phases: .down) { press in
            guard !searchIsFocused else { return .ignored }
            let direction: HomeSession.NavigationDirection? = switch press.key {
            case .upArrow: .up
            case .downArrow: .down
            case .leftArrow: .left
            case .rightArrow: .right
            default: nil
            }
            guard let direction else { return .ignored }
            listIsFocused = true
            if press.modifiers.contains(.shift) {
                session.extendSelection(direction, columns: activeGridColumns)
            } else {
                session.moveSelection(direction, columns: activeGridColumns)
            }
            return .handled
        }
        .onKeyPress(.space, phases: .down) { press in
            guard !searchIsFocused,
                  listIsFocused,
                  session.isSelectionMode || session.selectedCount > 0,
                  press.modifiers.isEmpty,
                  let id = session.selectedNoteID else { return .ignored }
            session.toggleSelection(id)
            return .handled
        }
        .onKeyPress(.return) {
            guard !searchIsFocused,
                  listIsFocused,
                  !(session.isSelectionMode || session.selectedCount > 0) else { return .ignored }
            openSelectedNote()
            return .handled
        }
        .onKeyPress(.delete, phases: .down) { press in
            guard !searchIsFocused, press.modifiers == .command, session.canPerform(.discard) else { return .ignored }
            session.request(.discard)
            return .handled
        }
        .onChange(of: session.actionRequest) { _, request in
            // A multiple selection belongs to the bar that shows it.
            guard let request, session.selectedCount == 0, let id = session.selectedNoteID else { return }
            switch request.action {
            case .keep: keepNote(id)
            case .copy: copyNote(id)
            case .discard: discardNote(id)
            }
        }
        .onKeyPress(KeyEquivalent("a"), phases: .down) { press in
            guard !searchIsFocused, press.modifiers == .command else { return .ignored }
            listIsFocused = true
            session.selectAllVisible()
            return .handled
        }
        .onKeyPress(KeyEquivalent("f"), phases: .down) { press in
            guard press.modifiers == .command else { return .ignored }
            session.requestSearchFocus()
            return .handled
        }
        .onExitCommand {
            if !session.searchQuery.isEmpty {
                session.searchQuery = ""
                session.requestSearchFocus()
                return
            }
            guard session.selectedCount > 0 || session.isSelectionMode else { return }
            session.clearSelection()
        }
    }

    private func homeContentColumn<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        content()
            .frame(maxWidth: HomeLayout.contentMaxWidth, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, HomeLayout.horizontalPadding)
    }

    private var actionZone: some View {
        HStack(alignment: .center, spacing: HomeLayout.actionZoneSpacing) {
            HStack(spacing: HomeLayout.identitySpacing) {
                RascLogo(size: RascLogo.compactSize)
                    .frame(width: RascLogo.compactSize, height: RascLogo.compactSize)

                Text(verbatim: "Rasc")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.primary.opacity(0.92))
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(Text(verbatim: "Rasc"))

            ThoughtSearchField(
                text: $session.searchQuery,
                prompt: session.browseView.searchPrompt,
                isFocused: $searchIsFocused
            )
                .onSubmit {
                    guard !session.displayedNotes.isEmpty else { return }
                    if session.selectedNoteID == nil {
                        session.moveSelection(.down, columns: activeGridColumns)
                    }
                    searchIsFocused = false
                    listIsFocused = true
                }
                .onKeyPress(.downArrow) {
                    guard !session.displayedNotes.isEmpty else { return .ignored }
                    if session.selectedNoteID == nil {
                        session.moveSelection(.down, columns: activeGridColumns)
                    }
                    searchIsFocused = false
                    listIsFocused = true
                    return .handled
                }
                .frame(minWidth: HomeLayout.searchMinWidth, maxWidth: HomeLayout.searchMaxWidth)

            Spacer(minLength: 12)

            HomeViewModeToggle(mode: $viewMode)

            if session.hasNotes {
                HomeSelectionToggle(isOn: session.isSelectionMode) { session.toggleSelectionMode() }
            }

            HomeNewScratchButton(style: .header, action: onNewScratch)

            if let availableUpdate = updaterState.availableUpdate {
                HomeUpdateIconButton(update: availableUpdate) {
                    updaterState.checkForUpdates()
                }
            }

            HomeSettingsIconButton()
        }
    }

    private func homeFeedbackBanner<Actions: View>(
        _ text: String,
        foreground: Color,
        @ViewBuilder actions: () -> Actions
    ) -> some View {
        VStack(spacing: 0) {
            Rectangle()
                .fill(palette.border(for: colorScheme).opacity(0.65))
                .frame(height: 1)

            HStack(spacing: 12) {
                Text(text)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(foreground)
                    .fixedSize(horizontal: false, vertical: true)

                Spacer(minLength: 8)

                HStack(spacing: 6) {
                    actions()
                }
                .buttonStyle(HomePillButtonStyle())
            }
            .padding(.horizontal, HomeLayout.horizontalPadding)
            .padding(.vertical, 10)
        }
        .background(palette.raisedFill(for: colorScheme))
        .accessibilityElement(children: .contain)
    }

    private var browseSummaryLabel: String? {
        guard !session.showsEmptyHome else { return nil }
        if session.isSearching {
            let count = session.searchResults.count
            return String(localized: "\(count) matches", comment: "Search results")
        }
        let total = session.noteCount
        guard total > 0 else { return nil }
        if session.browseView == .meetings {
            return String(localized: "\(total) meetings")
        }
        if session.browseView == .dictationHistory {
            return String(localized: "\(total) dictations")
        }
        if session.keptCount > 0 {
            let kept = String(localized: "\(session.keptCount) kept", comment: "How many thoughts are Kept; Kept is a product name")
            return "\(String(localized: "\(total) thoughts")) · \(kept)"
        }
        return String(localized: "\(total) thoughts")
    }

    private var historyHint: some View {
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                Text("Search thoughts in Rasc")
                ShortcutKeycapView(
                    label: internalShortcuts.displayString(for: .search),
                    style: .compact
                )
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(
                "Search thoughts in Rasc with \(internalShortcuts.displayString(for: .search))"
            )

            Spacer(minLength: 8)

            Button {
                session.dismissHistoryHint()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(palette.secondaryText(for: colorScheme))
                    .frame(width: 26, height: 26)
                    .contentShape(Rectangle().inset(by: -3))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Dismiss search tip")
            .help("Dismiss")
        }
        .font(.callout)
        .foregroundStyle(palette.secondaryText(for: colorScheme))
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(palette.subtleFill(for: colorScheme))
        }
    }

    private var returnSection: some View {
        HomeReturnSection(
            notes: session.returnNotes,
            meetingInfo: session.meetingInfo,
            timestamp: { session.formattedReturnTimestamp(for: $0) },
            onKeep: { keepNote($0) },
            onRefine: { onRefineNote($0) },
            onDiscard: { discardNote($0) },
            onNotNow: { noteID in
                Task { await session.dismissReturnNote(id: noteID) }
            },
            onHide: { session.hideReturnSection() }
        )
    }

    @ViewBuilder
    private var contentBody: some View {
        if let loadErrorMessage = session.loadErrorMessage {
            quietStateLabel(loadErrorMessage)
        } else if session.showsNoSearchResults {
            quietStateLabel(session.browseView.noMatches)
        } else if session.isSearching {
            searchResultsList
        } else {
            chronologicalList
        }
    }

    private var emptyHomeState: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)

            VStack(spacing: HomeLayout.emptyStateSpacing) {
                if session.browseView == .thoughts {
                    RascDrawnVignette(kind: .unfinishedThought)
                        .padding(.bottom, 2)

                    VStack(spacing: 10) {
                        Text("Your thoughts")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(palette.homeSectionLabel(for: colorScheme))
                            .accessibilityAddTraits(.isHeader)

                        VStack(spacing: 6) {
                            Text("Nothing here yet.")
                                .font(.system(size: 18, weight: .medium))
                                .foregroundStyle(.primary.opacity(0.92))

                            Text("Your thoughts appear here as you write.")
                                .font(.system(size: 13))
                                .foregroundStyle(palette.homeSupportingText(for: colorScheme))
                                .multilineTextAlignment(.center)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }

                    HomeNewScratchButton(style: .prominent, action: onNewScratch)
                        .keyboardShortcut(.defaultAction)
                        .padding(.top, 4)
                } else if session.browseView == .meetings {
                    RascDrawnVignette(kind: .voiceWaves)
                        .padding(.bottom, 2)

                    VStack(spacing: 6) {
                        Text("No meetings yet.")
                            .font(.system(size: 18, weight: .medium))
                            .foregroundStyle(.primary.opacity(0.92))
                        Text("Rasc writes down what you and the others say, on this Mac.")
                            .font(.system(size: 13))
                            .foregroundStyle(palette.homeSupportingText(for: colorScheme))
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    HStack(spacing: 8) {
                        Button(MeetingCopy.startCommand, action: onStartMeeting)
                            .buttonStyle(MeetingButtonStyle(isProminent: true, height: 32))
                        Button(FileTranscriptionCopy.command) { onTranscribeFile(nil) }
                            .buttonStyle(MeetingButtonStyle(isOn: true, height: 32))
                    }
                    .padding(.top, 4)
                } else {
                    RascDrawnVignette(kind: .voiceWaves)
                        .padding(.bottom, 2)

                    VStack(spacing: 10) {
                        Text("Dictation history")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(palette.homeSectionLabel(for: colorScheme))
                            .accessibilityAddTraits(.isHeader)

                        VStack(spacing: 6) {
                            Text("No dictations yet.")
                                .font(.system(size: 18, weight: .medium))
                                .foregroundStyle(.primary.opacity(0.92))

                            Text("Local copies of your Dictate transcripts appear here when history saving is enabled in Settings.")
                                .font(.system(size: 13))
                                .foregroundStyle(palette.homeSupportingText(for: colorScheme))
                                .multilineTextAlignment(.center)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
            .frame(maxWidth: HomeLayout.emptyStateMaxWidth)
            .frame(maxWidth: .infinity)
            .multilineTextAlignment(.center)

            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        .padding(.bottom, HomeLayout.actionZoneTopPadding)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(
            session.browseView.emptyLabel
        )
    }

    private var chronologicalList: some View {
        VStack(alignment: .leading, spacing: HomeLayout.temporalGroupSpacing) {
            ForEach(HomeListSection.sections(for: session.visibleBrowseGroups)) { section in
                let group = section.group
                VStack(alignment: .leading, spacing: HomeLayout.temporalLabelSpacing) {
                    sectionTitle(for: group)

                    notesBody(
                        for: group.notes,
                        showsKeptIndicator: !isKeptSection(group)
                    )
                    if isKeptSection(group), session.keptCount > HomeLifecycleGrouping.keptSectionLimit {
                        Button {
                            session.toggleKeptVisibility()
                        } label: {
                            if session.showsAllKept {
                                Text("Show fewer")
                            } else {
                                Text("Show all \(session.keptCount) kept thoughts")
                                    .monospacedDigit()
                            }
                        }
                        .buttonStyle(.link)
                        .padding(.top, 4)
                    }
                }
                .padding(.top, section.followsKept ? HomeLayout.keptToTemporalExtraSpacing : 0)
            }
        }
        .animation(RascMotion.bodyContentAnimation(reduceMotion: reduceMotion), value: session.browseGroups.map(\.id))
    }

    private var searchResultsList: some View {
        VStack(alignment: .leading, spacing: 12) {
            notesBody(for: session.searchResults)
            if session.hasMoreSearchResults {
                Text("Showing the first 500 matches. Narrow your search to find more.")
                    .font(.callout)
                    .foregroundStyle(palette.secondaryText(for: colorScheme))
            }
        }
            .animation(RascMotion.bodyContentAnimation(reduceMotion: reduceMotion), value: session.searchResults.map(\.id))
    }

    @ViewBuilder
    private func notesBody(
        for notes: [Note],
        showsKeptIndicator: Bool = true
    ) -> some View {
        if viewMode == .cards {
            noteCardGrid(for: notes, showsKeptIndicator: showsKeptIndicator)
        } else {
            noteList(for: notes, showsKeptIndicator: showsKeptIndicator)
        }
    }

    private func noteCardGrid(
        for notes: [Note],
        showsKeptIndicator: Bool = true
    ) -> some View {
        let showSelectionIndicators = session.isSelectionMode || session.selectedCount > 0
        return LazyVGrid(
            columns: cardGridItems,
            alignment: .leading,
            spacing: HomeLayout.gridSpacing
        ) {
            ForEach(Array(notes.enumerated()), id: \.element.id) { _, note in
                let multiSelected = session.selectedNoteIDs.contains(note.id)
                let keyboardFocused = session.selectedNoteID == note.id
                HomeNoteCardView(
                    note: note,
                    meetingInfo: session.meetingInfo[note.id],
                    transcriptSnippet: session.transcriptSnippets[note.id],
                    isSelected: showSelectionIndicators ? multiSelected : keyboardFocused,
                    isKeyboardFocused: keyboardFocused,
                    isSelectionMode: session.isSelectionMode,
                    showsSelectionIndicator: showSelectionIndicators,
                    showsKeptIndicator: showsKeptIndicator,
                    showsDictationOriginIndicator: session.browseView == .thoughts,
                    timestamp: session.formattedTimestamp(for: note),
                    searchQuery: session.searchQuery,
                    onOpen: { onOpenNote(note.id) },
                    onSelect: { session.selectNote(note.id) },
                    onToggleSelection: { session.toggleSelection(note.id) },
                    onExtendSelection: { session.extendSelectionTo(note.id) },
                    onCopy: { copyNote(note.id) },
                    onExport: { onExportThought(note.id) },
                    onDuplicate: { duplicateNote(note.id) },
                    onKeep: { keepNote(note.id) },
                    onUnkeep: { unkeepNote(note.id) },
                    onDiscard: { discardNote(note.id) }
                )
                .id(note.id)
            }
        }
    }

    private var discardedMessage: String {
        session.browseView == .meetings ? MeetingCopy.discarded : String(localized: "Thought discarded.")
    }

    private var discardedUndoMessage: String {
        session.browseView == .meetings
            ? String(localized: "Meeting discarded. Undo is available.")
            : String(localized: "Thought discarded. Undo is available.")
    }

    private func noteList(
        for notes: [Note],
        showsKeptIndicator: Bool = true
    ) -> some View {
        let showSelectionIndicators = session.isSelectionMode || session.selectedCount > 0
        return LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(Array(notes.enumerated()), id: \.element.id) { index, note in
                let multiSelected = session.selectedNoteIDs.contains(note.id)
                let keyboardFocused = session.selectedNoteID == note.id
                HomeNoteRowView(
                    note: note,
                    meetingInfo: session.meetingInfo[note.id],
                    transcriptSnippet: session.transcriptSnippets[note.id],
                    isSelected: showSelectionIndicators ? multiSelected : keyboardFocused,
                    isKeyboardFocused: keyboardFocused,
                    isSelectionMode: session.isSelectionMode,
                    showsSelectionIndicator: showSelectionIndicators,
                    showsKeptIndicator: showsKeptIndicator,
                    showsDictationOriginIndicator: session.browseView == .thoughts,
                    timestamp: session.formattedTimestamp(for: note),
                    searchQuery: session.searchQuery,
                    onOpen: { onOpenNote(note.id) },
                    onSelect: { session.selectNote(note.id) },
                    onToggleSelection: { session.toggleSelection(note.id) },
                    onExtendSelection: { session.extendSelectionTo(note.id) },
                    onCopy: { copyNote(note.id) },
                    onExport: { onExportThought(note.id) },
                    onDuplicate: { duplicateNote(note.id) },
                    onKeep: { keepNote(note.id) },
                    onUnkeep: { unkeepNote(note.id) },
                    onDiscard: { discardNote(note.id) }
                )
                .id(note.id)

                if index < notes.count - 1 {
                    Rectangle()
                        .fill(palette.border(for: colorScheme).opacity(0.45))
                        .frame(height: 1)
                        .padding(.horizontal, 12)
                }
            }
        }
    }

    private func quietStateLabel(_ text: String) -> some View {
        VStack(spacing: 12) {
            if session.showsNoSearchResults {
                RascDrawnVignette(kind: .openSearch)
            }
            Text(text)
                .font(.system(size: 14.5))
                .foregroundStyle(palette.secondaryText(for: colorScheme))
        }
        .frame(
            maxWidth: .infinity,
            minHeight: HomeLayout.quietStateMinHeight,
            alignment: .center
        )
        .accessibilityElement(children: .combine)
        .accessibilityLabel(text)
    }

    private func openSelectedNote() {
        guard let note = session.selectedNote() else { return }
        onOpenNote(note.id)
    }

    private func copyNote(_ noteID: UUID) {
        Task {
            do {
                let document = try await session.documentForCopy(id: noteID)
                try await NoteHandoff.copy(document)
                session.actionErrorMessage = nil
                retryAction = nil
                if document.hasImages {
                    let imageCount = document.parts.filter { if case .image = $0 { true } else { false } }.count
                    let imageOnly = imageCount == 1 && document.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    showCopyFeedback(imageOnly
                        ? String(localized: "Image copied.")
                        : String(localized: "Copied with images. Paste into a rich-text app."))
                } else {
                    showCopyFeedback(String(localized: "Copied."))
                }
            } catch {
                session.actionErrorMessage = String(localized: "Couldn't copy this thought. Try again.")
                retryAction = { copyNote(noteID) }
            }
        }
    }

    private func showCopyFeedback(_ message: String) {
        copyFeedback = message
        copyFeedbackTask?.cancel()
        copyFeedbackTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            copyFeedback = nil
        }
    }

    private func duplicateNote(_ noteID: UUID) {
        Task {
            do {
                _ = try await session.duplicateNote(id: noteID)
                session.actionErrorMessage = nil
                retryAction = nil
            } catch {
                session.actionErrorMessage = String(localized: "Couldn't duplicate this thought. The original is safe.")
                retryAction = { duplicateNote(noteID) }
            }
        }
    }

    private func keepNote(_ noteID: UUID) {
        Task {
            do {
                try await session.keepNote(id: noteID)
                onNoteKept(noteID)
                session.actionErrorMessage = nil
                retryAction = nil
            } catch {
                session.actionErrorMessage = String(localized: "Couldn't keep this thought. Try again.")
                retryAction = { keepNote(noteID) }
            }
        }
    }

    private func unkeepNote(_ noteID: UUID) {
        Task {
            do {
                try await session.unkeepNote(id: noteID)
                onNoteUnkept(noteID)
                session.actionErrorMessage = nil
                retryAction = nil
            } catch {
                session.actionErrorMessage = String(localized: "Couldn't unkeep this thought. Try again.")
                retryAction = { unkeepNote(noteID) }
            }
        }
    }

    private func discardNote(_ noteID: UUID) {
        Task {
            do {
                try await session.discardNote(id: noteID, undoManager: undoManager)
                onNoteDiscarded(noteID)
                session.actionErrorMessage = nil
                retryAction = nil
            } catch {
                session.actionErrorMessage = String(localized: "Couldn't discard this thought. It is still available.")
                retryAction = { discardNote(noteID) }
            }
        }
    }

    private func isKeptSection(_ group: HomeBrowseGroup) -> Bool {
        if case .kept = group.kind {
            return true
        }
        return false
    }

    private func sectionTitle(for group: HomeBrowseGroup) -> some View {
        HStack(spacing: 7) {
            if case .kept = group.kind {
                Circle()
                    .fill(palette.keepAccent(for: colorScheme))
                    .frame(width: 5.5, height: 5.5)
                    .accessibilityHidden(true)

                Text(group.sectionTitle.localizedUppercase)
                    .font(.system(size: 10.5, weight: .semibold))
                    .tracking(0.85)
                    .foregroundStyle(palette.keepAccent(for: colorScheme))

                Text(session.keptCount.formatted())
                    .font(.system(size: 10, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(palette.keepAccent(for: colorScheme))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1.5)
                    .background(palette.keepFill(for: colorScheme), in: Capsule(style: .continuous))
            } else {
                Text(group.sectionTitle.localizedUppercase)
                    .font(.system(size: 10.5, weight: .semibold))
                    .tracking(0.85)
                    .foregroundStyle(palette.homeSectionLabel(for: colorScheme))
            }
        }
        .accessibilityAddTraits(.isHeader)
    }
}

struct ThoughtSearchField: View {
    @Binding var text: String
    var prompt = String(localized: "Search thoughts…")
    let isFocused: FocusState<Bool>.Binding

    @Environment(\.rascPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.noteTextSize) private var noteTextSize

    var body: some View {
        RascTransientInputShell(isFocused: isFocused.wrappedValue) {
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(palette.metadataText(for: colorScheme))
                    .accessibilityHidden(true)

                TextField(
                    String(),
                    text: $text,
                    prompt: Text(prompt)
                        .foregroundStyle(palette.metadataText(for: colorScheme))
                )
                .textFieldStyle(.plain)
                .font(.system(size: noteTextSize.points(13.5)))
                .focused(isFocused)
                .accessibilityLabel(prompt)

                if !text.isEmpty {
                    Button {
                        text = ""
                        isFocused.wrappedValue = true
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(palette.secondaryText(for: colorScheme))
                            .frame(width: 26, height: 26)
                            .contentShape(Rectangle().inset(by: -3))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear search")
                    .help("Clear search")
                } else if !isFocused.wrappedValue {
                    Text(verbatim: "⌘F")
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundStyle(palette.metadataText(for: colorScheme))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(palette.subtleFill(for: colorScheme), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                        .accessibilityHidden(true)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Search thoughts")
    }
}

private struct HomeNoteRowView: View {
    let note: Note
    var meetingInfo: MeetingRowInfo?
    var transcriptSnippet: String?
    let isSelected: Bool
    var isKeyboardFocused: Bool = false
    var isSelectionMode: Bool = false
    var showsSelectionIndicator: Bool = false
    let showsKeptIndicator: Bool
    var showsDictationOriginIndicator: Bool = true
    let timestamp: String
    let searchQuery: String
    let onOpen: () -> Void
    let onSelect: () -> Void
    var onToggleSelection: () -> Void = {}
    var onExtendSelection: () -> Void = {}
    let onCopy: () -> Void
    let onExport: () -> Void
    let onDuplicate: () -> Void
    var onKeep: () -> Void = {}
    let onUnkeep: () -> Void
    let onDiscard: () -> Void

    @Environment(\.rascPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.noteTextSize) private var noteTextSize
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false
    @FocusState private var rowIsFocused: Bool

    private var showsTrailingActions: Bool {
        isHovered || isKeyboardFocused || rowIsFocused
    }

    private var rowExcerpt: String? {
        let isBrowsing = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if !isBrowsing, let transcriptSnippet { return transcriptSnippet }
        return HomeMeetingPresentation.excerpt(
            for: note,
            info: meetingInfo,
            otherwise: isBrowsing ? note.displayHomeExcerpt : note.retrievalSnippet(matching: searchQuery)
        )
    }

    private var matchMark: Color {
        palette.searchMark(for: colorScheme, increasedContrast: colorSchemeContrast == .increased)
    }

    var body: some View {
        Button {
            handleClick()
        } label: {
            rowContent
                .padding(.trailing, showsTrailingActions ? 32 : 0)
        }
        .buttonStyle(.plain)
        .focused($rowIsFocused)
        .onChange(of: rowIsFocused) { _, focused in if focused { onSelect() } }
        .onKeyPress(.return) {
            guard !showsSelectionIndicator else { return .ignored }
            handleClick()
            return .handled
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityHint(showsSelectionIndicator ? "Press Space to select or deselect" : "Press Return to open")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, minHeight: noteTextSize == .large ? 54 : 48, alignment: .center)
        .overlay(alignment: .trailing) {
            noteActionsMenu
                .padding(.trailing, 12)
                .opacity(showsTrailingActions ? 1 : 0)
                .allowsHitTesting(showsTrailingActions)
                .disabled(!showsTrailingActions)
        }
        .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        .background {
            if isSelected {
                RascTransientSelectionBackground(cornerRadius: 9)
            } else if isHovered {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(palette.subtleFill(for: colorScheme))
            }
        }
        .overlay {
            if showsSelectionIndicator && isKeyboardFocused && !isSelected {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(palette.focus(for: colorScheme).opacity(0.7), lineWidth: 1.25)
                    .allowsHitTesting(false)
            }
        }
        .contextMenu {
            noteActionsMenuContent
        }
        .accessibilityActions {
            noteActionsMenuContent
        }
        .onHover { isHovered = $0 }
        .animation(RascMotion.micro(reduceMotion: reduceMotion), value: isHovered)
        .animation(RascMotion.selection(reduceMotion: reduceMotion), value: isSelected)
    }

    private var rowContent: some View {
        HStack(alignment: .center, spacing: 16) {
            HStack(alignment: .center, spacing: 10) {
                if showsSelectionIndicator {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(isSelected ? Color.primary : palette.metadataText(for: colorScheme))
                        .accessibilityHidden(true)
                        .frame(width: 16)
                }

                VStack(alignment: .leading, spacing: 2.5) {
                    Text(RascSearchMatch.highlighted(HomeMeetingPresentation.title(for: note, info: meetingInfo), query: searchQuery, mark: matchMark, tokenStartOnly: true, underline: palette.preset == .custom))
                        .font(.system(size: noteTextSize.points(13.5), weight: .semibold))
                        .foregroundStyle(palette.noteText(for: colorScheme, fallback: .primary.opacity(0.92)))
                        .lineLimit(1)
                        .multilineTextAlignment(.leading)
                        .truncationMode(.tail)

                    if let excerpt = rowExcerpt {
                        Text(RascSearchMatch.highlighted(excerpt, query: searchQuery, mark: matchMark, tokenStartOnly: true, underline: palette.preset == .custom))
                            .font(.system(size: noteTextSize.points(12.5)))
                            .foregroundStyle(palette.noteText(for: colorScheme, fallback: palette.secondaryText(for: colorScheme)))
                            .lineLimit(1)
                            .multilineTextAlignment(.leading)
                            .truncationMode(.tail)
                    }
                }
            }

            Spacer(minLength: 0)

            HStack(alignment: .center, spacing: 7) {
                if note.isKept && showsKeptIndicator {
                    HStack(spacing: 4) {
                        Circle()
                            .fill(palette.keepAccent(for: colorScheme))
                            .frame(width: 4.5, height: 4.5)
                        Text("Kept", comment: "Kept is a product name; do not translate")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(palette.keepAccent(for: colorScheme))
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(palette.keepFill(for: colorScheme), in: Capsule(style: .continuous))
                }
                if note.hasImages {
                    Image(systemName: "photo")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(palette.metadataText(for: colorScheme))
                        .accessibilityLabel("Contains image")
                }
                if showsDictationOriginIndicator && note.origin == .dictation {
                    Image(systemName: "mic")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(palette.metadataText(for: colorScheme))
                        .accessibilityLabel("Dictated")
                }

                if let metadata = HomeMeetingPresentation.metadata(for: meetingInfo) {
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
        .frame(maxWidth: .infinity, minHeight: noteTextSize == .large ? 54 : 48, alignment: .center)
        .contentShape(Rectangle())
    }

    private var noteActionsMenu: some View {
        Menu {
            noteActionsMenuContent
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(palette.secondaryText(for: colorScheme))
                .symbolRenderingMode(.monochrome)
                .frame(width: 26, height: 26, alignment: .trailing)
                .contentShape(Rectangle().inset(by: -3))
                .background {
                    if isHovered {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(palette.subtleFill(for: colorScheme))
                    }
                }
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .tint(.secondary)
        .accessibilityLabel("Note actions")
        .help("Note actions")
    }

    @ViewBuilder
    private var noteActionsMenuContent: some View {
        if note.isKept {
            Button("Unkeep", action: onUnkeep)
        } else if HomeMeetingPresentation.canKeep(note, info: meetingInfo) {
            Button(String(localized: "Keep", comment: "Keep is a product name; do not translate. Button, verb"), action: onKeep)
        }
        Button("Copy", action: onCopy)
        Button("Export Thought…", action: onExport)
        if note.origin != .meeting {
            Button("Duplicate", action: onDuplicate)
                .disabled(!note.hasMeaningfulContent)
        }
        Button(note.origin == .meeting ? MeetingCopy.discardCommand : String(localized: "Discard Note"), role: .destructive, action: onDiscard)
    }

    private func handleClick() {
        let flags = NSApp.currentEvent?.modifierFlags.intersection(.deviceIndependentFlagsMask) ?? []
        if flags.contains(.command) { onToggleSelection(); return }
        if flags.contains(.shift) { onExtendSelection(); return }
        if isSelectionMode { onToggleSelection(); return }
        onSelect()
        onOpen()
    }

    private var accessibilityLabel: String {
        var components = [HomeMeetingPresentation.title(for: note, info: meetingInfo)]
        if note.isKept {
            components.append(String(localized: "Kept", comment: "Kept is a product name; do not translate"))
        }
        if note.origin == .dictation {
            components.append(String(localized: "Dictated", comment: "This thought was dictated"))
        }
        if let excerpt = rowExcerpt {
            components.append(excerpt)
        }
        if let metadata = HomeMeetingPresentation.metadata(for: meetingInfo) {
            components.append(metadata)
        }
        components.append(timestamp)
        return components.joined(separator: ", ")
    }
}

private struct HomeUpdateIconButton: View {
    let update: AppUpdaterState.AvailableUpdate
    let action: () -> Void

    @Environment(\.rascPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            ZStack(alignment: .topTrailing) {
                Image(systemName: "arrow.down.circle")
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(isHovered ? palette.noteText(for: colorScheme) : palette.secondaryText(for: colorScheme))
                    .frame(width: 28, height: 28)

                Circle()
                    .fill(
                        colorScheme == .dark
                            ? Color(.sRGB, red: 146 / 255, green: 132 / 255, blue: 236 / 255, opacity: 1)
                            : Color(.sRGB, red: 117 / 255, green: 100 / 255, blue: 216 / 255, opacity: 1)
                    )
                    .frame(width: 6, height: 6)
                    .overlay {
                        Circle()
                            .strokeBorder(palette.canvas(for: colorScheme), lineWidth: 1.2)
                            .frame(width: 8, height: 8)
                    }
                    .offset(x: -3.5, y: 4)
            }
            .background {
                if isHovered {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(palette.subtleFill(for: colorScheme))
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .animation(RascMotion.micro(reduceMotion: reduceMotion), value: isHovered)
        .accessibilityLabel("Update Rasc to \(update.displayVersion)")
        .help("Update to Rasc \(update.displayVersion)")
    }
}

private struct HomeSettingsIconButton: View {
    @Environment(\.rascPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    var body: some View {
        RascSettingsLink {
            Image(systemName: "gearshape")
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(isHovered ? palette.noteText(for: colorScheme) : palette.secondaryText(for: colorScheme))
                .frame(width: 28, height: 28)
                .background {
                    if isHovered {
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(palette.subtleFill(for: colorScheme))
                    }
                }
                .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .animation(RascMotion.micro(reduceMotion: reduceMotion), value: isHovered)
        .accessibilityLabel("Settings")
        .help("Settings")
    }
}

private struct HomePillButtonStyle: ButtonStyle {
    var role: ButtonRole? = nil

    @Environment(\.rascPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    private var isDestructive: Bool { role == .destructive }

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(isDestructive ? palette.destructiveText(for: colorScheme) : palette.noteText(for: colorScheme))
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(
                        isDestructive
                            ? palette.destructiveText(for: colorScheme).opacity(configuration.isPressed || isHovered ? 0.14 : 0.08)
                            : (configuration.isPressed || isHovered ? palette.selectionFill(for: colorScheme) : palette.subtleFill(for: colorScheme))
                    )
            }
            .overlay {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(
                        isDestructive
                            ? palette.destructiveText(for: colorScheme).opacity(0.24)
                            : palette.border(for: colorScheme).opacity(0.65),
                        lineWidth: 1
                    )
            }
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
            .animation(RascMotion.micro(reduceMotion: reduceMotion), value: isHovered)
            .onHover { isHovered = $0 }
    }
}

private struct HomeNewScratchButton: View {
    enum Style {
        case header
        case prominent

        var fontSize: CGFloat {
            switch self {
            case .header: 12.5
            case .prominent: 13
            }
        }

        var horizontalPadding: CGFloat {
            switch self {
            case .header: 12
            case .prominent: 16
            }
        }

        var verticalPadding: CGFloat {
            switch self {
            case .header: 7
            case .prominent: 9
            }
        }
    }

    let style: Style
    let action: () -> Void

    @Environment(\.rascPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Label("New Scratch", systemImage: "plus")
                .font(.system(size: style.fontSize, weight: .semibold))
                .foregroundStyle(palette.actionPrimaryLabel(for: colorScheme))
                .padding(.horizontal, style.horizontalPadding)
                .padding(.vertical, style.verticalPadding)
                .background {
                    RoundedRectangle(
                        cornerRadius: HomeLayout.emptyStateCTACornerRadius,
                        style: .continuous
                    )
                    .fill(palette.actionPrimaryFill(for: colorScheme).opacity(isHovered ? 0.90 : 1.0))
                }
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .animation(RascMotion.micro(reduceMotion: reduceMotion), value: isHovered)
        .accessibilityLabel("New Scratch")
        .help("New Scratch (\(InternalShortcutStore.shared.displayString(for: .newScratch)))")
    }
}

/// Discrete Home navigation between intentionally captured Thoughts and automatic Dictation History.
/// Neutral capsule matching HomeViewModeToggle; copper stays reserved for Keep and Kept.
private extension HomeSession.BrowseView {
    var shortcut: KeyEquivalent {
        switch self {
        case .thoughts: "1"
        case .dictationHistory: "2"
        case .meetings: "3"
        }
    }

    var hint: String {
        switch self {
        case .thoughts: String(localized: "Show intentionally captured thoughts")
        case .dictationHistory: String(localized: "Show automatic dictation history")
        case .meetings: String(localized: "Show meeting transcripts")
        }
    }

    var searchPrompt: String {
        switch self {
        case .thoughts: String(localized: "Search thoughts…")
        case .dictationHistory: String(localized: "Search dictation history…")
        case .meetings: String(localized: "Search meetings…")
        }
    }

    var noMatches: String {
        switch self {
        case .thoughts: String(localized: "No thoughts found.")
        case .dictationHistory: String(localized: "No dictations found.")
        case .meetings: String(localized: "No meetings found.")
        }
    }

    var emptyLabel: String {
        switch self {
        case .thoughts: String(localized: "Nothing here yet. Your thoughts appear here as you write.")
        case .dictationHistory: String(localized: "No dictations yet. Local copies of your Dictate transcripts appear here when history saving is enabled in Settings.")
        case .meetings: String(localized: "No meetings yet. Rasc writes down what you and the others say, on this Mac.")
        }
    }
}

private struct HomeBrowseScopeToggle: View {
    @Binding var selection: HomeSession.BrowseView

    @Environment(\.rascPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        HStack(spacing: 2) {
            ForEach(HomeSession.BrowseView.allCases) { option in
                let isSelected = selection == option
                Button {
                    selection = option
                } label: {
                    Text(option.title)
                        .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
                        .foregroundStyle(
                            isSelected
                                ? Color.primary
                                : palette.metadataText(for: colorScheme)
                        )
                        .padding(.horizontal, 10)
                        .frame(height: 24)
                        .background {
                            if isSelected {
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(palette.selectionFill(for: colorScheme))
                                    .overlay {
                                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                                            .strokeBorder(
                                                palette.selectionStroke(for: colorScheme),
                                                lineWidth: contrast == .increased ? 1.5 : 1
                                            )
                                    }
                            }
                        }
                        .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .buttonStyle(.plain)
                .keyboardShortcut(option.shortcut, modifiers: .command)
                .accessibilityLabel(option.title)
                .accessibilityHint(option.hint)
                .accessibilityAddTraits(isSelected ? [.isSelected, .isButton] : .isButton)
            }
        }
        .padding(2)
        .background {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(palette.subtleFill(for: colorScheme))
        }
        .overlay {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(palette.border(for: colorScheme).opacity(contrast == .increased ? 1 : 0.66), lineWidth: 1)
        }
        .accessibilityElement(children: .contain)
    }
}

/// Two-option Home view switch. Neutral selection on a quiet capsule, never copper;
/// SF Symbols keep it instantly scannable without adding chrome.
private struct HomeViewModeToggle: View {
    @Binding var mode: HomeViewMode

    @Environment(\.rascPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        HStack(spacing: 2) {
            ForEach(HomeViewMode.allCases) { option in
                let isSelected = mode == option
                Button {
                    mode = option
                } label: {
                    Image(systemName: option == .list ? "list.bullet" : "square.grid.2x2")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(
                            isSelected
                                ? Color.primary
                                : palette.metadataText(for: colorScheme)
                        )
                        .frame(width: 26, height: 26)
                        .background {
                            if isSelected {
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(palette.selectionFill(for: colorScheme))
                                    .overlay {
                                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                                            .strokeBorder(
                                                palette.selectionStroke(for: colorScheme),
                                                lineWidth: contrast == .increased ? 1.5 : 1
                                            )
                                    }
                            }
                        }
                        .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous).inset(by: -3))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(option.accessibilityLabel)
                .accessibilityHint("Switch Home between list and card rendering")
                .accessibilityAddTraits(isSelected ? [.isSelected, .isButton] : .isButton)
                .help(option.accessibilityLabel)
            }
        }
        .padding(2)
        .background {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(palette.subtleFill(for: colorScheme))
        }
        .overlay {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(palette.border(for: colorScheme).opacity(contrast == .increased ? 1 : 0.66), lineWidth: 1)
        }
        .accessibilityElement(children: .contain)
    }
}

/// Home card: the same note, same actions and same selection semantics as the list
/// row, rendered as a stable solid surface that shows a multi-line excerpt.
private struct HomeNoteCardView: View {
    let note: Note
    var meetingInfo: MeetingRowInfo?
    var transcriptSnippet: String?
    let isSelected: Bool
    var isKeyboardFocused: Bool = false
    var isSelectionMode: Bool = false
    var showsSelectionIndicator: Bool = false
    let showsKeptIndicator: Bool
    var showsDictationOriginIndicator: Bool = true
    let timestamp: String
    let searchQuery: String
    let onOpen: () -> Void
    let onSelect: () -> Void
    var onToggleSelection: () -> Void = {}
    var onExtendSelection: () -> Void = {}
    let onCopy: () -> Void
    let onExport: () -> Void
    let onDuplicate: () -> Void
    var onKeep: () -> Void = {}
    let onUnkeep: () -> Void
    let onDiscard: () -> Void

    @Environment(\.rascPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.noteTextSize) private var noteTextSize
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var isHovered = false
    @FocusState private var cardIsFocused: Bool

    private var matchMark: Color {
        palette.searchMark(for: colorScheme, increasedContrast: colorSchemeContrast == .increased)
    }

    private var cardExcerpt: String? {
        let isBrowsing = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if !isBrowsing, let transcriptSnippet { return transcriptSnippet }
        return HomeMeetingPresentation.excerpt(
            for: note,
            info: meetingInfo,
            otherwise: isBrowsing ? note.displayHomeExcerpt : note.retrievalSnippet(matching: searchQuery)
        )
    }

    private var showsTrailingActions: Bool {
        isHovered || isKeyboardFocused || cardIsFocused
    }

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Button {
                handleClick()
            } label: {
                cardContent
            }
            .buttonStyle(.plain)
            .focused($cardIsFocused)
            .onChange(of: cardIsFocused) { _, focused in if focused { onSelect() } }
            .onKeyPress(.return) {
                guard !showsSelectionIndicator else { return .ignored }
                handleClick()
                return .handled
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(accessibilityLabel)
            .accessibilityHint(showsSelectionIndicator ? "Press Space to select or deselect" : "Press Return to open")
            .accessibilityAddTraits(isSelected ? .isSelected : [])

            noteActionsMenu
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .opacity(showsTrailingActions ? 1 : 0)
                .allowsHitTesting(showsTrailingActions)
                .disabled(!showsTrailingActions)
        }
        .frame(maxWidth: .infinity, minHeight: 102, maxHeight: .infinity, alignment: .topLeading)
        .contentShape(RoundedRectangle(cornerRadius: HomeLayout.gridItemCornerRadius, style: .continuous))
        .background {
            ZStack {
                RoundedRectangle(cornerRadius: HomeLayout.gridItemCornerRadius, style: .continuous)
                    .fill(palette.homeCardFill(for: colorScheme))
                    .shadow(
                        color: .black.opacity(
                            colorScheme == .dark || reduceTransparency ? 0 : (isHovered ? 0.06 : 0.03)
                        ),
                        radius: isHovered ? 6 : 3,
                        y: isHovered ? 2 : 1
                    )
                    .overlay {
                        RoundedRectangle(cornerRadius: HomeLayout.gridItemCornerRadius, style: .continuous)
                            .strokeBorder(
                                palette.homeCardBorder(
                                    for: colorScheme,
                                    isHovered: isHovered,
                                    increasedContrast: colorSchemeContrast == .increased
                                ),
                                lineWidth: 0.85
                            )
                    }

                if isSelected {
                    // Behind the content, matching the row rendering; this is
                    // decoration and must never intercept touches.
                    RascTransientSelectionBackground(cornerRadius: HomeLayout.gridItemCornerRadius)
                        .allowsHitTesting(false)
                } else if showsSelectionIndicator && isKeyboardFocused {
                    RoundedRectangle(cornerRadius: HomeLayout.gridItemCornerRadius, style: .continuous)
                        .strokeBorder(palette.focus(for: colorScheme).opacity(0.7), lineWidth: 1.25)
                        .allowsHitTesting(false)
                }
            }
        }
        .contextMenu {
            noteActionsMenuContent
        }
        .accessibilityActions {
            noteActionsMenuContent
        }
        .onHover { isHovered = $0 }
        .animation(RascMotion.micro(reduceMotion: reduceMotion), value: isHovered)
        .animation(RascMotion.selection(reduceMotion: reduceMotion), value: isSelected)
    }

    private var cardContent: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                if showsSelectionIndicator {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(isSelected ? Color.primary : palette.metadataText(for: colorScheme))
                        .frame(width: 16)
                        .accessibilityHidden(true)
                }

                Text(RascSearchMatch.highlighted(HomeMeetingPresentation.title(for: note, info: meetingInfo), query: searchQuery, mark: matchMark, tokenStartOnly: true, underline: palette.preset == .custom))
                    .font(.system(size: noteTextSize.points(HomeLayout.cardTitleFontSize), weight: .semibold))
                    .foregroundStyle(palette.noteText(for: colorScheme, fallback: .primary.opacity(0.92)))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .truncationMode(.tail)

                Spacer(minLength: 8)

                HStack(spacing: 5) {
                    if note.hasImages {
                        Image(systemName: "photo")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(palette.metadataText(for: colorScheme))
                            .accessibilityLabel("Contains image")
                    }
                    if showsDictationOriginIndicator && note.origin == .dictation {
                        Image(systemName: "mic")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(palette.metadataText(for: colorScheme))
                            .accessibilityLabel("Dictated")
                    }
                    if let metadata = HomeMeetingPresentation.metadata(for: meetingInfo) {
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

            if let excerpt = cardExcerpt {
                Text(RascSearchMatch.highlighted(excerpt, query: searchQuery, mark: matchMark, tokenStartOnly: true, underline: palette.preset == .custom))
                    .font(.system(size: noteTextSize.points(HomeLayout.cardExcerptFontSize)))
                    .lineSpacing(2)
                    .foregroundStyle(palette.noteText(for: colorScheme, fallback: palette.secondaryText(for: colorScheme)))
                    .lineLimit(HomeLayout.cardExcerptLineLimit)
                    .multilineTextAlignment(.leading)
                    .truncationMode(.tail)
                    .padding(.leading, showsSelectionIndicator ? 24 : 0)
            }

            Spacer(minLength: 0)

            if note.isKept && showsKeptIndicator {
                HStack(spacing: 4) {
                    Circle()
                        .fill(palette.keepAccent(for: colorScheme))
                        .frame(width: 4.5, height: 4.5)
                    Text("Kept", comment: "Kept is a product name; do not translate")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(palette.keepAccent(for: colorScheme))
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(palette.keepFill(for: colorScheme), in: Capsule(style: .continuous))
                .padding(.leading, showsSelectionIndicator ? 24 : 0)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .contentShape(Rectangle())
    }

    private var noteActionsMenu: some View {
        Menu {
            noteActionsMenuContent
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(palette.secondaryText(for: colorScheme))
                .symbolRenderingMode(.monochrome)
                .frame(width: 26, height: 26, alignment: .trailing)
                .contentShape(Rectangle().inset(by: -3))
                .background {
                    if isHovered {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(palette.subtleFill(for: colorScheme))
                    }
                }
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .tint(.secondary)
        .accessibilityLabel("Note actions")
        .help("Note actions")
    }

    @ViewBuilder
    private var noteActionsMenuContent: some View {
        if note.isKept {
            Button("Unkeep", action: onUnkeep)
        } else if HomeMeetingPresentation.canKeep(note, info: meetingInfo) {
            Button(String(localized: "Keep", comment: "Keep is a product name; do not translate. Button, verb"), action: onKeep)
        }
        Button("Copy", action: onCopy)
        Button("Export Thought…", action: onExport)
        if note.origin != .meeting {
            Button("Duplicate", action: onDuplicate)
                .disabled(!note.hasMeaningfulContent)
        }
        Button(note.origin == .meeting ? MeetingCopy.discardCommand : String(localized: "Discard Note"), role: .destructive, action: onDiscard)
    }

    private func handleClick() {
        let flags = NSApp.currentEvent?.modifierFlags.intersection(.deviceIndependentFlagsMask) ?? []
        if flags.contains(.command) { onToggleSelection(); return }
        if flags.contains(.shift) { onExtendSelection(); return }
        if isSelectionMode { onToggleSelection(); return }
        onSelect()
        onOpen()
    }

    private var accessibilityLabel: String {
        var components = [HomeMeetingPresentation.title(for: note, info: meetingInfo)]
        if note.isKept {
            components.append(String(localized: "Kept", comment: "Kept is a product name; do not translate"))
        }
        if note.origin == .dictation {
            components.append(String(localized: "Dictated", comment: "This thought was dictated"))
        }
        if let excerpt = cardExcerpt {
            components.append(excerpt)
        }
        if let metadata = HomeMeetingPresentation.metadata(for: meetingInfo) {
            components.append(metadata)
        }
        components.append(timestamp)
        return components.joined(separator: ", ")
    }
}

/// Explicit selection mode toggle. Neutral, never copper; keyboard-first.
private struct HomeSelectionToggle: View {
    let isOn: Bool
    let action: () -> Void

    @Environment(\.rascPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        Button(action: action) {
            Image(systemName: isOn ? "checkmark.circle.fill" : "checkmark.circle")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(isOn ? Color.primary : palette.metadataText(for: colorScheme))
                .frame(width: 26, height: 26)
                .background {
                    if isOn {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(palette.selectionFill(for: colorScheme))
                            .overlay {
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .strokeBorder(palette.selectionStroke(for: colorScheme), lineWidth: contrast == .increased ? 1.5 : 1)
                            }
                    }
                }
                .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous).inset(by: -3))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isOn ? "Selection mode on" : "Selection mode")
        .accessibilityAddTraits(isOn ? [.isSelected, .isButton] : .isButton)
        .help(isOn ? "Selection mode on. Click to clear." : "Select multiple thoughts")
    }
}

/// Batch actions shown when one or more notes are selected. No folders or tags.
struct HomeBatchActionsBar: View {
    let session: HomeSession
    let undoManager: UndoManager?
    let onNoteDiscarded: (UUID) -> Void
    let onExportSelected: (Set<UUID>) -> Void
    let onCopy: (String) -> Void
    var onDiscardSucceeded: () -> Void = {}
    let onError: (String) -> Void

    @Environment(\.rascPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    @State private var isWorking = false
    @State private var confirmingLargeDiscardCount: Int?

    var body: some View {
        HStack(spacing: 8) {
            HStack(spacing: 7) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(palette.secondaryText(for: colorScheme))
                    .accessibilityHidden(true)

                Text("\(session.selectedCount) selected")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(palette.noteText(for: colorScheme))
                    .monospacedDigit()
                    .accessibilityAddTraits(.isHeader)
            }

            Spacer(minLength: 8)

            Button("Copy") { copySelected() }
                .buttonStyle(HomePillButtonStyle())
                .disabled(isWorking)
            Button("Export…") { onExportSelected(session.selectedNoteIDs) }
                .buttonStyle(HomePillButtonStyle())
                .disabled(isWorking)
            Button("Discard", role: .destructive, action: discardOrConfirm)
            .buttonStyle(HomePillButtonStyle(role: .destructive))
            .disabled(isWorking)
            Button(String(localized: "Clear", comment: "Button, verb: clear the selection")) { session.clearSelection() }
                .buttonStyle(HomePillButtonStyle())
                .disabled(isWorking)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background {
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(palette.raisedFill(for: colorScheme))
                .shadow(
                    color: .black.opacity(colorScheme == .dark ? 0.22 : 0.08),
                    radius: 8,
                    y: 3
                )
                .overlay {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .strokeBorder(palette.border(for: colorScheme).opacity(0.75), lineWidth: 1)
                }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Batch actions, \(session.selectedCount) selected")
        .onChange(of: session.actionRequest) { _, request in
            guard !isWorking else { return }
            switch request?.action {
            case .copy: copySelected()
            case .discard: discardOrConfirm()
            case .keep, nil: break
            }
        }
        .alert(
            "Discard \(confirmingLargeDiscardCount ?? 0) thoughts?",
            isPresented: Binding(
                get: { confirmingLargeDiscardCount != nil },
                set: { if !$0 { confirmingLargeDiscardCount = nil } }
            )
        ) {
            Button("Discard", role: .destructive) {
                confirmingLargeDiscardCount = nil
                discardSelected()
            }
            .keyboardShortcut(.defaultAction)
            Button("Cancel", role: .cancel) {
                confirmingLargeDiscardCount = nil
            }
        } message: {
            Text("You can still undo immediately afterward.")
        }
    }

    private func discardOrConfirm() {
        if session.selectedCount > 10 {
            confirmingLargeDiscardCount = session.selectedCount
        } else {
            discardSelected()
        }
    }

    private func copySelected() {
        isWorking = true
        Task {
            defer { isWorking = false }
            do {
                let payload = try await session.batchCopyPayload()
                guard payload.noteCount > 0 else { return }
                if let single = payload.singleDocument, single.hasImages {
                    try await NoteHandoff.copy(single)
                    let imageCount = single.parts.filter { if case .image = $0 { true } else { false } }.count
                    let imageOnly = imageCount == 1 && single.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    onCopy(imageOnly
                        ? String(localized: "Image copied.")
                        : String(localized: "Copied with images. Paste into a rich-text app."))
                    return
                }
                guard !payload.text.isEmpty else {
                    if payload.includesImages {
                        onError(String(localized: "Selected thoughts contain only images. Copy or export individually."))
                    }
                    return
                }
                let pasteboard = NSPasteboard.general
                pasteboard.clearContents()
                guard pasteboard.setString(payload.text, forType: .string) else {
                    onError(String(localized: "Couldn't copy the selected thoughts."))
                    return
                }
                if payload.includesImages {
                    onCopy(String(localized: "Copied text from \(payload.noteCount) thoughts (images omitted)."))
                } else {
                    onCopy(payload.noteCount == 1
                        ? String(localized: "Copied.")
                        : String(localized: "Copied \(payload.noteCount) thoughts."))
                }
            } catch {
                onError(String(localized: "Couldn't copy the selected thoughts."))
            }
        }
    }

    private func discardSelected() {
        isWorking = true
        Task {
            defer { isWorking = false }
            do {
                let receipts = try await session.discardSelected(undoManager: undoManager)
                for receipt in receipts { onNoteDiscarded(receipt.noteID) }
                onDiscardSucceeded()
            } catch {
                onError(String(localized: "Couldn't discard the selected thoughts. They are still available."))
            }
        }
    }
}
