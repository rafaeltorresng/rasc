import RascCore
import Foundation
import Observation

@MainActor
@Observable
final class HomeSession {
    enum NavigationDirection: Equatable { case left, right, up, down }

    enum NoteAction: Equatable { case keep, copy, discard }

    /// An action asked for outside the list, such as the Edit menu. The view runs it with its own feedback.
    struct ActionRequest: Equatable {
        let id: Int
        let action: NoteAction
    }

    enum BrowseView: String, CaseIterable, Identifiable, Equatable, Sendable {
        case thoughts
        case dictationHistory
        case meetings

        var id: String { rawValue }

        var scope: NoteBrowseScope {
            switch self {
            case .thoughts: .thoughts
            case .dictationHistory: .dictationHistory
            case .meetings: .meetings
            }
        }

        var title: String { scope.title }
    }

    static let searchResultLimit = 500

    var browseView: BrowseView = .thoughts {
        didSet {
            guard browseView != oldValue else { return }
            clearSelection()
            selectedNoteID = nil
            showsHistoryHint = false
            reloadTask?.cancel()
            reloadTask = Task { [weak self] in
                await self?.performReload()
            }
        }
    }

    var searchQuery = "" {
        didSet {
            guard searchQuery != oldValue else { return }
            scheduleReload()
        }
    }

    private(set) var browseGroups: [HomeBrowseGroup] = []
    private(set) var searchResults: [Note] = []
    private(set) var selectedNoteID: UUID?
    /// Meeting durations and first lines for the loaded page and the weekly section.
    private(set) var meetingInfo: [UUID: MeetingRowInfo] = [:]
    /// Transcript excerpts for search results whose match was only spoken.
    private(set) var transcriptSnippets: [UUID: String] = [:]
    private(set) var isLoading = false
    private(set) var loadErrorMessage: String?
    var showsAllKept = false
    var actionErrorMessage: String?
    private(set) var lastDiscard: NoteDiscardReceipt?
    private(set) var lastDiscardBatch: [NoteDiscardReceipt] = []
    private(set) var selectedNoteIDs: Set<UUID> = []
    private(set) var selectionAnchorID: UUID?
    private(set) var isSelectionMode = false
    private var keyboardRangeIDs: Set<UUID> = []
    private static let maxDiscardUndoRegistrations = 50
    private var discardUndoRegistrations: [UUID: DiscardUndoRegistration] = [:]
    private var discardUndoOrder: [UUID] = []
    private(set) var hasMoreSearchResults = false

    private(set) var showsHistoryHint = false
    private(set) var focusSearchRequestID: Int = 0
    private(set) var actionRequest: ActionRequest?
    /// Thoughts never Kept and older than a week, after dismissal and the visible cap.
    private(set) var returnNotes: [Note] = []
    private(set) var returnSectionHidden = false

    private let repository: NoteRepository
    private let prepareForDuplicate: @MainActor (UUID) async throws -> Void
    /// Ends and discards the meeting being transcribed. `nil` when the note is not that one.
    private let discardLiveMeeting: @MainActor (UUID) async -> NoteDiscardReceipt?
    private let discoveryStore: OnboardingStore
    private let returnStore: HomeReturnStore
    private let calendar: Calendar
    private let clock: @MainActor () -> Date
    private var reloadTask: Task<Void, Never>?
    private var searchPace = SearchPace()
    private var discardBannerDismissTask: Task<Void, Never>?
    private var now: Date

    init(
        repository: NoteRepository,
        prepareForDuplicate: @escaping @MainActor (UUID) async throws -> Void = { _ in },
        discardLiveMeeting: @escaping @MainActor (UUID) async -> NoteDiscardReceipt? = { _ in nil },
        discoveryStore: OnboardingStore = OnboardingStore(),
        returnStore: HomeReturnStore = HomeReturnStore(),
        calendar: Calendar = .current,
        now: Date = Date(),
        clock: @escaping @MainActor () -> Date = { Date() }
    ) {
        self.repository = repository
        self.prepareForDuplicate = prepareForDuplicate
        self.discardLiveMeeting = discardLiveMeeting
        self.discoveryStore = discoveryStore
        self.returnStore = returnStore
        self.calendar = calendar
        self.clock = clock
        self.now = now
        self.returnSectionHidden = returnStore.isSectionHidden
    }

