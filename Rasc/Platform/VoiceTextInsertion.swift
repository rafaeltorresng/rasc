import AppKit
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
        case .insertAtCursor: "Insert at cursor"
        case .clipboard: "Copy to clipboard"
        }
    }

    var detail: String {
        switch self {
        case .insertAtCursor:
            "Type into the focused text field when allowed, falling back to the clipboard if unavailable."
        case .clipboard:
            "Copy the transcript straight to the clipboard without opening Rasc or moving focus."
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
        case .scratchpad: "Capture to Scratchpad"
        case .clipboard: "Copy to Clipboard"
        case .insertAtCursor: "Insert at Cursor"
        }
    }

    var detail: String {
        switch self {
        case .scratchpad:
            "Save as an unfinished thought and open Scratchpad."
        case .clipboard:
            "Copy the transcript without opening Scratchpad or moving focus."
        case .insertAtCursor:
            "Insert into the focused text field. Falls back to the clipboard if insertion isn't available."
        }
    }
}

/// Inserts into the captured external editor without activating another app.
/// Uses Accessibility and, for verified editor targets, a Unicode keyboard event.
enum VoiceTextInsertion {
    enum Result: Equatable, Sendable {
        /// The resulting text was verified in the target editor.
        case inserted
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
        case focusChanged
        case emptyText
        /// The target only accepts synthetic text events, and the transcript
        /// contains control characters (for example a line break) that cannot
        /// be replayed as text without risking a Return key press.
        case unsupportedText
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
    private static let secureTextFieldIdentifier = "AXSecureTextField"
    private static let smartSpaceOpeningCharacters: Set<Character> = [
        "(", "[", "{", "\"", "'", "“", "‘", "«", "¿", "¡",
        "/", "-", "—", "–", "$", "€", "£", "¥", "@", "#", "\n", "\t"
    ]

    struct FocusedTarget {
        fileprivate let element: AXUIElement
        fileprivate let window: AXUIElement
        fileprivate let snapshot: AXTextSnapshot
        fileprivate let watch: FocusWatch?
        let isSecure: Bool
    }

    fileprivate final class FocusWatch: @unchecked Sendable {
        private let lock = NSLock()
        private var focusInvalidated = false
        private var contentInvalidated = false
        private var observer: AXObserver?
        private var workspaceObserver: NSObjectProtocol?

        private func markFocusChanged() { lock.withLock { focusInvalidated = true } }
        private func markContentChanged() { lock.withLock { contentInvalidated = true } }

        var changed: Bool { lock.withLock { focusInvalidated || contentInvalidated } }
        /// Structural focus or window change only; safe to check while posting key chunks.
        var focusChanged: Bool { lock.withLock { focusInvalidated } }

        @MainActor
        static func start(app: NSRunningApplication, root: AXUIElement, element: AXUIElement) -> FocusWatch? {
            let watch = FocusWatch()
            var observer: AXObserver?
            guard AXObserverCreate(app.processIdentifier, { _, _, notification, context in
                guard let context else { return }
                let watch = Unmanaged<FocusWatch>.fromOpaque(context).takeUnretainedValue()
                let name = notification as String
                if name == kAXValueChangedNotification || name == kAXSelectedTextChangedNotification {
                    watch.markContentChanged()
                } else {
                    watch.markFocusChanged()
                }
            }, &observer) == .success, let observer else { return nil }
            let context = Unmanaged.passUnretained(watch).toOpaque()
            var attachedRequired = false
            for (object, notification) in [
                (root, kAXFocusedUIElementChangedNotification),
                (root, kAXFocusedWindowChangedNotification)
            ] {
                if AXObserverAddNotification(observer, object, notification as CFString, context) == .success {
                    attachedRequired = true
                }
            }
            guard attachedRequired else { return nil }
            for (object, notification) in [
                (element, kAXSelectedTextChangedNotification),
                (element, kAXValueChangedNotification)
            ] {
                _ = AXObserverAddNotification(observer, object, notification as CFString, context)
            }
            watch.observer = observer
            CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
            let pid = app.processIdentifier
            watch.workspaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
            ) { [weak watch] notification in
                guard let activated = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                      activated.processIdentifier != pid else { return }
                watch?.markFocusChanged()
            }
            return watch
        }

