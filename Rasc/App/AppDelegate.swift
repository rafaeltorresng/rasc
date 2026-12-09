import AppKit
import KeyboardShortcuts
import Observation
#if RASC_SPARKLE
import Sparkle
#endif

@MainActor
@Observable
final class AppUpdaterState {
    struct AvailableUpdate: Equatable, Sendable {
        let displayVersion: String
        let buildVersion: String
    }

    static let shared = AppUpdaterState()

    private(set) var availableUpdate: AvailableUpdate?
    private(set) var isConfigured = false
    var automaticallyChecksForUpdates = true

    @ObservationIgnored
    private var checkAction: (@MainActor () -> Void)?
    @ObservationIgnored
    private var toggleAutomaticChecksAction: (@MainActor (Bool) -> Void)?

    func checkForUpdates() {
        checkAction?()
    }

    func setAutomaticallyChecksForUpdates(_ enabled: Bool) {
        automaticallyChecksForUpdates = enabled
        toggleAutomaticChecksAction?(enabled)
    }

    func configure(
        isConfigured: Bool,
        automaticallyChecks: Bool,
        onCheck: @escaping @MainActor () -> Void,
        onToggleAutomaticChecks: @escaping @MainActor (Bool) -> Void
    ) {
        self.isConfigured = isConfigured
        self.automaticallyChecksForUpdates = automaticallyChecks
        self.checkAction = onCheck
        self.toggleAutomaticChecksAction = onToggleAutomaticChecks
    }

    func markUpdateAvailable(displayVersion: String, buildVersion: String) {
        let trimmedDisplay = displayVersion.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedDisplay = trimmedDisplay.isEmpty ? buildVersion : trimmedDisplay
        availableUpdate = AvailableUpdate(displayVersion: resolvedDisplay, buildVersion: buildVersion)
    }

    func clearAvailableUpdate() {
        availableUpdate = nil
    }
}

struct SparkleUpdaterConfiguration: Equatable {
    static let placeholderPublicKey = "REPLACE_WITH_ED25519_PUBLIC_KEY"

    let feedURL: URL
    let publicKey: String

    static func validate(feedURLString: String?, publicKey: String?) -> SparkleUpdaterConfiguration? {
        guard
            let feedURLString,
            let publicKey,
            !publicKey.isEmpty,
            publicKey != placeholderPublicKey,
            let keyData = Data(base64Encoded: publicKey),
            keyData.count == 32,
            let feedURL = URL(string: feedURLString),
            feedURL.scheme == "https",
            feedURL.host?.isEmpty == false
        else {
            return nil
        }

        return SparkleUpdaterConfiguration(feedURL: feedURL, publicKey: publicKey)
    }

    static func current(bundle: Bundle = .main) -> SparkleUpdaterConfiguration? {
        validate(
            feedURLString: bundle.object(forInfoDictionaryKey: "SUFeedURL") as? String,
            publicKey: bundle.object(forInfoDictionaryKey: "SUPublicEDKey") as? String
        )
    }
}

