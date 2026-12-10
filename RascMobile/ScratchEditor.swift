import SwiftUI
import UIKit

struct ScratchEditor: View {
    let session: CaptureSession
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ZStack(alignment: .topLeading) {
            ScratchTextView(
                text: Binding(
                    get: { session.text },
                    set: { session.replaceText($0) }
                ),
                focusToken: session.editorFocusToken,
                ink: UIColor(MobilePalette.ink(scheme))
            )
            if session.text.isEmpty {
                Text("Write a thought")
                    .font(.system(size: 16))
                    .foregroundStyle(.tertiary)
                    .padding(.top, 16)
                    .padding(.leading, 21)
                    .allowsHitTesting(false)
            }
        }
        .background(MobilePalette.paper(scheme))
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
    }
}

struct ScratchTextView: UIViewRepresentable {
    @Binding var text: String
    var focusToken: Int
    var ink: UIColor

    func makeCoordinator() -> Coordinator {
        Coordinator(text: $text)
    }

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.delegate = context.coordinator
        view.font = .systemFont(ofSize: 16)
        view.backgroundColor = .clear
        view.textColor = ink
        view.tintColor = UIColor(white: 0.4, alpha: 1)
        view.textContainerInset = UIEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)
        view.keyboardDismissMode = .interactive
        view.alwaysBounceVertical = true
        view.accessibilityLabel = "Scratchpad"
        view.text = text
        return view
    }

    func updateUIView(_ uiView: UITextView, context: Context) {
        if uiView.text != text {
            uiView.text = text
            let end = uiView.endOfDocument
            uiView.selectedTextRange = uiView.textRange(from: end, to: end)
        }
        uiView.textColor = ink
        guard context.coordinator.appliedFocusToken != focusToken else { return }
        context.coordinator.appliedFocusToken = focusToken
        DispatchQueue.main.async {
            uiView.becomeFirstResponder()
        }
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        @Binding var text: String
        var appliedFocusToken = -1

        init(text: Binding<String>) {
            _text = text
        }

        func textViewDidChange(_ textView: UITextView) {
            text = textView.text ?? ""
        }
    }
}
