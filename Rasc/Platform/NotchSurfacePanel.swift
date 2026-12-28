import AppKit
import CoreGraphics
import SwiftUI

/// Observable display state driving `NotchSurfaceView` without recreating the hosting view.
@MainActor
final class NotchSurfaceModel: ObservableObject {
    @Published private(set) var displayState: NotchSurfaceDisplayState = .idle
    @Published private(set) var layout: NotchSurfaceLayout = .idle
    /// False while the surface is tucked behind the camera housing (or faded out as a capsule).
    @Published private(set) var isPresented = false
    private(set) var actions: NotchSurfaceActions = .none
    /// Kept beside the display state: they change rarely and only say how to read the running meeting.
    @Published private(set) var isMeetingPaused = false
    @Published private(set) var meetingWarning: String?

    func setMeetingStatus(isPaused: Bool, warning: String?) {
        if isMeetingPaused != isPaused { isMeetingPaused = isPaused }
        if meetingWarning != warning { meetingWarning = warning }
    }

    func setPresented(_ value: Bool) {
        if isPresented != value { isPresented = value }
    }

    /// Returns `true` when `displayState` or `layout` actually changed and SwiftUI was notified.
    @discardableResult
    func apply(
        displayState: NotchSurfaceDisplayState,
        layout: NotchSurfaceLayout,
        actions: NotchSurfaceActions
    ) -> Bool {
        self.actions = actions
        let stateChanged = self.displayState != displayState
        let layoutChanged = self.layout != layout
        if stateChanged {
            self.displayState = displayState
        }
        if layoutChanged {
            self.layout = layout
        }
        return stateChanged || layoutChanged
    }

    /// Updates closures without triggering a SwiftUI body re-evaluation when display state is unchanged.
    func updateActions(_ actions: NotchSurfaceActions) {
        self.actions = actions
    }
}

/// Pure helper deciding whether the panel should pass mouse events straight through to the menu bar.
enum NotchSurfaceHitTesting {
    static func shouldIgnoreMouseEvents(
        displayState: NotchSurfaceDisplayState,
        actions: NotchSurfaceActions
    ) -> Bool {
        !displayState.isInteractive(with: actions)
    }
}

/// Non-activating borderless panel that can never steal keyboard focus or appear in window cycling.
private final class NotchSurfacePanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Who is asking for the surface. A recording outranks a question about a call, which outranks a
/// running meeting; each comes back on its own when the one above it is done.
enum NotchSurfaceOwner: Int, CaseIterable, Sendable {
    case voice
    case callPrompt
    case meeting
    /// News that can wait, such as the speech model being ready.
    case notice
}

/// AppKit host for the shared notch surface used by Dictate, Voice to Scratchpad, and Meeting.
///
/// Window level trade-off: uses `.statusBar` rather than `.screenSaver` so the surface renders in
/// the menu bar / notch layer across Spaces and full-screen auxiliary windows without sitting above
/// screen-locking or critical system overlays. Some full-screen call apps may
/// cover it: raise the level only after reproducing that.
@MainActor
final class NotchSurfaceController {
    static let shared = NotchSurfaceController()

    private(set) var panel: NSPanel?
    let model = NotchSurfaceModel()

    private var activeDisplayID: CGDirectDisplayID?
    nonisolated(unsafe) private var defaultCenterObservers: [any NSObjectProtocol] = []
    nonisolated(unsafe) private var workspaceObservers: [any NSObjectProtocol] = []
    private var visibilityGeneration = 0
    private var isFadingOut = false
    private var deferredReleaseTask: Task<Void, Never>?
    private var requests: [NotchSurfaceOwner: (state: NotchSurfaceDisplayState, actions: NotchSurfaceActions)] = [:]
    private var isHovered = false
    private var hoverTask: Task<Void, Never>?
    private var settleTask: Task<Void, Never>?
    /// Fixes the display shape for tests and the film harness; nil reads the real screen.
    private let fixedScreen: NotchScreenDescriptor?
    private var meetingHoverContext: (lastSpeaker: String?, lastLine: String?, warningText: String?)?

