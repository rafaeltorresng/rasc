import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// The standard open panel for one audio or video file.
@MainActor
enum AudioFileChooser {
    static func present(_ chosen: @escaping @MainActor (URL) -> Void) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = AudioFileReader.extensions.compactMap { UTType(filenameExtension: $0) }
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.message = String(localized: "Choose an audio or video file to transcribe on this Mac.")
        panel.prompt = String(localized: "Transcribe")
        NSApp.activate(ignoringOtherApps: true)
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            chosen(url)
        }
    }
}

/// The meeting window while a file is being transcribed, and when it could not be.
struct FileTranscriptionView: View {
    let model: MeetingWindowModel
    let files: FileTranscription

    @State private var isConfirmingDiscard = false
    @Environment(\.rascPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        if let refusal = model.fileRefusal {
            message(refusal)
        } else {
            switch files.phase {
            case .running: progress
            case .cancelled: message(FileTranscriptionCopy.cancelled)
            case .failed(.notSaved): notSaved
            case let .failed(failure): message(failure.message)
            // The transcript takes this page's place at once.
            case .idle, .saved: Color.clear
            }
        }
    }

    /// Asking about Discard takes the place of the other buttons, as for a meeting.
    private var notSaved: some View {
        MeetingMessageView(
            text: isConfirmingDiscard
                ? FileTranscriptionCopy.discardQuestion + " " + MeetingCopy.discardUnsavedDetail
                : FileTranscriptionFailure.notSaved.message,
            glyph: .alert
        ) {
            if isConfirmingDiscard {
                Button(MeetingCopy.discardKeep) { isConfirmingDiscard = false }
                    .buttonStyle(MeetingButtonStyle(isOn: true))
                    .keyboardShortcut(.cancelAction)
                Button(MeetingCopy.discardConfirm) {
                    isConfirmingDiscard = false
                    files.discardUnsaved()
                }
                .buttonStyle(MeetingButtonStyle(isDestructive: true))
            } else {
                Button("Try Again") { files.retrySaving() }.buttonStyle(MeetingButtonStyle(isProminent: true))
                Button(MeetingCopy.discardConfirmEllipsis) { isConfirmingDiscard = true }
                    .buttonStyle(MeetingButtonStyle())
            }
        }
    }

    private func message(_ text: String) -> some View {
        MeetingMessageView(text: text, glyph: text == FileTranscriptionCopy.cancelled ? nil : .alert) {
            Button("Transcribe File…") { model.onChooseFile() }
                .buttonStyle(MeetingButtonStyle(isOn: true))
        }
    }

    private var progress: some View {
        let percent = Int(files.progress * 100)
        return VStack(spacing: 14) {
            RascDrawnVignette(kind: .voiceWaves)
            Text(files.fileName)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(palette.noteText(for: colorScheme))
                .lineLimit(2)
                .truncationMode(.middle)
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)
            Capsule()
                .fill(palette.subtleFill(for: colorScheme))
                .frame(width: 240, height: 6)
                .overlay(alignment: .leading) {
                    Capsule().fill(palette.noteText(for: colorScheme)).frame(width: 240 * files.progress)
                }
                .accessibilityElement()
                .accessibilityLabel("Transcribing")
                .accessibilityValue("\(percent) percent")
            Text(files.isWaitingForMeeting ? FileTranscriptionCopy.waitingForMeeting : String(localized: "Transcribing on this Mac · \(percent)%"))
                .font(.system(size: 12.5))
                .monospacedDigit()
                .foregroundStyle(palette.metadataText(for: colorScheme))
            Button("Cancel") { model.cancelFile() }
                .buttonStyle(MeetingButtonStyle(isOn: true))
        }
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