    var isSearching: Bool {
        !normalizedSearchQuery.isEmpty
    }

    var hasNotes: Bool {
        !browseGroups.isEmpty || !searchResults.isEmpty
    }

    var showsEmptyHome: Bool {
        !isSearching && browseGroups.isEmpty && loadErrorMessage == nil && !isLoading
    }

    var showsNoSearchResults: Bool {
        isSearching && searchResults.isEmpty && loadErrorMessage == nil && !isLoading
    }

    /// The weekly look is a Thoughts list, absent while searching, in Dictation History, when hidden, or when nothing qualifies.
    var showsReturnSection: Bool {
        browseView == .thoughts && !isSearching && !returnSectionHidden && !returnNotes.isEmpty && loadErrorMessage == nil
    }

    var displayedNotes: [Note] {
        isSearching ? searchResults : visibleBrowseGroups.flatMap(\.notes)
    }

    var keptCount: Int {
        browseGroups.first { $0.kind == .kept }?.notes.count ?? 0
    }

    var noteCount: Int {
        browseGroups.reduce(0) { $0 + $1.notes.count }
    }

    func recordHomeVisit() {
        discoveryStore.recordHomeVisit()
        refreshHistoryHint()
    }

    func dismissHistoryHint() {
        discoveryStore.dismissHistoryHint()
        showsHistoryHint = false
    }

    func requestSearchFocus() {
        focusSearchRequestID &+= 1
    }

    var visibleBrowseGroups: [HomeBrowseGroup] {
        browseGroups.map { group in
            guard group.kind == .kept, !showsAllKept else { return group }
            return HomeBrowseGroup(kind: .kept, notes: Array(group.notes.prefix(HomeLifecycleGrouping.keptSectionLimit)))
        }
    }

    func toggleKeptVisibility() {
        showsAllKept.toggle()
        reconcileSelection()
    }

    /// Each section starts a new visual row. Horizontal navigation does not wrap.
    func moveSelection(_ direction: NavigationDirection, columns: Int) {
        let width = max(1, columns)
        let sections = isSearching ? [searchResults] : visibleBrowseGroups.map(\.notes)
        let rows = sections.flatMap { notes in
            stride(from: 0, to: notes.count, by: width).map { start in
                Array(notes[start..<min(start + width, notes.count)])
            }
        }
        guard !rows.isEmpty else { selectedNoteID = nil; return }
        guard let row = rows.firstIndex(where: { $0.contains { $0.id == selectedNoteID } }),
              let column = rows[row].firstIndex(where: { $0.id == selectedNoteID }) else {
            selectedNoteID = rows[0][0].id
            return
        }
        switch direction {
        case .left:
            selectedNoteID = rows[row][max(0, column - 1)].id
        case .right:
            selectedNoteID = rows[row][min(rows[row].count - 1, column + 1)].id
        case .up, .down:
            let nextRow = min(max(row + (direction == .up ? -1 : 1), 0), rows.count - 1)
            selectedNoteID = rows[nextRow][min(column, rows[nextRow].count - 1)].id
        }
    }

    func reloadImmediately() async {
        reloadTask?.cancel()
        reloadTask = nil
        await performReload()
    }

    /// Releases cached browse/search arrays when Home is hidden while preserving
    /// search state, selection markers, and Undo discard receipts.
    func releaseCachedNotesForHiddenWindow() {
        reloadTask?.cancel()
        reloadTask = nil
        browseGroups = []
        searchResults = []
        returnNotes = []
        meetingInfo = [:]
        transcriptSnippets = [:]
        hasMoreSearchResults = false
        isLoading = false
    }

    func scheduleReload() {
        reloadTask?.cancel()
        let query = searchQuery
        let delay = searchPace.delay()

        reloadTask = Task { [weak self] in
            guard let self else { return }

            do {
                if let delay { try await Task.sleep(for: delay) }
                guard !Task.isCancelled, searchQuery == query else { return }
                await performReload()
            } catch is CancellationError {
            } catch {
            }
        }
    }

