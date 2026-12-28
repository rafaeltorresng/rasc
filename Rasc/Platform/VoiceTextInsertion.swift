import RascCore
import AppKit
import NaturalLanguage
import ApplicationServices
import Carbon.HIToolbox
import Foundation

/// Deliberate voice workflow selected by the user.
enum VoiceCaptureIntent: String, CaseIterable, Codable, Sendable, Identifiable {
    /// Save an unfinished thought and open Scratchpad.
    case scratchpad
    /// Dictate directly into the focused app or clipboard without opening Scratchpad.
    case dictate

    var id: String { rawValue }
}

/// Primary delivery target when invoking Dictate.
enum VoiceDictationDelivery: String, CaseIterable, Codable, Sendable, Identifiable {
    /// Insert into the currently focused text field, falling back to clipboard.
    case insertAtCursor
    /// Copy directly to the clipboard without stealing focus.
    case clipboard

    var id: String { rawValue }

    var title: String {
        switch self {
        case .insertAtCursor: String(localized: "Insert at cursor")
        case .clipboard: String(localized: "Copy to clipboard")
        }
    }

    var detail: String {
        switch self {
        case .insertAtCursor:
            String(localized: "Type into the focused text field when allowed, falling back to the clipboard if unavailable.")
        case .clipboard:
            String(localized: "Copy the transcript straight to the clipboard without opening Rasc or moving focus.")
        }
    }
}

/// Where a finished Voice Capture transcript is delivered (legacy preference key).
enum VoiceCaptureOutput: String, CaseIterable, Codable, Sendable, Identifiable {
    /// Save an unfinished thought and open Scratchpad. The historical default.
    case scratchpad
    /// Copy to the clipboard without opening Scratchpad or stealing focus.
    case clipboard
    /// Insert into the currently focused text field, falling back to clipboard.
    case insertAtCursor

    var id: String { rawValue }

    var title: String {
        switch self {
        case .scratchpad: String(localized: "Capture to Scratchpad")
        case .clipboard: String(localized: "Copy to Clipboard")
        case .insertAtCursor: String(localized: "Insert at Cursor")
        }
    }

    var detail: String {
        switch self {
        case .scratchpad:
            String(localized: "Save as an unfinished thought and open Scratchpad.")
        case .clipboard:
            String(localized: "Copy the transcript without opening Scratchpad or moving focus.")
        case .insertAtCursor:
            String(localized: "Insert into the focused text field. Falls back to the clipboard if insertion isn't available.")
        }
    }
}

/// Delivers dictated text into the currently focused external editor without
/// stealing focus. Native controls prefer `AXSelectedText` (then an `AXValue`
/// range replacement) with readback confirmation and fall back to a
/// non-destructive Command-V paste when AX writes are unavailable. Apps that
/// bundle Electron, CEF, Chromium or Gecko, Chrome and Safari web apps, and
/// Spotlight always use the paste path. Multiline text takes the same path as
/// single-line text.
enum VoiceTextInsertion {
    enum Result: Equatable, Sendable {
        /// Text was placed into the focused editor (original clipboard preserved if atomic paste was used).
        case inserted
        /// Text was inserted and left on the clipboard: as requested, or because what was there could not be read.
        case insertedAndCopied
        /// Text was placed on the clipboard instead.
        case copiedToClipboard(Reason)
        /// Secure input or a secure text field is active; nothing was inserted or copied.
        case blockedBySecureInput
    }

    enum Reason: Equatable, Sendable {
        case noAccessibilityPermission
        case noTargetApplication
        case noFocusedTextField
        case insertionFailed
        case deliveryUnconfirmed
        case emptyText
        /// A password prompt or secure field is active; the text waits in Rasc.
        case secureInput
        /// The target app stopped answering Accessibility requests.
        case targetNotResponding
    }

    // AX attribute keys as strings; the AppKit constants are shared mutable state
    // under Swift 6 concurrency checking and are otherwise identical.
    private static let focusedElementAttribute = "AXFocusedUIElement"
    private static let mainWindowAttribute = "AXMainWindow"
    private static let windowAttribute = "AXWindow"
    private static let selectedTextAttribute = "AXSelectedText"
    private static let roleAttribute = "AXRole"
    private static let subroleAttribute = "AXSubrole"
    private static let valueAttribute = "AXValue"
    private static let selectedTextRangeAttribute = "AXSelectedTextRange"
    private static let manualAccessibilityAttribute = "AXManualAccessibility"
    private static let enhancedUserInterfaceAttribute = "AXEnhancedUserInterface"
    private static let editableAttribute = "AXEditable"
    private static let textMarkerRangeAttribute = "AXSelectedTextMarkerRange"
    private static let secureTextFieldIdentifier = "AXSecureTextField"
    private static let transientPasteboardType = NSPasteboard.PasteboardType("org.nspasteboard.TransientType")
    private static let autoGeneratedPasteboardType = NSPasteboard.PasteboardType("org.nspasteboard.AutoGeneratedType")
    private static let textControlRoles: Set<String> = [
        "AXTextField",
        "AXTextArea",
        "AXComboBox",
        "AXSearchField",
        "AXTextView",
    ]
    private static let webComposerContainerRoles: Set<String> = [
        "AXWebArea",
        "AXGroup",
        "AXGenericElement",
        "AXUnknown",
        "AXDocument",
        "AXSection",
        "AXScrollArea",
        "AXSplitGroup",
        "AXWindow",
    ]
    private static let nonTextControlRoles: Set<String> = [
        "AXButton",
        "AXCheckBox",
        "AXRadioButton",
        "AXPopUpButton",
        "AXMenuButton",
        "AXMenuItem",
        "AXMenu",
        "AXSlider",
        "AXTab",
        "AXTabGroup",
        "AXToolbar",
        "AXScrollBar",
        "AXSplitter",
        "AXOutline",
        "AXTable",
        "AXList",
        "AXBrowser",
        "AXImage",
        "AXStaticText",
        "AXLink",
    ]
    private static let smartSpaceOpeningCharacters: Set<Character> = [
        "(", "[", "{", "\"", "'", "“", "‘", "«", "¿", "¡",
        "/", "-", "—", "–", "$", "€", "£", "¥", "@", "#", "\n", "\t"
    ]

    struct InAppSnapshot {
        fileprivate let editor: NSTextView
        fileprivate let value: String
        fileprivate let selection: NSRange
        fileprivate let watch: InAppWatch
    }

    fileprivate final class InAppWatch: @unchecked Sendable {
        private let lock = NSLock()
        private var invalidated = false
        private var tokens: [NSObjectProtocol] = []
        private func markChanged() { lock.withLock { invalidated = true } }
        var changed: Bool { lock.withLock { invalidated } }

        init(window: NSWindow, editor: NSTextView) {
            let center = NotificationCenter.default
            for (name, object) in [(NSWindow.didResignKeyNotification, window as AnyObject),
                                   (NSTextView.didChangeSelectionNotification, editor as AnyObject),
                                   (NSText.didChangeNotification, editor as AnyObject),
                                   (NSText.didEndEditingNotification, editor as AnyObject)] {
                tokens.append(center.addObserver(forName: name, object: object, queue: .main) { [weak self] _ in
                    self?.markChanged()
                })
            }
        }

        deinit { for token in tokens { NotificationCenter.default.removeObserver(token) } }
    }

    @MainActor
    private static func isSecureEditor(_ responder: NSResponder) -> Bool {
        if responder is NSSecureTextField { return true }
        if NSStringFromClass(type(of: responder)) == "NSSecureTextView" { return true }
        if let textView = responder as? NSTextView, textView.delegate is NSSecureTextField { return true }
        return false
    }

