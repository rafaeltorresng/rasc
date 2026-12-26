import RascCore
import AppKit
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

struct ScratchpadView: View {
    @Bindable var session: ScratchpadSession
    @Environment(\.undoManager) private var undoManager
    @Environment(\.rascPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.noteTextSize) private var noteTextSize
    @State private var globalShortcutRevision = 0
    /// Caches the refinement word-diff across body re-evaluation so the preview
    /// doesn't redo the LCS for the header label, the body and VoiceOver on every
    /// frame. Keyed by the refinement request ID.
    @State private var diffMemo = RefinementDiffMemo()

    let onEscape: () -> Void
    let onPaletteCommand: (PaletteCommand) -> Void
    let onOpenHome: () -> Void
    let onKeep: () -> Void
    let onUnkeep: () -> Void

    var body: some View {
        let _ = globalShortcutRevision
        VStack(spacing: 0) {
            if showsScratchpadChrome {
                scratchpadChrome
            }

            surfaceBodyContent
                .padding(.top, showsScratchpadChrome ? RascSurfaceLayout.scratchpadChromeToBodyGap : 0)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .animation(RascMotion.bodyContentAnimation(reduceMotion: reduceMotion), value: session.surface)
        .scratchpadCanvas()
        .registersSettingsOpenAction()
        .presentsSettings(on: session.settingsPresentationRequest)
        .onGlobalShortcutChange { globalShortcutRevision += 1 }
        .animation(RascMotion.micro(reduceMotion: reduceMotion), value: session.message)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if session.surface == .editor || session.surface == .message {
                if let discardRestoreError = session.discardRestoreErrorMessage {
                    feedbackRow(discardRestoreError) {
                        Button("Retry") { Task { await session.undoDiscard() } }
                        Button("Dismiss") { session.dismissDiscardRestoreError() }
                    }
                } else if let saveErrorMessage = session.saveErrorMessage {
                    feedbackRow(saveErrorMessage) {
                        Button("Retry") {
                            Task {
                                await session.retrySave()
                                session.requestEditorFocus()
                            }
                        }
                        Button("Dismiss") { session.dismissSaveError() }
                    }
                } else if let failure = session.completionFailure {
                    feedbackRow(failure.text) {
                        Button("Retry") { onPaletteCommand(failure.command) }
                        Button("Dismiss") { session.dismissCompletionFailure() }
                    }
                } else if session.scratchpadGuidance.unavailablePresentation != nil {
                    OnboardingScratchpadOverlay(guidance: session.scratchpadGuidance, editorText: session.text)
                } else if let message = session.message, !message.isTransient {
                    feedbackRow(message.text) {
                        if message == .unavailable(.appleIntelligenceNotEnabled) {
                            Button("System Settings") {
                                if let url = URL(string: "x-apple.systempreferences:com.apple.Siri") { NSWorkspace.shared.open(url) }
                            }
                        }
                        if message == .couldNotRefine || message == .couldNotSafelyRefineSelection {
                            Button("Retry") { session.dismissRefinementMessage(); session.startRefinement() }
                        }
                        Button("Dismiss") { session.dismissRefinementMessage() }
                    }
                } else if session.lastDiscard != nil {
                    feedbackRow(String(localized: "Thought discarded.")) {
                        Button("Undo") {
                            Task {
                                await session.undoDiscard()
                                session.requestEditorFocus()
                            }
                        }
                        Button("Dismiss") { session.dismissLastDiscard() }
                    }
                } else if session.scratchpadGuidance.isActive {
                    OnboardingScratchpadOverlay(guidance: session.scratchpadGuidance, editorText: session.text)
                }
            }
        }
        .onChange(of: session.surface) { _, surface in
            if surface != .editor {
                ListTextView.closeAllPreviews()
            }
            if surface == .refinementPreview {
                RascAccessibility.announce(String(localized: "Refinement preview. Compare the suggestion with your original before accepting."))
            } else if surface == .refining {
                RascAccessibility.announce(String(localized: "Refining"))
            }
        }
        .onChange(of: session.previewMode) { _, _ in
            if session.surface == .refinementPreview {
                RascAccessibility.announce(refinementPreviewAccessibilityLabel)
            }
        }
        .onChange(of: session.message) { _, message in
            if let message { RascAccessibility.announce(message.text) }
        }
        .onChange(of: session.completionFailure) { _, failure in
            if let failure { RascAccessibility.announce(failure.text) }
        }
        .onChange(of: session.saveErrorMessage) { _, error in
            if let error { RascAccessibility.announce(error) }
        }
        .onChange(of: session.transientFeedback) { _, feedback in
            if let feedback { RascAccessibility.announce(feedback) }
        }
        .onChange(of: session.lastDiscard) { _, receipt in
            if receipt != nil { RascAccessibility.announce(String(localized: "Thought discarded. Undo is available.")) }
        }
        .onChange(of: session.discardRestoreErrorMessage) { _, error in
            if let error { RascAccessibility.announce(error) }
        }
    }

    private func feedbackRow<Actions: View>(_ text: String, @ViewBuilder actions: () -> Actions) -> some View {
        VStack(spacing: 0) {
            Rectangle()
                .fill(palette.border(for: colorScheme).opacity(0.72))
                .frame(height: 1)

            HStack(alignment: .center, spacing: 12) {
                Text(text)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(palette.noteText(for: colorScheme))
                    .fixedSize(horizontal: false, vertical: true)

                Spacer(minLength: 8)

                HStack(spacing: 6) {
                    actions()
                }
                .buttonStyle(ScratchpadFeedbackButtonStyle())
            }
            .padding(.horizontal, RascSurfaceLayout.horizontalInset)
            .padding(.vertical, 10)
        }
        .background(palette.raisedFill(for: colorScheme))
        .accessibilityElement(children: .contain)
    }

    private var showsScratchpadChrome: Bool {
        switch session.surface {
        case .editor, .refining, .refinementPreview, .message:
            true
        case .search, .commandPalette:
            false
        }
    }

    private var showsHomeAffordance: Bool {
        switch session.surface {
        case .editor, .message:
            true
        case .search, .commandPalette, .refining, .refinementPreview:
            false
        }
    }

    private var showsNewAction: Bool {
        (session.surface == .editor || session.surface == .message)
            && (session.hasPersistableContent || session.isActiveNoteKept)
    }

    private var showsRefineAction: Bool {
        (session.surface == .editor || session.surface == .message)
            && session.hasPersistableContent
            && session.document?.hasImages != true
            && session.canPerformThoughtCompletion
    }

