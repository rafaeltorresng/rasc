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

    var turns: [MeetingTurn] { MeetingTranscriptFormatter.turns(for: segments) }

    static let longestTitle = 120

    init(note: Note, record: MeetingRecord?, segments: [MeetingSegment]) {
        noteID = note.id
        startedAt = record?.startedAt ?? note.createdAt
        self.segments = segments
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

/// Decides what the meeting window shows: the session in progress or one saved transcript.
@MainActor
@Observable
final class MeetingWindowModel {
    enum Page: Equatable {
        case session
        case saved(SavedMeetingTranscript)
        case unavailable
    }

    let session: any MeetingSessionControlling
    private(set) var page: Page = .session
    /// The last meeting ended without a word, so there is no transcript to show.
    private(set) var endedWithoutSpeech = false
    var titleDraft = ""
    private(set) var titleError = false

    @ObservationIgnored private let repository: NoteRepository
    @ObservationIgnored private var loadGeneration = 0
    @ObservationIgnored var onChanged: @MainActor () -> Void = {}
    @ObservationIgnored var onExport: @MainActor (UUID) -> Void = { _ in }

    init(session: any MeetingSessionControlling, repository: NoteRepository) {
        self.session = session
        self.repository = repository
    }

    var showsReturnToLive: Bool { page != .session && session.state.isActive }

    var liveTurns: [MeetingTurn] {
        MeetingTranscriptFormatter.turns(for: session.transcriptLines, saying: session.liveLines)
    }

    func showSession() {
        // Leaving a transcript keeps the name being typed: read it before the page changes.
        if case let .saved(saved) = page {
            let draft = titleDraft
            Task { await persist(draft, for: saved) }
        }
        loadGeneration += 1
        page = .session
    }

    func prepareForStart() {
        endedWithoutSpeech = false
        showSession()
    }

    func start() {
        prepareForStart()
        session.requestStart()
    }

    /// Follows the session: a finished meeting becomes its own saved transcript, in place.
    func sessionChanged(from old: MeetingUIState, to new: MeetingUIState) async {
        if new.isActive { endedWithoutSpeech = false }
        guard page == .session else { return }
        switch new {
        case .saved: await openFinishedMeeting()
        case .idle where old == .finishing: endedWithoutSpeech = true
        default: break
        }
    }

    /// The window may have been closed when the meeting ended.
    func openFinishedMeeting() async {
        guard session.state == .saved, let id = session.activeNoteID else { return }
        await open(noteID: id)
    }

    func open(noteID: UUID) async {
        if session.state.isActive, session.activeNoteID == noteID {
            showSession()
            return
        }
        await saveTitle()
        loadGeneration += 1
        let generation = loadGeneration
        do {
            guard let note = try await repository.fetch(id: noteID) else {
                if generation == loadGeneration { page = .unavailable }
                return
            }
            let record = try await repository.fetchMeeting(noteID: noteID)
            let segments = try await repository.fetchMeetingSegments(noteID: noteID)
            guard generation == loadGeneration else { return }
            let saved = SavedMeetingTranscript(note: note, record: record, segments: segments)
            titleDraft = saved.title
            titleError = false
            page = .saved(saved)
        } catch {
            if generation == loadGeneration { page = .unavailable }
        }
    }

    func saveTitle() async {
        guard case let .saved(saved) = page else { return }
        await persist(titleDraft, for: saved)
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
        guard title != saved.title else { return }
        do {
            try await repository.update(id: saved.noteID, content: title)
            titleError = false
            if case let .saved(current) = page, current.noteID == saved.noteID, titleDraft == draft { titleDraft = title }
            if case let .saved(current) = page, current.noteID == saved.noteID,
               let note = try await repository.fetch(id: saved.noteID) {
                let record = try await repository.fetchMeeting(noteID: saved.noteID)
                page = .saved(SavedMeetingTranscript(note: note, record: record, segments: current.segments))
            }
            onChanged()
        } catch {
            titleError = true
        }
    }

    func export() async {
        guard case let .saved(saved) = page else { return }
        await saveTitle()
        onExport(saved.noteID)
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
