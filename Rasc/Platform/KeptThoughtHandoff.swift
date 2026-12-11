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
    case tooLong
}

/// Installed-app checks for the Send to menus. Tests pass their own closures
/// so the suite does not depend on which apps this Mac has.
struct KeptThoughtDestinationChecks {
    /// `NSWorkspace.urlForApplication(toOpen:)` for an `obsidian://` or `things://` URL.
    var applicationURL: @MainActor (URL) -> URL?
    /// False when the Notes sharing service is missing or `canPerform(withItems:)` is false.
    var appleNotesCanPerform: @MainActor () -> Bool

    @MainActor
    static var system: KeptThoughtDestinationChecks {
        KeptThoughtDestinationChecks(
            applicationURL: { NSWorkspace.shared.urlForApplication(toOpen: $0) },
            appleNotesCanPerform: { KeptThoughtHandoff.appleNotesSharingServiceCanPerform() }
        )
    }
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

    /// Encoded Obsidian and Things links longer than this are not opened.
    /// Apple Notes is not a URL and is not subject to this limit.
    static let maximumEncodedURLLength = 8000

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

    /// Destinations whose app is installed. Obsidian and Things use
    /// `NSWorkspace.urlForApplication(toOpen:)` on `obsidian://` and `things://`.
    /// Apple Notes is hidden when its sharing service is missing or cannot perform.
    @MainActor
    static func availableDestinations(
        checks: KeptThoughtDestinationChecks = .system
    ) -> [KeptThoughtDestination] {
        KeptThoughtDestination.allCases.filter { isInstalled($0, checks: checks) }
    }

    @MainActor
    static func isInstalled(
        _ destination: KeptThoughtDestination,
        checks: KeptThoughtDestinationChecks = .system
    ) -> Bool {
        switch destination {
        case .obsidian, .things:
            guard let url = installationURL(for: destination) else { return false }
            return checks.applicationURL(url) != nil
        case .appleNotes:
            return checks.appleNotesCanPerform()
        }
    }

    /// Scheme URL passed to `urlForApplication(toOpen:)`. Not the note link.
    static func installationURL(for destination: KeptThoughtDestination) -> URL? {
        switch destination {
        case .obsidian: URL(string: "obsidian://")
        case .things: URL(string: "things://")
        case .appleNotes: nil
        }
    }

    /// Asks whether Notes can share plain text. The send itself still checks the thought.
    @MainActor
    static func appleNotesSharingServiceCanPerform() -> Bool {
        guard let service = NSSharingService(named: appleNotesServiceName) else { return false }
        return service.canPerform(withItems: ["a"])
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
        destinationURL("obsidian://new?name=\(percentEncode(title))&content=\(percentEncode(content))")
    }

    /// `things:///add?title=&notes=` from the Things URL scheme
    /// (https://culturedcode.com/things/support/articles/2803573/).
    /// Title and notes only, so Things adds the to-do to the inbox.
    static func thingsURL(title: String, notes: String) -> URL? {
        destinationURL("things:///add?title=\(percentEncode(title))&notes=\(percentEncode(notes))")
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

    /// Obsidian's `name` becomes a file name, so it is a cleaned title and never
    /// the only copy of the first line. Heading marks and characters that are
    /// illegal in file names or Obsidian links become spaces, whitespace is
    /// collapsed, and the result is capped at `maximumObsidianNameBytes` UTF-8
    /// bytes on a character boundary.
    static let maximumObsidianNameBytes = 150
    static let obsidianNameFallback = "Rasc thought"

    static func obsidianNoteName(from title: String) -> String {
        var text = title.trimmingCharacters(in: .whitespacesAndNewlines)
        while text.hasPrefix("#") { text.removeFirst() }
        let illegal = Set("\\/:*?\"<>|#^[]")
        let cleaned = String(text.map { illegal.contains($0) || $0.isNewline ? " " : $0 })
        var name = cleaned.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        var capped = ""
        var bytes = 0
        for character in name {
            let size = String(character).utf8.count
            if bytes + size > maximumObsidianNameBytes { break }
            capped.append(character)
            bytes += size
        }
        name = capped.trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: ".")))
        return name.isEmpty ? obsidianNameFallback : name
    }

    /// Cleaned name plus the full original text, so nothing depends on the file name.
    static func obsidianURL(for thought: KeptThoughtText) -> URL? {
        obsidianURL(title: obsidianNoteName(from: thought.title), content: thought.plainText)
    }

    /// Why an Obsidian or Things link could not be built. Nil for Apple Notes.
    static func linkRefusal(
        for thought: KeptThoughtText,
        destination: KeptThoughtDestination
    ) -> KeptThoughtHandoffError? {
        switch destination {
        case .obsidian: obsidianURL(for: thought) == nil ? .tooLong : nil
        case .things: thingsURL(title: thought.title, notes: thought.body) == nil ? .tooLong : nil
        case .appleNotes: nil
        }
    }

    /// Only a failure that can change on a second try offers Retry. A nil error
    /// is the destination failing to open. Everything else repeats identically.
    static func allowsRetry(after error: KeptThoughtHandoffError?) -> Bool {
        error == nil
    }

    static func failureMessage(
        for destination: KeptThoughtDestination,
        error: KeptThoughtHandoffError? = nil
    ) -> String {
        if error == .hasImages {
            return "This thought has images. Use Share or Export."
        }
        if error == .tooLong {
            return "This thought is too long to send to \(destination.menuTitle). Use Share or Export instead."
        }
        return "Couldn't send this thought to \(destination.menuTitle)."
    }

    /// Opens the destination app or the Notes sharing service. Returns false,
    /// without opening anything, when an Obsidian or Things link is longer than
    /// `maximumEncodedURLLength` or `URL(string:)` cannot parse it. Callers then
    /// show `failureMessage`. Apple Notes is not a URL and skips that limit.
    /// The URL and the thought stay out of logs and UserDefaults.
    @MainActor
    static func openDestination(_ thought: KeptThoughtText, destination: KeptThoughtDestination) -> Bool {
        switch destination {
        case .obsidian:
            guard let url = obsidianURL(for: thought) else { return false }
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

    /// Nil when `string` is longer than `maximumEncodedURLLength` characters
    /// or `URL(string:)` cannot parse it. A nil result must not be opened.
    static func destinationURL(_ string: String) -> URL? {
        guard string.count <= maximumEncodedURLLength else { return nil }
        return URL(string: string)
    }
}

/// Destination menu for the command palette, which has no submenu.
/// Selecting the palette row does not send; choosing an item does.
/// A destination that is not installed is omitted.
@MainActor
final class KeptThoughtDestinationPicker: NSObject {
    private var onSelect: ((KeptThoughtDestination) -> Void)?

    func popUp(in view: NSView, onSelect: @escaping (KeptThoughtDestination) -> Void) {
        let destinations = KeptThoughtHandoff.availableDestinations()
        guard !destinations.isEmpty else { return }
        self.onSelect = onSelect
        let menu = NSMenu()
        menu.autoenablesItems = false
        for destination in destinations {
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
