import AppKit
import Combine
import RascCore
import SwiftUI

/// One window for every meeting: the one being transcribed, or a saved transcript.
/// Closing it never stops a recording; the notch keeps showing that one.
@MainActor
final class MeetingWindowController: NSObject, NSWindowDelegate {
    static let defaultSize = NSSize(width: 600, height: 640)
    static let minimumSize = NSSize(width: 460, height: 380)

    let model: MeetingWindowModel
    private(set) var window: NSWindow?
    private let frameStore: WindowFrameStore
    private var paletteObservation: AnyCancellable?

    init(model: MeetingWindowModel, frameStore: WindowFrameStore = WindowFrameStore(frameKey: "meetingWindowFrame")) {
        self.model = model
        self.frameStore = frameStore
        super.init()
    }

    /// Whether someone can see the running meeting's words: not closed, minimized, covered or on another Space.
    var showsLiveTranscript: Bool {
        guard let window, window.isVisible, model.page == .session else { return false }
        return window.occlusionState.contains(.visible)
    }

    /// Starts a meeting, or brings the running one forward.
    func startOrShowSession() {
        if model.session.state.isActive {
            model.showSession()
        } else {
            model.start()
        }
        // A shortcut pressed during a call must not take the keyboard from it, unless Rasc has a question.
        let needsAnswer = !model.session.state.isActive
        present(takingFocus: needsAnswer || NSApp.isActive)
    }

    /// Starts without a window: the capsule says it is running, and a click on it shows the words.
    func startQuietly(_ session: MeetingSession) async {
        guard MeetingConsentStore.hasAccepted() else {
            startOrShowSession()
            return
        }
        model.prepareForStart()
        if await !session.startAndWait(), case .failed = session.state { present(takingFocus: false) }
    }

    func showLive(takingFocus: Bool) {
        if model.session.state.isActive { model.showSession() }
        present(takingFocus: takingFocus)
        Task { await model.openFinishedMeeting() }
    }

    func open(noteID: UUID) async {
        await model.open(noteID: noteID)
        present(takingFocus: true)
    }

    private func present(takingFocus: Bool) {
        let window = self.window ?? makeWindow()
        self.window = window
        if window.contentViewController == nil {
            let size = window.frame.size
            let model = model
            let content = NSHostingController(rootView: RascAppearanceView { MeetingView(model: model) })
            // Otherwise the content decides how small the window can get.
            content.sizingOptions = []
            window.contentViewController = content
            window.setContentSize(size)
            // Opening a transcript is for reading: a stray key must not rename it.
            DispatchQueue.main.async { [weak window] in window?.makeFirstResponder(nil) }
        }
        if !window.isVisible {
            let screen = WindowFramePlacement.targetPresentationScreen(
                excludingProcessID: NSRunningApplication.current.processIdentifier
            )
            if !frameStore.hasSavedFrame, let screen {
                window.setContentSize(WindowFramePlacement.fittedContentSize(
                    Self.defaultSize, minimum: Self.minimumSize, in: screen.visibleFrame
                ))
            }
            frameStore.restore(into: window, on: screen)
        }
        if takingFocus {
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
        } else {
            window.orderFrontRegardless()
        }
    }

    private func makeWindow() -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: Self.defaultSize),
            styleMask: [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.delegate = self
        window.title = MeetingCopy.featureName
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.isMovableByWindowBackground = true
        window.minSize = Self.minimumSize
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        paletteObservation = ThemeStore.shared.$palette.sink { [weak window] palette in
            window?.backgroundColor = palette.panelBackground
        }
        return window
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        frameStore.save(sender)
        sender.orderOut(nil)
        Task {
            await model.saveTitle()
            if !sender.isVisible { sender.contentViewController = nil }
        }
        return false
    }

    func windowDidBecomeKey(_ notification: Notification) { Task { await model.refresh() } }
    func windowDidMove(_ notification: Notification) { saveFrame() }
    func windowDidEndLiveResize(_ notification: Notification) { saveFrame() }

    private func saveFrame() {
        guard let window, window.isVisible else { return }
        frameStore.save(window)
    }
}
