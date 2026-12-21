import RascCore
import Observation
import SwiftUI

#if DEBUG
import OSLog
#endif

@MainActor
@Observable
final class ScratchpadSession {
    private enum RefinementRejectionReason: String {
        case providerError = "provider_error"
        case staleResult = "stale_result"
        case cancelled
        case runawayExpansion = "runaway_expansion"
        case contextLeak = "context_leak"
        case selectionDuplicateContextLeak = "selectionDuplicateContextLeak"
        case invalidReplacement = "invalid_replacement"
        case unavailable
        case noChange = "no_change"
    }

    enum Surface: Equatable {
        case editor
        case search
        case commandPalette
        case refining
        case refinementPreview
        case message
    }

    /// Which slice of a refinement the preview is showing. Lives here (not on the
    /// view) so the panel's key-event interception can drive it without depending
    /// on SwiftUI focus, which never engages while the scratchpad is shown.
    enum RefinePreviewMode: String, CaseIterable, Identifiable, Sendable {
        case suggested = "Suggested"
        case changes = "Changes"
        case original = "Original"

        var id: String { rawValue }

        /// Steps one position within the Suggested → Changes → Original order,
        /// clamped at the boundaries; it never wraps.
        func stepped(by offset: Int) -> RefinePreviewMode {
            let ordered = Self.allCases
            guard let index = ordered.firstIndex(of: self) else { return self }
            let next = min(max(index + offset, 0), ordered.count - 1)
            return ordered[next]
        }
    }

    enum CompletionFailure: Equatable {
        case keep, unkeep, discard, copy, share
        var text: String {
            switch self {
            case .keep: "Couldn't keep this thought. Your text is still here."
            case .unkeep: "Couldn't unkeep this thought. Try again."
            case .discard: "Couldn't discard this thought. It is still available."
            case .copy: "Couldn't prepare this thought for copying. Try again."
            case .share: "Couldn't prepare this thought for sharing. Try again."
            }
        }
        var command: PaletteCommand {
            switch self {
            case .keep: .keep
            case .unkeep: .unkeep
            case .discard: .discardNote
            case .copy: .copyNote
            case .share: .shareNote
            }
        }
    }

    enum ThoughtCompletionOutcome: Equatable {
        case keptShouldHide
        case none
    }

    /// Keyboard gate for executing the selected palette command.
    enum PaletteSelectionGate: Equatable {
        case allowed
        /// Destructive command reached via filtering — press Return again to confirm.
        case requiresConfirmation
    }

    var text = "" {
        didSet {
            guard text != oldValue else { return }
            contentRevision &+= 1
            onTextDidChange?(text)
            if isApplyingAcceptedRefinement { return }
            completionFailure = nil
            if activeRefinementID != nil {
                cancelRefinement()
            } else if surface == .message {
                clearMessage(returnToEditor: true)
            }
        }
    }
    private(set) var document: NoteDocument?
    private var persistedDocument: NoteDocument?
    private var documentWriteTask: Task<Void, Error>?
    private var pendingImageImport: Task<Int?, Error>?
    private var pendingImageImportID: UUID?
    private(set) var contentRevision = 0
    private(set) var surface = Surface.editor {
        didSet {
            guard oldValue != surface else { return }
            onSurfaceDidChange?(surface)
        }
    }

    /// Which slice of the refinement preview is showing. Owned here (not by the
    /// view) so the panel's key-event interception can drive it without depending
    /// on SwiftUI focus, which never engages while the scratchpad is shown.
    var previewMode: RefinePreviewMode = .suggested

    func cyclePreviewMode(by offset: Int) {
        previewMode = previewMode.stepped(by: offset)
    }

    var scratchpadGuidance = OnboardingScratchpadGuidance.inactive
    /// Optional Meeting Notes controller attached when the Debug flag is enabled (nil in Release).
    var meetingController: (any MeetingSessionControlling)?
    /// Optional post-call meeting metadata/transcript attached when viewing a saved meeting Thought.
    var activeMeetingPostCallInfo: MeetingPostCallInfo?
    /// Clean hook for W5's `MeetingShapeService` (macOS 26+). When nil, Shape Meeting stays hidden.
    var onShapeMeeting: (@MainActor (UUID?) -> Void)?
    /// Notifies the host when the displayed note identity changes (e.g., to attach post-call meeting metadata).
    var onActiveNoteChanged: (@MainActor (Note?) -> Void)?
    var currentNoteID: UUID? { noteID }
    var currentNoteOrigin: Note.Origin? { activeNoteOrigin }
    var onTextDidChange: ((String) -> Void)?
    var onSurfaceDidChange: ((Surface) -> Void)?
    var onMessageDidShow: ((RefinementMessage?) -> Void)?
    /// Fired when the search surface refreshes its results; drives transient panel sizing.
    var onSearchResultsDidChange: ((Int) -> Void)?
    /// Fired when the palette refreshes its filtered commands; drives transient panel sizing.
    var onPaletteResultsDidChange: ((Int) -> Void)?

    var surfaceDiagnosticLabel: String {
        switch surface {
        case .editor: "editor"
        case .search: "search"
        case .commandPalette: "command_palette"
        case .refining: "refining"
        case .refinementPreview: "refinement_preview"
        case .message: "message"
        }
    }
    var searchQuery = ""
    private(set) var searchResults: [Note] = []
    private(set) var hasMoreSearchResults = false
    private(set) var lastDiscard: NoteDiscardReceipt?
    private static let maxDiscardUndoRegistrations = 50
    private var discardUndoRegistrations: [UUID: DiscardUndoRegistration] = [:]
    private var discardUndoOrder: [UUID] = []
    private(set) var selectedSearchIndex = 0
    private(set) var focusRequest = 0
    private(set) var searchFocusRequest = 0
    private(set) var settingsPresentationRequest = 0
    private(set) var filteredCommands: [PaletteCommand] = PaletteCommand.availableCommands(
        isKept: false,
        hasPersistableContent: false,
        canPerformCompletion: true
    )
    private(set) var selectedCommandIndex = 0
    /// True only after the user deliberately moves the palette selection (arrows or pointer).
    /// Auto-selection after filtering doesn't count and gates destructive commands.
    private(set) var selectionWasDeliberate = false
    /// Set when a destructive command reached without deliberate selection asks for an explicit confirmation.
    private(set) var destructiveConfirmationRequested = false
    var commandPaletteQuery = "" {
        didSet {
            guard commandPaletteQuery != oldValue else { return }
            refreshPaletteCommands()
            selectedCommandIndex = 0
            selectionWasDeliberate = false
            destructiveConfirmationRequested = false
        }
    }
    private(set) var commandPaletteKeyFocusRequest = 0
    private(set) var saveErrorMessage: String?
    private(set) var discardRestoreErrorMessage: String?
    private(set) var completionFailure: CompletionFailure?
    private(set) var searchErrorMessage: String?
    private(set) var activeNoteKeptAt: Date?
    private(set) var activeNoteOrigin: Note.Origin?
    private(set) var transientFeedback: String?
    private(set) var activeRefinementRequest: RefinementRequest?
    private(set) var refinementPreview: RefinementPreview?
    private(set) var message: RefinementMessage?
    private(set) var editorSelection: Range<String.Index>?
    private var editorCaretUTF16Offset: Int?
    private var editorHasMultipleSelections = false