    private var scratchpadChrome: some View {
        HStack(alignment: .center, spacing: 8) {
            if session.surface == .refinementPreview {
                Text(refinementPreviewHeading)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(palette.secondaryText(for: colorScheme))
                    .accessibilityAddTraits(.isHeader)
                    .lineLimit(1)

                Text(refinementChangeCountLabel)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(palette.metadataText(for: colorScheme))
                    .monospacedDigit()
                    .lineLimit(1)
            } else if session.surface == .refining {
                HStack(spacing: 8) {
                    RascDrawnMark(phase: .shaping)
                    Text("Refining…")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(palette.secondaryText(for: colorScheme))
                        .lineLimit(1)
                }
            } else if let statusText {
                statusBadge(for: statusText)
            }

            Spacer(minLength: 8)

            if session.surface == .refinementPreview {
                refinementComparisonPicker
                    .layoutPriority(1)
            } else if session.surface == .refining {
                ScratchpadChromeButton(
                    title: String(localized: "Cancel"),
                    shortcut: "Esc",
                    action: handleEscape
                )
                .accessibilityLabel("Cancel refinement")
                .help("Cancel refinement (Esc)")
                .layoutPriority(1)
            } else if showsHomeAffordance {
                scratchpadTrailingActions
                    .layoutPriority(1)
            }
        }
        // Keep the writing origin fixed as the controls change between editor and preview.
        .frame(minHeight: 26)
        .padding(.horizontal, RascSurfaceLayout.horizontalInset)
        .padding(.top, RascSurfaceLayout.topInset)
        .padding(.bottom, 4)
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private func statusBadge(for text: String) -> some View {
        let isKept = text == ScratchpadSession.keptStatus
        HStack(spacing: 5) {
            if isKept {
                Circle()
                    .fill(palette.keepAccent(for: colorScheme))
                    .frame(width: 5, height: 5)
                    .accessibilityHidden(true)
            }
            Text(text)
                .font(.caption.weight(.medium))
                .foregroundStyle(statusColor(for: text))
                .lineLimit(1)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background {
            Capsule(style: .continuous)
                .fill(isKept ? palette.keepFill(for: colorScheme) : palette.subtleFill(for: colorScheme))
        }
        .overlay {
            if isKept {
                Capsule(style: .continuous)
                    .strokeBorder(palette.keepAccent(for: colorScheme).opacity(0.22), lineWidth: 1)
            }
        }
    }

    @ViewBuilder
    private var scratchpadTrailingActions: some View {
        let showsActionDivider = showsNewAction || showsRefineAction || showsThoughtCompletionAction
        HStack(spacing: 3) {
            reservedChromeButton(
                title: String(localized: "New", comment: "Button: start a new scratch"),
                shortcut: InternalShortcutStore.shared.displayString(for: .newScratch),
                isVisible: showsNewAction,
                action: { onPaletteCommand(.newScratch) }
            )
            .accessibilityLabel("New Scratch")
            .accessibilityHint(PaletteCommand.newScratch.accessibilityHint)
            .help("New Scratch (\(InternalShortcutStore.shared.displayString(for: .newScratch)))")

            if session.document?.hasImages != true {
                reservedChromeButton(
                    title: String(localized: "Refine", comment: "Refine is a product name; do not translate"),
                    shortcut: InternalShortcutStore.shared.displayString(for: .refine),
                    isVisible: showsRefineAction,
                    action: { session.startRefinement() }
                )
                .accessibilityLabel("Refine")
                .help("Refine thought (\(InternalShortcutStore.shared.displayString(for: .refine)))")
            }

            reservedChromeButton(
                title: session.isActiveNoteKept
                    ? String(localized: "Unkeep", comment: "Button: undo Keep")
                    : String(localized: "Keep", comment: "Keep is a product name; do not translate"),
                shortcut: session.isActiveNoteKept ? nil : InternalShortcutStore.shared.displayString(for: .keep),
                isPrimary: !session.isActiveNoteKept,
                isVisible: showsThoughtCompletionAction,
                action: session.isActiveNoteKept ? onUnkeep : onKeep
            )
            .accessibilityLabel(session.isActiveNoteKept ? "Unkeep" : "Keep")
            .help(
                session.isActiveNoteKept
                    ? "Return note to Scratchpad"
                    : "Keep thought (\(InternalShortcutStore.shared.displayString(for: .keep)))"
            )

            Rectangle()
                .fill(palette.border(for: colorScheme).opacity(0.65))
                .frame(width: 1, height: 14)
                .padding(.horizontal, 3)
                .opacity(showsActionDivider ? 1 : 0)
                .accessibilityHidden(true)

            ScratchpadChromeIconButton(
                systemName: "magnifyingglass",
                action: { onPaletteCommand(.findNote) }
            )
            .help("Search thoughts (\(InternalShortcutStore.shared.displayString(for: .search)))")
            .accessibilityLabel("Search thoughts")

            ScratchpadChromeIconButton(
                systemName: "command",
                action: { session.openCommandPalette() }
            )
            .help("Command Palette (\(InternalShortcutStore.shared.displayString(for: .commandPalette)))")
            .accessibilityLabel("Command Palette")

            scratchpadHomeButton
        }
        .animation(RascMotion.micro(reduceMotion: reduceMotion), value: showsNewAction)
        .animation(RascMotion.micro(reduceMotion: reduceMotion), value: showsRefineAction)
        .animation(RascMotion.micro(reduceMotion: reduceMotion), value: showsThoughtCompletionAction)
    }

    private var showsThoughtCompletionAction: Bool {
        (session.surface == .editor || session.surface == .message)
            && session.canPerformThoughtCompletion
            && (session.isActiveNoteKept || session.hasPersistableContent)
    }

    private func reservedChromeButton(
        title: String,
        shortcut: String?,
        isPrimary: Bool = false,
        isVisible: Bool,
        action: @escaping () -> Void
    ) -> some View {
        ScratchpadChromeButton(
            title: title,
            shortcut: shortcut,
            isPrimary: isPrimary,
            action: action
        )
        .opacity(isVisible ? 1 : 0)
        .allowsHitTesting(isVisible)
        .disabled(!isVisible)
        .accessibilityHidden(!isVisible)
    }

    private var scratchpadHomeButton: some View {
        ScratchpadChromeIconButton(
            systemName: "house",
            action: onOpenHome
        )
        .help("Open Home (\(GlobalShortcutFormatting.currentHomeShortcutDisplay()))")
        .accessibilityLabel("Open Rasc Home")
    }

    @ViewBuilder
    private var surfaceBodyContent: some View {
        let showsEditorUnderlay = session.surface == .editor || session.surface == .message || session.surface == .refining
        ZStack(alignment: .topLeading) {
            editorSurface
                .opacity(session.surface == .refining ? 0.78 : (showsEditorUnderlay ? 1 : 0))
                .allowsHitTesting(session.surface == .editor || session.surface == .message)
                .accessibilityHidden(!showsEditorUnderlay)

            switch session.surface {
            case .editor, .message, .refining:
                EmptyView()
            case .search:
                HistorySearchView(session: session)
            case .commandPalette:
                CommandPaletteView(session: session, onExecute: onPaletteCommand)
            case .refinementPreview:
                refinementPreviewSurface
            }
        }
    }

    @ViewBuilder
    private var editorSurface: some View {
        let isEditable = session.surface != .refining && session.surface != .refinementPreview
        ZStack(alignment: .topLeading) {
            ScratchEditor(session: session, isEditable: isEditable, onEscape: handleEscape)
                .id(session.editorIdentity)
                .padding(.horizontal, RascSurfaceMetrics.editorHorizontalPadding)
                .padding(.top, RascSurfaceMetrics.editorTopPadding)

            if session.surface == .editor, session.text.isEmpty, session.document?.hasImages != true {
                ScratchpadEmptyState()
                    .padding(.leading, RascSurfaceMetrics.editorHorizontalPadding)
                    .padding(.top, RascSurfaceMetrics.editorTopPadding)
                    .allowsHitTesting(false)
                    .transition(.opacity)
            }
        }
    }

    private var refinementPreviewHeading: String {
        let isSelection = session.refinementPreview?.request.scope == .selection
        guard let instruction = session.refinementPreview?.request.instruction else {
            return isSelection ? String(localized: "Refine selection preview") : String(localized: "Refine preview")
        }
        return isSelection
            ? String(localized: "Refine selection preview: \(instruction.text)")
            : String(localized: "Refine preview: \(instruction.text)")
    }

    private var refinementComparisonPicker: some View {
        RefinementComparisonToggle(selection: Binding(
            get: { session.previewMode },
            set: { session.previewMode = $0 }
        ))
        .onExitCommand(perform: handleEscape)
    }

    private var refinementPreviewSurface: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                refinementScrollBody
            }
            .accessibilityLabel(refinementPreviewAccessibilityLabel)

            Rectangle()
                .fill(palette.border(for: colorScheme).opacity(0.72))
                .frame(height: 1)

            HStack(spacing: 12) {
                Button {
                    _ = session.handleEscape()
                } label: {
                    RefinementActionLabel(title: String(localized: "Use original"), shortcut: RascShortcutCatalog.keepOriginal.shortcut)
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
                .accessibilityLabel("Use original")

                Spacer()

                Button {
                    Task {
                        try? await session.acceptRefinement(undoManager: undoManager)
                    }
                } label: {
                    RefinementActionLabel(title: String(localized: "Accept suggestion"), shortcut: RascShortcutCatalog.acceptSuggestion.shortcut, isPrimary: true)
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.defaultAction)
                .accessibilityLabel("Accept suggestion")
            }
            .padding(.horizontal, RascSurfaceLayout.horizontalInset)
            .padding(.vertical, 11)
        }
        .accessibilityElement(children: .contain)
        .onExitCommand(perform: handleEscape)
    }

    /// The scroll content of the preview. Text selection is disabled for the
    /// diff: it would copy struck removed text concatenated with the suggestion,
    /// plus seam characters that exist in neither input. Suggested and Original
    /// stay selectable. (The two selectability types don't unify in a ternary,
    /// so the modifier is applied in a conditional branch.)
    @ViewBuilder
    private var refinementScrollBody: some View {
        let content = refinementPreviewBody
            .font(.system(
                size: noteTextSize.points(RascSurfaceMetrics.noteFontSize),
                weight: .regular
            ))
            .lineSpacing(RascSurfaceMetrics.noteLineSpacing)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .padding(.horizontal, RascSurfaceLayout.noteTextLeadingInset)
            .padding(.top, RascSurfaceMetrics.editorTopPadding + RascSurfaceLayout.scratchpadEditorCaretTopInset)
            .padding(.bottom, 20)
        if session.previewMode == .changes {
            content.textSelection(.disabled)
        } else {
            content.textSelection(.enabled)
        }
    }

