import Foundation
import Observation
import RascCore

/// iPhone capture loop. Notes are written only through `NoteRepository` into a
/// local SQLite file. Discard soft-deletes and keeps an Undo receipt.
@MainActor
@Observable
final class CaptureSession {
    private(set) var text = ""
    private(set) var noteID: UUID?
    private(set) var isKept = false
    private(set) var searchResults: [Note] = []
    private(set) var saveError: String?
    private(set) var actionError: String?
    private(set) var feedback: String?
    private(set) var editorFocusToken = 0
    private(set) var canUndoDiscard = false

    static let searchLimit = 200
    private static let autosaveDelay: Duration = .milliseconds(200)

    private let repository: NoteRepository
    private var epoch = 0
    private var lastDiscard: NoteDiscardReceipt?
    private var debounce: Task<Void, Never>?
    private var chain: Task<Void, Never>?
    private var searchGeneration = 0

    init(repository: NoteRepository) {
        self.repository = repository
    }

    /// Opens the on-device store off the main thread. The file lives in the app
    /// sandbox, not the Mac library. Protection is set before the database file exists.
    nonisolated static func openRepository() throws -> NoteRepository {
        let databaseURL = try NoteRepository.defaultDatabaseURL
        let directory = databaseURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let protection: [FileAttributeKey: Any] = [
            .protectionKey: FileProtectionType.completeUntilFirstUserAuthentication
        ]
        try? FileManager.default.setAttributes(protection, ofItemAtPath: directory.path)
        let repository = try NoteRepository.openDefault()
        try? FileManager.default.setAttributes(protection, ofItemAtPath: databaseURL.path)
        return repository
    }

    var statusText: String? {
        switch feedback {
        case "Kept", "Restored", "Restored. Available in Thoughts.":
            feedback
        default:
            nil
        }
    }

    func launch() {
        beginBlankScratch()
    }

    var hasMeaningfulContent: Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var canKeep: Bool {
        hasMeaningfulContent && !isKept
    }

    var canDiscard: Bool {
        noteID != nil || hasMeaningfulContent
    }

    var canExport: Bool {
        noteID != nil || hasMeaningfulContent
    }

    func replaceText(_ newValue: String) {
        guard newValue != text else { return }
        text = newValue
        saveError = nil
        actionError = nil
        feedback = nil
        scheduleAutosave()
    }

    func flush() async throws {
        debounce?.cancel()
        debounce = nil
        if let error = await enqueueWrite(epoch: epoch) {
            throw error
        }
    }

    func keep() async throws {
        try await flush()
        guard canKeep, let id = noteID else { return }
        let snapshot = text
        do {
            _ = try await repository.keep(id: id)
        } catch {
            actionError = "Couldn't keep this thought. Your text is still here."
            throw error
        }
        guard noteID == id else { return }
        if text != snapshot {
            do {
                try await repository.update(id: id, content: text)
            } catch {
                actionError = "Couldn't keep this thought. Your text is still here."
                throw error
            }
        }
        guard noteID == id else { return }
        feedback = "Kept"
        actionError = nil
        beginBlankScratch()
        await reloadThoughts()
    }

