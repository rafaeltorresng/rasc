import RascCore
import AppKit
import Combine
import SwiftUI

@MainActor
enum SettingsNavigation {
    static let keyboardShortcutsID = "keyboard-shortcuts"
    static let voiceCaptureID = "voice-capture"
    static let customWordsID = "custom-words"
    static let appearanceID = "appearance"
    static let startupID = "startup"
    static let storageID = "storage"
    static let clipboardID = "clipboard-history"
    static let revealNotification = Notification.Name("RascSettingsRevealKeyboardShortcuts")
    private static var pendingSection: String?

    static func revealKeyboardShortcuts() {
        prepareKeyboardShortcutsReveal()
        SettingsWindowPresentation.present()
    }

    static func prepareKeyboardShortcutsReveal() {
        reveal(keyboardShortcutsID)
    }

    static func revealVoiceCapture() {
        reveal(voiceCaptureID)
        SettingsWindowPresentation.present()
    }

    static func revealCustomWords() {
        reveal(customWordsID)
        SettingsWindowPresentation.present()
    }

    static func revealGeneral(_ section: String) {
        reveal(section)
        SettingsWindowPresentation.present()
    }

    private static func reveal(_ id: String) {
        pendingSection = id
        NotificationCenter.default.post(name: revealNotification, object: nil)
    }

    static func consumeRevealRequest() -> String? {
        let pending = pendingSection
        pendingSection = nil
        return pending
    }
}

@MainActor
enum SettingsWindowPresentation {
    private static let settingsFrameAutosaveName = "com.apple.SwiftUI.Settings"
    private static var didInstallObservers = false
    private static var registeredOpenSettings: OpenSettingsAction?
    private static var paletteObservation: AnyCancellable?
    static var onSettingsWindowWillPresent: (() async -> Void)?

    static func register(_ openSettings: OpenSettingsAction) {
        registeredOpenSettings = openSettings
    }

    static func installIfNeeded() {
        SettingsOpenActionRegistrar.shared.install()

        guard !didInstallObservers else { return }
        didInstallObservers = true

        NotificationCenter.default.addObserver(
            forName: NSWindow.didBecomeKeyNotification,
            object: nil,
            queue: .main
        ) { notification in
            guard let window = notification.object as? NSWindow else { return }
            Task { @MainActor in
                configureIfNeeded(window)
            }
        }

        paletteObservation = ThemeStore.shared.$palette.sink { palette in
            Task { @MainActor in
                for window in NSApp.windows where isSettingsWindow(window) {
                    window.backgroundColor = palette.panelBackground
                }
            }
        }
    }

    static func present(attempt: Int = 0) {
        if let registeredOpenSettings {
            present(using: registeredOpenSettings)
            return
        }

        guard attempt < 8 else { return }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            Task { @MainActor in
                present(attempt: attempt + 1)
            }
        }
    }

    static func present(using openSettings: OpenSettingsAction) {
        installIfNeeded()
        Task { @MainActor in
            await onSettingsWindowWillPresent?()
            NSApp.activate(ignoringOtherApps: true)
            openSettings()
            configureVisibleSettingsWindowsWithRetry()
        }
    }

    static func configureIfNeeded(_ window: NSWindow, reposition: Bool = false) {
        guard isSettingsWindow(window) else { return }
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        window.titlebarAppearsTransparent = true
        window.backgroundColor = ThemeStore.shared.palette.panelBackground
        let visibleHeight = window.screen?.visibleFrame.height
            ?? NSScreen.main?.visibleFrame.height
            ?? 680
        let minimumHeight = fittedMinimumHeight(visibleHeight: visibleHeight)
        window.minSize = NSSize(width: 500, height: minimumHeight)
        if window.frame.height < minimumHeight {
            var frame = window.frame
            let growth = minimumHeight - frame.height
            frame.size.height = minimumHeight
            frame.origin.y -= growth
            let visibleFrame = (window.screen ?? NSScreen.main)?.visibleFrame
            if let visibleFrame, frame.maxY > visibleFrame.maxY {
                frame.origin.y = visibleFrame.maxY - frame.height
            }
            window.setFrame(frame, display: true)
        }
        if reposition {
            positionOnPresentationScreen(window)
        }
    }

    private static func configureVisibleSettingsWindowsWithRetry(attempt: Int = 0) {
        let configured = configureVisibleSettingsWindows()
        guard !configured, attempt < 6 else { return }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            Task { @MainActor in
                configureVisibleSettingsWindowsWithRetry(attempt: attempt + 1)
            }
        }
    }

    @discardableResult
    private static func configureVisibleSettingsWindows() -> Bool {
        var configured = false

        for window in NSApp.windows where isSettingsWindow(window) {
            applyPresentationPolicy(to: window)
            window.makeKeyAndOrderFront(nil)
            configured = true
        }

        return configured
    }

    private static func applyPresentationPolicy(to window: NSWindow) {
        configureIfNeeded(window, reposition: true)
    }

    private static func positionOnPresentationScreen(
        _ window: NSWindow,
        userDefaults: UserDefaults = .standard
    ) {
        let screens = NSScreen.screens
        guard !screens.isEmpty else { return }

        let hasAutosavedFrame = userDefaults.string(forKey: "NSWindow Frame \(settingsFrameAutosaveName)") != nil
        if hasAutosavedFrame,
           WindowFramePlacement.screenContaining(frame: window.frame, in: screens) != nil {
            return
        }

        guard let screen = WindowFramePlacement.targetPresentationScreen(
            excludingProcessID: NSRunningApplication.current.processIdentifier
        ) else {
            return
        }

        window.setFrameOrigin(
            WindowFramePlacement.centeredOrigin(
                for: window.frame.size,
                in: screen.visibleFrame
            )
        )
    }

    /// 680 shows the shortcut editors. A shorter visible frame keeps the window on screen and lets the form scroll.
    nonisolated static func fittedMinimumHeight(visibleHeight: CGFloat) -> CGFloat {
        let available = visibleHeight - 36
        return min(680, max(360, available))
    }

    private static func isSettingsWindow(_ window: NSWindow) -> Bool {
        window.frameAutosaveName == settingsFrameAutosaveName
    }
}