    private let repository: NoteRepository
    private let refinementProvider: (any RefinementProvider)?
    private let activeNoteStore: ActiveNoteStore
    private let languageSettings: RefineLanguageSettingsStore
    private let includesVoiceCapture: @MainActor () -> Bool
    private let returnSectionHidden: @MainActor () -> Bool
    private var noteID: UUID?
    /// Changes whenever the displayed scratch stops being the one a save was started for.
    private var sessionEpoch = 0
    var editorEpoch: Int { sessionEpoch }
    private(set) var editorIdentity = 0
    private var autosaveTask: Task<Void, Never>?
    private var searchTask: Task<Void, Never>?
    private var refinementTask: Task<Void, Never>?
    private var acceptanceTask: Task<Void, Error>?
    private var messageTask: Task<Void, Never>?
    private var feedbackTask: Task<Void, Never>?
    private var discardBannerTask: Task<Void, Never>?
    private var activeRefinementID: UUID?
    private var isApplyingAcceptedRefinement = false
    private var commandPaletteCompletionEligible = false
    private var inFlightNoteCreate: InFlightNoteCreate?
    private var lastPersistedPlainRevision = 0
    private var isLoadFailure = false
    #if DEBUG
    private var persistEntryProbe: (@MainActor (String) -> Void)?
    private var persistExitProbe: (@MainActor (String) -> Void)?

    func setPersistProbesForTesting(
        onEntry: (@MainActor (String) -> Void)? = nil,
        onExit: (@MainActor (String) -> Void)? = nil
    ) {
        persistEntryProbe = onEntry
        persistExitProbe = onExit
    }
    #endif

    #if DEBUG
    private static let refinementLogger = Logger(
        subsystem: "com.rasc.app",
        category: "Refinement"
    )
    #endif

    init(
        repository: NoteRepository,
        refinementProvider: (any RefinementProvider)? = nil,
        userDefaults: UserDefaults = .standard,
        languageSettings: RefineLanguageSettingsStore? = nil,
        includesVoiceCapture: @escaping @MainActor () -> Bool = { VoiceCapture.shared.enabled },
        isReturnSectionHidden: (@MainActor () -> Bool)? = nil
    ) {
        self.repository = repository
        self.refinementProvider = refinementProvider
        activeNoteStore = ActiveNoteStore(userDefaults: userDefaults)
        self.languageSettings = languageSettings ?? RefineLanguageSettingsStore(userDefaults: userDefaults)
        self.includesVoiceCapture = includesVoiceCapture
        self.returnSectionHidden = isReturnSectionHidden ?? {
            HomeReturnStore(userDefaults: userDefaults).isSectionHidden
        }
    }

    func requestEditorFocus() {
        focusRequest &+= 1
    }

    func requestSearchFocus() {
        searchFocusRequest &+= 1
    }

    func requestCommandPaletteKeyFocus() {
        commandPaletteKeyFocusRequest &+= 1
    }

    func requestSettingsPresentation() {
        settingsPresentationRequest &+= 1
    }

    func markLoadFailed() {
        isLoadFailure = true
        saveErrorMessage = "Couldn't load local notes."
    }

    func markStructuredContentUnavailable() {
        isLoadFailure = true
        saveErrorMessage = "Couldn't open this thought safely. It remains saved in Home."
    }

    func reportImageImportFailure(_ message: String) {
        showTransientFeedback(message, duration: .seconds(3))
    }

    func reportInterruptedVoiceCapture() {
        showTransientFeedback("Recording ended early.", duration: .seconds(3))
    }

    func reportImageCopy(_ document: NoteDocument) {
        let imageCount = document.parts.filter { if case .image = $0 { true } else { false } }.count
        let imageOnly = imageCount == 1 && document.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        showTransientFeedback(imageOnly ? "Image copied." : "Copied with images. Paste into a rich-text app.", duration: .seconds(3))
    }

    func reportCompletionFailure(_ failure: CompletionFailure) { completionFailure = failure }
    func dismissCompletionFailure() {
        completionFailure = nil
        requestEditorFocus()
    }
    func dismissSaveError() {
        saveErrorMessage = nil
        requestEditorFocus()
    }
    func dismissDiscardRestoreError() {
        discardRestoreErrorMessage = nil
        requestEditorFocus()
    }
    func dismissLastDiscard() {
        discardBannerTask?.cancel()
        discardBannerTask = nil
        lastDiscard = nil
        requestEditorFocus()
    }