    @MainActor
    static func captureInAppEditor(window: NSWindow?, responder: NSResponder?) -> InAppSnapshot? {
        guard let window, let responder, !isSecureEditor(responder) else { return nil }
        let editor = (responder as? NSTextView) ?? (responder as? NSTextField)?.currentEditor() as? NSTextView
        guard let editor, !isSecureEditor(editor), editor.isEditable, editor.window === window,
              window.firstResponder === editor else { return nil }
        return InAppSnapshot(editor: editor, value: editor.string, selection: editor.selectedRange(),
                             watch: InAppWatch(window: window, editor: editor))
    }

    @MainActor
    static func inAppEditorUnchanged(_ captured: InAppSnapshot, window: NSWindow?) -> Bool {
        guard !captured.watch.changed, let window, window.firstResponder === captured.editor, captured.editor.window === window,
              captured.editor.isEditable, !isSecureEditor(captured.editor) else { return false }
        return captured.editor.string == captured.value && captured.editor.selectedRange() == captured.selection
    }

    static var secureInputActive: Bool { IsSecureEventInputEnabled() }

    /// Whether ⌘V in `app` would land in a password field. Needs Accessibility to see the field.
    @MainActor
    static func isSecureTarget(_ app: NSRunningApplication) -> Bool {
        if secureInputActive { return true }
        resetPatience()
        let element = resolvedFocusedElement(
            for: AXUIElementCreateApplication(app.processIdentifier), pid: app.processIdentifier,
            appBundleURL: app.bundleURL, wakeIfNeeded: true
        )
        return element.map(isFocusedElementSecure) ?? false
    }

    /// Accessibility calls block the main thread until the other app answers, by default for over a
    /// second each. One call that runs out of time means the app is hung, so nothing more is asked of
    /// it: a delivery waits for a hung app once, not once per question.
    struct AccessibilityPatience {
        static let limit: Duration = .milliseconds(500)
        private(set) var isExhausted = false

        mutating func call(_ body: () -> AXError) -> AXError {
            guard !isExhausted else { return .cannotComplete }
            let start = ContinuousClock.now
            let status = body()
            // An app without Accessibility fails with the same error, but at once.
            if status == .cannotComplete, start.duration(to: .now) >= Self.limit * 0.8 { isExhausted = true }
            return status
        }
    }

    @MainActor private static var patience = AccessibilityPatience()
    @MainActor private static let limitAccessibilityWait: Void = {
        // On the system-wide element the limit holds for every call this process makes.
        AXUIElementSetMessagingTimeout(
            AXUIElementCreateSystemWide(), Float(AccessibilityPatience.limit / .seconds(1))
        )
    }()

    @MainActor
    private static func resetPatience() {
        _ = limitAccessibilityWait
        patience = AccessibilityPatience()
    }

    @MainActor
    private static func copyAttribute(_ element: AXUIElement, _ name: CFString, _ value: UnsafeMutablePointer<CFTypeRef?>) -> AXError {
        patience.call { AXUIElementCopyAttributeValue(element, name, value) }
    }

    @MainActor
    private static func setAttribute(_ element: AXUIElement, _ name: CFString, _ value: CFTypeRef) -> AXError {
        patience.call { AXUIElementSetAttributeValue(element, name, value) }
    }

    @MainActor
    private static func isSettable(_ element: AXUIElement, _ name: CFString, _ value: UnsafeMutablePointer<DarwinBoolean>) -> AXError {
        patience.call { AXUIElementIsAttributeSettable(element, name, value) }
    }

    @MainActor
    private static func resolvedFocusedElement(
        for root: AXUIElement,
        pid: pid_t,
        appBundleURL: URL? = nil,
        wakeIfNeeded: Bool
    ) -> AXUIElement? {
        if let element = focusedElement(of: root) { return element }
        if wakeIfNeeded {
            _ = setAttribute(root, manualAccessibilityAttribute as CFString, kCFBooleanTrue)
            _ = setAttribute(root, enhancedUserInterfaceAttribute as CFString, kCFBooleanTrue)
            if let element = focusedElement(of: root) { return element }
        }
        if let systemFocused = focusedElement(of: AXUIElementCreateSystemWide()) {
            var elementPid: pid_t = 0
            if AXUIElementGetPid(systemFocused, &elementPid) == .success {
                if elementPid == pid {
                    return systemFocused
                }
                if let appBundleURL,
                   let childApp = NSRunningApplication(processIdentifier: elementPid),
                   isHelperSubprocess(childApp, ofBundleURL: appBundleURL) {
                    return systemFocused
                }
            }
        }
        if let window = uiElementAttribute(root, "AXFocusedWindow") ?? uiElementAttribute(root, mainWindowAttribute),
           let windowFocused = focusedElement(of: window) {
            return windowFocused
        }
        return nil
    }

    private static let overlayBundleIdentifiers: Set<String> = [
        "com.apple.Spotlight",
        "com.apple.apps.launcher",
    ]

    static func isHelperSubprocess(candidateURL: URL?, parentURL: URL?) -> Bool {
        guard let parentPath = parentURL?.standardizedFileURL.path,
              let candidatePath = candidateURL?.standardizedFileURL.path else {
            return false
        }
        return candidatePath == parentPath || candidatePath.hasPrefix(parentPath + "/")
    }

    static func isHelperSubprocess(_ candidate: NSRunningApplication, ofBundleURL parentURL: URL?) -> Bool {
        isHelperSubprocess(candidateURL: candidate.bundleURL, parentURL: parentURL)
    }

    @MainActor
    static func systemFocusedApplication(frontmost: NSRunningApplication?) -> NSRunningApplication? {
        resetPatience()
        guard AXIsProcessTrusted(),
              let systemFocused = focusedElement(of: AXUIElementCreateSystemWide()) else {
            return nil
        }
        var elementPid: pid_t = 0
        guard AXUIElementGetPid(systemFocused, &elementPid) == .success,
              let focusedApp = NSRunningApplication(processIdentifier: elementPid),
              !focusedApp.isTerminated,
              focusedApp != .current else {
            return nil
        }
        if let frontmost, isHelperSubprocess(focusedApp, ofBundleURL: frontmost.bundleURL) {
            return frontmost
        }
        return focusedApp
    }

    static func prefersAtomicPasteOnly(bundleIdentifier: String?, bundleURL: URL?, fileManager: FileManager = .default) -> Bool {
        if let bundleURL, prefersKeyboardEventInsertion(at: bundleURL, fileManager: fileManager) {
            return true
        }
        guard let bundleIdentifier else { return false }
        return overlayBundleIdentifiers.contains(bundleIdentifier)
            || bundleIdentifier.hasPrefix("com.google.Chrome.app.")
            || bundleIdentifier.hasPrefix("com.apple.Safari.WebApp.")
    }

    @MainActor
    static func prefersAtomicPasteOnly(for app: NSRunningApplication) -> Bool {
        prefersAtomicPasteOnly(bundleIdentifier: app.bundleIdentifier, bundleURL: app.bundleURL)
    }

    @MainActor
    private static func isOverlayTarget(_ app: NSRunningApplication) -> Bool {
        guard let bundleID = app.bundleIdentifier else { return false }
        return overlayBundleIdentifiers.contains(bundleID)
    }

    @MainActor
    private static func resolvedWindow(for element: AXUIElement, root: AXUIElement) -> AXUIElement? {
        uiElementAttribute(element, windowAttribute)
            ?? uiElementAttribute(root, "AXFocusedWindow")
            ?? uiElementAttribute(root, mainWindowAttribute)
    }

