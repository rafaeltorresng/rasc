import RascCore
import AppKit
import SwiftUI

enum RascSurfaceLayout {
    static let horizontalInset: CGFloat = 20
    static let topInset: CGFloat = 2
    static let orbSize: CGFloat = 20
    static let orbToAccessoryGap: CGFloat = 9
    static let scratchpadContentGap: CGFloat = 14
    static let scratchpadEmptySupportingGap: CGFloat = 8
    /// Structural separation between chrome and body — spacing only, no rule line.
    static let scratchpadChromeToBodyGap: CGFloat = 8
    static let scratchpadChromeBottomPadding: CGFloat = 10
    static let scratchpadEditorContentTopPadding: CGFloat = 12
    /// Nudges the NSTextView caret to the same cap line as the SwiftUI empty-state prompt.
    static let scratchpadEditorCaretTopInset: CGFloat = 3
    static let transientHeaderBodyGap: CGFloat = 8
    static let bottomInset: CGFloat = 12
    static let textContainerHorizontalInset: CGFloat = 5
    static let searchFieldHeight: CGFloat = 38
    static let searchFieldCornerRadius: CGFloat = 11
    static let listRowCornerRadius: CGFloat = 10
    static let listRowHorizontalPadding: CGFloat = 10
    static let listRowSpacing: CGFloat = 2
    static let listRowVerticalPadding: CGFloat = 10
    static let commandRowMinHeight: CGFloat = 50
    static let searchRowMinHeight: CGFloat = 56

    static var noteTextLeadingInset: CGFloat {
        horizontalInset + textContainerHorizontalInset
    }

    /// Top inset for editor text below the scratchpad chrome row.
    static var scratchpadEditorTopPadding: CGFloat {
        scratchpadEditorContentTopPadding
    }

    static var scratchpadChromeHeight: CGFloat {
        topInset + orbSize + scratchpadChromeBottomPadding
    }

    /// Authoritative top-leading orb anchor shared across Scratchpad, Search, and Command Palette.
    static var orbLeading: CGFloat { horizontalInset }
    static var orbTop: CGFloat { topInset }

    /// Raises the search field so it centers on the orb; tuned below full geometric centering.
    static var searchFieldOrbVerticalOffset: CGFloat {
        (searchFieldHeight - orbSize) / 2 - 3
    }
}

/// Shared header for the Search and Command Palette input fields.
struct RascSurfaceInputHeader<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        content()
            .padding(.horizontal, RascSurfaceLayout.horizontalInset)
            .padding(.top, RascSurfaceLayout.topInset)
    }
}

private struct RascTransientListRowModifier: ViewModifier {
    let isSelected: Bool
    let minHeight: CGFloat

    @Environment(\.rascPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    func body(content: Content) -> some View {
        content
            .padding(.horizontal, RascSurfaceLayout.listRowHorizontalPadding)
            .padding(.vertical, RascSurfaceLayout.listRowVerticalPadding)
            .frame(maxWidth: .infinity, minHeight: minHeight, alignment: .leading)
            .background {
                if isSelected {
                    RascTransientSelectionBackground(
                        cornerRadius: RascSurfaceLayout.listRowCornerRadius
                    )
                } else if isHovered {
                    RoundedRectangle(
                        cornerRadius: RascSurfaceLayout.listRowCornerRadius,
                        style: .continuous
                    )
                    .fill(palette.subtleFill(for: colorScheme))
                }
            }
            .contentShape(Rectangle())
            .animation(RascMotion.micro(reduceMotion: reduceMotion), value: isHovered)
            .onHover { isHovered = $0 }
    }
}

extension View {
    func rascTransientListRow(isSelected: Bool, minHeight: CGFloat) -> some View {
        modifier(RascTransientListRowModifier(isSelected: isSelected, minHeight: minHeight))
    }
}

/// Keyboard command the shared transient text field forwards to its owner.
enum RascTransientFieldCommand: Equatable {
    case moveUp
    case moveDown
    case execute
    /// ⌘↩, the second thing a surface can do with its selection.
    case alternate
    case close

    init?(keyEquivalent event: NSEvent) {
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        // Return and keypad Enter.
        guard flags == .command, [36, 76].contains(event.keyCode) else { return nil }
        self = .alternate
    }

    init?(commandSelector: Selector) {
        switch commandSelector {
        case #selector(NSResponder.moveUp(_:)):
            self = .moveUp
        case #selector(NSResponder.moveDown(_:)):
            self = .moveDown
        case #selector(NSResponder.insertNewline(_:)):
            self = .execute
        case #selector(NSResponder.cancelOperation(_:)):
            self = .close
        default:
            return nil
        }
    }
}

/// Shared single-line input for the transient surfaces. Search finds notes,
/// Commands runs actions — both fields share the same shell, focus behavior and
/// keyboard grammar.
struct RascTransientInputTextField: NSViewRepresentable {
    @Binding var text: String
    @Binding var isFocused: Bool
    let focusRequest: Int
    let placeholder: String
    let accessibilityLabel: String
    var fontSize: CGFloat = 15
    let onCommand: (RascTransientFieldCommand) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeNSView(context: Context) -> NSTextField {
        let textField = FocusRetryingTextField()
        textField.delegate = context.coordinator
        textField.onKeyEquivalent = { [weak coordinator = context.coordinator] command in
            coordinator?.parent.onCommand(command)
        }
        textField.onWindowAttached = { [weak coordinator = context.coordinator, weak textField] in
            guard let coordinator, let textField else { return }
            coordinator.retryPendingFocusIfNeeded(on: textField)
        }
        textField.isBordered = false
        textField.drawsBackground = false
        textField.focusRingType = .none
        textField.font = .systemFont(ofSize: fontSize)
        textField.placeholderString = placeholder
        textField.setAccessibilityLabel(accessibilityLabel)
        textField.cell?.usesSingleLineMode = true
        textField.setContentHuggingPriority(.defaultLow, for: .horizontal)
        return textField
    }

