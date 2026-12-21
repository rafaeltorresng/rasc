import Foundation
import Observation

/// Debug-only gate for the Meeting Notes UI shell (W4).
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

/// Exact product copy for Meeting Notes (see `docs/meetings/HANDOFF.md` §3).
/// Invariant: no "AI", no "notetaker", no "bot" except "No bot joins the call." in first-run onboarding.
enum MeetingCopy {
    static let featureName = "Meeting Notes"
    static let startCommand = "Start Meeting Notes"
    static let stopCommand = "Stop Meeting Notes"
    static let transcriptTitle = "Transcript"
    static let shapeMeetingAction = "Shape Meeting"
    static let openNoteButtonTitle = "Open note"
    static let speakerYou = "You"
    static let speakerOthers = "Others"

    static let firstRunBody =
        "Rasc transcribes your microphone and this Mac's audio on this Mac. Audio is never saved or sent. Let people in the call know you're taking notes."
    static let firstRunNoBotNote = "No bot joins the call."
    static let firstRunContinue = "Start"
    static let firstRunCancel = "Cancel"

    static let permissionMicrophone = "Microphone"
    static let permissionSystemAudio = "System Audio"
    static let permissionAllowed = "Allowed"
    static let permissionDenied = "Not allowed"
    static let permissionNeedsPrompt = "macOS asks when you start"
    static let openSettingsButton = "Open Settings"

    static let systemAudioDeniedBanner = "System audio isn't allowed · Open Settings"
    static let silentOthersWarning = "Others aren't being recorded · Open Settings"
    static let transcriptEmptyState = "Words appear here as people speak."
    static let shapeNeedsNewerSystem = "Shape Meeting needs macOS 26"
    static let transcriptNoLiveLineYet = "Listening for speech…"
    static let transcriptInsertQuoteHint = "Click to quote"
    static let transcriptCopy = "Copy"
    static let transcriptCopied = "Copied"
    static let transcriptJumpToLatest = "Latest"
    static let preparingStatus = "Starting…"
    static let finishingStatus = "Saving…"
    static let stopButtonTitle = "Stop"

    static let microphoneLostWarning = "Your microphone stopped. Check your audio input."
    static let systemAudioLostWarning = "This Mac's audio stopped. Others aren't being recorded."

