import AppKit
import RascCore
import SwiftUI

/// The margin's text, with a faint time beside each line written during the meeting. A click on the time shows
/// what was being said then.
struct MeetingNotesEditor: NSViewRepresentable {
    static let fontSize: CGFloat = 13.5

    let notes: MeetingNotes
    let onEdit: (String) -> Void
    let onShow: (Int64) -> Void

    @Environment(\.rascPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let editor = MeetingNotesTextView(usingTextLayoutManager: false)
        editor.delegate = context.coordinator
        editor.isRichText = false
        editor.importsGraphics = false
        editor.allowsUndo = true
        editor.drawsBackground = false
        editor.isContinuousSpellCheckingEnabled = true
        editor.isVerticallyResizable = true
        editor.isHorizontallyResizable = false
        editor.autoresizingMask = .width
        editor.minSize = .zero
        editor.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        editor.textContainer?.widthTracksTextView = false
        editor.setAccessibilityLabel(MeetingCopy.marginTitle)

        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = editor
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let editor = scroll.documentView as? MeetingNotesTextView else { return }
        context.coordinator.onEdit = onEdit
        editor.onShow = onShow
        editor.setColors(
            text: palette.secondaryTextNSColor(for: colorScheme), caret: palette.colors(for: colorScheme).noteText ?? .labelColor,
            time: palette.metadataTextNSColor(for: colorScheme)
        )
        // Mid-composition the editor is ahead of what it has reported.
        if editor.string != notes.text, !editor.hasMarkedText() {
            editor.string = notes.text
            context.coordinator.undoManager.removeAllActions()
        }
        editor.show(notes.times)
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var onEdit: (String) -> Void = { _ in }
        /// Its own, so that ⌘Z here never takes back a correction to the transcript, nor the other way around.
        let undoManager = UndoManager()

        func textDidChange(_ notification: Notification) {
            guard let editor = notification.object as? NSTextView else { return }
            onEdit(editor.string)
        }

        func undoManager(for view: NSTextView) -> UndoManager? { undoManager }
    }
}

final class MeetingNotesTextView: NSTextView {
    var onShow: (Int64) -> Void = { _ in }
    private(set) var times: [Int64?] = []
    private(set) var timeButtons: [MeetingTimeButton] = []
    private var timeColor = NSColor.secondaryLabelColor
    private let timeGap: CGFloat = 8

    func setColors(text: NSColor, caret: NSColor, time: NSColor) {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 4
        let font = NSFont.systemFont(ofSize: MeetingNotesEditor.fontSize)
        timeColor = time
        insertionPointColor = caret
        guard textColor != text || self.font != font || defaultParagraphStyle != paragraph else { return }
        defaultParagraphStyle = paragraph
        self.font = font
        textColor = text
        typingAttributes = [.font: font, .foregroundColor: text, .paragraphStyle: paragraph]
        textStorage?.addAttribute(.paragraphStyle, value: paragraph, range: NSRange(location: 0, length: string.utf16.count))
    }

    override var string: String {
        get { super.string }
        set {
            super.string = newValue
            guard let defaultParagraphStyle else { return }
            textStorage?.addAttribute(.paragraphStyle, value: defaultParagraphStyle, range: NSRange(location: 0, length: newValue.utf16.count))
        }
    }

    func show(_ times: [Int64?]) {
        self.times = times
        let marks = times.enumerated().compactMap { line, time in time.map { (line, $0) } }
        while timeButtons.count > marks.count { timeButtons.removeLast().removeFromSuperview() }
        while timeButtons.count < marks.count {
            let button = MeetingTimeButton()
            button.target = self
            button.action = #selector(showTime(_:))
            addSubview(button)
            timeButtons.append(button)
        }
        for (button, mark) in zip(timeButtons, marks) { button.show(line: mark.0, timeMs: mark.1, color: timeColor) }
        fitText()
        needsLayout = true
    }

    /// The words leave room for the times, so neither runs into the other.
    private func fitText() {
        let gutter = timeButtons.map(\.frame.width).max().map { $0 + timeGap } ?? 0
        let width = max(60, bounds.width - gutter)
        guard let textContainer, textContainer.size.width != width else { return }
        textContainer.size = NSSize(width: width, height: .greatestFiniteMagnitude)
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        fitText()
        needsLayout = true
    }

