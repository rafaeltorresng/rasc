import SwiftUI

/// The speech model on its way, or the reason it is not here with Retry. Onboarding, the Dictate
/// playground and Settings all show this, so they never disagree. Empty when there is nothing to say.
struct VoiceModelStatusView: View {
    @ObservedObject var capture: VoiceCapture
    @Environment(\.rascPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        switch capture.setup {
        case .downloading(let downloaded, let total):
            VStack(alignment: .leading, spacing: 6) {
                ProgressView(value: Double(min(downloaded, max(total, 1))), total: Double(max(total, 1)))
                    .accessibilityHidden(true)
                Text(capture.modelDownloadText ?? "")
                    .monospacedDigit()
                    .foregroundStyle(palette.secondaryText(for: colorScheme))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .font(.system(size: 12))
            .accessibilityElement(children: .combine)
            .accessibilityLabel(String(localized: "Downloading the speech model"))
            .accessibilityValue(capture.modelDownloadText ?? "")
        case .importing:
            working(String(localized: "Checking the speech model…"))
        case .preparing:
            working(String(localized: "Getting the speech model ready. The first time can take a minute."))
        case .downloadFailed, .failed, .lowDiskSpace:
            if let problem = capture.modelProblem {
                HStack(alignment: .center, spacing: 12) {
                    Text(problem.message)
                        .font(.system(size: 12))
                        .foregroundStyle(palette.noteText(for: colorScheme))
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button(problem == .folder ? String(localized: "Download (\(VoiceModelSize.text(capture.modelDownloadSizeBytes)))") : String(localized: "Retry")) {
                        capture.enableAndDownloadIfMissing()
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
