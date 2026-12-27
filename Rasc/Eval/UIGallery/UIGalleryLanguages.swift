#if DEBUG
import AppKit
import RascCore
import SwiftUI

/// The text-heavy surfaces the other gallery sets leave out: Settings, onboarding,
/// the Command Palette and Quick Search. Used to look at translations.
extension UIGallery {
    static func renderLanguages(to directory: URL) async throws -> Int {
        let suite = "UIGalleryLanguages.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suite) else { throw CocoaError(.featureUnsupported) }
        let root = FileManager.default.temporaryDirectory.appending(path: suite)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
        var count = 0
        func save<V: View>(_ name: String, _ size: CGSize, titled: Bool = false, _ view: V) throws {
            try render(view, size: size, scheme: .light, titled: titled, to: directory.appending(path: "\(name).png"))
            count += 1
        }
        let repository = try NoteRepository(databaseURL: root.appending(path: "languages.sqlite"))
        _ = try await repository.createScratch(content: "Extra mic stand\nCheck whether Thursday’s rehearsal still needs it.")
        let voice = VoiceCapture(preferences: defaults, supported: true, presentWindows: false)

        for tab in SettingsTab.allCases {
            try save("settings-\(tab.rawValue)", CGSize(width: 600, height: 1_800), titled: true, SettingsView(voiceCapture: voice, initialTab: tab))
        }

        let onboarding = OnboardingCoordinator(
            store: OnboardingStore(userDefaults: defaults),
            activeNoteStore: ActiveNoteStore(userDefaults: defaults),
            windowFrameStore: WindowFrameStore(userDefaults: defaults),
            voiceCapture: voice, isVoiceSupported: true, presentUIWindows: false,
            microphoneStatus: { .notDetermined }, accessibilityTrusted: { false }, refineAvailabilityCheck: { true },
            requestMicrophoneAccessHandler: { false }
        )
        for step in [OnboardingStep.welcome, .capturePractice, .voiceSetup, .dictatePractice, .completion] {
            onboarding.previewStep(step)
            try save("onboarding-\(step)", RascWindowMetrics.onboarding, OnboardingView(coordinator: onboarding))
        }

        let session = ScratchpadSession(repository: repository, userDefaults: defaults)
        session.text = "Ask the library if the small room is free on Sunday."
        try await session.flush()
        func scratchpad() -> ScratchpadView {
            ScratchpadView(session: session, onEscape: {}, onPaletteCommand: { _ in }, onOpenHome: {}, onKeep: {}, onUnkeep: {})
        }
        session.openCommandPalette()
        try save("command-palette", CGSize(width: 620, height: 560), titled: true, scratchpad())
        try await session.openSearch()
        try await Task.sleep(for: .milliseconds(300))
        try save("quick-search", CGSize(width: 620, height: 460), titled: true, scratchpad())
        return count
    }
}
#endif