    // MARK: Multi-selection

    struct BatchCopyResult: Equatable {
        let text: String
        let noteCount: Int
        let includesImages: Bool
        let singleDocument: NoteDocument?
    }

    var selectedCount: Int { selectedNoteIDs.count }

    /// Selected notes in visible order.
    var selectedNotes: [Note] { displayedNotes.filter { selectedNoteIDs.contains($0.id) } }

    var hasUndoableDiscard: Bool { lastDiscard != nil || !lastDiscardBatch.isEmpty }

    /// Toggle a note in the multi-selection (Command-click). Does not open it.
    func toggleSelection(_ noteID: UUID) {
        keyboardRangeIDs.removeAll()
        if selectedNoteIDs.contains(noteID) { selectedNoteIDs.remove(noteID) }
        else { selectedNoteIDs.insert(noteID) }
        selectedNoteID = noteID
        selectionAnchorID = noteID
        if !selectedNoteIDs.isEmpty { isSelectionMode = true }
    }

    /// Range selection from the anchor to `noteID` within visible order (Shift-click).
    func extendSelectionTo(_ noteID: UUID) {
        keyboardRangeIDs.removeAll()
        let notes = displayedNotes
        let anchor = selectionAnchorID ?? selectedNoteID ?? noteID
        if selectionAnchorID == nil { selectionAnchorID = anchor }
        guard let start = notes.firstIndex(where: { $0.id == anchor }),
              let end = notes.firstIndex(where: { $0.id == noteID }) else {
            selectedNoteIDs.insert(noteID)
            selectedNoteID = noteID
            isSelectionMode = true
            return
        }
        let range = notes[min(start, end)...max(start, end)]
        selectedNoteIDs.formUnion(range.map(\.id))
        selectedNoteID = noteID
        isSelectionMode = true
    }

    /// Keyboard range selection (Shift+Arrow) anchored at the current anchor or focus.
    func extendSelection(_ direction: NavigationDirection, columns: Int) {
        let notes = displayedNotes
        let anchor = selectionAnchorID ?? selectedNoteID ?? notes.first?.id
        if selectionAnchorID == nil { selectionAnchorID = anchor }
        moveSelection(direction, columns: columns)
        guard let anchor,
              let target = selectedNoteID,
              let start = notes.firstIndex(where: { $0.id == anchor }),
              let end = notes.firstIndex(where: { $0.id == target })
        else {
            return
        }
        let nextRange = Set(notes[min(start, end)...max(start, end)].map(\.id))
        selectedNoteIDs.subtract(keyboardRangeIDs)
        selectedNoteIDs.formUnion(nextRange)
        keyboardRangeIDs = nextRange
        isSelectionMode = true
    }

    /// Select every visible/filtered note (Command-A).
    func selectAllVisible() {
        let notes = displayedNotes
        guard !notes.isEmpty else { return }
        keyboardRangeIDs.removeAll()
        selectedNoteIDs = Set(notes.map(\.id))
        selectionAnchorID = notes.first?.id
        if selectedNoteID == nil { selectedNoteID = notes.first?.id }
        isSelectionMode = true
    }

    /// Clear multi-selection and leave selection mode (Esc / explicit clear).
    func clearSelection() {
        keyboardRangeIDs.removeAll()
        selectedNoteIDs = []
        selectionAnchorID = nil
        isSelectionMode = false
    }

    func setSelectionMode(_ mode: Bool) {
        if mode {
            isSelectionMode = true
            if selectedNoteIDs.isEmpty, let id = selectedNoteID { selectedNoteIDs.insert(id); selectionAnchorID = id }
        } else {
            clearSelection()
        }
    }

    func toggleSelectionMode() { setSelectionMode(!isSelectionMode) }

