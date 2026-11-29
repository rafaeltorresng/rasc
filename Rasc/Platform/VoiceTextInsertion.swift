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

/// Direct text insertion into another application through the Accessibility API.
/// Never activates or steals focus; never posts synthetic keystrokes.
enum VoiceTextInsertion {
    enum Result: Equatable, Sendable {
        /// The app accepted an AXSelectedText insertion at the cursor.
        case inserted
        /// Text was placed on the clipboard instead.
        case copiedToClipboard(Reason)
        /// Secure input or a secure text field is active; nothing was inserted or copied.
        case blockedBySecureInput
        case cancelled
    }

    enum Reason: Equatable, Sendable {
        case noAccessibilityPermission
        case noTargetApplication
        case noFocusedTextField
        case insertionFailed
        case deliveryUnconfirmed
        case focusChanged
        case emptyText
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
        "(", "[", "{", "\"", "'", "“", "‘", "/", "-", "\n", "\t"
    ]

    /// The field and selection present when dictation began. Never persisted or logged.
    struct FocusedTarget {
        fileprivate let element: AXUIElement
        fileprivate let snapshot: AXTextSnapshot
        let isSecure: Bool
    }

    @MainActor
    static func captureTarget(_ app: NSRunningApplication?) -> FocusedTarget? {
        guard AXIsProcessTrusted(), let app, app != .current, !app.isTerminated else { return nil }
        let root = AXUIElementCreateApplication(app.processIdentifier)
        if focusedElement(of: root) == nil {
            AXUIElementSetAttributeValue(root, manualAccessibilityAttribute as CFString, kCFBooleanTrue)
        }
        guard let element = focusedElement(of: root) else { return nil }
        let secure = IsSecureEventInputEnabled() || isFocusedElementSecure(element)
        let snapshot = secure ? AXTextSnapshot(value: nil, rangeLocation: nil, rangeLength: nil) : textSnapshot(of: element)
        guard secure || (snapshot.rangeLocation != nil && snapshot.rangeLength != nil) else { return nil }
        return FocusedTarget(element: element, snapshot: snapshot, isSecure: secure)
    }