    @ViewBuilder
    private var refinementPreviewBody: some View {
        switch session.previewMode {
        case .suggested:
            Text(session.refinementPreview?.proposedNoteText ?? "")
                .foregroundStyle(palette.noteText(for: colorScheme))
        case .original:
            Text(session.refinementPreview?.request.snapshot.text ?? "")
                .foregroundStyle(palette.noteText(for: colorScheme))
        case .changes:
            Text(refinementChangesAttributed)
        }
    }

    private var refinementDiff: RefinementDiffMemo.Result {
        diffMemo.load(session.refinementPreview)
    }

    private var refinementChangesAttributed: AttributedString {
        WordDiff.attributed(
            from: refinementDiff.runs,
            textColor: palette.noteText(for: colorScheme),
            removedColor: palette.secondaryText(for: colorScheme)
        )
    }

    private var refinementChangeCount: Int {
        refinementDiff.changeCount
    }

    private var refinementChangeCountLabel: String {
        switch refinementChangeCount {
        case 0:
            String(localized: "· No changes")
        case let count:
            String(localized: "· \(count) changes")
        }
    }

    private var refinementPreviewAccessibilityLabel: String {
        switch session.previewMode {
        case .suggested:
            String(localized: "Refine preview, suggested refinement")
        case .original:
            String(localized: "Refine preview, original note")
        case .changes:
            String(localized: "Refine preview, changes diff, \(refinementChangeCount) changes. Removed words struck through, added words bold and underlined")
        }
    }

    private func statusColor(for text: String) -> Color {
        text == ScratchpadSession.keptStatus
            ? palette.keepAccent(for: colorScheme)
            : palette.secondaryText(for: colorScheme)
    }

    private var statusText: String? {
        switch session.surface {
        case .refining:
            String(localized: "Refining…")
        case .refinementPreview:
            nil
        case .message:
            session.message == .alreadyUseful ? String(localized: "Already useful", comment: "Short status: Refine found nothing to change") : (session.message?.isTransient == true ? session.message?.text : nil)
        case .editor, .search, .commandPalette:
            if let transientFeedback = session.transientFeedback {
                transientFeedback
            } else if session.isActiveNoteKept {
                ScratchpadSession.keptStatus
            } else {
                nil
            }
        }
    }

    private func handleEscape() {
        if !session.handleEscape() {
            onEscape()
        }
    }
}

/// A plain-text editor: list markers remain part of the note for search and handoff.
private struct ScratchEditor: NSViewRepresentable {
    @Bindable var session: ScratchpadSession
    let isEditable: Bool
    let onEscape: () -> Void
    @Environment(\.rascPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.noteTextSize) private var noteTextSize

    private func updateTypography(_ editor: ListTextView) {
        let colors = palette.colors(for: colorScheme)
        editor.updateTypography(
            font: .systemFont(ofSize: noteTextSize.points(RascSurfaceMetrics.noteFontSize)),
            ink: colors.noteText ?? .labelColor,
            caret: colors.focus,
            selection: colors.noteText == nil ? nil : [
                .foregroundColor: colors.actionPrimaryLabel,
                .backgroundColor: colors.actionPrimaryFill
            ]
        )
    }

    func makeCoordinator() -> Coordinator { Coordinator(session: session) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.borderType = .noBorder
        scroll.automaticallyAdjustsContentInsets = false
        scroll.contentInsets = NSEdgeInsets(top: 0, left: 0, bottom: RascSurfaceMetrics.editorBottomPadding, right: 0)
        let editor = ListTextView()
        editor.delegate = context.coordinator
        editor.escapeAction = onEscape
        editor.imagePaste = { [weak coordinator = context.coordinator] source in coordinator?.pasteImage(source) }
        editor.imagePasteFailure = { session.reportImageImportFailure(String(localized: "Couldn't paste this mixed content. Try copying the image separately.")) }
        editor.imageBoundaryFailure = { session.reportImageImportFailure(String(localized: "Images stay on separate lines. Select an image to remove it.")) }
        editor.imageCopyFailure = { session.reportImageImportFailure(String(localized: "Couldn't copy images. Select one range and try again.")) }
        editor.imageCopySuccess = { session.reportImageCopy($0) }
        editor.isRichText = true
        editor.allowsUndo = true
        editor.drawsBackground = false
        editor.configureTextContainer()
        editor.applyBodyAttributes()
        updateTypography(editor)
        editor.isVerticallyResizable = true
        editor.isHorizontallyResizable = false
        editor.autoresizingMask = [.width]
        editor.textContainer?.widthTracksTextView = true
        editor.textContainer?.containerSize = NSSize(width: scroll.contentSize.width, height: .greatestFiniteMagnitude)
        editor.setAccessibilityLabel(String(localized: "Scratchpad", comment: "Scratchpad is a product name; do not translate"))
        editor.setAccessibilityHelp(String(localized: "Write an unfinished thought. Select an image and press Space to open a larger preview. Refine is optional; Keep finishes it."))
        scroll.documentView = editor
        context.coordinator.editor = editor
        return scroll
    }

    static func dismantleNSView(_ scroll: NSScrollView, coordinator: Coordinator) {
        guard let editor = scroll.documentView as? ListTextView else { return }
        editor.closePreviewWindow()
        editor.undoManager?.removeAllActions(withTarget: editor)
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let editor = scroll.documentView as? ListTextView else { return }
        context.coordinator.session = session
        if editor.isEditable != isEditable { editor.isEditable = isEditable }
        if editor.isSelectable != isEditable { editor.isSelectable = isEditable }
        editor.escapeAction = onEscape
        editor.imagePaste = { [weak coordinator = context.coordinator] source in coordinator?.pasteImage(source) }
        editor.imagePasteFailure = { session.reportImageImportFailure(String(localized: "Couldn't paste this mixed content. Try copying the image separately.")) }
        editor.imageBoundaryFailure = { session.reportImageImportFailure(String(localized: "Images stay on separate lines. Select an image to remove it.")) }
        editor.imageCopyFailure = { session.reportImageImportFailure(String(localized: "Couldn't copy images. Select one range and try again.")) }
        editor.imageCopySuccess = { session.reportImageCopy($0) }
        updateTypography(editor)
        if editor.string != session.text || context.coordinator.renderedDocument != session.document {
            let selection = session.editorSelection
            let previousSelection = editor.selectedRange()
            let isInitialRender = !context.coordinator.hasRenderedInitialText
            context.coordinator.hasRenderedInitialText = true
            context.coordinator.renderedDocument = session.document
            if let document = session.document {
                editor.render(document)
            } else {
                editor.setPlainNoteText(session.text)
            }
            if let caret = context.coordinator.pendingCaret {
                editor.setSelectedRange(NSRange(location: min(caret, (editor.string as NSString).length), length: 0))
                context.coordinator.pendingCaret = nil
            } else if let selection {
                editor.setSelectedRange(NSRange(selection, in: session.text))
            } else if isInitialRender {
                // A fresh editor showing an already-written note (opened from Home
                // or restored): continue typing at the end, not at the default (0,0).
                let length = (editor.string as NSString).length
                editor.setSelectedRange(NSRange(location: length, length: 0))
            } else {
                let length = (editor.string as NSString).length
                let location = min(previousSelection.location, length)
                editor.setSelectedRange(NSRange(location: location, length: min(previousSelection.length, length - location)))
            }
            editor.applyParagraphStyles()
        }
        if isEditable, context.coordinator.focusRequest != session.focusRequest {
            context.coordinator.focusRequest = session.focusRequest
            editor.requestFocusWhenAttached()
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var session: ScratchpadSession
        weak var editor: ListTextView?
        var focusRequest = -1
        var renderedDocument: NoteDocument?
        var hasRenderedInitialText = false
        var pendingCaret: Int?

        init(session: ScratchpadSession) { self.session = session }

        func textDidChange(_ notification: Notification) {
            guard let editor, session.surface == .editor || session.surface == .message else { return }
            if session.document != nil {
                let document = editor.currentDocument()
                renderedDocument = document
                session.replaceDocumentFromEditor(document)
            } else {
                session.text = editor.string
                session.scheduleAutosave()
            }
            editor.applyParagraphStylesForRecentEdit()
            updateSelection(editor)
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard let editor else { return }
            updateSelection(editor)
        }

        @MainActor func pasteImage(_ sources: [NoteImageImport.Source]) {
            guard let editor else { return }
            guard editor.selectedRanges.count == 1 else {
                session.reportImageImportFailure(String(localized: "Select one insertion point for images."))
                return
            }
            let selection = editor.selectedRange()
            let epoch = session.editorEpoch
            let old = session.document ?? NoteDocument(parts: [.text(session.text)])
            guard let importTask = session.beginImageImports(sources, selection: selection) else {
                session.reportImageImportFailure(String(localized: "Wait for the current image to finish importing."))
                return
            }
            Task { @MainActor in
                do {
                    guard let caret = try await importTask.value else {
                        session.reportImageImportFailure(String(localized: "The thought changed. Paste the image again."))
                        return
                    }
                    guard session.editorEpoch == epoch else {
                        session.reportImageImportFailure(String(localized: "The thought changed. Paste the image again."))
                        return
                    }
                    pendingCaret = caret
                    if editor.string == session.text {
                        editor.setSelectedRange(NSRange(location: min(caret, (editor.string as NSString).length), length: 0))
                        pendingCaret = nil
                    }
                    if let undo = editor.undoManager, let current = session.document {
                        registerImageUndo(undo, restoring: old, inverse: current)
                    }
                } catch NoteImageImport.ImportError.tooLarge {
                    session.reportImageImportFailure(String(localized: "Images larger than 128 MB can't be pasted."))
                } catch NoteImageImport.ImportError.tooMuchContent {
                    session.reportImageImportFailure(String(localized: "This thought can't contain more than 256 MB of images."))
                } catch {
                    session.reportImageImportFailure(String(localized: "Couldn't import this image. Try another image."))
                }
            }
        }

        @MainActor private func registerImageUndo(_ undo: UndoManager, restoring: NoteDocument, inverse: NoteDocument) {
            let identity = session.editorIdentity
            undo.registerUndo(withTarget: session) { target in
                guard target.editorIdentity == identity else { return }
                self.registerImageUndo(undo, restoring: inverse, inverse: restoring)
                target.replaceDocumentFromEditor(restoring)
            }
            undo.setActionName(String(localized: "Paste Image"))
        }

        @MainActor private func updateSelection(_ editor: NSTextView) {
            let ranges = editor.selectedRanges
            let range = editor.selectedRange()
            let selection = range.length > 0 ? Range(range, in: session.text) : nil
            session.updateEditorSelection(
                selection,
                hasMultipleSelections: ranges.count > 1,
                caretUTF16Offset: range.location
            )
        }
    }
}

/// List syntax is deliberately plain text, so no separate formatting state can diverge.
final class ListTextView: NSTextView {
    var escapeAction: (() -> Void)?
    var voiceCapture: @MainActor () -> VoiceCapture = { .shared }
    var imagePaste: (([NoteImageImport.Source]) -> Void)?
    var imagePasteFailure: (() -> Void)?
    var imageBoundaryFailure: (() -> Void)?
    var imageCopyFailure: (() -> Void)?
    var imageCopySuccess: ((NoteDocument) -> Void)?
    private static let openPreviewControllers = NSHashTable<NSWindow>.weakObjects()
    private var previewWindow: NSWindow?
    private var pendingParagraphStyleRange: NSRange?
    private let marker = "• "
    private var bodyFont = RascSurfaceMetrics.noteFont
    private var bodyInk = NSColor.labelColor
    private var defaultSelectionAttributes: [NSAttributedString.Key: Any]?
    private var focusWhenAttached = false