    var hasPersistableContent: Bool {
        document?.hasImages == true || !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// A meeting with a transcript is worth keeping even when nothing was typed.
    var hasMeetingTranscript: Bool {
        guard let noteID, let info = activeMeetingPostCallInfo else { return false }
        return info.noteID == noteID && info.hasTranscript
    }

    var isActiveNoteKept: Bool {
        activeNoteKeptAt != nil
    }

    var canPerformThoughtCompletion: Bool {
        guard acceptanceTask == nil else { return false }
        switch surface {
        case .editor, .message:
            return true
        case .commandPalette:
            return commandPaletteCompletionEligible
        case .search, .refining, .refinementPreview:
            return false
        }
    }

    func restore() async throws {
        try await acceptanceTask?.value
        let pendingAutosave = autosaveTask
        autosaveTask = nil
        pendingAutosave?.cancel()
        await pendingAutosave?.value
        cancelRefinement()
        clearMessage(returnToEditor: false)
        editorSelection = nil
        editorHasMultipleSelections = false
        resetSearchState()

        if !activeNoteStore.hasEstablishedState {
            if let note = try await repository.fetchMostRecent() {
                try await adoptDisplayedNote(note)
            } else {
                clearDisplayedIdentity()
                text = ""
            }
            return
        }

        guard let activeNoteID = activeNoteStore.noteID else {
            clearDisplayedIdentity()
            text = ""
            return
        }

        guard let note = try await repository.fetch(id: activeNoteID) else {
            clearDisplayedIdentity()
            text = ""
            return
        }

        try await adoptDisplayedNote(note)
    }

    func keepActiveNote() async throws -> ThoughtCompletionOutcome {
        guard canPerformThoughtCompletion, !isActiveNoteKept else { return .none }
        try await prepareForThoughtCompletionAction()
        guard hasPersistableContent || hasMeetingTranscript, let noteID else { return .none }

        _ = try await repository.keep(id: noteID)
        clearActiveScratchSession()
        showTransientFeedback("Kept")
        return .keptShouldHide
    }

    func unkeepActiveNote() async throws {
        guard canPerformThoughtCompletion, isActiveNoteKept, let noteID else { return }
        try await prepareForThoughtCompletionAction()

        let note = try await repository.unkeep(id: noteID)
        activeNoteKeptAt = note.keptAt
        showTransientFeedback("Unkept")
    }

    func copyActiveNoteText() async throws -> String? {
        guard canPerformThoughtCompletion else { return nil }
        try await prepareForThoughtCompletionAction()
        guard hasPersistableContent else { return nil }
        guard document?.hasImages != true else { throw NoteRepository.PersistenceError.structuredContentRequiresDocument }
        return text
    }

    func documentForHandoff() async throws -> NoteDocument? {
        guard canPerformThoughtCompletion else { return nil }
        try await prepareForThoughtCompletionAction()
        guard hasPersistableContent else { return nil }
        return document ?? NoteDocument(parts: [.text(text)])
    }

    func activeThoughtForExport() async throws -> UUID? {
        guard canPerformThoughtCompletion, hasPersistableContent || hasMeetingTranscript || pendingImageImport != nil else { return nil }
        let epoch = sessionEpoch
        try await prepareForThoughtCompletionAction()
        guard epoch == sessionEpoch else { throw NoteExportError.thoughtChanged }
        return noteID
    }

    func flushForExport(_ scope: NoteExportScope) async throws {
        switch scope {
        case .kept:
            if isActiveNoteKept { try await flush() }
        case .all:
            try await flush()
        case let .selected(ids):
            if noteID == nil, inFlightNoteCreate != nil || documentWriteTask != nil {
                try await flush()
            }
            if let noteID, ids.contains(noteID) { try await flushIfActiveNote(id: noteID) }
        }
    }

    func discardActiveNote(undoManager: UndoManager? = nil) async throws {
        guard canPerformThoughtCompletion else { return }
        try await prepareForThoughtCompletionAction()

        if let noteID {
            let receipt = try await repository.delete(id: noteID)
            lastDiscard = receipt
            if let receipt {
                scheduleDiscardBannerDismiss(for: receipt)
                if let undoManager {
                    let registration = DiscardUndoRegistration(manager: undoManager) { [weak self] in
                        Task { await self?.undoDiscard(receipt) }
                    }
                    recordDiscardUndoRegistration(id: receipt.id, registration)
                    registration.register()
                }
            }
        }
        clearActiveScratchSession()
        showTransientFeedback("Discarded")
    }

    func undoDiscard(_ receipt: NoteDiscardReceipt? = nil) async {
        guard let receipt = receipt ?? lastDiscard else { return }
        do {
            let restored = try await repository.restoreDiscard(receipt)
            guard let editable = try await repository.fetchEditable(id: restored.id) else {
                throw NoteRepository.PersistenceError.staleContent
            }
            if noteID == nil, !hasPersistableContent {
                adoptDisplayedNote(editable.note, document: editable.document)
                requestEditorFocus()
            }
            discardUndoRegistrations.removeValue(forKey: receipt.id)?.invalidate()
            discardUndoOrder.removeAll { $0 == receipt.id }
            if lastDiscard == receipt {
                discardBannerTask?.cancel()
                discardBannerTask = nil
                lastDiscard = nil
            }
            saveErrorMessage = nil
            discardRestoreErrorMessage = nil
            showTransientFeedback("Restored. Available in Home.")
        } catch {
            discardRestoreErrorMessage = "Couldn't restore this thought."
        }
    }

    func retrySave() async {
        if isLoadFailure {
            do {
                try await restore()
                isLoadFailure = false
                saveErrorMessage = nil
            } catch NoteRepository.PersistenceError.structuredContentRequiresDocument {
                markStructuredContentUnavailable()
            } catch {
                markLoadFailed()
            }
            return
        }
        do { try await flush() }
        catch { saveErrorMessage = "Couldn't save locally. Your text is still here. Try again." }
    }

    func dismissRefinementMessage() {
        clearMessage(returnToEditor: true)
        requestEditorFocus()
    }

    func abandonActiveNoteIfMatching(id: UUID) async {
        guard noteID == id else { return }

        try? await acceptanceTask?.value
        autosaveTask?.cancel()
        await autosaveTask?.value
        autosaveTask = nil
        cancelRefinement()
        clearMessage(returnToEditor: false)
        clearActiveScratchSession()
    }

    func refreshActiveNoteIfMatching(id: UUID) async {
        guard noteID == id else { return }
        guard let note = try? await repository.fetch(id: id) else { return }
        activeNoteKeptAt = note.keptAt
    }

    func scheduleAutosave() {
        let previousAutosave = autosaveTask
        previousAutosave?.cancel()
        let snapshot = text
        let documentSnapshot = document

        autosaveTask = Task { [weak self] in
            await previousAutosave?.value

            do {
                try await Task.sleep(for: .milliseconds(200))
                guard !Task.isCancelled else { return }
                if let documentSnapshot {
                    try await self?.persistDocument(documentSnapshot)
                } else {
                    try await self?.persist(snapshot)
                }
            } catch is CancellationError {
                return
            } catch {
                self?.saveErrorMessage = "Couldn't save locally."
            }
        }
    }

    /// Home must duplicate a stable snapshot, including a paste still being imported.
    func flushIfActiveNote(id: UUID) async throws {
        // A newly created row may become visible in Home before its ID is
        // published back to the scratchpad session.
        if noteID == nil, inFlightNoteCreate != nil || documentWriteTask != nil {
            try await flush()
        }
        while noteID == id {
            let epoch = sessionEpoch
            let revision = contentRevision
            try await flush()
            guard noteID == id, sessionEpoch == epoch else { return }
            if contentRevision == revision { return }
        }
    }

    func flush() async throws {
        if let pendingImageImport, try await pendingImageImport.value == nil {
            reportImageImportFailure("The thought changed. Paste the image again.")
            throw NoteImageImport.ImportError.thoughtChanged
        }
        try await flushCurrentContent()
    }

    func flushForTermination() async throws {
        if let pendingImageImport {
            _ = try? await pendingImageImport.value
            self.pendingImageImport = nil
        }
        try await flushCurrentContent()
    }

    private func flushCurrentContent() async throws {
        try await acceptanceTask?.value

        let pendingAutosave = autosaveTask
        autosaveTask = nil
        pendingAutosave?.cancel()
        await pendingAutosave?.value

        do {
            if let document { try await persistDocument(document) }
            else { try await persist(text) }
        } catch {
            saveErrorMessage = "Couldn't save locally."
            throw error
        }
    }

    func startNewScratch() async throws {
        dismissTransientSurfaces(except: nil)
        editorSelection = nil
        editorHasMultipleSelections = false
        try await flush()
        resetSearchState()
        resetCommandPaletteState()
        clearDisplayedIdentity()
        text = ""
        requestEditorFocus()
    }

    func openSearch(query: String = "") async throws {
        try await acceptanceTask?.value
        dismissTransientSurfaces(except: .search)
        completionFailure = nil
        searchTask?.cancel()
        searchTask = nil
        surface = .search
        searchQuery = query
        searchErrorMessage = nil
        searchFocusRequest &+= 1

        do {
            try await refreshSearch()
        } catch {
            searchResults = []
            selectedSearchIndex = 0
            searchErrorMessage = "Couldn't search local notes."
            throw error
        }
    }

    func scheduleSearch() {
        searchTask?.cancel()
        let query = searchQuery
        searchErrorMessage = nil

        searchTask = Task { [weak self] in
            guard let self else { return }

            do {
                try await Task.sleep(for: .milliseconds(75))
                guard !Task.isCancelled,
                      surface == .search,
                      searchQuery == query
                else {
                    return
                }

                let startedAt = ContinuousClock.now
                let results = try await repository.search(query, limit: 13, scope: searchScope(for: query))
                let elapsed = ContinuousClock.now - startedAt
                let durationMs = Int(elapsed.components.seconds * 1_000 + elapsed.components.attoseconds / 1_000_000_000_000_000)
                guard !Task.isCancelled,
                      surface == .search,
                      searchQuery == query
                else {
                    return
                }
                applySearchResults(results)
                AppDiagnostics.searchCompleted(
                    queryLength: query.count,
                    resultCount: results.count,
                    durationMs: max(durationMs, 0)
                )
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled, surface == .search, searchQuery == query else { return }
                searchErrorMessage = "Couldn't search local notes."
            }
        }
    }

    func refreshSearch() async throws {
        let query = searchQuery
        let results = try await repository.search(query, limit: 13, scope: searchScope(for: query))
        guard surface == .search, searchQuery == query else { return }
        applySearchResults(results)
    }

    private func searchScope(for query: String) -> NoteBrowseScope {
        query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? .thoughts : .all
    }

    func moveSearchSelection(by offset: Int) {
        guard !searchResults.isEmpty else {
            selectedSearchIndex = 0
            return
        }

        selectedSearchIndex = min(
            max(selectedSearchIndex + offset, 0),
            searchResults.count - 1
        )
    }

    func selectSearchResult(at index: Int) {
        guard searchResults.indices.contains(index) else { return }
        selectedSearchIndex = index
    }

    @discardableResult
    func openSelectedSearchResult() async throws -> Bool {
        guard surface == .search,
              searchResults.indices.contains(selectedSearchIndex)
        else {
            return false
        }

        return try await openNote(id: searchResults[selectedSearchIndex].id, fromSearchQuery: searchQuery)
    }

    @discardableResult
    func openNote(id: UUID, canOpen: () -> Bool = { true }) async throws -> Bool {
        try await openNote(id: id, fromSearchQuery: nil, canOpen: canOpen)
    }

    @discardableResult
    private func openNote(id: UUID, fromSearchQuery: String?, canOpen: () -> Bool = { true }) async throws -> Bool {
        if fromSearchQuery != nil {
            guard surface == .search else { return false }
        } else {
            dismissTransientSurfaces(except: nil)
        }

        cancelRefinement()
        let openingEpoch = sessionEpoch
        let startingRevision = contentRevision
        if let pendingImageImport {
            let inserted = try await pendingImageImport.value
            let expectedRevision = inserted == nil ? startingRevision : startingRevision &+ 1
            guard sessionEpoch == openingEpoch, contentRevision == expectedRevision else { return false }
        }
        let openingRevision = contentRevision
        try await flush()
        guard sessionEpoch == openingEpoch, contentRevision == openingRevision else { return false }

        if let fromSearchQuery {
            guard surface == .search, searchQuery == fromSearchQuery else { return false }
        }

        guard let selected = try await repository.fetchEditable(id: id) else {
            if fromSearchQuery != nil {
                try await refreshSearch()
            }
            return false
        }

        if let fromSearchQuery {
            guard surface == .search, searchQuery == fromSearchQuery else { return false }
        }

        guard sessionEpoch == openingEpoch, contentRevision == openingRevision, canOpen() else { return false }
        editorSelection = nil
        editorHasMultipleSelections = false
        adoptDisplayedNote(selected.note, document: selected.document)
        resetSearchState()
        surface = .editor
        requestEditorFocus()
        return true
    }

    func closeSearch() {
        guard surface == .search else { return }
        resetSearchState()
        requestEditorFocus()
    }

    func openCommandPalette() {
        guard acceptanceTask == nil, surface != .refinementPreview else { return }
        completionFailure = nil
        commandPaletteCompletionEligible = surface == .editor || surface == .message
        dismissTransientSurfaces(except: .commandPalette)
        surface = .commandPalette
        commandPaletteQuery = ""
        refreshPaletteCommands()
        selectedCommandIndex = 0
        selectionWasDeliberate = false
        destructiveConfirmationRequested = false
        requestCommandPaletteKeyFocus()
    }

    func insertCommandPaletteText(_ text: String) {
        guard surface == .commandPalette, !text.isEmpty else { return }
        commandPaletteQuery += text
        refreshPaletteCommands()
        selectedCommandIndex = 0
    }

    func deleteCommandPaletteText() {
        guard surface == .commandPalette, !commandPaletteQuery.isEmpty else { return }
        commandPaletteQuery.removeLast()
        refreshPaletteCommands()
        selectedCommandIndex = 0
    }

    func refreshCommandsForShortcutChange() {
        guard surface == .commandPalette else { return }
        refreshPaletteCommands()
    }

    func closeCommandPalette() {
        guard surface == .commandPalette else { return }
        resetCommandPaletteState()
        requestEditorFocus()
    }

    func moveCommandSelection(by offset: Int) {
        guard !filteredCommands.isEmpty else {
            selectedCommandIndex = 0
            return
        }

        selectionWasDeliberate = true
        destructiveConfirmationRequested = false
        selectedCommandIndex = min(
            max(selectedCommandIndex + offset, 0),
            filteredCommands.count - 1
        )
    }

    func selectCommand(at index: Int) {
        guard filteredCommands.indices.contains(index) else { return }
        selectionWasDeliberate = true
        destructiveConfirmationRequested = false
        selectedCommandIndex = index
    }

    func selectedCommand() -> PaletteCommand? {
        guard filteredCommands.indices.contains(selectedCommandIndex) else { return nil }
        return filteredCommands[selectedCommandIndex]
    }

    private static let substantialNoteDiscardThreshold = 240

    var isSubstantialContentForDiscardConfirmation: Bool {
        document?.hasImages == true
            || text.trimmingCharacters(in: .whitespacesAndNewlines).count >= Self.substantialNoteDiscardThreshold
    }

    /// Keyboard gate: a destructive command reached by filtering — or on a substantial note —
    /// requires a deliberate second Return before it runs.
    @discardableResult
    func attemptSelectedCommandExecution() -> PaletteSelectionGate {
        guard let command = selectedCommand() else { return .allowed }

        if command == .discardNote && (!selectionWasDeliberate || isSubstantialContentForDiscardConfirmation) {
            if destructiveConfirmationRequested {
                destructiveConfirmationRequested = false
                return .allowed
            }
            destructiveConfirmationRequested = true
            return .requiresConfirmation
        }

        destructiveConfirmationRequested = false
        return .allowed
    }

    func updateEditorSelection(
        _ selection: Range<String.Index>?,
        hasMultipleSelections: Bool = false,
        caretUTF16Offset: Int? = nil
    ) {
        editorHasMultipleSelections = hasMultipleSelections
        editorCaretUTF16Offset = caretUTF16Offset
        editorSelection = NoteSnapshot(
            noteID: noteID ?? UUID(),
            revision: contentRevision,
            text: text,
            selection: selection
        ).selection
    }

    /// Inserts a formatted meeting quote (e.g., `> Others 12:04 — …`) below the caret's line or at the end of the note,
    /// preserving Undo, image attachments, and refocusing the editor so typing continues uninterrupted.
    func insertMeetingQuote(_ quote: String, undoManager: UndoManager? = nil) {
        let trimmed = quote.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        let before = text
        let beforeDocument = document
        // A quote never replaces or splits what was typed: it goes below the line holding the caret.
        let anchor: String.Index
        if let selection = editorSelection, selection.upperBound <= before.endIndex {
            anchor = selection.upperBound
        } else if let offset = editorCaretUTF16Offset,
                  let caret = Range(NSRange(location: offset, length: 0), in: before) {
            anchor = caret.lowerBound
        } else {
            anchor = before.endIndex
        }
        let lineEnd = before[anchor...].firstIndex(of: "\n") ?? before.endIndex
        let insertedRange = lineEnd..<lineEnd

        let prefix = before[..<insertedRange.lowerBound]
        let leading = prefix.isEmpty || prefix.hasSuffix("\n") ? "" : "\n"
        let trailing = before[lineEnd...].hasPrefix("\n") ? "" : "\n"
        let inserted = "\(leading)\(trimmed)\(trailing)"

        if let beforeDocument {
            let nsRange = NSRange(insertedRange, in: before)
            guard let insertion = try? beforeDocument.insertingDocument(
                NoteDocument(parts: [.text(inserted)]),
                replacing: nsRange
            ) else { return }
            if let undoManager {
                registerUndo(
                    with: undoManager,
                    restoring: beforeDocument.editorText,
                    inverse: insertion.document.editorText,
                    restoringDocument: beforeDocument,
                    inverseDocument: insertion.document,
                    actionName: "Insert Quote"
                )
            }
            replaceDocumentFromEditor(insertion.document)
            let visible = text
            let clampedUTF16 = min(insertion.caretUTF16Offset, visible.utf16.count)
            if let utf16Index = visible.utf16.index(visible.utf16.startIndex, offsetBy: clampedUTF16, limitedBy: visible.utf16.endIndex),
               let index = utf16Index.samePosition(in: visible) {
                editorSelection = index..<index
            }
        } else {
            var updated = before
            updated.replaceSubrange(insertedRange, with: inserted)
            let newCaretOffset = prefix.count + inserted.count
            if let undoManager {
                registerUndo(
                    with: undoManager,
                    restoring: before,
                    inverse: updated,
                    actionName: "Insert Quote"
                )
            }
            text = updated
            scheduleAutosave()
            if let index = text.index(text.startIndex, offsetBy: min(newCaretOffset, text.count), limitedBy: text.endIndex) {
                editorSelection = index..<index
            }
        }
        requestEditorFocus()
    }

    /// Launches W5's Shape Meeting hook (macOS 26+). Quiet no-op on earlier macOS or when unset.
    func shapeActiveMeeting() {
        guard MeetingShapeAvailability.isSupportedOnCurrentOS,
              let onShapeMeeting
        else { return }
        onShapeMeeting(activeMeetingPostCallInfo?.noteID ?? noteID)
    }

    /// Transitions the scratchpad into the refining state while **Shape Meeting** runs.
    /// Returns the captured snapshot token needed to safely present the preview if unchanged.
    func beginMeetingShape() -> (noteID: UUID, text: String, revision: Int, requestID: UUID)? {
        guard surface != .search, acceptanceTask == nil else { return nil }
        guard document?.hasImages != true else {
            showMessage(.containsImages)
            return nil
        }
        guard let noteID else { return nil }
        completionFailure = nil
        cancelRefinement()
        clearMessage(returnToEditor: false)
        let requestID = UUID()
        activeRefinementID = requestID
        surface = .refining
        return (noteID: noteID, text: text, revision: contentRevision, requestID: requestID)
    }

    /// Presents a guarded `MeetingShapeResult` inside the standard Refine preview so
    /// Accept / Use Original / Undo / `refinement_revisions` work identically.
    func presentMeetingShapeResult(
        _ result: RefinementResult,
        metadata: RefinementMetadata,
        for requestID: UUID,
        noteID targetNoteID: UUID,
        expectedText: String,
        expectedRevision: Int
    ) {
        guard activeRefinementID == requestID,
              noteID == targetNoteID,
              contentRevision == expectedRevision,
              text == expectedText
        else { return }

        switch result.decision {
        case .noChange:
            finishRefinement(with: .alreadyUseful)
        case .changed:
            let request = RefinementRequest(
                requestID: requestID,
                snapshot: NoteSnapshot(
                    noteID: targetNoteID,
                    revision: expectedRevision,
                    text: expectedText,
                    selection: nil
                ),
                languagePolicy: languageSettings.resolveEffectivePreference().effectivePolicy,
                instruction: nil
            )
            activeRefinementRequest = request
            refinementPreview = RefinementPreview(
                request: request,
                result: result,
                metadata: metadata
            )
            previewMode = .suggested
            surface = .refinementPreview
            refinementTask = nil
        }
    }

    /// Ends an in-flight Shape Meeting run with a plain-language message without modifying the note.
    func finishMeetingShape(requestID: UUID, message: String?) {
        guard activeRefinementID == requestID else { return }
        activeRefinementID = nil
        activeRefinementRequest = nil
        refinementPreview = nil
        refinementTask = nil
        if let message {
            showTransientFeedback(message, duration: .seconds(4))
        }
        if surface == .refining {
            surface = .editor
            requestEditorFocus()
        }
    }

    func startRefinement() {
        startRefinement(selection: editorSelection)
    }

    func startRefinement(selection: Range<String.Index>?) {
        guard surface != .search, acceptanceTask == nil else { return }

        // "refine <instruction>" typed in the Command Palette applies to this
        // request only; the query is cleared and nothing is remembered.
        var instruction: RefineInstruction?
        if surface == .commandPalette {
            instruction = paletteRefineInstruction
            resetCommandPaletteState()
        }
        completionFailure = nil
        cancelRefinement()
        clearMessage(returnToEditor: false)

        guard document?.hasImages != true else {
            showMessage(.containsImages)
            return
        }
        guard !editorHasMultipleSelections else {
            showMessage(.multipleSelection)
            return
        }

        let capturedText = text
        guard !capturedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            showMessage(.nothingToRefine)
            return
        }

        let requestID = UUID()
        let normalizedSelection = NoteSnapshot(
            noteID: UUID(),
            revision: contentRevision,
            text: capturedText,
            selection: selection
        ).selection
        let draft = PendingRefinement(
            requestID: requestID,
            revision: contentRevision,
            text: capturedText,
            selection: normalizedSelection,
            instruction: instruction
        )

        activeRefinementID = requestID
        surface = .refining
        refinementTask = Task { [weak self] in
            await self?.performRefinement(draft)
        }
    }