extension KeyboardShortcuts.Name {
    static let toggleScratchpad = Self(
        "toggleScratchpad",
        initial: .init(.backslash, modifiers: [.option])
    )
    static let toggleHome = Self(
        "toggleHome",
        initial: .init(.backslash, modifiers: [.command, .option])
    )
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, MenuBarControllerDelegate {
    private let bootstrap = AppBootstrap()
    private let onboardingCoordinator = OnboardingCoordinator()
    private var menuBarController: MenuBarController?
    private nonisolated(unsafe) var globalShortcutObserver: (any NSObjectProtocol)?
    private nonisolated(unsafe) var appActiveObserver: (any NSObjectProtocol)?
#if RASC_SPARKLE
    private var updaterController: SPUStandardUpdaterController?
#endif

    deinit {
        if let globalShortcutObserver { NotificationCenter.default.removeObserver(globalShortcutObserver) }
        if let appActiveObserver { NotificationCenter.default.removeObserver(appActiveObserver) }
    }

    override init() {
        #if DEBUG
        TestHostIsolation.installIfNeeded()
        #endif
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        #if DEBUG
        if TestHostIsolation.isAppTestHost {
            if !TestHostIsolation.isInstalled {
                fatalError("Rasc test host launched without isolated storage")
            }
            return
        }
        if RefineReviewCommandLine.runIfRequested() { return }
        if RefineEvalLanguageResolverCommandLine.runIfRequested() { return }
        if RefineEvalCommandLine.runIfRequested() { return }
        if VoiceEvalCommandLine.runIfRequested() { return }
        #endif

        GlobalShortcutMigration.migrateFromPreviousDefaultIfNeeded()
        GlobalShortcutStore.shared.migrateLegacyPreferencesIfNeeded()
        GlobalShortcutStore.shared.seedVoiceDefaultsIfNeeded()
        AppThemeApplicator.applyStoredTheme()
        SettingsWindowPresentation.installIfNeeded()
        SettingsWindowPresentation.onSettingsWindowWillPresent = { [weak self] in
            await self?.bootstrap.prepareForSettingsPresentation()
        }
        menuBarController = MenuBarController(delegate: self)
        #if RASC_SPARKLE
        if SparkleUpdaterConfiguration.current() != nil,
           NSClassFromString("SPUStandardUpdaterController") != nil {
            let controller = SPUStandardUpdaterController(
                startingUpdater: true,
                updaterDelegate: self,
                userDriverDelegate: self
            )
            updaterController = controller
            AppUpdaterState.shared.configure(
                isConfigured: true,
                automaticallyChecks: controller.updater.automaticallyChecksForUpdates,
                onCheck: { [weak self] in self?.checkForUpdates() },
                onToggleAutomaticChecks: { [weak controller] enabled in
                    controller?.updater.automaticallyChecksForUpdates = enabled
                    if enabled {
                        controller?.updater.resetUpdateCycleAfterShortDelay()
                    }
                }
            )
        } else {
            AppUpdaterState.shared.configure(
                isConfigured: false,
                automaticallyChecks: false,
                onCheck: { [weak self] in self?.checkForUpdates() },
                onToggleAutomaticChecks: { _ in }
            )
        }
        #else
        AppUpdaterState.shared.configure(
            isConfigured: false,
            automaticallyChecks: false,
            onCheck: { [weak self] in self?.checkForUpdates() },
            onToggleAutomaticChecks: { _ in }
        )
        #endif
        InternalShortcutStore.shared.applyToMainMenu()
        VoiceCapture.shared.onRefreshGlobalModifiers = { [weak self] in
            self?.refreshGlobalModifierDispatcher()
        }
        bootstrap.start()

        let forceResetOnboarding = ProcessInfo.processInfo.arguments.contains("-resetOnboarding")
        #if RASC_EFFICIENCY_BENCHMARK
        EfficiencyBenchmarkCommandLine.prepareBeforeOnboardingIfRequested()
        #endif
        #if DEBUG
        let showScratchpad = ProcessInfo.processInfo.arguments.contains("-showScratchpad")
        #endif
        Task { @MainActor in
            await onboardingCoordinator.prepare(
                bootstrap: bootstrap,
                forceReset: forceResetOnboarding
            )
            #if RASC_EFFICIENCY_BENCHMARK
            if EfficiencyBenchmarkCommandLine.isRequested {
                EfficiencyBenchmarkCommandLine.scheduleRun(bootstrap: bootstrap)
                return
            }
            #endif
            #if DEBUG
            if showScratchpad {
                await bootstrap.awaitPanel()?.show()
            }
            #endif
        }

        KeyboardShortcuts.onKeyDown(for: .toggleScratchpad) {
            VoiceCapture.shared.noteExternalChordInput()
        }
        KeyboardShortcuts.onKeyUp(for: .toggleScratchpad) { [weak self] in
            self?.triggerScratchpadShortcut()
        }

        KeyboardShortcuts.onKeyDown(for: .toggleHome) {
            VoiceCapture.shared.noteExternalChordInput()
        }
        KeyboardShortcuts.onKeyUp(for: .toggleHome) { [weak self] in
            self?.triggerHomeShortcut()
        }

        globalShortcutObserver = NotificationCenter.default.addObserver(
            forName: GlobalShortcutStore.didChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.refreshGlobalModifierDispatcher()
                VoiceCapture.shared.refreshShortcut()
            }
        }
        appActiveObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                VoiceCapture.shared.refreshAccessibilityStatus()
                VoiceCapture.shared.refreshMicrophonePermissionStatusIfNeeded()
                self?.refreshGlobalModifierDispatcher()
            }
        }
        refreshGlobalModifierDispatcher()
    }

    private func triggerScratchpadShortcut() {
        Task { @MainActor [weak self] in
            guard let self else { return }
            if self.bootstrap.hasLoadFailure {
                self.bootstrap.retryIfFailed()
                return
            }
            if self.onboardingCoordinator.shouldFlashShortcutKeycap() {
                self.onboardingCoordinator.flashShortcutKeycap()
            }
            if await self.onboardingCoordinator.handleGlobalShortcut() {
                return
            }
            guard let panel = await self.bootstrap.awaitPanel() else { return }
            await panel.toggle()
        }
    }

    private func triggerHomeShortcut() {
        Task { @MainActor [weak self] in
            guard let self else { return }
            if self.bootstrap.hasLoadFailure {
                self.bootstrap.retryIfFailed()
                return
            }
            await self.bootstrap.toggleHome()
        }
    }

    private func refreshGlobalModifierDispatcher() {
        let bindings = GlobalShortcutStore.shared.activeModifierBindings { action in
            switch action {
            case .toggleScratchpad, .toggleHome:
                return true
            case .voiceScratchpad, .voiceDictate:
                return VoiceCapture.shared.enabled
            }
        }
        GlobalModifierDispatcher.shared.sync(bindings: bindings, onTrigger: { [weak self] action in
            switch action {
            case .toggleScratchpad:
                self?.triggerScratchpadShortcut()
            case .toggleHome:
                self?.triggerHomeShortcut()
            case .voiceScratchpad:
                VoiceCapture.shared.activate(intent: .scratchpad, fromShortcut: true)
            case .voiceDictate:
                VoiceCapture.shared.activate(intent: .dictate, fromShortcut: true)
            }
        }, onHold: { action, event in
            VoiceCapture.shared.handleModifierHold(event, intent: action == .voiceDictate ? .dictate : .scratchpad)
        })
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func startNewScratch() {
        Task { @MainActor in
            await bootstrap.awaitPanel()?.startNewScratch()
        }
    }

    func openSearch() {
        Task { @MainActor in
            await bootstrap.awaitPanel()?.openSearch()
        }
    }

    func openCommandPalette() {
        Task { @MainActor in
            await bootstrap.awaitPanel()?.openCommandPalette()
        }
    }

    private var activeKeyScratchpadPanel: PanelController? {
        guard let panel = bootstrap.panelIfReady(),
              panel.panel.isVisible,
              panel.panel.isKeyWindow
        else {
            return nil
        }
        return panel
    }

    func refine() {
        activeKeyScratchpadPanel?.startRefinement()
    }

    func keepActiveNote() {
        guard let panel = activeKeyScratchpadPanel else { return }
        Task { @MainActor in
            await panel.keepActiveNote()
        }
    }

    func unkeepActiveNote() {
        guard let panel = activeKeyScratchpadPanel else { return }
        Task { @MainActor in
            await panel.unkeepActiveNote()
        }
    }

    func copyActiveNote() {
        guard let panel = activeKeyScratchpadPanel else { return }
        Task { @MainActor in
            await panel.copyActiveNote()
        }
    }

    func shareActiveNote() {
        activeKeyScratchpadPanel?.shareActiveNote()
    }

    func exportThought() {
        Task { await bootstrap.exportThought() }
    }

    func exportThoughts() {
        Task { await bootstrap.exportThoughts() }
    }

    func discardActiveNote() {
        guard let panel = activeKeyScratchpadPanel else { return }
        Task { @MainActor in
            await panel.discardActiveNote()
        }
    }

    func openSettings() {
        Task { @MainActor in
            await bootstrap.openSettings()
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if VoiceCapture.shared.hasUnsavedAudio {
            let alert = NSAlert()
            alert.messageText = "Voice Capture is still in progress"
            alert.informativeText = "Finish or cancel the capture before quitting Rasc."
            alert.runModal()
            return .terminateCancel
        }
        Task { @MainActor [weak self] in
            let voiceFlushed = await VoiceCapture.shared.flushForTermination()
            let didFlush = await self?.bootstrap.panelIfReady()?.flushForTermination() ?? true
            if didFlush && voiceFlushed {
                await self?.bootstrap.checkpointForTermination()
                sender.reply(toApplicationShouldTerminate: true)
            } else {
                let alert = NSAlert()
                alert.messageText = "Rasc couldn't save your latest changes."
                alert.informativeText = "The app will remain open so you can retry."
                alert.alertStyle = .critical
                alert.runModal()
                sender.reply(toApplicationShouldTerminate: false)
            }
        }
        return .terminateLater
    }

    func openHome() {
        Task { @MainActor in
            await bootstrap.openHome()
        }
    }

    func toggleHome() {
        Task { @MainActor in
            await bootstrap.toggleHome()
        }
    }

    func menuBarOpenScratch() {
        Task { @MainActor in
            if onboardingCoordinator.shouldInterceptPanelToggle(),
               await onboardingCoordinator.handleGlobalShortcut() {
                return
            }
            await bootstrap.awaitPanel()?.show()
        }
    }

    func menuBarOpenHome() {
        openHome()
    }

    func menuBarExportThoughts() {
        exportThoughts()
    }

    func menuBarNewScratch() {
        startNewScratch()
    }

    func menuBarOpenSearch() {
        openSearch()
    }

    func menuBarOpenSettings() {
        openSettings()
    }

    func menuBarCheckForUpdates() {
        checkForUpdates()
    }

    func checkForUpdates() {
        #if RASC_SPARKLE
        if let updaterController {
            updaterController.checkForUpdates(nil)
            return
        }
        #endif
        let alert = NSAlert()
        alert.messageText = "Automatic updates aren't available in this copy."
        alert.informativeText = "Check rasc.app for the latest version of Rasc."
        alert.alertStyle = .informational
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Open rasc.app")
        if alert.runModal() == .alertSecondButtonReturn, let url = URL(string: "https://rasc.app") {
            NSWorkspace.shared.open(url)
        }
    }

    func menuBarSendFeedback() {
        BetaFeedback.open()
    }

    func menuBarQuit() {
        NSApp.terminate(nil)
    }

    var menuBarNeedsStorageRecovery: Bool {
        bootstrap.hasLoadFailure
    }

    func menuBarRetryStorageRecovery() {
        bootstrap.start()
    }

    #if DEBUG
    func menuBarResetOnboarding() {
        onboardingCoordinator.resetOnboardingStateOnly()
    }
    #endif
}

#if RASC_SPARKLE
extension AppDelegate: SPUUpdaterDelegate, SPUStandardUserDriverDelegate {
    nonisolated var supportsGentleScheduledUpdateReminders: Bool { true }

    nonisolated func standardUserDriverShouldHandleShowingScheduledUpdate(
        _ update: SUAppcastItem,
        andInImmediateFocus immediateFocus: Bool
    ) -> Bool {
        // Surface scheduled updates passively in Home and the menu bar instead
        // of interrupting typing or recording with an unsolicited alert.
        false
    }

    nonisolated func standardUserDriverWillHandleShowingUpdate(
        _ handleShowingUpdate: Bool,
        forUpdate update: SUAppcastItem,
        state: SPUUserUpdateState
    ) {
        let display = update.displayVersionString
        let build = update.versionString
        Task { @MainActor in
            AppUpdaterState.shared.markUpdateAvailable(displayVersion: display, buildVersion: build)
        }
    }

    func updater(_ updater: SPUUpdater, didFindValidUpdate item: SUAppcastItem) {
        AppUpdaterState.shared.markUpdateAvailable(
            displayVersion: item.displayVersionString,
            buildVersion: item.versionString
        )
    }

    func updaterDidNotFindUpdate(_ updater: SPUUpdater, error: any Error) {
        AppUpdaterState.shared.clearAvailableUpdate()
    }

    func updater(
        _ updater: SPUUpdater,
        userDidMake choice: SPUUserUpdateChoice,
        forUpdate updateItem: SUAppcastItem,
        state: SPUUserUpdateState
    ) {
        switch choice {
        case .install, .skip:
            AppUpdaterState.shared.clearAvailableUpdate()
        case .dismiss:
            AppUpdaterState.shared.markUpdateAvailable(
                displayVersion: updateItem.displayVersionString,
                buildVersion: updateItem.versionString
            )
        @unknown default:
            break
        }
    }
}
#endif