    func requestFocusWhenAttached() {
        focusWhenAttached = true
        fulfillFocusRequest()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        fulfillFocusRequest()
    }

    private func fulfillFocusRequest() {
        guard focusWhenAttached, window != nil else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.focusWhenAttached, let window = self.window else { return }
            if window.makeFirstResponder(self) {
                self.focusWhenAttached = false
            }
        }
    }

    static func closeAllPreviews() {
        for window in openPreviewControllers.allObjects {
            window.close()
        }
    }

    func closePreviewWindow() {
        previewWindow?.close()
        previewWindow = nil
    }

    override func cancelOperation(_ sender: Any?) { escapeAction?() }

    // Formatting other than lists is not part of the note model.
    override func changeFont(_ sender: Any?) { }
    override func changeAttributes(_ sender: Any?) { }
    override func underline(_ sender: Any?) { }
    override func `subscript`(_ sender: Any?) { }
    override func superscript(_ sender: Any?) { }
    override func unscript(_ sender: Any?) { }
    override func pasteFont(_ sender: Any?) { }
    override func pasteRuler(_ sender: Any?) { }
    override func alignLeft(_ sender: Any?) { }
    override func alignRight(_ sender: Any?) { }
    override func alignCenter(_ sender: Any?) { }

    override func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
        if let action = item.action, ["changeFont:", "changeAttributes:", "underline:", "subscript:", "superscript:", "unscript:", "pasteFont:", "pasteRuler:", "alignLeft:", "alignRight:", "alignCenter:"].contains(NSStringFromSelector(action)) {
            return false
        }
        return super.validateUserInterfaceItem(item)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard window?.firstResponder === self else {
            return super.performKeyEquivalent(with: event)
        }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags == .command, event.charactersIgnoringModifiers?.lowercased() == "v" {
            paste(self)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func pasteAsPlainText(_ sender: Any?) {
        if Self.canImportImage(from: .general) {
            paste(sender)
        } else {
            super.pasteAsPlainText(sender)
        }
    }

    override func paste(_ sender: Any?) {
        let board = NSPasteboard.general
        switch Self.resolvePasteboardImport(from: board) {
        case .sources(let sources):
            imagePaste?(sources)
            return
        case .mixedFailure:
            imagePasteFailure?()
            return
        case .none:
            break
        }
        super.pasteAsPlainText(sender)
    }

    func documentForSelection() -> NoteDocument? {
        let selection = selectedRange()
        guard selection.length > 0 else { return nil }
        return try? currentDocument().selecting(selection)
    }

    override func copy(_ sender: Any?) {
        if selectedRanges.count > 1 {
            let document = currentDocument()
            if selectedRanges.contains(where: { (try? document.selecting($0.rangeValue).hasImages) == true }) {
                imageCopyFailure?()
                return
            }
        }
        guard let selection = documentForSelection(), selection.hasImages else {
            super.copy(sender)
            return
        }
        Task { @MainActor in
            do {
                try await NoteHandoff.copy(selection)
                imageCopySuccess?(selection)
            } catch { imageCopyFailure?() }
        }
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let board = sender.draggingPasteboard
        switch Self.resolvePasteboardImport(from: board) {
        case .sources(let sources):
            imagePaste?(sources)
            return true
        case .mixedFailure:
            imagePasteFailure?()
            return false
        case .none:
            if (sender.draggingSource as? ListTextView) === self {
                return super.performDragOperation(sender)
            }
            if let plain = board.string(forType: .string) {
                let point = convert(sender.draggingLocation, from: nil)
                let index = characterIndexForInsertion(at: point)
                let safeLocation = index == NSNotFound ? selectedRange().location : min(index, (string as NSString).length)
                let targetRange = NSRange(location: safeLocation, length: 0)
                if shouldChangeText(in: targetRange, replacementString: plain) {
                    replaceCharacters(in: targetRange, with: plain)
                    didChangeText()
                    setSelectedRange(NSRange(location: safeLocation + (plain as NSString).length, length: 0))
                    return true
                }
                return false
            }
            return false
        }
    }

    private enum PasteboardImportResolution {
        case sources([NoteImageImport.Source])
        case mixedFailure
        case none
    }

    private static func resolvePasteboardImport(from board: NSPasteboard) -> PasteboardImportResolution {
        if (board.types ?? []).contains(NoteHandoff.documentPasteboardType) {
            return .sources([.documentPasteboard(name: board.name.rawValue, type: NoteHandoff.documentPasteboardType.rawValue, changeCount: board.changeCount)])
        }
        let fileItemCount = (board.pasteboardItems ?? []).filter { $0.types.contains(.fileURL) }.count
        if fileItemCount > 0 {
            let urls = fileURLs(in: board)
            let images = urls.filter { UTType(filenameExtension: $0.pathExtension)?.conforms(to: .image) == true }
            if !images.isEmpty {
                if urls.count != fileItemCount || images.count != urls.count {
                    return .mixedFailure
                }
                return .sources(images.map { .file($0) })
            }
        }
        if let sources = preferredImportSources(from: board) {
            return .sources(sources)
        }
        if (board.types ?? []).contains(.rtfd) {
            return .sources([.documentPasteboard(name: board.name.rawValue, type: NSPasteboard.PasteboardType.rtfd.rawValue, changeCount: board.changeCount)])
        }
        return .none
    }

    static func fileURLs(in pasteboard: NSPasteboard) -> [URL] {
        (pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) ?? [])
            .compactMap { $0 as? URL }
    }

    static func containsImage(_ pasteboard: NSPasteboard) -> Bool {
        if case .sources = resolvePasteboardImport(from: pasteboard) { return true }
        if case .mixedFailure = resolvePasteboardImport(from: pasteboard) { return true }
        return false
    }