    @MainActor
    static func insert(
        _ text: String,
        target: NSRunningApplication?,
        expectedTarget: FocusedTarget? = nil,
        requireCapturedTarget: Bool = false,
        pasteboard: NSPasteboard = .general,
        isTrusted: @Sendable () -> Bool = { AXIsProcessTrusted() },
        isSecureInputEnabled: @Sendable () -> Bool = { IsSecureEventInputEnabled() }
    ) async -> Result {
        guard !text.isEmpty else {
            return .copiedToClipboard(.emptyText)
        }
        if isSecureInputEnabled() || expectedTarget?.isSecure == true {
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
        if requireCapturedTarget && expectedTarget == nil {
            copy(text, to: pasteboard)
            return .copiedToClipboard(.noFocusedTextField)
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
        if let expectedTarget {
            guard expectedTarget.snapshot.matchesCapturedPosition(
                snapshot, sameElement: CFEqual(expectedTarget.element, element)
            ) else {
                copy(text, to: pasteboard)
                return .copiedToClipboard(.focusChanged)
            }
        }
        let preparedText = textWithSmartLeadingSpace(text, precedingCharacter: precedingCharacter(in: snapshot))
        // These Electron editors acknowledge AXSelectedText without applying
        // it. A single Unicode key event follows their normal edit/Undo path.
        if app.bundleIdentifier == "com.todesktop.230313mzl4w4u92" ||
            app.bundleIdentifier == "com.t3tools.t3code" {
            for _ in 0..<50 {
                if CGEventSource.flagsState(.hidSystemState)
                    .intersection([.maskAlternate, .maskCommand, .maskControl, .maskShift]).isEmpty { break }
                try? await Task.sleep(for: .milliseconds(20))
            }
            guard !Task.isCancelled else { return .cancelled }
            guard CGEventSource.flagsState(.hidSystemState)
                    .intersection([.maskAlternate, .maskCommand, .maskControl, .maskShift]).isEmpty,
                  NSWorkspace.shared.frontmostApplication == app,
                  let current = focusedElement(of: appElement), CFEqual(current, element),
                  textSnapshot(of: current) == snapshot else {
                copy(text, to: pasteboard)
                return .copiedToClipboard(.focusChanged)
            }
            guard !IsSecureEventInputEnabled(), !isFocusedElementSecure(current) else {
                return .blockedBySecureInput
            }
            // Never synthesize Return or other control characters: some targets
            // interpret them as commands rather than text.
            guard !preparedText.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }),
                  let down = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: true),
                  let up = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: false) else {
                copy(text, to: pasteboard)
                return .copiedToClipboard(.insertionFailed)
            }
            let units = Array(preparedText.utf16)
            units.withUnsafeBufferPointer {
                down.keyboardSetUnicodeString(stringLength: $0.count, unicodeString: $0.baseAddress)
            }
            down.postToPid(app.processIdentifier)
            up.postToPid(app.processIdentifier)
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return .cancelled }
            if let current = focusedElement(of: appElement), CFEqual(current, element),
               snapshot.confirmsInsertion(preparedText, after: textSnapshot(of: current)) { return .inserted }
            copy(text, to: pasteboard)
            return .copiedToClipboard(.deliveryUnconfirmed)
        }
        let selectedWrite = setSelectedText(preparedText, on: element)
        if selectedWrite {
            // A successful AX write can reach the target asynchronously. Never
            // issue a second write after it was accepted: doing so can duplicate text.
            try? await Task.sleep(for: .milliseconds(200))
            guard !Task.isCancelled else { return .cancelled }
            let after = textSnapshot(of: element)
            if let replacement = selectedTextReplacement(preparedText, before: snapshot),
               replacement != snapshot.value, after.value == replacement { return .inserted }
            copy(text, to: pasteboard)
            return .copiedToClipboard(.deliveryUnconfirmed)
        }
        if let replacement = selectedTextReplacement(preparedText, before: snapshot),
           AXUIElementSetAttributeValue(element, valueAttribute as CFString, replacement as CFTypeRef) == .success {
            try? await Task.sleep(for: .milliseconds(200))
            guard !Task.isCancelled else { return .cancelled }
            if textSnapshot(of: element).value == replacement {
                if let location = snapshot.rangeLocation {
                    var caret = CFRange(location: location + preparedText.utf16.count, length: 0)
                    if let rangeValue = withUnsafeMutablePointer(to: &caret, { AXValueCreate(.cfRange, $0) }) {
                        AXUIElementSetAttributeValue(element, selectedTextRangeAttribute as CFString, rangeValue)
                    }
                }
                return .inserted
            }
            copy(text, to: pasteboard)
            return .copiedToClipboard(.deliveryUnconfirmed)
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
        guard let textView, textView.isEditable, textView.window === window else { return false }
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

    struct AXTextSnapshot: Equatable {
        let value: String?
        let rangeLocation: Int?
        let rangeLength: Int?

        var isReadable: Bool {
            value != nil && rangeLocation != nil && rangeLength != nil
        }

        func matchesCapturedPosition(_ current: Self, sameElement: Bool) -> Bool {
            sameElement && rangeLocation != nil && rangeLength != nil && self == current
        }

        func confirmsInsertion(_ text: String, after: Self) -> Bool {
            guard let expected = VoiceTextInsertion.selectedTextReplacement(text, before: self),
                  expected != value else { return false }
            if after.value == expected { return true }
            // Cursor exposes a visually empty editor as a lone AX newline.
            return value == "\n" && rangeLocation == 0 && rangeLength == 0 && after.value == text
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

    private static func setSelectedText(_ text: String, on element: AXUIElement) -> Bool {
        var settable: DarwinBoolean = false
        guard AXUIElementIsAttributeSettable(element, selectedTextAttribute as CFString, &settable) == .success,
              settable.boolValue else { return false }
        return AXUIElementSetAttributeValue(element, selectedTextAttribute as CFString, text as CFTypeRef) == .success
    }

    /// Some editors (notably Chromium/Electron and a few SwiftUI fields) expose
    /// a focused element but do not implement `AXSelectedText`. Replace the
    /// freshly read selection in `AXValue` instead, then move the caret after
    /// the inserted text. This stays inside Accessibility and never posts
    /// synthetic keystrokes.
    private static func selectedTextReplacement(
        _ text: String,
        before snapshot: AXTextSnapshot
    ) -> String? {
        guard let value = snapshot.value,
              let location = snapshot.rangeLocation,
              let length = snapshot.rangeLength,
              location >= 0, length >= 0
        else {
            return nil
        }
        let utf16 = value.utf16
        guard location <= utf16.count, length <= utf16.count - location else { return nil }
        let start = utf16.index(utf16.startIndex, offsetBy: location)
        let end = utf16.index(start, offsetBy: length)
        guard let startIndex = start.samePosition(in: value),
              let endIndex = end.samePosition(in: value)
        else {
            return nil
        }
        let replaced = String(value[value.startIndex..<startIndex]) + text + String(value[endIndex..<value.endIndex])
        return replaced
    }
}
