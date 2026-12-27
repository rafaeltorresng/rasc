import RascCore
import AppKit
import Observation
import SwiftUI

struct HistorySearchInputField: View {
    @Bindable var session: ScratchpadSession
    @State private var isFocused = false
    @Environment(\.rascPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.noteTextSize) private var noteTextSize

    var body: some View {
        RascTransientInputShell(isFocused: isFocused) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(palette.metadataText(for: colorScheme))
                    .accessibilityHidden(true)

                RascTransientInputTextField(
                    text: $session.searchQuery,
                    isFocused: $isFocused,
                    focusRequest: session.searchFocusRequest,
                    placeholder: String(localized: "Search thoughts…"),
                    accessibilityLabel: String(localized: "Search thoughts"),
                    fontSize: noteTextSize.points(15),
                    onCommand: handleSearchCommand
                )
                if !session.searchQuery.isEmpty {
                    RascClearInputButton(label: String(localized: "Clear search")) {
                        session.searchQuery = ""
                        session.requestSearchFocus()
                    }
                }
            }
        }
        .onChange(of: session.searchQuery) {
            session.scheduleSearch()
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Search thoughts")
    }

    private func handleSearchCommand(_ command: RascTransientFieldCommand) {
        switch command {
        case .moveUp:
            session.moveSearchSelection(by: -1)
        case .moveDown:
            session.moveSearchSelection(by: 1)
        case .execute:
            Task {
                if session.searchResults.isEmpty {
                    await startScratchSafely(in: session)
                } else {
                    await openSelectedResultSafely(in: session)
                }
            }
        case .alternate:
            Task { await copySelectedResultSafely(in: session) }
        case .close:
            session.closeSearch()
        }
    }
}

