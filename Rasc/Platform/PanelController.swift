import RascCore
import AppKit
import Carbon.HIToolbox
import CoreGraphics
import SwiftUI

struct PanelOcclusionWindow: Equatable, Sendable {
    var ownerPID: pid_t
    var ownerName: String
    var layer: Int
    var width: CGFloat
    var height: CGFloat
    var bounds: CGRect = .zero
}

enum ScratchpadPanelLevelPolicy {
    static let modalLayer = NSWindow.Level.modalPanel.rawValue

    static func level(
        homeIsVisible: Bool,
        appIsActive: Bool,
        menuIsTracking: Bool,
        systemInteractionNeedsPriority: Bool = false,
        otherRascWindowIsKey: Bool = false
    ) -> NSWindow.Level {
        if systemInteractionNeedsPriority || otherRascWindowIsKey || (homeIsVisible && appIsActive) {
            return .normal
        }
        if menuIsTracking {
            return .floating
        }
        return .screenSaver
    }

    /// Alerts, menus, and authorization windows sit between modal level and the menu bar.
    /// Menu-bar strips and the Dock are always present and must not lower the scratchpad.
    static func systemInteractionNeedsPriority(
        windows: [PanelOcclusionWindow],
        ourPID: pid_t,
        panelScreenBounds: CGRect? = nil
    ) -> Bool {
        let ignoredOwners: Set<String> = ["Window Server", "Dock"]
        for window in windows where window.ownerPID != ourPID {
            guard window.layer >= modalLayer else { continue }
            if ignoredOwners.contains(window.ownerName) { continue }
            if let panelScreenBounds, !window.bounds.isEmpty, !panelScreenBounds.intersects(window.bounds) {
                continue
            }
            // Menu bars and app strips sit above modal level but are not dialogs.
            if window.height < 120 { continue }
            if window.width >= 900, window.height < 200 { continue }
            return true
        }
        return false
    }
}

private struct PanelKeySnapshot: Sendable {
    var keyCode: UInt16
    var isRepeat: Bool
    var isCommandW: Bool
    var shortcut: InternalShortcut?
}

@MainActor
final class PanelController: NSObject, NSWindowDelegate {
    let panel: ScratchpadPanel
    let repository: NoteRepository
    lazy var noteExport = NoteExportController(repository: repository)

    private let session: ScratchpadSession
    private let windowFrameStore: WindowFrameStore
    private let occlusionWindowsProvider: @MainActor () -> [PanelOcclusionWindow]
    private let otherRascWindow: @MainActor (NSWindow) -> NSWindow?
    private var hostingController: NSHostingController<AnyView>?
    private var previousApplication: NSRunningApplication?
    private nonisolated(unsafe) var defaultObservers: [NSObjectProtocol] = []
    private nonisolated(unsafe) var workspaceObservers: [NSObjectProtocol] = []
    private nonisolated(unsafe) var keyMonitor: Any?
    private var heldKeyFilter = HeldKeyFilter()
    private var homeIsVisible = false
    private var menuIsTracking = false
    private nonisolated(unsafe) var occlusionTimer: Timer?
    private nonisolated(unsafe) var deferredReleaseTask: Task<Void, Never>?
    private nonisolated(unsafe) var memoryPressureSource: DispatchSourceMemoryPressure?

