import Foundation
import Observation
import RascCore

/// Debug-only gate for the Meeting UI shell (W4).
/// Debug and Release share the defaults domain `com.rafaeltorres.rasc`; Release always ignores this key.
enum MeetingUIFeatureFlag {
    static let defaultsKey = "debug.meetingNotesEnabled"

    static func isEnabled(in defaults: UserDefaults = .standard) -> Bool {
        #if DEBUG
        return defaults.bool(forKey: defaultsKey)
        #else
        return false
        #endif
    }
}

/// Persists only the boolean indicating the user accepted the first-start disclosure.
/// Never stores note, transcript, or audio content.
enum MeetingConsentStore {
    static let defaultsKey = "meetingNotes.consentAccepted"

    static func hasAccepted(in defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: defaultsKey)
    }

    static func markAccepted(in defaults: UserDefaults = .standard) {
        defaults.set(true, forKey: defaultsKey)
    }

    #if DEBUG
    static func reset(in defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: defaultsKey)
    }
    #endif
}

/// Exact product copy for meeting transcripts.
/// Invariant: no "AI", no "notetaker", no "bot" except "No bot joins the call." in first-run onboarding.
enum MeetingCopy {
    static let featureName = "Meeting"
    static let startCommand = "Transcribe Meeting"
    static let stopCommand = "Stop Transcribing"
    static let transcriptTitle = "Transcript"
    static let speakerYou = "You"
    static let speakerOthers = "Others"

    static let firstRunBody =
        "Rasc transcribes your microphone and this Mac's audio on this Mac. Audio is never saved or sent. Let people in the call know you're transcribing."
    static let firstRunNoBotNote = "No bot joins the call."
    static let firstRunContinue = "Start"
    static let firstRunCancel = "Cancel"

    static let permissionMicrophone = "Microphone"
    static let permissionSystemAudio = "System Audio"
    static let permissionAllowed = "Allowed"
    static let permissionDenied = "Not allowed"
    static let permissionNeedsPrompt = "macOS asks when you start"
    static let openSettingsButton = "Open Settings"

    static let systemAudioDeniedBanner = "macOS isn't letting Rasc hear the others."
    static let systemAudioDeniedDetail = "Turn Rasc on under System Audio Recording. This clears by itself."
    static let transcriptEmptyState = "Words appear here as people speak."
    static let callStartedTitle = "Transcribe this call?"
    static let callStartedAccept = "Transcribe"
    static let callStartedDecline = "Not Now"
    static let callEndedTitle = "Did the call end?"
    static let callEndedDetail = "Rasc is still transcribing"
    static let callEndedAccept = "Stop"
    static let callEndedDecline = "Keep Going"
    static let callOfferSetting = "Offer to transcribe calls"
    static let callOfferSettingDetail =
        "Rasc asks when a call app or browser is using your microphone. It hears nothing until you say yes."

    static func callStartedDetail(app: String) -> String { "\(app) is using the mic" }

    static let nothingHeard = "Nothing was said, so nothing was saved."
    static let nothingSaved = "This meeting has no transcript."
    static let returnToLive = "Meeting in progress"
    static let titlePlaceholder = "Name this meeting"
    static let transcriptExport = "Export…"
    static let olderNotes = "Notes"
    static let transcriptCopy = "Copy"
    static let transcriptCopied = "Copied"
    static let transcriptJumpToLatest = "Latest"
    static let preparingStatus = "Starting…"
    static let finishingStatus = "Saving…"
    static let stopButtonTitle = "Stop"

    static let microphoneLostWarning = "Your microphone stopped. Check your audio input."
    static let systemAudioLostWarning = "This Mac's audio stopped. Others aren't being recorded."

    static let notSavingWarning = "Rasc can't save this transcript. Check your free disk space."
    static let notTranscribingWarning = "Rasc hears the call but can't transcribe it right now."

    static let microphoneSilentWarning = "Nothing is coming from your microphone. Check that it isn't muted."
    static let transcriptNotSaved = "Rasc couldn't save all of this transcript. Check your free disk space."

    /// The one warning worth showing. A lost source outranks a permission hint.
    static func activeWarning(
        capture: MeetingCaptureWarning?,
        isSystemAudioDenied: Bool
    ) -> String? {
        switch capture {
        case .microphoneLost: microphoneLostWarning
        case .systemAudioLost: systemAudioLostWarning
        case .notSaving: notSavingWarning
        case .notTranscribing: notTranscribingWarning
        case .microphoneSilent: microphoneSilentWarning
        case nil where isSystemAudioDenied: systemAudioDeniedBanner
        case nil: nil
        }
    }

    static func remainingWarning(minutes: Int) -> String {
        let clamped = max(1, minutes)
        return "\(clamped) min left"
    }