    private var activeOwner: NotchSurfaceOwner? {
        NotchSurfaceOwner.allCases.first { requests[$0] != nil }
    }

    var isVisible: Bool {
        panel?.isVisible == true
    }

    init(fixedScreen: NotchScreenDescriptor? = nil) {
        self.fixedScreen = fixedScreen
    }

    deinit {
        for observer in defaultCenterObservers {
            NotificationCenter.default.removeObserver(observer)
        }
        for observer in workspaceObservers {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
        }
    }

    func setMeetingStatus(isPaused: Bool, warning: String?) {
        model.setMeetingStatus(isPaused: isPaused, warning: warning)
    }

    /// Provides the latest transcript line/warning so hovering a `meetingCompact` surface
    /// expands directly into `meetingExpanded` without extra caller plumbing.
    func setMeetingHoverContext(lastSpeaker: String?, lastLine: String?, warningText: String?) {
        let trimmedSpeaker = lastSpeaker?.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedLine = lastLine?.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedWarning = warningText?.trimmingCharacters(in: .whitespacesAndNewlines)
        meetingHoverContext = (
            lastSpeaker: (trimmedSpeaker?.isEmpty == false) ? trimmedSpeaker : nil,
            lastLine: (trimmedLine?.isEmpty == false) ? trimmedLine : nil,
            warningText: (trimmedWarning?.isEmpty == false) ? trimmedWarning : nil
        )
        if isHovered { applyActiveRequest() }
    }

    func update(presentation: NotchSurfacePresentation, owner: NotchSurfaceOwner = .voice) {
        let extracted = presentation.extract()
        update(displayState: extracted.displayState, actions: extracted.actions, owner: owner)
    }

    func update(
        displayState: NotchSurfaceDisplayState,
        actions: NotchSurfaceActions = .none,
        owner: NotchSurfaceOwner = .voice
    ) {
        if displayState.isIdle {
            hide(owner: owner)
            return
        }
        requests[owner] = (displayState, actions)
        if activeOwner == owner { applyActiveRequest() }
    }

    func isShowing(_ owner: NotchSurfaceOwner) -> Bool {
        requests[owner] != nil && isVisible
    }

    private func applyActiveRequest() {
        guard let owner = activeOwner, let request = requests[owner] else { return }
        applyResolvedState(displayState: request.state, actions: request.actions)
    }

