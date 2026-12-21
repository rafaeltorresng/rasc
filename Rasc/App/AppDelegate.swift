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
    #if DEBUG
    static let startMeetingNotes = Self("startMeetingNotes")
    #endif
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, MenuBarControllerDelegate {
    private let bootstrap = AppBootstrap()
    private let onboardingCoordinator = OnboardingCoordinator()
    private var menuBarController: MenuBarController?
    private let servicesProvider = RascServicesProvider()
    private nonisolated(unsafe) var globalShortcutObserver: (any NSObjectProtocol)?
    private nonisolated(unsafe) var appActiveObserver: (any NSObjectProtocol)?
    #if DEBUG
    private var meetingSession: MeetingSession?
    private var meetingPostCallLoadTask: Task<Void, Never>?
    #endif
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
            #if DEBUG
            if MeetingUIFeatureFlag.isEnabled(), let panel = await bootstrap.awaitPanel() {
                self.configureMeetingNotes(on: panel)
            }
            #endif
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

        #if DEBUG
        if MeetingUIFeatureFlag.isEnabled() {
            KeyboardShortcuts.onKeyUp(for: .startMeetingNotes) { [weak self] in
                self?.toggleMeetingNotesFromShortcut()
            }
        }
        #endif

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
                #if DEBUG
                self?.meetingSession?.refreshPermissions()
                #endif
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
            switch voice.setup {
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
            #if DEBUG
            if let meeting = self?.meetingSession, meeting.state.isActive {
                _ = await meeting.stopAndWait()
            }
            #endif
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

    var menuBarIsMeetingActive: Bool {
        meetingSession?.state.isActive == true
    }

    func menuBarStartMeetingNotes() {
        startMeetingNotes()
    }

    func menuBarStopMeetingNotes() {
        stopMeetingNotes()
    }

    private func ensureMeetingSession(for panel: PanelController) -> MeetingSession {
        if let existing = meetingSession {
            return existing
        }
        let session = MeetingSession(
            repository: panel.repository,
            decoder: VoiceCapture.shared.makeMeetingDecoder(),
            onOpenNote: { [weak self] noteID in
                guard let panel = await self?.bootstrap.awaitPanel() else { return }
                await panel.openNote(id: noteID)
            },
            onPostCallReady: { [weak self] postCall in
                guard let panel = self?.bootstrap.panelIfReady() else { return }
                if panel.scratchpadSession.currentNoteID == postCall.noteID {
                    panel.scratchpadSession.activeMeetingPostCallInfo = postCall
                }
            },
            onNotesMutated: { [weak self] in
                self?.bootstrap.reloadHomeIfVisible()
            }
        )
        session.isVoiceRecording = {
            switch VoiceCapture.shared.phase {
            case .starting, .listening, .finishing: true
            default: false
            }
        }
        session.canDiscardEmptyNote = { [weak self] noteID in
            guard let scratchpad = self?.bootstrap.panelIfReady()?.scratchpadSession,
                  scratchpad.currentNoteID == noteID
            else { return true }
            do {
                try await scratchpad.flush()
            } catch {
                return false
            }
            return scratchpad.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        session.onEmptyNoteDiscarded = { [weak self] noteID in
            guard let panel = self?.bootstrap.panelIfReady(),
                  panel.scratchpadSession.currentNoteID == noteID
            else { return true }
            guard panel.scratchpadSession.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            else { return false }
            await panel.abandonActiveNoteIfMatching(id: noteID)
            return true
        }
        meetingSession = session
        return session
    }

    private func configureMeetingNotes(on panel: PanelController) {
        let session = ensureMeetingSession(for: panel)
        panel.scratchpadSession.meetingController = session
        panel.scratchpadSession.onShapeMeeting = { [weak self, weak panel] targetNoteID in
            guard let self, let panel else { return }
            self.shapeMeetingNotes(noteID: targetNoteID, on: panel)
        }
        panel.scratchpadSession.onActiveNoteChanged = { [weak self, weak panel] note in
            guard let self, let panel else { return }
            self.loadPostCallInfoIfNeeded(for: note, on: panel)
        }
        panel.onStartMeetingNotes = { [weak self] in self?.startMeetingNotes() }
        panel.onStopMeetingNotes = { [weak self] in self?.stopMeetingNotes() }

        if panel.scratchpadSession.currentNoteOrigin == .meeting,
           let id = panel.scratchpadSession.currentNoteID {
            let currentNote = Note(
                id: id,
                content: panel.scratchpadSession.text,
                createdAt: Date(),
                updatedAt: Date(),
                deletedAt: nil,
                keptAt: panel.scratchpadSession.activeNoteKeptAt,
                origin: .meeting
            )
            loadPostCallInfoIfNeeded(for: currentNote, on: panel)
        }
    }

    private func loadPostCallInfoIfNeeded(for note: Note?, on panel: PanelController) {
        meetingPostCallLoadTask?.cancel()
        meetingPostCallLoadTask = nil
        guard let note, note.origin == .meeting else {
            return
        }
        guard let session = meetingSession else { return }
        if session.state.isActive && session.activeNoteID == note.id {
            return
        }
        let targetID = note.id
        meetingPostCallLoadTask = Task { @MainActor [weak panel] in
            let info = await session.loadPostCallInfo(for: targetID)
            guard !Task.isCancelled,
                  let panel,
                  panel.scratchpadSession.currentNoteID == targetID
            else { return }
            panel.scratchpadSession.activeMeetingPostCallInfo = info
        }
    }

    private func startMeetingNotes() {
        guard MeetingUIFeatureFlag.isEnabled() else { return }
        Task { @MainActor [weak self] in
            guard let self, let panel = await self.bootstrap.awaitPanel() else { return }
            self.configureMeetingNotes(on: panel)
            await panel.show()
            self.meetingSession?.requestStart()
        }
    }

    private func stopMeetingNotes() {
        meetingSession?.stop()
    }

    private func toggleMeetingNotesFromShortcut() {
        guard MeetingUIFeatureFlag.isEnabled() else { return }
        if meetingSession?.state.isActive == true {
            stopMeetingNotes()
        } else {
            startMeetingNotes()
        }
    }

    private func shapeMeetingNotes(noteID: UUID?, on panel: PanelController) {
        guard let meetingSession else { return }
        Task { @MainActor [weak panel] in
            guard let panel else { return }
            let scratchpad = panel.scratchpadSession
            try? await scratchpad.flush()
            guard let draft = scratchpad.beginMeetingShape() else { return }
            let targetNoteID = noteID ?? draft.noteID
            let outcome = await meetingSession.shapeMeeting(noteID: targetNoteID, currentNotes: draft.text)
            switch outcome {
            case let .preview(result, metadata, originalNotes):
                scratchpad.presentMeetingShapeResult(
                    result,
                    metadata: metadata,
                    for: draft.requestID,
                    noteID: draft.noteID,
                    expectedText: originalNotes,
                    expectedRevision: draft.revision
                )
            case .noChange:
                scratchpad.presentMeetingShapeResult(
                    RefinementResult(decision: .noChange, kind: .alreadyGood, text: draft.text),
                    metadata: RefinementMetadata(provider: "foundation-models", modelIdentifier: "system-language-model.default", promptVersion: MeetingShapePrompt.version),
                    for: draft.requestID,
                    noteID: draft.noteID,
                    expectedText: draft.text,
                    expectedRevision: draft.revision
                )
            case let .message(text):
                scratchpad.finishMeetingShape(requestID: draft.requestID, message: text)
            }
        }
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
