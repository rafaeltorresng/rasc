import RascCore
import AppKit

/// Where a Kept thought can be handed off. Choosing one of these is the send.
enum KeptThoughtDestination: String, CaseIterable, Sendable {
    case obsidian
    case things
    case appleNotes

    var menuTitle: String {
        switch self {
        case .obsidian: "Obsidian"
        case .things: "Things"
        case .appleNotes: "Apple Notes"
        }
    }
}

enum KeptThoughtHandoffError: Error, Equatable {
    case notKept
    case hasImages
    case empty
}

struct KeptThoughtText: Equatable, Sendable {
    var title: String
    var body: String
    /// The thought as stored. Apple Notes receives this, not a rebuilt title and body.
    var plainText: String
}

/// Menu-bar visibility. The scratchpad panel is the only writer, so another
/// `ScratchpadSession` cannot clear it.
@MainActor
@Observable
final class KeptThoughtMenuState {
    static let shared = KeptThoughtMenuState()
    private(set) var canSend = false

    func setCanSend(_ canSend: Bool) {
        guard self.canSend != canSend else { return }
        self.canSend = canSend
    }
}

enum KeptThoughtMenuPolicy {
    /// The menu bar item is shown only while the scratchpad is the key window
    /// and the open thought can actually be sent.
    static func shouldShow(panelIsKey: Bool, thoughtCanSend: Bool) -> Bool {
        panelIsKey && thoughtCanSend
    }
}

enum KeptThoughtHandoff {
    /// Notes share extension. Identified by name so the handoff is Notes, not the Share picker.
    static let appleNotesServiceName = NSSharingService.Name("com.apple.Notes.SharingExtension")

    /// Refuses an unkept note, a note with images, and a note with no text.
    /// URL destinations and the Notes text handoff cannot carry images, so
    /// those thoughts stay on Share and Export.
    static func prepare(_ note: Note) throws -> KeptThoughtText {
        guard note.isKept else { throw KeptThoughtHandoffError.notKept }
        guard !note.hasImages else { throw KeptThoughtHandoffError.hasImages }
        guard !note.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw KeptThoughtHandoffError.empty
        }
        let (title, body) = split(note.content)
        return KeptThoughtText(title: title, body: body, plainText: note.content)
    }

    static func canOffer(_ note: Note) -> Bool {
        (try? prepare(note)) != nil
    }

    /// First non-empty line is the title. Everything after that line is the body.
    static func split(_ text: String) -> (title: String, body: String) {
        let normalized = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let lines = normalized.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map(String.init)
        guard let index = lines.firstIndex(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) else {
            return ("", "")
        }
        let title = lines[index].trimmingCharacters(in: .whitespaces)
        let body = lines.dropFirst(index + 1).joined(separator: "\n")
        return (title, body)
    }

    /// `obsidian://new?name=&content=` from Obsidian's URI reference
    /// (https://help.obsidian.md/uri, Create note). `name` and `content` only.
    /// No `vault`, `file`, or `path`: the user did not choose one, and `name`
    /// uses Obsidian's default location for new notes.
    static func obsidianURL(title: String, content: String) -> URL? {
        url("obsidian://new?name=\(percentEncode(title))&content=\(percentEncode(content))")
    }

    /// `things:///add?title=&notes=` from the Things URL scheme
    /// (https://culturedcode.com/things/support/articles/2803573/).
    /// Title and notes only, so Things adds the to-do to the inbox.
    static func thingsURL(title: String, notes: String) -> URL? {
        url("things:///add?title=\(percentEncode(title))&notes=\(percentEncode(notes))")
    }

    /// RFC 3986 unreserved characters stay literal. Everything else, including
    /// space, newline, and non-ASCII, is percent-encoded as uppercase UTF-8.
    static func percentEncode(_ value: String) -> String {
        let unreserved = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~".utf8)
        var encoded = ""
        encoded.reserveCapacity(value.utf8.count)
        for byte in value.utf8 {
            if unreserved.contains(byte) {
                encoded.append(Character(UnicodeScalar(byte)))
            } else {
                encoded.append(String(format: "%%%02X", byte))
            }
        }
        return encoded
    }

    static func failureMessage(
        for destination: KeptThoughtDestination,
        error: KeptThoughtHandoffError? = nil
    ) -> String {
        if error == .hasImages {
            return "This thought has images. Use Share or Export."
        }
        return "Couldn't send this thought to \(destination.menuTitle)."
    }

    /// Opens the destination app or the Notes sharing service. The URL and the
    /// thought stay out of logs and UserDefaults.
    @MainActor
    static func openDestination(_ thought: KeptThoughtText, destination: KeptThoughtDestination) -> Bool {
        switch destination {
        case .obsidian:
            guard let url = obsidianURL(title: thought.title, content: thought.body) else { return false }
            return NSWorkspace.shared.open(url)
        case .things:
            guard let url = thingsURL(title: thought.title, notes: thought.body) else { return false }
            return NSWorkspace.shared.open(url)
        case .appleNotes:
            let items: [Any] = [thought.plainText]
            guard let service = NSSharingService(named: appleNotesServiceName),
                  service.canPerform(withItems: items) else { return false }
            service.perform(withItems: items)
            return true
        }
    }

    private static func url(_ string: String) -> URL? {
        URL(string: string)
    }
}

/// Destination menu for the command palette, which has no submenu.
/// Selecting the palette row does not send; choosing an item does.
@MainActor
final class KeptThoughtDestinationPicker: NSObject {
    private var onSelect: ((KeptThoughtDestination) -> Void)?

    func popUp(in view: NSView, onSelect: @escaping (KeptThoughtDestination) -> Void) {
        self.onSelect = onSelect
        let menu = NSMenu()
        menu.autoenablesItems = false
        for destination in KeptThoughtDestination.allCases {
            let item = NSMenuItem(title: destination.menuTitle, action: #selector(choose(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = destination.rawValue
            item.isEnabled = true
            menu.addItem(item)
        }
        menu.popUp(positioning: nil, at: NSPoint(x: view.bounds.midX, y: view.bounds.minY), in: view)
    }

    @objc private func choose(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let destination = KeptThoughtDestination(rawValue: raw) else { return }
        let handler = onSelect
        onSelect = nil
        handler?(destination)
    }
}