    /// Electron, CEF, Chromium browsers and Firefox/Zen acknowledge AX text
    /// writes without reliably applying or undoing them, so Dictate skips AX
    /// and delivers with a synthesized Command-V paste instead. Detection is by
    /// bundled framework or the XUL executable, never by a bundle-identifier
    /// allowlist.
    static func prefersKeyboardEventInsertion(at url: URL, fileManager: FileManager = .default) -> Bool {
        let frameworks = url.appendingPathComponent("Contents/Frameworks", isDirectory: true)
        let frameworkNames = [
            "Electron Framework.framework",
            "Chromium Embedded Framework.framework",
            "Google Chrome Framework.framework",
            "Chromium Framework.framework"
        ]
        if frameworkNames.contains(where: {
            fileManager.fileExists(atPath: frameworks.appendingPathComponent($0).path)
        }) {
            return true
        }
        return fileManager.fileExists(atPath: url.appendingPathComponent("Contents/MacOS/XUL").path)
    }

    static func isElectronBundle(at url: URL, fileManager: FileManager = .default) -> Bool {
        prefersKeyboardEventInsertion(at: url, fileManager: fileManager)
    }

    @MainActor
    static func deliver(
        _ text: String,
        target: NSRunningApplication?,
        pasteboard: NSPasteboard = .general,
        alsoCopyToClipboard: Bool,
        initialPasteboardChangeCount: Int,
        isTrusted: @Sendable () -> Bool = { AXIsProcessTrusted() },
        isSecureInputEnabled: @Sendable () -> Bool = { IsSecureEventInputEnabled() },
        frontmostApplication: @escaping @MainActor @Sendable () -> NSRunningApplication? = {
            NSWorkspace.shared.frontmostApplication
        },
        modifierFlagsProvider: @Sendable () -> CGEventFlags = {
            CGEventSource.flagsState(.hidSystemState)
        },
        postCommandV: (@MainActor @Sendable (NSRunningApplication) -> Bool)? = nil,
        pasteSettleDelay: Duration = .milliseconds(300),
        pasteReadLimit: Duration = .seconds(3),
        modifierPollDelay: Duration = .milliseconds(20)
    ) async -> Result? {
        guard !text.isEmpty else {
            return .copiedToClipboard(.emptyText)
        }
        if isSecureInputEnabled() {
            return .blockedBySecureInput
        }
        guard isTrusted() else {
            return fallbackCopyResult(
                text,
                reason: .noAccessibilityPermission,
                pasteboard: pasteboard,
                allowCopy: isUntouched(pasteboard, since: initialPasteboardChangeCount)
            )
        }
        guard let app = target, !app.isTerminated, app != .current else {
            return fallbackCopyResult(
                text,
                reason: .noTargetApplication,
                pasteboard: pasteboard,
                allowCopy: isUntouched(pasteboard, since: initialPasteboardChangeCount)
            )
        }

        resetPatience()
        let element = await waitForFocusedElement(app: app)
        if Task.isCancelled { return nil }

        if let element, isFocusedElementSecure(element) {
            return .blockedBySecureInput
        }

        let snapshot = element.map(textSnapshot(of:)) ?? AXTextSnapshot(value: nil, rangeLocation: nil, rangeLength: nil)
        var preparedText = fittedText(text, in: snapshot, of: element)
        if snapshot.value == nil || snapshot.rangeLocation == nil, let lastPaste {
            preparedText = lastPaste.spacing(preparedText, pid: app.processIdentifier, activity: inputActivity())
        }
        // Write nothing to a hung app: it could still apply it much later. A paste needs no answer.
        guard !patience.isExhausted || prefersAtomicPasteOnly(for: app) else {
            return fallbackCopyResult(
                text,
                reason: .targetNotResponding,
                pasteboard: pasteboard,
                allowCopy: isUntouched(pasteboard, since: initialPasteboardChangeCount)
            )
        }

        if !prefersAtomicPasteOnly(for: app), let element {
            switch setSelectedText(preparedText, on: element, beforeSnapshot: snapshot) {
            case .confirmed:
                if alsoCopyToClipboard && isUntouched(pasteboard, since: initialPasteboardChangeCount) {
                    copy(text, to: pasteboard)
                    return .insertedAndCopied
                }
                return .inserted
            case .unconfirmed:
                return fallbackCopyResult(
                    text,
                    reason: .deliveryUnconfirmed,
                    pasteboard: pasteboard,
                    allowCopy: isUntouched(pasteboard, since: initialPasteboardChangeCount)
                )
            case .unavailable:
                break
            }
        }

        guard isPasteEligibleTarget(element: element, snapshot: snapshot, app: app) else {
            return fallbackCopyResult(
                text,
                reason: .noFocusedTextField,
                pasteboard: pasteboard,
                allowCopy: isUntouched(pasteboard, since: initialPasteboardChangeCount)
            )
        }

        let typed = inputActivity(.hidSystemState)
        let result = await atomicPaste(
            cleanText: text,
            preparedText: preparedText,
            app: app,
            pasteboard: pasteboard,
            alsoCopyToClipboard: alsoCopyToClipboard,
            initialChangeCount: initialPasteboardChangeCount,
            isSecureInputEnabled: isSecureInputEnabled,
            frontmostApplication: frontmostApplication,
            modifierFlagsProvider: modifierFlagsProvider,
            postCommandV: postCommandV ?? { targetApp in
                defaultPostCommandV(to: targetApp, frontmostApplication: frontmostApplication)
            },
            pasteSettleDelay: pasteSettleDelay,
            pasteReadLimit: pasteReadLimit,
            modifierPollDelay: modifierPollDelay
        )
        lastPaste = switch result {
        // Typed before the app took the paste: what now stands before the cursor is unknown.
        case .inserted where typed == inputActivity(.hidSystemState),
             .insertedAndCopied where typed == inputActivity(.hidSystemState):
            LastPaste(pid: app.processIdentifier, lastCharacter: preparedText.last, activity: inputActivity())
        default: nil
        }
        return result
    }

    /// The last paste, for fields that do not show their text. When nothing was typed or clicked since,
    /// the cursor still stands right after it, and the next dictation needs a space.
    struct LastPaste {
        let pid: pid_t
        let lastCharacter: Character?
        let activity: UInt32

        func spacing(_ text: String, pid: pid_t, activity: UInt32) -> String {
            guard pid == self.pid, activity == self.activity else { return text }
            return VoiceTextInsertion.textWithSmartLeadingSpace(text, precedingCharacter: lastCharacter)
        }
    }

    @MainActor private static var lastPaste: LastPaste?

    /// Counts key presses and clicks in this session, never which ones. A Voice shortcut that is a
    /// single modifier key is not among them; one with a letter is, and then no space is added.
    private static func inputActivity(_ state: CGEventSourceStateID = .combinedSessionState) -> UInt32 {
        [CGEventType.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown].reduce(0) {
            $0 &+ CGEventSource.counterForEventType(state, eventType: $1)
        }
    }

    @MainActor
    private static func waitForFocusedElement(app: NSRunningApplication) async -> AXUIElement? {
        let pid = app.processIdentifier
        let appElement = AXUIElementCreateApplication(pid)
        if let element = resolvedFocusedElement(for: appElement, pid: pid, appBundleURL: app.bundleURL, wakeIfNeeded: true) {
            return element
        }
        guard prefersAtomicPasteOnly(for: app) else { return nil }
        // Newly activated Chromium/Electron/Gecko windows may need one or two runloop turns
        // after accessibility is enabled before exposing AXFocusedUIElement.
        for delay in [40, 50] {
            do { try await Task.sleep(for: .milliseconds(delay)) } catch { return nil }
            guard !Task.isCancelled else { return nil }
            if let element = resolvedFocusedElement(for: appElement, pid: pid, appBundleURL: app.bundleURL, wakeIfNeeded: true) {
                return element
            }
        }
        return nil
    }

