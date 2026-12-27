import Foundation

/// Where the recorder appears while Rasc listens.
enum VoiceRecorderPosition: String, CaseIterable, Identifiable, Sendable {
    /// Grows out of the notch, or sits under the menu bar on displays without one.
    case top
    /// Floats above the Dock.
    case bottom

    var id: String { rawValue }

    func title(hasNotch: Bool) -> String {
        switch self {
        case .top: hasNotch ? String(localized: "Notch", comment: "Recorder position: the MacBook camera notch") : String(localized: "Top")
        case .bottom: String(localized: "Bottom")
        }
    }
}

/// How much the bottom recorder shows. At the top it is always minimal and opens on hover.
enum VoiceRecorderStyle: String, CaseIterable, Identifiable, Sendable {
    case full
    case minimal

    var id: String { rawValue }

    var title: String {
        switch self {
        case .full: String(localized: "Full", comment: "Recorder style that shows everything")
        case .minimal: String(localized: "Minimal")
        }
    }
}