struct HistorySearchView: View {
    @Bindable var session: ScratchpadSession
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.rascPalette) private var palette
    @Environment(\.noteTextSize) private var noteTextSize
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.meetingRowInfoLoader) private var loadMeetingInfo
    @State private var meetingInfo: [UUID: MeetingRowInfo] = [:]
    @Environment(\.meetingSnippetLoader) private var loadTranscriptSnippets
    @State private var transcriptSnippets: [UUID: String] = [:]

    private struct MeetingLoadKey: Equatable {
        let query: String
        let results: [Note]
    }

    var body: some View {
        VStack(spacing: 0) {
            HistorySearchHeader(session: session)

            searchBody
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            if session.hasMoreSearchResults {
                Text("Search more specifically, or browse Home.")
                    .font(.caption)
                    .foregroundStyle(palette.secondaryText(for: colorScheme))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, RascSurfaceLayout.horizontalInset)
                    .padding(.vertical, 10)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .task(id: MeetingLoadKey(query: session.searchQuery, results: session.searchResults)) {
            let query = session.searchQuery
            let ids = session.searchResults.filter { $0.origin == .meeting }.map(\.id)
            let loaded = ids.isEmpty ? [:] : await loadMeetingInfo(ids)
            let snippets = ids.isEmpty ? [:] : await loadTranscriptSnippets(ids, query)
            guard !Task.isCancelled, session.searchQuery == query else { return }
            meetingInfo = loaded
            transcriptSnippets = snippets
        }
        .onChange(of: session.searchResults.map(\.id)) { _, _ in
            if session.searchResults.isEmpty {
                let emptyLabel = session.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? String(localized: "No thoughts yet.")
                    : String(localized: "No matching thoughts. Press Return to start a new scratch with what you typed.")
                RascAccessibility.announce(emptyLabel)
            } else if session.searchResults.indices.contains(session.selectedSearchIndex) {
                RascAccessibility.announce(title(of: session.searchResults[session.selectedSearchIndex]))
            }
        }
        .onExitCommand {
            session.closeSearch()
        }
        .onKeyPress(.upArrow, phases: .down) { _ in
            guard !session.searchResults.isEmpty else { return .ignored }
            session.moveSearchSelection(by: -1)
            return .handled
        }
        .onKeyPress(.downArrow, phases: .down) { _ in
            guard !session.searchResults.isEmpty else { return .ignored }
            session.moveSearchSelection(by: 1)
            return .handled
        }
        .onKeyPress(.return, phases: .down) { press in
            guard !session.searchResults.isEmpty else {
                Task { await startScratchSafely(in: session) }
                return .handled
            }
            if press.modifiers.contains(.command) {
                Task { await copySelectedResultSafely(in: session) }
            } else {
                openSelectedResult()
            }
            return .handled
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Search thoughts")
    }

    @ViewBuilder
    private var searchBody: some View {
        Group {
            if let searchErrorMessage = session.searchErrorMessage {
                quietStateLabel(searchErrorMessage)
            } else if session.searchQuery.isEmpty, !session.searchResults.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    recentSectionHeader
                    resultList
                }
            } else if session.searchResults.isEmpty {
                if session.searchQuery.isEmpty {
                    quietStateLabel(String(localized: "No previous thoughts."))
                } else {
                    VStack(alignment: .leading, spacing: 10) {
                        quietStateLabel(String(localized: "No thoughts found."))
                        newScratchRow
                    }
                }
            } else {
                resultList
            }
        }
        .padding(.horizontal, RascSurfaceLayout.horizontalInset)
    }

    private var recentSectionHeader: some View {
        Text("Recent", comment: "Heading over the latest thoughts")
            .font(.system(size: 11.5, weight: .medium))
            .foregroundStyle(palette.metadataText(for: colorScheme))
            .accessibilityAddTraits(.isHeader)
    }

    private var newScratchRow: some View {
        let title = PaletteCommand.title(.newScratchWithTypedText, typed: session.searchQuery)
        return Button {
            Task { await startScratchSafely(in: session) }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: PaletteCommand.newScratchWithTypedText.systemImageName)
                    .font(.system(size: 12.5, weight: .medium))
                    .frame(width: 18)
                    .accessibilityHidden(true)
                Text(title)
                    .font(.system(size: noteTextSize.points(RascSurfaceMetrics.searchTitleFontSize), weight: .medium))
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                RascKeyboardActionHint(shortcut: "↵", title: String(localized: "Create", comment: "Keyboard hint, verb: start a new scratch"))
            }
            .foregroundStyle(palette.noteText(for: colorScheme))
            .rascTransientListRow(isSelected: true, minHeight: RascSurfaceLayout.commandRowMinHeight)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }

    private func quietStateLabel(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 13))
            .foregroundStyle(palette.secondaryText(for: colorScheme))
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityLabel(text)
    }

    private var resultList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: RascSurfaceLayout.listRowSpacing) {
                    ForEach(Array(session.searchResults.enumerated()), id: \.element.id) { index, note in
                        Button {
                            session.selectSearchResult(at: index)
                            openSelectedResult()
                        } label: {
                            resultRow(note, isSelected: index == session.selectedSearchIndex)
                        }
                        .buttonStyle(.plain)
                        .id(note.id)
                        .accessibilityLabel(resultAccessibilityLabel(for: note))
                        .accessibilityHint(index == session.selectedSearchIndex
                            ? Text("Press Return to open, or Command Return to copy") : Text(verbatim: ""))
                        .accessibilityAddTraits(index == session.selectedSearchIndex ? .isSelected : [])
                    }
                }
                .padding(.bottom, RascSurfaceMetrics.editorBottomPadding)
                .animation(
                    RascMotion.selection(reduceMotion: reduceMotion),
                    value: session.selectedSearchIndex
                )
            }
            .clipShape(Rectangle())
            .onChange(of: session.selectedSearchIndex) { _, index in
                guard session.searchResults.indices.contains(index) else { return }
                let note = session.searchResults[index]
                proxy.scrollTo(note.id)
                RascAccessibility.announce(title(of: note))
            }
        }
    }

    private var matchMark: Color {
        palette.searchMark(for: colorScheme, increasedContrast: colorSchemeContrast == .increased)
    }

    private func resultRow(_ note: Note, isSelected: Bool) -> some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                Text(RascSearchMatch.highlighted(title(of: note), query: session.searchQuery, mark: matchMark, tokenStartOnly: true, underline: palette.preset == .custom))
                    .font(.system(size: noteTextSize.points(RascSurfaceMetrics.searchTitleFontSize), weight: .medium))
                    .foregroundStyle(palette.noteText(for: colorScheme))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)

                if let snippet = excerpt(for: note) {
                    Text(RascSearchMatch.highlighted(snippet, query: session.searchQuery, mark: matchMark, tokenStartOnly: true, underline: palette.preset == .custom))
                        .font(.system(size: noteTextSize.points(RascSurfaceMetrics.searchSnippetFontSize)))
                        .foregroundStyle(palette.noteText(for: colorScheme, fallback: palette.secondaryText(for: colorScheme)))
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
            }

            Spacer(minLength: 8)

            VStack(alignment: .trailing, spacing: 6) {
                HStack(spacing: 5) {
                    if note.origin == .dictation {
                        Image(systemName: "mic")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(palette.metadataText(for: colorScheme))
                            .accessibilityLabel("Dictated")
                    }
                    if note.isKept {
                        Text("Kept", comment: "Kept is a product name; do not translate")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(palette.keepAccent(for: colorScheme))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background {
                                Capsule(style: .continuous)
                                    .fill(palette.keepFill(for: colorScheme))
                            }
                    }
                }

                HStack(spacing: 7) {
                    if let metadata = HomeMeetingPresentation.metadata(for: meetingInfo[note.id]) {
                        Text(metadata)
                    }
                    Text(HomeNoteTimestampFormatter.format(note.listDate, calendar: .current, now: .now))
                }
                .font(.system(size: RascSurfaceMetrics.searchTimestampFontSize))
                .monospacedDigit()
                .foregroundStyle(palette.metadataText(for: colorScheme))
                .lineLimit(1)

                if isSelected {
                    HStack(spacing: 10) {
                        RascKeyboardActionHint(shortcut: "⌘↵", title: String(localized: "Copy", comment: "Keyboard hint, verb"))
                        RascKeyboardActionHint(shortcut: "↵", title: String(localized: "Open", comment: "Keyboard hint, verb: open the thought"))
                    }
                        .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: 2)))
                }
            }
        }
        .rascTransientListRow(
            isSelected: isSelected,
            minHeight: RascSurfaceLayout.searchRowMinHeight
        )
    }

    private func title(of note: Note) -> String {
        HomeMeetingPresentation.title(for: note, info: meetingInfo[note.id])
    }

    private func resultAccessibilityLabel(for note: Note) -> String {
        var components = [title(of: note)]
        if note.isKept {
            components.append(String(localized: "Kept", comment: "Kept is a product name; do not translate"))
        }
        if note.origin == .dictation {
            components.append(String(localized: "Dictated", comment: "This thought was dictated"))
        }
        if let snippet = excerpt(for: note) {
            components.append(snippet)
        }
        if let metadata = HomeMeetingPresentation.metadata(for: meetingInfo[note.id]) {
            components.append(metadata)
        }
        components.append(HomeNoteTimestampFormatter.format(note.listDate, calendar: .current, now: .now))
        return components.joined(separator: ", ")
    }

    private func excerpt(for note: Note) -> String? {
        if !session.searchQuery.isEmpty, let snippet = transcriptSnippets[note.id] { return snippet }
        return HomeMeetingPresentation.excerpt(
            for: note,
            info: meetingInfo[note.id],
            otherwise: note.retrievalSnippet(matching: session.searchQuery)
        )
    }

    private func openSelectedResult() {
        Task { await openSelectedResultSafely(in: session) }
    }
}

@MainActor
private func copySelectedResultSafely(in session: ScratchpadSession) async {
    do {
        try await session.copySelectedSearchResult()
        RascAccessibility.announce(String(localized: "Copied"))
    } catch {
        NSSound.beep()
    }
}

@MainActor
private func startScratchSafely(in session: ScratchpadSession) async {
    do {
        try await session.startNewScratchFromSearch()
    } catch {
        // A failed save keeps the current thought and says so in the Scratchpad.
        NSSound.beep()
    }
}

@MainActor
private func openSelectedResultSafely(in session: ScratchpadSession) async {
    do {
        _ = try await session.openSelectedSearchResult()
    } catch NoteRepository.PersistenceError.structuredContentRequiresDocument {
        session.closeSearch()
        session.markStructuredContentUnavailable()
    } catch {
        // Other open errors leave search state/saveErrorMessage untouched.
    }
}

private struct HistorySearchHeader: View {
    @Bindable var session: ScratchpadSession

    var body: some View {
        RascSurfaceInputHeader {
            HistorySearchInputField(session: session)
        }
        .padding(.bottom, RascSurfaceLayout.transientHeaderBodyGap)
    }
}