    static func canImportImage(from pasteboard: NSPasteboard) -> Bool {
        containsImage(pasteboard)
    }

    /// Clipboard screenshots and copy-image usually include bitmap bytes; RTFD can fail in sandboxed apps.
    static func preferredImportSources(from pasteboard: NSPasteboard) -> [NoteImageImport.Source]? {
        let changeCount = pasteboard.changeCount
        let name = pasteboard.name.rawValue
        if let sources = preferredImportSources(in: pasteboard.pasteboardItems, name: name, changeCount: changeCount) {
            return sources
        }
        for raw in Self.preferredPasteboardTypeOrder {
            let type = NSPasteboard.PasteboardType(raw)
            guard pasteboard.data(forType: type) != nil else { continue }
            return [.pasteboard(name: name, type: raw, changeCount: changeCount)]
        }
        if let type = pasteboard.types?.first(where: { UTType($0.rawValue)?.conforms(to: .image) == true }),
           pasteboard.data(forType: type) != nil {
            return [.pasteboard(name: name, type: type.rawValue, changeCount: changeCount)]
        }
        if let image = NSImage(pasteboard: pasteboard),
           let data = Self.pngData(from: image) {
            return [.data(data)]
        }
        return nil
    }

    private static func preferredImportSources(in items: [NSPasteboardItem]?, name: String, changeCount: Int) -> [NoteImageImport.Source]? {
        guard let items else { return nil }
        var collected: [NoteImageImport.Source] = []
        for (index, item) in items.enumerated() {
            var matchedForItem: NoteImageImport.Source?
            for raw in preferredPasteboardTypeOrder {
                let type = NSPasteboard.PasteboardType(raw)
                guard let data = item.data(forType: type) else { continue }
                matchedForItem = index == 0
                    ? .pasteboard(name: name, type: raw, changeCount: changeCount)
                    : .data(data)
                break
            }
            if matchedForItem == nil {
                for type in item.types where UTType(type.rawValue)?.conforms(to: .image) == true {
                    guard let data = item.data(forType: type) else { continue }
                    matchedForItem = index == 0
                        ? .pasteboard(name: name, type: type.rawValue, changeCount: changeCount)
                        : .data(data)
                    break
                }
            }
            if let matchedForItem {
                collected.append(matchedForItem)
            }
        }
        return collected.isEmpty ? nil : collected
    }

    private static let preferredPasteboardTypeOrder = [
        NSPasteboard.PasteboardType.png.rawValue,
        NSPasteboard.PasteboardType.tiff.rawValue,
        "public.png",
        "public.tiff",
        "public.jpeg",
        "public.heic",
        "public.heif",
        "com.compuserve.gif",
        "org.webmproject.webp",
    ]