    func batchCopyPayload() async throws -> BatchCopyResult {
        let notes = selectedNotes
        guard !notes.isEmpty else {
            return BatchCopyResult(text: "", noteCount: 0, includesImages: false, singleDocument: nil)
        }
        var documents: [NoteDocument] = []
        for note in notes {
            documents.append(try await copyableDocument(id: note.id) ?? NoteDocument(parts: [.text(note.content)]))
        }
        let includesImages = documents.contains(where: \.hasImages)
        let parts = documents
            .map(\.text)
            .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        let text = parts.joined(separator: "\n\n---\n\n")
        return BatchCopyResult(
            text: text,
            noteCount: documents.count,
            includesImages: includesImages,
            singleDocument: documents.count == 1 ? documents[0] : nil
        )
    }

    /// Batch copy: selected note text in visible order, separated by a rule.
    func copySelectedText() async throws -> String {
        try await batchCopyPayload().text
    }

    /// Discard every selected note in a single transaction, preserving Undo.
    @discardableResult
    func discardSelected(undoManager: UndoManager? = nil) async throws -> [NoteDiscardReceipt] {
        let ids = selectedNoteIDs
        guard !ids.isEmpty else { return [] }
        // The one being transcribed is written to its end first, so Undo brings back all of it.
        var live: NoteDiscardReceipt?
        for id in ids where live == nil { live = await discardLiveMeeting(id) }
        var receipts = live.map { [$0] } ?? []
        do {
            receipts += try await repository.delete(ids: ids.subtracting(receipts.map(\.noteID)))
        } catch {
            // The meeting is gone already, and the message about the others offers Undo.
            if let live { (lastDiscard, lastDiscardBatch) = (live, []) }
            throw error
        }
        guard !receipts.isEmpty else {
            clearSelection()
            await reloadImmediately()
            return []
        }
        selectNeighbor(ofDiscarded: ids)
        lastDiscardBatch = receipts
        lastDiscard = nil
        scheduleDiscardBannerDismiss()
        if let undoManager {
            let actionName = receipts.count == 1 ? String(localized: "Discard Thought", comment: "Name of the action in Edit ▸ Undo")
                    : String(localized: "Discard \(receipts.count) Thoughts", comment: "Name of the action in Edit ▸ Undo")
            let registration = DiscardUndoRegistration(manager: undoManager, actionName: actionName) { [weak self] in
                Task { await self?.undoDiscardBatch(receipts) }
            }
            let limit = max(Self.maxDiscardUndoRegistrations, receipts.count)
            for receipt in receipts { recordDiscardUndoRegistration(id: receipt.id, registration, limit: limit) }
            registration.register()
        }
        clearSelection()
        await reloadImmediately()
        return receipts
    }

    func undoDiscardBatch(_ receipts: [NoteDiscardReceipt]? = nil) async {
        let batch = receipts ?? lastDiscardBatch
        guard !batch.isEmpty else { return }
        do {
            let restored = try await repository.restoreDiscards(batch)
            for receipt in batch { removeDiscardUndoRegistration(for: receipt.id)?.invalidate() }
            if lastDiscardBatch == batch {
                lastDiscardBatch = []
                discardBannerDismissTask?.cancel()
                discardBannerDismissTask = nil
            }
            actionErrorMessage = nil
            if restored.contains(where: \.isKept) { showsAllKept = true }
            selectedNoteIDs = Set(restored.map(\.id))
            selectedNoteID = restored.first?.id
            selectionAnchorID = restored.first?.id
            isSelectionMode = !restored.isEmpty
            await reloadImmediately()
        } catch {
            actionErrorMessage = String(localized: "Couldn't restore these thoughts. Try Undo again.")
        }
    }

    func selectNote(_ noteID: UUID?) {
        selectedNoteID = noteID
    }

    func moveSelection(by offset: Int) {
        let notes = displayedNotes
        guard !notes.isEmpty else {
            selectedNoteID = nil
            return
        }

        let currentIndex = notes.firstIndex { $0.id == selectedNoteID } ?? 0
        let nextIndex = min(max(currentIndex + offset, 0), notes.count - 1)
        selectedNoteID = notes[nextIndex].id
    }

    func selectedNote() -> Note? {
        guard let selectedNoteID else { return nil }
        return displayedNotes.first { $0.id == selectedNoteID }
    }

