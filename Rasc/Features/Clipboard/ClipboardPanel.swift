import AppKit
import ApplicationServices
import Carbon.HIToolbox
import Combine
import KeyboardShortcuts
import RascCore
import SwiftUI

/// Takes the keyboard without bringing Rasc forward, so the app in front stays in front.
final class ClipboardPanel: NSPanel {
    var onKey: ((ClipboardKey) -> Void)?
    /// Only showing a message: the keyboard belongs to whoever gets the paste.
    var isPassive = false

    override var canBecomeKey: Bool { !isPassive }
    override var canBecomeMain: Bool { false }

    override func sendEvent(_ event: NSEvent) {
        if let key = key(for: event) {
            onKey?(key)
            return
        }
        super.sendEvent(event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if let key = key(for: event) {
            onKey?(key)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    private func key(for event: NSEvent) -> ClipboardKey? {
        // While an input method composes, Return and the arrows are its own.
        guard event.type == .keyDown, (firstResponder as? NSTextInputClient)?.hasMarkedText() != true else { return nil }
        return ClipboardKey(event)
    }
}

@MainActor
final class ClipboardPanelController: NSObject, NSWindowDelegate {
    static let shared = ClipboardPanelController()
    static let size = NSSize(width: 760, height: 460)

    let history: ClipboardHistory
    private let canPostPaste: () -> Bool
    private(set) lazy var model = ClipboardPanelModel(history: history)
    /// Where ⌘S puts a thought.
    var saveThought: (@MainActor (String) async -> Bool)?

    private(set) var panel: ClipboardPanel?
    private var targetApp: NSRunningApplication?
    /// The Rasc window that had the keyboard, when it was one.
    weak var targetWindow: NSWindow?
    private var updates: AnyCancellable?
    private var passiveClose: Task<Void, Never>?

    init(history: ClipboardHistory = .shared, canPostPaste: @escaping () -> Bool = { AXIsProcessTrusted() }) {
        self.history = history
        self.canPostPaste = canPostPaste
    }

    /// At launch: the shortcut opens the panel only while the history is on.
    func installShortcut() {
        ChordPress.register(.clipboardHistory) { [weak self] in self?.toggle() }
        applyShortcutState()
        NotificationCenter.default.addObserver(
            forName: GlobalShortcutStore.didChange, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.applyShortcutState() }
        }
    }

    private func applyShortcutState() {
        if history.isEnabled {
            KeyboardShortcuts.enable(.clipboardHistory)
        } else {
            KeyboardShortcuts.disable(.clipboardHistory)
            close()
        }
    }

    func toggle() {
        if panel?.isVisible == true, panel?.isPassive == false { close() } else { open() }
    }

    /// The Command Palette: the panel, or where to turn the history on.
    func openFromPalette() {
        if history.isEnabled { open() } else { SettingsNavigation.revealGeneral(SettingsNavigation.clipboardID) }
    }

    func open() {
        guard history.isEnabled else { return }
        // What had the keyboard: a Rasc window, or else the app in front. The Scratchpad takes the
        // keyboard without making Rasc active, so ask for the key window either way.
        if NSApp.keyWindow == nil || NSApp.keyWindow !== panel { targetWindow = NSApp.keyWindow }
        let front = NSWorkspace.shared.frontmostApplication
        targetApp = front == .current ? nil : front
        model.message = nil
        model.focusRequest += 1
        history.refreshAccess()
        let panel = panel ?? makePanel()
        self.panel = panel
        passiveClose?.cancel()
        panel.isPassive = false
        place(panel)
        panel.makeKeyAndOrderFront(nil)
        panel.orderFrontRegardless()
        model.refresh()
    }

    func close() {
        panel?.orderOut(nil)
    }

    func windowDidResignKey(_ notification: Notification) {
        close()
    }

    private func makePanel() -> ClipboardPanel {
        let panel = ClipboardPanel(
            contentRect: NSRect(origin: .zero, size: Self.size),
            styleMask: [.titled, .fullSizeContentView, .nonactivatingPanel], backing: .buffered, defer: true
        )
        panel.title = String(localized: "Clipboard History")
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        [.closeButton, .miniaturizeButton, .zoomButton].forEach { panel.standardWindowButton($0)?.isHidden = true }
        panel.isReleasedWhenClosed = false
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.isMovableByWindowBackground = true
        // Level with the Scratchpad, which may be open beneath it.
        panel.level = .screenSaver
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.delegate = self
        panel.onKey = { [weak self] in self?.handle($0) }
        panel.contentView = NSHostingView(rootView: RascAppearanceView {
            ClipboardView(model: self.model, history: self.history, perform: { [weak self] in self?.handle($0) })
        })
        updates = history.$revision.dropFirst().sink { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.panel?.isVisible == true else { return }
                await self.model.reload()
            }
        }
        return panel
    }

    private func place(_ panel: NSPanel) {
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        guard let area = screen?.visibleFrame else { return }
        panel.setFrame(NSRect(
            x: area.midX - Self.size.width / 2, y: area.minY + (area.height - Self.size.height) * 0.66,
            width: Self.size.width, height: Self.size.height
        ), display: false)
    }

    func handle(_ key: ClipboardKey) {
        Task {
            // Return right after typing acts on what was typed, not on the list before it.
            await model.settle()
            switch key {
            case .up: await model.select(model.selection - 1)
            case .down: await model.select(model.selection + 1)
            case .close: close()
            case .pin: await model.togglePin()
            case .delete: await model.deleteSelected()
            case .paste: await use(plain: false, paste: true)
            case .pastePlain: await use(plain: true, paste: true)
            case .copy: await use(plain: false, paste: false)
            case .pasteRow(let row):
                guard model.entries.indices.contains(row) else { return }
                await model.select(row)
                await use(plain: false, paste: true)
            case .save: await save()
            }
        }
    }

    private func save() async {
        guard let entry = model.selected, [.text, .link, .color].contains(entry.kind), let saveThought,
              let content = await history.content(id: entry.id)
        else {
            NSSound.beep()
            return
        }
        say(await saveThought(content.text)
            ? String(localized: "Saved to Thoughts.")
            : String(localized: "Couldn't save this as a thought."))
    }

    private func use(plain: Bool, paste: Bool) async {
        guard let entry = model.selected, let content = await history.content(id: entry.id) else { return }
        func copy() {
            ClipboardPasteboard.write(content, plain: plain, to: history.pasteboard)
        }
        func used() async {
            await history.touch(id: entry.id)
        }
        guard paste else {
            copy()
            close()
            await used()
            return
        }
        if let window = targetWindow, window.isVisible {
            copy()
            close()
            window.makeKeyAndOrderFront(nil)
            if window.firstResponder?.tryToPerform(#selector(NSText.paste(_:)), with: nil) != true {
                leaveCopied()
            }
            await used()
            return
        }
        guard canPostPaste(), let app = targetApp, !app.isTerminated else {
            copy()
            leaveCopied()
            await used()
            return
        }
        close()
        // The same route as Dictate: the app that was in front, never a password field.
        if NSWorkspace.shared.frontmostApplication != app {
            app.activate()
            for _ in 0..<50 where NSWorkspace.shared.frontmostApplication != app {
                try? await Task.sleep(for: .milliseconds(20))
            }
        }
        guard !VoiceTextInsertion.isSecureTarget(app) else {
            refuse(String(localized: "Can't paste into a password field."))
            return
        }
        // ⌘ or ⇧ still held from the shortcut would turn ⌘V into another command.
        for _ in 0..<50 where !CGEventSource.flagsState(.hidSystemState)
            .intersection([.maskAlternate, .maskCommand, .maskControl, .maskShift]).isEmpty {
            try? await Task.sleep(for: .milliseconds(20))
        }
        await VoiceTextInsertion.clipboardRestored()
        copy()
        if NSWorkspace.shared.frontmostApplication != app
            || !VoiceTextInsertion.defaultPostCommandV(to: app, frontmostApplication: { NSWorkspace.shared.frontmostApplication }) {
            leaveCopied()
        }
        await used()
    }

    private func say(_ message: String) {
        model.message = message
        RascAccessibility.announce(message)
    }

    /// Says the item is copied without holding the keyboard, so ⌘V reaches the app or window
    /// the person came from, then closes.
    private func leaveCopied() {
        guard let panel else { return }
        panel.isPassive = true
        // Ordering out is what hands the keyboard back.
        panel.orderOut(nil)
        panel.orderFrontRegardless()
        say(String(localized: "Copied. Press ⌘V to paste."))
        passiveClose?.cancel()
        passiveClose = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.6))
            if !Task.isCancelled { self?.close() }
        }
    }

    private func refuse(_ message: String) {
        panel?.makeKeyAndOrderFront(nil)
        say(message)
    }
}