    /// The one warning worth showing. A lost source outranks a permission hint.
    static func activeWarning(
        capture: MeetingCaptureWarning?,
        isSystemAudioDenied: Bool,
        isOthersSilent: Bool
    ) -> String? {
        switch capture {
        case .microphoneLost: microphoneLostWarning
        case .systemAudioLost: systemAudioLostWarning
        case nil where isSystemAudioDenied: systemAudioDeniedBanner
        case nil: isOthersSilent ? silentOthersWarning : nil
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
        shapeMeetingAction,
        openNoteButtonTitle,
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
        silentOthersWarning,
        transcriptEmptyState,
        shapeNeedsNewerSystem,
        microphoneLostWarning,
        systemAudioLostWarning,
        transcriptNoLiveLineYet,
        transcriptInsertQuoteHint,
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

/// Post-call Thought attachment metadata displayed quietly in the Scratchpad when viewing a meeting note.
struct MeetingPostCallInfo: Equatable, Sendable {
    let noteID: UUID?
    let durationSeconds: Int
    let transcriptLines: [MeetingUITranscriptLine]

    var metadataLabel: String {
        MeetingHeaderFormatting.metadata(durationSeconds: durationSeconds)
    }

    var hasTranscript: Bool {
        !transcriptLines.isEmpty
    }
}

/// OS gating helper for **Shape Meeting** (macOS 26+ Apple Foundation Models).
enum MeetingShapeAvailability {
    static func isSupported(majorOSVersion: Int) -> Bool {
        majorOSVersion >= 26
    }

    static var isSupportedOnCurrentOS: Bool {
        if #available(macOS 26.0, *) {
            return true
        }
        return false
    }
}

/// Normalized, quantized audio levels for the two neutral bars (`You` and `Others`).
struct MeetingAudioLevels: Equatable, Sendable {
    static let silent = Self(you: 0, others: 0)

    let you: Double
    let others: Double

    init(you: Double, others: Double) {
        self.you = NotchSurfaceDisplayState.quantizeLevel(you)
        self.others = NotchSurfaceDisplayState.quantizeLevel(others)
    }
}

/// UI-facing Meeting Notes state machine mirroring the W1–W3 session lifecycle.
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

/// Shared constants for Meeting Notes UI thresholds and system links.
enum MeetingUIConstants {
    static let maxDurationSeconds = 4 * 60 * 60
    static let silentOthersWarningSeconds = 60
    static let remainingWarningThresholdMinutes = 5
    static let microphoneSettingsURL = URL(
        string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone"
    )
    static let screenRecordingSettingsURL = URL(
        string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"
    )
}

/// Formatting helpers shared across the Scratchpad header, Transcript section, quotes, and Home metadata.
enum MeetingHeaderFormatting {
    /// Formats elapsed seconds as `m:ss` (or `h:mm:ss` at 1 hour+), suitable for tabular display.
    static func elapsed(_ seconds: Int) -> String {
        NotchSurfaceDisplayState.formattedElapsed(seconds)
    }

    /// Formats post-call Thought metadata for Home and Scratchpad (e.g., `Meeting · 42 min`).
    static func metadata(durationSeconds: Int) -> String {
        let clamped = max(0, durationSeconds)
        let minutes = clamped == 0 ? 0 : max(1, (clamped + 30) / 60)
        return "Meeting · \(minutes) min"
    }

    /// Formats a segment timestamp in milliseconds for Transcript rows (`12:04`).
    static func transcriptTimestamp(milliseconds: Int) -> String {
        let seconds = max(0, milliseconds) / 1000
        return elapsed(seconds)
    }

    /// Formats one line for post-call Transcript display and Copy (`You 12:04 — …`).
    static func transcriptRow(_ line: MeetingUITranscriptLine) -> String {
        let stamp = transcriptTimestamp(milliseconds: line.startMilliseconds)
        return "\(line.speaker.label) \(stamp) — \(line.text)"
    }

    /// Formats a transcript line as a blockquote inserted into the user's notes (`> Others 12:04 — …`).
    static func formattedQuote(_ line: MeetingUITranscriptLine) -> String {
        "> \(transcriptRow(line))"
    }

    /// Joins transcript lines into plain copyable text.
    static func plainTranscript(lines: [MeetingUITranscriptLine]) -> String {
        lines.map(transcriptRow).joined(separator: "\n")
    }
}

/// A capture source that could not be restarted after a device change.
enum MeetingCaptureWarning: Equatable, Sendable {
    case microphoneLost
    case systemAudioLost
}

/// Contract that W1–W3's live `MeetingSession` will conform to when swapped into `AppDelegate`.
///
/// Swap point:
/// - Replace `StubMeetingSessionController` instantiation in `AppDelegate` with the live W1–W3 session.
/// - Populate `ScratchpadSession.activeMeetingPostCallInfo` from W3 when opening a saved meeting Thought.
/// - Wire `ScratchpadSession.onShapeMeeting` to W5's `MeetingShapeService` (macOS 26+).
/// - Remove the `#if DEBUG` gate once manual validation passes.
@MainActor
protocol MeetingSessionControlling: AnyObject {
    var state: MeetingUIState { get }
    var elapsedSeconds: Int { get }
    var levels: MeetingAudioLevels { get }
    var transcriptLines: [MeetingUITranscriptLine] { get }
    var permissionStatus: MeetingPermissionStatus { get }
    var isSystemAudioDenied: Bool { get }
    var showsSilentOthersWarning: Bool { get }
    var remainingWarningMinutes: Int? { get }
    var activeNoteID: UUID? { get }
    var captureWarning: MeetingCaptureWarning? { get }

    func requestStart()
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
/// Kept unset by default with no Release Settings UI until Meeting Notes ships.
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
    private(set) var permissionStatus: MeetingPermissionStatus
    private(set) var isSystemAudioDenied: Bool
    private(set) var showsSilentOthersWarning: Bool
    private(set) var remainingWarningMinutes: Int?
    private(set) var activeNoteID: UUID?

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
        permissionStatus: MeetingPermissionStatus = .unknown,
        isSystemAudioDenied: Bool = false,
        showsSilentOthersWarning: Bool = false,
        remainingWarningMinutes: Int? = nil,
        activeNoteID: UUID? = nil,
        entersPreparingBeforeRecording: Bool = false
    ) {
        self.consentDefaults = defaults
        self.state = state
        self.elapsedSeconds = max(0, elapsedSeconds)
        self.levels = levels
        self.transcriptLines = transcriptLines
        self.permissionStatus = permissionStatus
        self.isSystemAudioDenied = isSystemAudioDenied || permissionStatus.isSystemAudioDenied
        self.showsSilentOthersWarning = showsSilentOthersWarning
        self.remainingWarningMinutes = remainingWarningMinutes
        self.activeNoteID = activeNoteID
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

    func setSilentOthersWarning(_ isVisible: Bool) {
        showsSilentOthersWarning = isVisible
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
        levels = .silent
        transcriptLines = []
        isSystemAudioDenied = permissionStatus.isSystemAudioDenied
        showsSilentOthersWarning = false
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
        isSystemAudioDenied = permissionStatus.isSystemAudioDenied
        showsSilentOthersWarning = false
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
