import SwiftUI

struct ScratchEditor: View {
    let session: CaptureSession
    @Environment(\.colorScheme) private var scheme
    @Environment(\.undoManager) private var undoManager
    @FocusState private var focused: Bool

    var body: some View {
        TextEditor(text: Binding(
            get: { session.text },
            set: { session.replaceText($0) }
        ))
        .focused($focused)
        .scrollContentBackground(.hidden)
        .font(.system(size: 16))
        .foregroundStyle(MobilePalette.ink(scheme))
        .padding(.horizontal, 12)
        .padding(.top, 8)
        .background(MobilePalette.paper(scheme))
        .overlay(alignment: .topLeading) {
            if session.text.isEmpty {
                Text("Write a thought")
                    .font(.system(size: 16))
                    .foregroundStyle(.tertiary)
                    .padding(.top, 16)
                    .padding(.leading, 17)
                    .allowsHitTesting(false)
            }
        }
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                if session.canUndoDiscard {
                    Button("Undo") {
                        Task { await session.undoDiscard() }
                    }
                    .fontWeight(.semibold)
                }
                Spacer()
                Button("Discard") { discard() }
                    .disabled(!session.canDiscard)
                    .tint(MobilePalette.destructive(scheme))
                Button("Keep") {
                    Task { try? await session.keep() }
                }
                .fontWeight(.semibold)
                .tint(MobilePalette.keepAccent(scheme))
                .disabled(!session.canKeep)
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                if session.canUndoDiscard {
                    HStack {
                        Text("Discarded")
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Undo") {
                            Task { await session.undoDiscard() }
                        }
                        .fontWeight(.semibold)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(.bar)
                } else if session.feedback == "Kept" {
                    Text("Kept")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(MobilePalette.keepAccent(scheme))
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                }
                if let message = session.saveError ?? session.actionError {
                    Text(message)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                }
            }
        }
        .task(id: session.editorFocusToken) {
            focused = true
        }
        .accessibilityLabel("Scratchpad")
    }

    private func discard() {
        Task {
            guard let receipt = try? await session.discard() else { return }
            undoManager?.setActionName("Discard")
            undoManager?.registerUndo(withTarget: session) { target in
                Task { @MainActor in
                    await target.undoDiscard(receipt)
                }
            }
        }
    }
}
