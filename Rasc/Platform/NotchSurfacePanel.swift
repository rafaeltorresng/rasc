import AppKit
import CoreGraphics
import SwiftUI

/// Observable display state driving `NotchSurfaceView` without recreating the hosting view.
@MainActor
final class NotchSurfaceModel: ObservableObject {
    @Published private(set) var displayState: NotchSurfaceDisplayState = .idle
    @Published private(set) var layout: NotchSurfaceLayout = .idle
    private(set) var actions: NotchSurfaceActions = .none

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
        displayState.isIdle || !actions.hasInteractiveAction
    }
}

/// Non-activating borderless panel that can never steal keyboard focus or appear in window cycling.
private final class NotchSurfacePanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// AppKit host for the shared notch surface used by Dictate, Voice to Scratchpad, and Meeting Notes.
///
/// Window level trade-off: uses `.statusBar` rather than `.screenSaver` so the surface renders in
/// the menu bar / notch layer across Spaces and full-screen auxiliary windows without sitting above
/// screen-locking or critical system overlays. See `docs/meetings/NOTCH-SURFACE.md`.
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
    private var baseDisplayState: NotchSurfaceDisplayState = .idle
    private var baseActions: NotchSurfaceActions = .none
    private var isMeetingHovered = false
    private var meetingHoverContext: (lastSpeaker: String?, lastLine: String?, warningText: String?)?

    var isVisible: Bool {
        panel?.isVisible == true
    }

    deinit {
        for observer in defaultCenterObservers {
            NotificationCenter.default.removeObserver(observer)
        }
        for observer in workspaceObservers {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
        }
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
        if isMeetingHovered, case .meetingCompact = baseDisplayState {
            applyResolvedState(displayState: baseDisplayState, actions: baseActions)
        }
    }

    func update(presentation: NotchSurfacePresentation) {
        let extracted = presentation.extract()
        update(displayState: extracted.displayState, actions: extracted.actions)
    }

    func update(
        displayState: NotchSurfaceDisplayState,
        actions: NotchSurfaceActions = .none
    ) {
        if displayState.isIdle {
            hide()
            return
        }

        baseDisplayState = displayState
        baseActions = actions
        if !displayState.isMeetingState {
            isMeetingHovered = false
            meetingHoverContext = nil
        }

        applyResolvedState(displayState: displayState, actions: actions)
    }

    private func applyResolvedState(
        displayState rawDisplayState: NotchSurfaceDisplayState,
        actions rawActions: NotchSurfaceActions
    ) {
        let displayState = rawDisplayState.expandedForMeetingHover(
            isHovered: isMeetingHovered,
            lastSpeakerLabel: meetingHoverContext?.lastSpeaker,
            lastLine: meetingHoverContext?.lastLine,
            warningText: meetingHoverContext?.warningText
        )
        var actions = rawActions
        if rawDisplayState.isMeetingState {
            let callerHover = rawActions.onHoverChanged
            actions.onHoverChanged = { [weak self] hovering in
                callerHover?(hovering)
                self?.handleMeetingHoverChanged(hovering)
            }
        }

        deferredReleaseTask?.cancel()
        deferredReleaseTask = nil
        installObserversIfNeeded()

        let screen = resolveScreen(preferExisting: isVisible && !isFadingOut)
        if let screen, let id = NotchSurfaceGeometry.displayID(for: screen) {
            activeDisplayID = id
        }
        let descriptor = screen.map(NotchScreenDescriptor.init(screen:)) ?? fallbackDescriptor()
        let targetLayout = NotchSurfaceGeometry.layout(for: displayState.layoutKind, screen: descriptor)
        let panel = ensurePanel()
        let wasVisible = panel.isVisible
        let wasFadingOut = isFadingOut
        isFadingOut = false

        // Always keep shadow off so the notch silhouette stays flush with the bezel.
        panel.hasShadow = false
        panel.ignoresMouseEvents = NotchSurfaceHitTesting.shouldIgnoreMouseEvents(
            displayState: displayState,
            actions: actions
        )

        // Skip redundant layout/frame updates when state and geometry are unchanged (e.g. quantized audio ticks).
        if wasVisible && !wasFadingOut
            && model.displayState == displayState
            && model.layout == targetLayout
            && panel.frame == targetLayout.panelRect {
            model.updateActions(actions)
            return
        }

        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        model.apply(displayState: displayState, layout: targetLayout, actions: actions)

        visibilityGeneration &+= 1

        if !wasVisible {
            panel.setFrame(targetLayout.panelRect, display: true)
            if reduceMotion {
                panel.alphaValue = 1
                panel.orderFrontRegardless()
            } else {
                panel.alphaValue = 0
                panel.orderFrontRegardless()
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = NotchSurfaceMotion.morphDuration
                    context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    panel.animator().alphaValue = 1
                }
            }
        } else if panel.frame != targetLayout.panelRect {
            if reduceMotion {
                panel.alphaValue = 0.01
                panel.setFrame(targetLayout.panelRect, display: true)
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = NotchSurfaceMotion.reduceMotionFadeDuration
                    context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    panel.animator().alphaValue = 1
                }
            } else {
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = NotchSurfaceMotion.morphDuration
                    context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    panel.animator().setFrame(targetLayout.panelRect, display: true)
                    panel.animator().alphaValue = 1
                }
            }
        } else if wasFadingOut {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = reduceMotion
                    ? NotchSurfaceMotion.reduceMotionFadeDuration
                    : NotchSurfaceMotion.morphDuration
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().alphaValue = 1
            }
        } else {
            panel.alphaValue = 1
            panel.orderFrontRegardless()
        }
    }

    private func handleMeetingHoverChanged(_ hovering: Bool) {
        guard isMeetingHovered != hovering else { return }
        isMeetingHovered = hovering
        guard case .meetingCompact = baseDisplayState, isVisible, !isFadingOut else { return }
        applyResolvedState(displayState: baseDisplayState, actions: baseActions)
    }

    func hide() {
        visibilityGeneration &+= 1
        let generation = visibilityGeneration
        removeObservers()
        baseDisplayState = .idle
        baseActions = .none
        isMeetingHovered = false
        meetingHoverContext = nil

        guard let panel else {
            isFadingOut = false
            activeDisplayID = nil
            model.apply(displayState: .idle, layout: .idle, actions: .none)
            return
        }

        panel.hasShadow = false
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

        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if reduceMotion {
            isFadingOut = false
            activeDisplayID = nil
            model.apply(displayState: .idle, layout: .idle, actions: .none)
            panel.orderOut(nil)
            panel.alphaValue = 1
            panel.setFrame(.zero, display: false)
            scheduleDeferredRelease(generation: generation)
            return
        }

        // Retain the last visible display state and layout until fade-out finishes.
        isFadingOut = true
        model.updateActions(.none)

        NSAnimationContext.runAnimationGroup { context in
            context.duration = NotchSurfaceMotion.reduceMotionFadeDuration
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            panel.animator().alphaValue = 0
        } completionHandler: { [weak self, weak panel] in
            MainActor.assumeIsolated {
                guard let self, let panel, self.visibilityGeneration == generation else { return }
                self.isFadingOut = false
                self.activeDisplayID = nil
                self.model.apply(displayState: .idle, layout: .idle, actions: .none)
                panel.orderOut(nil)
                panel.alphaValue = 1
                panel.hasShadow = false
                panel.ignoresMouseEvents = true
                panel.setFrame(.zero, display: false)
                self.scheduleDeferredRelease(generation: generation)
            }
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
        created.title = "Rasc Notch Surface"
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
        created.contentView = NSHostingView(rootView: NotchSurfaceView(model: model))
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
        let descriptor = screen.map(NotchScreenDescriptor.init(screen:)) ?? fallbackDescriptor()
        let updatedLayout = NotchSurfaceGeometry.layout(
            for: model.displayState.layoutKind,
            screen: descriptor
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