    deinit {
        deferredReleaseTask?.cancel()
        memoryPressureSource?.cancel()
        occlusionTimer?.invalidate()
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
        }
        for observer in defaultObservers {
            NotificationCenter.default.removeObserver(observer)
        }
        for observer in workspaceObservers {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
        }
    }
    weak var onboardingDelegate: OnboardingPanelDelegate?
    var onOpenHome: (() -> Void)?
    var onOpenSettings: (() -> Void)?
    var onOpenDictationHistory: (() -> Void)?
    var onVoiceCapture: (() -> Void)?
    var onVoiceDictate: (() -> Void)?
    var onStartMeeting: (() -> Void)?
    /// `nil` asks for the file first.
    var onTranscribeFile: ((URL?) -> Void)?
    var discardLiveMeeting: (@MainActor (UUID) async -> NoteDiscardReceipt?)?
    var onStopMeeting: (() -> Void)?
    var onMeetingCommand: ((MeetingMenuState.Command) -> Void)?
    var onVoiceCaptureShortcut: ((NSEvent) -> Bool)?
    var onDidHide: (() -> Void)?
    var onNotesMutated: (() -> Void)?
    var onHomeReturnSectionShown: (() -> Void)?

    var scratchpadGuidance: OnboardingScratchpadGuidance = .inactive {
        didSet {
            session.scratchpadGuidance = scratchpadGuidance
        }
    }

    init(
        repository: NoteRepository,
        refinementProvider: any RefinementProvider = FoundationModelsRefinementProvider(),
        windowFrameStore: WindowFrameStore = .scratchpad(),
        occlusionWindowsProvider: @escaping @MainActor () -> [PanelOcclusionWindow] = PanelController.onScreenOcclusionWindows,
        otherRascWindow: @escaping @MainActor (NSWindow) -> NSWindow? = PanelController.otherRascWindow(than:),
        includesVoiceCapture: @escaping @MainActor () -> Bool = { VoiceCapture.shared.enabled }
    ) {
        self.repository = repository
        session = ScratchpadSession(
            repository: repository,
            refinementProvider: refinementProvider,
            includesVoiceCapture: includesVoiceCapture
        )
        self.windowFrameStore = windowFrameStore
        self.occlusionWindowsProvider = occlusionWindowsProvider
        self.otherRascWindow = otherRascWindow
        panel = ScratchpadPanel(
            contentRect: NSRect(origin: .zero, size: RascWindowMetrics.scratchpadDefault),
            styleMask: [.titled, .resizable, .fullSizeContentView, .nonactivatingPanel],
            backing: .buffered,
            defer: true
        )

        super.init()

        panel.onBeforeOrderFront = { [weak self] in
            self?.ensureHostingControllerAttached()
        }
        wireSessionObservation()
        configurePanel()
        observeDisplayChanges()
        observeActivation()
        observeMemoryPressure()
        installKeyMonitor()
    }

    @discardableResult
    private func ensureHostingControllerAttached() -> NSHostingController<AnyView> {
        if let hostingController {
            if hostingController.view.superview !== panel.contentView,
               let container = panel.contentView {
                hostingController.view.frame = container.bounds
                container.addSubview(hostingController.view, positioned: .below, relativeTo: container.subviews.first)
            }
            return hostingController
        }
        let session = self.session
        let onboardingActions = self.onboardingScratchpadActions()
        let rootView = RascAppearanceView {
            ScratchpadView(
                session: session,
                onEscape: { [weak self] in
                    Task {
                        await self?.hide()
                    }
                },
                onPaletteCommand: { [weak self] command in
                    self?.handlePaletteCommand(command)
                },
                onOpenHome: { [weak self] in
                    self?.onOpenHome?()
                },
                onKeep: { [weak self] in
                    Task { await self?.keepActiveNote() }
                },
                onUnkeep: { [weak self] in
                    Task { await self?.unkeepActiveNote() }
                }
            )
            .environment(\.onboardingScratchpadActions, onboardingActions)
            .environment(\.meetingRowInfoLoader) { [repository = self.repository] ids in
                (try? await repository.fetchMeetingRowInfo(noteIDs: ids)) ?? [:]
            }
            .environment(\.meetingSnippetLoader) { [repository = self.repository] ids, query in
                (try? await repository.searchMeetingSnippets(for: ids, matching: query)) ?? [:]
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }

        let controller = NSHostingController(rootView: AnyView(rootView))
        controller.sizingOptions = [.minSize]
        hostingController = controller
        if let container = panel.contentView {
            controller.view.frame = container.bounds
            controller.view.autoresizingMask = [.width, .height]
            container.addSubview(controller.view, positioned: .below, relativeTo: container.subviews.first)
        }
        panel.layoutIfNeeded()
        return controller
    }

    private func scheduleDeferredHostingRelease() {
        deferredReleaseTask?.cancel()
        deferredReleaseTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .seconds(4)) } catch { return }
            self?.releaseHiddenHostingControllerIfNeeded()
        }
    }

    private func releaseHiddenHostingControllerIfNeeded() {
        guard !panel.isVisible, !isHiding, panel.attachedSheet == nil, let hostingController else { return }
        hostingController.view.removeFromSuperview()
        self.hostingController = nil
        Task.detached(priority: .utility) {
            malloc_zone_pressure_relief(nil, 0)
        }
    }

    private func observeMemoryPressure() {
        let source = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
        source.setEventHandler { [weak self] in
            Task { @MainActor [weak self] in
                self?.releaseHiddenHostingControllerIfNeeded()
            }
        }
        source.resume()
        memoryPressureSource = source
    }

    var contentHostingSizingOptions: NSHostingSizingOptions {
        ensureHostingControllerAttached().sizingOptions
    }

    private var lastAutoHeight: CGFloat?
    private var presentationGeneration = 0
    private var isHiding = false
    private var isApplyingProgrammaticFrame = false

    var scratchpadSession: ScratchpadSession {
        session
    }

    func toggle() async {
        if panel.isVisible {
            await hide()
        } else {
            await show()
        }
    }

    func show() async {
        if !panel.isVisible {
            do {
                try await session.restore()
            } catch NoteRepository.PersistenceError.structuredContentRequiresDocument {
                session.markStructuredContentUnavailable()
            } catch {
                AppDiagnostics.panelRestoreFailed()
                session.markLoadFailed()
            }
        }

        presentPanel()
    }

    func startNewScratch(with text: String = "") async {
        do {
            try await session.startNewScratch(with: text)
        } catch {
            if session.saveErrorMessage == nil {
                session.markLoadFailed()
            }
        }

        presentPanel()
    }

    func openSearch(query: String = "") async {
        do {
            if !panel.isVisible {
                try await session.restore()
            }
            try await session.openSearch(query: query)
        } catch {
            if !panel.isVisible {
                session.markLoadFailed()
            }
        }

        presentPanel()
    }

    func startNewScratchForOnboarding() async {
        do {
            try await session.startNewScratch()
        } catch {
            if session.saveErrorMessage == nil {
                session.markLoadFailed()
            }
        }

        presentPanel()
    }

    func reopenCurrentScratchForOnboarding() async {
        if !panel.isVisible {
            do {
                try await session.restore()
            } catch {
                if session.saveErrorMessage == nil {
                    session.markLoadFailed()
                }
            }
        }

        presentPanel()
    }

    func openCommandPalette() async {
        if !panel.isVisible {
            do {
                try await session.restore()
            } catch {
                session.markLoadFailed()
            }
        }

        session.openCommandPalette()
        presentPanel()
    }

    func startRefinement() {
        guard panel.isVisible else { return }
        session.startRefinement()
    }

    func openSettings() {
        session.requestSettingsPresentation()
    }

    func keepActiveNote() async {
        do {
            let outcome = try await session.keepActiveNote()
            onNotesMutated?()
            onboardingDelegate?.sessionDidKeepNote()
            if outcome == .keptShouldHide {
                let keptIdentity = session.editorIdentity
                let keptRevision = session.contentRevision
                try? await Task.sleep(for: .milliseconds(450))
                guard panel.isVisible,
                      session.surface == .editor,
                      session.editorIdentity == keptIdentity,
                      session.contentRevision == keptRevision,
                      session.text.isEmpty
                else {
                    return
                }
                await hide()
            }
        } catch {
            session.reportCompletionFailure(.keep)
        }
    }

    func unkeepActiveNote() async {
        do {
            try await session.unkeepActiveNote()
            onNotesMutated?()
        } catch {
            session.reportCompletionFailure(.unkeep)
        }
    }

    func copyActiveNote() async {
        do {
            guard let document = try await session.documentForHandoff() else { return }
            try await NoteHandoff.copy(document)
            if document.hasImages { session.reportImageCopy(document) }
        } catch { session.reportCompletionFailure(.copy) }
    }

    func shareActiveNote() {
        Task { @MainActor in
            do {
                guard let document = try await session.documentForHandoff(), let contentView = panel.contentView else { return }
                try await NoteHandoff.presentSharePicker(for: document, relativeTo: contentView)
            } catch { session.reportCompletionFailure(.share) }
        }
    }

    func exportActiveThought() async {
        await noteExport.exportThought(from: panel) {
            try await session.activeThoughtForExport()
        }
    }

    func prepareThoughtsForExport(_ scope: NoteExportScope) async throws {
        try await session.flushForExport(scope)
    }

    func discardActiveNote() async {
        do {
            try await session.discardActiveNote(undoManager: panel.undoManager)
            onNotesMutated?()
        } catch {
            session.reportCompletionFailure(.discard)
        }
    }

    func abandonActiveNoteIfMatching(id: UUID) async {
        await session.abandonActiveNoteIfMatching(id: id)
    }

    func refreshActiveNoteIfMatching(id: UUID) async {
        await session.refreshActiveNoteIfMatching(id: id)
    }

    func noteHomeVisibility(_ isVisible: Bool) {
        homeIsVisible = isVisible
        updatePanelLevel()
    }

    @discardableResult
    func openNote(id: UUID) async -> Bool {
        do {
            if panel.isVisible {
                try await session.flush()
            }
            let opened = try await session.openNote(id: id)
            guard opened else { return false }
        } catch NoteRepository.PersistenceError.structuredContentRequiresDocument {
            session.markStructuredContentUnavailable()
            presentPanel()
            return false
        } catch {
            // Retry reloads after a failed load, which would replace text that could not be saved.
            if session.saveErrorMessage == nil { session.markLoadFailed() }
            presentPanel()
            return false
        }

        presentPanel()
        return true
    }

    /// Opens the thought and starts Refine. The suggestion stays in the existing preview until it is accepted.
    func refineNote(id: UUID) async {
        guard await openNote(id: id) else { return }
        startRefinement()
    }

    func openCapturedScratch(id: UUID, interrupted: Bool) async -> Bool {
        func canOpen() -> Bool {
            NSApp.modalWindow == nil && NSApp.keyWindow?.attachedSheet == nil
        }

        guard canOpen(), (try? await session.openNote(id: id, canOpen: canOpen)) == true else {
            return false
        }
        if interrupted { session.reportInterruptedVoiceCapture() }
        presentPanel()
        return true
    }

    private func presentPanel() {
        deferredReleaseTask?.cancel()
        deferredReleaseTask = nil
        ensureHostingControllerAttached()
        presentationGeneration &+= 1
        let startedAt = ContinuousClock.now
        let surfaceLabel = session.surfaceDiagnosticLabel
        AppDiagnostics.panelPresentStarted(surface: surfaceLabel)

        let currentApplication = NSRunningApplication.current
        let frontmostApplication = NSWorkspace.shared.frontmostApplication

        if frontmostApplication?.processIdentifier != currentApplication.processIdentifier {
            previousApplication = frontmostApplication
        }

        positionPanelIfNeeded()
        resizePanelForTransientSurface()
        NSApp.activate(ignoringOtherApps: true)
        updatePanelLevel(force: true)
        startOcclusionMonitoring()
        panel.orderFrontRegardless()
        panel.makeKeyAndOrderFront(nil)
        focusActiveSurface()

        let elapsed = ContinuousClock.now - startedAt
        let durationMs = Int(elapsed.components.seconds * 1_000 + elapsed.components.attoseconds / 1_000_000_000_000_000)
        AppDiagnostics.panelPresentCompleted(surface: surfaceLabel, durationMs: max(durationMs, 0))
        onboardingDelegate?.panelDidShow()
    }

    func hide(restorePreviousApplication: Bool = true) async {
        guard !isHiding, panel.attachedSheet == nil else { return }
        isHiding = true
        defer { isHiding = false }
        let generation = presentationGeneration
        session.cancelRefinement()
        session.closeCommandPalette()
        session.closeSearch()
        ListTextView.closeAllPreviews()
        do {
            try await session.flush()
        } catch {
            return
        }
        guard presentationGeneration == generation else { return }

        stopOcclusionMonitoring()

        let shouldRestorePreviousApplication = restorePreviousApplication && NSApp.isActive

        panel.orderOut(nil)
        resizePanelForTransientSurface(allowWhileHiding: true)
        if windowFrameStore.hasSavedFrame {
            windowFrameStore.save(panel)
        }

        if shouldRestorePreviousApplication {
            previousApplication?.activate(options: [])
        }

        previousApplication = nil
        onboardingDelegate?.panelDidHide()
        onDidHide?()
        scheduleDeferredHostingRelease()
    }

    func flushActiveNoteIfMatching(id: UUID) async throws {
        try await session.flushIfActiveNote(id: id)
    }

    func flushForTermination() async -> Bool {
        session.cancelRefinement()
        session.closeCommandPalette()
        if windowFrameStore.hasSavedFrame {
            windowFrameStore.save(panel)
        }
        do {
            try await session.flushForTermination()
            return true
        } catch {
            return false
        }
    }

    func windowShouldZoom(_ window: NSWindow, toFrame newFrame: NSRect) -> Bool {
        false
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        Task { [weak self] in
            await self?.hide()
        }
        return false
    }

    func windowDidMove(_ notification: Notification) {
        guard panel.isVisible, !isApplyingProgrammaticFrame else { return }
        windowFrameStore.save(panel)
    }

    func windowDidEndLiveResize(_ notification: Notification) {
        guard panel.isVisible, !isApplyingProgrammaticFrame else { return }
        windowFrameStore.save(panel)
    }

    private func configurePanel() {
        panel.delegate = self
        panel.title = "Rasc"
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.backgroundColor = .clear
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = false
        // `.screenSaver` is required for the scratchpad to appear above native fullscreen apps.
        // `.floating` stays below fullscreen Spaces; validated on macOS 26 with `.fullScreenAuxiliary`.
        updatePanelLevel(force: true)
        panel.collectionBehavior = [
            .canJoinAllSpaces,
            .canJoinAllApplications,
            .fullScreenAuxiliary,
            .stationary,
        ]
        panel.isReleasedWhenClosed = false
        for buttonType in [
            NSWindow.ButtonType.closeButton,
            .miniaturizeButton,
            .zoomButton,
        ] {
            panel.standardWindowButton(buttonType)?.isHidden = true
        }
        panel.standardWindowButton(.zoomButton)?.isEnabled = false
        panel.minSize = RascWindowMetrics.scratchpadMinimum
        panel.maxSize = RascWindowMetrics.scratchpadMaximum
    }

    /// Keep the transient panel compact when only a few rows are on screen.
    /// Switching surfaces must never move a panel the user sized themselves:
    /// auto-sizing applies only to the default height or the last height we set.
    private func resizePanelForTransientSurface(allowWhileHiding: Bool = false) {
        if isHiding && !allowWhileHiding { return }
        let currentHeight = panel.frame.size.height
        let isUserSized = currentHeight != RascWindowMetrics.scratchpadDefault.height
            && abs(currentHeight - (lastAutoHeight ?? -1)) > 0.5

        let isTransient = session.surface == .search || session.surface == .commandPalette

        let target: CGFloat?
        switch session.surface {
        case .search:
            target = RascTransientPanelSizing.searchHeight(resultCount: session.searchResults.count)
        case .commandPalette:
            target = RascTransientPanelSizing.paletteHeight(commandCount: session.filteredCommands.count)
        default:
            guard let lastAutoHeight,
                  abs(currentHeight - lastAutoHeight) < 0.5
            else {
                return
            }
            target = RascWindowMetrics.scratchpadDefault.height
        }

        guard !isUserSized, let target, abs(currentHeight - target) > 0.5 else { return }

        panel.minSize = isTransient
            ? NSSize(width: RascWindowMetrics.scratchpadMinimum.width, height: RascTransientPanelSizing.transientMinimumHeight)
            : RascWindowMetrics.scratchpadMinimum

        var frame = panel.frame
        let top = frame.maxY
        frame.size.height = target
        frame.origin.y = top - target
        withProgrammaticFrameUpdate {
            panel.setFrame(frame, display: true)
        }
        lastAutoHeight = session.surface == .editor || session.surface == .message ? nil : target
        revalidatePanelFrame(reason: "transient-resize")
    }

    private func positionPanelIfNeeded() {
        withProgrammaticFrameUpdate {
            RascWindowPlacement.placeScratchpad(
                window: panel,
                store: windowFrameStore,
                excludingProcessID: NSRunningApplication.current.processIdentifier
            )
        }
    }

    private func revalidatePanelFrame(reason: String) {
        withProgrammaticFrameUpdate {
            RascWindowPlacement.ensureScratchpadVisible(
                window: panel,
                store: windowFrameStore,
                excludingProcessID: NSRunningApplication.current.processIdentifier,
                reason: reason
            )
        }
    }

    private func withProgrammaticFrameUpdate(_ body: () -> Void) {
        let wasApplying = isApplyingProgrammaticFrame
        isApplyingProgrammaticFrame = true
        defer { isApplyingProgrammaticFrame = wasApplying }
        body()
    }

    private func installKeyMonitor() {
        // Preview Left/Right cycles Suggested → Changes → Original. Intercepted
        // before the responder chain because the preview's comparison picker
        // (an NSSegmentedControl) accepts first responder and would otherwise
        // consume the arrows. Plain Escape also dismisses surfaces like `.refining`
        // that have no focusable SwiftUI control.
        panel.escapeHandler = { [weak self] in
            self?.handleEscapeKeyDown() ?? false
        }
        panel.keyDownHandler = { [weak self] event in
            MainActor.assumeIsolated {
                if self?.onVoiceCaptureShortcut?(event) == true { return true }
                if self?.isPlainEscapeKeyDown(event) == true {
                    return self?.handleEscapeKeyDown() ?? false
                }
                return self?.handlePreviewArrowKey(event) ?? false
            }
        }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            let snapshot = PanelKeySnapshot(
                keyCode: event.keyCode,
                isRepeat: event.isARepeat,
                isCommandW: flags == .command && event.charactersIgnoringModifiers?.lowercased() == "w",
                shortcut: InternalShortcut(event: event)
            )
            let handled = MainActor.assumeIsolated {
                self?.handleKeySnapshot(snapshot) ?? false
            }
            return handled ? nil : event
        }
    }

    private func isPlainEscapeKeyDown(_ event: NSEvent) -> Bool {
        guard Int(event.keyCode) == kVK_Escape else { return false }
        let modifiers = event.modifierFlags
            .intersection(.deviceIndependentFlagsMask)
            .intersection([.command, .option, .control, .shift])
        return modifiers.isEmpty
    }

    private func handleEscapeKeyDown() -> Bool {
        guard panel.isVisible, panel.attachedSheet == nil else { return false }
        if let textView = panel.firstResponder as? NSTextView, textView.hasMarkedText() {
            return false
        }
        if !session.handleEscape() {
            Task { [weak self] in
                await self?.hide()
            }
        }
        return true
    }

    private func handlePreviewArrowKey(_ event: NSEvent) -> Bool {
        guard panel.isKeyWindow else { return false }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        // Arrow keys are "special keys" and carry the Function flag (numpad
        // arrows carry numericPad), so "plain" means none of the four
        // command-like modifiers — not an empty flag set.
        guard flags.intersection([.command, .option, .control, .shift]).isEmpty,
              let specialKey = event.specialKey else { return false }
        let offset: Int
        switch specialKey {
        case .leftArrow: offset = -1
        case .rightArrow: offset = 1
        default: return false
        }
        guard session.surface == .refinementPreview else { return false }
        session.cyclePreviewMode(by: offset)
        return true
    }

    private func handleKeySnapshot(_ snapshot: PanelKeySnapshot) -> Bool {
        if heldKeyFilter.drops(keyCode: snapshot.keyCode, isRepeat: snapshot.isRepeat) { return true }
        guard panel.isKeyWindow else { return false }
        if snapshot.isCommandW {
            Task { await hide() }
            return true
        }
        if let shortcut = snapshot.shortcut,
           let command = InternalShortcutStore.shared.command(matching: shortcut) {
            performInternalCommand(command)
            return true
        }
        return false
    }

    private func performInternalCommand(_ command: InternalCommand) {
        switch command {
        case .newScratch:
            Task { await startNewScratch() }
        case .search:
            Task { await openSearch() }
        case .refine:
            startRefinement()
        case .commandPalette:
            Task { await openCommandPalette() }
        case .keep:
            Task { await keepActiveNote() }
        }
    }

    private func observeActivation() {
        let center = NotificationCenter.default
        defaultObservers.append(
            center.addObserver(
                forName: NSApplication.didBecomeActiveNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor in
                    self?.updatePanelLevel()
                    InternalShortcutStore.shared.applyToMainMenu()
                }
            }
        )
        workspaceObservers.append(
            NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.didActivateApplicationNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor in
                    self?.updatePanelLevel()
                }
            }
        )
        defaultObservers.append(
            center.addObserver(
                forName: NSApplication.didResignActiveNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor in
                    self?.updatePanelLevel()
                }
            }
        )
        defaultObservers.append(
            center.addObserver(
                forName: NSWindow.didBecomeKeyNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.updatePanelLevel()
                }
            }
        )
        defaultObservers.append(
            center.addObserver(
                forName: NSMenu.didBeginTrackingNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor in
                    self?.menuIsTracking = true
                    self?.updatePanelLevel()
                }
            }
        )
        defaultObservers.append(
            center.addObserver(
                forName: NSMenu.didEndTrackingNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor in
                    self?.menuIsTracking = false
                    self?.updatePanelLevel()
                }
            }
        )
    }

    /// The alert or window of Rasc's own that the user is in, such as a question on Quit or the Welcome Guide.
    /// Not an image preview, which is as high as the Scratchpad, nor a meeting: notes are taken beside it.
    private static func otherRascWindow(than panel: NSWindow) -> NSWindow? {
        if let modal = NSApp.modalWindow { return modal === panel ? nil : modal }
        guard let key = NSApp.keyWindow, key !== panel, key.styleMask.contains(.titled), key.sheetParent !== panel,
              key.level.rawValue < NSWindow.Level.screenSaver.rawValue, key.identifier != MeetingWindowController.windowIdentifier
        else { return nil }
        return key
    }

    private func updatePanelLevel(force: Bool = false) {
        guard force || panel.isVisible else { return }
        // Asked for, the Scratchpad opens in front of everything.
        let otherWindow = force ? nil : otherRascWindow(panel)
        let appIsActive = NSApp.isActive
        let needsPriority = (homeIsVisible && appIsActive) ? false : systemInteractionNeedsPriority()
        let nextLevel = ScratchpadPanelLevelPolicy.level(
            homeIsVisible: homeIsVisible,
            appIsActive: appIsActive,
            menuIsTracking: menuIsTracking,
            systemInteractionNeedsPriority: needsPriority,
            otherRascWindowIsKey: otherWindow != nil
        )
        if panel.level != nextLevel {
            panel.level = nextLevel
            // A window comes to the front of the level it moves to.
            if nextLevel == .normal { otherWindow?.orderFront(nil) }
        }
    }

    private func systemInteractionNeedsPriority() -> Bool {
        ScratchpadPanelLevelPolicy.systemInteractionNeedsPriority(
            windows: occlusionWindowsProvider(),
            ourPID: ProcessInfo.processInfo.processIdentifier,
            panelScreenBounds: currentPanelScreenQuartzBounds()
        )
    }

    private func currentPanelScreenQuartzBounds() -> CGRect? {
        guard let screen = panel.screen ?? NSScreen.main ?? NSScreen.screens.first else {
            return nil
        }
        let primaryHeight = (NSScreen.screens.first { $0.frame.origin == .zero } ?? NSScreen.screens.first)?.frame.height
            ?? screen.frame.maxY
        let frame = screen.frame
        return CGRect(
            x: frame.minX,
            y: primaryHeight - frame.maxY,
            width: frame.width,
            height: frame.height
        )
    }

    private func startOcclusionMonitoring() {
        guard occlusionTimer == nil else { return }
        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            // At once: a task would wait for an alert that is running on the main actor.
            MainActor.assumeIsolated {
                self?.updatePanelLevel()
            }
        }
        timer.tolerance = 0.15
        RunLoop.main.add(timer, forMode: .common)
        occlusionTimer = timer
    }

    private func stopOcclusionMonitoring() {
        occlusionTimer?.invalidate()
        occlusionTimer = nil
    }

    private static func onScreenOcclusionWindows() -> [PanelOcclusionWindow] {
        guard let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] else {
            return []
        }
        return info.compactMap { window in
            if let alpha = window[kCGWindowAlpha as String] as? Double, alpha <= 0.01 {
                return nil
            }
            guard let ownerPID = window[kCGWindowOwnerPID as String] as? pid_t,
                  let layer = window[kCGWindowLayer as String] as? Int,
                  let bounds = window[kCGWindowBounds as String] as? [String: CGFloat]
            else {
                return nil
            }
            let width = bounds["Width"] ?? 0
            let height = bounds["Height"] ?? 0
            return PanelOcclusionWindow(
                ownerPID: ownerPID,
                ownerName: window[kCGWindowOwnerName as String] as? String ?? "",
                layer: layer,
                width: width,
                height: height,
                bounds: CGRect(
                    x: bounds["X"] ?? 0,
                    y: bounds["Y"] ?? 0,
                    width: width,
                    height: height
                )
            )
        }
    }

    private func observeDisplayChanges() {
        let workspaceCenter = NSWorkspace.shared.notificationCenter
        workspaceObservers.append(
            workspaceCenter.addObserver(
                forName: NSWorkspace.screensDidWakeNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor in
                    guard let self, self.panel.isVisible else { return }
                    self.revalidatePanelFrame(reason: "screens_did_wake")
                }
            }
        )
        defaultObservers.append(
            NotificationCenter.default.addObserver(
                forName: NSApplication.didChangeScreenParametersNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor in
                    guard let self, self.panel.isVisible else { return }
                    self.revalidatePanelFrame(reason: "screen_parameters_changed")
                }
            }
        )
    }

    private func focusActiveSurface() {
        switch session.surface {
        case .search:
            session.requestSearchFocus()
        case .commandPalette:
            session.requestCommandPaletteKeyFocus()
        case .editor, .message, .refining, .refinementPreview:
            session.requestEditorFocus()
        }
    }

    private func onboardingScratchpadActions() -> OnboardingScratchpadActions {
        OnboardingScratchpadActions(
            dismissRefineUnavailable: { [weak self] in
                Task { @MainActor in
                    self?.onboardingDelegate?.dismissRefineUnavailable()
                }
            },
            openRefineSystemSettings: { [weak self] in
                Task { @MainActor in
                    self?.onboardingDelegate?.openRefineSystemSettings()
                }
            }
        )
    }

    private func wireSessionObservation() {
        session.onTextDidChange = { [weak self] text in
            self?.onboardingDelegate?.sessionTextDidChange(text)
        }
        session.onSurfaceDidChange = { [weak self] surface in
            self?.onboardingDelegate?.sessionSurfaceDidChange(surface)
            MainActor.assumeIsolated {
                self?.resizePanelForTransientSurface()
            }
        }
        session.onSearchResultsDidChange = { [weak self] _ in
            self?.resizePanelForTransientSurface()
        }
        session.onPaletteResultsDidChange = { [weak self] _ in
            self?.resizePanelForTransientSurface()
        }
        session.onMessageDidShow = { [weak self] message in
            self?.onboardingDelegate?.sessionMessageDidShow(message)
        }
    }

    func refreshSearchAfterVoiceCapture() {
        if session.surface == .search { session.scheduleSearch() }
    }

    private func handlePaletteCommand(_ command: PaletteCommand) {
        switch command {
        case .keep:
            Task { await keepActiveNote() }
        case .unkeep:
            Task { await unkeepActiveNote() }
        case .copyNote:
            Task { await copyActiveNote() }
        case .shareNote:
            shareActiveNote()
        case .exportThought:
            Task { await exportActiveThought() }
        case .exportThoughts:
            session.closeCommandPalette()
            Task { [weak self] in
                guard let self else { return }
                await self.noteExport.exportThoughts(from: self.panel, prepare: self.prepareThoughtsForExport)
                self.focusActiveSurface()
            }
        case .discardNote:
            Task { await discardActiveNote() }
        case .newScratch:
            Task { await startNewScratch() }
        case .findNote:
            Task { await openSearch() }
        case .refine:
            startRefinement()
        case .voiceCapture:
            session.closeCommandPalette()
            onVoiceCapture?()
        case .dictate:
            session.closeCommandPalette()
            focusActiveSurface()
            Task { @MainActor [weak self] in
                for _ in 0..<12 {
                    guard let self else { return }
                    if self.panel.firstResponder is ListTextView || self.session.surface != .editor {
                        break
                    }
                    try? await Task.sleep(for: .milliseconds(10))
                }
                self?.onVoiceDictate?()
            }
        case .addToCustomWords:
            session.closeCommandPalette()
            focusActiveSurface()
            Task { @MainActor [weak self] in
                for _ in 0..<12 {
                    if let editor = self?.panel.firstResponder as? ListTextView {
                        editor.addSelectionToCustomWords(nil)
                        return
                    }
                    try? await Task.sleep(for: .milliseconds(10))
                }
            }
        case .customWords:
            session.closeCommandPalette()
            SettingsNavigation.revealCustomWords()
        case .dictationHistory:
            session.closeCommandPalette()
            onOpenDictationHistory?()
        case .clipboardHistory:
            session.closeCommandPalette()
            focusActiveSurface()
            ClipboardPanelController.shared.openFromPalette()
        case .startMeeting:
            session.closeCommandPalette()
            onStartMeeting?()
        case .transcribeFile:
            session.closeCommandPalette()
            onTranscribeFile?(nil)
        case .stopMeeting:
            session.closeCommandPalette()
            onStopMeeting?()
        case .showTranscript:
            session.closeCommandPalette()
            onMeetingCommand?(.showTranscript)
        case .pauseMeeting:
            session.closeCommandPalette()
            onMeetingCommand?(.pause)
        case .resumeMeeting:
            session.closeCommandPalette()
            onMeetingCommand?(.resume)
        case .openHome:
            session.closeCommandPalette()
            onOpenHome?()
        case .showOlderThanAWeek:
            session.closeCommandPalette()
            HomeReturnStore().showSection()
            onHomeReturnSectionShown?()
            onOpenHome?()
        case .keyboardShortcuts:
            session.closeCommandPalette()
            SettingsNavigation.revealKeyboardShortcuts()
        case .settings:
            session.closeCommandPalette()
            onOpenSettings?()
        case .appearance:
            SettingsNavigation.revealGeneral(SettingsNavigation.appearanceID)
        case .launchAtLogin:
            SettingsNavigation.revealGeneral(SettingsNavigation.startupID)
        case .databaseBackup:
            SettingsNavigation.revealGeneral(SettingsNavigation.storageID)
        case .voiceSettings:
            SettingsNavigation.revealVoiceCapture()
        case .checkForUpdates:
            AppUpdaterState.shared.checkForUpdates()
        case .welcomeGuide:
            NotificationCenter.default.post(name: OnboardingCoordinator.replayNotification, object: nil)
        case .sendFeedback:
            BetaFeedback.open()
        case .searchTypedText:
            let typed = session.commandPaletteQuery.trimmingCharacters(in: .whitespacesAndNewlines)
            Task { await openSearch(query: typed) }
        case .newScratchWithTypedText:
            let typed = session.commandPaletteQuery.trimmingCharacters(in: .whitespacesAndNewlines)
            Task { await startNewScratch(with: typed) }
        }
    }
}
