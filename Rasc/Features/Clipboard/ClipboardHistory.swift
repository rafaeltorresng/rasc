import AppKit
import Combine
import GRDB
import KeyboardShortcuts
import RascCore

extension KeyboardShortcuts.Name {
    static let clipboardHistory = Self("clipboardHistory")
}

/// The clipboard history itself: off until asked for, and while off there is no timer and no file.
@MainActor
final class ClipboardHistory: ObservableObject {
    static let shared = ClipboardHistory()

    enum Failure { case use, delete }

    static let enabledKey = "clipboardHistoryEnabled"
    static let daysKey = "clipboardHistoryDays"
    static let ignoredKey = "clipboardHistoryIgnoredApps"
    static let dayChoices = [1, 7, 30, 90]

    @Published private(set) var isEnabled: Bool
    @Published private(set) var days: Int
    @Published private(set) var ignoredApps: [String]
    /// macOS will not let Rasc read the clipboard, or would ask each time.
    @Published private(set) var isPaused = false
    @Published private(set) var isDamaged = false
    /// What last went wrong with the file, until something works again.
    @Published private(set) var failure: Failure?
    /// Grows with every change to what is stored.
    @Published private(set) var revision = 0

    let pasteboard: NSPasteboard
    private let defaults: UserDefaults
    private let databaseURL: () throws -> URL
    private let accessDenied: () -> Bool
    private var store: ClipboardStore?
    private var lastExpiry = Date.distantPast
    private(set) lazy var watcher = ClipboardWatcher(pasteboard: pasteboard) { [weak self] apps in
        self?.clipboardChanged(frontApps: apps)
    }
    private var pending: Task<Void, Never>?

    init(
        defaults: UserDefaults = .standard,
        pasteboard: NSPasteboard = .general,
        databaseURL: @escaping () throws -> URL = {
            try NoteRepository.defaultDatabaseURL.deletingLastPathComponent().appending(path: ClipboardStore.fileName)
        },
        accessDenied: (() -> Bool)? = nil
    ) {
        self.defaults = defaults
        self.pasteboard = pasteboard
        self.databaseURL = databaseURL
        self.accessDenied = accessDenied ?? {
            guard #available(macOS 15.4, *) else { return false }
            return pasteboard.accessBehavior == .ask || pasteboard.accessBehavior == .alwaysDeny
        }
        isEnabled = defaults.bool(forKey: Self.enabledKey)
        let stored = defaults.integer(forKey: Self.daysKey)
        days = Self.dayChoices.contains(stored) ? stored : 30
        ignoredApps = defaults.stringArray(forKey: Self.ignoredKey) ?? []
    }

    /// At launch.
    func start() {
        guard isEnabled else { return }
        watcher.start()
        refreshAccess()
        Task { await expire() }
    }

    func setEnabled(_ enabled: Bool, deletingSaved: Bool = false) async {
        isEnabled = enabled
        failure = nil
        defaults.set(enabled, forKey: Self.enabledKey)
        if enabled {
            start()
        } else {
            watcher.stop()
            await pending?.value
            if deletingSaved { await deleteFile() } else { await closeStore() }
            isPaused = false
            isDamaged = false
        }
        // The shortcut works only while the history is on.
        NotificationCenter.default.post(name: GlobalShortcutStore.didChange, object: nil)
    }

    func setDays(_ value: Int) async {
        days = value
        defaults.set(value, forKey: Self.daysKey)
        await expire()
    }

    func setIgnoredApps(_ apps: [String]) {
        ignoredApps = apps
        defaults.set(apps, forKey: Self.ignoredKey)
    }

    static func openPrivacySettings() {
        let pane = "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Pasteboard"
        if let url = URL(string: pane) { NSWorkspace.shared.open(url) }
    }

    func refreshAccess() {
        let denied = accessDenied()
        if isPaused != denied { isPaused = denied }
    }

