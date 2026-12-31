import RascCore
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
    private let servicesProvider = RascServicesProvider()
    private nonisolated(unsafe) var globalShortcutObserver: (any NSObjectProtocol)?
    private nonisolated(unsafe) var appActiveObserver: (any NSObjectProtocol)?
    private var meetingSession: MeetingSession?
    private var meetingWindow: MeetingWindowController?
    private var meetingCallWatcher: MeetingCallWatcher?
    private var meetingObserver: MeetingStatusObserver?
    private let meetingRelaunchGate = MeetingRelaunchGate()
    /// Between one call's transcript and the next, no meeting is active for a moment.
    private var isStartingNextMeeting = false
    private var meetingHoldsRelaunch: Bool {
        isStartingNextMeeting || meetingSession.map { MeetingStatus($0).holdsRelaunch } == true || isTranscribingFile
    }
    /// Also while its words are not saved yet.
    private var isTranscribingFile: Bool { meetingWindow?.model.files?.isOccupied == true }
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
        ExternalCommandRouter.shared.handler = { [weak self] command throws(ExternalCommandError) in
            guard let self else { throw .notReady }
            try await self.performExternalCommand(command)
        }
    }

    func applicationWillFinishLaunching(_ notification: Notification) {
        #if DEBUG
        if TestHostIsolation.isAppTestHost { return }
        #endif
        // Registered before launch completes so a `rasc://` URL that launches Rasc is handled.
        NSAppleEventManager.shared().setEventHandler(
            self,
            andSelector: #selector(handleGetURLEvent(_:withReplyEvent:)),
            forEventClass: AEEventClass(kInternetEventClass),
            andEventID: AEEventID(kAEGetURL)
        )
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
        if UIGalleryCommandLine.runIfRequested() { return }
        if UIFilmCommandLine.runIfRequested() { return }
        if MeetingAudioCheckCommandLine.runIfRequested() { return }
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
        NSApp.servicesProvider = servicesProvider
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
        VoiceCapture.shared.onModelReady = { [weak self] in
            VoiceReadyNotice.present(
                for: .shared,
                showsCapsule: self?.onboardingCoordinator.showsVoiceModel != true
            )
        }
        bootstrap.onPanelReady = { [weak self] panel in
            guard let self, self.hasPreparedOnboarding else { return }
            self.configureMeeting(on: panel)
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
            self.hasPreparedOnboarding = true
            if let panel = await bootstrap.awaitPanel() {
                self.configureMeeting(on: panel)
            }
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

        ChordPress.register(.toggleScratchpad) { [weak self] in self?.triggerScratchpadShortcut() }
        ChordPress.register(.toggleHome) { [weak self] in self?.triggerHomeShortcut() }
        ClipboardPanelController.shared.installShortcut()
        ClipboardPanelController.shared.saveThought = { [weak self] in await self?.bootstrap.saveThought($0) ?? false }
        ClipboardHistory.shared.start()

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
                self?.meetingSession?.refreshPermissions()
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
            case .clipboardHistory:
                return ClipboardHistory.shared.isEnabled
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
            case .clipboardHistory:
                ClipboardPanelController.shared.toggle()
            }
        }, onHold: { action, event in
            VoiceCapture.shared.handleModifierHold(event, intent: action == .voiceDictate ? .dictate : .scratchpad)
        }, allowsQuietHold: {
            // Starting sooner saves the first word; finishing sooner could only cut a recording short.
            VoiceCapture.shared.phase != .listening
        })
    }

    @objc private func handleGetURLEvent(_ event: NSAppleEventDescriptor, withReplyEvent reply: NSAppleEventDescriptor) {
        // Only the three documented actions are accepted; anything else is ignored.
        guard let string = event.paramDescriptor(forKeyword: keyDirectObject)?.stringValue,
              let command = RascURL.command(from: string)
        else { return }
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                try await self.performExternalCommand(command)
            } catch {
                ExternalCommandAlert.present(error)
                return
            }
            if case .newThought(text: .some) = command {
                self.returnFocusAfterBackgroundCapture()
            }
        }
    }

    /// Opening a URL can bring Rasc forward even though saving text shows no window.
    /// Give focus back so the app the user was working in stays in front.
    private func returnFocusAfterBackgroundCapture() {
        guard NSApp.isActive, NSApp.keyWindow == nil, NSApp.modalWindow == nil,
              bootstrap.panelIfReady()?.panel.isVisible != true,
              !bootstrap.homeIsVisible
        else { return }
        NSApp.deactivate()
    }

    /// Entry point for App Intents, `rasc://` URLs and the Services menu. Each case uses
    /// the same path as the equivalent menu bar or shortcut action.
    func performExternalCommand(_ command: ExternalCommand) async throws(ExternalCommandError) {
        #if DEBUG
        if TestHostIsolation.isAppTestHost { throw .notReady }
        #endif
        switch command {
        case .newThought(text: nil):
            guard let panel = await bootstrap.awaitPanel() else { throw .storageUnavailable }
            await panel.startNewScratch()
        case .newThought(text: let text?):
            guard let panel = await bootstrap.awaitPanel() else { throw .storageUnavailable }
            _ = try await ExternalThoughtCapture.createThought(from: text, in: panel.repository)
            bootstrap.reloadHomeIfVisible()
            panel.refreshSearchAfterVoiceCapture()
        case .openScratchpad:
            if onboardingCoordinator.shouldInterceptPanelToggle(),
               await onboardingCoordinator.handleGlobalShortcut() {
                return
            }
            guard let panel = await bootstrap.awaitPanel() else { throw .storageUnavailable }
            await panel.show()
        case .search(let query):
            guard let panel = await bootstrap.awaitPanel() else { throw .storageUnavailable }
            await panel.openSearch(query: query)
        case .startVoiceToScratchpad:
            guard VoiceCapture.isSupported else { throw .voiceUnsupported }
            guard await bootstrap.awaitPanel() != nil else { throw .storageUnavailable }
            let voice = VoiceCapture.shared
            guard voice.enabled else { throw .voiceOff }
            switch voice.voiceSetup {
            case .installed, .preparing, .unchecked:
                break
            default:
                throw .voiceModelNotReady
            }
            switch voice.phase {
            case .idle, .copied, .inserted, .insertedAndCopied, .copiedFallback:
                voice.activate(intent: .scratchpad)
            default:
                throw .voiceBusy
            }
        }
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

    private(set) lazy var noteMenu = NoteMenuState { [weak self] in
        if let panel = self?.activeKeyScratchpadPanel { return .scratchpad(panel.scratchpadSession) }
        if let home = self?.bootstrap.keyHomeSession { return .home(home) }
        return .none
    }

    func keepActiveNote() {
        if let home = bootstrap.keyHomeSession { return home.request(.keep) }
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
        if let home = bootstrap.keyHomeSession { return home.request(.copy) }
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
        if let home = bootstrap.keyHomeSession { return home.request(.discard) }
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
        let isSystemQuit = MeetingQuit.isSystemQuit(reason: MeetingQuit.currentReason)
        if VoiceCapture.shared.hasUnsavedAudio, !isSystemQuit {
            let alert = NSAlert()
            alert.messageText = String(localized: "Voice Capture is still in progress")
            // A failed recording offers Retry and Dismiss, not Finish.
            if case .issue = VoiceCapture.shared.phase {
                alert.informativeText = String(localized: "Retry or discard the recording before quitting Rasc.")
            } else {
                alert.informativeText = String(localized: "Finish or cancel the capture before quitting Rasc.")
            }
            alert.runModal()
            return .terminateCancel
        }
        let meetingDecision = MeetingQuit.decision(
            isMeetingActive: meetingSession?.state.isActive == true,
            isSystemQuit: isSystemQuit
        )
        if meetingDecision == .ask {
            NSApp.activate(ignoringOtherApps: true)
            if MeetingQuit.alert().runModal() == .alertFirstButtonReturn { return .terminateCancel }
        }
        let files = meetingWindow?.model.files
        if let loss = MeetingQuit.fileLoss(
            isRunning: files?.isRunning == true, holdsUnsaved: files?.holdsUnsaved == true, isSystemQuit: isSystemQuit
        ) {
            NSApp.activate(ignoringOtherApps: true)
            if MeetingQuit.alert(for: loss).runModal() == .alertFirstButtonReturn {
                _ = meetingWindow?.showFileInProgress()
                return .terminateCancel
            }
        }
        Task { @MainActor [weak self] in
            // A file's words get one more try, never a veto: the question was asked, or the system is leaving.
            if isSystemQuit { await files?.saveBeforeQuitting() }
            let meetingSaved = await self?.saveMeetingForTermination(bounded: isSystemQuit) ?? true
            let voiceFlushed = await VoiceCapture.shared.flushForTermination(isSystemQuit: isSystemQuit)
            let didFlush = await self?.bootstrap.panelIfReady()?.flushForTermination() ?? true
            if didFlush && voiceFlushed && meetingSaved {
                await self?.bootstrap.checkpointForTermination()
                sender.reply(toApplicationShouldTerminate: true)
            } else {
                let alert = NSAlert()
                alert.messageText = String(localized: "Rasc couldn't save your latest changes.")
                alert.informativeText = String(localized: "The app will remain open so you can retry.")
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
        alert.messageText = String(localized: "Automatic updates aren't available in this copy.")
        alert.informativeText = String(localized: "Check rasc.app for the latest version of Rasc.")
        alert.alertStyle = .informational
        alert.addButton(withTitle: String(localized: "OK"))
        alert.addButton(withTitle: String(localized: "Open rasc.app", comment: "Button that opens the website"))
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

    var menuBarMeeting: MeetingMenuState {
        guard let session = meetingSession else { return .idle }
        return MeetingMenuState(
            state: session.state, isPaused: session.isPaused, elapsedSeconds: session.elapsedSeconds,
            hasUnsavedLines: session.hasUnsavedLines
        )
    }

    func menuBarMeeting(_ command: MeetingMenuState.Command) {
        switch command {
        case .start: startMeeting()
        case .showTranscript: meetingWindow?.showLive(takingFocus: true)
        case .pause: meetingSession?.pause()
        case .resume: meetingSession?.resume()
        case .stop: stopMeeting()
        }
    }

    /// Stops a running meeting and writes what the window holds. False keeps the app open, unless the
    /// system is shutting down, which is never held.
    private func saveMeetingForTermination(bounded: Bool) async -> Bool {
        var saved = await meetingWindow?.model.flush() ?? true
        guard let meeting = meetingSession else { return saved || bounded }
        // What was typed during a meeting that already ended may still be waiting out its pause.
        await meeting.flushOwnNotes()
        if meeting.state.isActive {
            if bounded {
                Task { _ = await meeting.stopAndWait() }
                let deadline = ContinuousClock.now + .seconds(10)
                while meeting.state.isActive, ContinuousClock.now < deadline {
                    try? await Task.sleep(for: .milliseconds(50))
                }
            } else {
                _ = await meeting.stopAndWait()
            }
        }
        if await !meeting.keepNotesWithoutAMeeting(cannotWait: bounded) { saved = false }
        if meeting.hasUnsavedLines, await !meeting.retrySaving(), meetingWindow?.model.didCopyUnsaved != true {
            saved = false
            // The alert that follows needs the lines in reach.
            if !bounded { meetingWindow?.showLive(takingFocus: true) }
        }
        return saved || bounded
    }

    private func ensureMeetingSession(for panel: PanelController) -> MeetingSession {
        if let existing = meetingSession {
            return existing
        }
        let session = MeetingSession(
            repository: panel.repository,
            decoder: VoiceCapture.shared.makeMeetingDecoder(),
            onNotesMutated: { [weak self] in
                self?.bootstrap.reloadHomeIfVisible()
            },
            onShowTranscript: { [weak self] takingFocus in
                self?.meetingWindow?.showLive(takingFocus: takingFocus)
            }
        )
        session.isVoiceRecording = {
            switch VoiceCapture.shared.phase {
            case .starting, .listening, .finishing: true
            default: false
            }
        }
        meetingSession = session
        VoiceCapture.shared.onCustomWordsChanged = { [weak self, weak session] in
            session?.customWordsChanged($0)
            self?.meetingWindow?.model.files?.customWordsChanged($0)
        }
        VoiceCapture.shared.isMeetingActive = { [weak session] in session?.state.isActive == true }
        let launchedAt = Date()
        Task { [weak self] in
            try? await panel.repository.finishInterruptedMeetings(startedBefore: launchedAt)
            self?.bootstrap.reloadHomeIfVisible()
        }
        let files = FileTranscription(repository: panel.repository, decoder: VoiceCapture.shared.makeMeetingDecoder())
        files.isMeetingActive = { [weak session] in session?.state.isActive == true }
        files.isVoiceBusy = {
            switch VoiceCapture.shared.phase {
            case .checking, .starting, .listening, .finishing, .waitingForModel, .transcribing: true
            default: false
            }
        }
        files.onSleep = { VoiceCapture.shared.releaseModelWhenSafe() }
        let model = MeetingWindowModel(
            session: session, repository: panel.repository, voice: VoiceCapture.shared, files: files
        )
        model.onChooseFile = { [weak self] in self?.transcribeFile(nil) }
        files.onSaved = { [weak model] id in Task { @MainActor in await model?.fileWasSaved(id) } }
        files.onEnded = { [weak self] in
            guard let self else { return }
            self.meetingRelaunchGate.meetingChanged(isActive: self.meetingHoldsRelaunch)
        }
        model.onChanged = { [weak self] in self?.bootstrap.reloadHomeIfVisible() }
        model.onExport = { [weak self, weak panel] id in
            guard let panel, let window = self?.meetingWindow?.window else { return }
            Task { @MainActor in await panel.noteExport.exportThought(from: window) { id } }
        }
        meetingWindow = MeetingWindowController(model: model)
        session.isTranscriptVisible = { [weak self] in self?.meetingWindow?.showsLiveTranscript == true }
        meetingObserver = MeetingStatusObserver(session: session) { [weak self] old, new in
            self?.meetingChanged(from: old, to: new)
        }
        return session
    }

    /// Calls are not offered before the Welcome Guide has had its turn.
    private var hasPreparedOnboarding = false

    private func configureMeeting(on panel: PanelController) {
        let session = ensureMeetingSession(for: panel)
        panel.scratchpadSession.meetingController = session
        panel.scratchpadSession.onOpenMeeting = { [weak self] id, find in
            Task { @MainActor in
                guard let self else { return }
                if let panel = self.bootstrap.panelIfReady(), panel.panel.isVisible {
                    await panel.hide(restorePreviousApplication: false)
                }
                await self.meetingWindow?.open(noteID: id, find: find)
            }
        }
        panel.onStartMeeting = { [weak self] in self?.startMeeting() }
        panel.onStopMeeting = { [weak self] in self?.stopMeeting() }
        panel.onTranscribeFile = { [weak self] url in self?.transcribeFile(url) }
        panel.discardLiveMeeting = { [weak self, weak session] id in
            guard let session else { return nil }
            return await Self.discard(id, liveIn: session, shownBy: self?.meetingWindow?.model)
        }
        panel.onMeetingCommand = { [weak self] command in self?.menuBarMeeting(command) }
        watchForCalls(session)
    }

    /// Discards a meeting from Home the way its own window does. `nil` when `noteID` is not the one being
    /// transcribed, or when the database refused.
    static func discard(
        _ noteID: UUID, liveIn session: MeetingSession, shownBy model: MeetingWindowModel?
    ) async -> NoteDiscardReceipt? {
        guard session.activeNoteID == noteID, session.state.isActive || session.hasUnsavedLines else { return nil }
        if let model { model.discardLive() } else { session.discard() }
        _ = await session.stopAndWait()
        return session.lastDiscardReceipt
    }

    private func watchForCalls(_ session: MeetingSession) {
        guard meetingCallWatcher == nil else { return }
        let watcher = MeetingCallWatcher(session: session)
        watcher.canOffer = { MeetingCallOfferStore.isEnabled() && VoiceCapture.shared.hasSpeechModel }
        watcher.onPrompt = { [weak self] prompt in self?.show(prompt) }
        meetingCallWatcher = watcher
        watcher.start()
    }

    private func show(_ prompt: MeetingCallWatcher.Prompt?) {
        let surface = NotchSurfaceController.shared
        guard let prompt else {
            surface.hide(owner: .callPrompt)
            return
        }
        let accept: @MainActor () -> Void
        switch prompt {
        case .started:
            accept = { [weak self] in
                guard let self, let session = self.meetingSession, let window = self.meetingWindow else { return }
                self.meetingCallWatcher?.accept()
                let callApp = self.meetingCallWatcher?.acceptedAppName
                Task { await window.startQuietly(session, callApp: callApp) }
            }
        case .ended:
            accept = { [weak self] in
                self?.meetingCallWatcher?.accept()
                self?.stopMeeting()
            }
        case .next:
            accept = { [weak self] in
                guard let self, let session = self.meetingSession, let window = self.meetingWindow else { return }
                self.meetingCallWatcher?.accept()
                let callApp = self.meetingCallWatcher?.acceptedAppName
                self.isStartingNextMeeting = true
                session.stop(reason: .callEnded)
                Task {
                    _ = await session.stopAndWait()
                    await window.startQuietly(session, callApp: callApp)
                    self.isStartingNextMeeting = false
                    self.meetingRelaunchGate.meetingChanged(isActive: self.meetingHoldsRelaunch)
                }
            }
        }
        let state = prompt.displayState
        surface.update(
            displayState: state,
            actions: NotchSurfaceActions(
                onPrimaryAction: accept,
                onSecondaryAction: { [weak self] in self?.meetingCallWatcher?.dismiss() }
            ),
            owner: .callPrompt
        )
        RascAccessibility.announce("\(state.accessibilityLabel) \(state.accessibilityValue)")
    }

    private func startMeeting() {
        Task { @MainActor [weak self] in
            guard let self, let panel = await self.bootstrap.awaitPanel() else { return }
            self.configureMeeting(on: panel)
            if panel.panel.isVisible { await panel.hide(restorePreviousApplication: false) }
            self.meetingWindow?.startOrShowSession(callApp: self.meetingCallWatcher?.currentAppName)
        }
    }

    /// Without a file, asks for one; with a file already being transcribed, shows that one.
    private func transcribeFile(_ url: URL?) {
        Task { @MainActor [weak self] in
            guard let self, let panel = await self.bootstrap.awaitPanel() else { return }
            self.configureMeeting(on: panel)
            if panel.panel.isVisible { await panel.hide(restorePreviousApplication: false) }
            guard let window = self.meetingWindow, !window.showFileInProgress(), !window.refusesFile() else { return }
            if let url {
                window.transcribe(url)
            } else {
                AudioFileChooser.present { window.transcribe($0) }
            }
        }
    }

    private func stopMeeting() {
        meetingSession?.stop()
        meetingWindow?.showLive(takingFocus: NSApp.isActive)
    }

    private func meetingChanged(from old: MeetingStatus, to new: MeetingStatus) {
        menuBarController?.refreshStatusButtonAppearance()
        NotchSurfaceController.shared.setMeetingStatus(isPaused: new.isPaused, warning: new.warning)
        if let announcement = MeetingStatus.announcement(from: old, to: new) {
            RascAccessibility.announce(announcement)
        }
        meetingRelaunchGate.meetingChanged(isActive: new.holdsRelaunch || isStartingNextMeeting || isTranscribingFile)
    }
}

#if RASC_SPARKLE
extension AppDelegate: SPUUpdaterDelegate, SPUStandardUserDriverDelegate {
    /// An update never relaunches in the middle of a meeting.
    func updater(
        _ updater: SPUUpdater,
        shouldPostponeRelaunchForUpdate item: SUAppcastItem,
        untilInvokingBlock installHandler: @escaping () -> Void
    ) -> Bool {
        meetingRelaunchGate.postpone(
            isMeetingActive: meetingHoldsRelaunch,
            relaunch: installHandler
        )
    }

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

    /// A background check only names what it found. If Sparkle held on to it, a click days later would offer
    /// that version, not the newest, and no check would run until then. Ending here, the click looks again.
    func updater(_ updater: SPUUpdater, shouldProceedWithUpdate item: SUAppcastItem, updateCheck: SPUUpdateCheck) throws {
        guard updateCheck == .updatesInBackground else { return }
        AppUpdaterState.shared.markUpdateAvailable(
            displayVersion: item.displayVersionString,
            buildVersion: item.versionString
        )
        throw NSError(domain: "Rasc.Updates", code: 1, userInfo: [
            NSLocalizedDescriptionKey: "Rasc \(item.displayVersionString) is available and waits until it is asked for.",
        ])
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
