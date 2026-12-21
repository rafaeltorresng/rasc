import AppKit
import SwiftUI

/// Observable display state driving `NotchSurfaceView` without recreating the hosting view.
@MainActor
final class NotchSurfaceModel: ObservableObject {
    @Published private(set) var displayState: NotchSurfaceDisplayState = .idle
    @Published private(set) var layout: NotchSurfaceLayout = .idle
    @Published private(set) var isHovered: Bool = false
    var actions: NotchSurfaceActions = .none

    func apply(
        displayState: NotchSurfaceDisplayState,
        layout: NotchSurfaceLayout,
        actions: NotchSurfaceActions
    ) {
        self.actions = actions
        if self.displayState != displayState {
            self.displayState = displayState
        }
        if self.layout != layout {
            self.layout = layout
        }
    }

    func setHovered(_ hovered: Bool) {
        guard isHovered != hovered else { return }
        isHovered = hovered
        actions.onHoverChanged?(hovered)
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

    private var activeScreenDescriptor: NotchScreenDescriptor?
    private var screenObserver: (any NSObjectProtocol)?
    private var visibilityGeneration = 0
    private var deferredReleaseTask: Task<Void, Never>?

    var isVisible: Bool {
        panel?.isVisible == true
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

        deferredReleaseTask?.cancel()
        deferredReleaseTask = nil
        installScreenObserverIfNeeded()

        let screen = resolveScreen(preferExisting: isVisible)
        let descriptor = screen.map(NotchScreenDescriptor.init(screen:)) ?? fallbackDescriptor()
        activeScreenDescriptor = descriptor

        let targetLayout = NotchSurfaceGeometry.layout(for: displayState.layoutKind, screen: descriptor)
        let panel = ensurePanel()
        let wasVisible = panel.isVisible
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion

        // Always keep shadow off so the notch silhouette stays flush with the bezel.
        panel.hasShadow = false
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
        } else {
            panel.alphaValue = 1
            panel.orderFrontRegardless()
        }
    }

    func hide() {
        visibilityGeneration &+= 1
        model.setHovered(false)
        model.apply(displayState: .idle, layout: .idle, actions: .none)
        removeScreenObserver()
        activeScreenDescriptor = nil

        guard let panel else { return }
        panel.hasShadow = false

        guard panel.isVisible else {
            panel.orderOut(nil)
            panel.setFrame(.zero, display: false)
            scheduleDeferredRelease(generation: visibilityGeneration)
            return
        }

        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let generation = visibilityGeneration

        if reduceMotion {
            panel.orderOut(nil)
            panel.alphaValue = 1
            panel.setFrame(.zero, display: false)
            scheduleDeferredRelease(generation: generation)
            return
        }

        NSAnimationContext.runAnimationGroup { context in
            context.duration = NotchSurfaceMotion.reduceMotionFadeDuration
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            panel.animator().alphaValue = 0
        } completionHandler: { [weak self, weak panel] in
            MainActor.assumeIsolated {
                guard let self, let panel, self.visibilityGeneration == generation else { return }
                panel.orderOut(nil)
                panel.alphaValue = 1
                panel.hasShadow = false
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
        created.isOpaque = false
        created.backgroundColor = .clear
        created.hasShadow = false
        created.hidesOnDeactivate = false
        created.isReleasedWhenClosed = false
        created.level = .statusBar
        created.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        created.contentView = NSHostingView(rootView: NotchSurfaceView(model: model))
        panel = created
        return created
    }

    private func resolveScreen(preferExisting: Bool) -> NSScreen? {
        if preferExisting, let existingFrame = activeScreenDescriptor?.frame,
           let matched = NSScreen.screens.first(where: { $0.frame == existingFrame }) {
            return matched
        }
        let target = NSApp.isActive ? NSApp.keyWindow?.screen : nil
        return target
            ?? WindowFramePlacement.targetPresentationScreen(
                excludingProcessID: NSRunningApplication.current.processIdentifier
            )
            ?? NSScreen.main
            ?? NSScreen.screens.first
    }

    private func fallbackDescriptor() -> NotchScreenDescriptor {
        let frame = NSScreen.main?.frame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let visible = NSScreen.main?.visibleFrame ?? frame
        return NotchScreenDescriptor(frame: frame, visibleFrame: visible, isMenuBarHidden: true)
    }

    private func installScreenObserverIfNeeded() {
        guard screenObserver == nil else { return }
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.handleScreenParametersChanged()
            }
        }
    }

    private func removeScreenObserver() {
        if let screenObserver {
            NotificationCenter.default.removeObserver(screenObserver)
            self.screenObserver = nil
        }
    }

    private func handleScreenParametersChanged() {
        guard isVisible, !model.displayState.isIdle else { return }
        let screen = resolveScreen(preferExisting: true)
        let descriptor = screen.map(NotchScreenDescriptor.init(screen:)) ?? fallbackDescriptor()
        activeScreenDescriptor = descriptor
        let updatedLayout = NotchSurfaceGeometry.layout(
            for: model.displayState.layoutKind,
            screen: descriptor
        )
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
