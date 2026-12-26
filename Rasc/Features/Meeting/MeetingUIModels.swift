import Foundation
import Observation
import RascCore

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
        "Rasc transcribes what your microphone hears and what this Mac plays, right here on this Mac. Audio is never saved or sent. Tell the others you're transcribing."
    static let firstRunNoBotNote = "No bot joins the call."
    static let firstRunContinue = "Start"
    static let firstRunCancel = "Cancel"
    static let firstRunAskNote = "Rasc also asks when a call starts. Turn that off in Settings, under Voice."

    static let permissionMicrophone = "Microphone"
    static let permissionSystemAudio = "System Audio"
    static let permissionAllowed = "Allowed"
    static let permissionDenied = "Not allowed"
    static let permissionNeedsPrompt = "macOS asks when you start"
    static let openSettingsButton = "Open Settings"

    static let systemAudioDeniedBanner = "macOS isn't letting Rasc hear the others."
    static let systemAudioDeniedDetail = "Turn Rasc on under System Audio Recording. This clears by itself."
    static let transcriptEmptyState = "Words appear here as people speak."
    static let transcriptLoading = "Rasc is listening. Words appear once the speech model has loaded."
    static let callStartedTitle = "Transcribe this call?"
    static let callStartedAccept = "Transcribe"
    static let callStartedDecline = "Not Now"
    static let callEndedTitle = "Did the call end?"
    static let callEndedDetail = "Rasc is still transcribing"
    static let callEndedAccept = "Stop"
    static let callEndedDecline = "Keep Going"
    static let nextCallTitle = "Is this a new call?"
    static let nextCallDetail = "Still transcribing"
    static let nextCallAccept = "New Transcript"
    static let nextCallDecline = "Same Call"
    static let callOfferSetting = "Offer to transcribe calls"
    static let callOfferSettingDetail =
        "Rasc asks when a call app or browser is using your microphone. It hears nothing until you say yes."

    static func callStartedDetail(app: String) -> String { "\(app) is using the mic" }

    static let nothingHeard = "Nothing was said, so nothing was saved."
    static let othersNotHeard = "Rasc couldn't hear the others, so nothing was saved."
    static let microphoneNotHeard = "Rasc couldn't hear your microphone, so nothing was saved."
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

    static let paused = "Paused"
    static let pauseButtonTitle = "Pause"
    static let resumeButtonTitle = "Resume"
    static let pauseCommand = "Pause Transcribing"
    static let resumeCommand = "Resume Transcribing"
    static let showTranscriptCommand = "Show Transcript"

    static let marginTitle = "Notes for yourself"
    static let marginPlaceholder = "Write here"
    static let marginTab = "Notes"
    static let showMargin = "Show notes"
    static let hideMargin = "Hide notes"

    static let momentsTitle = "Moments"
    static let showInTranscript = "Show in Transcript"
    static let noWordsAround = "No words around this note."
    static let allMatches = "All Matches"

    static let correctCommand = "Correct in This Transcript…"
    static let removeLineCommand = "Remove Line"
    static let correctAction = "Correct Transcript"
    static let lineRemoved = "Line removed."
    static let addToCustomWords = "Add to Custom Words"
    static let addedToCustomWords = "Added to Custom Words."
    static let changeFailed = "Couldn't change this transcript. Try again."

    static func corrected(_ count: Int) -> String { count == 1 ? "Corrected." : "\(count) corrected." }

    static func matches(_ count: Int) -> String {
        "\(count == 1 ? "1 match" : "\(count) matches"). Click a time to see it in the transcript."
    }

    static let discardCommand = "Discard Meeting"
    static let discardQuestion = "Discard this meeting?"
    static let discardDetail = "The transcript and your notes are removed."
    static let discardConfirm = "Discard"
    static let discardKeep = "Cancel"
    static let discarded = "Meeting discarded."
    static let undo = "Undo"

    static let copyCallNote = "Copy a Note for the Call"
    static let callNote = "I'm transcribing this call on my Mac. No audio is saved or sent."

    static let notSavedTitle = "This transcript isn't saved yet."
    static let retrySave = "Try Again"
    static let retrySaveFailed = "Still can't save. Free up disk space, or copy the transcript now."

    static let openMicrophoneSettings = "Open System Settings"

    static let modelTitle = "Meetings need the speech model"
    static let modelBody = "It reads speech on this Mac, so audio is never sent anywhere. You download it once."
    static let modelDownload = "Download"
    static let modelCancel = "Cancel"
    static let modelReady = "The speech model is ready."
    static let modelFailed = "The download didn't finish. Check your connection and try again."

    static let endedBySleep = "Stopped when this Mac went to sleep"
    static let endedByLimit = "Stopped at the 4 hour limit"
    static let endedByCall = "Stopped after the call ended"
    static let discardUnsavedDetail = "What isn't saved is lost."
    static let noWords = "There are no words in this transcript."
    static let speechNotRead = "Some speech couldn't be read, so words may be missing."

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
        firstRunAskNote,
        microphoneSilentWarning,
        paused, pauseButtonTitle, resumeButtonTitle, pauseCommand, resumeCommand, showTranscriptCommand,
        marginTitle, marginPlaceholder, marginTab, showMargin, hideMargin,
        momentsTitle, showInTranscript, noWordsAround, allMatches,
        correctCommand, removeLineCommand, correctAction, lineRemoved, addToCustomWords, addedToCustomWords, changeFailed,
        discardCommand, discardQuestion, discardDetail, discardConfirm, discardKeep, discarded, undo,
        copyCallNote, callNote,
        notSavedTitle, retrySave, retrySaveFailed, openMicrophoneSettings,
        modelTitle, modelBody, modelDownload, modelCancel, modelReady, modelFailed,
        endedBySleep, endedByLimit, endedByCall, speechNotRead, noWords, discardUnsavedDetail,
        permissionMicrophone,
        permissionSystemAudio,
        permissionAllowed,
        permissionDenied,
        permissionNeedsPrompt,
        openSettingsButton,
        systemAudioDeniedBanner,
        systemAudioDeniedDetail,
        transcriptEmptyState,
        transcriptLoading,
        nothingHeard, othersNotHeard, microphoneNotHeard,
        callStartedTitle, callStartedAccept, callStartedDecline,
        callEndedTitle, callEndedDetail, callEndedAccept, callEndedDecline,
        nextCallTitle, nextCallDetail, nextCallAccept, nextCallDecline,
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

