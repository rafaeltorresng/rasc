import Foundation
import Observation
import RascCore

/// A finished meeting as the window shows it.
struct SavedMeetingTranscript: Equatable, Sendable {
    let noteID: UUID
    let startedAt: Date
    let durationSeconds: Int
    let segments: [MeetingSegment]
    /// The name given to the meeting, empty until there is one.
    let title: String
    /// Text typed into meetings recorded before they stopped being notes. Shown, never edited here.
    let olderNotes: String?
    /// The margin as saved. The window edits its own draft of it.
    let notes: MeetingNotes
    /// What was said around each note written during the meeting. Empty when there is none.
    let moments: [MeetingMoment]
    let speakers: MeetingSpeakers
    let callApp: String?
    let isKept: Bool
    let isFromFile: Bool

    var turns: [MeetingTurn] { MeetingTranscriptFormatter.turns(for: segments) }
    var defaultTitle: String { MeetingTitle.derived(callApp: callApp, startedAt: startedAt, fromFile: isFromFile) }

    var dateLine: String {
        let day = startedAt.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
        let time = startedAt.formatted(date: .omitted, time: .shortened)
        return "\(day) · \(time) · \(MeetingHeaderFormatting.duration(durationSeconds))"
    }

    static let longestTitle = 120

    init(
        note: Note, record: MeetingRecord?, segments: [MeetingSegment], speakers: MeetingSpeakers = .init(),
        notes: MeetingNotes? = nil
    ) {
        noteID = note.id
        startedAt = record?.startedAt ?? note.createdAt
        self.segments = segments
        self.speakers = speakers
        self.notes = notes ?? MeetingNotes(text: record?.notes ?? "")
        moments = MeetingMoments.moments(for: self.notes, in: segments)
        callApp = record?.callApp
        isKept = note.isKept
        isFromFile = record?.fromFile == true
        // A meeting cut short by a crash has no end time, but its last words do.
        durationSeconds = record?.duration.map { Int($0.rounded()) } ?? Int((segments.map(\.endMs).max() ?? 0) / 1_000)
        let text = note.content.trimmingCharacters(in: .whitespacesAndNewlines)
        let isTitle = !text.contains(where: \.isNewline) && text.count <= Self.longestTitle && !note.hasImages
        title = isTitle ? text : ""
        olderNotes = isTitle ? nil : text
    }

    static func normalizedTitle(_ raw: String) -> String {
        String(raw.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(longestTitle))
    }

    func matching(_ query: String) -> [MeetingTurn] {
        let words = RascSearchMatch.queryWords(query)
        guard !words.isEmpty else { return turns }
        return turns.filter { turn in
            words.allSatisfy { !RascSearchMatch.ranges(of: $0, in: turn.text, tokenStartOnly: true).isEmpty }
        }
    }
}

/// A transcript on its way to the pasteboard: name, date, what the person wrote, what was said around it, and all of it.
enum MeetingCopyText {
    static func make(title: String, details: String, notes: String, moments: String = "", transcript: String) -> String {
        var sections = ["\(title)\n\(details)"]
        let notes = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        if !notes.isEmpty {
            sections.append("Notes\n\(notes)")
            if !moments.isEmpty { sections.append("Moments\n\(moments)") }
            if !transcript.isEmpty { sections.append("Transcript\n\(transcript)") }
        } else if !transcript.isEmpty {
            sections.append(transcript)
        }
        return sections.joined(separator: "\n\n")
    }
}

/// Where a new name for a voice applies.
enum MeetingSpeakerScope: Equatable, Sendable {
    /// Every line of the same voice.
    case sameVoice
    /// Only the paragraph that was clicked.
    case onlyHere
}

/// A place in the transcript to scroll to. Counted, so asking for the same one twice scrolls twice.
struct MeetingJump: Equatable, Sendable {
    let turn: MeetingTurn.ID
    let count: Int
}

