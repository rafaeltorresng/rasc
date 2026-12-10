import RascCore
import AppKit

/// NSPanel that can receive keyboard focus while remaining a non-activating utility surface.
@MainActor
final class ScratchpadPanel: NSPanel {
    override var canBecomeKey: Bool { true }

    override var canBecomeMain: Bool { false }

    /// Invoked on each keyDown before the responder chain. Returning true consumes
    /// the event. The panel uses this to drive refinement-preview navigation,
    /// which controls in the responder chain (the comparison picker's segmented
    /// control) would otherwise swallow.
    var keyDownHandler: ((NSEvent) -> Bool)?
    var escapeHandler: (() -> Bool)?
    var onBeforeOrderFront: (() -> Void)?

    override init(
        contentRect: NSRect,
        styleMask style: NSWindow.StyleMask,
        backing backingStoreType: NSWindow.BackingStoreType,
        defer flag: Bool
    ) {
        super.init(contentRect: contentRect, styleMask: style, backing: backingStoreType, defer: flag)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }

    override func cancelOperation(_ sender: Any?) {
        _ = escapeHandler?()
    }

    override func setFrame(_ frameRect: NSRect, display flag: Bool) {
        if flag {
            onBeforeOrderFront?()
        }
        super.setFrame(frameRect, display: flag)
    }

    override func orderFront(_ sender: Any?) {
        onBeforeOrderFront?()
        super.orderFront(sender)
    }

    override func orderFrontRegardless() {
        onBeforeOrderFront?()
        super.orderFrontRegardless()
    }

    override func makeKeyAndOrderFront(_ sender: Any?) {
        onBeforeOrderFront?()
        super.makeKeyAndOrderFront(sender)
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, keyDownHandler?(event) == true {
            return
        }
        super.sendEvent(event)
    }
}