    @discardableResult
    func handleEscape() -> Bool {
        switch surface {
        case .commandPalette:
            if destructiveConfirmationRequested {
                destructiveConfirmationRequested = false
                return true
            }
            closeCommandPalette()
            return true
        case .search:
            closeSearch()
            return true
        case .refining, .refinementPreview:
            cancelRefinement()
            return true
        case .message:
            clearMessage(returnToEditor: true)
            requestEditorFocus()
            return true
        case .editor:
            if completionFailure != nil {
                dismissCompletionFailure()
                return true
            }
            if discardRestoreErrorMessage != nil {
                dismissDiscardRestoreError()
                return true
            }
            if lastDiscard != nil {
                dismissLastDiscard()
                return true
            }
            if saveErrorMessage != nil {
                dismissSaveError()
                return true
            }
            return false
        }
    }

    func cancelRefinement() {
        guard acceptanceTask == nil else { return }
        let wasRefining = surface == .refining || surface == .refinementPreview
        if wasRefining {
            logRefinementRejection(.cancelled)
        }
        activeRefinementID = nil
        activeRefinementRequest = nil
        refinementPreview = nil
        refinementTask?.cancel()
        refinementTask = nil
        if wasRefining {
            surface = .editor
            requestEditorFocus()
        }
    }

