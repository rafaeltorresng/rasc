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

        func makeOnboarding(_ voice: VoiceCapture, isAllowed: Bool = false) -> OnboardingCoordinator {
            OnboardingCoordinator(
                store: OnboardingStore(userDefaults: defaults),
                activeNoteStore: ActiveNoteStore(userDefaults: defaults),
                windowFrameStore: WindowFrameStore(userDefaults: defaults),
                voiceCapture: voice, isVoiceSupported: true, presentUIWindows: false,
                microphoneStatus: { isAllowed ? .authorized : .notDetermined }, accessibilityTrusted: { isAllowed },
                refineAvailabilityCheck: { true }, requestMicrophoneAccessHandler: { false }
            )
        }
        let onboarding = makeOnboarding(voice)
        for step in [OnboardingStep.welcome, .capturePractice, .voiceSetup, .dictatePractice, .completion] {
            onboarding.previewStep(step)
            try save("onboarding-\(step)", RascWindowMetrics.onboarding, OnboardingView(coordinator: onboarding))
        }

        // A Mac with no speech model: which one to start with, then only the light one on its way.
        for isLight in [false, true] {
            defaults.set(false, forKey: VoiceCapture.preferenceKey)
            let fresh = VoiceCapture(
                preferences: defaults, supported: true, presentWindows: false,
                speech: .init(assetsAvailable: { false }, prepare: {}, transcribe: { _, _ in "" }, release: {}),
                languages: VoiceLanguageLibrary(files: .init(added: { [] }, add: { _, report in
                    report(12_000_000, 38_000_000)
                    try await Task.sleep(for: .seconds(3_600))
                })))
            fresh.choose(isLight ? .light : .recommended)
            let guide = makeOnboarding(fresh)
            for step in [OnboardingStep.welcome, .voiceSetup] {
                guide.previewStep(step)
                try save("onboarding-\(step)-\(isLight ? "light" : "fresh")", RascWindowMetrics.onboarding, OnboardingView(coordinator: guide))
            }
            guard isLight else { continue }
            fresh.enableAndDownloadIfMissing()
            for _ in 0..<300 {
                if let download = fresh.languages.download, download.downloaded > 0, fresh.setup == .missing { break }
                try await Task.sleep(for: .milliseconds(10))
            }
            for step in [OnboardingStep.voiceSetup, .dictatePractice, .completion] {
                guide.previewStep(step)
                try save("onboarding-\(step)-light-downloading", RascWindowMetrics.onboarding, OnboardingView(coordinator: guide))
            }
            // Canceled: the choice is back, with everything else the step can show.
            fresh.cancelDownload(of: .light)
            guide.previewStep(.voiceSetup)
            try save("onboarding-voiceSetup-canceled", RascWindowMetrics.onboarding, OnboardingView(coordinator: guide))
        }

        defaults.removeObject(forKey: VoiceCapture.readerPreferenceKey)

        // The accurate model on its way, before and after the light one arrives.
        for hasLight in [false, true] {
            defaults.set(true, forKey: VoiceCapture.preferenceKey)
            var speech = VoiceCapture.Speech(assetsAvailable: { false }, download: { report in
                report(274_000_000, 652_304_885)
                try await Task.sleep(for: .seconds(3_600))
            }, prepare: {}, transcribe: { _, _ in "" }, release: {})
            speech.light.isReady = { hasLight }
            let waiting = VoiceCapture(
                preferences: defaults, supported: true, presentWindows: false, speech: speech,
                languages: VoiceLanguageLibrary(files: .init(added: { hasLight ? VoiceLanguage.needed() : [] })))
            waiting.checkSetup(downloadIfMissing: true)
            for _ in 0..<300 {
                if case .downloading(let done, _) = waiting.setup, done > 0 { break }
                try await Task.sleep(for: .milliseconds(10))
            }
            let guide = makeOnboarding(waiting, isAllowed: true)
            for step in [OnboardingStep.voiceSetup, .dictatePractice, .completion] {
                guide.previewStep(step)
                try save("onboarding-\(step)-\(hasLight ? "meanwhile" : "downloading")", RascWindowMetrics.onboarding, OnboardingView(coordinator: guide))
            }
            waiting.cancelModelDownload()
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