/// The last correction made to a saved transcript, while it can still be taken back with a click.
struct MeetingEdit: Equatable {
    let id = UUID()
    let change: MeetingTranscriptChange
    var message: String
    /// The word as it was heard and as it is spelled, until it is in Custom Words.
    var word: (heard: String, spelling: String)?

    static func == (left: Self, right: Self) -> Bool {
        left.id == right.id && left.message == right.message
    }
}

/// Decides what the meeting window shows: the session in progress or one saved transcript.
@MainActor
@Observable
final class MeetingWindowModel {
    enum Page: Equatable {
        case session
        case saved(SavedMeetingTranscript)
        case unavailable
        /// A meeting was asked for and the speech model is not on this Mac.
        case needsModel
        case discarded(NoteDiscardReceipt)
        /// A file being transcribed, or why it could not be.
        case file
    }

    static let marginCollapsedKey = "meeting.marginCollapsed"
    static let notesSaveDelay: Duration = .milliseconds(600)

    let session: any MeetingSessionControlling
    /// Holds the speech model. `nil` when nothing has to be downloaded, as in tests of the window.
    let voice: VoiceCapture?
    /// `nil` where files cannot be transcribed, as in tests of the window.
    let files: FileTranscription?
    /// Why a file was not taken at all.
    private(set) var fileRefusal: String?
    @ObservationIgnored private var pendingFile: URL?
    /// Asks for a file to transcribe.
    @ObservationIgnored var onChooseFile: @MainActor () -> Void = {}
    private(set) var page: Page = .session
    /// The last meeting ended without a word, so there is no transcript to show.
    private(set) var endedWithoutSpeech = false
    private(set) var didDiscardLive = false
    var titleDraft = ""
    private(set) var titleError = false
    private(set) var draft = MeetingNotes()
    var notesDraft: String { draft.text }
    private(set) var notesError = false
    /// Edits the database refused, of a page that was left since. `flush()` tries them again.
    @ObservationIgnored private var leftTitles: [UUID: String] = [:]
    @ObservationIgnored private var leftNotes: [UUID: MeetingNotes] = [:]
    /// The margin beside the transcript, remembered between meetings.
    private(set) var isMarginCollapsed: Bool
    /// On a narrow window the margin takes the transcript's place instead.
    var showsNotesTab = false
    /// A meeting with moments opens on them. The whole transcript is behind this.
    var showsTranscript = false
    private(set) var jump: MeetingJump?
    @ObservationIgnored private var jumps = 0
    private(set) var lastEdit: MeetingEdit?
    private(set) var editFailed = false
    @ObservationIgnored private var undoable: [(edit: MeetingTranscriptChange, registration: DiscardUndoRegistration)] = []
    var isConfirmingDiscard = false
    var isFinding = false
    var findQuery = "" { didSet { if findQuery != oldValue { findShowsAll = false } } }
    /// Find keeps its words marked in the whole transcript after one of its matches was opened there.
    var findShowsAll = false
    private(set) var retryFailed = false
    private(set) var didCopyUnsaved = false

    @ObservationIgnored private let repository: NoteRepository
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var loadGeneration = 0
    @ObservationIgnored private var notesTask: Task<Void, Never>?
    @ObservationIgnored private var pendingCallApp: String?
    @ObservationIgnored var onChanged: @MainActor () -> Void = {}
    @ObservationIgnored var onExport: @MainActor (UUID) -> Void = { _ in }

    init(
        session: any MeetingSessionControlling, repository: NoteRepository,
        voice: VoiceCapture? = nil, files: FileTranscription? = nil, defaults: UserDefaults = .standard
    ) {
        self.session = session
        self.repository = repository
        self.voice = voice
        self.files = files
        self.defaults = defaults
        isMarginCollapsed = defaults.bool(forKey: Self.marginCollapsedKey)
    }

    var showsReturnToLive: Bool {
        switch page {
        case .saved, .unavailable, .discarded, .file: session.state.isActive
        case .session, .needsModel: false
        }
    }

    var liveTurns: [MeetingTurn] {
        MeetingTranscriptFormatter.turns(for: session.transcriptLines, saying: session.liveLines)
    }