    private static func pngData(from image: NSImage) -> Data? {
        guard let tiff = image.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiff) else { return nil }
        return bitmap.representation(using: .png, properties: [:])
    }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2, let container = textContainer, let layout = layoutManager {
            var point = convert(event.locationInWindow, from: nil)
            point.x -= textContainerOrigin.x
            point.y -= textContainerOrigin.y
            let index = layout.characterIndex(for: point, in: container, fractionOfDistanceBetweenInsertionPoints: nil)
            if let attachment = imageAttachment(at: index) {
                openPreview(attachment)
                return
            }
        }
        super.mouseDown(with: event)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        // AppKit selects the word under the pointer here, so ask about the selection afterwards.
        let base = super.menu(for: event)
        var items: [NSMenuItem] = []
        if let container = textContainer, let layout = layoutManager {
            var point = convert(event.locationInWindow, from: nil)
            point.x -= textContainerOrigin.x
            point.y -= textContainerOrigin.y
            let index = layout.characterIndex(for: point, in: container, fractionOfDistanceBetweenInsertionPoints: nil)
            if let attachment = imageAttachment(at: index) {
                let item = NSMenuItem(title: String(localized: "Open Image", comment: "Menu command: show the image larger"), action: #selector(openImageFromMenu(_:)), keyEquivalent: "")
                item.representedObject = attachment
                items.append(item)
            }
        }
        if customWordSelection != nil, voiceCapture().enabled {
            items.append(NSMenuItem(title: String(localized: "Add to Custom Words…"), action: #selector(addSelectionToCustomWords(_:)), keyEquivalent: ""))
        }
        guard !items.isEmpty else { return base }
        let menu = (base?.copy() as? NSMenu) ?? NSMenu()
        menu.insertItem(.separator(), at: 0)
        for item in items.reversed() {
            item.target = self
            menu.insertItem(item, at: 0)
        }
        return menu
    }

    /// The single selected word or phrase Custom Words can learn.
    var customWordSelection: CustomWordSelection? {
        guard isEditable, selectedRanges.count == 1 else { return nil }
        return CustomWordSelection(in: string, range: selectedRange())
    }

    @objc func addSelectionToCustomWords(_ sender: Any?) {
        guard let selection = customWordSelection, window != nil,
              let container = textContainer, let layout = layoutManager else { return }
        let glyphs = layout.glyphRange(forCharacterRange: selection.range, actualCharacterRange: nil)
        let rect = layout.boundingRect(forGlyphRange: glyphs, in: container)
            .offsetBy(dx: textContainerOrigin.x, dy: textContainerOrigin.y)
        let popover = NSPopover()
        popover.behavior = .transient
        let capture = voiceCapture()
        let view = AddCustomWordView(
            heard: selection.text,
            replacedAlias: { capture.customWord(spelled: $0)?.alias },
            onSave: { [weak self, weak popover] spelling in
                guard let self else { return nil }
                let problem = await self.teach(selection, spelling: spelling)
                if problem == nil { popover?.close() }
                return problem
            },
            onCancel: { [weak popover] in popover?.close() }
        )
        popover.contentViewController = NSHostingController(rootView: RascAppearanceView { view })
        popover.show(relativeTo: rect, of: self, preferredEdge: .maxY)
    }

    /// Saves the correction, then spells the selection the same way, as one undoable edit.
    func teach(_ selection: CustomWordSelection, spelling: String) async -> String? {
        let spelling = spelling.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        if let problem = await voiceCapture().teachCustomWord(heard: selection.text, spelling: spelling) {
            return problem
        }
        // The note may have changed while saving; only the text that was selected is replaced.
        let note = string as NSString
        if NSMaxRange(selection.range) <= note.length, note.substring(with: selection.range) == selection.text,
           selection.text != spelling {
            insertText(spelling, replacementRange: selection.range)
        }
        return nil
    }

    @objc private func openImageFromMenu(_ item: NSMenuItem) {
        if let attachment = item.representedObject as? RascImageAttachment { openPreview(attachment) }
    }

    override func keyDown(with event: NSEvent) {
        let selected = selectedRange()
        if event.charactersIgnoringModifiers == " ", selected.length == 1,
           event.modifierFlags.intersection(.deviceIndependentFlagsMask).isEmpty,
           let attachment = imageAttachment(at: selected.location) {
            openPreview(attachment)
            return
        }
        super.keyDown(with: event)
    }

    private func imageAttachment(at index: Int) -> RascImageAttachment? {
        guard let storage = textStorage, index >= 0, index < storage.length else { return nil }
        return storage.attribute(.attachment, at: index, effectiveRange: nil) as? RascImageAttachment
    }

    private func openPreview(_ attachment: RascImageAttachment) {
        let data = attachment.imageData
        Task { [weak self] in
            let image = await Task.detached(priority: .userInitiated) { () -> CGImage? in
                guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
                return CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 4096, kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary)
            }.value
            guard let self, let image else { return }
            let visible = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1000, height: 700)
            let size = NSSize(width: min(1000, visible.width * 0.85), height: min(700, visible.height * 0.85))
            let window = RascImagePreviewWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
            window.title = String(localized: "Image", comment: "Title of the image preview window")
            window.level = self.window?.level ?? .normal
            window.isReleasedWhenClosed = false
            let imageSize = NSSize(width: image.width, height: image.height)
            let fitScale = min(1.0, min(size.width / max(imageSize.width, 1), size.height / max(imageSize.height, 1)))
            let fittedSize = NSSize(
                width: max(1, floor(imageSize.width * fitScale)),
                height: max(1, floor(imageSize.height * fitScale))
            )
            let view = NSImageView(frame: NSRect(origin: .zero, size: fittedSize))
            view.image = NSImage(cgImage: image, size: imageSize)
            view.imageScaling = .scaleProportionallyDown
            view.autoresizingMask = [.width, .height]
            view.setAccessibilityLabel(String(localized: "Image preview"))
            window.contentView = view
            window.setContentSize(fittedSize)
            window.center()
            self.previewWindow?.close()
            self.previewWindow = window
            Self.openPreviewControllers.add(window)
            window.makeKeyAndOrderFront(nil)
        }
    }

    func setPlainNoteText(_ text: String) {
        textStorage?.setAttributedString(NSAttributedString(string: text, attributes: bodyAttributes))
        applyBodyAttributes()
    }

    func applyBodyAttributes(in targetRange: NSRange? = nil) {
        typingAttributes = bodyAttributes
        guard !hasMarkedText(), let storage = textStorage else { return }
        let fullLength = storage.length
        let scope = targetRange.map { NSIntersectionRange($0, NSRange(location: 0, length: fullLength)) }
            ?? NSRange(location: 0, length: fullLength)
        guard scope.length > 0 else { return }
        storage.beginEditing()
        defer { storage.endEditing() }
        var location = scope.location
        let end = NSMaxRange(scope)
        while location < end {
            if imageAttachment(at: location) != nil {
                location += 1
                continue
            }
            var range = NSRange(location: location, length: 0)
            while range.location + range.length < end, imageAttachment(at: range.location + range.length) == nil {
                range.length += 1
            }
            guard range.length > 0 else { break }
            storage.addAttributes(bodyAttributes, range: range)
            location = NSMaxRange(range)
        }
    }

    func configureTextContainer() {
        textContainer?.lineFragmentPadding = 0
        textContainer?.widthTracksTextView = true
        textContainerInset = NSSize(
            width: RascSurfaceLayout.textContainerHorizontalInset,
            height: RascSurfaceLayout.scratchpadEditorCaretTopInset
        )
    }

    func updateTypography(
        font: NSFont,
        ink: NSColor,
        caret: NSColor,
        selection: [NSAttributedString.Key: NSColor]?
    ) {
        if insertionPointColor != caret { insertionPointColor = caret }
        if let selection {
            if defaultSelectionAttributes == nil { defaultSelectionAttributes = selectedTextAttributes }
            if selectedTextAttributes as? [NSAttributedString.Key: NSColor] != selection {
                selectedTextAttributes = selection
            }
        } else if let defaultSelectionAttributes {
            selectedTextAttributes = defaultSelectionAttributes
            self.defaultSelectionAttributes = nil
        }

        guard bodyFont != font || bodyInk != ink else { return }
        bodyFont = font
        bodyInk = ink
        // Changing display attributes should leave the text and the undo manager alone.
        applyParagraphStyles()
    }

    private var bodyAttributes: [NSAttributedString.Key: Any] {
        [
            .font: bodyFont,
            .foregroundColor: bodyInk,
        ]
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    func render(_ document: NoteDocument) {
        let output = NSMutableAttributedString()
        for part in document.parts {
            switch part {
            case .text(let text):
                output.append(NSAttributedString(string: text, attributes: bodyAttributes))
            case let .image(data, type):
                let attachment = RascImageAttachment(data: data, type: type)
                configureImageAttachmentCell(attachment, data: data)
                output.append(NSAttributedString(attachment: attachment))
                Task { [weak self, weak attachment] in
                    guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return }
                    let cgImage = await Task.detached(priority: .userInitiated) {
                        CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 1600, kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary)
                    }.value
                    guard let self, let attachment, let cgImage, attachment.preview == nil || attachment.preview!.width < cgImage.width else { return }
                    attachment.preview = cgImage
                    self.configureImageAttachmentCell(attachment, data: data)
                    self.resizeImageAttachments()
                }
            }
        }
        textStorage?.setAttributedString(output)
        applyBodyAttributes()
    }

    override func setFrameSize(_ newSize: NSSize) {
        let oldWidth = frame.width
        super.setFrameSize(newSize)
        if abs(oldWidth - newSize.width) > 1 { resizeImageAttachments() }
    }

    private func configureImageAttachmentCell(_ attachment: RascImageAttachment, data: Data) {
        if attachment.preview == nil {
            attachment.preview = Self.thumbnail(for: data, maxPixelSize: 1600)
        }
        let width = max(1, bounds.width - 12)
        if let preview = attachment.preview {
            let imageWidth = min(CGFloat(preview.width), width)
            let size = NSSize(width: imageWidth, height: imageWidth * CGFloat(preview.height) / CGFloat(preview.width))
            let image = NSImage(cgImage: preview, size: size)
            image.accessibilityDescription = String(localized: "Image. Select it and press Space to open a larger preview.")
            attachment.attachmentCell = RascImageAttachmentCell(imageCell: image)
            return
        }
        let placeholderSize = NSSize(width: min(200, width), height: 120)
        let placeholder = NSImage(size: placeholderSize)
        placeholder.lockFocus()
        NSColor.quaternaryLabelColor.setFill()
        NSBezierPath(rect: NSRect(origin: .zero, size: placeholderSize)).fill()
        placeholder.unlockFocus()
        attachment.attachmentCell = RascImageAttachmentCell(imageCell: placeholder)
    }

    private static func thumbnail(for data: Data, maxPixelSize: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            kCGImageSourceCreateThumbnailWithTransform: true,
        ] as CFDictionary)
    }

    private func resizeImageAttachments() {
        guard let storage = textStorage else { return }
        storage.enumerateAttribute(.attachment, in: NSRange(location: 0, length: storage.length)) { value, _, _ in
            guard let attachment = value as? RascImageAttachment, let preview = attachment.preview else { return }
            let width = min(CGFloat(preview.width), max(1, bounds.width - 12))
            let size = NSSize(width: width, height: width * CGFloat(preview.height) / CGFloat(preview.width))
            let image = NSImage(cgImage: preview, size: size)
            image.accessibilityDescription = String(localized: "Image. Select it and press Space to open a larger preview.")
            attachment.attachmentCell = RascImageAttachmentCell(imageCell: image)
        }
        layoutManager?.invalidateLayout(forCharacterRange: NSRange(location: 0, length: storage.length), actualCharacterRange: nil)
        needsDisplay = true
    }

    func currentDocument() -> NoteDocument {
        guard let storage = textStorage else { return NoteDocument(parts: [.text(string)]) }
        var parts: [NoteDocument.Part] = []
        storage.enumerateAttribute(.attachment, in: NSRange(location: 0, length: storage.length)) { value, range, _ in
            if let image = value as? RascImageAttachment {
                parts.append(.image(data: image.imageData, typeIdentifier: image.typeIdentifier))
            } else {
                parts.append(.text((storage.string as NSString).substring(with: range)))
            }
        }
        return NoteDocument(parts: parts)
    }

    override func shouldChangeText(in affectedCharRange: NSRange, replacementString: String?) -> Bool {
        guard let replacementString, let storage = textStorage,
              affectedCharRange.location != NSNotFound,
              affectedCharRange.location <= storage.length,
              affectedCharRange.length <= storage.length - affectedCharRange.location else {
            return super.shouldChangeText(in: affectedCharRange, replacementString: replacementString)
        }
        let end = NSMaxRange(affectedCharRange)
        let beforeImage = affectedCharRange.location > 0 && imageAttachment(at: affectedCharRange.location - 1) != nil
        let afterImage = end < storage.length && imageAttachment(at: end) != nil
        let text = storage.string as NSString
        if beforeImage {
            let nextIsNewline = end < storage.length && text.substring(with: NSRange(location: end, length: 1)) == "\n"
            guard replacementString.hasPrefix("\n") || (replacementString.isEmpty && (nextIsNewline || end == storage.length)) else {
                imageBoundaryFailure?()
                return false
            }
        }
        if afterImage {
            let previousIsNewline = affectedCharRange.location > 0 && text.substring(with: NSRange(location: affectedCharRange.location - 1, length: 1)) == "\n"
            guard replacementString.hasSuffix("\n") || (replacementString.isEmpty && (previousIsNewline || affectedCharRange.location == 0)) else {
                imageBoundaryFailure?()
                return false
            }
        }
        let shouldAllow = super.shouldChangeText(in: affectedCharRange, replacementString: replacementString)
        if shouldAllow {
            pendingParagraphStyleRange = NSRange(
                location: affectedCharRange.location,
                length: (replacementString as NSString).length
            )
        }
        return shouldAllow
    }

    override func insertText(_ insertString: Any, replacementRange: NSRange) {
        typingAttributes = bodyAttributes
        if let attributed = insertString as? NSAttributedString {
            var unsupported = false
            attributed.enumerateAttribute(.attachment, in: NSRange(location: 0, length: attributed.length)) { value, _, _ in
                if value != nil && !(value is RascImageAttachment) { unsupported = true }
            }
            if unsupported { imagePasteFailure?(); return }
        }
        let value = (insertString as? NSAttributedString)?.string ?? (insertString as? String)
        let selected = replacementRange.location == NSNotFound ? selectedRange() : replacementRange
        if let value, !value.isEmpty, selected.length == 0,
           selected.location <= (string as NSString).length {
            let before = selected.location > 0 && imageAttachment(at: selected.location - 1) != nil
            let after = selected.location < (string as NSString).length && imageAttachment(at: selected.location) != nil
            if before || after {
                let prefix = before && !value.hasPrefix("\n") ? "\n" : ""
                let suffix = after && !value.hasSuffix("\n") ? "\n" : ""
                super.insertText(prefix + value + suffix, replacementRange: selected)
                setSelectedRange(NSRange(location: selected.location + ((prefix + value) as NSString).length, length: 0))
                return
            }
        }
        if value == " ", selected.length == 0, selected.location > 0 {
            let text = string as NSString
            let line = text.lineRange(for: NSRange(location: selected.location, length: 0))
            if selected.location == line.location + 1, text.substring(with: NSRange(location: line.location, length: 1)) == "-" {
                super.insertText(marker, replacementRange: NSRange(location: line.location, length: 1))
                return
            }
        }
        super.insertText(insertString, replacementRange: replacementRange)
    }

    override func insertNewline(_ sender: Any?) {
        let selection = selectedRange()
        guard selection.length == 0 else { super.insertNewline(sender); return }
        let text = string as NSString
        let line = text.lineRange(for: selection)
        let prefixLength = (marker as NSString).length
        guard line.length >= prefixLength,
              text.substring(with: NSRange(location: line.location, length: prefixLength)) == marker,
              selection.location >= line.location + prefixLength else {
            super.insertNewline(sender); return
        }
        let lineText = text.substring(with: line).trimmingCharacters(in: .newlines)
        if lineText == marker {
            super.insertText("", replacementRange: NSRange(location: line.location, length: prefixLength))
        } else {
            super.insertText("\n" + marker, replacementRange: selection)
        }
    }

    override func deleteBackward(_ sender: Any?) {
        let selection = selectedRange()
        if selection.length == 0, selection.location >= 2,
           (string as NSString).substring(with: NSRange(location: selection.location - 1, length: 1)) == "\n",
           imageAttachment(at: selection.location - 2) != nil {
            setSelectedRange(NSRange(location: selection.location - 2, length: 1))
            return
        }
        let length = (marker as NSString).length
        if selection.length == 0, selection.location >= length {
            let text = string as NSString
            let line = text.lineRange(for: selection)
            if selection.location == line.location + length,
               text.substring(with: NSRange(location: line.location, length: length)) == marker {
                super.insertText("", replacementRange: NSRange(location: line.location, length: length))
                return
            }
        }
        super.deleteBackward(sender)
    }

    override func deleteForward(_ sender: Any?) {
        let selection = selectedRange()
        let text = string as NSString
        if selection.length == 0, selection.location + 1 < text.length,
           text.substring(with: NSRange(location: selection.location, length: 1)) == "\n",
           imageAttachment(at: selection.location + 1) != nil {
            setSelectedRange(NSRange(location: selection.location + 1, length: 1))
            return
        }
        super.deleteForward(sender)
    }

    func applyParagraphStylesForRecentEdit() {
        let recent = pendingParagraphStyleRange
        pendingParagraphStyleRange = nil
        applyParagraphStyles(in: recent)
    }

    func applyParagraphStyles(in editedRange: NSRange? = nil) {
        guard let layoutManager, let textStorage else {
            applyBodyAttributes()
            return
        }
        let text = string as NSString
        let targetRange: NSRange
        if let editedRange, editedRange.location <= text.length {
            let safeRange = NSRange(
                location: editedRange.location,
                length: min(editedRange.length, text.length - editedRange.location)
            )
            targetRange = text.lineRange(for: safeRange)
        } else {
            targetRange = NSRange(location: 0, length: textStorage.length)
        }
        applyBodyAttributes(in: targetRange)
        guard targetRange.length > 0 else { return }
        layoutManager.removeTemporaryAttribute(.paragraphStyle, forCharacterRange: targetRange)
        var location = targetRange.location
        let end = NSMaxRange(targetRange)
        while location < end {
            let line = text.lineRange(for: NSRange(location: location, length: 0))
            let style = NSMutableParagraphStyle()
            style.lineSpacing = RascSurfaceMetrics.noteLineSpacing
            if lineContainsImageAttachment(line) {
                style.paragraphSpacingBefore = 6
                style.paragraphSpacing = 6
            }
            if line.length >= 2, text.substring(with: NSRange(location: location, length: 2)) == marker {
                style.headIndent = (marker as NSString).size(withAttributes: [.font: bodyFont]).width
            }
            layoutManager.addTemporaryAttribute(.paragraphStyle, value: style, forCharacterRange: line)
            location = NSMaxRange(line)
        }
    }

    private func lineContainsImageAttachment(_ line: NSRange) -> Bool {
        let end = NSMaxRange(line)
        for index in line.location..<end where imageAttachment(at: index) != nil {
            return true
        }
        return false
    }
}