    func acceptRefinement(undoManager: UndoManager? = nil) async throws {
        if let acceptanceTask {
            try await acceptanceTask.value
            return
        }
        guard surface == .refinementPreview,
              let preview = refinementPreview,
              isCurrent(preview.request)
        else {
            return
        }

        let task = Task { [weak self] in
            guard let self else { return }
            defer { acceptanceTask = nil }
            try await commitRefinement(preview, undoManager: undoManager)
        }
        acceptanceTask = task
        try await task.value
    }

    private func commitRefinement(
        _ preview: RefinementPreview,
        undoManager: UndoManager?
    ) async throws {
        let beforeContent = preview.request.snapshot.text
        var afterContent = beforeContent
        let acceptedSelection: Range<String.Index>?
        if let selection = preview.request.snapshot.selection {
            let lowerOffset = beforeContent.distance(
                from: beforeContent.startIndex,
                to: selection.lowerBound
            )
            afterContent.replaceSubrange(selection, with: preview.result.text)
            let lowerBound = afterContent.index(afterContent.startIndex, offsetBy: lowerOffset)
            acceptedSelection = lowerBound..<afterContent.index(
                lowerBound,
                offsetBy: preview.result.text.count
            )
        } else {
            afterContent = preview.result.text
            acceptedSelection = nil
        }

        guard afterContent != beforeContent else {
            finishRefinement(with: .alreadyUseful)
            return
        }

        let pendingAutosave = autosaveTask
        autosaveTask = nil
        pendingAutosave?.cancel()
        await pendingAutosave?.value
        if let documentWriteTask { try await documentWriteTask.value }
        guard isCurrent(preview.request) else { return }

        do {
            _ = try await repository.acceptRefinement(
                noteID: preview.request.snapshot.noteID,
                beforeContent: beforeContent,
                afterContent: afterContent,
                metadata: preview.metadata
            )
        } catch {
            guard isCurrent(preview.request) else { return }
            finishRefinement(with: .couldNotSaveRefinement)
            throw error
        }

        guard isCurrent(preview.request) else { return }
        activeRefinementID = nil
        activeRefinementRequest = nil
        refinementPreview = nil
        refinementTask = nil
        if let undoManager {
            registerUndo(
                with: undoManager,
                restoring: beforeContent,
                inverse: afterContent
            )
        }
        isApplyingAcceptedRefinement = true
        if document != nil {
            let plain = NoteDocument(parts: [.text(afterContent)])
            document = plain
            persistedDocument = plain
        }
        text = afterContent
        isApplyingAcceptedRefinement = false
        editorSelection = acceptedSelection
        editorHasMultipleSelections = false
        surface = .editor
        requestEditorFocus()
    }