    /// The meeting is over but the database has not taken all of it.
    var showsUnsaved: Bool { page == .session && !session.state.isActive && session.hasUnsavedLines }

    func toggleNotes(isWide: Bool) {
        guard isWide else {
            showsNotesTab.toggle()
            return
        }
        isMarginCollapsed.toggle()
        defaults.set(isMarginCollapsed, forKey: Self.marginCollapsedKey)
    }

    func showSession() {
        leaveSaved()
        loadGeneration += 1
        page = .session
    }

    /// Leaving a transcript keeps what is being typed: read it before the page changes.
    private func leaveSaved() {
        notesTask?.cancel()
        isFinding = false
        findQuery = ""
        jump = nil
        forgetEdits()
        guard case let .saved(saved) = page else { return }
        let title = titleDraft
        let notes = draft
        titleError = false
        notesError = false
        Task {
            await persist(title, for: saved)
            await persistNotes(notes, for: saved)
        }
    }

    func prepareForStart() {
        endedWithoutSpeech = false
        didDiscardLive = false
        didCopyUnsaved = false
        retryFailed = false
        showsNotesTab = false
        isConfirmingDiscard = false
        showSession()
    }

    func start(callApp: String? = nil) {
        // Words the database never took are saved or discarded before another meeting starts.
        if session.hasUnsavedLines, !session.state.isActive {
            showSession()
            return
        }
        if !session.state.isActive, let voice, !voice.hasSpeechModel {
            leaveSaved()
            loadGeneration += 1
            pendingCallApp = callApp
            pendingFile = nil
            page = .needsModel
            return
        }
        prepareForStart()
        session.requestStart(callApp: callApp)
    }

    /// The button on the missing-model page, once the download is done.
    func startAfterDownload() {
        if let pendingFile { transcribe(pendingFile) } else { start(callApp: pendingCallApp) }
    }

    var needsModelForFile: Bool { pendingFile != nil }

    /// True during a meeting, after showing why a file has to wait.
    func refusesFile() -> Bool {
        guard session.state.isActive, files?.isOccupied != true else { return false }
        leaveSaved()
        loadGeneration += 1
        pendingFile = nil
        fileRefusal = FileTranscriptionCopy.duringMeeting
        page = .file
        return true
    }

    /// Transcribes an audio or video file. One at a time, and never during a meeting.
    func transcribe(_ url: URL) {
        guard let files, !refusesFile() else { return }
        leaveSaved()
        loadGeneration += 1
        fileRefusal = nil
        pendingFile = nil
        if files.isOccupied {
            page = .file
        } else if let voice, !voice.hasSpeechModel {
            pendingFile = url
            page = .needsModel
        } else {
            page = .file
            files.start(url)
        }
    }

    /// Back to the file being transcribed or still to be saved, if there is one.
    func showFile() {
        guard files?.isOccupied == true else { return }
        leaveSaved()
        loadGeneration += 1
        fileRefusal = nil
        page = .file
    }

    /// The transcript takes the place of its progress; a page the person moved to stays.
    func fileWasSaved(_ noteID: UUID) async {
        onChanged()
        if page == .file { await open(noteID: noteID) }
    }

    func cancelFile() { files?.cancel() }

    /// Follows the session: a finished meeting becomes its own saved transcript, in place.
    func sessionChanged(from old: MeetingUIState, to new: MeetingUIState) async {
        if new.isActive { endedWithoutSpeech = false }
        guard page == .session else { return }
        switch new {
        case .saved: await openFinishedMeeting()
        case .idle where old == .finishing: endedWithoutSpeech = !didDiscardLive
        default: break
        }
    }

    /// The window may have been closed when the meeting ended.
    func openFinishedMeeting() async {
        guard session.state == .saved, !session.hasUnsavedLines, let id = session.activeNoteID else { return }
        await open(noteID: id)
    }