/// A selection worth teaching to Custom Words: one line, short, with a letter or number.
struct CustomWordSelection: Equatable {
    let text: String
    /// UTF-16 range of `text`, without the spaces around it.
    let range: NSRange

    init?(in string: String, range: NSRange) {
        guard range.length > 0, let selected = Range(range, in: string) else { return nil }
        let trimmed = string[selected].trimmingCharacters(in: .whitespaces)
        guard Self.accepts(trimmed), let found = string.range(of: trimmed, range: selected) else { return nil }
        text = trimmed
        self.range = NSRange(found, in: string)
    }

    static func accepts(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        return trimmed.count <= VoiceCustomWord.maximumLength
            && trimmed.contains { $0.isLetter || $0.isNumber }
            && !trimmed.contains { $0.isNewline || $0 == "\u{FFFC}" }
    }
}

/// The popover behind "Add to Custom Words…": one field, prefilled with what Rasc heard.
struct AddCustomWordView: View {
    let heard: String
    /// The "sounds like" an entry with this spelling already has.
    let replacedAlias: (String) -> String?
    let onSave: (String) async -> String?
    let onCancel: () -> Void

    @Environment(\.rascPalette) private var palette
    @Environment(\.colorScheme) private var scheme
    @State private var spelling: String
    @State private var problem: String?
    @FocusState private var focused: Bool

    init(
        heard: String,
        replacedAlias: @escaping (String) -> String? = { _ in nil },
        onSave: @escaping (String) async -> String?,
        onCancel: @escaping () -> Void
    ) {
        self.heard = heard
        self.replacedAlias = replacedAlias
        self.onSave = onSave
        self.onCancel = onCancel
        _spelling = State(initialValue: heard)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("Spell it as")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(palette.noteText(for: scheme))
            TextField("Word or phrase", text: $spelling)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 13))
                .focused($focused)
                .onSubmit { Task { problem = await onSave(spelling) } }
                .accessibilityLabel("Spell it as")
            note(String(localized: "Rasc heard: \(heard)"))
            if let alias = replacedAlias(spelling), alias.localizedCaseInsensitiveCompare(heard) != .orderedSame {
                note(String(localized: "Replaces “\(alias)” as how it sounds."))
            }
            if let everyday = VoiceCustomWord.everydayWordNote(alias: heard, term: spelling) { note(everyday) }
            if let problem { note(problem) }
            note(String(localized: "Return saves to Custom Words.", comment: "Return is the key; Custom Words is a feature name"))
        }
        .padding(14)
        .frame(width: 260, alignment: .leading)
        .onExitCommand(perform: onCancel)
        .onAppear { focused = true }
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11.5))
            .foregroundStyle(palette.secondaryText(for: scheme))
            .fixedSize(horizontal: false, vertical: true)
    }
}

private final class RascImagePreviewWindow: NSWindow {
    override func cancelOperation(_ sender: Any?) { close() }
}

private final class RascImageAttachment: NSTextAttachment {
    let imageData: Data
    let typeIdentifier: String
    var preview: CGImage?

    init(data: Data, type: String) {
        imageData = data
        typeIdentifier = type
        super.init(data: data, ofType: type)
    }

    required init?(coder: NSCoder) { nil }
}

