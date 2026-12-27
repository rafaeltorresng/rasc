import RascCore
import Foundation

struct OnboardingStore {
    static let completedKey = "onboardingCompleted"
    static let stepKey = "onboardingStep"
    static let captureSubstepKey = "onboardingCaptureSubstep"
    static let migrationAppliedKey = "onboardingMigrationApplied"
    static let meaningfulTextEnteredKey = "onboardingMeaningfulTextEntered"
    static let refineAttemptedKey = "onboardingRefineAttempted"
    static let refineSkippedKey = "onboardingRefineSkipped"
    static let focusKey = "onboardingFocus"
    static let resumeCompletedKey = "onboardingResumeCompleted"
    static let practiceKeptKey = "onboardingPracticeKept"
    static let voiceOptedInKey = "onboardingVoiceOptedIn"

    private let userDefaults: UserDefaults

    init(userDefaults: UserDefaults = .standard) {
        self.userDefaults = userDefaults
    }

    var isCompleted: Bool {
        get { userDefaults.bool(forKey: Self.completedKey) }
        nonmutating set { userDefaults.set(newValue, forKey: Self.completedKey) }
    }

    var migrationApplied: Bool {
        get { userDefaults.bool(forKey: Self.migrationAppliedKey) }
        nonmutating set { userDefaults.set(newValue, forKey: Self.migrationAppliedKey) }
    }

    var step: OnboardingStep {
        get {
            let raw = userDefaults.integer(forKey: Self.stepKey)
            return OnboardingStep(rawValue: raw) ?? .welcome
        }
        nonmutating set {
            userDefaults.set(newValue.rawValue, forKey: Self.stepKey)
        }
    }

    var captureSubstep: OnboardingCaptureSubstep {
        get {
            guard let raw = userDefaults.string(forKey: Self.captureSubstepKey),
                  let value = OnboardingCaptureSubstep(rawValue: raw)
            else {
                return .waitingForShortcut
            }
            return value
        }
        nonmutating set {
            userDefaults.set(newValue.rawValue, forKey: Self.captureSubstepKey)
        }
    }

    var meaningfulTextEntered: Bool {
        get { userDefaults.bool(forKey: Self.meaningfulTextEnteredKey) }
        nonmutating set { userDefaults.set(newValue, forKey: Self.meaningfulTextEnteredKey) }
    }

    var refineAttempted: Bool {
        get { userDefaults.bool(forKey: Self.refineAttemptedKey) }
        nonmutating set { userDefaults.set(newValue, forKey: Self.refineAttemptedKey) }
    }

    var refineSkipped: Bool {
        get { userDefaults.bool(forKey: Self.refineSkippedKey) }
        nonmutating set { userDefaults.set(newValue, forKey: Self.refineSkippedKey) }
    }

    var resumeCompleted: Bool {
        get { userDefaults.bool(forKey: Self.resumeCompletedKey) }
        nonmutating set { userDefaults.set(newValue, forKey: Self.resumeCompletedKey) }
    }

    var practiceKept: Bool {
        get { userDefaults.bool(forKey: Self.practiceKeptKey) }
        nonmutating set { userDefaults.set(newValue, forKey: Self.practiceKeptKey) }
    }

    var voiceOptedIn: Bool {
        get { userDefaults.bool(forKey: Self.voiceOptedInKey) }
        nonmutating set { userDefaults.set(newValue, forKey: Self.voiceOptedInKey) }
    }

    var focus: OnboardingFocus? {
        get {
            userDefaults.string(forKey: Self.focusKey).flatMap(OnboardingFocus.init(rawValue:))
        }
        nonmutating set {
            if let newValue {
                userDefaults.set(newValue.rawValue, forKey: Self.focusKey)
            } else {
                userDefaults.removeObject(forKey: Self.focusKey)
            }
        }
    }

    func markCompleted() {
        isCompleted = true
        step = .finished
        clearTransientState()
    }

    func markCompletedForExistingUser() {
        migrationApplied = true
        markCompleted()
    }

    func markMigrationApplied() {
        migrationApplied = true
    }

    func resetOnboardingStateOnly() {
        isCompleted = false
        step = .welcome
        captureSubstep = .waitingForShortcut
        migrationApplied = false
        focus = nil
        voiceOptedIn = false
        clearTransientState()
    }

    func clearTransientState() {
        meaningfulTextEntered = false
        refineAttempted = false
        refineSkipped = false
        resumeCompleted = false
        practiceKept = false
        captureSubstep = .waitingForShortcut
    }

    func persistProgress(
        step: OnboardingStep,
        captureSubstep: OnboardingCaptureSubstep? = nil
    ) {
        self.step = step
        if let captureSubstep {
            self.captureSubstep = captureSubstep
        }
    }
}