    /// `find` carries the words of the search that led here into Find.
    func open(noteID: UUID, find: String = "") async {
        if session.state.isActive, session.activeNoteID == noteID {
            showSession()
            return
        }
        await flush()
        if case let .saved(left) = page {
            if titleError { leftTitles[left.noteID] = titleDraft }
            if notesError { leftNotes[left.noteID] = draft }
        }
        loadGeneration += 1
        let generation = loadGeneration
        do {
            guard let saved = try await load(noteID) else {
                if generation == loadGeneration { page = .unavailable }
                return
            }
            guard generation == loadGeneration else { return }
            titleDraft = leftTitles.removeValue(forKey: noteID) ?? saved.title
            titleError = false
            draft = leftNotes.removeValue(forKey: noteID) ?? saved.notes
            notesError = false
            let found = !find.trimmingCharacters(in: .whitespaces).isEmpty && !saved.matching(find).isEmpty
            isFinding = found
            findQuery = found ? find : ""
            showsNotesTab = false
            showsTranscript = false
            jump = nil
            forgetEdits()
            page = .saved(saved)
        } catch {
            if generation == loadGeneration { page = .unavailable }
        }
    }

    private func load(_ noteID: UUID) async throws -> SavedMeetingTranscript? {
        guard let note = try await repository.fetch(id: noteID) else { return nil }
        let record = try await repository.fetchMeeting(noteID: noteID)
        let segments = try await repository.fetchMeetingSegments(noteID: noteID)
        let speakers = try await repository.fetchMeetingSpeakers(noteID: noteID)
        let notes = try await repository.fetchMeetingNotes(noteID: noteID)
        return SavedMeetingTranscript(note: note, record: record, segments: segments, speakers: speakers, notes: notes)
    }

    /// Reads the page's meeting again, leaving the drafts alone.
    private func reload(_ noteID: UUID) async throws {
        let generation = loadGeneration
        guard let saved = try await load(noteID), generation == loadGeneration,
              case let .saved(current) = page, current.noteID == noteID
        else { return }
        page = .saved(saved)
    }

    /// Writes whatever is still only in the window. False when the database refused some of it.
    @discardableResult
    func flush() async -> Bool {
        notesTask?.cancel()
        await saveTitle()
        await saveNotes()
        await saveLeft()
        return !titleError && !notesError && leftTitles.isEmpty && leftNotes.isEmpty
    }

    private func saveLeft() async {
        for (id, title) in leftTitles {
            do {
                try await repository.update(id: id, content: SavedMeetingTranscript.normalizedTitle(title))
                leftTitles[id] = nil
            } catch NoteRepository.PersistenceError.staleContent {
                // Discarded since: there is nothing left to name.
                leftTitles[id] = nil
            } catch {}
        }
        for (id, notes) in leftNotes where (try? await repository.setMeetingNotes(notes, noteID: id)) != nil {
            leftNotes[id] = nil
        }
    }

    private func isShowing(_ noteID: UUID) -> Bool {
        if case let .saved(current) = page { current.noteID == noteID } else { false }
    }

    func saveTitle() async {
        guard case let .saved(saved) = page else { return }
        await persist(titleDraft, for: saved)
    }

    func editNotes(_ text: String) {
        guard text != notesDraft else { return }
        // The meeting is over, so what is written now has no moment of its own.
        draft.edit(to: text, atMs: nil)
        notesTask?.cancel()
        notesTask = Task { [weak self] in
            do { try await Task.sleep(for: Self.notesSaveDelay) } catch { return }
            await self?.saveNotes()
        }
    }

    func saveNotes() async {
        guard case let .saved(saved) = page else { return }
        await persistNotes(draft, for: saved)
    }

    /// The transcript may have been discarded from Home while this window was behind it.
    func refresh() async {
        guard case let .saved(saved) = page else { return }
        let generation = loadGeneration
        guard let note = try? await repository.fetch(id: saved.noteID) as Note?? else { return }
        if note == nil, generation == loadGeneration { page = .unavailable }
    }