/// The name a meeting has until someone gives it one. Shown, never written to the note.
enum MeetingTitle {
    static func derived(
        callApp: String?, startedAt: Date, fromFile: Bool = false,
        locale: Locale = .autoupdatingCurrent, timeZone: TimeZone = .autoupdatingCurrent
    ) -> String {
        var style = Date.FormatStyle(date: .omitted, time: .shortened, locale: locale)
        style.timeZone = timeZone
        let app = callApp?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let name = app.isEmpty ? (fromFile ? MeetingCopy.transcriptTitle : MeetingCopy.featureName) : app
        return "\(name), \(startedAt.formatted(style))"
    }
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
    /// The microphone is open and has heard nothing for a long while.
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
    /// The same, with when each line was first written.
    var writtenNotes: MeetingNotes { get }
    var speakers: MeetingSpeakers { get }
    /// Lines on screen that the database has refused.
    var hasUnsavedLines: Bool { get }
    var endReason: MeetingEndReason? { get }
    /// What Rasc could not hear when the meeting ended.
    var unheardSource: MeetingUISpeaker? { get }
    /// Listening already, while the speech model loads.
    var isLoadingModel: Bool { get }
    /// Some speech of the last meeting could not be read, so no words does not mean nobody spoke.
    var endedWithFailedTranscription: Bool { get }
    /// Set a moment after `discard()`, once the meeting is gone and can be brought back.
    var lastDiscardReceipt: NoteDiscardReceipt? { get }

    func flushOwnNotes() async
    func requestStart()
    /// Starts, remembering which app the call is in.
    func requestStart(callApp: String?)
    /// Offers the unsaved lines to the database again. True once none are left.
    func retrySaving() async -> Bool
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
    var hasUnsavedLines: Bool { false }
    var endReason: MeetingEndReason? { nil }
    var unheardSource: MeetingUISpeaker? { nil }
    var isLoadingModel: Bool { false }
    var endedWithFailedTranscription: Bool { false }
    var lastDiscardReceipt: NoteDiscardReceipt? { nil }
    func flushOwnNotes() async {}
    func requestStart(callApp: String?) { requestStart() }
    func retrySaving() async -> Bool { !hasUnsavedLines }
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
    private(set) var writtenNotes: MeetingNotes
    var ownNotes: String { writtenNotes.text }
    private(set) var speakers: MeetingSpeakers
    private(set) var captureWarning: MeetingCaptureWarning?
    private(set) var hasUnsavedLines: Bool
    private(set) var endReason: MeetingEndReason?
    private(set) var callApp: String?
    var endedWithFailedTranscription = false
    var unheardSource: MeetingUISpeaker?
    var isLoadingModel = false
    var lastDiscardReceipt: NoteDiscardReceipt?
    /// What `retrySaving()` finds: whether the database takes the lines now.
    var retrySucceeds = false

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
        noteTimes: [Int: Int64] = [:],
        speakers: MeetingSpeakers = .init(),
        captureWarning: MeetingCaptureWarning? = nil,
        hasUnsavedLines: Bool = false,
        endReason: MeetingEndReason? = nil,
        entersPreparingBeforeRecording: Bool = false
    ) {
        self.captureWarning = captureWarning
        self.hasUnsavedLines = hasUnsavedLines
        self.endReason = endReason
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
        self.writtenNotes = MeetingNotes(text: ownNotes, times: noteTimes)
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

    func requestStart(callApp: String?) {
        self.callApp = callApp
        requestStart()
    }

    func retrySaving() async -> Bool {
        if retrySucceeds, hasUnsavedLines {
            hasUnsavedLines = false
            if isFailed { setState(.saved) }
        }
        return !hasUnsavedLines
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

    func setOwnNotes(_ text: String) {
        writtenNotes.edit(to: text, atMs: state == .recording ? Int64(elapsedSeconds) * 1_000 : nil)
    }

    func nameSpeaker(_ speaker: Int, as name: String) {
        speakers.names[speaker] = MeetingSpeakers.normalizedName(name)
    }

    func discard() {
        guard state.isActive || hasUnsavedLines else { return }
        hasUnsavedLines = false
        reset()
    }

    // MARK: - Deterministic Stub Controls (Tests & Previews)

    func setCaptureWarning(_ warning: MeetingCaptureWarning?) { captureWarning = warning }
    func setEndReason(_ reason: MeetingEndReason?) { endReason = reason }

    func enter(_ next: MeetingUIState, endReason reason: MeetingEndReason? = nil) {
        endReason = reason
        setState(next)
    }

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
        writtenNotes = MeetingNotes()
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
        writtenNotes = MeetingNotes()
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
