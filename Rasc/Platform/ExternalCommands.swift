import RascCore
import AppKit
import Foundation

/// An action another part of macOS (Shortcuts, Spotlight, `rasc://` URLs, the Services
/// menu) asked Rasc to perform. Inbound only: no command sends anything off this Mac,
/// Keeps, discards, or edits an existing thought.
enum ExternalCommand: Equatable, Sendable {
    /// With text: save it as a new unfinished thought without opening a window.
    /// Without text: open Scratchpad on a new blank thought.
    case newThought(text: String?)
    case openScratchpad
    case search(query: String)
    case startVoiceToScratchpad
}

enum ExternalCommandError: Error, Equatable {
    case emptyText
    case textTooLong
    case queryTooLong
    case storageUnavailable
    case saveFailed
    case voiceUnsupported
    case voiceOff
    case voiceModelNotReady
    case voiceBusy
    case notReady

    var message: String {
        switch self {
        case .emptyText:
            String(localized: "There's no text to save.")
        case .textTooLong:
            String(localized: "That text is too long for one thought (\(ExternalThoughtText.maxCharacters.formatted()) characters at most). Nothing was saved.")
        case .queryTooLong:
            String(localized: "That search is too long (\(ExternalSearchQuery.maxCharacters) characters at most).")
        case .storageUnavailable:
            String(localized: "Rasc couldn't open its local notes. Nothing was saved.")
        case .saveFailed:
            String(localized: "Rasc couldn't save the thought. Nothing was saved.")
        case .voiceUnsupported:
            String(localized: "Voice to Scratchpad needs macOS 15 or later on a Mac with Apple silicon.")
        case .voiceOff:
            String(localized: "Voice to Scratchpad is off. Turn on Voice in Rasc Settings first.")
        case .voiceModelNotReady:
            String(localized: "The speech model isn't ready yet. Finish setting up Voice in Rasc Settings first.")
        case .voiceBusy:
            String(localized: "Voice is already in use. Finish or dismiss it first.")
        case .notReady:
            String(localized: "Rasc is still starting. Try again in a moment.")
        }
    }
}

/// Validates text arriving from outside Rasc before it becomes a thought.
enum ExternalThoughtText {
    static let maxCharacters = 100_000

    /// Returns the text to save, `nil` when there is nothing meaningful to save,
    /// or throws when it exceeds the length limit. Line endings are normalized,
    /// control characters other than newline and tab are dropped, and surrounding
    /// whitespace is trimmed. The text itself is otherwise kept verbatim.
    static func validated(_ raw: String) throws(ExternalCommandError) -> String? {
        // UTF-8 length is O(1) for native strings; reject absurd inputs before scanning.
        guard raw.utf8.count <= maxCharacters * 4 else { throw .textTooLong }
        var scalars = String.UnicodeScalarView()
        var previousWasCarriageReturn = false
        for scalar in raw.unicodeScalars {
            switch scalar {
            case "\r":
                scalars.append("\n")
                previousWasCarriageReturn = true
                continue
            case "\n" where previousWasCarriageReturn:
                break
            case "\n", "\t":
                scalars.append(scalar)
            default:
                if scalar.properties.generalCategory != .control {
                    scalars.append(scalar)
                }
            }
            previousWasCarriageReturn = false
        }
        let text = String(scalars).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        guard text.count <= maxCharacters else { throw .textTooLong }
        return text
    }
}

enum ExternalSearchQuery {
    static let maxCharacters = 500

    /// Collapses the query to one line without control characters.
    static func validated(_ raw: String) throws(ExternalCommandError) -> String {
        guard raw.utf8.count <= maxCharacters * 4 else { throw .queryTooLong }
        let scalars = raw.unicodeScalars.map { scalar -> Unicode.Scalar in
            scalar.properties.generalCategory == .control ? " " : scalar
        }
        var view = String.UnicodeScalarView()
        view.append(contentsOf: scalars)
        let query = String(view).trimmingCharacters(in: .whitespaces)
        guard query.count <= maxCharacters else { throw .queryTooLong }
        return query
    }
}