    private func persist(_ draft: String, for saved: SavedMeetingTranscript) async {
        guard saved.olderNotes == nil else { return }
        let title = SavedMeetingTranscript.normalizedTitle(draft)
        guard title != saved.title else {
            if isShowing(saved.noteID) { titleError = false }
            return
        }
        do {
            try await repository.update(id: saved.noteID, content: title)
            titleError = false
            if case let .saved(current) = page, current.noteID == saved.noteID, titleDraft == draft { titleDraft = title }
            try await reload(saved.noteID)
            onChanged()
        } catch NoteRepository.PersistenceError.staleContent {
            // Discarded since: there is nothing left to name.
            if isShowing(saved.noteID) { titleError = false }
        } catch {
            if isShowing(saved.noteID) { titleError = true } else { leftTitles[saved.noteID] = title }
        }
    }

    private func persistNotes(_ notes: MeetingNotes, for saved: SavedMeetingTranscript) async {
        // `saved` may be older than what the database has: compare with the page when it is the same meeting.
        var stored = saved.notes
        if case let .saved(current) = page, current.noteID == saved.noteID { stored = current.notes }
        guard notes != stored else {
            if isShowing(saved.noteID) { notesError = false }
            return
        }
        do {
            guard try await repository.setMeetingNotes(notes, noteID: saved.noteID) else { return }
            notesError = false
            try await reload(saved.noteID)
            onChanged()
        } catch {
            if isShowing(saved.noteID) { notesError = true } else { leftNotes[saved.noteID] = notes }
        }
    }

    // MARK: - Moments and places in the transcript

    var showsMoments: Bool {
        guard case let .saved(saved) = page else { return false }
        return !saved.moments.isEmpty && !showsTranscript && !isFinding
    }

    func showMoments() {
        isFinding = false
        findQuery = ""
        showsNotesTab = false
        showsTranscript = false
    }

    /// Shows what was being said at a time, in the whole transcript.
    func show(atMs time: Int64) {
        let turns = if case let .saved(saved) = page { saved.turns } else { liveTurns }
        guard let turn = turns.last(where: { $0.startMs <= time }) ?? turns.first else { return }
        showsTranscript = true
        showsNotesTab = false
        findShowsAll = isFinding
        jumps += 1
        jump = MeetingJump(turn: turn.id, count: jumps)
    }

    /// The transcript has scrolled there. Opening it again later starts from wherever it was left.
    func jumped() { jump = nil }

    // MARK: - Corrections to a saved transcript

    /// How often a word stands whole in this transcript.
    func count(of word: String) -> Int {
        guard case let .saved(saved) = page else { return 0 }
        return MeetingWord(word)?.count(in: saved.segments.lazy.map(\.text)) ?? 0
    }

    /// Spells a misheard word right everywhere in this transcript.
    @discardableResult
    func correct(_ heard: String, to spelling: String, undoManager: UndoManager? = nil) async -> Bool {
        guard case let .saved(saved) = page,
              let change = MeetingTranscriptChange.correcting(heard, to: spelling, in: saved.segments)
        else { return false }
        let spelling = spelling.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let isKnown = voice == nil || voice?.customWord(spelled: spelling) != nil
        return await perform(change, as: MeetingEdit(
            change: change, message: MeetingCopy.corrected(count(of: heard)), word: isKnown ? nil : (heard, spelling)
        ), named: MeetingCopy.correctAction, undoManager: undoManager)
    }

    @discardableResult
    func removeLine(_ turn: MeetingTurn, undoManager: UndoManager? = nil) async -> Bool {
        guard case let .saved(saved) = page,
              let change = MeetingTranscriptChange.removing(turn.segmentIDs, from: saved.segments)
        else { return false }
        return await perform(
            change, as: MeetingEdit(change: change, message: MeetingCopy.lineRemoved),
            named: MeetingCopy.removeLineCommand, undoManager: undoManager
        )
    }