    private func registerUndo(
        with undoManager: UndoManager,
        restoring content: String,
        inverse: String,
        restoringDocument: NoteDocument? = nil,
        inverseDocument: NoteDocument? = nil,
        actionName: String = "Refine"
    ) {
        let identity = editorIdentity
        undoManager.registerUndo(withTarget: self) { session in
            guard session.editorIdentity == identity else { return }
            session.registerUndo(
                with: undoManager,
                restoring: inverse,
                inverse: content,
                restoringDocument: inverseDocument,
                inverseDocument: restoringDocument,
                actionName: actionName
            )
            if let restoringDocument {
                session.replaceDocumentFromEditor(restoringDocument)
            } else if session.document != nil {
                session.replaceDocumentFromEditor(NoteDocument(parts: [.text(content)]))
            } else {
                session.text = content
                session.scheduleAutosave()
            }
            session.requestEditorFocus()
        }
        undoManager.setActionName(actionName)
    }

    private func performRefinement(_ draft: PendingRefinement) async {
        let pendingAutosave = autosaveTask
        autosaveTask = nil
        pendingAutosave?.cancel()
        await pendingAutosave?.value

        guard isCurrent(draft) else {
            logRefinementRejection(Task.isCancelled ? .cancelled : .staleResult)
            return
        }

        do {
            do {
                if let document { try await persistDocument(document) }
                else { try await persist(draft.text) }
            } catch {
                guard isCurrent(draft), !Task.isCancelled else { return }
                activeRefinementID = nil
                activeRefinementRequest = nil
                refinementPreview = nil
                refinementTask = nil
                saveErrorMessage = "Couldn't save locally."
                return
            }
            guard isCurrent(draft), let noteID else {
                logRefinementRejection(Task.isCancelled ? .cancelled : .staleResult)
                return
            }

            let languagePolicy = languageSettings.resolveEffectivePreference().effectivePolicy
            let request = RefinementRequest(
                requestID: draft.requestID,
                snapshot: NoteSnapshot(
                    noteID: noteID,
                    revision: draft.revision,
                    text: draft.text,
                    selection: draft.selection
                ),
                languagePolicy: languagePolicy,
                instruction: draft.instruction
            )
            activeRefinementRequest = request

            if request.instruction == nil, RefinementPreflightPolicy.result(for: request) != nil {
                logRefinementRejection(.noChange)
                finishRefinement(with: .alreadyUseful)
                return
            }

            guard let refinementProvider else {
                logRefinementRejection(.unavailable)
                finishRefinement(with: .unavailable(.unsupportedEnvironment))
                return
            }

            let availability = await refinementProvider.availability(for: request)
            guard isCurrent(request), !Task.isCancelled else {
                logRefinementRejection(Task.isCancelled ? .cancelled : .staleResult)
                return
            }
            guard case .available = availability else {
                if case let .unavailable(reason) = availability {
                    logRefinementRejection(.unavailable)
                    finishRefinement(with: .unavailable(reason))
                }
                return
            }

            let providerResult = try await refinementProvider.refine(request)
            guard isCurrent(request), !Task.isCancelled else {
                logRefinementRejection(Task.isCancelled ? .cancelled : .staleResult)
                return
            }
            let result = RefinementFinalizer.finalize(providerResult, for: request)

            switch result.decision {
            case .noChange:
                logRefinementRejection(.noChange)
                finishRefinement(with: request.instruction == nil ? .alreadyUseful : .instructionNotApplied)
            case .changed:
                guard !result.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    rejectRefinementResult(request, reason: .invalidReplacement)
                    return
                }
                guard request.allowsChangedText(result.text) else {
                    rejectRefinementResult(request, reason: .runawayExpansion)
                    return
                }
                guard request.isReplacementOnly(result.text) else {
                    rejectRefinementResult(request, reason: .contextLeak)
                    return
                }
                guard !request.hasDuplicateContextLeak(result.text) else {
                    rejectRefinementResult(request, reason: .selectionDuplicateContextLeak)
                    return
                }
                guard result.text != request.inputText else {
                    logRefinementRejection(.noChange)
                    finishRefinement(with: request.instruction == nil ? .alreadyUseful : .instructionNotApplied)
                    return
                }
                refinementPreview = RefinementPreview(
                    request: request,
                    result: result,
                    metadata: refinementProvider.metadata
                )
                previewMode = .suggested
                surface = .refinementPreview
                refinementTask = nil
            }
        } catch is CancellationError {
            logRefinementRejection(.cancelled)
            return
        } catch let error as RefinementError {
            guard isCurrent(draft), !Task.isCancelled else {
                logRefinementRejection(Task.isCancelled ? .cancelled : .staleResult)
                return
            }
            switch error {
            case .contextTooLarge:
                logRefinementRejection(.providerError)
                finishRefinement(with: .contextTooLarge)
            case let .unavailable(reason):
                logRefinementRejection(.unavailable)
                finishRefinement(with: .unavailable(reason))
            case .unsupportedLanguage:
                logRefinementRejection(.providerError)
                finishRefinement(with: .unsupportedLanguage)
            case .invalidOutput, .providerFailure:
                logRefinementRejection(.providerError)
                finishRefinement(with: .couldNotRefine)
            }
        } catch {
            guard isCurrent(draft), !Task.isCancelled else {
                logRefinementRejection(Task.isCancelled ? .cancelled : .staleResult)
                return
            }
            logRefinementRejection(.providerError)
            finishRefinement(with: .couldNotRefine)
        }
    }

    private func isCurrent(_ draft: PendingRefinement) -> Bool {
        activeRefinementID == draft.requestID
            && contentRevision == draft.revision
            && text == draft.text
    }

    private func isCurrent(_ request: RefinementRequest) -> Bool {
        guard let noteID else { return false }
        return activeRefinementID == request.requestID
            && request.isCurrent(
                noteID: noteID,
                revision: contentRevision,
                requestID: request.requestID
            )
            && text == request.snapshot.text
    }

    private func finishRefinement(with message: RefinementMessage) {
        activeRefinementID = nil
        activeRefinementRequest = nil
        refinementPreview = nil
        refinementTask = nil
        showMessage(message)
    }

    private func rejectRefinementResult(
        _ request: RefinementRequest,
        reason: RefinementRejectionReason
    ) {
        logRefinementRejection(reason)
        finishRefinement(with: request.scope == .selection
            ? .couldNotSafelyRefineSelection
            : .couldNotRefine)
    }

    private func logRefinementRejection(_ reason: RefinementRejectionReason) {
        #if DEBUG
        Self.refinementLogger.debug("\(reason.rawValue, privacy: .public)")
        #endif
    }

    private func showMessage(_ message: RefinementMessage) {
        messageTask?.cancel()
        self.message = message
        surface = .message
        onMessageDidShow?(message)
        guard message.isTransient else { messageTask = nil; return }
        messageTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled, self?.message == message else { return }
            self?.clearMessage(returnToEditor: true)
        }
    }

    private func clearMessage(returnToEditor: Bool) {
        messageTask?.cancel()
        messageTask = nil
        message = nil
        if returnToEditor, surface == .message {
            surface = .editor
        }
    }

    private func persist(_ content: String) async throws {
        #if DEBUG
        persistEntryProbe?(content)
        defer { persistExitProbe?(content) }
        #endif
        let epoch = sessionEpoch
        let writeRevision = contentRevision
        if content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            if let noteID {
                guard writeRevision >= lastPersistedPlainRevision || text == content else { return }
                try await repository.update(id: noteID, content: content)
                lastPersistedPlainRevision = max(lastPersistedPlainRevision, writeRevision)
                guard sessionEpoch == epoch, self.noteID == noteID else { return }
                activeNoteStore.noteID = noteID
            } else if let flight = inFlightNoteCreate {
                let createdID: UUID
                do {
                    createdID = try await flight.task.value
                } catch {
                    if inFlightNoteCreate === flight {
                        inFlightNoteCreate = nil
                    }
                    throw error
                }
                if inFlightNoteCreate === flight {
                    inFlightNoteCreate = nil
                }
                guard sessionEpoch == epoch else { return }
                try await repository.update(id: createdID, content: content)
                lastPersistedPlainRevision = max(lastPersistedPlainRevision, writeRevision)
                guard sessionEpoch == epoch, self.noteID == nil || self.noteID == createdID else { return }
                noteID = createdID
                activeNoteStore.noteID = createdID
            } else {
                // No suspension before this write. A published identity has a non-nil
                // noteID, so this branch cannot clear an id that another save already exposed.
                guard sessionEpoch == epoch else { return }
                activeNoteStore.noteID = nil
            }
            isLoadFailure = false
            saveErrorMessage = nil
            return
        }

        if let noteID {
            guard writeRevision >= lastPersistedPlainRevision || text == content else { return }
            try await repository.update(id: noteID, content: content)
            lastPersistedPlainRevision = max(lastPersistedPlainRevision, writeRevision)
            guard sessionEpoch == epoch, self.noteID == noteID else { return }
            activeNoteStore.noteID = noteID
            isLoadFailure = false
            saveErrorMessage = nil
            return
        }

        let flight: InFlightNoteCreate
        if let inFlightNoteCreate {
            flight = inFlightNoteCreate
        } else {
            let contentToCreate = content
            let task = Task { [repository] in
                try await repository.createScratch(content: contentToCreate).id
            }
            flight = InFlightNoteCreate(task: task, content: contentToCreate)
            inFlightNoteCreate = flight
        }

        let createdID: UUID
        do {
            createdID = try await flight.task.value
        } catch {
            if inFlightNoteCreate === flight {
                inFlightNoteCreate = nil
            }
            throw error
        }
        if inFlightNoteCreate === flight {
            inFlightNoteCreate = nil
        }

        let shouldWrite = (content != flight.content || (sessionEpoch == epoch && text == content && writeRevision > lastPersistedPlainRevision))
        if shouldWrite && writeRevision >= lastPersistedPlainRevision {
            try await repository.update(id: createdID, content: content)
            lastPersistedPlainRevision = max(lastPersistedPlainRevision, writeRevision)
        }
        guard sessionEpoch == epoch, self.noteID == nil || self.noteID == createdID else { return }
        noteID = createdID
        activeNoteStore.noteID = createdID
        isLoadFailure = false
        saveErrorMessage = nil
    }

    func replaceDocumentFromEditor(_ value: NoteDocument) {
        guard document != value else { return }
        let oldText = text
        document = value
        text = value.editorText
        if text == oldText {
            contentRevision &+= 1
            cancelRefinement()
        }
        scheduleAutosave()
    }

    func beginImageImport(_ source: NoteImageImport.Source, selection: NSRange) -> Task<Int?, Error>? {
        beginImageImports([source], selection: selection)
    }

    func beginImageImports(_ sources: [NoteImageImport.Source], selection: NSRange) -> Task<Int?, Error>? {
        guard pendingImageImport == nil, !sources.isEmpty else { return nil }
        let id = UUID()
        let revision = contentRevision
        let epoch = sessionEpoch
        let task = Task { @MainActor [weak self] () throws -> Int? in
            guard let self else { return nil }
            defer {
                if self.pendingImageImportID == id {
                    self.pendingImageImport = nil
                    self.pendingImageImportID = nil
                }
            }
            if sources.count == 1, case let .documentPasteboard(name, type, count) = sources[0] {
                let fragment = try await NoteImageImport.loadDocument(name: name, type: type, changeCount: count)
                guard self.contentRevision == revision, self.sessionEpoch == epoch else { return nil }
                return try await self.insertDocument(fragment, selection: selection)
            }
            var images: [NoteDocument.Part] = []
            var importedBytes = 0
            let maximumImageBytes = 256 * 1024 * 1024
            for source in sources {
                let image = try await NoteImageImport.load(source)
                if case let .image(data, _) = image {
                    guard data.count <= maximumImageBytes - importedBytes else { throw NoteImageImport.ImportError.tooMuchContent }
                    importedBytes += data.count
                }
                images.append(image)
            }
            guard self.contentRevision == revision, self.sessionEpoch == epoch else { return nil }
            return try await self.insertImages(images, selection: selection)
        }
        pendingImageImportID = id
        pendingImageImport = task
        return task
    }

    func insertImage(_ part: NoteDocument.Part, selection: NSRange) async throws -> Int? {
        try await insertImages([part], selection: selection)
    }

    private func insertImages(_ images: [NoteDocument.Part], selection: NSRange) async throws -> Int? {
        let revision = contentRevision
        let epoch = sessionEpoch
        try await flushCurrentContent()
        guard contentRevision == revision, sessionEpoch == epoch else { return nil }
        let current = document ?? NoteDocument(parts: [.text(text)])
        var updated = current
        var replacement = selection
        var caret = selection.location
        for image in images {
            guard case let .image(data, typeIdentifier) = image else { return nil }
            let insertion = try updated.insertingImage(data: data, typeIdentifier: typeIdentifier, replacing: replacement)
            updated = insertion.document
            caret = insertion.caretUTF16Offset
            replacement = NSRange(location: caret, length: 0)
        }
        let maximumImageBytes = 256 * 1024 * 1024
        var total = 0
        for part in updated.parts {
            if case let .image(data, _) = part {
                guard data.count <= maximumImageBytes - total else { throw NoteImageImport.ImportError.tooMuchContent }
                total += data.count
            }
        }
        if document == nil { persistedDocument = noteID == nil ? nil : current }
        replaceDocumentFromEditor(updated)
        return caret
    }

    private func insertDocument(_ fragment: NoteDocument, selection: NSRange) async throws -> Int? {
        let revision = contentRevision
        let epoch = sessionEpoch
        try await flushCurrentContent()
        guard contentRevision == revision, sessionEpoch == epoch else { return nil }
        let current = document ?? NoteDocument(parts: [.text(text)])
        let insertion = try current.insertingDocument(fragment, replacing: selection)
        let maximumImageBytes = 256 * 1024 * 1024
        var total = 0
        for part in insertion.document.parts {
            if case let .image(data, _) = part {
                guard data.count <= maximumImageBytes - total else { throw NoteImageImport.ImportError.tooMuchContent }
                total += data.count
            }
        }
        if document == nil { persistedDocument = noteID == nil ? nil : current }
        replaceDocumentFromEditor(insertion.document)
        return insertion.caretUTF16Offset
    }

    private func persistDocument(_ snapshot: NoteDocument) async throws {
        let previous = documentWriteTask
        let epoch = sessionEpoch
        let task = Task { @MainActor [weak self] in
            if let previous { _ = try? await previous.value }
            guard let self, self.sessionEpoch == epoch else { return }
            if let id = self.noteID {
                guard let expected = self.persistedDocument else { throw NoteRepository.PersistenceError.staleContent }
                try await self.repository.update(id: id, document: snapshot, ifCurrent: expected)
                guard self.sessionEpoch == epoch, self.noteID == id else { return }
                self.persistedDocument = snapshot
                self.activeNoteStore.noteID = id
            } else {
                guard snapshot.hasImages || !snapshot.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
                let created = try await self.repository.createScratch(document: snapshot)
                guard self.sessionEpoch == epoch, self.noteID == nil else { return }
                self.noteID = created.id
                self.persistedDocument = snapshot
                self.activeNoteStore.noteID = created.id
            }
            self.isLoadFailure = false
            self.saveErrorMessage = nil
        }
        documentWriteTask = task
        try await task.value
    }

    private func adoptDisplayedNote(_ note: Note) async throws {
        guard let editable = try await repository.fetchEditable(id: note.id) else {
            throw NoteRepository.PersistenceError.staleContent
        }
        adoptDisplayedNote(editable.note, document: editable.document)
    }

    private func adoptDisplayedNote(_ note: Note, document: NoteDocument?) {
        if noteID != note.id { editorIdentity &+= 1 }
        sessionEpoch &+= 1
        isLoadFailure = false
        saveErrorMessage = nil
        discardRestoreErrorMessage = nil
        completionFailure = nil
        lastPersistedPlainRevision = 0
        noteID = note.id
        self.document = document
        persistedDocument = document
        documentWriteTask = nil
        text = document?.editorText ?? note.content
        activeNoteKeptAt = note.keptAt
        activeNoteOrigin = note.origin
        activeNoteStore.noteID = note.id
        if activeMeetingPostCallInfo?.noteID != note.id {
            activeMeetingPostCallInfo = nil
        }
        onActiveNoteChanged?(note)
    }

    private func clearDisplayedIdentity() {
        sessionEpoch &+= 1
        editorIdentity &+= 1
        isLoadFailure = false
        discardRestoreErrorMessage = nil
        completionFailure = nil
        lastPersistedPlainRevision = 0
        noteID = nil
        document = nil
        persistedDocument = nil
        documentWriteTask = nil
        activeNoteKeptAt = nil
        activeNoteOrigin = nil
        activeMeetingPostCallInfo = nil
        activeNoteStore.noteID = nil
        onActiveNoteChanged?(nil)
    }

    private func applySearchResults(_ results: [Note]) {
        hasMoreSearchResults = results.count > 12
        searchResults = Array(results.prefix(12))
        selectedSearchIndex = 0
        searchErrorMessage = nil
        onSearchResultsDidChange?(searchResults.count)
    }

    private func resetSearchState() {
        searchTask?.cancel()
        searchTask = nil
        surface = .editor
        searchQuery = ""
        searchResults = []
        hasMoreSearchResults = false
        selectedSearchIndex = 0
        searchErrorMessage = nil
    }

    private func resetCommandPaletteState() {
        surface = .editor
        commandPaletteQuery = ""
        refreshPaletteCommands()
        selectedCommandIndex = 0
        selectionWasDeliberate = false
        destructiveConfirmationRequested = false
    }

    /// The one-off instruction typed as "refine <instruction>" in the Command Palette.
    var paletteRefineInstruction: RefineInstruction? {
        PaletteCommand.refineInstruction(in: commandPaletteQuery)
    }

    private func refreshPaletteCommands() {
        let available = paletteCommandsForCurrentState()
        filteredCommands = paletteRefineInstruction != nil && available.contains(.refine)
            ? [.refine]
            : PaletteCommand.filtered(by: commandPaletteQuery, in: available)
        if !filteredCommands.indices.contains(selectedCommandIndex) {
            selectedCommandIndex = 0
        }
        onPaletteResultsDidChange?(filteredCommands.count)
    }

    private func paletteCommandsForCurrentState() -> [PaletteCommand] {
        let meetingEnabled = MeetingUIFeatureFlag.isEnabled()
        let meetingActive = meetingEnabled && (meetingController?.state.isActive == true)
        return PaletteCommand.availableCommands(
            isKept: isActiveNoteKept,
            hasPersistableContent: hasPersistableContent,
            hasMeetingTranscript: hasMeetingTranscript,
            canPerformCompletion: canPerformThoughtCompletion,
            includesVoiceCapture: includesVoiceCapture(),
            includesShowOlderThanAWeek: returnSectionHidden(),
            includesStartMeetingNotes: meetingEnabled && !meetingActive,
            includesStopMeetingNotes: meetingActive
        )
    }

    private func prepareForThoughtCompletionAction() async throws {
        completionFailure = nil
        try await acceptanceTask?.value
        cancelRefinement()
        clearMessage(returnToEditor: true)
        try await flush()
    }

    private func clearActiveScratchSession() {
        clearDisplayedIdentity()
        text = ""
        editorSelection = nil
        editorHasMultipleSelections = false
        surface = .editor
    }

    private func showTransientFeedback(_ message: String, duration: Duration = .seconds(1)) {
        feedbackTask?.cancel()
        transientFeedback = message
        feedbackTask = Task { [weak self] in
            try? await Task.sleep(for: duration)
            guard !Task.isCancelled, self?.transientFeedback == message else { return }
            self?.transientFeedback = nil
        }
    }

    private func scheduleDiscardBannerDismiss(for receipt: NoteDiscardReceipt, after duration: Duration = .seconds(8)) {
        discardBannerTask?.cancel()
        discardBannerTask = Task { [weak self] in
            try? await Task.sleep(for: duration)
            guard !Task.isCancelled, self?.lastDiscard == receipt else { return }
            self?.lastDiscard = nil
        }
    }

    private func dismissTransientSurfaces(except retained: Surface?) {
        if retained != .search {
            if surface == .search {
                resetSearchState()
            } else {
                searchTask?.cancel()
                searchTask = nil
                searchQuery = ""
                searchResults = []
                selectedSearchIndex = 0
                searchErrorMessage = nil
            }
        }

        if retained != .commandPalette, surface == .commandPalette {
            resetCommandPaletteState()
        }

        cancelRefinement()
        clearMessage(returnToEditor: false)
    }

    private func recordDiscardUndoRegistration(id: UUID, _ registration: DiscardUndoRegistration) {
        discardUndoRegistrations[id] = registration
        discardUndoOrder.removeAll { $0 == id }
        discardUndoOrder.append(id)
        while discardUndoOrder.count > Self.maxDiscardUndoRegistrations {
            let evicted = discardUndoOrder.removeFirst()
            discardUndoRegistrations.removeValue(forKey: evicted)?.invalidate()
        }
    }
}

private final class InFlightNoteCreate {
    let task: Task<UUID, Error>
    let content: String

    init(task: Task<UUID, Error>, content: String) {
        self.task = task
        self.content = content
    }
}

private struct PendingRefinement: Sendable {
    let requestID: UUID
    let revision: Int
    let text: String
    let selection: Range<String.Index>?
    let instruction: RefineInstruction?
}