    /// Copy and Discard follow a multiple selection; Keep takes one thought.
    func canPerform(_ action: NoteAction) -> Bool {
        if selectedCount > 0 { return action != .keep }
        guard let note = selectedNote() else { return false }
        guard action == .keep else { return true }
        return !note.isKept && HomeMeetingPresentation.canKeep(note, info: meetingInfo[note.id])
    }

    func request(_ action: NoteAction) {
        guard canPerform(action) else { return }
        actionRequest = ActionRequest(id: (actionRequest?.id ?? 0) + 1, action: action)
    }

    /// The thought that takes the place of discarded ones, so the keyboard stays where it was.
    private func selectNeighbor(ofDiscarded ids: Set<UUID>) {
        guard let selectedNoteID, ids.contains(selectedNoteID) else { return }
        let notes = displayedNotes
        guard let index = notes.firstIndex(where: { $0.id == selectedNoteID }) else { return }
        self.selectedNoteID = (notes[index...].first { !ids.contains($0.id) }
            ?? notes[..<index].last { !ids.contains($0.id) })?.id
    }

    func discardNote(id: UUID, undoManager: UndoManager? = nil) async throws {
        let isMeeting = meetingInfo[id] != nil
        var receipt = await discardLiveMeeting(id)
        if receipt == nil { receipt = try await repository.delete(id: id) }
        if let receipt {
            selectNeighbor(ofDiscarded: [id])
            lastDiscard = receipt
            lastDiscardBatch = []
            scheduleDiscardBannerDismiss()
            selectedNoteIDs.remove(id)
            if selectionAnchorID == id { selectionAnchorID = nil }
            if let undoManager {
                let registration = DiscardUndoRegistration(
                    manager: undoManager, actionName: isMeeting ? MeetingCopy.discardCommand : String(localized: "Discard Thought", comment: "Name of the action in Edit ▸ Undo")
                ) { [weak self] in
                    Task { await self?.undoDiscard(receipt) }
                }
                discardUndoRegistrations.removeValue(forKey: receipt.id)?.invalidate()
                recordDiscardUndoRegistration(id: receipt.id, registration)
                registration.register()
            }
        }
        await reloadImmediately()
    }

    func undoDiscard(_ receipt: NoteDiscardReceipt? = nil) async {
        if receipt == nil, !lastDiscardBatch.isEmpty { await undoDiscardBatch(); return }
        guard let receipt = receipt ?? lastDiscard else { return }
        do {
            let note = try await repository.restoreDiscard(receipt)
            removeDiscardUndoRegistration(for: receipt.id)?.invalidate()
            if lastDiscard == receipt {
                lastDiscard = nil
                discardBannerDismissTask?.cancel()
                discardBannerDismissTask = nil
            }
            actionErrorMessage = nil
            selectedNoteID = note.id
            if note.isKept { showsAllKept = true }
            await reloadImmediately()
        } catch {
            actionErrorMessage = String(localized: "Couldn't restore this thought. Try Undo again.")
        }
    }

    func dismissDiscardBanner() {
        discardBannerDismissTask?.cancel()
        discardBannerDismissTask = nil
        lastDiscard = nil
        lastDiscardBatch = []
    }

