import AppKit
import Foundation
import Observation
import os
import RascCore

enum FileTranscriptionCopy {
    static let command = String(localized: "Transcribe File…")
    static let discardCommand = String(localized: "Discard Transcript")
    static let discardQuestion = String(localized: "Discard this transcript?")
    static let modelTitle = String(localized: "Files need the accurate speech model")
    static let startAfterDownload = String(localized: "Transcribe File")
    static let duringMeeting = String(localized: "Stop the meeting before transcribing a file.")
    static let cancelled = String(localized: "Cancelled. Nothing was saved.")
    static let ready = String(localized: "Transcript ready")
    static let waitingForMeeting = String(localized: "Paused while a meeting is being transcribed")
}

enum FileTranscriptionFailure: Error, Equatable {
    case file(AudioFileProblem)
    case model
    case transcription
    case noWords
    /// The words are still in memory and can be saved again.
    case notSaved

    var message: String {
        switch self {
        case .file(.unreadable): String(localized: "Rasc can't read this file.")
        case .file(.noSound): String(localized: "This file has no sound.")
        case .file(.protected): String(localized: "This file is protected, so Rasc can't read it.")
        case .model: String(localized: "Rasc couldn't load the speech model. Try again.")
        case .transcription: String(localized: "Rasc couldn't transcribe this file. Nothing was saved.")
        case .noWords: String(localized: "No words were heard in this file, so nothing was saved.")
        case .notSaved: String(localized: "Rasc couldn't save this transcript. Check your free disk space.")
        }
    }
}

/// Turns one audio or video file at a time into a saved transcript, with the segmentation, context and
/// cleanup of a meeting and nothing about echo: a file is one voice.
///
/// It gives way: it waits while a meeting is being transcribed, while Voice records or reads, and while
/// the Mac sleeps. Nothing is saved until the whole file has been read, so cancelling, quitting or a
/// crash leave no half a transcript behind. Neither audio nor words are written anywhere else.
@MainActor
@Observable
final class FileTranscription {
    enum Phase: Equatable {
        case idle
        case running
        case saved(UUID)
        case cancelled
        case failed(FileTranscriptionFailure)
    }

    private(set) var phase: Phase = .idle
    private(set) var fileName = ""
    private(set) var progress = 0.0
    private(set) var isWaitingForMeeting = false
    /// The transcript just saved misses some speech that could not be read.
    private(set) var incompleteNoteID: UUID?
    var isRunning: Bool { phase == .running }

    @ObservationIgnored var isMeetingActive: @MainActor () -> Bool = { false }
    @ObservationIgnored var isVoiceBusy: @MainActor () -> Bool = { false }
    /// Lets go of the speech model when the Mac goes to sleep.
    @ObservationIgnored var onSleep: @MainActor () -> Void = {}
    @ObservationIgnored var onSaved: @MainActor (UUID) -> Void = { _ in }
    /// Called however a file ends.
    @ObservationIgnored var onEnded: @MainActor () -> Void = {}

    private struct Transcript {
        let title: String
        let duration: Double
        let lines: [(startMs: Int64, endMs: Int64, text: String)]
        let isIncomplete: Bool
    }

    @ObservationIgnored private let repository: NoteRepository
    @ObservationIgnored private let decoder: any MeetingTranscriptDecoding
    @ObservationIgnored private let dictionaryLookupProvider: MeetingTranscriber.DictionaryLookupProvider?
    @ObservationIgnored private let sleepNotifications: NotificationCenter
    @ObservationIgnored private var sleepObservers: [any NSObjectProtocol] = []
    @ObservationIgnored private var isAsleep = false
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var transcriber: MeetingTranscriber?
    @ObservationIgnored private var unsaved: Transcript?
    /// The write cannot be taken back once it has begun, so neither can the file.
    @ObservationIgnored private var isSaving = false

    init(
        repository: NoteRepository,
        decoder: any MeetingTranscriptDecoding,
        dictionaryLookupProvider: MeetingTranscriber.DictionaryLookupProvider? = nil,
        sleepNotifications: NotificationCenter = NSWorkspace.shared.notificationCenter
    ) {
        self.repository = repository
        self.decoder = decoder
        self.dictionaryLookupProvider = dictionaryLookupProvider
        self.sleepNotifications = sleepNotifications
    }