    @MainActor
    static func atomicPaste(
        cleanText: String,
        preparedText: String,
        app: NSRunningApplication,
        pasteboard: NSPasteboard,
        alsoCopyToClipboard: Bool,
        initialChangeCount: Int,
        isSecureInputEnabled: @Sendable () -> Bool = { IsSecureEventInputEnabled() },
        frontmostApplication: @escaping @MainActor @Sendable () -> NSRunningApplication? = {
            NSWorkspace.shared.frontmostApplication
        },
        modifierFlagsProvider: @Sendable () -> CGEventFlags = {
            CGEventSource.flagsState(.hidSystemState)
        },
        postCommandV: @MainActor @Sendable (NSRunningApplication) -> Bool,
        pasteSettleDelay: Duration = .milliseconds(300),
        pasteReadLimit: Duration = .seconds(3),
        modifierPollDelay: Duration = .milliseconds(20)
    ) async -> Result? {
        // The clipboard is about to be used again: let the last paste put it back first.
        await clipboardRestored()
        let disallowedModifiers: CGEventFlags = [.maskAlternate, .maskCommand, .maskControl, .maskShift]
        for _ in 0..<50 {
            if modifierFlagsProvider().intersection(disallowedModifiers).isEmpty { break }
            do { try await Task.sleep(for: modifierPollDelay) } catch { return nil }
        }
        guard !Task.isCancelled else { return nil }
        if isSecureInputEnabled() {
            return .blockedBySecureInput
        }
        let userChangedClipboard = !isUntouched(pasteboard, since: initialChangeCount)
        guard modifierFlagsProvider().intersection(disallowedModifiers).isEmpty else {
            return fallbackCopyResult(
                cleanText,
                reason: .insertionFailed,
                pasteboard: pasteboard,
                allowCopy: !userChangedClipboard
            )
        }
        if let active = frontmostApplication(), active != app, !isOverlayTarget(app) {
            return fallbackCopyResult(
                cleanText,
                reason: .insertionFailed,
                pasteboard: pasteboard,
                allowCopy: !userChangedClipboard
            )
        }

        let shouldKeepCopy = alsoCopyToClipboard && !userChangedClipboard
        // Nil when the clipboard may not be read: the dictated text then stays, never an empty clipboard.
        let previous = shouldKeepCopy ? nil : capturePasteboardSnapshot(pasteboard)
        let staged = StagedPaste(
            preparedText,
            on: pasteboard,
            // A kept copy stays without the space or capital that fitted it to the field.
            restoring: previous.map { .items($0) } ?? .text(cleanText),
            isTransient: !shouldKeepCopy
        )

        guard postCommandV(app) else {
            staged.restore()
            return fallbackCopyResult(
                cleanText,
                reason: .insertionFailed,
                pasteboard: pasteboard,
                allowCopy: !userChangedClipboard
            )
        }

        // ⌘V says nothing about whether the app took the text; only its reading the clipboard does.
        let posted = ContinuousClock.now
        while !staged.wasRead, staged.isInPlace, posted.duration(to: .now) < pasteReadLimit {
            do { try await Task.sleep(for: .milliseconds(5)) } catch {
                // Cancelled with ⌘V on its way: the app must still find this text, not the old clipboard.
                clipboardRestore = Task {
                    while !staged.wasRead, staged.isInPlace, posted.duration(to: .now) < pasteReadLimit {
                        try? await Task.sleep(for: .milliseconds(5))
                    }
                    try? await Task.sleep(for: pasteSettleDelay)
                    staged.restore()
                }
                return nil
            }
        }

        guard staged.wasRead else {
            // Nobody took it. With the clipboard untouched since recording began the text stays there,
            // so a very late paste is still right; otherwise what the person copied comes back.
            guard !userChangedClipboard, staged.isInPlace else {
                staged.restore()
                return .copiedToClipboard(.deliveryUnconfirmed)
            }
            return fallbackCopyResult(cleanText, reason: .deliveryUnconfirmed, pasteboard: pasteboard, allowCopy: true)
        }

        // The text is in. Apps may read it more than once, and a clipboard manager may have been the
        // first to, so the clipboard is put back a moment later without holding the result.
        clipboardRestore = Task {
            try? await Task.sleep(until: max(posted.advanced(by: pasteSettleDelay), .now.advanced(by: pasteSettleDelay / 2)))
            staged.restore()
        }
        return previous == nil ? .insertedAndCopied : .inserted
    }

    /// The last paste putting the clipboard back; one at a time, and each new paste waits for it.
    @MainActor private static var clipboardRestore: Task<Void, Never>?

    /// Returns once the clipboard no longer holds text staged for a paste.
    @MainActor
    static func clipboardRestored() async {
        await clipboardRestore?.value
    }

    /// Change counts of the clipboard before and after Rasc last put it back, so that is not taken
    /// for something the person copied.
    @MainActor private static var ownRestore: (pasteboard: NSPasteboard.Name, before: Int, after: Int)?

    /// Whether anything but Rasc's own clean-up changed the clipboard since `count`.
    @MainActor
    static func isUntouched(_ pasteboard: NSPasteboard, since count: Int) -> Bool {
        if pasteboard.changeCount == count { return true }
        guard let ownRestore, ownRestore.pasteboard == pasteboard.name else { return false }
        return ownRestore.before == count && ownRestore.after == pasteboard.changeCount
    }

    /// Text on the clipboard for one ⌘V. It is promised rather than written, so the app that pastes has
    /// to ask for it, which is how Rasc knows it arrived.
    @MainActor
    private final class StagedPaste {
        enum Restore {
            case items([NSPasteboardItem])
            case text(String)
        }

        private final class Promise: NSObject, NSPasteboardItemDataProvider, @unchecked Sendable {
            let text: String
            private let lock = NSLock()
            private var read = false
            var wasRead: Bool { lock.withLock { read } }
            init(_ text: String) { self.text = text }

            func pasteboard(_ pasteboard: NSPasteboard?, item: NSPasteboardItem, provideDataForType type: NSPasteboard.PasteboardType) {
                item.setString(text, forType: type)
                lock.withLock { read = true }
            }
        }

        private let pasteboard: NSPasteboard
        private let promise: Promise
        private let restoring: Restore
        private let isTransient: Bool
        private let changeCount: Int

        init(_ text: String, on pasteboard: NSPasteboard, restoring: Restore, isTransient: Bool) {
            self.pasteboard = pasteboard
            self.restoring = restoring
            self.isTransient = isTransient
            promise = Promise(text)
            // Text that is only passing through stays off the person's other devices, which would also
            // read it and be taken for the app.
            if isTransient { pasteboard.prepareForNewContents(with: .currentHostOnly) } else { pasteboard.clearContents() }
            let item = NSPasteboardItem()
            item.setDataProvider(promise, forTypes: [.string])
            // Clipboard History skips this without reading it.
            item.setData(Data(), forType: ClipboardPasteboard.ownType)
            if isTransient {
                item.setData(Data(), forType: transientPasteboardType)
                item.setData(Data(), forType: autoGeneratedPasteboardType)
            }
            pasteboard.writeObjects([item])
            changeCount = pasteboard.changeCount
        }

        var wasRead: Bool { promise.wasRead }
        /// False once anything else was copied: the clipboard is no longer Rasc's to change.
        var isInPlace: Bool { pasteboard.changeCount == changeCount }

        func restore() {
            guard isInPlace else { return }
            switch restoring {
            case .items(let items):
                pasteboard.clearContents()
                items.forEach { $0.setData(Data(), forType: ClipboardPasteboard.ownType) }
                if !items.isEmpty { pasteboard.writeObjects(items) }
            case .text(let text):
                // Once read, the promised text is on the clipboard for good.
                guard text != promise.text || !promise.wasRead else { return }
                // A copy nobody asked for stays on this Mac.
                copy(text, to: pasteboard, onThisMacOnly: isTransient)
                pasteboard.setData(Data(), forType: ClipboardPasteboard.ownType)
            }
            ownRestore = (pasteboard.name, changeCount, pasteboard.changeCount)
        }
    }