    private func applyResolvedState(
        displayState rawDisplayState: NotchSurfaceDisplayState,
        actions rawActions: NotchSurfaceActions
    ) {
        let displayState = rawDisplayState.expandedForMeetingHover(
            isHovered: isHovered,
            lastSpeakerLabel: meetingHoverContext?.lastSpeaker,
            lastLine: meetingHoverContext?.lastLine,
            warningText: meetingHoverContext?.warningText
        )
        var layoutKind = displayState.layoutKind
        if isHovered, displayState.hasHoverControls(with: rawActions) {
            layoutKind = displayState.visibleLiveText == nil ? .listeningControls : .liveTextControls
        }
        var actions = rawActions
        if !rawDisplayState.opensOnHover(with: rawActions) {
            hoverTask?.cancel()
            isHovered = false
        } else {
            let callerHover = rawActions.onHoverChanged
            actions.onHoverChanged = { [weak self] hovering in
                callerHover?(hovering)
                self?.handleHoverChanged(hovering)
            }
        }

        deferredReleaseTask?.cancel()
        deferredReleaseTask = nil
        installObserversIfNeeded()

        let screen = resolveScreen(preferExisting: isVisible && !isFadingOut)
        if let screen, let id = NotchSurfaceGeometry.displayID(for: screen) {
            activeDisplayID = id
        }
        let descriptor = fixedScreen ?? screen.map(NotchScreenDescriptor.init(screen:)) ?? fallbackDescriptor()
        let targetLayout = NotchSurfaceGeometry.layout(
            for: layoutKind,
            screen: descriptor,
            labelWidth: Self.labelWidth(for: displayState),
            rowWidth: Self.controlsRowWidth(for: displayState, actions: actions)
        )
        let panel = ensurePanel()
        let wasVisible = panel.isVisible
        let wasFadingOut = isFadingOut
        isFadingOut = false

        // Always keep shadow off so the notch silhouette stays flush with the bezel.
        // The capsule is paper over the desktop and needs the system shadow.
        panel.hasShadow = targetLayout.mode == .floatingCapsule
        panel.ignoresMouseEvents = NotchSurfaceHitTesting.shouldIgnoreMouseEvents(
            displayState: displayState,
            actions: actions
        )

        // Skip redundant layout/frame updates when state and geometry are unchanged (e.g. quantized audio ticks).
        if wasVisible && !wasFadingOut
            && model.displayState == displayState
            && model.layout == targetLayout
            && model.isPresented {
            model.updateActions(actions)
            return
        }

        // An audio tick changes the ink, not the shape: leave any running morph and its settling alone.
        if wasVisible && !wasFadingOut && model.layout == targetLayout {
            model.apply(displayState: displayState, layout: targetLayout, actions: actions)
            return
        }

        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        visibilityGeneration &+= 1
        settleTask?.cancel()

        guard wasVisible else {
            // Start tucked behind the camera housing, then let the silhouette grow out of it.
            model.setPresented(false)
            model.apply(displayState: displayState, layout: targetLayout, actions: actions)
            panel.setFrame(targetLayout.panelRect, display: true)
            // The capsule fades as a window, so its shadow arrives with it. The notch needs no fade: it
            // is already black behind the housing.
            let fades = reduceMotion || targetLayout.mode == .floatingCapsule
            panel.alphaValue = fades ? 0 : 1
            panel.orderFrontRegardless()
            if fades { fade(panel, to: 1) }
            if reduceMotion {
                model.setPresented(true)
            } else {
                let generation = visibilityGeneration
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.visibilityGeneration >= generation, !self.isFadingOut,
                          !self.model.displayState.isIdle else { return }
                    self.model.setPresented(true)
                }
            }
            return
        }

        if wasFadingOut { fade(panel, to: 1) }

