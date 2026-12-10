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
                        let manager = undoManager
                        Task { await session.undoFromBanner(using: manager) }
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
                if let status = session.statusText {
                    Text(status)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(status == "Kept" ? MobilePalette.keepAccent(scheme) : .secondary)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                }
                if session.canUndoDiscard {
                    HStack {
                        Text("Discarded")
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Undo") {
                            let manager = undoManager
                            Task { await session.undoFromBanner(using: manager) }
                        }
                        .fontWeight(.semibold)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(.bar)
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
        let manager = undoManager
        Task { await session.discardForUndo(using: manager) }
    }
}
