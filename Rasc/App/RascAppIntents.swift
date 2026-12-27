import RascCore
import AppIntents

// App Intents run inside the Rasc app process and route through
// `ExternalCommandRouter`, so Shortcuts and Spotlight use the same domain paths as
// the menu bar. None of them opens the app on its own: intents that show
// Scratchpad present it the same way the global shortcut does, which keeps Esc
// returning to the app that was in front.

extension ExternalCommandError: CustomLocalizedStringResourceConvertible {
    var localizedStringResource: LocalizedStringResource {
        "\(message)"
    }
}

struct NewThoughtIntent: AppIntent {
    static let title: LocalizedStringResource = "New Thought"
    static let description = IntentDescription(
        "Saves the text as a new unfinished thought in Rasc without opening a window. Without text, opens Scratchpad on a new blank thought."
    )
    static let openAppWhenRun = false

    @Parameter(title: "Text", inputOptions: String.IntentInputOptions(multiline: true))
    var text: String?

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let validated = try ExternalThoughtText.validated(text ?? "")
        try await ExternalCommandRouter.shared.perform(.newThought(text: validated))
        return .result(dialog: IntentDialog(validated == nil
            ? LocalizedStringResource("Opened a new thought in Scratchpad.")
            : LocalizedStringResource("Saved to Thoughts in Rasc.", comment: "Thoughts is a product name")))
    }
}

struct OpenScratchpadIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Scratchpad"
    static let description = IntentDescription("Opens Rasc's Scratchpad with your current thought.")
    static let openAppWhenRun = false

    @MainActor
    func perform() async throws -> some IntentResult {
        try await ExternalCommandRouter.shared.perform(.openScratchpad)
        return .result()
    }
}

struct SearchThoughtsIntent: AppIntent {
    static let title: LocalizedStringResource = "Search Thoughts"
    static let description = IntentDescription("Opens Quick Search in Rasc with the query.")
    static let openAppWhenRun = false

    @Parameter(title: "Query")
    var query: String?

    @MainActor
    func perform() async throws -> some IntentResult {
        let query = try ExternalSearchQuery.validated(query ?? "")
        try await ExternalCommandRouter.shared.perform(.search(query: query))
        return .result()
    }
}

struct StartVoiceToScratchpadIntent: AppIntent {
    static let title: LocalizedStringResource = "Start Voice to Scratchpad"
    static let description = IntentDescription(
        "Starts recording a thought with Voice to Scratchpad. Voice must already be turned on and set up in Rasc Settings."
    )
    static let openAppWhenRun = false

    @MainActor
    func perform() async throws -> some IntentResult {
        try await ExternalCommandRouter.shared.perform(.startVoiceToScratchpad)
        return .result()
    }
}

struct RascAppShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: NewThoughtIntent(),
            phrases: [
                "New thought in \(.applicationName)",
                "Capture a thought in \(.applicationName)",
            ],
            shortTitle: "New Thought",
            systemImageName: "square.and.pencil"
        )
        AppShortcut(
            intent: OpenScratchpadIntent(),
            phrases: [
                "Open \(.applicationName) Scratchpad",
                "Open Scratchpad in \(.applicationName)",
            ],
            shortTitle: "Open Scratchpad",
            systemImageName: "note.text"
        )
        AppShortcut(
            intent: SearchThoughtsIntent(),
            phrases: [
                "Search thoughts in \(.applicationName)",
                "Search \(.applicationName)",
            ],
            shortTitle: "Search Thoughts",
            systemImageName: "magnifyingglass"
        )
        AppShortcut(
            intent: StartVoiceToScratchpadIntent(),
            phrases: [
                "Start Voice to Scratchpad in \(.applicationName)",
                "Record a thought in \(.applicationName)",
            ],
            shortTitle: "Voice to Scratchpad",
            systemImageName: "waveform"
        )
    }
}