    static func transcriptLineCount(_ count: Int) -> String {
        count == 1 ? "1 line" : "\(count) lines"
    }

    static let allStaticStrings: [String] = [
        featureName,
        startCommand,
        stopCommand,
        transcriptTitle,
        speakerYou,
        speakerOthers,
        firstRunBody,
        firstRunNoBotNote,
        firstRunContinue,
        firstRunCancel,
        permissionMicrophone,
        permissionSystemAudio,
        permissionAllowed,
        permissionDenied,
        permissionNeedsPrompt,
        openSettingsButton,
        systemAudioDeniedBanner,
        systemAudioDeniedDetail,
        transcriptEmptyState,
        nothingHeard,
        callStartedTitle, callStartedAccept, callStartedDecline,
        callEndedTitle, callEndedDetail, callEndedAccept, callEndedDecline,
        callOfferSetting, callOfferSettingDetail,
        nothingSaved,
        returnToLive,
        titlePlaceholder,
        transcriptExport,
        olderNotes,
        microphoneLostWarning,
        systemAudioLostWarning,
        notSavingWarning,
        notTranscribingWarning,
        microphoneSilentWarning,
        transcriptNotSaved,
        transcriptCopy,
        transcriptCopied,
        transcriptJumpToLatest,
        preparingStatus,
        finishingStatus,
        stopButtonTitle,
    ]
}

/// Speaker track label stub matching W3's `('you', 'others')` schema.
enum MeetingUISpeaker: String, CaseIterable, Equatable, Sendable {
    case you
    case others

    var label: String {
        switch self {
        case .you:
            MeetingCopy.speakerYou
        case .others:
            MeetingCopy.speakerOthers
        }
    }
}

/// Authorization state displayed in the guided first-run checklist.
enum MeetingPermissionState: Equatable, Sendable {
    case granted
    case denied
    case needsPrompt

    var statusLabel: String {
        switch self {
        case .granted:
            MeetingCopy.permissionAllowed
        case .denied:
            MeetingCopy.permissionDenied
        case .needsPrompt:
            MeetingCopy.permissionNeedsPrompt
        }
    }

    var systemImageName: String {
        switch self {
        case .granted:
            "checkmark.circle"
        case .denied:
            "exclamationmark.circle"
        case .needsPrompt:
            "circle.dashed"
        }
    }

    var needsSettingsLink: Bool {
        self == .denied
    }
}

/// Live permission status for Microphone and System Audio capture.
struct MeetingPermissionStatus: Equatable, Sendable {
    static let unknown = Self(microphone: .needsPrompt, systemAudio: .needsPrompt)
    static let allGranted = Self(microphone: .granted, systemAudio: .granted)

    var microphone: MeetingPermissionState
    var systemAudio: MeetingPermissionState

    var isAllGranted: Bool {
        microphone == .granted && systemAudio == .granted
    }

    var isSystemAudioDenied: Bool {
        systemAudio == .denied
    }
}

/// Single display row for the live Transcript drawer and post-call Transcript section.
struct MeetingUITranscriptLine: Identifiable, Equatable, Sendable {
    let id: UUID
    let speaker: MeetingUISpeaker
    let startMilliseconds: Int
    let endMilliseconds: Int
    let text: String

    init(
        id: UUID = UUID(),
        speaker: MeetingUISpeaker,
        startMilliseconds: Int,
        endMilliseconds: Int,
        text: String
    ) {
        self.id = id
        self.speaker = speaker
        self.startMilliseconds = max(0, startMilliseconds)
        self.endMilliseconds = max(self.startMilliseconds, endMilliseconds)
        self.text = text
    }
}

/// What stopping a meeting left behind.
struct MeetingPostCallInfo: Equatable, Sendable {
    let noteID: UUID?
    let durationSeconds: Int
    let transcriptLines: [MeetingUITranscriptLine]
}

/// Normalized, quantized audio levels for the two neutral bars (`You` and `Others`).
struct MeetingAudioLevels: Equatable, Sendable {
    static let silent = Self(you: 0, others: 0)

    let you: Double
    let others: Double
    var loudest: Double { max(you, others) }

    init(you: Double, others: Double) {
        self.you = NotchSurfaceDisplayState.quantizeLevel(you)
        self.others = NotchSurfaceDisplayState.quantizeLevel(others)
    }
}

/// UI-facing Meeting state machine mirroring the W1–W3 session lifecycle.
enum MeetingUIState: Equatable, Sendable {
    case idle
    case firstRunConsent
    case preparing
    case recording
    case finishing
    case saved
    case failed(String)

    var isActive: Bool {
        switch self {
        case .preparing, .recording, .finishing:
            true
        case .idle, .firstRunConsent, .saved, .failed:
            false
        }
    }

    var showsNotchSurface: Bool {
        switch self {
        case .preparing, .recording, .finishing:
            true
        case .idle, .firstRunConsent, .saved, .failed:
            false
        }
    }
}

