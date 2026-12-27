import AppKit

/// Quitting while a dictation still waits as "Text ready", the only copy of what was said.
enum VoiceQuit {
    enum Choice { case keep, discard }

    /// A restart or log out goes on by itself when nobody answers.
    static let systemAnswerLimit: TimeInterval = 30

    @MainActor
    static func ask(isSystemQuit: Bool) -> Choice {
        let alert = NSAlert()
        alert.messageText = String(localized: "A dictation is still waiting.")
        // The clipboard does not outlive a restart.
        alert.informativeText = isSystemQuit
            ? String(localized: "Save it as a thought, or it will be lost.")
            : String(localized: "Copy it, or it will be lost.")
        alert.addButton(withTitle: isSystemQuit ? String(localized: "Save and quit") : String(localized: "Copy and quit"))
        alert.addButton(withTitle: String(localized: "Quit"))
        NSApp.activate(ignoringOtherApps: true)
        guard isSystemQuit else { return alert.runModal() == .alertFirstButtonReturn ? .keep : .discard }
        let timer = Timer(timeInterval: systemAnswerLimit, repeats: false) { _ in
            MainActor.assumeIsolated {
                // Unlike `abortModal`, this throws nothing through Swift, but takes an event to be noticed.
                NSApp.stopModal(withCode: .abort)
                if let event = NSEvent.otherEvent(
                    with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: 0,
                    windowNumber: 0, context: nil, subtype: 0, data1: 0, data2: 0
                ) { NSApp.postEvent(event, atStart: true) }
            }
        }
        RunLoop.main.add(timer, forMode: .modalPanel)
        defer { timer.invalidate() }
        return alert.runModal() == .alertFirstButtonReturn ? .keep : .discard
    }
}