    private func perform(
        _ change: MeetingTranscriptChange, as edit: MeetingEdit, named name: String, undoManager: UndoManager?
    ) async -> Bool {
        guard (try? await repository.applyMeetingChange(change)) == true else {
            editFailed = true
            return false
        }
        editFailed = false
        if let undoManager {
            let registration = DiscardUndoRegistration(manager: undoManager, actionName: name) { [weak self] in
                Task { await self?.undo(change) }
            }
            undoable.append((change, registration))
            registration.register()
        }
        lastEdit = edit
        try? await reload(change.noteID)
        onChanged()
        return true
    }

    /// Takes back the last correction, from the button beside it.
    func undoLastEdit() async {
        guard let lastEdit else { return }
        await undo(lastEdit.change)
    }

    private func undo(_ change: MeetingTranscriptChange) async {
        guard (try? await repository.applyMeetingChange(change.reversed)) == true else {
            editFailed = true
            return
        }
        if let index = undoable.lastIndex(where: { $0.edit == change }) {
            undoable.remove(at: index).registration.invalidate()
        }
        if lastEdit?.change == change { lastEdit = nil }
        editFailed = false
        try? await reload(change.noteID)
        onChanged()
    }

    /// Custom Words are for the meetings and dictations to come; this transcript is already corrected.
    func teachCorrectedWord() async {
        guard let word = lastEdit?.word, let voice else { return }
        let problem = await voice.teachCustomWord(heard: word.heard, spelling: word.spelling)
        lastEdit?.message = problem ?? MeetingCopy.addedToCustomWords
        lastEdit?.word = nil
    }

    func dismissEdit() {
        lastEdit = nil
        editFailed = false
    }

    private func forgetEdits() {
        for entry in undoable { entry.registration.invalidate() }
        undoable = []
        dismissEdit()
    }

    // MARK: - Actions on a saved transcript