/// Draws the image cell clipped to an 8 pt continuous rounded rectangle, then a
/// 1 px pure-black (light) / pure-white (dark) hairline outline at 10 % alpha.
private final class RascImageAttachmentCell: NSTextAttachmentCell {
    override func draw(withFrame cellFrame: NSRect, in controlView: NSView?) {
        let cornerRadius: CGFloat = 8
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(roundedRect: cellFrame, xRadius: cornerRadius, yRadius: cornerRadius).addClip()
        super.draw(withFrame: cellFrame, in: controlView)
        NSGraphicsContext.restoreGraphicsState()

        let dark = controlView?.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let color: NSColor = dark ? .white : .black
        let width = max(0, cellFrame.width - 1)
        let height = max(0, cellFrame.height - 1)
        guard width > 0, height > 0 else { return }
        color.withAlphaComponent(0.1).setStroke()
        let path = NSBezierPath(
            roundedRect: NSRect(x: cellFrame.minX + 0.5, y: cellFrame.minY + 0.5, width: width, height: height),
            xRadius: max(0, cornerRadius - 0.5),
            yRadius: max(0, cornerRadius - 0.5)
        )
        path.lineWidth = 1
        path.stroke()
    }
}

private struct ScratchpadEmptyState: View {
    @Environment(\.rascPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.noteTextSize) private var noteTextSize
    @ObservedObject private var voiceCapture = VoiceCapture.shared
    @ObservedObject private var shortcuts = GlobalShortcutStore.shared

    var body: some View {
        VStack(alignment: .leading, spacing: RascSurfaceMetrics.scratchpadEmptySupportingGap) {
            Text("Write something unfinished…")
                .font(.system(size: noteTextSize.points(RascSurfaceMetrics.scratchpadPlaceholderFontSize), weight: .regular))
                .foregroundStyle(palette.secondaryText(for: colorScheme))

            if VoiceCapture.isSupported && voiceCapture.enabled {
                Text(voiceEmptyHint)
                    .font(.caption)
                    .foregroundStyle(palette.metadataText(for: colorScheme))
            }
        }
        .padding(.leading, RascSurfaceLayout.textContainerHorizontalInset)
        .padding(.top, RascSurfaceLayout.scratchpadEditorCaretTopInset)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var voiceEmptyHint: String {
        let voiceTrigger = shortcuts.trigger(for: .voiceScratchpad) != nil
            ? shortcuts.displayString(for: .voiceScratchpad)
            : nil
        let dictateTrigger = shortcuts.trigger(for: .voiceDictate) != nil
            ? shortcuts.displayString(for: .voiceDictate)
            : nil

        switch (voiceTrigger, dictateTrigger) {
        case let (voice?, dictate?):
            return String(localized: "Or press \(voice) to speak here · \(dictate) to dictate anywhere")
        case let (voice?, nil):
            return String(localized: "Or press \(voice) to speak a thought")
        case let (nil, dictate?):
            return String(localized: "Press \(dictate) to dictate anywhere")
        case (nil, nil):
            return String(localized: "Voice is ready — assign a shortcut in Settings → Voice", comment: "Settings → Voice is a path in the app")
        }
    }
}

private struct ScratchpadChromeIconButton: View {
    let systemName: String
    let action: () -> Void

    @Environment(\.rascPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(
                    isHovered
                        ? palette.noteText(for: colorScheme)
                        : palette.secondaryText(for: colorScheme)
                )
                .frame(width: 26, height: 26)
                .background {
                    if isHovered {
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(palette.subtleFill(for: colorScheme))
                    }
                }
                .contentShape(Rectangle().inset(by: -3))
        }
        .buttonStyle(.plain)
        .animation(RascMotion.micro(reduceMotion: reduceMotion), value: isHovered)
        .onHover { isHovered = $0 }
    }
}

private struct ScratchpadChromeButton: View {
    let title: String
    var shortcut: String?
    var isPrimary = false
    let action: () -> Void

    @Environment(\.rascPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(title)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(titleColor)

                if let shortcut {
                    Text(shortcut)
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundStyle(shortcutColor)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(backgroundFill)
            }
            .overlay {
                if isPrimary {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(
                            palette.keepAccent(for: colorScheme).opacity(isHovered ? 0.36 : 0.22),
                            lineWidth: 1
                        )
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .animation(RascMotion.micro(reduceMotion: reduceMotion), value: isHovered)
        .onHover { isHovered = $0 }
    }

    private var titleColor: Color {
        if isPrimary {
            return palette.keepAccent(for: colorScheme)
        }
        return isHovered
            ? palette.noteText(for: colorScheme)
            : palette.secondaryText(for: colorScheme)
    }

    private var shortcutColor: Color {
        isPrimary
            ? palette.keepAccent(for: colorScheme)
            : palette.metadataText(for: colorScheme)
    }

    private var backgroundFill: Color {
        if isPrimary {
            return palette.keepFill(for: colorScheme).opacity(isHovered ? 1.0 : 0.92)
        }
        return isHovered
            ? palette.subtleFill(for: colorScheme)
            : .clear
    }
}

private struct RefinementComparisonToggle: View {
    @Binding var selection: ScratchpadSession.RefinePreviewMode

    @Environment(\.rascPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 2) {
            ForEach(ScratchpadSession.RefinePreviewMode.allCases) { mode in
                let isSelected = selection == mode
                Button {
                    selection = mode
                } label: {
                    Text(mode.title)
                        .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                        .foregroundStyle(
                            isSelected
                                ? palette.noteText(for: colorScheme)
                                : palette.metadataText(for: colorScheme)
                        )
                        .padding(.horizontal, 10)
                        .frame(height: 22)
                        .background {
                            if isSelected {
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(palette.selectionFill(for: colorScheme))
                                    .overlay {
                                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                                            .strokeBorder(
                                                palette.selectionStroke(for: colorScheme),
                                                lineWidth: contrast == .increased ? 1.5 : 1
                                            )
                                    }
                            }
                        }
                        .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(mode.title)
                .accessibilityAddTraits(isSelected ? [.isSelected, .isButton] : .isButton)
            }
        }
        .padding(2)
        .background {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(palette.subtleFill(for: colorScheme))
        }
        .animation(RascMotion.selection(reduceMotion: reduceMotion), value: selection)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Compare refinement")
    }
}

private struct ScratchpadFeedbackButtonStyle: ButtonStyle {
    @Environment(\.rascPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(palette.noteText(for: colorScheme))
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(
                        configuration.isPressed || isHovered
                            ? palette.selectionFill(for: colorScheme)
                            : palette.subtleFill(for: colorScheme)
                    )
            }
            .overlay {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(palette.border(for: colorScheme).opacity(0.65), lineWidth: 1)
            }
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
            .animation(RascMotion.micro(reduceMotion: reduceMotion), value: isHovered)
            .onHover { isHovered = $0 }
    }
}

private struct RefinementActionLabel: View {
    let title: String
    let shortcut: String
    var isPrimary = false

    @Environment(\.rascPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 7) {
            Text(title)
                .font(.caption.weight(.medium))
                .foregroundStyle(titleColor)

            Text(shortcut)
                .font(.caption2.monospaced().weight(.medium))
                .foregroundStyle(shortcutColor)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background {
            if isPrimary {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(palette.actionPrimaryFill(for: colorScheme).opacity(isHovered ? 0.90 : 1.0))
            } else {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(palette.subtleFill(for: colorScheme).opacity(isHovered ? 1.0 : 0.65))
            }
        }
        .overlay {
            if !isPrimary {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(
                        palette.border(for: colorScheme).opacity(isHovered ? 0.85 : 0.48),
                        lineWidth: 1
                    )
            }
        }
        .contentShape(Rectangle())
        .animation(RascMotion.micro(reduceMotion: reduceMotion), value: isHovered)
        .onHover { isHovered = $0 }
    }

    private var titleColor: Color {
        if isPrimary {
            return palette.actionPrimaryLabel(for: colorScheme)
        }
        return isHovered
            ? palette.noteText(for: colorScheme)
            : palette.secondaryText(for: colorScheme)
    }

    private var shortcutColor: Color {
        isPrimary
            ? palette.actionPrimaryLabel(for: colorScheme).opacity(0.82)
            : palette.metadataText(for: colorScheme)
    }
}

/// Computes the refinement word-diff at most once per refinement request. The
/// runs and change count are cached together; the preview only assembles the
/// attributed string on demand, and body re-evaluation stays off the LCS path.
private final class RefinementDiffMemo {
    struct Result {
        let runs: [WordDiff.Run]
        let changeCount: Int
    }

    private static let empty = Result(runs: [], changeCount: 0)

    private var requestID: UUID?
    private var result: Result = .init(runs: [], changeCount: 0)

    func load(_ preview: RefinementPreview?) -> Result {
        guard let preview else {
            requestID = nil
            result = Self.empty
            return result
        }
        if requestID == preview.request.requestID { return result }
        let runs = WordDiff.diff(
            from: preview.request.snapshot.text,
            to: preview.proposedNoteText
        )
        result = Result(runs: runs, changeCount: WordDiff.changeCount(of: runs))
        requestID = preview.request.requestID
        return result
    }
}
