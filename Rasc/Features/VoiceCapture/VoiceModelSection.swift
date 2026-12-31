import AppKit
import SwiftUI

/// Settings → Voice → Speech Model.
struct VoiceModelSection: View {
    @ObservedObject var capture: VoiceCapture

    var body: some View {
        SettingsSectionCard(title: String(localized: "Speech Model"), footer: String(localized: "Both work offline. Nothing you say leaves this Mac.")) {
            VoiceModelOptions(capture: capture)
        }
    }
}

/// The accurate model, which Rasc recommends, or the light one. Settings and onboarding show the same two.
struct VoiceModelOptions: View {
    @ObservedObject var capture: VoiceCapture
    /// Onboarding has its own margins and main button, and leaves out what is rarely needed.
    var isInGuide = false
    @Environment(\.rascPalette) private var palette
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            option(.recommended)
            if !isInGuide { SettingsRowDivider() }
            option(.light)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Speech Model")
    }

    private func option(_ reader: VoiceReader) -> some View {
        let isChosen = capture.chosenReader == reader
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                Button { capture.choose(reader) } label: {
                    HStack(alignment: .top, spacing: 10) {
                        radio(isOn: isChosen)
                            .padding(.top, 1)
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 7) {
                                Text(reader.title)
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(palette.noteText(for: scheme))
                                if reader == .recommended {
                                    Text("Recommended")
                                        .font(.system(size: 10.5, weight: .semibold))
                                        .foregroundStyle(palette.secondaryText(for: scheme))
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 1.5)
                                        .background(palette.subtleFill(for: scheme), in: Capsule())
                                }
                            }
                            Text(detail(of: reader))
                                .font(.system(size: 11.5))
                                .foregroundStyle(palette.secondaryText(for: scheme))
                                .multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!canChoose(reader))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(reader == .recommended ? String(localized: "\(reader.title), recommended") : reader.title)
                .accessibilityValue(status(of: reader))
                .accessibilityHint(detail(of: reader))
                .accessibilityAddTraits(isChosen ? [.isButton, .isSelected] : .isButton)

                control(for: reader)
                    .fixedSize()
            }
            if showsProgress(of: reader) {
                HStack(alignment: .top, spacing: 12) {
                    VoiceModelStatusView(capture: capture, reader: reader, showsLightProgress: false)
                    if isDownloading(reader) {
                        Button("Cancel") { capture.cancelDownload(of: reader) }
                            .buttonStyle(SettingsPillButtonStyle())
                            .accessibilityLabel("Cancel the download of the model \(reader.title)")
                            .fixedSize()
                    }
                }
                .padding(.leading, 25)
            }
        }
        .padding(.horizontal, isInGuide ? 0 : 14)
        .padding(.vertical, isInGuide ? 5 : 11)
    }

    private func radio(isOn: Bool) -> some View {
        ZStack {
            Circle().strokeBorder(isOn ? palette.noteText(for: scheme) : palette.metadataText(for: scheme), lineWidth: isOn ? 4.5 : 1.2)
        }
        .frame(width: 15, height: 15)
        .accessibilityHidden(true)
    }

    @ViewBuilder private func control(for reader: VoiceReader) -> some View {
        switch capture.setup(of: reader) {
        case .unchecked where isInGuide:
            Text(VoiceModelSize.text(capture.downloadBytes(of: reader)))
                .font(.system(size: 11.5).monospacedDigit())
                .foregroundStyle(palette.secondaryText(for: scheme))
                .padding(.top, 1)
        // Offered next to the download it would wait for.
        case .missing where reader == .light && capture.canUseLightMeanwhile:
            EmptyView()
        case .missing:
            HStack(spacing: 6) {
                Button("Download (\(VoiceModelSize.text(capture.downloadBytes(of: reader))))") { capture.choose(reader) }
                    .buttonStyle(SettingsPillButtonStyle(tone: isFirstChoice(reader) ? .prominent : .standard))
                    .disabled(!canChoose(reader))
                if reader == .recommended, !isInGuide { more(reader) }
            }
        case .installed:
            HStack(spacing: 6) {
                SettingsStatusBadge(text: String(localized: "Ready"), tone: .positive)
                if canRemove(reader), !isInGuide { more(reader) }
            }
        case .failed, .lowDiskSpace, .downloadFailed:
            if !isInGuide, reader == .recommended || canRemove(reader) { more(reader) }
        case .unchecked, .downloading, .importing, .preparing:
            EmptyView()
        }
    }

    /// What is rarely needed.
    private func more(_ reader: VoiceReader) -> some View {
        Menu {
            if canRemove(reader) {
                Button("Remove from This Mac (\(VoiceModelSize.text(bytesHere(of: reader))))", role: .destructive) { capture.remove(reader) }
            } else {
                Button("Choose Model Folder…") { importModel() }
            }
        } label: {
            Image(systemName: "ellipsis")
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .disabled(capture.phase != .idle)
        .accessibilityLabel("More for \(reader.title)")
    }

    private func detail(of reader: VoiceReader) -> String {
        guard reader == .light, let language = VoiceLanguage.notRead() else { return reader.detail }
        return reader.detail + " " + String(localized: "It doesn’t understand \(language).", comment: "The placeholder is a language, like Polish")
    }

    private func status(of reader: VoiceReader) -> String {
        switch capture.setup(of: reader) {
        case .installed: String(localized: "Ready")
        case .missing: String(localized: "Not downloaded")
        case .downloading: String(localized: "Downloading, \(capture.modelDownloadText(of: reader) ?? "")", comment: "The placeholder is a progress like 12 of 38 MB")
        case .importing, .preparing: String(localized: "Getting ready", comment: "Status of a speech model being prepared")
        case .downloadFailed, .failed, .lowDiskSpace: capture.problem(of: reader) ?? ""
        case .unchecked: ""
        }
    }

    private func bytesHere(of reader: VoiceReader) -> Int64 {
        reader == .light ? capture.languages.lightBytesHere(keepingAdded: capture.hasSpeechModel) : capture.modelDownloadSizeBytes
    }

    private func canRemove(_ reader: VoiceReader) -> Bool {
        reader == .light ? capture.languages.download == nil && !capture.languages.removable(keepingAdded: capture.hasSpeechModel).isEmpty : capture.canRemoveInstalledModel
    }

    /// With no model yet, the recommended download stands out.
    private func isFirstChoice(_ reader: VoiceReader) -> Bool {
        reader == .recommended && !isInGuide && !capture.isReady(.light)
    }

    /// The light model waits for a language that is being added.
    private func canChoose(_ reader: VoiceReader) -> Bool {
        capture.phase == .idle && (reader == .recommended || capture.languages.download?.isForLight != false)
    }

    private func isDownloading(_ reader: VoiceReader) -> Bool {
        if capture.setup(of: reader).isDownloading { return true }
        return reader == .recommended && capture.isFetchingModel
    }

    private func showsProgress(of reader: VoiceReader) -> Bool {
        switch capture.setup(of: reader) {
        case .unchecked, .missing, .installed: false
        case .downloading, .importing, .preparing, .downloadFailed, .failed, .lowDiskSpace: true
        }
    }

    private func importModel() {
        let panel = NSOpenPanel()
        panel.title = String(localized: "Choose Speech Model Folder")
        panel.prompt = String(localized: "Use Model")
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        let selected: (NSApplication.ModalResponse) -> Void = { response in
            if response == .OK, let folder = panel.url { capture.importModel(from: folder) }
        }
        if let window = NSApp.keyWindow {
            panel.beginSheetModal(for: window, completionHandler: selected)
        } else {
            panel.begin(completionHandler: selected)
        }
    }
}