/// The domain path for every external "new thought with text" entry point. It goes
/// through `NoteRepository.createScratch`, the same insert Voice to Scratchpad uses, so
/// the thought is an ordinary unfinished thought (`origin = .scratch`). It never touches
/// the active Scratchpad note, its autosave, or its revision.
enum ExternalThoughtCapture {
    static func createThought(from text: String, in repository: NoteRepository) async throws(ExternalCommandError) -> Note {
        guard let text = try ExternalThoughtText.validated(text) else { throw .emptyText }
        do {
            return try await repository.createScratch(content: text)
        } catch {
            throw .saveFailed
        }
    }
}

/// Parses `rasc://` URLs. Only three actions exist; everything else is ignored.
///
/// - `rasc://new` opens Scratchpad on a new blank thought.
/// - `rasc://new?text=…` saves the text as a new unfinished thought.
/// - `rasc://open` opens Scratchpad.
/// - `rasc://search?q=…` opens Quick Search with the query.
enum RascURL {
    static let scheme = "rasc"
    /// Generous enough for a percent-encoded maximum-length thought.
    static let maxLength = ExternalThoughtText.maxCharacters * 12

    static func command(from string: String) -> ExternalCommand? {
        guard string.utf8.count <= maxLength, let url = URL(string: string) else { return nil }
        return command(from: url)
    }

    static func command(from url: URL) -> ExternalCommand? {
        guard
            url.absoluteString.utf8.count <= maxLength,
            let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
            components.scheme?.lowercased() == scheme,
            components.user == nil, components.password == nil, components.port == nil,
            components.fragment == nil,
            components.path.isEmpty || components.path == "/",
            let action = components.host?.lowercased()
        else {
            return nil
        }
        let items = components.queryItems ?? []
        func value(_ name: String) -> String? {
            items.first { $0.name == name }?.value
        }
        switch action {
        case "new":
            guard let raw = value("text") else { return .newThought(text: nil) }
            do {
                return .newThought(text: try ExternalThoughtText.validated(raw))
            } catch {
                return nil
            }
        case "open":
            return .openScratchpad
        case "search":
            guard let query = try? ExternalSearchQuery.validated(value("q") ?? "") else { return nil }
            return .search(query: query)
        default:
            return nil
        }
    }
}

/// Hands external commands to the running app. `AppDelegate` installs the handler at
/// launch; App Intents, URLs and Services all route through it so they share the
/// same domain APIs as the menu bar and keyboard shortcuts.
@MainActor
final class ExternalCommandRouter {
    static let shared = ExternalCommandRouter()

    var handler: ((ExternalCommand) async throws(ExternalCommandError) -> Void)?

    func perform(_ command: ExternalCommand) async throws(ExternalCommandError) {
        guard let handler else { throw .notReady }
        try await handler(command)
    }
}

/// Services menu provider: "New Rasc Thought from Selection" (see `NSServices` in Info.plist).
@MainActor
final class RascServicesProvider: NSObject {
    @objc(newThoughtFromSelection:userData:error:)
    func newThoughtFromSelection(
        _ pasteboard: NSPasteboard,
        userData: String?,
        error: AutoreleasingUnsafeMutablePointer<NSString?>?
    ) {
        let text: String?
        do {
            text = try ExternalThoughtText.validated(pasteboard.string(forType: .string) ?? "")
        } catch let failure {
            error?.pointee = failure.message as NSString
            return
        }
        guard let text else {
            error?.pointee = ExternalCommandError.emptyText.message as NSString
            return
        }
        Task { @MainActor in
            do {
                try await ExternalCommandRouter.shared.perform(.newThought(text: text))
            } catch let failure {
                ExternalCommandAlert.present(failure)
            }
        }
    }
}

@MainActor
enum ExternalCommandAlert {
    /// Silent entry points (URLs, Services) still report failures that lose the user's text.
    static func present(_ error: any Error) {
        let alert = NSAlert()
        alert.messageText = String(localized: "Rasc couldn't create the thought.")
        alert.informativeText = (error as? ExternalCommandError ?? .saveFailed).message
        alert.alertStyle = .warning
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }
}