    /// Soft-deletes the current thought. The text stays recoverable through Undo
    /// for this session. A failed save leaves the editor untouched.
    @discardableResult
    func discard() async throws -> NoteDiscardReceipt? {
        do {
            try await flush()
        } catch {
            actionError = "Couldn't discard this thought. It is still here."
            throw error
        }
        guard let id = noteID else {
            if hasMeaningfulContent {
                actionError = "Couldn't discard this thought. It is still here."
            }
            return nil
        }
        let snapshot = text
        let receipt: NoteDiscardReceipt?
        do {
            receipt = try await repository.delete(id: id)
        } catch {
            actionError = "Couldn't discard this thought. It is still here."
            throw error
        }
        guard noteID == id else { return receipt }
        if text != snapshot, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            noteID = nil
            isKept = false
            epoch += 1
            editorFocusToken += 1
            if let error = await enqueueWrite(epoch: epoch) {
                saveError = "Couldn't save locally. Your text is still here."
                actionError = nil
                _ = error
            }
        } else {
            beginBlankScratch()
        }
        lastDiscard = receipt
        canUndoDiscard = receipt != nil
        feedback = "Discarded"
        actionError = nil
        await reloadThoughts()
        return receipt
    }

    func discardForUndo(using undoManager: UndoManager?) async {
        guard let receipt = try? await discard() else { return }
        undoManager?.setActionName("Discard")
        undoManager?.registerUndo(withTarget: self) { target in
            Task { @MainActor in
                await target.undoDiscard(receipt)
            }
        }
    }

    /// Restores one discard. The banner Undo removes the matching system Undo so it cannot fire again.
    @discardableResult
    func undoDiscard(_ receipt: NoteDiscardReceipt? = nil) async -> Bool {
        let receipt = receipt ?? lastDiscard
        guard let receipt else { return false }
        do {
            let restored = try await repository.restoreDiscard(receipt)
            if lastDiscard == receipt {
                lastDiscard = nil
                canUndoDiscard = false
            }
            let editorIsBlank = noteID == nil && !hasMeaningfulContent
            if editorIsBlank {
                epoch += 1
                noteID = restored.id
                text = restored.content
                isKept = restored.isKept
                editorFocusToken += 1
                feedback = "Restored"
            } else {
                feedback = "Restored. Available in Thoughts."
            }
            actionError = nil
            await reloadThoughts()
            return true
        } catch {
            actionError = "Couldn't restore this thought."
            return false
        }
    }

    func undoFromBanner(using undoManager: UndoManager?) async {
        guard await undoDiscard() else { return }
        undoManager?.removeAllActions(withTarget: self)
    }

    @discardableResult
    func open(id: UUID) async throws -> Bool {
        do {
            try await flush()
            guard let editable = try await repository.fetchEditable(id: id) else {
                actionError = "Couldn't open this thought."
                return false
            }
            epoch += 1
            noteID = editable.note.id
            text = editable.document?.text ?? editable.note.content
            isKept = editable.note.isKept
            editorFocusToken += 1
            feedback = nil
            actionError = nil
            saveError = nil
            return true
        } catch {
            actionError = "Couldn't open this thought."
            throw error
        }
    }

    @discardableResult
    func search(_ query: String) async throws -> [Note] {
        let generation = nextSearchGeneration()
        do {
            try await flush()
            let results = try await repository.search(query, limit: Self.searchLimit, scope: .thoughts)
            guard generation == searchGeneration else { return results }
            searchResults = results
            actionError = nil
            return results
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            guard generation == searchGeneration else { throw error }
            actionError = "Couldn't search."
            throw error
        }
    }

    func reloadThoughts() async {
        let generation = nextSearchGeneration()
        do {
            let results = try await repository.search("", limit: Self.searchLimit, scope: .thoughts)
            guard generation == searchGeneration else { return }
            searchResults = results
        } catch {
            guard generation == searchGeneration else { return }
            actionError = "Couldn't load Thoughts."
        }
    }

    private func nextSearchGeneration() -> Int {
        searchGeneration += 1
        return searchGeneration
    }

    func markdownTextForCurrentThought() async throws -> String {
        try await flush()
        guard let noteID else { throw NoteExportError.empty }
        return try await MobileMarkdownExport.text(id: noteID, repository: repository)
    }

    func exportMarkdown(to destination: URL) async throws {
        let exported = try await markdownTextForCurrentThought()
        try Data(exported.utf8).write(to: destination, options: .atomic)
    }

    var exportFilename: String {
        MobileMarkdownExport.filename(for: text)
    }

    func reportExportFailure() {
        actionError = "Couldn't export this thought."
    }

    func checkpoint() async {
        await repository.checkpointForTermination()
    }

    private func scheduleAutosave() {
        debounce?.cancel()
        let epoch = self.epoch
        debounce = Task { @MainActor in
            try? await Task.sleep(for: Self.autosaveDelay)
            guard !Task.isCancelled else { return }
            _ = await self.enqueueWrite(epoch: epoch)
        }
    }

    @discardableResult
    private func enqueueWrite(epoch: Int) async -> Error? {
        let previous = chain
        let task = Task { @MainActor () -> Error? in
            await previous?.value
            guard self.epoch == epoch else { return nil }
            do {
                try await self.write(self.text, epoch: epoch)
                self.saveError = nil
                return nil
            } catch {
                self.saveError = "Couldn't save locally. Your text is still here."
                return error
            }
        }
        chain = Task { @MainActor in
            _ = await task.value
        }
        return await task.value
    }

    private func write(_ snapshot: String, epoch: Int) async throws {
        guard self.epoch == epoch else { return }
        if let id = noteID {
            try await repository.update(id: id, content: snapshot)
            return
        }
        guard !snapshot.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let created = try await repository.createScratch(content: snapshot)
        guard self.epoch == epoch, noteID == nil else { return }
        noteID = created.id
        isKept = false
        if text != snapshot {
            try await repository.update(id: created.id, content: text)
        }
    }

    private func beginBlankScratch() {
        epoch += 1
        noteID = nil
        text = ""
        isKept = false
        editorFocusToken += 1
    }
}