    @MainActor
    private static func fallbackCopyResult(
        _ text: String,
        reason: Reason,
        pasteboard: NSPasteboard,
        allowCopy: Bool
    ) -> Result {
        if allowCopy {
            copy(text, to: pasteboard)
        }
        return .copiedToClipboard(reason)
    }

    /// The key that means V with ⌘ held on the current keyboard. Apps read ⌘V by its letter, and on
    /// Dvorak or Turkish F the V key of a US keyboard is ⌘K or ⌘C.
    @MainActor
    static func pasteKeyCode() -> CGKeyCode {
        guard let layout = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue() else { return CGKeyCode(kVK_ANSI_V) }
        return pasteKeyCode(in: layout)
    }

    @MainActor
    static func pasteKeyCode(in layout: TISInputSource) -> CGKeyCode {
        let usual = CGKeyCode(kVK_ANSI_V)
        // Every key of the main block; the keypad and function keys start at 65.
        return ([usual] + (0..<CGKeyCode(kVK_ANSI_KeypadDecimal)))
            .first { commandCharacter(of: $0, in: layout)?.lowercased() == "v" } ?? usual
    }

    /// What a key types with ⌘ held, as menus see it.
    @MainActor
    static func commandCharacter(of key: CGKeyCode, in layout: TISInputSource) -> String? {
        guard let property = TISGetInputSourceProperty(layout, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(property).takeUnretainedValue() as Data
        return data.withUnsafeBytes { bytes in
            guard let table = bytes.baseAddress?.assumingMemoryBound(to: UCKeyboardLayout.self) else { return nil }
            var deadKeys: UInt32 = 0
            var length = 0
            var characters = [UniChar](repeating: 0, count: 4)
            let status = UCKeyTranslate(
                table, key, UInt16(kUCKeyActionDisplay), UInt32(cmdKey >> 8) & 0xFF, UInt32(LMGetKbdType()),
                OptionBits(kUCKeyTranslateNoDeadKeysMask), &deadKeys, characters.count, &length, &characters
            )
            return status == noErr && length > 0 ? String(utf16CodeUnits: characters, count: length) : nil
        }
    }

    @MainActor
    static func defaultPostCommandV(
        to app: NSRunningApplication,
        frontmostApplication: @MainActor @Sendable () -> NSRunningApplication?
    ) -> Bool {
        // Use privateState so residual physical HID flags (e.g. from shortcut release)
        // never leak into the synthesized Command-V chord.
        let key = pasteKeyCode()
        guard let source = CGEventSource(stateID: .privateState),
              let down = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: false) else {
            return false
        }
        down.flags = .maskCommand
        up.flags = .maskCommand
        if frontmostApplication() == app || (isOverlayTarget(app) && frontmostApplication() != .current) {
            down.post(tap: .cgSessionEventTap)
            up.post(tap: .cgSessionEventTap)
        } else {
            down.postToPid(app.processIdentifier)
            up.postToPid(app.processIdentifier)
        }
        return true
    }

    @MainActor
    private static func capturePasteboardSnapshot(_ pasteboard: NSPasteboard) -> [NSPasteboardItem]? {
        guard let items = pasteboard.pasteboardItems else { return nil }
        let snapshot: [NSPasteboardItem] = items.compactMap { item in
            let copyItem = NSPasteboardItem()
            for type in item.types {
                if let data = item.data(forType: type) {
                    copyItem.setData(data, forType: type)
                }
            }
            return copyItem.types.isEmpty ? nil : copyItem
        }
        // Items listed but none of their data handed over: access was denied.
        return snapshot.isEmpty && !items.isEmpty ? nil : snapshot
    }

    @MainActor
    static func isPasteEligibleTarget(
        element: AXUIElement?,
        snapshot: AXTextSnapshot? = nil,
        app: NSRunningApplication
    ) -> Bool {
        guard let element else {
            // Browsers (Zen/Gecko, Chrome, Electron, WebApps) and Spotlight overlays
            // may omit AXFocusedUIElement across multi-process content boundaries even
            // while a text field has keyboard focus.
            return prefersAtomicPasteOnly(for: app)
        }
        let role = stringAttribute(element, roleAttribute)
        if let role, nonTextControlRoles.contains(role) {
            return false
        }
        if let role, textControlRoles.contains(role) {
            return true
        }
        if boolAttribute(element, editableAttribute) == true {
            return true
        }
        if let snapshot, snapshot.rangeLocation != nil || snapshot.value != nil {
            return true
        }
        var selectedSettable: DarwinBoolean = false
        if isSettable(element, selectedTextAttribute as CFString, &selectedSettable) == .success,
           selectedSettable.boolValue {
            return true
        }
        var valueSettable: DarwinBoolean = false
        if isSettable(element, valueAttribute as CFString, &valueSettable) == .success,
           valueSettable.boolValue {
            return true
        }
        if hasAttribute(element, textMarkerRangeAttribute) {
            return true
        }
        // Web/Electron/Gecko composers inside container roles may omit AXValue on custom engines.
        return prefersAtomicPasteOnly(for: app)
            && (role.map(webComposerContainerRoles.contains) ?? true)
    }

    @MainActor
    private static func hasAttribute(_ element: AXUIElement, _ attribute: String) -> Bool {
        var value: CFTypeRef?
        return copyAttribute(element, attribute as CFString, &value) == .success && value != nil
    }

    @MainActor
    private static func stringAttribute(_ element: AXUIElement, _ attribute: String) -> String? {
        var value: CFTypeRef?
        guard copyAttribute(element, attribute as CFString, &value) == .success else { return nil }
        return value as? String
    }

    @MainActor
    private static func boolAttribute(_ element: AXUIElement, _ attribute: String) -> Bool? {
        var value: CFTypeRef?
        guard copyAttribute(element, attribute as CFString, &value) == .success else { return nil }
        return (value as? NSNumber)?.boolValue
    }

    @MainActor
    static func insert(
        _ text: String,
        target: NSRunningApplication?,
        pasteboard: NSPasteboard = .general,
        isTrusted: @Sendable () -> Bool = { AXIsProcessTrusted() },
        isSecureInputEnabled: @Sendable () -> Bool = { IsSecureEventInputEnabled() }
    ) -> Result {
        guard !text.isEmpty else {
            return .copiedToClipboard(.emptyText)
        }
        if isSecureInputEnabled() {
            return .blockedBySecureInput
        }
        guard isTrusted() else {
            copy(text, to: pasteboard)
            return .copiedToClipboard(.noAccessibilityPermission)
        }
        guard let app = target, !app.isTerminated, app != .current else {
            copy(text, to: pasteboard)
            return .copiedToClipboard(.noTargetApplication)
        }
        resetPatience()
        let appElement = AXUIElementCreateApplication(app.processIdentifier)
        var element = focusedElement(of: appElement)
        if element == nil {
            // Electron and Chromium apps often defer exposing their AX tree until requested.
            _ = setAttribute(appElement, manualAccessibilityAttribute as CFString, kCFBooleanTrue)
            _ = setAttribute(appElement, enhancedUserInterfaceAttribute as CFString, kCFBooleanTrue)
            element = focusedElement(of: appElement)
        }
        if element == nil {
            // The system-wide element reliably exposes the focused control of
            // the frontmost app when the app element does not.
            element = focusedElement(of: AXUIElementCreateSystemWide())
        }
        if element == nil {
            let window = uiElementAttribute(appElement, mainWindowAttribute)
                ?? uiElementAttribute(appElement, windowAttribute)
            element = window.flatMap(focusedElement(of:)) ?? window
        }
        guard let element else {
            copy(text, to: pasteboard)
            return .copiedToClipboard(.noFocusedTextField)
        }
        if isFocusedElementSecure(element) {
            return .blockedBySecureInput
        }
        let snapshot = textSnapshot(of: element)
        let preparedText = fittedText(text, in: snapshot, of: element)
        switch setSelectedText(preparedText, on: element, beforeSnapshot: snapshot) {
        case .confirmed:
            return .inserted
        case .unconfirmed:
            copy(text, to: pasteboard)
            return .copiedToClipboard(.deliveryUnconfirmed)
        case .unavailable:
            break
        }
        copy(text, to: pasteboard)
        return .copiedToClipboard(.insertionFailed)
    }

