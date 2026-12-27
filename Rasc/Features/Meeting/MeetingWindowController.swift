import AppKit
import Combine
import RascCore
import SwiftUI

/// One window for every meeting: the one being transcribed, or a saved transcript.
/// Closing it never stops a recording; the notch keeps showing that one.
@MainActor
final class MeetingWindowController: NSObject, NSWindowDelegate {
    static let defaultSize = NSSize(width: 880, height: 640)
    static let minimumSize = NSSize(width: 400, height: 380)
    static let windowIdentifier = NSUserInterfaceItemIdentifier("RascMeeting")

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
    func startOrShowSession(callApp: String? = nil) {
        if model.session.state.isActive {
            model.showSession()
        } else {
            model.start(callApp: callApp)
        }
        // A shortcut pressed during a call must not take the keyboard from it, unless Rasc has a question.
        let needsAnswer = !model.session.state.isActive
        present(takingFocus: needsAnswer || NSApp.isActive)
    }

    /// Starts without a window: the capsule says it is running, and a click on it shows the words.
    func startQuietly(_ session: MeetingSession, callApp: String?) async {
        // Something has to be answered first: the disclosure, a missing model or an unsaved transcript.
        guard MeetingConsentStore.hasAccepted(), model.voice?.hasSpeechModel != false, !session.hasUnsavedLines else {
            startOrShowSession(callApp: callApp)
            return
        }
        model.prepareForStart()
        session.requestStart(callApp: callApp)
        if await !session.startAndWait(), case .failed = session.state { present(takingFocus: false) }
    }

    func showLive(takingFocus: Bool) {
        if model.session.state.isActive || model.session.hasUnsavedLines { model.showSession() }
        present(takingFocus: takingFocus)
        Task { await model.openFinishedMeeting() }
    }

    func transcribe(_ url: URL) {
        model.transcribe(url)
        present(takingFocus: true)
    }

    /// Says why a file has to wait, before one is chosen.
    func refusesFile() -> Bool {
        guard model.refusesFile() else { return false }
        present(takingFocus: true)
        return true
    }

    /// Brings back the file being transcribed, or the one still to be saved. False when there is none.
    func showFileInProgress() -> Bool {
        guard model.files?.isOccupied == true else { return false }
        model.showFile()
        present(takingFocus: true)
        return true
    }

    func open(noteID: UUID, find: String = "") async {
        await model.open(noteID: noteID, find: find)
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
        window.identifier = Self.windowIdentifier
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
            await model.flush()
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
