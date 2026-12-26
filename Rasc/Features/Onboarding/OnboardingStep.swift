import RascCore
import AVFoundation
import Foundation

enum OnboardingFocus: String, Codable, CaseIterable, Sendable, Identifiable {
    case scratchpadAndVoice
    case scratchpadOnly

    var id: String { rawValue }

    var title: String {
        switch self {
        case .scratchpadAndVoice: String(localized: "Scratchpad + Voice & Dictate")
        case .scratchpadOnly: String(localized: "Scratchpad only")
        }
    }

    var subtitle: String {
        switch self {
        case .scratchpadAndVoice:
            String(localized: "Capture quick thoughts with a shortcut, or speak notes and dictate into any app.")
        case .scratchpadOnly:
            String(localized: "Keyboard-first floating scratchpad, instant retrieval, and optional on-device Refine.")
        }
    }
}

enum OnboardingStep: Int, Codable, CaseIterable, Sendable {
    case welcome = 0
    case shortcut = 1
    case capturePractice = 2
    case refinePractice = 3
    case completion = 4
    case finished = 5
    case voiceSetup = 6
    case dictatePractice = 7
}

enum OnboardingCaptureSubstep: String, Codable, Sendable {
    case waitingForShortcut
    case liveCapture
    case waitingToResume
    case liveResume
}

enum OnboardingRefineUnavailablePresentation: Equatable, Sendable {
    case appleIntelligenceDisabled
    case modelPreparing
    case requiresNewerMacOS
    case deviceNotEligible
    case unsupported

    init(_ reason: RefinementUnavailableReason) {
        switch reason {
        case .appleIntelligenceNotEnabled: self = .appleIntelligenceDisabled
        case .modelNotReady: self = .modelPreparing
        case .unsupportedEnvironment: self = .requiresNewerMacOS
        case .deviceNotEligible: self = .deviceNotEligible
        case .unknown: self = .unsupported
        }
    }

    /// Copy for presentations that offer no action beyond continuing without Refine.
    var unsupportedCopy: (headline: String, detail: String)? {
        switch self {
        case .requiresNewerMacOS:
            (String(localized: "Refine needs macOS 26 or later."), String(localized: "Capture and Keep still work."))
        case .deviceNotEligible:
            (String(localized: "Refine isn't available on this Mac."), String(localized: "It needs a Mac that supports Apple Intelligence. Capture and Keep still work."))
        case .unsupported:
            (String(localized: "Refine isn't available right now."), String(localized: "Capture and Keep still work."))
        case .appleIntelligenceDisabled, .modelPreparing:
            nil
        }
    }
}

struct OnboardingEnvironment: Equatable, Sendable {
    var isVoiceSupported: Bool
    var isVoiceModelInstalled: Bool
    var microphoneStatus: AVAuthorizationStatus
    var isAccessibilityTrusted: Bool
    var isRefineAvailable: Bool

    var isMicrophoneAuthorized: Bool {
        get { microphoneStatus == .authorized }
        set { microphoneStatus = newValue ? .authorized : .notDetermined }
    }

    var isMicrophoneDenied: Bool {
        microphoneStatus == .denied || microphoneStatus == .restricted
    }

    init(
        isVoiceSupported: Bool,
        isVoiceModelInstalled: Bool,
        microphoneStatus: AVAuthorizationStatus = .notDetermined,
        isAccessibilityTrusted: Bool,
        isRefineAvailable: Bool
    ) {
        self.isVoiceSupported = isVoiceSupported
        self.isVoiceModelInstalled = isVoiceModelInstalled
        self.microphoneStatus = microphoneStatus
        self.isAccessibilityTrusted = isAccessibilityTrusted
        self.isRefineAvailable = isRefineAvailable
    }

    init(
        isVoiceSupported: Bool,
        isVoiceModelInstalled: Bool,
        isMicrophoneAuthorized: Bool,
        isAccessibilityTrusted: Bool,
        isRefineAvailable: Bool
    ) {
        self.init(
            isVoiceSupported: isVoiceSupported,
            isVoiceModelInstalled: isVoiceModelInstalled,
            microphoneStatus: isMicrophoneAuthorized ? .authorized : .notDetermined,
            isAccessibilityTrusted: isAccessibilityTrusted,
            isRefineAvailable: isRefineAvailable
        )
    }

    static let `default` = OnboardingEnvironment(
        isVoiceSupported: VoiceCapture.isSupported,
        isVoiceModelInstalled: false,
        microphoneStatus: .notDetermined,
        isAccessibilityTrusted: false,
        isRefineAvailable: false
    )
}

struct OnboardingScratchpadGuidance: Equatable, Sendable {
    static let inactive = OnboardingScratchpadGuidance(isActive: false)

    var isActive: Bool
    var showEmptyHint = true
    var showRefineHint = false
    var showEscapeHint = false
    var showKeepHint = false
    var isResumeBeat = false
    var canShowRefineHint = true
    var isVoiceSupported = false
    var isVoiceEnabled = false
    var unavailablePresentation: OnboardingRefineUnavailablePresentation?

    init(isActive: Bool) {
        self.isActive = isActive
    }
}

struct OnboardingMeaningfulInput {
    static let minimumVisibleCharacters = 3

    static func isMeaningful(_ text: String) -> Bool {
        text.trimmingCharacters(in: .whitespacesAndNewlines).count >= minimumVisibleCharacters
    }
}