    @discardableResult
    @MainActor
    static func copy(_ text: String, to pasteboard: NSPasteboard = .general, onThisMacOnly: Bool = false) -> Bool {
        if onThisMacOnly { pasteboard.prepareForNewContents(with: .currentHostOnly) } else { pasteboard.clearContents() }
        return pasteboard.setString(text, forType: .string)
    }

    /// Inserts `text` at the current caret of an editable AppKit editor. SwiftUI
    /// `TextField` is backed by an `NSTextField` whose field editor is an
    /// `NSTextView`; the field editor may be the first responder or the editor
    /// of the text field that held focus when recording began.
    @MainActor
    static func insertIntoWindowEditor(
        _ text: String,
        window: NSWindow?,
        responder: NSResponder? = nil
    ) -> Bool {
        guard !text.isEmpty, let window else { return false }
        let current = window.firstResponder
        if let responder {
            if let field = responder as? NSTextField {
                guard let editor = field.currentEditor(), editor === current else { return false }
            } else {
                guard responder === current else { return false }
            }
        }
        let candidates = [current]
        var textView: NSTextView?
        for candidate in candidates {
            if let direct = candidate as? NSTextView {
                textView = direct
                break
            }
            if let field = candidate as? NSTextField, let editor = field.currentEditor() as? NSTextView {
                textView = editor
                break
            }
        }
        guard let textView, textView.isEditable, !isSecureEditor(textView), textView.window === window else { return false }
        let range = textView.selectedRange()
        let prepared = textFittedToInsertionPoint(
            text, in: textView.string, location: range.location, length: range.length,
            isOrdinaryWord: { isOrdinaryFirstWord($0, of: text) }
        )
        textView.insertText(prepared, replacementRange: range)
        return true
    }

    @MainActor
    private static func fittedText(_ text: String, in snapshot: AXTextSnapshot, of element: AXUIElement?) -> String {
        let isSearchField = element.flatMap { stringAttribute($0, subroleAttribute) } == "AXSearchField"
        let isOneLine = element.flatMap { stringAttribute($0, roleAttribute) }.map(["AXTextField", "AXComboBox"].contains) ?? false
        guard let value = snapshot.value, let location = snapshot.rangeLocation else {
            return isSearchField ? droppingClosingPeriod(text) : text
        }
        return textFittedToInsertionPoint(
            text, in: value, location: location, length: snapshot.rangeLength ?? 0,
            isSearchField: isSearchField, isOneLine: isOneLine, isOrdinaryWord: { isOrdinaryFirstWord($0, of: text) }
        )
    }

    /// Apps and products that are also ordinary words keep their capital.
    private static let capitalizedProducts: Set<String> = [
        "slack", "notion", "linear", "figma", "discord", "zoom", "teams", "jira", "word", "excel", "notes",
        "mail", "safari", "chrome", "cursor", "claude", "obsidian", "raycast", "things", "bear", "rasc",
    ]

    /// Closed-class words of English, Portuguese and Spanish (pronouns, articles, conjunctions,
    /// prepositions and frequent adverbs) that are never names: lowered without asking the tagger.
    /// Words that are also names ("Will", "May", "Rosa") are left out on purpose.
    static let alwaysOrdinaryWords: Set<String> = Set([
        // English
        "a", "an", "the", "and", "or", "but", "so", "because", "if", "then", "than", "that", "this",
        "these", "those", "there", "here", "it", "its", "we", "you", "he", "she", "they", "me", "us",
        "him", "them", "my", "our", "your", "his", "their", "what", "which", "who", "when", "where",
        "why", "how", "not", "no", "yes", "also", "just", "maybe", "still", "already", "now", "later",
        "to", "of", "in", "on", "at", "for", "with", "from", "by", "about", "after", "before", "into",
        "is", "are", "was", "were", "be", "do", "does", "did", "have", "has", "had", "can", "could",
        "should", "would", "must", "let", "lets", "please", "even", "only", "very", "too", "all",
        // Portuguese
        "o", "os", "as", "um", "uma", "uns", "umas", "e", "ou", "mas", "porque", "pois", "que", "se",
        "então", "entao", "quando", "onde", "como", "quem", "qual", "isso", "isto", "aquilo", "esse",
        "essa", "este", "esta", "eu", "você", "voce", "ele", "ela", "nós", "eles", "elas", "vocês",
        "meu", "minha", "seu", "sua", "nosso", "nossa", "não", "nao", "sim", "também", "tambem", "já",
        "ainda", "agora", "depois", "antes", "talvez", "só", "de", "do", "da", "dos", "das", "em",
        "no", "na", "nos", "nas", "para", "pra", "por", "pelo", "pela", "com", "sem", "sobre", "até",
        "é", "foi", "era", "tem", "temos", "vamos", "vou", "acho", "precisa", "precisamos", "devemos",
        "pode", "podemos", "tudo", "nada", "muito", "mais", "menos", "bem", "aqui", "lá",
        // Spanish
        "el", "la", "los", "las", "una", "unos", "unas", "y", "o", "pero", "porque", "que", "si",
        "entonces", "cuando", "donde", "cómo", "quien", "cual", "eso", "esto", "ese", "esa", "yo",
        "tú", "usted", "nosotros", "ellos", "ellas", "mi", "tu", "su", "nuestro", "nuestra", "sí",
        "también", "ya", "todavía", "ahora", "después", "luego", "quizás", "del", "en", "con", "sin",
        "hasta", "desde", "es", "fue", "hay", "tenemos", "vamos", "creo", "debemos", "podemos",
        "todo", "nada", "muy", "más", "menos", "aquí", "allí",
    ].map(VoiceGlossary.letters))

    /// The first word of `text`, lowercased, may lose its capital. Closed-class words always may.
    /// Any other word needs every check to agree: the system dictionaries know it, it is not a
    /// capitalized developer term (Docker) or a product named like a word (Slack), and the name
    /// tagger, after proving it recognizes names on this Mac, does not read it as a person, place
    /// or organization (Maria, Paris). Dictionaries alone accept "maria" and "paris", and the
    /// tagger's models differ between Macs, so without a working tagger the capital stays.
    @MainActor
    static func isOrdinaryFirstWord(_ word: String, of text: String) -> Bool {
        let key = VoiceGlossary.letters(word)
        if capitalizedProducts.contains(key)
            || VoiceDeveloperVocabulary.terms.contains(where: { VoiceGlossary.letters($0) == key && $0 != $0.lowercased() }) {
            return false
        }
        if alwaysOrdinaryWords.contains(key) { return true }
        guard let language = nameTaggerLanguage(for: text) else { return false }
        let tagger = NLTagger(tagSchemes: [.nameType])
        tagger.string = text
        tagger.setLanguage(language, range: text.startIndex..<text.endIndex)
        let (tag, _) = tagger.tag(at: text.startIndex, unit: .word, scheme: .nameType)
        if let tag, [.personalName, .placeName, .organizationName].contains(tag) { return false }
        return VoiceGlossary.dictionaryLookup(for: word)(word)
    }

    /// Sentences whose names a working tagger must find before Dictate trusts it.
    private static let nameTaggerProbes: [NLLanguage: (sentence: String, names: [String: NLTag])] = [
        .english: ("Maria flew to Paris with Daniel.", ["Maria": .personalName, "Paris": .placeName, "Daniel": .personalName]),
        .portuguese: ("Maria viajou para Paris com Pedro.", ["Maria": .personalName, "Paris": .placeName, "Pedro": .personalName]),
        .spanish: ("María viajó a París con Pedro.", ["María": .personalName, "París": .placeName, "Pedro": .personalName]),
    ]
    @MainActor private(set) static var nameTaggerVerdicts: [NLLanguage: Bool] = [:]