    private func clipboardChanged(frontApps: [String]) {
        refreshAccess()
        guard isEnabled, !isPaused else { return }
        let count = pasteboard.changeCount
        guard var capture = ClipboardPasteboard.capture(from: pasteboard, frontApps: frontApps, ignored: ignoredApps),
              // Replaced while it was being read: the next look takes the new one.
              pasteboard.changeCount == count
        else { return }
        capture.appName = capture.appBundleID
            .flatMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }
            .map { FileManager.default.displayName(atPath: $0.path).replacingOccurrences(of: ".app", with: "") }
        let previous = pending
        pending = Task {
            await previous?.value
            await perform { store in
                try await store.add([capture])
                return true
            }
            if Date.now.timeIntervalSince(lastExpiry) > 3_600 { await expire() }
        }
    }

    /// For tests: everything copied so far is stored.
    func waitForPendingCaptures() async {
        await pending?.value
    }

    func expire() async {
        lastExpiry = .now
        let days = days
        await perform { try await $0.expire(olderThanDays: days) }
    }

    func entries(matching query: String, limit: Int) async -> [ClipboardEntry] {
        await read { try await $0.entries(matching: query, limit: limit) } ?? []
    }

    func content(id: Int64) async -> ClipboardContent? {
        await read { try await $0.content(id: id) } ?? nil
    }

    func setPinned(_ pinned: Bool, id: Int64) async {
        await perform { try await $0.setPinned(pinned, id: id); return true }
    }

    func touch(id: Int64) async {
        await perform { try await $0.touch(id: id); return true }
    }

    func delete(id: Int64) async {
        await perform(failing: .delete) { try await $0.delete(id: id); return true }
    }

    /// Everything, pinned items too. A damaged file is removed.
    func clear() async {
        if isDamaged || store == nil {
            await deleteFile()
            if failure != .delete { isDamaged = false }
            revision += 1
        } else {
            await perform(failing: .delete) { try await $0.clear(); return true }
        }
    }

    var hasSavedFile: Bool {
        (try? databaseURL()).map { FileManager.default.fileExists(atPath: $0.path) } ?? false
    }

    /// Clearing shows while off too, as long as there is a file to remove.
    var canClear: Bool { isEnabled || hasSavedFile }

    var failureMessage: String? {
        switch failure {
        case nil: nil
        case .use: String(localized: "Clipboard History couldn't use its file. New copies may not be saved.")
        case .delete: String(localized: "Couldn't delete the clipboard history. It is still on this Mac.")
        }
    }

    private func perform(failing: Failure = .use, _ change: (ClipboardStore) async throws -> Bool) async {
        if await read(failing: failing, change) == true {
            failure = nil
            revision += 1
        }
    }

    /// Nothing is read or written while off. Errors are never logged: they could name what was copied.
    private func read<T>(failing: Failure = .use, _ body: (ClipboardStore) async throws -> T) async -> T? {
        guard isEnabled else { return nil }
        do {
            if store == nil {
                let url = try databaseURL()
                try NoteRepository.ensurePrivateDirectory(at: url.deletingLastPathComponent())
                store = try ClipboardStore(url: url)
            }
            guard let store else { return nil }
            return try await body(store)
        } catch let error as DatabaseError where [.SQLITE_CORRUPT, .SQLITE_NOTADB].contains(error.resultCode) {
            if !isDamaged { isDamaged = true }
            return nil
        } catch {
            if failure != failing { failure = failing }
            return nil
        }
    }

    private func closeStore() async {
        try? await store?.close()
        store = nil
    }

    private func deleteFile() async {
        try? await store?.clear()
        await closeStore()
        guard let url = try? databaseURL() else { return }
        for suffix in ["", "-journal", "-wal", "-shm"] {
            try? FileManager.default.removeItem(atPath: url.path + suffix)
        }
        failure = FileManager.default.fileExists(atPath: url.path) ? .delete : nil
    }
}