    private final class FocusRetryingTextField: NSTextField {
        var onWindowAttached: (() -> Void)?
        var onKeyEquivalent: ((RascTransientFieldCommand) -> Void)?

        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            if currentEditor() != nil, let command = RascTransientFieldCommand(keyEquivalent: event) {
                onKeyEquivalent?(command)
                return true
            }
            return super.performKeyEquivalent(with: event)
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window != nil {
                onWindowAttached?()
            }
        }
    }

    func updateNSView(_ textField: NSTextField, context: Context) {
        context.coordinator.parent = self

        if textField.font?.pointSize != fontSize {
            let font = NSFont.systemFont(ofSize: fontSize)
            textField.font = font
            (textField.currentEditor() as? NSTextView)?.font = font
        }

        if textField.stringValue != text {
            textField.stringValue = text
        }

        context.coordinator.focus(textField, for: focusRequest)
    }

    @MainActor
    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: RascTransientInputTextField
        private var fulfilledFocusRequest: Int?
        private var pendingFocusRequest: Int?

        init(parent: RascTransientInputTextField) {
            self.parent = parent
        }

        func controlTextDidChange(_ notification: Notification) {
            if let textField = notification.object as? NSTextField {
                parent.text = textField.stringValue
            }
        }

        func controlTextDidBeginEditing(_ notification: Notification) {
            parent.isFocused = true
        }

        func controlTextDidEndEditing(_ notification: Notification) {
            parent.isFocused = false
        }

        func control(
            _ control: NSControl,
            textView: NSTextView,
            doCommandBy commandSelector: Selector
        ) -> Bool {
            guard let command = RascTransientFieldCommand(commandSelector: commandSelector) else {
                return false
            }
            parent.onCommand(command)
            return true
        }

        func focus(_ textField: NSTextField, for request: Int) {
            guard fulfilledFocusRequest != request else { return }
            pendingFocusRequest = request

            DispatchQueue.main.async { [weak self, weak textField] in
                guard let self, let textField else { return }
                self.attemptFocus(textField, for: request)
            }
        }

        func retryPendingFocusIfNeeded(on textField: NSTextField) {
            guard let request = pendingFocusRequest, fulfilledFocusRequest != request else { return }
            DispatchQueue.main.async { [weak self, weak textField] in
                guard let self, let textField else { return }
                self.attemptFocus(textField, for: request)
            }
        }

        private func attemptFocus(_ textField: NSTextField, for request: Int) {
            guard fulfilledFocusRequest != request, let window = textField.window else { return }
            window.makeFirstResponder(textField)
            fulfilledFocusRequest = request
            pendingFocusRequest = nil
            parent.isFocused = window.firstResponder === textField.currentEditor()
                || window.firstResponder === textField
        }
    }
}

/// Content-driven sizing for the transient (Search / Command Palette) panel.
/// Keeps the compact keyboard-first feel: one or two results never leave a
/// large empty panel behind. Transient modes may go below the editor's
/// minimum height; the window `minSize` follows the active surface.
enum RascTransientPanelSizing {
    /// Input row plus the trailing gap below it.
    static let headerHeight: CGFloat = 48
    static let bottomInset: CGFloat = 12
    static let transientMinimumHeight: CGFloat = 132
    /// Transient surfaces stay below the compact default editor height so a
    /// one-line search never leaves a nearly full-size panel behind.
    static let maximumHeight: CGFloat = RascWindowMetrics.scratchpadDefault.height - 10
    static let searchMaximumHeight: CGFloat = RascWindowMetrics.scratchpadDefault.height

    static func searchHeight(resultCount: Int) -> CGFloat {
        // Search rows can contain a snippet, kept status, and an Open hint.
        // Reserve room for the Recent heading and the panel’s top content inset.
        let rows = CGFloat(max(resultCount, 0)) * (76 + RascSurfaceLayout.listRowSpacing)
        let rowsHeight = resultCount > 0 ? rows - RascSurfaceLayout.listRowSpacing + 46 : 0
        return min(max(headerHeight + rowsHeight + bottomInset, transientMinimumHeight), searchMaximumHeight)
    }

    static func paletteHeight(commandCount: Int) -> CGFloat {
        clamp(rowCount: commandCount, rowHeight: RascSurfaceLayout.commandRowMinHeight, maximum: maximumHeight)
    }

    private static func clamp(rowCount: Int, rowHeight: CGFloat, maximum: CGFloat) -> CGFloat {
        let rows = CGFloat(max(rowCount, 0)) * (rowHeight + RascSurfaceLayout.listRowSpacing)
        let rowsHeight = rowCount > 0 ? rows - RascSurfaceLayout.listRowSpacing : 0
        let raw = headerHeight + rowsHeight + bottomInset
        return min(max(raw, transientMinimumHeight), maximum)
    }
}