        deinit {
            if let observer { CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes) }
            if let workspaceObserver { NSWorkspace.shared.notificationCenter.removeObserver(workspaceObserver) }
        }
    }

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

    private static func resolvedFocusedElement(for root: AXUIElement, pid: pid_t, wakeIfNeeded: Bool) -> AXUIElement? {
        if let element = focusedElement(of: root) { return element }
        if wakeIfNeeded {
            AXUIElementSetAttributeValue(root, manualAccessibilityAttribute as CFString, kCFBooleanTrue)
            AXUIElementSetAttributeValue(root, enhancedUserInterfaceAttribute as CFString, kCFBooleanTrue)
            if let element = focusedElement(of: root) { return element }
        }
        if let systemFocused = focusedElement(of: AXUIElementCreateSystemWide()) {
            var elementPid: pid_t = 0
            if AXUIElementGetPid(systemFocused, &elementPid) == .success, elementPid == pid {
                return systemFocused
            }
        }
        return nil
    }

    private static func resolvedWindow(for element: AXUIElement, root: AXUIElement) -> AXUIElement? {
        uiElementAttribute(element, windowAttribute)
            ?? uiElementAttribute(root, "AXFocusedWindow")
            ?? uiElementAttribute(root, mainWindowAttribute)
    }

    @MainActor
    static func captureTarget(_ app: NSRunningApplication) -> FocusedTarget? {
        guard AXIsProcessTrusted(), !app.isTerminated, app != .current else { return nil }
        let pid = app.processIdentifier
        let root = AXUIElementCreateApplication(pid)
        guard let element = resolvedFocusedElement(for: root, pid: pid, wakeIfNeeded: true),
              let window = resolvedWindow(for: element, root: root) else { return nil }
        let secure = IsSecureEventInputEnabled() || isFocusedElementSecure(element)
        let snapshot = secure ? AXTextSnapshot(value: nil, rangeLocation: nil, rangeLength: nil) : textSnapshot(of: element)
        guard secure || snapshot.isReadable else { return nil }
        let watch = secure ? nil : FocusWatch.start(app: app, root: root, element: element)
        guard secure || watch != nil else { return nil }
        return FocusedTarget(element: element, window: window, snapshot: snapshot, watch: watch, isSecure: secure)
    }

    @MainActor
    static func targetUnchanged(_ captured: FocusedTarget, app: NSRunningApplication) -> Bool {
        let pid = app.processIdentifier
        let root = AXUIElementCreateApplication(pid)
        guard !captured.isSecure, let watch = captured.watch, !watch.changed, !IsSecureEventInputEnabled(),
              NSWorkspace.shared.frontmostApplication == app,
              let focused = resolvedFocusedElement(for: root, pid: pid, wakeIfNeeded: false),
              let window = resolvedWindow(for: focused, root: root),
              CFEqual(window, captured.window),
              CFEqual(focused, captured.element), !isFocusedElementSecure(focused) else { return false }
        return captured.snapshot == textSnapshot(of: focused)
    }

    /// Electron, CEF, Chromium browsers and Firefox/Zen do not expose
    /// undoable AX text writes. They receive one verified Unicode keyboard
    /// event instead. Detection is by bundled framework or the XUL
    /// executable, never by a bundle-identifier allowlist.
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
    static func prefersUnicodeEventInsertion(for app: NSRunningApplication) -> Bool {
        guard let url = app.bundleURL else { return false }
        return prefersKeyboardEventInsertion(at: url)
    }

    /// Returns the text to post as one Unicode keyboard event, or `nil` when
    /// the transcript contains control characters. Line breaks and tabs must
    /// not be replayed as keystrokes because Return or Tab can submit or move
    /// focus in a chat composer.
    static func unicodeEventText(_ text: String, precedingCharacter: Character?) -> String? {
        let prepared = textWithSmartLeadingSpace(text, precedingCharacter: precedingCharacter)
        guard !prepared.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else {
            return nil
        }
        return prepared
    }

    @MainActor
    static func insertUnicode(_ text: String, app: NSRunningApplication, target: FocusedTarget,
                              pasteboard: NSPasteboard) async -> Result? {
        for _ in 0..<50 {
            if CGEventSource.flagsState(.hidSystemState)
                .intersection([.maskAlternate, .maskCommand, .maskControl, .maskShift]).isEmpty { break }
            do { try await Task.sleep(for: .milliseconds(20)) } catch { return nil }
        }
        guard !Task.isCancelled else { return nil }
        guard !secureInputActive, !target.isSecure else { return .blockedBySecureInput }
        guard CGEventSource.flagsState(.hidSystemState)
                .intersection([.maskAlternate, .maskCommand, .maskControl, .maskShift]).isEmpty,
              targetUnchanged(target, app: app) else {
            copy(text, to: pasteboard)
            return .copiedToClipboard(.focusChanged)
        }
        guard let prepared = unicodeEventText(text, precedingCharacter: precedingCharacter(in: target.snapshot)) else {
            copy(text, to: pasteboard)
            return .copiedToClipboard(.unsupportedText)
        }
        let units = Array(prepared.utf16)
        let chunkSize = 20
        var offset = 0
        while offset < units.count {
            guard !Task.isCancelled else { return nil }
            guard target.watch?.focusChanged != true else {
                copy(text, to: pasteboard)
                return .copiedToClipboard(.focusChanged)
            }
            var end = min(offset + chunkSize, units.count)
            if end < units.count,
               UTF16.isLeadSurrogate(units[end - 1]),
               UTF16.isTrailSurrogate(units[end]) {
                end -= 1
            }
            guard let down = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: true),
                  let up = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: false) else {
                copy(text, to: pasteboard)
                return .copiedToClipboard(.unsupportedText)
            }
            Array(units[offset..<end]).withUnsafeBufferPointer {
                down.keyboardSetUnicodeString(stringLength: $0.count, unicodeString: $0.baseAddress)
            }
            down.postToPid(app.processIdentifier)
            up.postToPid(app.processIdentifier)
            offset = end
        }
        guard let expected = expectedValue(
            afterInserting: prepared,
            in: target.snapshot,
            treatsLoneNewlineAsPlaceholder: true
        ) else {
            copy(text, to: pasteboard)
            return .copiedToClipboard(.deliveryUnconfirmed)
        }
        let pid = app.processIdentifier
        let root = AXUIElementCreateApplication(pid)
        let beforeValue = target.snapshot.value ?? ""
        let selectionLocation = target.snapshot.rangeLocation ?? 0
        let selectionLength = target.snapshot.rangeLength ?? 0
        let maxAttempts = units.count > 200 ? 20 : 12
        for attempt in 0..<maxAttempts {
            do { try await Task.sleep(for: .milliseconds(attempt == 0 ? 220 : 90)) } catch { return nil }
            guard !Task.isCancelled else { return nil }
            if let focused = resolvedFocusedElement(for: root, pid: pid, wakeIfNeeded: false),
               CFEqual(focused, target.element),
               let observed = textSnapshot(of: focused).value,
               matchesExpectedValue(
                   observed,
                   expected: expected,
                   beforeValue: beforeValue,
                   selectionLocation: selectionLocation,
                   selectionLength: selectionLength,
                   allowsDOMNormalization: true,
                   allowsTrailingNewlinePlaceholder: true
               ) {
                return .inserted
            }
        }
        copy(text, to: pasteboard)
        return .copiedToClipboard(.deliveryUnconfirmed)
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
        let appElement = AXUIElementCreateApplication(app.processIdentifier)
        var element = focusedElement(of: appElement)
        if element == nil {
            // Electron and Chromium apps often defer exposing their AX tree until requested.
            AXUIElementSetAttributeValue(appElement, manualAccessibilityAttribute as CFString, kCFBooleanTrue)
            AXUIElementSetAttributeValue(appElement, enhancedUserInterfaceAttribute as CFString, kCFBooleanTrue)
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
        let preparedText = textWithSmartLeadingSpace(text, precedingCharacter: precedingCharacter(in: snapshot))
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
    static func copy(_ text: String, to pasteboard: NSPasteboard = .general) -> Bool {
        pasteboard.clearContents()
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
        let preceding = precedingCharacter(in: textView.string, beforeUTF16Location: range.location)
        let prepared = textWithSmartLeadingSpace(text, precedingCharacter: preceding)
        textView.insertText(prepared, replacementRange: range)
        return true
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

    fileprivate struct AXTextSnapshot: Equatable {
        let value: String?
        let rangeLocation: Int?
        let rangeLength: Int?

        var isReadable: Bool {
            value != nil && rangeLocation != nil && rangeLength != nil
        }
    }

    private static func focusedElement(of appElement: AXUIElement) -> AXUIElement? {
        uiElementAttribute(appElement, focusedElementAttribute)
    }

    private static func uiElementAttribute(_ element: AXUIElement, _ attribute: String) -> AXUIElement? {
        var value: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(element, attribute as CFString, &value)
        guard status == .success, let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        // `value` is an AXUIElementRef delivered as a CFTypeRef.
        return unsafeDowncast(value, to: AXUIElement.self)
    }

    private static func isFocusedElementSecure(_ element: AXUIElement) -> Bool {
        for attribute in [roleAttribute, subroleAttribute] {
            var value: CFTypeRef?
            let status = AXUIElementCopyAttributeValue(element, attribute as CFString, &value)
            if status == .success, let stringValue = value as? String, stringValue == secureTextFieldIdentifier {
                return true
            }
        }
        return false
    }

    private static func textSnapshot(of element: AXUIElement) -> AXTextSnapshot {
        var rawValue: CFTypeRef?
        let textValue: String? =
            if AXUIElementCopyAttributeValue(element, valueAttribute as CFString, &rawValue) == .success {
                rawValue as? String
            } else {
                nil
            }

        var rawRange: CFTypeRef?
        var location: Int?
        var length: Int?
        if AXUIElementCopyAttributeValue(element, selectedTextRangeAttribute as CFString, &rawRange) == .success,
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

    private static func expectedValue(
        afterInserting text: String,
        in snapshot: AXTextSnapshot,
        treatsLoneNewlineAsPlaceholder: Bool = false
    ) -> String? {
        guard let value = snapshot.value,
              let location = snapshot.rangeLocation,
              let length = snapshot.rangeLength else { return nil }
        return expectedValue(
            afterInserting: text,
            in: value,
            selectionLocation: location,
            selectionLength: length,
            treatsLoneNewlineAsPlaceholder: treatsLoneNewlineAsPlaceholder
        )
    }

    private static func setSelectedText(_ text: String, on element: AXUIElement, beforeSnapshot: AXTextSnapshot) -> SelectedTextWrite {
        if let expected = expectedValue(afterInserting: text, in: beforeSnapshot) {
            var settable: DarwinBoolean = false
            let settableStatus = AXUIElementIsAttributeSettable(element, selectedTextAttribute as CFString, &settable)
            if settableStatus == .success, settable.boolValue {
                let status = AXUIElementSetAttributeValue(element, selectedTextAttribute as CFString, text as CFTypeRef)
                if status == .success {
                    let afterValue = textSnapshot(of: element).value
                    if let afterValue,
                       matchesExpectedValue(
                           afterValue,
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

    private static func setValueReplacingRange(_ text: String, on element: AXUIElement, beforeSnapshot: AXTextSnapshot) -> SelectedTextWrite {
        var settable: DarwinBoolean = false
        guard AXUIElementIsAttributeSettable(element, valueAttribute as CFString, &settable) == .success,
              settable.boolValue,
              let expected = expectedValue(afterInserting: text, in: beforeSnapshot),
              expected != beforeSnapshot.value else { return .unavailable }
        guard AXUIElementSetAttributeValue(element, valueAttribute as CFString, expected as CFTypeRef) == .success else {
            return .unavailable
        }
        guard let afterValue = textSnapshot(of: element).value,
              matchesExpectedValue(
                  afterValue,
                  expected: expected,
                  beforeValue: beforeSnapshot.value ?? "",
                  selectionLocation: beforeSnapshot.rangeLocation ?? 0,
                  selectionLength: beforeSnapshot.rangeLength ?? 0,
                  allowsDOMNormalization: true
              ) else { return .unconfirmed }
        var caret = CFRange(location: (beforeSnapshot.rangeLocation ?? 0) + (text as NSString).length, length: 0)
        if let caretValue = AXValueCreate(.cfRange, &caret) {
            AXUIElementSetAttributeValue(element, selectedTextRangeAttribute as CFString, caretValue)
        }
        return .confirmed
    }

}
