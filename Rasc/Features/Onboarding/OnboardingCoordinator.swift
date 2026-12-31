import RascCore
import AppKit
import AVFoundation
import Foundation

@MainActor
@Observable
final class OnboardingCoordinator {
    static let replayNotification = Notification.Name("RascReplayOnboarding")

    private let store: OnboardingStore
    private let activeNoteStore: ActiveNoteStore
    private let windowFrameStore: WindowFrameStore
    private let loginItemController: LoginItemController
    private let windowController = OnboardingWindowController()
    private let voiceCapture: VoiceCapture
    private let shortcutStore: GlobalShortcutStore
    private let microphoneStatusProvider: @Sendable () -> AVAuthorizationStatus
    private let accessibilityTrusted: @Sendable () -> Bool
    private let refineAvailabilityCheck: @Sendable () async -> Bool
    private let requestMicrophoneAccessHandler: @Sendable () async -> Bool
    private let presentUIWindows: Bool
    @ObservationIgnored private nonisolated(unsafe) var replayObserver: (any NSObjectProtocol)?

    private weak var bootstrap: AppBootstrap?
    private weak var panelController: PanelController?
    private var practiceScreen: NSScreen?

    private(set) var isActive = false
    private(set) var isReplaying = false
    private(set) var presentedStep: OnboardingStep = .welcome
    private(set) var captureSubstep: OnboardingCaptureSubstep = .waitingForShortcut
    private(set) var scratchpadGuidance = OnboardingScratchpadGuidance.inactive
    private(set) var isYieldingForShortcut = false
    private(set) var shortcutKeycapPressed = false
    private var shortcutKeycapFlashTask: Task<Void, Never>?
    private(set) var loginItemState = LoginItemState.disabled
    private(set) var loginItemError: String?
    private(set) var isUpdatingLoginItem = false

    private(set) var environment: OnboardingEnvironment
    private(set) var selectedFocus: OnboardingFocus
    private(set) var practiceWasKept = false
    private(set) var isRequestingMicrophone = false
    private var practiceMeaningfulTextEntered = false
    private var practiceRefineAttemptedOrSkipped = false
    private var preReplayActiveNoteID: UUID?

    var isWaitingForShortcut: Bool {
        isActive
            && (presentedStep == .capturePractice || presentedStep == .refinePractice)
            && (captureSubstep == .waitingForShortcut || captureSubstep == .waitingToResume)
    }

    var isLivePracticeActive: Bool {
        isActive
            && (presentedStep == .capturePractice || presentedStep == .refinePractice)
            && (captureSubstep == .liveCapture || captureSubstep == .liveResume)
    }

    var showsVoiceStepInFlow: Bool {
        environment.isVoiceSupported && selectedFocus == .scratchpadAndVoice
    }

    var showsDictateStepInFlow: Bool {
        showsVoiceStepInFlow && voiceCapture.enabled
    }

    var progressStepCount: Int {
        guard showsVoiceStepInFlow else { return 2 }
        return showsDictateStepInFlow ? 4 : 3
    }

    var isVoiceEnabled: Bool {
        voiceCapture.enabled
    }

    var voiceCaptureSession: VoiceCapture {
        voiceCapture
    }

    var shortcutStoreInstance: GlobalShortcutStore {
        shortcutStore
    }

    /// The Voice steps already say when the model is ready.
    var showsVoiceModel: Bool {
        isActive && [.voiceSetup, .dictatePractice, .completion].contains(presentedStep)
    }

    var voiceIsPending: Bool {
        voiceCapture.enabled && voiceCapture.voiceSetup != .installed && voiceCapture.voiceSetup != .unchecked
    }

    /// Never claims more than is true: notes work from the first second, Voice needs its model.
    var completionTitle: String {
        voiceIsPending ? String(localized: "Your notes are ready.") : String(localized: "You’re ready.")
    }

    var voiceSetupState: VoiceCapture.Setup {
        voiceCapture.voiceSetup
    }

    var voiceDownloadSizeBytes: Int64 {
        voiceCapture.downloadBytes(of: voiceCapture.chosenReader)
    }

    var dictationDelivery: VoiceDictationDelivery {
        voiceCapture.dictationDelivery
    }