/// Shared constants for Meeting UI thresholds and system links.
enum MeetingUIConstants {
    static let maxDurationSeconds = 4 * 60 * 60
    static let remainingWarningThresholdMinutes = 5
    static let microphoneSettingsURL = URL(
        string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone"
    )
    static let systemAudioSettingsURL = URL(
        string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"
    )
}

/// Formatting helpers shared across the Scratchpad header, Transcript section, quotes, and Home metadata.
enum MeetingHeaderFormatting {
    /// Formats elapsed seconds as `m:ss` (or `h:mm:ss` at 1 hour+), suitable for tabular display.
    static func elapsed(_ seconds: Int) -> String {
        NotchSurfaceDisplayState.formattedElapsed(seconds)
    }

    /// "42 min", or "18 s" for something shorter than a minute.
    static func duration(_ seconds: Int) -> String {
        let clamped = max(0, seconds)
        return clamped < 60 ? "\(clamped) s" : "\((clamped + 30) / 60) min"
    }

    /// Formats a segment timestamp in milliseconds for Transcript rows (`12:04`).
    static func transcriptTimestamp(milliseconds: Int) -> String {
        let seconds = max(0, milliseconds) / 1000
        return elapsed(seconds)
    }
}

/// A capture source that could not be restarted after a device change.
enum MeetingCaptureWarning: Equatable, Sendable {
    case microphoneLost
    case systemAudioLost
    /// Lines are on screen but the database refuses them.
    case notSaving
    /// Speech is heard but can't be read into words.
    case notTranscribing
    /// The microphone delivers no signal at all while the others are heard.
    case microphoneSilent
}

/// What the meeting window needs from a session. The gallery and UI tests use the in-memory stub below.
@MainActor
protocol MeetingSessionControlling: AnyObject {
    var state: MeetingUIState { get }
    var elapsedSeconds: Int { get }
    var levels: MeetingAudioLevels { get }
    var transcriptLines: [MeetingUITranscriptLine] { get }
    var liveLines: [MeetingUITranscriptLine] { get }
    var permissionStatus: MeetingPermissionStatus { get }
    var isSystemAudioDenied: Bool { get }
    var remainingWarningMinutes: Int? { get }
    var activeNoteID: UUID? { get }
    var captureWarning: MeetingCaptureWarning? { get }
    /// The microphone and this Mac's audio are closed until `resume()`. The meeting is still `.recording`.
    var isPaused: Bool { get }
    /// What the person typed about this meeting. Theirs alone, saved as they type.
    var ownNotes: String { get }
    var speakers: MeetingSpeakers { get }

    func requestStart()
    func pause()
    func resume()
    func setOwnNotes(_ text: String)
    /// Names one voice for this meeting. An empty name gives back the default one.
    func nameSpeaker(_ speaker: Int, as name: String)
    /// Ends the meeting and discards it with everything in it.
    func discard()
    func confirmFirstRunConsent()
    func cancelFirstRunConsent()
    func dismissFailure()
    func refreshPermissions()
    func stop()
}

extension MeetingSessionControlling {
    var captureWarning: MeetingCaptureWarning? { nil }
}

/// Documentation stub for the optional global shortcut in Settings → Voice.
/// Kept unset by default with no Release Settings UI until Meeting ships.
enum MeetingGlobalShortcutStub {
    static let settingsSection = "Settings → Voice"
    static let defaultsKey = "meetingNotes.globalShortcut"
    static let defaultShortcutDisplay: String? = nil
}

/// In-memory stub for W4 previews, unit tests, and Debug UI validation.
/// Never opens the microphone, system audio tap, or disk storage.
@MainActor
@Observable
final class StubMeetingSessionController: MeetingSessionControlling {
    private(set) var state: MeetingUIState
    private(set) var elapsedSeconds: Int
    private(set) var levels: MeetingAudioLevels
    private(set) var transcriptLines: [MeetingUITranscriptLine]
    let liveLines: [MeetingUITranscriptLine]
    private(set) var permissionStatus: MeetingPermissionStatus
    private(set) var isSystemAudioDenied: Bool
    private(set) var remainingWarningMinutes: Int?
    private(set) var activeNoteID: UUID?
    private(set) var isPaused: Bool
    private(set) var ownNotes: String
    private(set) var speakers: MeetingSpeakers

    @ObservationIgnored
    private let consentDefaults: UserDefaults
    @ObservationIgnored
    private let entersPreparingBeforeRecording: Bool
    @ObservationIgnored
    var onStateChanged: (@MainActor (MeetingUIState) -> Void)?