    override func layout() {
        super.layout()
        guard let layoutManager, let textContainer, !timeButtons.isEmpty else { return }
        layoutManager.ensureLayout(for: textContainer)
        let lines = MeetingNotes.lines(of: string)
        for button in timeButtons {
            guard lines.indices.contains(button.line), !lines[button.line].range.isEmpty else { button.isHidden = true; continue }
            let glyph = layoutManager.glyphIndexForCharacter(at: lines[button.line].range.lowerBound)
            let row = layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
            let baseline = textContainerOrigin.y + row.minY + layoutManager.location(forGlyphAt: glyph).y
            button.isHidden = false
            button.setFrameOrigin(NSPoint(x: bounds.width - button.frame.width - 2, y: (baseline - button.baseline).rounded()))
        }
    }

    @objc private func showTime(_ button: MeetingTimeButton) { onShow(button.timeMs) }

    /// The time of the line with the insertion point.
    var timeAtSelection: Int64? {
        let at = selectedRange().location
        guard let line = MeetingNotes.lines(of: string).firstIndex(where: { $0.range.lowerBound <= at && at <= $0.range.upperBound }),
              times.indices.contains(line)
        else { return nil }
        return times[line]
    }

    @objc private func showSelection(_ sender: Any?) {
        if let time = timeAtSelection { onShow(time) }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let base = super.menu(for: event)
        guard timeAtSelection != nil else { return base }
        let menu = (base?.copy() as? NSMenu) ?? NSMenu()
        let item = NSMenuItem(title: MeetingCopy.showInTranscript, action: #selector(showSelection(_:)), keyEquivalent: "t")
        item.keyEquivalentModifierMask = [.command, .option]
        item.target = self
        menu.insertItem(.separator(), at: 0)
        menu.insertItem(item, at: 0)
        return menu
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if window?.firstResponder === self, flags == [.command, .option],
           event.charactersIgnoringModifiers?.lowercased() == "t", let time = timeAtSelection {
            onShow(time)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

/// A small time that can be clicked, set like the times of the transcript.
final class MeetingTimeButton: NSButton {
    private(set) var line = 0
    private(set) var timeMs: Int64 = 0
    private(set) var baseline: CGFloat = 0
    private var color = NSColor.secondaryLabelColor
    private var isHovered = false { didSet { if isHovered != oldValue { setTitle() } } }

    init() {
        super.init(frame: .zero)
        isBordered = false
        toolTip = MeetingCopy.showInTranscript
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }

    required init?(coder: NSCoder) { nil }

    func show(line: Int, timeMs: Int64, color: NSColor) {
        self.line = line
        guard self.timeMs != timeMs || self.color != color || title.isEmpty else { return }
        self.timeMs = timeMs
        self.color = color
        setTitle()
        let time = MeetingHeaderFormatting.transcriptTimestamp(milliseconds: Int(timeMs))
        setAccessibilityLabel(String(localized: "Written at \(time). \(MeetingCopy.showInTranscript)", comment: "VoiceOver: when a note line was written, then the action name"))
    }

    private func setTitle() {
        let font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        attributedTitle = NSAttributedString(
            string: MeetingHeaderFormatting.transcriptTimestamp(milliseconds: Int(timeMs)),
            attributes: [.font: font, .foregroundColor: color, .underlineStyle: isHovered ? NSUnderlineStyle.single.rawValue : 0]
        )
        let size = attributedTitle.size()
        setFrameSize(NSSize(width: ceil(size.width), height: ceil(size.height)))
        baseline = font.ascender
        needsDisplay = true
    }

    /// Drawn here because a button's own cell decides the color of its title.
    override func draw(_ dirtyRect: NSRect) { attributedTitle.draw(at: .zero) }
    override var focusRingMaskBounds: NSRect { bounds }
    override func drawFocusRingMask() { NSBezierPath(roundedRect: bounds, xRadius: 3, yRadius: 3).fill() }

    override func mouseEntered(with event: NSEvent) { isHovered = true }
    override func mouseExited(with event: NSEvent) { isHovered = false }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .arrow) }
}
