import SwiftUI

/// The speech model on its way, or the reason it is not here with Retry. Onboarding, the Dictate
/// playground and Settings all show this, so they never disagree. Empty when there is nothing to say.
struct VoiceModelStatusView: View {
    @ObservedObject var capture: VoiceCapture
    /// Which of the two; the chosen one when nil.
    var reader: VoiceReader?
    /// Settings shows it with the light model itself.
    var showsLightProgress = true
    @Environment(\.rascPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let reader = reader ?? capture.chosenReader
        VStack(alignment: .leading, spacing: 10) {
            status(of: reader)
            if reader == .recommended, capture.canUseLightMeanwhile { meanwhile }
        }
    }

    /// Voice does not have to wait for the large download.
    @ViewBuilder private var meanwhile: some View {
        let library = capture.languages
        if library.isLightReady {
            note(String(localized: "Voice already works with the light model. The accurate model takes over when it’s ready."))
        } else if let download = library.download, download.isForLight {
            if showsLightProgress { note(String(localized: "Light model: \(VoiceModelSize.progress(download.downloaded, of: download.total))", comment: "The placeholder is a progress like 12 of 38 MB")) }
        } else {
            VStack(alignment: .leading, spacing: 4) {
                if let problem = library.lightProblem { note(problem) }
                Button("Use the light model meanwhile (\(VoiceModelSize.text(library.lightBytes)))") { library.addForLight() }
                    .buttonStyle(.plain)
                    .font(.system(size: 12, weight: .medium))
                    .underline()
                    .foregroundStyle(palette.noteText(for: colorScheme))
                    .disabled(library.download != nil)
            }
        }
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12))
            .monospacedDigit()
            .foregroundStyle(palette.secondaryText(for: colorScheme))
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private func status(of reader: VoiceReader) -> some View {
        switch capture.setup(of: reader) {
        case .downloading(let downloaded, let total):
            VStack(alignment: .leading, spacing: 6) {
                ProgressView(value: Double(min(downloaded, max(total, 1))), total: Double(max(total, 1)))
                    .accessibilityHidden(true)
                Text(capture.modelDownloadText(of: reader) ?? "")
                    .monospacedDigit()
                    .foregroundStyle(palette.secondaryText(for: colorScheme))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .font(.system(size: 12))
            .accessibilityElement(children: .combine)
            .accessibilityLabel(String(localized: "Downloading the speech model"))
            .accessibilityValue(capture.modelDownloadText(of: reader) ?? "")
        case .importing:
            working(String(localized: "Checking the speech model…"))
        case .preparing:
            working(String(localized: "Getting the speech model ready. The first time can take a minute."))
        case .downloadFailed, .failed, .lowDiskSpace:
            if let problem = capture.problem(of: reader) {
                HStack(alignment: .center, spacing: 12) {
                    Text(problem)
                        .font(.system(size: 12))
                        .foregroundStyle(palette.noteText(for: colorScheme))
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button(reader == .recommended && capture.modelProblem == .folder
                        ? String(localized: "Download (\(VoiceModelSize.text(capture.downloadBytes(of: reader))))") : String(localized: "Retry")) {
                        capture.retry(reader)
                    }
                    .buttonStyle(SettingsPillButtonStyle())
                    .fixedSize()
                }
            }
        case .unchecked, .missing, .installed:
            EmptyView()
        }
    }

    private func working(_ text: String) -> some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small).accessibilityHidden(true)
            Text(text)
                .font(.system(size: 12))
                .foregroundStyle(palette.secondaryText(for: colorScheme))
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}
