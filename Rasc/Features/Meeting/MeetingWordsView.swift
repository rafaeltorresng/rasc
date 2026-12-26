import AppKit
import RascCore
import SwiftUI

/// What can be done to a paragraph of a saved transcript. There is no free editing, so it stays a record.
struct MeetingLineActions {
    let count: (String) -> Int
    let correct: (_ heard: String, _ spelling: String) async -> Bool
    let remove: (MeetingTurn) -> Void
}

/// A paragraph of a saved transcript: selectable words, with the corrections in their menu.
struct MeetingWordsView: NSViewRepresentable {
    static let fontSize: CGFloat = 14.5
    static let lineSpacing: CGFloat = 4.5
    static var firstBaseline: CGFloat {
        let font = NSFont.systemFont(ofSize: fontSize)
        return NSLayoutManager().defaultBaselineOffset(for: font)
    }

    let turn: MeetingTurn
    let label: String
    let query: String
    let actions: MeetingLineActions

    @Environment(\.rascPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast

    func makeNSView(context: Context) -> MeetingWordsTextView {
        let view = MeetingWordsTextView(usingTextLayoutManager: false)
        view.isEditable = false
        view.isSelectable = true
        view.drawsBackground = false
        view.textContainerInset = .zero
        view.textContainer?.lineFragmentPadding = 0
        view.textContainer?.widthTracksTextView = true
        view.isVerticallyResizable = false
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return view
    }

    func updateNSView(_ view: MeetingWordsTextView, context: Context) {
        view.turn = turn
        view.actions = actions
        view.setAccessibilityLabel(label)
        view.setAccessibilityCustomActions([
            NSAccessibilityCustomAction(name: MeetingCopy.removeLineCommand) { [weak view] in
                view?.removeLine(nil)
                return view != nil
            },
        ])
        let paragraph = NSMutableParagraphStyle()
        // SwiftUI rounds each row up to a whole point more than AppKit does.
        paragraph.lineSpacing = Self.lineSpacing + 1
        paragraph.lineBreakStrategy = .standard
        let words = NSMutableAttributedString(string: turn.text, attributes: [
            .font: NSFont.systemFont(ofSize: Self.fontSize),
            .foregroundColor: palette.colors(for: colorScheme).noteText ?? .labelColor,
            .paragraphStyle: paragraph,
        ])
        let colors = palette.colors(for: colorScheme)
        let mark = contrast == .increased ? colors.searchMarkContrast : colors.searchMark
        for word in RascSearchMatch.queryWords(query) {
            for hit in RascSearchMatch.ranges(of: word, in: turn.text, tokenStartOnly: true) {
                words.addAttribute(.backgroundColor, value: mark, range: NSRange(hit, in: turn.text))
            }
        }
        view.show(words)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: MeetingWordsTextView, context: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite, width > 0 else { return nil }
        return CGSize(width: width, height: nsView.height(for: width))
    }
}

final class MeetingWordsTextView: NSTextView {
    var turn: MeetingTurn?
    var actions: MeetingLineActions?

    private var measured: (width: CGFloat, height: CGFloat)?

    func show(_ words: NSAttributedString) {
        guard let textStorage, !textStorage.isEqual(to: words) else { return }
        textStorage.setAttributedString(words)
        measured = nil
    }