    /// The language of `text` when the name tagger is proven to work for it on this Mac, else nil.
    @MainActor
    static func nameTaggerLanguage(for text: String) -> NLLanguage? {
        let recognizer = NLLanguageRecognizer()
        recognizer.languageConstraints = Array(nameTaggerProbes.keys)
        recognizer.processString(text)
        guard let language = recognizer.dominantLanguage, nameTaggerIsReliable(for: language) else { return nil }
        return language
    }

    @MainActor
    static func nameTaggerIsReliable(for language: NLLanguage) -> Bool {
        if let verdict = nameTaggerVerdicts[language] { return verdict }
        let verdict = probeNameTagger(for: language)
        nameTaggerVerdicts[language] = verdict
        return verdict
    }

    /// Loads what the first mid-sentence dictation needs while the person is still speaking.
    /// The name tagger takes about 90 ms per language the first time, away from the main thread.
    @MainActor
    static func warmTextFitting() async {
        _ = VoiceGlossary.dictionaryLookup(for: "ok")
        let spoken = Set(Locale.preferredLanguages.map { NLLanguage(String($0.prefix(2))) }).union([.english])
        for language in nameTaggerProbes.keys where spoken.contains(language) && nameTaggerVerdicts[language] == nil {
            let verdict = await Task.detached(priority: .utility) { probeNameTagger(for: language) }.value
            nameTaggerVerdicts[language] = verdict
        }
    }

    nonisolated static func probeNameTagger(for language: NLLanguage) -> Bool {
        guard let probe = nameTaggerProbes[language],
              NLTagger.availableTagSchemes(for: .word, language: language).contains(.nameType)
        else { return false }
        let tagger = NLTagger(tagSchemes: [.nameType])
        tagger.string = probe.sentence
        tagger.setLanguage(language, range: probe.sentence.startIndex..<probe.sentence.endIndex)
        var found: [String: NLTag] = [:]
        tagger.enumerateTags(
            in: probe.sentence.startIndex..<probe.sentence.endIndex, unit: .word, scheme: .nameType,
            options: [.omitWhitespace, .omitPunctuation, .joinNames]
        ) { tag, range in
            if let tag { found[String(probe.sentence[range])] = tag }
            return true
        }
        return probe.names.allSatisfy { found[$0.key] == $0.value }
    }

    /// Fits a transcript to the text around the cursor (UTF-16 `location` and `length` of the
    /// selection in `string`). The recognizer writes every dictation as a sentence: a capital first
    /// word and a closing period.
    /// - After a word, a digit or `, ; : (` on the same line, an ordinary capitalized first word is
    ///   lowered ("que |" + "Devemos ir." → "devemos ir."). Names, acronyms, "I" and words the
    ///   dictionaries do not know keep their capital.
    /// - Before a word or a digit later on the same line, the closing period goes, and a space
    ///   separates the two when none is there. Before `. , ; : ! ?` the closing period goes.
    /// - The smart leading space still applies.
    static func textFittedToInsertionPoint(
        _ text: String,
        in string: String,
        location: Int,
        length: Int,
        isSearchField: Bool = false,
        isOneLine: Bool = false,
        isOrdinaryWord: (String) -> Bool
    ) -> String {
        let utf16 = string.utf16
        guard location >= 0, length >= 0, location + length <= utf16.count,
              let start = utf16.index(utf16.startIndex, offsetBy: location).samePosition(in: string),
              let end = utf16.index(utf16.startIndex, offsetBy: location + length).samePosition(in: string)
        else { return text }
        let preceding = start > string.startIndex ? string[string.index(before: start)] : nil
        var lastOnLine: Character?
        var cursor = start
        while cursor > string.startIndex {
            cursor = string.index(before: cursor)
            let character = string[cursor]
            if character == " " || character == "\t" { continue }
            if !character.isNewline { lastOnLine = character }
            break
        }
        let following = end < string.endIndex ? string[end] : nil
        let nextOnLine = string[end...].first { $0 != " " && $0 != "\t" }.flatMap { $0.isNewline ? nil : $0 }

        // A query takes no closing period, nor does a name, title, address or file name.
        let isEntry = isOneLine && isShortPhrase(text) && !string.contains { ".!?".contains($0) }
        var output = isSearchField || isEntry ? droppingClosingPeriod(text) : text
        if let lastOnLine, lastOnLine.isLetter || lastOnLine.isNumber || ",;:(".contains(lastOnLine) {
            output = loweringFirstWord(output, isOrdinaryWord: isOrdinaryWord)
        }
        if let nextOnLine {
            let beforeWord = nextOnLine.isLetter || nextOnLine.isNumber
            if beforeWord || ".,;:!?".contains(nextOnLine) {
                output = droppingClosingPeriod(output)
            }
            if beforeWord, following == nextOnLine, let last = output.last, !last.isWhitespace {
                output += " "
            }
        }
        return textWithSmartLeadingSpace(output, precedingCharacter: preceding)
    }

    /// English writes these with a capital wherever they stand. "May" and "march" are left out: they are
    /// ordinary words far more often than months.
    private static let alwaysCapitalized: Set<String> = [
        "january", "february", "april", "june", "july", "august", "september", "october",
        "november", "december", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday",
        "english", "portuguese", "spanish", "french", "german", "italian", "japanese", "chinese", "korean",
        "russian", "arabic", "dutch",
    ]

    /// One sentence of at most six words. Some chat boxes are one-line fields too, and a longer
    /// sentence there is prose that keeps its period.
    private static func isShortPhrase(_ text: String) -> Bool {
        !text.dropLast().contains { ".!?\n".contains($0) } && text.split(whereSeparator: \.isWhitespace).count <= 6
    }

    private static func droppingClosingPeriod(_ text: String) -> String {
        text.hasSuffix(".") && !text.hasSuffix("..") ? String(text.dropLast()) : text
    }

    private static func loweringFirstWord(_ text: String, isOrdinaryWord: (String) -> Bool) -> String {
        let word = text.prefix(while: \.isLetter)
        guard let first = word.first, first.isUppercase,
              !word.dropFirst().contains(where: \.isUppercase),
              word != "I",
              text.dropFirst(word.count).first.map({ $0.isNumber || $0 == "_" || $0 == "'" || $0 == "’" }) != true
        else { return text }
        let lowered = word.lowercased()
        guard !alwaysCapitalized.contains(lowered), isOrdinaryWord(lowered) else { return text }
        return lowered + text.dropFirst(word.count)
    }

    static func textWithSmartLeadingSpace(_ text: String, precedingCharacter: Character?) -> String {
        guard !text.isEmpty,
              let prev = precedingCharacter,
              !prev.isWhitespace,
              !smartSpaceOpeningCharacters.contains(prev),
              let first = text.first,
              first.isLetter || first.isNumber
        else {
            return text
        }
        return " " + text
    }

    struct AXTextSnapshot: Equatable {
        let value: String?
        let rangeLocation: Int?
        let rangeLength: Int?

        var isReadable: Bool {
            value != nil && rangeLocation != nil && rangeLength != nil
        }
    }

    @MainActor
    private static func focusedElement(of appElement: AXUIElement) -> AXUIElement? {
        uiElementAttribute(appElement, focusedElementAttribute)
    }

    @MainActor
    private static func uiElementAttribute(_ element: AXUIElement, _ attribute: String) -> AXUIElement? {
        var value: CFTypeRef?
        let status = copyAttribute(element, attribute as CFString, &value)
        guard status == .success, let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        // `value` is an AXUIElementRef delivered as a CFTypeRef.
        return unsafeDowncast(value, to: AXUIElement.self)
    }

