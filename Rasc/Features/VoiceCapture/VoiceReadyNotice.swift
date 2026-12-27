import Foundation

/// One quiet capsule when a downloaded speech model can be used. It never takes focus or clicks, and
/// leaves on its own.
@MainActor
enum VoiceReadyNotice {
    static let duration: Duration = .seconds(6)

    static func label(dictate: GlobalShortcutTrigger?, isTrusted: Bool) -> String {
        guard let dictate, isTrusted || !dictate.needsAccessibilityPermission else { return String(localized: "Voice is ready") }
        return dictate.asModifier == nil
            ? String(localized: "Dictate is ready · press \(dictate.displayString)")
            : String(localized: "Dictate is ready · tap \(dictate.displayString)")
    }

    static func announcement(dictate: GlobalShortcutTrigger?, isTrusted: Bool) -> String {
        guard let dictate, isTrusted || !dictate.needsAccessibilityPermission else { return String(localized: "Voice is ready.") }
        return dictate.asModifier == nil
            ? String(localized: "Dictate is ready. Press \(dictate.accessibilityLabel).")
            : String(localized: "Dictate is ready. Tap \(dictate.accessibilityLabel).")
    }

    static func present(for capture: VoiceCapture, showsCapsule: Bool) {
        capture.refreshAccessibilityStatus()
        let dictate = GlobalShortcutStore.shared.trigger(for: .voiceDictate)
        let isTrusted = capture.hasAccessibilityAccess
        RascAccessibility.announce(announcement(dictate: dictate, isTrusted: isTrusted))
        guard showsCapsule else { return }
        let surface = NotchSurfaceController.shared
        surface.update(displayState: .confirmation(label: label(dictate: dictate, isTrusted: isTrusted)), owner: .notice)
        Task {
            try? await Task.sleep(for: duration)
            surface.hide(owner: .notice)
        }
    }
}