    func height(for width: CGFloat) -> CGFloat {
        guard let textStorage, textStorage.length > 0 else { return 0 }
        if let measured, measured.width == width { return measured.height }
        // Measured apart, so that asking about one width does not lay the text out for another.
        let storage = NSTextStorage(attributedString: textStorage)
        let layout = NSLayoutManager()
        let container = NSTextContainer(size: NSSize(width: width, height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        layout.addTextContainer(container)
        storage.addLayoutManager(layout)
        layout.ensureLayout(for: container)
        let height = ceil(layout.usedRect(for: container).height)
        measured = (width, height)
        return height
    }

    // Tab goes from control to control, not through every paragraph, unless the person asked macOS for that.
    override var canBecomeKeyView: Bool { NSApp.isFullKeyboardAccessEnabled && super.canBecomeKeyView }

    override func resignFirstResponder() -> Bool {
        let resigned = super.resignFirstResponder()
        // Only one paragraph at a time looks selected.
        if resigned { setSelectedRange(NSRange(location: 0, length: 0)) }
        return resigned
    }

    /// The whole words of the selection, when they are worth correcting.
    var selectedWords: CustomWordSelection? {
        guard selectedRanges.count == 1 else { return nil }
        return CustomWordSelection(in: string, range: MeetingWord.wholeWords(around: selectedRange(), in: string))
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        // AppKit selects the word under the pointer here, so ask about the selection afterwards.
        let base = super.menu(for: event)
        let menu = (base?.copy() as? NSMenu) ?? NSMenu()
        for (index, item) in lineItems().enumerated() { menu.insertItem(item, at: index) }
        return menu
    }

    func lineItems() -> [NSMenuItem] {
        guard let actions, turn != nil else { return [] }
        var items: [NSMenuItem] = []
        if let selectedWords, actions.count(selectedWords.text) > 0 {
            items.append(NSMenuItem(title: MeetingCopy.correctCommand, action: #selector(correctSelection(_:)), keyEquivalent: ""))
        }
        items.append(NSMenuItem(title: MeetingCopy.removeLineCommand, action: #selector(removeLine(_:)), keyEquivalent: ""))
        for item in items { item.target = self }
        return items + [.separator()]
    }

    @objc func removeLine(_ sender: Any?) {
        if let turn { actions?.remove(turn) }
    }

    @objc func correctSelection(_ sender: Any?) {
        guard let actions, let selection = selectedWords, window != nil, let textContainer, let layoutManager else { return }
        let glyphs = layoutManager.glyphRange(forCharacterRange: selection.range, actualCharacterRange: nil)
        let rect = layoutManager.boundingRect(forGlyphRange: glyphs, in: textContainer)
        let popover = NSPopover()
        popover.behavior = .transient
        let view = MeetingCorrectionView(
            heard: selection.text, count: actions.count(selection.text),
            onSave: { [weak popover] spelling in
                if await actions.correct(selection.text, spelling) { popover?.close() }
            },
            onCancel: { [weak popover] in popover?.close() }
        )
        popover.contentViewController = NSHostingController(rootView: RascAppearanceView { view })
        popover.show(relativeTo: rect, of: self, preferredEdge: .maxY)
    }
}

/// The popover behind "Correct in This Transcript…": one field, prefilled with what Rasc heard.
struct MeetingCorrectionView: View {
    let heard: String
    let count: Int
    let onSave: (String) async -> Void
    let onCancel: () -> Void

    @Environment(\.rascPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    @State private var spelling: String
    @FocusState private var isFocused: Bool

    init(heard: String, count: Int, onSave: @escaping (String) async -> Void, onCancel: @escaping () -> Void) {
        self.heard = heard
        self.count = count
        self.onSave = onSave
        self.onCancel = onCancel
        _spelling = State(initialValue: heard)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("Spell it as")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(palette.noteText(for: colorScheme))
            TextField("Word or phrase", text: $spelling)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 13))
                .focused($isFocused)
                .onSubmit { Task { await onSave(spelling) } }
                .accessibilityLabel("Spell it as")
            note(String(localized: "Rasc heard: \(heard)"))
            note(count == 1
                ? String(localized: "Return corrects it here, the only time it appears.")
                : String(localized: "Return corrects all \(count) in this transcript."))
        }
        .padding(14)
        .frame(width: 260, alignment: .leading)
        .onExitCommand(perform: onCancel)
        .onAppear { isFocused = true }
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11.5))
            .foregroundStyle(palette.secondaryText(for: colorScheme))
            .fixedSize(horizontal: false, vertical: true)
    }
}