    init(
        defaults: UserDefaults = .standard,
        state: MeetingUIState = .idle,
        elapsedSeconds: Int = 0,
        levels: MeetingAudioLevels = .silent,
        transcriptLines: [MeetingUITranscriptLine] = [],
        liveLines: [MeetingUITranscriptLine] = [],
        permissionStatus: MeetingPermissionStatus = .unknown,
        isSystemAudioDenied: Bool = false,
        remainingWarningMinutes: Int? = nil,
        activeNoteID: UUID? = nil,
        isPaused: Bool = false,
        ownNotes: String = "",
        speakers: MeetingSpeakers = .init(),
        entersPreparingBeforeRecording: Bool = false
    ) {
        self.consentDefaults = defaults
        self.state = state
        self.elapsedSeconds = max(0, elapsedSeconds)
        self.levels = levels
        self.transcriptLines = transcriptLines
        self.liveLines = liveLines
        self.permissionStatus = permissionStatus
        self.isSystemAudioDenied = isSystemAudioDenied || permissionStatus.isSystemAudioDenied
        self.remainingWarningMinutes = remainingWarningMinutes
        self.activeNoteID = activeNoteID
        self.isPaused = isPaused
        self.ownNotes = ownNotes
        self.speakers = speakers
        self.entersPreparingBeforeRecording = entersPreparingBeforeRecording
    }

    func requestStart() {
        guard state == .idle || state == .saved || isFailed else { return }
        if !MeetingConsentStore.hasAccepted(in: consentDefaults) {
            setState(.firstRunConsent)
            return
        }
        beginStubSession()
    }

    func dismissFailure() {
        if isFailed { setState(.idle) }
    }

    func confirmFirstRunConsent() {
        guard state == .firstRunConsent else { return }
        MeetingConsentStore.markAccepted(in: consentDefaults)
        beginStubSession()
    }

    func cancelFirstRunConsent() {
        guard state == .firstRunConsent else { return }
        setState(.idle)
    }

    func refreshPermissions() {
        isSystemAudioDenied = permissionStatus.isSystemAudioDenied
    }

    func stop() {
        guard state.isActive else { return }
        setState(.finishing)
        setState(.saved)
        levels = .silent
    }

    func pause() {
        guard state == .recording else { return }
        isPaused = true
        levels = .silent
    }

    func resume() { isPaused = false }

    func setOwnNotes(_ text: String) { ownNotes = text }

    func nameSpeaker(_ speaker: Int, as name: String) {
        speakers.names[speaker] = MeetingSpeakers.normalizedName(name)
    }

    func discard() {
        guard state.isActive else { return }
        reset()
    }

    // MARK: - Deterministic Stub Controls (Tests & Previews)

    func finishPreparing() {
        guard state == .preparing else { return }
        setState(.recording)
    }

    func setElapsedSeconds(_ seconds: Int) {
        elapsedSeconds = max(0, seconds)
        if seconds >= MeetingUIConstants.maxDurationSeconds - MeetingUIConstants.remainingWarningThresholdMinutes * 60 {
            let remaining = max(1, (MeetingUIConstants.maxDurationSeconds - seconds + 59) / 60)
            remainingWarningMinutes = min(MeetingUIConstants.remainingWarningThresholdMinutes, remaining)
        }
    }

    func setLevels(_ newLevels: MeetingAudioLevels) {
        levels = newLevels
    }

    func appendLine(_ line: MeetingUITranscriptLine) {
        transcriptLines.append(line)
    }

    func setPermissionStatus(_ status: MeetingPermissionStatus) {
        permissionStatus = status
        isSystemAudioDenied = status.isSystemAudioDenied
    }

    func setSystemAudioDenied(_ denied: Bool) {
        isSystemAudioDenied = denied
        if denied {
            permissionStatus.systemAudio = .denied
        }
    }

    func setRemainingWarningMinutes(_ minutes: Int?) {
        remainingWarningMinutes = minutes
    }

    func fail(with message: String) {
        levels = .silent
        setState(.failed(message))
    }

    func reset() {
        elapsedSeconds = 0
        isPaused = false
        ownNotes = ""
        speakers = .init()
        levels = .silent
        transcriptLines = []
        isSystemAudioDenied = permissionStatus.isSystemAudioDenied
        remainingWarningMinutes = nil
        activeNoteID = nil
        setState(.idle)
    }

    private var isFailed: Bool {
        if case .failed = state { return true }
        return false
    }

    private func beginStubSession() {
        activeNoteID = UUID()
        elapsedSeconds = 0
        isPaused = false
        ownNotes = ""
        speakers = .init()
        isSystemAudioDenied = permissionStatus.isSystemAudioDenied
        remainingWarningMinutes = nil
        transcriptLines = []
        levels = .silent
        setState(entersPreparingBeforeRecording ? .preparing : .recording)
    }

    private func setState(_ next: MeetingUIState) {
        guard state != next else { return }
        state = next
        onStateChanged?(next)
    }
}