    /// Words that are only in memory because the database refused them.
    var holdsUnsaved: Bool { unsaved != nil }
    /// Another file has to wait: one is being read, or one still has to be saved or discarded.
    var isOccupied: Bool { isRunning || holdsUnsaved }

    /// Does nothing while another file is being transcribed, or while one is not saved yet.
    func start(_ url: URL) {
        guard !isOccupied else { return }
        generation += 1
        let generation = generation
        let previous = task
        phase = .running
        fileName = url.lastPathComponent
        progress = 0
        observeSleep()
        task = Task { @MainActor [weak self] in
            // A cancelled file lets go of the model before the next one takes it.
            await previous?.value
            await self?.run(url, generation: generation)
        }
    }

    func cancel() {
        guard isRunning, !isSaving else { return }
        generation += 1
        task?.cancel()
        end(.cancelled)
    }

    func retrySaving() {
        guard phase == .failed(.notSaved), let unsaved else { return }
        phase = .running
        task = Task { @MainActor [weak self] in await self?.save(unsaved) }
    }

    /// Gives up the words the database refused.
    func discardUnsaved() {
        guard phase == .failed(.notSaved) else { return }
        unsaved = nil
        end(.cancelled)
    }

    /// The last chance before quitting: words not saved yet, or on their way, get a bounded wait.
    func saveBeforeQuitting(within limit: Duration = .seconds(10)) async {
        retrySaving()
        let deadline = ContinuousClock.now + limit
        while isSaving || (isRunning && holdsUnsaved), ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(50))
        }
    }

    /// A word added meanwhile already counts in the next line, as in a meeting.
    func customWordsChanged(_ words: [VoiceCustomWord]) {
        guard let transcriber else { return }
        Task { await transcriber.setCustomWords(words) }
    }

    /// For tests.
    func waitUntilDone() async { await task?.value }

    private func run(_ url: URL, generation: Int) async {
        // Keeps a long file from being slowed down while Rasc is in the background.
        let activity = ProcessInfo.processInfo.beginActivity(
            options: .userInitiatedAllowingIdleSystemSleep, reason: "Transcribing a file"
        )
        defer { ProcessInfo.processInfo.endActivity(activity) }
        let outcome: Result<Transcript, FileTranscriptionFailure>?
        do {
            outcome = .success(try await transcribe(url, generation: generation))
        } catch let failure as FileTranscriptionFailure {
            outcome = .failure(failure)
        } catch {
            outcome = nil
        }
        transcriber = nil
        // Saved before the model is let go of, which can wait for a dictation.
        if generation == self.generation {
            switch outcome {
            case let .success(transcript): await save(transcript)
            case let .failure(failure): end(.failed(failure))
            case nil: end(.cancelled)
            }
        }
        await releaseModel()
    }

    /// A load that fails for no known reason is tried once more, as in a meeting.
    private func acquireModel() async throws {
        do {
            try await decoder.acquire()
        } catch where !(error is VoiceModel.PreparationError) {
            try Task.checkCancellation()
            try await decoder.acquire()
        }
    }

    private func transcribe(_ url: URL, generation: Int) async throws -> Transcript {
        let reader = AudioFileReader(url: url)
        let duration: Double
        do { duration = try await reader.open() } catch { throw FileTranscriptionFailure.file(error) }

        let heard = OSAllocatedUnfairLock(initialState: [Int: MeetingTranscriptEmission]())
        let onEmission: @Sendable (MeetingTranscriptEmission) async -> Void = { line in
            // A better reading of an earlier line takes its place.
            heard.withLock { $0[line.startMs] = line }
        }
        let transcriber = dictionaryLookupProvider.map {
            MeetingTranscriber(decoder: decoder, onEmission: onEmission, dictionaryLookupProvider: $0)
        } ?? MeetingTranscriber(decoder: decoder, onEmission: onEmission)
        self.transcriber = transcriber
        if let words = try? await repository.voiceCustomWords(), !words.isEmpty {
            await transcriber.setCustomWords(words)
        }

        var samplesRead = 0
        while true {
            try await waitForTurn()
            // Cheap when the model is loaded. A meeting that ran meanwhile has let go of it.
            do { try await acquireModel() } catch {
                try Task.checkCancellation()
                throw FileTranscriptionFailure.model
            }
            let piece: [Float]?
            do { piece = try await reader.read() } catch { throw FileTranscriptionFailure.file(error) }
            guard let piece else { break }
            samplesRead += piece.count
            let nowMs = samplesRead / (AudioFileReader.sampleRate / 1_000)
            // The "others" track: no echo is ever looked for in it.
            await transcriber.pushAudio(piece, track: .others, enqueuedAtMs: nowMs)
            await transcriber.processReady(nowMs: nowMs)
            try Task.checkCancellation()
            if await transcriber.consecutiveFailures >= Self.failuresBeforeGivingUp {
                throw FileTranscriptionFailure.transcription
            }
            if duration > 0, generation == self.generation {
                progress = min(1, Double(samplesRead) / (duration * Double(AudioFileReader.sampleRate)))
            }
        }
        try await waitForTurn()
        await transcriber.flush(nowMs: samplesRead / (AudioFileReader.sampleRate / 1_000))
        try Task.checkCancellation()

        let failed = await transcriber.metrics.failedSegments > 0
        let lines = heard.withLock { $0.values.sorted { $0.startMs < $1.startMs } }
        guard !lines.isEmpty else { throw failed ? FileTranscriptionFailure.transcription : .noWords }
        return Transcript(
            title: SavedMeetingTranscript.normalizedTitle(url.deletingPathExtension().lastPathComponent),
            duration: Double(samplesRead) / Double(AudioFileReader.sampleRate),
            lines: lines.map { (Int64($0.startMs), Int64($0.endMs), $0.text) },
            isIncomplete: failed
        )
    }

    private static let failuresBeforeGivingUp = 3
    private static let waitStep: Duration = .milliseconds(200)

    /// A meeting, a dictation and sleep come first.
    private func waitForTurn() async throws {
        defer { isWaitingForMeeting = false }
        while isMeetingActive() || isVoiceBusy() || isAsleep {
            isWaitingForMeeting = isMeetingActive()
            try await Task.sleep(for: Self.waitStep)
        }
        try Task.checkCancellation()
    }

    /// Letting go unloads the model, so it waits for a dictation to end, and a meeting keeps it.
    private func releaseModel() async {
        // Its own task: a cancelled one could not wait.
        await Task { @MainActor in
            while isVoiceBusy() { try? await Task.sleep(for: Self.waitStep) }
            guard !isMeetingActive() else { return }
            await decoder.release()
        }.value
    }

    private func save(_ transcript: Transcript) async {
        isSaving = true
        defer { isSaving = false }
        do {
            let noteID = try await repository.createFileTranscript(
                title: transcript.title, duration: transcript.duration, lines: transcript.lines
            )
            unsaved = nil
            incompleteNoteID = transcript.isIncomplete ? noteID : nil
            end(.saved(noteID))
            onSaved(noteID)
        } catch {
            unsaved = transcript
            end(.failed(.notSaved))
        }
    }

    private func end(_ phase: Phase) {
        self.phase = phase
        isWaitingForMeeting = false
        for observer in sleepObservers { sleepNotifications.removeObserver(observer) }
        sleepObservers = []
        isAsleep = false
        switch phase {
        case .saved: RascAccessibility.announce(FileTranscriptionCopy.ready)
        case .cancelled: RascAccessibility.announce(FileTranscriptionCopy.cancelled)
        case let .failed(failure): RascAccessibility.announce(failure.message)
        case .idle, .running: break
        }
        onEnded()
    }

    /// The model is let go of for the night, and the file carries on after waking.
    private func observeSleep() {
        guard sleepObservers.isEmpty else { return }
        let changes = [(NSWorkspace.willSleepNotification, true), (NSWorkspace.didWakeNotification, false)]
        sleepObservers = changes.map { name, asleep in
            sleepNotifications.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.isAsleep = asleep
                    if asleep { self?.onSleep() }
                }
            }
        }
    }
}
