import Foundation

/// The two models that can read Voice and Dictate. What each does better was measured in
/// Experiments/VoiceCapture/MEASUREMENTS.md.
enum VoiceReader: String, CaseIterable, Identifiable, Sendable {
    /// Fluid Speech Pro: about half the mistakes, and more than one language in a sentence.
    case recommended
    /// TinyASR: a small download that is ready at once.
    case light

    var id: Self { self }
    var other: Self { self == .light ? .recommended : .light }

    static func stored(in preferences: UserDefaults) -> Self {
        preferences.string(forKey: VoiceCapture.readerPreferenceKey).flatMap(Self.init) ?? .recommended
    }

    var title: String {
        switch self {
        case .recommended: String(localized: "Accurate", comment: "Name of the more accurate of two speech models")
        case .light: String(localized: "speechModel.light", defaultValue: "Light", comment: "Name of the smaller of two speech models")
        }
    }

    var detail: String {
        switch self {
        case .recommended:
            String(localized: "Makes the fewest mistakes. Understands 25 languages, even mixed in one sentence. Meetings and files need it.")
        case .light:
            String(localized: "Small and ready in seconds. Makes about twice as many mistakes, and understands fewer languages, one per recording.")
        }
    }
}