    private func scheduleDiscardBannerDismiss() {
        discardBannerDismissTask?.cancel()
        discardBannerDismissTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .seconds(8)) } catch { return }
            guard let self else { return }
            self.lastDiscard = nil
            self.lastDiscardBatch = []
            self.discardBannerDismissTask = nil
        }
    }

    func documentForCopy(id: UUID) async throws -> NoteDocument {
        guard let document = try await copyableDocument(id: id) else {
            throw NoteRepository.PersistenceError.staleContent
        }
        return document
    }

    /// Copying a meeting copies its name and date, your notes and what was said, as its window does.
    private func copyableDocument(id: UUID) async throws -> NoteDocument? {
        guard let document = try await repository.fetchDocument(id: id), !document.hasImages else {
            return try await repository.fetchDocument(id: id)
        }
        guard let note = try await repository.fetch(id: id), note.origin == .meeting else { return document }
        let speakers = try await repository.fetchMeetingSpeakers(noteID: id)
        let meeting = SavedMeetingTranscript(
            note: note, record: try await repository.fetchMeeting(noteID: id),
            segments: try await repository.fetchMeetingSegments(noteID: id), speakers: speakers,
            notes: try await repository.fetchMeetingNotes(noteID: id)
        )
        return NoteDocument(parts: [.text(MeetingCopyText.make(
            title: meeting.shownTitle, details: meeting.dateLine,
            notes: [meeting.olderNotes, meeting.notes.text].compactMap(\.self).filter { !$0.isEmpty }.joined(separator: "\n\n"),
            moments: MeetingTranscriptFormatter.plainText(for: meeting.moments, speakers: speakers),
            transcript: MeetingTranscriptFormatter.plainText(for: meeting.segments, speakers: speakers)
        ))])
    }

    func duplicateNote(id: UUID) async throws -> Note {
        try await prepareForDuplicate(id)
        let duplicate = try await repository.duplicate(id: id)
        selectedNoteID = duplicate.id
        await reloadImmediately()
        return duplicate
    }

    func selectBrowseView(_ view: BrowseView) async {
        guard browseView != view else {
            await reloadImmediately()
            return
        }
        browseView = view
        await reloadImmediately()
    }

    func keepNote(id: UUID) async throws {
        _ = try await repository.keep(id: id)
        await reloadImmediately()
    }

    /// Remembers only this note's id and refills the visible five. The thought stays in Home.
    func dismissReturnNote(id: UUID) async {
        returnStore.dismiss(noteID: id)
        await reloadImmediately()
    }

    /// Hides the weekly look on this Mac. The Command Palette can show it again. There is no Settings row.
    func hideReturnSection() {
        returnStore.hideSection()
        returnSectionHidden = true
        returnNotes = []
    }

    func unkeepNote(id: UUID) async throws {
        _ = try await repository.unkeep(id: id)
        await reloadImmediately()
    }

    func formattedTimestamp(for note: Note) -> String {
        HomeNoteTimestampFormatter.format(HomeLifecycleGrouping.date(of: note), calendar: calendar, now: now)
    }

    /// The weekly section is ordered by creation, so its time is the creation time.
    func formattedReturnTimestamp(for note: Note) -> String {
        HomeNoteTimestampFormatter.format(note.createdAt, calendar: calendar, now: now)
    }

    private var normalizedSearchQuery: String {
        searchQuery.precomposedStringWithCanonicalMapping
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func performReload() async {
        now = clock()
        isLoading = true
        loadErrorMessage = nil
        let query = normalizedSearchQuery
        let scope = browseView.scope

        do {
            if query.isEmpty {
                let notes = try await repository.fetchAllNonDeleted(scope: scope)
                let meetings = await loadMeetingInfo(for: notes)
                guard !Task.isCancelled, normalizedSearchQuery == query, browseView.scope == scope else { return }
                meetingInfo = meetings
                transcriptSnippets = [:]
                browseGroups = HomeLifecycleGrouping.browseGroups(
                    from: notes,
                    calendar: calendar,
                    now: now
                )
                searchResults = []
                hasMoreSearchResults = false
                if browseView == .thoughts {
                    refreshHistoryHint()
                } else {
                    showsHistoryHint = false
                }
            } else {
                let results = try await repository.search(query, limit: Self.searchResultLimit + 1, scope: scope)
                let page = Array(results.prefix(Self.searchResultLimit))
                let meetings = await loadMeetingInfo(for: page)
                let snippets = await loadTranscriptSnippets(for: page, matching: query)
                guard !Task.isCancelled, normalizedSearchQuery == query, browseView.scope == scope else { return }
                meetingInfo = meetings
                transcriptSnippets = snippets
                hasMoreSearchResults = results.count > Self.searchResultLimit
                searchResults = Array(results.prefix(Self.searchResultLimit))
                browseGroups = []
            }

            guard !Task.isCancelled, normalizedSearchQuery == query, browseView.scope == scope else { return }
            await loadReturnNotes(searching: !query.isEmpty)
            guard !Task.isCancelled, normalizedSearchQuery == query, browseView.scope == scope else { return }
            reconcileSelection()
            isLoading = false
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled else { return }
            browseGroups = []
            searchResults = []
            returnNotes = []
            selectedNoteID = nil
            loadErrorMessage = String(localized: "Couldn't load notes.")
            isLoading = false
        }
    }

    /// The weekly look is optional. It is skipped while searching, in Dictation History, and when hidden,
    /// and a failure here only hides it; it never fails Home.
    private func loadReturnNotes(searching: Bool) async {
        returnSectionHidden = returnStore.isSectionHidden
        guard !searching, browseView == .thoughts, !returnSectionHidden else {
            returnNotes = []
            return
        }
        let cutoff = now.addingTimeInterval(-HomeReturnSelection.minimumAge)
        let dismissed = returnStore.dismissedNoteIDs()
        do {
            let candidates = try await repository.fetchUnkeptCreatedBefore(
                cutoff,
                excluding: dismissed,
                limit: HomeReturnSelection.visibleLimit
            )
            guard !Task.isCancelled else { return }
            let selected = HomeReturnSelection.select(from: candidates, dismissedIDs: dismissed, now: now)
            // Older meetings can be outside the search or browse page loaded above.
            let meetings = await loadMeetingInfo(for: selected.filter { meetingInfo[$0.id] == nil })
            guard !Task.isCancelled else { return }
            meetingInfo.merge(meetings) { _, new in new }
            returnNotes = selected
        } catch {
            returnNotes = []
        }
    }

    /// Optional decoration: a failure leaves rows without meeting details and never fails Home.
    private func loadMeetingInfo(for notes: [Note]) async -> [UUID: MeetingRowInfo] {
        let ids = notes.filter { $0.origin == .meeting }.map(\.id)
        guard !ids.isEmpty else { return [:] }
        return (try? await repository.fetchMeetingRowInfo(noteIDs: ids)) ?? [:]
    }

    private func loadTranscriptSnippets(for notes: [Note], matching query: String) async -> [UUID: String] {
        let ids = notes.filter { $0.origin == .meeting }.map(\.id)
        guard !ids.isEmpty else { return [:] }
        return (try? await repository.searchMeetingSnippets(for: ids, matching: query)) ?? [:]
    }

    private func refreshHistoryHint() {
        showsHistoryHint = FeatureDiscoveryPolicy.shouldShowHistoryHint(
            noteCount: noteCount,
            homeVisitCount: discoveryStore.homeVisitCount,
            dismissed: discoveryStore.historyHintDismissed
        )
    }

    private func reconcileSelection() {
        let notes = displayedNotes
        guard !notes.isEmpty else {
            selectedNoteID = nil
            keyboardRangeIDs.removeAll()
            selectedNoteIDs = []
            selectionAnchorID = nil
            isSelectionMode = false
            return
        }

        // Multi-selection follows reloads; drop notes that are no longer visible.
        let visible = Set(notes.map(\.id))
        keyboardRangeIDs.formIntersection(visible)
        let pruned = selectedNoteIDs.intersection(visible)
        if pruned != selectedNoteIDs {
            selectedNoteIDs = pruned
            if pruned.isEmpty { selectionAnchorID = nil }
        }
        if let anchor = selectionAnchorID, !visible.contains(anchor) {
            selectionAnchorID = pruned.isEmpty ? nil : notes.first { pruned.contains($0.id) }?.id
        }

        if let selectedNoteID, notes.contains(where: { $0.id == selectedNoteID }) {
            return
        }

        selectedNoteID = notes.first?.id
    }

    private func recordDiscardUndoRegistration(id: UUID, _ registration: DiscardUndoRegistration, limit: Int = maxDiscardUndoRegistrations) {
        discardUndoRegistrations[id] = registration
        discardUndoOrder.removeAll { $0 == id }
        discardUndoOrder.append(id)
        while discardUndoOrder.count > limit {
            let evicted = discardUndoOrder.removeFirst()
            discardUndoRegistrations.removeValue(forKey: evicted)?.invalidate()
        }
    }

    @discardableResult
    private func removeDiscardUndoRegistration(for id: UUID) -> DiscardUndoRegistration? {
        discardUndoOrder.removeAll { $0 == id }
        return discardUndoRegistrations.removeValue(forKey: id)
    }
}