    func copyText() -> String? {
        guard case let .saved(saved) = page else { return nil }
        let title = SavedMeetingTranscript.normalizedTitle(titleDraft)
        return MeetingCopyText.make(
            title: title.isEmpty ? saved.defaultTitle : title,
            details: saved.dateLine,
            notes: [saved.olderNotes, notesDraft].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "\n\n"),
            moments: MeetingTranscriptFormatter.plainText(
                for: MeetingMoments.moments(for: draft, in: saved.segments), speakers: saved.speakers
            ),
            transcript: MeetingTranscriptFormatter.plainText(for: saved.segments, speakers: saved.speakers)
        )
    }

    /// What is on screen when the database has not taken it all.
    func unsavedCopyText() -> String {
        didCopyUnsaved = true
        let id = UUID()
        let segments = session.transcriptLines.map {
            MeetingSegment(
                noteID: id, track: $0.speaker == .you ? .you : .others,
                startMs: Int64($0.startMilliseconds), endMs: Int64($0.endMilliseconds), text: $0.text
            )
        }
        let transcript = MeetingTranscriptFormatter.plainText(for: segments, speakers: session.speakers)
        let notes = session.ownNotes.trimmingCharacters(in: .whitespacesAndNewlines)
        return notes.isEmpty ? transcript : "Notes\n\(notes)\n\nTranscript\n\(transcript)"
    }

    func retrySaving() async {
        retryFailed = false
        guard await session.retrySaving() else {
            retryFailed = true
            return
        }
        onChanged()
        await openFinishedMeeting()
    }

    func toggleKeep() async {
        await flush()
        guard case let .saved(saved) = page else { return }
        do {
            _ = saved.isKept
                ? try await repository.unkeep(id: saved.noteID)
                : try await repository.keep(id: saved.noteID)
            editFailed = false
            try await reload(saved.noteID)
            onChanged()
        } catch {
            if isShowing(saved.noteID) { editFailed = true }
        }
    }

    func export() async {
        guard case let .saved(saved) = page else { return }
        await flush()
        onExport(saved.noteID)
    }

    /// Soft delete, the same one Home uses, so it can be undone.
    func discardSaved() async {
        await flush()
        guard case let .saved(saved) = page,
              let receipt = try? await repository.delete(id: saved.noteID)
        else { return }
        loadGeneration += 1
        page = .discarded(receipt)
        onChanged()
    }

    func undoDiscard() async {
        guard case let .discarded(receipt) = page,
              (try? await repository.restoreDiscard(receipt)) != nil
        else { return }
        onChanged()
        await open(noteID: receipt.noteID)
    }

    /// Brings back the meeting `discardLive()` threw away.
    func undoLiveDiscard() async {
        guard let receipt = session.lastDiscardReceipt,
              (try? await repository.restoreDiscard(receipt)) != nil
        else { return }
        didDiscardLive = false
        onChanged()
        await open(noteID: receipt.noteID)
    }

    /// Ends the running meeting and throws it away. The window asks first.
    func discardLive() {
        isConfirmingDiscard = false
        didDiscardLive = true
        session.discard()
        onChanged()
    }

    /// Gives a voice the name typed for it. An empty name gives the lines back to Others.
    func rename(_ turn: MeetingTurn, to raw: String, scope: MeetingSpeakerScope) async {
        guard turn.track == .others else { return }
        guard case let .saved(saved) = page else {
            // While the meeting runs there is one voice on the other side.
            session.nameSpeaker(MeetingSpeakers.everyoneElse, as: raw)
            return
        }
        let noteID = saved.noteID
        let current = turn.speaker ?? MeetingSpeakers.everyoneElse
        let name = MeetingSpeakers.normalizedName(raw)
        do {
            switch scope {
            case .sameVoice:
                try await repository.nameMeetingSpeaker(current, as: raw, noteID: noteID)
            case .onlyHere:
                let ids = turn.segmentIDs
                let same = { (other: String) in other.localizedCaseInsensitiveCompare(name ?? "") == .orderedSame }
                let known = saved.speakers.names
                if name == nil || known[MeetingSpeakers.everyoneElse].map(same) == true {
                    try await repository.unassignMeetingSpeakers(ids, noteID: noteID)
                } else {
                    let used = Set(known.keys).union(saved.segments.compactMap(\.speaker))
                    let number = known.first { $0.key != MeetingSpeakers.everyoneElse && same($0.value) }?.key
                        ?? (used.max() ?? 0) + 1
                    try await repository.nameMeetingSpeaker(number, as: raw, noteID: noteID)
                    try await repository.assignMeetingSpeakers(
                        Dictionary(uniqueKeysWithValues: ids.map { ($0, number) }), noteID: noteID
                    )
                }
                // A name nobody carries any more would still be offered.
                if current != MeetingSpeakers.everyoneElse,
                   try await !repository.fetchMeetingSegments(noteID: noteID).contains(where: { $0.speaker == current }) {
                    try await repository.nameMeetingSpeaker(current, as: "", noteID: noteID)
                }
            }
            editFailed = false
            try await reload(noteID)
            onChanged()
        } catch {
            if isShowing(noteID) { editFailed = true }
        }
    }
}

extension MeetingTranscriptFormatter {
    /// Live lines carry no database identity, so they group by the same rule under a throwaway one.
    static func turns(for lines: [MeetingUITranscriptLine]) -> [MeetingTurn] {
        let id = UUID()
        return turns(for: lines.map {
            MeetingSegment(
                noteID: id,
                track: $0.speaker == .you ? .you : .others,
                startMs: Int64($0.startMilliseconds),
                endMs: Int64($0.endMilliseconds),
                text: $0.text
            )
        })
    }

    /// The transcript with the words of sentences still being said at its end.
    static func turns(for lines: [MeetingUITranscriptLine], saying: [MeetingUITranscriptLine]) -> [MeetingTurn] {
        var turns = turns(for: lines)
        for live in Self.turns(for: saying) {
            if let last = turns.last, last.track == live.track, live.startMs - last.startMs < longestTurnMs {
                turns[turns.count - 1].saying = [last.saying, live.text].filter { !$0.isEmpty }.joined(separator: " ")
            } else {
                var turn = live
                (turn.text, turn.saying) = ("", live.text)
                turns.append(turn)
            }
        }
        return turns
    }
}