        // The window never animates: it covers both shapes while SwiftUI morphs the silhouette, then
        // tightens so the menu bar around it is clickable again.
        let target = targetLayout.panelRect
        if panel.frame != target {
            panel.setFrame(reduceMotion ? target : panel.frame.union(target), display: true)
        }
        model.apply(displayState: displayState, layout: targetLayout, actions: actions)
        model.setPresented(true)
        panel.orderFrontRegardless()
        if panel.frame != target {
            settleTask = Task { @MainActor [weak self] in
                do { try await Task.sleep(for: .seconds(NotchSurfaceMotion.settleDuration)) } catch { return }
                guard let self, !Task.isCancelled, !self.isFadingOut, self.isVisible else { return }
                self.panel?.setFrame(self.model.layout.panelRect, display: true)
                self.panel?.invalidateShadow()
            }
        }
    }

    /// Opens after a short rest and closes with a little grace, so passing over the menu bar does nothing.
    private func handleHoverChanged(_ hovering: Bool) {
        hoverTask?.cancel()
        guard isHovered != hovering else { return }
        hoverTask = Task { @MainActor [weak self] in
            let delay = hovering ? NotchSurfaceMotion.hoverOpenDelay : NotchSurfaceMotion.hoverCloseDelay
            do { try await Task.sleep(for: .seconds(delay)) } catch { return }
            guard let self, !Task.isCancelled, self.isVisible, !self.isFadingOut else { return }
            self.isHovered = hovering
            self.applyActiveRequest()
        }
    }

    static func labelWidth(for state: NotchSurfaceDisplayState) -> CGFloat {
        let label: String
        switch state {
        // Measured with zeros, so a ticking clock never nudges the surface.
        case .preparing: label = "0:00"
        case let .listening(_, elapsed, _, _, _, remaining):
            label = (remaining.map(NotchSurfaceDisplayState.remainingLabel) ?? NotchSurfaceDisplayState.formattedElapsed(elapsed))
                .replacing(/\d/, with: "0")
        default:
            guard let trailing = state.trailingLabel else { return 0 }
            label = trailing
        }
        let font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        return (label as NSString).size(withAttributes: [.font: font]).width
    }

    private static func questionWidth(title: String, detail: String, answers: [String]) -> CGFloat {
        func width(_ text: String, _ size: CGFloat, _ weight: NSFont.Weight) -> CGFloat {
            ceil((text as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: size, weight: weight)]).width)
        }
        let words = max(width(title, 12.5, .semibold), width(detail, 11.5, .regular))
        let buttons = answers.map { width($0, 12, .semibold) + 28 }.reduce(0, +)
        // The mark, the gaps and both insets.
        return words + buttons + 100
    }

    /// The capsule's whole row once its controls are out: what it already said, then the buttons.
    static func controlsRowWidth(for state: NotchSurfaceDisplayState, actions: NotchSurfaceActions) -> CGFloat {
        if case let .callPrompt(title, detail, decline, accept) = state {
            return questionWidth(title: title, detail: detail, answers: [decline, accept])
        }
        guard state.hasHoverControls(with: actions) else { return 0 }
        let metrics = NotchSurfaceMetrics.standard
        let titles = state.controlTitle.map { [$0] } ?? []
        let widths = titles.map { title in
            ceil((title as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 12, weight: .semibold)]).width) + 24
        } + (actions.onDismiss == nil ? [] : [RascCapsuleButtonStyle.height])
        let controls = widths.reduce(0, +) + CGFloat(max(0, widths.count - 1)) * 8
        return state.capsuleLabelOffset + max(metrics.clockWidth, ceil(labelWidth(for: state))) + metrics.controlsGap + controls
    }

    func hide(owner: NotchSurfaceOwner = .voice) {
        requests[owner] = nil
        if owner == .meeting { meetingHoverContext = nil }
        guard activeOwner == nil else {
            applyActiveRequest()
            return
        }
        guard !isFadingOut else { return }
        visibilityGeneration &+= 1
        let generation = visibilityGeneration
        removeObservers()
        hoverTask?.cancel()
        settleTask?.cancel()
        isHovered = false

        guard let panel else {
            isFadingOut = false
            activeDisplayID = nil
            model.apply(displayState: .idle, layout: .idle, actions: .none)
            return
        }

        // Disable hit-testing immediately so clicks pass through during fade-out.
        panel.ignoresMouseEvents = true

        guard panel.isVisible else {
            isFadingOut = false
            activeDisplayID = nil
            model.apply(displayState: .idle, layout: .idle, actions: .none)
            panel.orderOut(nil)
            panel.setFrame(.zero, display: false)
            scheduleDeferredRelease(generation: generation)
            return
        }

        // Retain the last visible display state and layout until fade-out finishes.
        isFadingOut = true
        model.updateActions(.none)

        // The silhouette slides back behind the camera housing; then the window goes away.
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if reduceMotion || model.layout.mode == .floatingCapsule { fade(panel, to: 0) }
        if !reduceMotion { model.setPresented(false) }
        let duration = reduceMotion ? NotchSurfaceMotion.fadeDuration : NotchSurfaceMotion.morphDuration
        settleTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .seconds(duration + 0.05)) } catch { return }
            guard let self, self.visibilityGeneration == generation else { return }
            self.isFadingOut = false
            self.activeDisplayID = nil
            self.model.apply(displayState: .idle, layout: .idle, actions: .none)
            self.panel?.orderOut(nil)
            self.panel?.ignoresMouseEvents = true
            self.panel?.setFrame(.zero, display: false)
            self.panel?.alphaValue = 1
            self.scheduleDeferredRelease(generation: generation)
        }
    }

    private func fade(_ panel: NSPanel, to alpha: CGFloat) {
        guard panel.alphaValue != alpha else { return }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = NotchSurfaceMotion.fadeDuration
            panel.animator().alphaValue = alpha
        }
    }

    private func ensurePanel() -> NSPanel {
        if let panel { return panel }

        let created = NotchSurfacePanel(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true
        )
        created.title = String(localized: "Rasc Notch Surface", comment: "Window name read by VoiceOver. Rasc is a product name")
        // Window backing stays transparent only so concave top-ear cutouts blend with the menu bar;
        // the notch silhouette itself fills with strictly opaque Color.black.
        created.isOpaque = false
        created.backgroundColor = .clear
        created.hasShadow = false
        created.ignoresMouseEvents = true
        created.hidesOnDeactivate = false
        created.isReleasedWhenClosed = false
        created.level = .statusBar
        created.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        let model = self.model
        created.contentView = NSHostingView(rootView: RascAppearanceView { NotchSurfaceView(model: model) })
        panel = created
        return created
    }

    private func resolveScreen(preferExisting: Bool) -> NSScreen? {
        let screens = NSScreen.screens
        guard !screens.isEmpty else { return nil }

        let target = (NSApp?.isActive == true) ? NSApp?.keyWindow?.screen : nil
        let fallback = target
            ?? WindowFramePlacement.targetPresentationScreen(
                excludingProcessID: NSRunningApplication.current.processIdentifier
            )
            ?? NSScreen.main
            ?? screens.first

        let availableIDs = screens.compactMap(NotchSurfaceGeometry.displayID(for:))
        let chosenID = NotchSurfaceGeometry.matchingDisplayID(
            preferredID: preferExisting ? activeDisplayID : nil,
            availableIDs: availableIDs,
            fallbackID: fallback.flatMap(NotchSurfaceGeometry.displayID(for:))
        )
        if let chosenID,
           let matched = screens.first(where: { NotchSurfaceGeometry.displayID(for: $0) == chosenID }) {
            return matched
        }
        return fallback
    }

    private func fallbackDescriptor() -> NotchScreenDescriptor {
        let frame = NSScreen.main?.frame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let visible = NSScreen.main?.visibleFrame ?? frame
        return NotchScreenDescriptor(frame: frame, visibleFrame: visible, isMenuBarHidden: true)
    }

    private func installObserversIfNeeded() {
        guard defaultCenterObservers.isEmpty && workspaceObservers.isEmpty else { return }

        let relayout: @Sendable (Notification) -> Void = { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.relayoutForEnvironmentChange()
            }
        }

        let defaultNames: [Notification.Name] = [
            NSApplication.didChangeScreenParametersNotification,
            NSWindow.didEnterFullScreenNotification,
            NSWindow.didExitFullScreenNotification,
        ]
        defaultCenterObservers = defaultNames.map { name in
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main, using: relayout)
        }

        workspaceObservers = [
            NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.activeSpaceDidChangeNotification,
                object: nil,
                queue: .main,
                using: relayout
            )
        ]
    }

    private func removeObservers() {
        for observer in defaultCenterObservers {
            NotificationCenter.default.removeObserver(observer)
        }
        defaultCenterObservers.removeAll()

        for observer in workspaceObservers {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
        }
        workspaceObservers.removeAll()
    }

    private func relayoutForEnvironmentChange() {
        guard isVisible, !isFadingOut, !model.displayState.isIdle else { return }
        let screen = resolveScreen(preferExisting: true)
        if let screen, let id = NotchSurfaceGeometry.displayID(for: screen) {
            activeDisplayID = id
        }
        let descriptor = fixedScreen ?? screen.map(NotchScreenDescriptor.init(screen:)) ?? fallbackDescriptor()
        let updatedLayout = NotchSurfaceGeometry.layout(
            for: model.layout.kind,
            screen: descriptor,
            labelWidth: Self.labelWidth(for: model.displayState),
            rowWidth: Self.controlsRowWidth(for: model.displayState, actions: model.actions)
        )
        guard model.layout != updatedLayout || panel?.frame != updatedLayout.panelRect else { return }
        model.apply(
            displayState: model.displayState,
            layout: updatedLayout,
            actions: model.actions
        )
        panel?.setFrame(updatedLayout.panelRect, display: true)
    }

    private func scheduleDeferredRelease(generation: Int) {
        deferredReleaseTask?.cancel()
        deferredReleaseTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
            guard let self, self.visibilityGeneration == generation, self.model.displayState.isIdle else { return }
            self.panel?.contentView = nil
            self.panel?.orderOut(nil)
            self.panel = nil
            self.deferredReleaseTask = nil
        }
    }
}