    @MainActor
    private static func isFocusedElementSecure(_ element: AXUIElement) -> Bool {
        for attribute in [roleAttribute, subroleAttribute] {
            var value: CFTypeRef?
            let status = copyAttribute(element, attribute as CFString, &value)
            if status == .success, let stringValue = value as? String, stringValue == secureTextFieldIdentifier {
                return true
            }
        }
        return false
    }

    @MainActor
    private static func textSnapshot(of element: AXUIElement) -> AXTextSnapshot {
        var rawValue: CFTypeRef?
        let textValue: String? =
            if copyAttribute(element, valueAttribute as CFString, &rawValue) == .success {
                rawValue as? String
            } else {
                nil
            }

        var rawRange: CFTypeRef?
        var location: Int?
        var length: Int?
        if copyAttribute(element, selectedTextRangeAttribute as CFString, &rawRange) == .success,
           let rawRange,
           CFGetTypeID(rawRange) == AXValueGetTypeID() {
            let axValue = unsafeDowncast(rawRange, to: AXValue.self)
            var range = CFRange()
            if AXValueGetType(axValue) == .cfRange, AXValueGetValue(axValue, .cfRange, &range) {
                location = range.location
                length = range.length
            }
        }

        return AXTextSnapshot(value: textValue, rangeLocation: location, rangeLength: length)
    }

    private static func precedingCharacter(in snapshot: AXTextSnapshot) -> Character? {
        guard let value = snapshot.value, let location = snapshot.rangeLocation else { return nil }
        return precedingCharacter(in: value, beforeUTF16Location: location)
    }

    private static func precedingCharacter(in string: String, beforeUTF16Location location: Int) -> Character? {
        guard location > 0 else { return nil }
        let utf16 = string.utf16
        guard location <= utf16.count else { return nil }
        let targetIndex = utf16.index(utf16.startIndex, offsetBy: location)
        guard let scalarIndex = targetIndex.samePosition(in: string), scalarIndex > string.startIndex else {
            return nil
        }
        return string[string.index(before: scalarIndex)]
    }

    private enum SelectedTextWrite { case unavailable, confirmed, unconfirmed }

    /// Expected full field value after replacing the captured selection. Some
    /// empty Electron fields expose a lone newline as `AXValue`; those targets
    /// treat it as a placeholder rather than content.
    static func expectedValue(
        afterInserting text: String,
        in value: String,
        selectionLocation: Int,
        selectionLength: Int,
        treatsLoneNewlineAsPlaceholder: Bool = false
    ) -> String? {
        if treatsLoneNewlineAsPlaceholder,
           value == "\n", selectionLocation == 0, selectionLength == 0 {
            return text
        }
        guard selectionLocation >= 0, selectionLength >= 0,
              let range = Range(NSRange(location: selectionLocation, length: selectionLength), in: value) else {
            return nil
        }
        return value.replacingCharacters(in: range, with: text)
    }

    /// Compares the post-insertion AX value readback with `expected`, tolerating
    /// safe DOM normalizations in web/Electron contenteditables (non-breaking spaces
    /// for spaces, CRLF normalization, and trailing block-break newline on an
    /// originally empty composer) while rejecting partial or unrelated edits.
    static func matchesExpectedValue(
        _ observed: String,
        expected: String,
        beforeValue: String = "",
        selectionLocation: Int = 0,
        selectionLength: Int = 0,
        allowsDOMNormalization: Bool = true,
        allowsTrailingNewlinePlaceholder: Bool = false
    ) -> Bool {
        if observed == expected { return true }
        guard allowsDOMNormalization else { return false }
        let normalize: (String) -> String = {
            $0.replacingOccurrences(of: "\u{00a0}", with: " ")
              .replacingOccurrences(of: "\r\n", with: "\n")
        }
        let normalizedObserved = normalize(observed)
        let normalizedExpected = normalize(expected)
        if normalizedObserved == normalizedExpected { return true }
        if allowsTrailingNewlinePlaceholder,
           selectionLocation == 0,
           selectionLength == 0,
           beforeValue.isEmpty || beforeValue == "\n",
           !normalizedExpected.hasSuffix("\n"),
           normalizedObserved == normalizedExpected + "\n" {
            return true
        }
        return false
    }

    private static func expectedValue(afterInserting text: String, in snapshot: AXTextSnapshot) -> String? {
        guard let value = snapshot.value,
              let location = snapshot.rangeLocation,
              let length = snapshot.rangeLength else { return nil }
        return expectedValue(
            afterInserting: text,
            in: value,
            selectionLocation: location,
            selectionLength: length
        )
    }

    @MainActor
    private static func setSelectedText(_ text: String, on element: AXUIElement, beforeSnapshot: AXTextSnapshot) -> SelectedTextWrite {
        if let expected = expectedValue(afterInserting: text, in: beforeSnapshot) {
            var settable: DarwinBoolean = false
            let settableStatus = isSettable(element, selectedTextAttribute as CFString, &settable)
            if settableStatus == .success, settable.boolValue {
                let status = setAttribute(element, selectedTextAttribute as CFString, text as CFTypeRef)
                // The app may still apply a write it did not answer in time: never write it twice.
                if patience.isExhausted { return .unconfirmed }
                if status == .success {
                    let afterValue = textSnapshot(of: element).value
                    if patience.isExhausted { return .unconfirmed }
                    if afterValue == nil ||
                       matchesExpectedValue(
                           afterValue ?? "",
                           expected: expected,
                           beforeValue: beforeSnapshot.value ?? "",
                           selectionLocation: beforeSnapshot.rangeLocation ?? 0,
                           selectionLength: beforeSnapshot.rangeLength ?? 0,
                           allowsDOMNormalization: true
                       ) {
                        return .confirmed
                    }
                    // If the target partially mutated or modified its value asynchronously,
                    // avoid falling through to a full AXValue rewrite that could duplicate text.
                    if let afterValue, afterValue != beforeSnapshot.value {
                        return .unconfirmed
                    }
                }
            }
        }
        // Editors that do not implement `AXSelectedText` can still accept a
        // full `AXValue` write. Only use it when the captured range is known,
        // and verify the result before reporting success.
        return setValueReplacingRange(text, on: element, beforeSnapshot: beforeSnapshot)
    }

    @MainActor
    private static func setValueReplacingRange(_ text: String, on element: AXUIElement, beforeSnapshot: AXTextSnapshot) -> SelectedTextWrite {
        var settable: DarwinBoolean = false
        guard isSettable(element, valueAttribute as CFString, &settable) == .success,
              settable.boolValue,
              let expected = expectedValue(afterInserting: text, in: beforeSnapshot),
              expected != beforeSnapshot.value else { return .unavailable }
        guard setAttribute(element, valueAttribute as CFString, expected as CFTypeRef) == .success else {
            return patience.isExhausted ? .unconfirmed : .unavailable
        }
        guard let afterValue = textSnapshot(of: element).value else {
            return patience.isExhausted ? .unconfirmed : .unavailable
        }
        if matchesExpectedValue(
            afterValue,
            expected: expected,
            beforeValue: beforeSnapshot.value ?? "",
            selectionLocation: beforeSnapshot.rangeLocation ?? 0,
            selectionLength: beforeSnapshot.rangeLength ?? 0,
            allowsDOMNormalization: true
        ) {
            var caret = CFRange(location: (beforeSnapshot.rangeLocation ?? 0) + (text as NSString).length, length: 0)
            if let caretValue = AXValueCreate(.cfRange, &caret) {
                _ = setAttribute(element, selectedTextRangeAttribute as CFString, caretValue)
            }
            return .confirmed
        }
        return afterValue == beforeSnapshot.value ? .unavailable : .unconfirmed
    }

}
