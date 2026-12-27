import AppKit
import Combine

/// What a key does in the clipboard panel. The search field keeps the keyboard, so these are read
/// before it.
enum ClipboardKey: Equatable {
    case up, down, paste, pastePlain, copy, pin, delete, save, close
    case pasteRow(Int)

    init?(_ event: NSEvent) {
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        let isReturn = event.keyCode == 36 || event.keyCode == 76
        switch (event.keyCode, flags) {
        case (126, []): self = .up
        case (125, []): self = .down
        case (53, []): self = .close
        case (_, []) where isReturn: self = .paste
        case (_, .shift) where isReturn: self = .pastePlain
        case (_, .command) where isReturn: self = .copy
        // Not ⌘⌫, which clears the search text: this one cannot be undone.
        case (_, .control) where event.charactersIgnoringModifiers?.lowercased() == "x": self = .delete
        case (_, .command):
            // The number row by position: some layouts need ⇧ to type a digit.
            let digits: [UInt16] = [18, 19, 20, 21, 23, 22, 26, 28, 25]
            if let row = digits.firstIndex(of: event.keyCode) {
                self = .pasteRow(row)
            } else if event.charactersIgnoringModifiers == "." {
                self = .pin
            } else if event.charactersIgnoringModifiers?.lowercased() == "s" {
                self = .save
            } else {
                return nil
            }
        default: return nil
        }
    }
}

@MainActor
final class ClipboardPanelModel: ObservableObject {
    static let pageSize = 200

    @Published var query = "" {
        didSet {
            guard query != oldValue else { return }
            message = nil
            startOver()
        }
    }
    @Published private(set) var entries: [ClipboardEntry] = []
    @Published private(set) var selection = 0
    /// What the selected item holds. For a moment after moving, still the item before: `contentID` says whose it is.
    @Published private(set) var content: ClipboardContent?
    private(set) var contentID: Int64?
    @Published var message: String?
    @Published var focusRequest = 0

    let history: ClipboardHistory
    private var limit = pageSize
    private var reloads = 0
    private var pendingReload: Task<Void, Never>?

    init(history: ClipboardHistory) {
        self.history = history
    }

    var selected: ClipboardEntry? {
        entries.indices.contains(selection) ? entries[selection] : nil
    }

    /// Opening: an empty search, the newest item selected, nothing expired.
    func refresh() {
        query = ""
        startOver(expiring: true)
    }

    /// Waits until the list matches what was typed.
    func settle() async {
        await pendingReload?.value
    }

    private func startOver(expiring: Bool = false) {
        limit = Self.pageSize
        pendingReload = Task {
            if expiring { await history.expire() }
            await reload(selectingFirst: true)
        }
    }

    func reload(selectingFirst: Bool = false) async {
        reloads += 1
        let this = reloads
        let keep = selectingFirst ? nil : selected?.id
        let loaded = await history.entries(matching: query, limit: limit)
        // A later keystroke already asked again.
        guard this == reloads else { return }
        entries = loaded
        selection = keep.flatMap { id in loaded.firstIndex { $0.id == id } }
            ?? (selectingFirst ? 0 : max(min(selection, loaded.count - 1), 0))
        await loadContent()
    }

    func select(_ index: Int) async {
        guard entries.indices.contains(index) else { return }
        selection = index
        message = nil
        if index >= entries.count - 20, entries.count == limit {
            limit += Self.pageSize
            await reload()
        } else {
            await loadContent()
        }
    }

    func togglePin() async {
        guard let selected else { return }
        await history.setPinned(!selected.isPinned, id: selected.id)
        await reload()
    }

    func deleteSelected() async {
        guard let selected else { return }
        await history.delete(id: selected.id)
        await reload()
    }

    private func loadContent() async {
        let id = selected?.id
        let loaded: ClipboardContent? = if let id { await history.content(id: id) } else { nil }
        guard selected?.id == id else { return }
        contentID = id
        content = loaded
    }
}