    var dictationAlsoCopiesToClipboard: Bool {
        voiceCapture.dictationAlsoCopiesToClipboard
    }

    var dictationSaveCopyInRasc: Bool {
        voiceCapture.standaloneKeepsHistory
    }

    var needsAccessibilityForScratchpadShortcut: Bool {
        shortcutStore.trigger(for: .toggleScratchpad)?.needsAccessibilityPermission == true
            && !environment.isAccessibilityTrusted
    }

    var needsAccessibilityForVoiceSetup: Bool {
        guard !environment.isAccessibilityTrusted else { return false }
        let hasDictateShortcut = shortcutStore.trigger(for: .voiceDictate) != nil
        let insertWithDictate = hasDictateShortcut && voiceCapture.dictationDelivery == .insertAtCursor
        let modifierVoice =
            shortcutStore.trigger(for: .voiceScratchpad)?.needsAccessibilityPermission == true
            || shortcutStore.trigger(for: .voiceDictate)?.needsAccessibilityPermission == true
        return insertWithDictate || modifierVoice
    }

    init(
        store: OnboardingStore = OnboardingStore(),
        activeNoteStore: ActiveNoteStore = ActiveNoteStore(),
        windowFrameStore: WindowFrameStore = WindowFrameStore(),
        loginItemController: LoginItemController = LoginItemController(),
        voiceCapture: VoiceCapture = .shared,
        shortcutStore: GlobalShortcutStore = .shared,
        isVoiceSupported: Bool = VoiceCapture.isSupported,
        presentUIWindows: Bool = true,
        microphoneStatus: (@Sendable () -> AVAuthorizationStatus)? = nil,
        microphoneAuthorized: (@Sendable () -> Bool)? = nil,
        accessibilityTrusted: @escaping @Sendable () -> Bool = {
            ModifierShortcutAccess.isTrusted
        },
        refineAvailabilityCheck: @escaping @Sendable () async -> Bool = {
            let provider = FoundationModelsRefinementProvider()
            let availability = await provider.availability(
                for: RefinementRequest(
                    snapshot: NoteSnapshot(noteID: UUID(), revision: 0, text: "status check")
                )
            )
            return availability == .available
        },
        requestMicrophoneAccessHandler: @escaping @Sendable () async -> Bool = {
            await AVCaptureDevice.requestAccess(for: .audio)
        }
    ) {
        self.store = store
        self.activeNoteStore = activeNoteStore
        self.windowFrameStore = windowFrameStore
        self.loginItemController = loginItemController
        self.voiceCapture = voiceCapture
        self.shortcutStore = shortcutStore
        self.presentUIWindows = presentUIWindows
        if let microphoneStatus {
            self.microphoneStatusProvider = microphoneStatus
        } else if let microphoneAuthorized {
            self.microphoneStatusProvider = { microphoneAuthorized() ? .authorized : .notDetermined }
        } else {
            self.microphoneStatusProvider = { AVCaptureDevice.authorizationStatus(for: .audio) }
        }
        self.accessibilityTrusted = accessibilityTrusted
        self.refineAvailabilityCheck = refineAvailabilityCheck
        self.requestMicrophoneAccessHandler = requestMicrophoneAccessHandler

        let initialEnvironment = OnboardingEnvironment(
            isVoiceSupported: isVoiceSupported,
            isVoiceModelInstalled: voiceCapture.voiceSetup == .installed || voiceCapture.voiceSetup == .preparing,
            microphoneStatus: self.microphoneStatusProvider(),
            isAccessibilityTrusted: accessibilityTrusted(),
            isRefineAvailable: false
        )
        self.environment = initialEnvironment
        if let savedFocus = store.focus {
            self.selectedFocus = isVoiceSupported ? savedFocus : .scratchpadOnly
        } else {
            self.selectedFocus = isVoiceSupported ? .scratchpadAndVoice : .scratchpadOnly
        }
        self.practiceWasKept = store.practiceKept
        self.practiceMeaningfulTextEntered = store.meaningfulTextEntered

        windowController.onWindowClosedByUser = { [weak self] in
            self?.dismissByWindowClose()
        }

        if presentUIWindows {
            replayObserver = NotificationCenter.default.addObserver(
                forName: Self.replayNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor in
                    await self?.replayOnboarding()
                }
            }
        }
    }

    deinit {
        if let replayObserver {
            NotificationCenter.default.removeObserver(replayObserver)
        }
    }

    func prepare(
        bootstrap: AppBootstrap,
        forceReset: Bool
    ) async {
        self.bootstrap = bootstrap

        let panel = await bootstrap.awaitPanel()
        panelController = panel

        guard let repository = panel?.repository else { return }

        let hasSavedNotes: Bool
        do {
            hasSavedNotes = try await repository.fetchMostRecent() != nil
        } catch {
            hasSavedNotes = false
        }

        let shouldPresent = OnboardingEligibility.shouldPresentOnboarding(
            OnboardingEligibility.Context(
                store: store,
                activeNoteStore: activeNoteStore,
                hasSavedNotes: hasSavedNotes,
                hasSavedWindowFrame: windowFrameStore.hasSavedFrame,
                forceReset: forceReset
            )
        )

        guard shouldPresent else {
            await refreshEnvironmentAsync()
            return
        }

        refreshEnvironmentSync()
        activateOnboardingSession(restoringProgress: true)
        Task { @MainActor [weak self] in
            await self?.refreshEnvironmentAsync()
        }
    }

    func replayOnboarding() async {
        if panelController == nil, let panel = await bootstrap?.awaitPanel() {
            panelController = panel
        }
        preReplayActiveNoteID = activeNoteStore.noteID
        refreshEnvironmentSync()
        isReplaying = true
        if let savedFocus = store.focus {
            selectedFocus = environment.isVoiceSupported ? savedFocus : .scratchpadOnly
        } else {
            selectedFocus = environment.isVoiceSupported ? .scratchpadAndVoice : .scratchpadOnly
        }
        practiceWasKept = false
        practiceMeaningfulTextEntered = false
        practiceRefineAttemptedOrSkipped = false
        activateOnboardingSession(restoringProgress: false)
        Task { @MainActor [weak self] in
            await self?.refreshEnvironmentAsync()
        }
    }

    func resetOnboardingStateOnly() {
        isReplaying = false
        store.resetOnboardingStateOnly()
        selectedFocus = environment.isVoiceSupported ? .scratchpadAndVoice : .scratchpadOnly
        practiceWasKept = false
        practiceMeaningfulTextEntered = false
        practiceRefineAttemptedOrSkipped = false
        refreshEnvironmentSync()
        activateOnboardingSession(restoringProgress: false)
    }

    func skipSetup() {
        let wasReplaying = isReplaying
        isReplaying = false
        if !wasReplaying {
            store.markCompleted()
        } else if !practiceMeaningfulTextEntered && !practiceWasKept {
            activeNoteStore.noteID = preReplayActiveNoteID
        }
        preReplayActiveNoteID = nil
        tearDown(preservePracticeNote: wasReplaying)
    }

    func dismissByWindowClose() {
        let wasReplaying = isReplaying
        isReplaying = false
        if !wasReplaying {
            store.markCompleted()
        } else if !practiceMeaningfulTextEntered && !practiceWasKept {
            activeNoteStore.noteID = preReplayActiveNoteID
        }
        preReplayActiveNoteID = nil
        tearDown(preservePracticeNote: wasReplaying)
    }

    func selectFocus(_ focus: OnboardingFocus) {
        let resolved: OnboardingFocus = environment.isVoiceSupported ? focus : .scratchpadOnly
        selectedFocus = resolved
        if !isReplaying {
            store.focus = resolved
        }
    }

    /// The explicit yes to the speech model: the download starts here and goes on behind the practice.
    func startWithVoice() {
        selectFocus(.scratchpadAndVoice)
        enableVoiceSetup()
        continueFromWelcome()
    }

    func startWithNotes() {
        selectFocus(.scratchpadOnly)
        continueFromWelcome()
    }

    func continueFromWelcome() {
        refreshEnvironmentSync()
        if !isReplaying {
            store.focus = selectedFocus
            store.persistProgress(step: .capturePractice, captureSubstep: .waitingForShortcut)
        }
        presentedStep = .capturePractice
        captureSubstep = .waitingForShortcut
        isYieldingForShortcut = true
        windowController.resignKey()
        Task { await refreshEnvironmentAsync() }
    }

    func continueFromShortcut() {
        continueFromWelcome()
    }

    func skipScratchpadPractice() {
        advanceAfterPractice()
    }

    func openScratchpadForPracticeDirectly() async {
        _ = await handleGlobalShortcut()
    }

    func continueFromResumeCard() {
        if !isReplaying {
            store.resumeCompleted = true
        }
        advanceAfterPractice()
    }

    func enableVoiceSetup() {
        guard environment.isVoiceSupported else { return }
        if !isReplaying {
            store.voiceOptedIn = true
        }
        voiceCapture.enableAndDownloadIfMissing()
        refreshEnvironmentSync()
    }

    func downloadVoiceModel() {
        guard environment.isVoiceSupported else { return }
        voiceCapture.enableAndDownloadIfMissing()
        refreshEnvironmentSync()
    }

    func requestMicrophonePermission() async {
        guard !isRequestingMicrophone else { return }
        if environment.isMicrophoneDenied {
            openMicrophoneSettings()
            return
        }
        isRequestingMicrophone = true
        defer { isRequestingMicrophone = false }
        let granted = await requestMicrophoneAccessHandler()
        let liveStatus = microphoneStatusProvider()
        if liveStatus == .denied || liveStatus == .restricted {
            environment.microphoneStatus = liveStatus
        } else if granted || liveStatus == .authorized {
            environment.microphoneStatus = .authorized
        } else {
            environment.microphoneStatus = .denied
        }
    }

    func openMicrophoneSettings() {
        voiceCapture.openMicrophoneSettings()
    }

    func requestAccessibilityPermission() {
        voiceCapture.requestAccessibilityForInsertion()
        refreshEnvironmentSync()
    }

    func openAccessibilitySettings() {
        voiceCapture.openAccessibilitySettings()
        refreshEnvironmentSync()
    }

    func beginAccessibilityTrustWatchIfNeeded() {
        guard needsAccessibilityForScratchpadShortcut || needsAccessibilityForVoiceSetup else {
            voiceCapture.stopAccessibilityTrustWatch()
            return
        }
        voiceCapture.beginAccessibilityTrustWatch()
    }

    func stopAccessibilityTrustWatch() {
        voiceCapture.stopAccessibilityTrustWatch()
    }

    func continueFromVoiceSetup() {
        if showsDictateStepInFlow {
            advanceToDictatePractice()
        } else {
            advanceToCompletion()
        }
    }

    func skipVoiceSetup() {
        advanceToCompletion()
    }

    func continueFromDictatePractice() {
        advanceToCompletion()
    }

    func skipDictatePractice() {
        advanceToCompletion()
    }

    func finish() {
        let wasReplaying = isReplaying
        isReplaying = false
        if !wasReplaying {
            store.markCompleted()
        }
        tearDown(preservePracticeNote: true)
        Task { @MainActor [weak self] in
            await self?.bootstrap?.openHome()
        }
    }

    func enableLaunchAtLogin() {
        setLaunchAtLogin(true)
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        isUpdatingLoginItem = true
        loginItemError = nil
        defer { isUpdatingLoginItem = false }

        do {
            try loginItemController.setEnabled(enabled)
            refreshLoginItemState()
        } catch {
            refreshLoginItemState()
            loginItemError = enabled
                ? String(localized: "Couldn't enable Launch at Login. You can try again in Settings.")
                : String(localized: "Couldn't update Launch at Login. You can change it in Settings.")
        }
    }

    func handleGlobalShortcut() async -> Bool {
        guard isWaitingForShortcut else { return false }

        if captureSubstep == .waitingToResume {
            captureSubstep = .liveResume
            if !isReplaying {
                store.persistProgress(step: .capturePractice, captureSubstep: .liveResume)
            }
            isYieldingForShortcut = false
            if presentUIWindows { windowController.hide() }

            var guidance = OnboardingScratchpadGuidance(isActive: true)
            guidance.showEmptyHint = false
            guidance.showRefineHint = false
            guidance.showEscapeHint = true
            guidance.showKeepHint = true
            guidance.isResumeBeat = true
            guidance.canShowRefineHint = environment.isRefineAvailable
            guidance.isVoiceSupported = environment.isVoiceSupported
            guidance.isVoiceEnabled = voiceCapture.enabled
            scratchpadGuidance = guidance
            panelController?.scratchpadGuidance = guidance

            await panelController?.reopenCurrentScratchForOnboarding()
            practiceScreen = panelController?.panel.screen
            return true
        }

        captureSubstep = .liveCapture
        if !isReplaying {
            store.persistProgress(step: .capturePractice, captureSubstep: .liveCapture)
        }
        isYieldingForShortcut = false
        if presentUIWindows { windowController.hide() }

        var guidance = OnboardingScratchpadGuidance(isActive: true)
        guidance.canShowRefineHint = environment.isRefineAvailable
        guidance.isVoiceSupported = environment.isVoiceSupported
        guidance.isVoiceEnabled = voiceCapture.enabled
        scratchpadGuidance = guidance
        panelController?.scratchpadGuidance = guidance

        await panelController?.startNewScratchForOnboarding()
        practiceScreen = panelController?.panel.screen
        return true
    }

    func shouldInterceptPanelToggle() -> Bool {
        isWaitingForShortcut
    }

    func shouldFlashShortcutKeycap() -> Bool {
        isActive && (presentedStep == .shortcut || isWaitingForShortcut)
    }

    func flashShortcutKeycap() {
        shortcutKeycapFlashTask?.cancel()
        shortcutKeycapPressed = true
        shortcutKeycapFlashTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(140))
            guard !Task.isCancelled else { return }
            shortcutKeycapPressed = false
        }
    }

    #if DEBUG
    func restoreVoiceSetupForTest() {
        activateOnboardingSession(restoringProgress: true)
    }
    #endif

    func refreshEnvironmentSync() {
        environment.microphoneStatus = microphoneStatusProvider()
        environment.isAccessibilityTrusted = accessibilityTrusted()
        environment.isVoiceModelInstalled = voiceCapture.voiceSetup == .installed || voiceCapture.voiceSetup == .preparing
        voiceCapture.refreshAccessibilityStatus()
        if presentedStep == .completion {
            refreshLoginItemState()
        }
    }

    func refreshEnvironmentAsync() async {
        refreshEnvironmentSync()
        environment.isRefineAvailable = await refineAvailabilityCheck()
    }

    // MARK: - OnboardingPanelDelegate

    func panelDidShow() {
        guard isLivePracticeActive else { return }
        if presentUIWindows { windowController.hide() }
    }

    func panelDidHide() {
        guard isLivePracticeActive else { return }

        scratchpadGuidance = .inactive
        panelController?.scratchpadGuidance = .inactive

        if captureSubstep == .liveResume {
            if !isReplaying { store.resumeCompleted = true }
            advanceAfterPractice()
            return
        }

        if practiceWasKept || (!isReplaying && store.practiceKept) {
            if !isReplaying { store.resumeCompleted = true }
            advanceAfterPractice()
            return
        }

        if practiceMeaningfulTextEntered || (!isReplaying && store.meaningfulTextEntered) {
            captureSubstep = .waitingToResume
            if !isReplaying {
                store.persistProgress(step: .capturePractice, captureSubstep: .waitingToResume)
            }
            isYieldingForShortcut = true
            presentWindow()
        } else {
            captureSubstep = .waitingForShortcut
            if !isReplaying {
                store.persistProgress(step: .capturePractice, captureSubstep: .waitingForShortcut)
            }
            isYieldingForShortcut = true
            presentWindow()
        }
    }

    func sessionTextDidChange(_ text: String) {
        guard isLivePracticeActive else { return }
        guard captureSubstep == .liveCapture else { return }

        if OnboardingMeaningfulInput.isMeaningful(text) {
            practiceMeaningfulTextEntered = true
            if !isReplaying { store.meaningfulTextEntered = true }
            scratchpadGuidance.showEmptyHint = false
            scratchpadGuidance.showRefineHint = environment.isRefineAvailable
            scratchpadGuidance.showEscapeHint = true
            panelController?.scratchpadGuidance = scratchpadGuidance
        } else if practiceMeaningfulTextEntered {
            practiceMeaningfulTextEntered = false
            if !isReplaying && !store.practiceKept && !store.refineAttempted {
                store.meaningfulTextEntered = false
            }
            scratchpadGuidance.showEmptyHint = true
            scratchpadGuidance.showRefineHint = false
            scratchpadGuidance.showEscapeHint = false
            panelController?.scratchpadGuidance = scratchpadGuidance
        }
    }

    func sessionSurfaceDidChange(_ surface: ScratchpadSession.Surface) {
        guard isLivePracticeActive else { return }

        switch surface {
        case .refining:
            practiceRefineAttemptedOrSkipped = true
            if !isReplaying { store.refineAttempted = true }
            scratchpadGuidance.showRefineHint = false
            scratchpadGuidance.unavailablePresentation = nil
            panelController?.scratchpadGuidance = scratchpadGuidance
            presentedStep = .refinePractice
            if !isReplaying {
                store.persistProgress(step: .refinePractice, captureSubstep: captureSubstep)
            }
        case .refinementPreview:
            practiceRefineAttemptedOrSkipped = true
            if !isReplaying { store.refineAttempted = true }
            scratchpadGuidance.showRefineHint = false
            panelController?.scratchpadGuidance = scratchpadGuidance
        case .message:
            break
        case .editor:
            if practiceRefineAttemptedOrSkipped || (!isReplaying && (store.refineAttempted || store.refineSkipped)) {
                scratchpadGuidance.showEscapeHint = true
                if captureSubstep == .liveResume {
                    scratchpadGuidance.showKeepHint = true
                }
                panelController?.scratchpadGuidance = scratchpadGuidance
            }
        default:
            break
        }
    }

    func sessionMessageDidShow(_ message: RefinementMessage?) {
        guard isLivePracticeActive, let message else { return }

        switch message {
        case .alreadyUseful:
            practiceRefineAttemptedOrSkipped = true
            if !isReplaying { store.refineAttempted = true }
            scratchpadGuidance.showRefineHint = false
            scratchpadGuidance.showEscapeHint = true
            panelController?.scratchpadGuidance = scratchpadGuidance
        case .unavailable(let reason):
            practiceRefineAttemptedOrSkipped = true
            if !isReplaying { store.refineAttempted = true }
            scratchpadGuidance.showRefineHint = false
            scratchpadGuidance.unavailablePresentation = OnboardingRefineUnavailablePresentation(reason)
            panelController?.scratchpadGuidance = scratchpadGuidance
        case .couldNotRefine, .couldNotSafelyRefineSelection, .couldNotSaveRefinement, .contextTooLarge, .unsupportedLanguage,
             .instructionNotApplied:
            practiceRefineAttemptedOrSkipped = true
            if !isReplaying { store.refineAttempted = true }
            scratchpadGuidance.showRefineHint = false
            scratchpadGuidance.showEscapeHint = true
            panelController?.scratchpadGuidance = scratchpadGuidance
        case .nothingToRefine, .multipleSelection, .containsImages:
            break
        }
    }

    func sessionDidKeepNote() {
        guard isLivePracticeActive else { return }
        if !isReplaying { store.practiceKept = true }
        practiceWasKept = true
    }

    func dismissRefineUnavailable() {
        practiceRefineAttemptedOrSkipped = true
        if !isReplaying { store.refineSkipped = true }
        scratchpadGuidance.unavailablePresentation = nil
        scratchpadGuidance.showRefineHint = false
        scratchpadGuidance.showEscapeHint = true
        panelController?.scratchpadGuidance = scratchpadGuidance
        presentedStep = .refinePractice
        if !isReplaying {
            store.persistProgress(step: .refinePractice, captureSubstep: captureSubstep)
        }
    }

    func openRefineSystemSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.Siri") else { return }
        NSWorkspace.shared.open(url)
    }

    #if DEBUG
    /// The offscreen gallery draws one step at a time.
    func previewStep(_ step: OnboardingStep) {
        presentedStep = step
    }
    #endif

    // MARK: - Private

    private func activateOnboardingSession(restoringProgress: Bool) {
        panelController?.onboardingDelegate = self
        scratchpadGuidance = .inactive
        panelController?.scratchpadGuidance = .inactive
        if restoringProgress {
            restorePersistedState()
        } else {
            presentedStep = .welcome
            captureSubstep = .waitingForShortcut
        }
        isActive = true
        presentWindow()
    }

    private func restorePersistedState() {
        presentedStep = store.step == .finished ? .welcome : store.step
        if presentedStep == .shortcut {
            presentedStep = .capturePractice
        }
        captureSubstep = store.captureSubstep
        practiceWasKept = store.practiceKept

        if let savedFocus = store.focus {
            selectedFocus = environment.isVoiceSupported ? savedFocus : .scratchpadOnly
        }

        if presentedStep == .capturePractice || presentedStep == .refinePractice {
            if captureSubstep == .liveResume || store.meaningfulTextEntered {
                captureSubstep = .waitingToResume
            } else {
                captureSubstep = .waitingForShortcut
            }
        }

        if presentedStep == .voiceSetup {
            if !showsVoiceStepInFlow {
                presentedStep = .completion
            } else if voiceCapture.enabled, voiceCapture.voiceSetup == .unchecked {
                voiceCapture.checkSetup(prepare: true)
            }
        }

        if presentedStep == .dictatePractice {
            if !showsDictateStepInFlow {
                presentedStep = .completion
            } else if voiceCapture.enabled, voiceCapture.voiceSetup == .unchecked {
                voiceCapture.checkSetup(prepare: true)
            }
        }

        if presentedStep == .completion {
            refreshLoginItemState()
        }
    }

    private func presentWindow() {
        guard presentUIWindows else { return }
        windowController.show(coordinator: self)
        if isWaitingForShortcut {
            isYieldingForShortcut = true
            windowController.resignKey()
        }
    }

    private func advanceAfterPractice() {
        refreshEnvironmentSync()
        if showsVoiceStepInFlow {
            presentedStep = .voiceSetup
            captureSubstep = .waitingForShortcut
            isYieldingForShortcut = false
            if !isReplaying {
                store.persistProgress(step: .voiceSetup)
            }
            if voiceCapture.enabled, voiceCapture.voiceSetup == .unchecked {
                voiceCapture.checkSetup(prepare: true)
            }
            presentWindow()
        } else {
            advanceToCompletion()
        }
    }

    private func advanceToDictatePractice() {
        refreshEnvironmentSync()
        guard showsDictateStepInFlow else {
            advanceToCompletion()
            return
        }
        presentedStep = .dictatePractice
        captureSubstep = .waitingForShortcut
        isYieldingForShortcut = false
        if !isReplaying {
            store.persistProgress(step: .dictatePractice)
        }
        beginAccessibilityTrustWatchIfNeeded()
        presentWindow()
    }

    private func advanceToCompletion() {
        presentedStep = .completion
        captureSubstep = .waitingForShortcut
        isYieldingForShortcut = false
        if !isReplaying {
            store.persistProgress(step: .completion)
        }
        refreshLoginItemState()
        presentWindow()
    }

    private func tearDown(preservePracticeNote: Bool) {
        isActive = false
        isYieldingForShortcut = false
        scratchpadGuidance = .inactive
        panelController?.scratchpadGuidance = .inactive
        panelController?.onboardingDelegate = nil
        if presentUIWindows { windowController.close() }

        if !preservePracticeNote {
            // Skip setup intentionally leaves no tutorial artifacts behind.
        }
    }

    private func refreshLoginItemState() {
        loginItemState = loginItemController.state()
    }
}

@MainActor
protocol OnboardingPanelDelegate: AnyObject {
    func panelDidShow()
    func panelDidHide()
    func sessionTextDidChange(_ text: String)
    func sessionSurfaceDidChange(_ surface: ScratchpadSession.Surface)
    func sessionMessageDidShow(_ message: RefinementMessage?)
    func sessionDidKeepNote()
    func dismissRefineUnavailable()
    func openRefineSystemSettings()
}

extension OnboardingCoordinator: OnboardingPanelDelegate {}
