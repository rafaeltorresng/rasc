import RascCore
import AppKit
import AVFoundation
import Combine
import Foundation
import KeyboardShortcuts
import OSLog

extension KeyboardShortcuts.Name {
    static let voiceCapture = Self("voiceCapture")
}

enum VoiceCaptureInterruptionReason: Equatable, Sendable {
    case none
    case timeLimit
    case inputSilence
    case hardwareInterrupted
    case sleep

    /// Whole sentences, one per result, so none is assembled from pieces. Nil when the
    /// recording ended as the person expected.
    var savedTitle: String? {
        switch self {
        case .hardwareInterrupted: String(localized: "Saved — microphone changed")
        case .inputSilence: String(localized: "Saved — microphone stopped")
        case .none, .timeLimit, .sleep: nil
        }
    }

    var copiedTitle: String? {
        switch self {
        case .hardwareInterrupted: String(localized: "Copied — microphone changed")
        case .inputSilence: String(localized: "Copied — microphone stopped")
        case .none, .timeLimit, .sleep: nil
        }
    }

    var insertedTitle: String? {
        switch self {
        case .hardwareInterrupted: String(localized: "Inserted — microphone changed")
        case .inputSilence: String(localized: "Inserted — microphone stopped")
        case .none, .timeLimit, .sleep: nil
        }
    }

    var missingEndAnnouncement: String? {
        switch self {
        case .hardwareInterrupted: String(localized: "The microphone changed, so the end may be missing.")
        case .inputSilence: String(localized: "The microphone stopped, so the end may be missing.")
        case .none, .timeLimit, .sleep: nil
        }
    }
}

/// Tap-versus-hold rules for a Voice shortcut, kept free of events and
/// windows so they can be tested directly.
///
/// A press that starts a capture is remembered. Released before `threshold`,
/// it was a tap and the capture keeps recording until the next press (the
/// toggle behavior). Held past `threshold` while the microphone is listening,
/// it is push-to-talk and release finishes the capture. A release before the
/// microphone opened is treated as a tap, so a slow keypress on a cold start
/// never cancels the capture it started.
struct VoiceShortcutHold: Equatable {
    /// Equal to the modifier tap limit, so every release that counts as a
    /// modifier tap is also a tap here; still short enough that holding feels
    /// immediate.
    static let threshold: Duration = ModifierTapRecognizer.defaultMaximumTapDuration
    /// A modifier hold interrupted by other input within this window was most
    /// likely the modifier of another shortcut (for example ⌥-click), so its
    /// capture is discarded. Later interruptions finish the recording, quietly
    /// discarding it if nothing was said.
    static let accidentalWindow: Duration = .milliseconds(1500)

    enum CaptureState: Equatable {
        case preparing, recording, other
    }

    enum Outcome: Equatable {
        case none, finish, discard
    }

    var threshold: Duration = Self.threshold
    var accidentalWindow: Duration = Self.accidentalWindow
    private(set) var owner: UUID?
    private(set) var pressedAt: ContinuousClock.Instant?

    var isPressed: Bool { owner != nil }

    mutating func pressed(owner: UUID, at instant: ContinuousClock.Instant) {
        self.owner = owner
        pressedAt = instant
    }

    mutating func released(
        owner current: UUID?,
        state: CaptureState,
        at now: ContinuousClock.Instant
    ) -> Outcome {
        guard let owner, let pressedAt, owner == current else {
            reset()
            return .none
        }
        reset()
        guard pressedAt.duration(to: now) >= threshold, state == .recording else { return .none }
        return .finish
    }

    /// The held modifier became part of another shortcut or click.
    mutating func interrupted(
        owner current: UUID?,
        state: CaptureState,
        at now: ContinuousClock.Instant
    ) -> Outcome {
        guard let owner, let pressedAt, owner == current else {
            reset()
            return .none
        }
        reset()
        switch state {
        case .preparing:
            return .discard
        case .recording where pressedAt.duration(to: now) < accidentalWindow:
            return .discard
        case .recording:
            return .finish
        case .other:
            return .none
        }
    }

    mutating func reset() {
        owner = nil
        pressedAt = nil
    }
}

@MainActor
final class VoiceCapture: ObservableObject {
    static let shared = VoiceCapture()
    static let preferenceKey = "voiceCaptureEnabled"
    static let outputPreferenceKey = "voiceCaptureOutput"
    static let standaloneHistoryPreferenceKey = "voiceCaptureStandaloneKeepsHistory"
    static let dictationDeliveryPreferenceKey = "voiceDictationDelivery"
    static let dictationAlsoClipboardPreferenceKey = "voiceDictationAlsoCopiesToClipboard"
    static let dictationSaveCopyPreferenceKey = "voiceDictationSaveCopy"
    static let recorderPositionPreferenceKey = "voiceRecorderPosition"
    static let recorderStylePreferenceKey = "voiceRecorderStyle"
    static let recorderShowsWordsPreferenceKey = "voiceRecorderShowsWords"
    nonisolated static let readerPreferenceKey = "voiceReader"
    nonisolated static let isSupported: Bool = {
        #if arch(arm64)
        return true
        #else
        return false
        #endif
    }()

    enum Phase: Equatable {
        case idle, checking, starting, listening, finishing, waitingForModel, transcribing, stopping
        case saving, opening, ready
        case copied, inserted, insertedAndCopied, copiedFallback
        case issue(Issue)
    }

    enum Issue: Equatable {
        case permission, microphone, noSpeech, modelUnavailable, modelTimeout, lowDiskSpace, transcription, persistence, blocked, secureInputBlocked, speechModelNeeded

        var message: String {
            switch self {
            case .permission: String(localized: "Allow Rasc to use the microphone in System Settings.")
            case .microphone: String(localized: "Rasc couldn’t receive audio from your microphone.")
            case .noSpeech: String(localized: "Rasc didn’t recognize any speech.")
            case .modelUnavailable: String(localized: "Rasc couldn’t load the local speech model.")
            case .modelTimeout: String(localized: "The speech model is taking too long to load.")
            case .lowDiskSpace: String(localized: "Free up disk space, then retry transcription.")
            case .transcription: String(localized: "Rasc couldn’t transcribe this recording.")
            case .persistence: String(localized: "Rasc couldn’t save the recorded thought. Try again to save it.")
            case .blocked: String(localized: "Finish the open dialog before recording.")
            case .secureInputBlocked: String(localized: "Paused — a secure text field is active. Nothing was inserted or copied.")
            case .speechModelNeeded: String(localized: "Download the speech model in Settings → Voice.")
            }
        }
    }

    enum MicrophoneNotice: Equatable {
        /// Only digital silence so far. A quiet room is never that quiet.
        case noSound(microphone: String?)
        /// The microphone changed and the recording is moving to the current one.
        case switching

        static let deadAfterSeconds = 2.0
        /// No sound at all for this long is said; the recording goes on until `givenUpAfter`. A headset
        /// can fall silent for a moment, and macOS may take as long to say that it changed.
        static let quietAfter: Duration = .seconds(1)
        static let givenUpAfter: Duration = .seconds(4)

        var title: String {
            switch self {
            case .noSound(let microphone):
                if let microphone {
                    String(localized: "No sound from \(microphone)")
                } else {
                    String(localized: "No sound from the microphone")
                }
            case .switching: String(localized: "Switching microphone…")
            }
        }
    }

    enum Setup: Equatable {
        case unchecked
        case missing
        case downloading(downloaded: Int64, total: Int64)
        case importing
        case preparing
        case installed
        case downloadFailed
        case failed
        case lowDiskSpace

        var isDownloading: Bool { if case .downloading = self { true } else { false } }
        var isProblem: Bool { self == .downloadFailed || self == .failed || self == .lowDiskSpace }
    }

    struct Speech: Sendable {
        typealias Ready = @Sendable () async -> Void
        typealias DownloadProgress = @Sendable (Int64, Int64) -> Void
        var assetsAvailable: @Sendable () -> Bool
        var hasInstalledAssets: @Sendable () -> Bool = { false }
        var downloadSizeBytes: @Sendable () -> Int64 = { 652_304_885 }
        var download: @Sendable (@escaping DownloadProgress) async throws -> Void = { _ in }
        /// Returns when a dropped download is worth trying again.
        var waitForNetwork: @Sendable (_ attempt: Int) async -> Void = { _ in try? await Task.sleep(for: .seconds(86_400)) }
        var removeInstalled: @Sendable () throws -> Void = {}
        var prepare: @Sendable () async throws -> Void
        var warmIfNeeded: @Sendable () async -> Void = {}
        var transcribe: @Sendable (VoiceAudio, @escaping Ready) async throws -> VoiceReading
        var release: @Sendable () async -> Void
        /// Live partial text while recording; display-only. `transcribe` still commits the batch text.
        var startLive: @Sendable (UUID) async -> Bool = { _ in false }
        var previewLive: @Sendable (UUID, MicBuffer) async -> String? = { _, _ in nil }
        var endLive: @Sendable (UUID) async -> Void = { _ in }
        /// Meeting hooks reusing the app's single `VoiceModel` actor.
        var acquireMeetingSession: @Sendable () async throws -> Void = { throw VoiceModel.PreparationError.unavailable }
        var transcribeMeetingSegment: @Sendable (_ samples: [Float], _ earlier: [[Float]]) async throws -> MeetingDecodedSegment = { _, _ in throw VoiceModel.PreparationError.unavailable }
        var releaseMeetingSession: @Sendable () async -> Void = {}
        /// Final decode of everything recorded so far, kept for Stop: raw text and 16 kHz samples covered.
        var decodeLive: @Sendable (UUID, MicBuffer) async -> (text: String, count: Int)? = { _, _ in nil }
        /// The kept decode when it covers at least that many samples of this recording; nil otherwise.
        var commitLive: @Sendable (UUID, VoiceAudio, Int) async -> VoiceReading? = { _, _, _ in nil }
        /// The same recording in a language the person added, or what the speech model read.
        var inAddedLanguage: @Sendable (VoiceReading, VoiceAudio) async -> VoiceReading = { reading, _ in reading }
        /// The light model. Everything above is the accurate one.
        var light = Light()

        struct Light: Sendable {
            var isReady: @Sendable () -> Bool = { false }
            var warm: @Sendable () async -> Void = {}
            /// Reads along while the person speaks: the text so far, or nil when it cannot go on.
            var follow: @Sendable (UUID, MicBuffer) async -> String? = { _, _ in nil }
            /// `isAlone`: the accurate model is not here to read it instead.
            var read: @Sendable (UUID, VoiceAudio, _ isAlone: Bool, @escaping Ready) async throws -> String = { _, _, _, _ in
                throw VoiceModel.PreparationError.unavailable
            }
            var forget: @Sendable (UUID) async -> Void = { _ in }
        }

        static func local() -> Self {
            // Keep Core ML ASR models unloaded at rest and release them 60s after
            // use (re-warmed in parallel on mic open) to keep standby footprint minimal.
            let model = VoiceModel(retention: .seconds(60))
            let languages = VoiceLanguageReader(retention: .seconds(60))
            return Self(assetsAvailable: { (try? VoiceModelAssets.availableFolder()) != nil },
                        hasInstalledAssets: { VoiceModelAssets.hasInstalledFolder() },
                        downloadSizeBytes: { VoiceModelAssets.totalManifestBytes() },
                        download: { try await VoiceModelAssets.installFromDownloader(progress: $0) },
                        waitForNetwork: { await VoiceModelNetwork.waitUntilOnline(attempt: $0) },
                        removeInstalled: { try VoiceModelAssets.removeInstalled() },
                        prepare: { try await model.prepare() },
                        warmIfNeeded: {
                            async let other: Void = languages.prepare()
                            await model.warmIfNeeded()
                            await other
                        },
                        transcribe: { try await model.transcribe($0, modelReady: $1) },
                        release: {
                            await model.releaseForMemoryPressure()
                            await languages.release()
                        },
                        startLive: { await model.startLive(id: $0) },
                        previewLive: { id, buffer in
                            // The speech model's words for a language it does not know are not worth showing.
                            guard let text = await model.previewLive(id: id, from: buffer),
                                  await !languages.isOther(id, buffer: buffer) else { return nil }
                            return text
                        },
                        endLive: { await model.endLive(id: $0) },
                        acquireMeetingSession: { try await model.acquireMeetingSession() },
                        transcribeMeetingSegment: { try await model.transcribeMeetingSegment($0, after: $1) },
                        releaseMeetingSession: { await model.releaseMeetingSession() },
                        decodeLive: { await model.decodeLive(id: $0, from: $1) },
                        commitLive: { await model.commitLive(id: $0, audio: $1, minimumCount: $2) },
                        inAddedLanguage: { await languages.reading.reading($0, of: $1) },
                        light: Light(
                            isReady: { VoiceLanguageLibrary.isLightReady(with: languages.reading.added()) },
                            warm: { await languages.prepare(forLight: true) },
                            follow: { await languages.follow($0, buffer: $1) },
                            read: { try await languages.readLight($0, audio: $1, isAlone: $2, working: $3) },
                            forget: { await languages.forget($0) }
                        ))
        }
    }

    struct Input: Sendable {
        var authorization: @Sendable () -> AVAuthorizationStatus
        var requestAccess: @Sendable () async -> Bool
        var start: @Sendable (UUID, @escaping @Sendable () -> Void) async throws -> MicBuffer
        var stop: @Sendable (UUID) async -> Void

        static func microphone() -> Self {
            Self.device(VoiceMicrophoneHost {
                VoiceMicrophone(preferredInputUID: {
                    UserDefaults.standard.string(forKey: VoiceInputDevices.uidPreferenceKey)
                })
            })
        }

        static func device(_ device: VoiceMicrophoneHost) -> Self {
            Self(
                authorization: { AVCaptureDevice.authorizationStatus(for: .audio) },
                requestAccess: { await AVCaptureDevice.requestAccess(for: .audio) },
                start: { id, changed in try await device.start(id: id, onRouteChange: changed) },
                stop: { id in await device.stop(id: id) }
            )
        }
    }

    private static let logger = Logger(subsystem: "app.rasc", category: "VoiceCapture")
    @Published private(set) var enabled: Bool
    @Published private(set) var phase: Phase = .idle
    @Published private(set) var activeIntent: VoiceCaptureIntent = .scratchpad
    @Published private(set) var setup: Setup = .unchecked {
        didSet { if !setup.isProblem, modelProblem != nil { modelProblem = nil } }
    }
    /// The model the person wants for Voice and Dictate; `reader` is the one that reads now. Meetings and files
    /// always use the accurate one, whose state is `setup`.
    @Published private(set) var chosenReader: VoiceReader
    /// macOS takes up to a minute to prepare a model that just arrived.
    @Published private var isPreparingFirstTime = false
    let languages: VoiceLanguageLibrary
    /// The reason behind a failed `setup`, shown with Retry wherever the model is.
    @Published private(set) var modelProblem: VoiceModelProblem?
    /// Called once after a download, when the model can be used and nothing is being recorded.
    var onModelReady: @MainActor () -> Void = {}
    /// A meeting needs the model until it ends.
    var isMeetingActive: @MainActor () -> Bool = { false }
    var onCustomWordsChanged: @MainActor ([VoiceCustomWord]) -> Void = { _ in }
    @Published private(set) var shortcutIsActive = false
    @Published private(set) var dictateShortcutIsActive = false
    @Published private(set) var modifierShortcut: ModifierShortcut?
    @Published private(set) var modifierShortcutIsActive = false
    @Published private(set) var modifierShortcutHasAccess = true
    @Published private(set) var hasAccessibilityAccess = true
    @Published private(set) var accessibilitySetupGuidance = false
    @Published private(set) var output: VoiceCaptureOutput
    @Published private(set) var dictationDelivery: VoiceDictationDelivery
    @Published private(set) var dictationAlsoCopiesToClipboard: Bool
    @Published private(set) var recorderPosition: VoiceRecorderPosition
    @Published private(set) var recorderStyle: VoiceRecorderStyle
    @Published private(set) var recorderShowsWords: Bool
    @Published private(set) var standaloneKeepsHistory: Bool
    /// The microphone chosen in Settings, by Core Audio UID; nil is the system default.
    @Published private(set) var inputDeviceUID: String?
    /// Display name saved with `inputDeviceUID` for when it is disconnected.
    @Published private(set) var inputDeviceName: String?
    let inputLevel = VoiceInputLevel()
    @Published private(set) var canRetryAudio = false
    @Published private(set) var awaitingMicrophonePermission = false
    @Published private(set) var canRemoveInstalledModel = false
    @Published private(set) var isConfirmingCancel = false
    @Published private(set) var recordingElapsedSeconds = 0
    @Published private(set) var confirmCancelDurationSeconds = 0
    @Published private(set) var isEscapeCancelArmed = false
    @Published private(set) var interruptionReason: VoiceCaptureInterruptionReason = .none
    @Published private(set) var timeLimitWarningSeconds: Int?
    /// Something about the microphone the person should know while still talking.
    @Published private(set) var microphoneNotice: MicrophoneNotice?
    /// The shortcut was pressed while the last recording is still being read.
    @Published private(set) var isStillReading = false
    @Published private(set) var lastFallbackReason: VoiceTextInsertion.Reason?
    @Published private(set) var fallbackNeedsCopy = false
    /// Custom Words, loaded from the notes database. Empty means transcripts are not changed.
    @Published private(set) var customWords: [VoiceCustomWord] = []
    /// Trailing partial transcript while listening. Display-only: never inserted,
    /// copied or saved; Stop commits the batch text.
    @Published private(set) var livePartial = ""
    /// `livePartial` for VoiceOver, refreshed at most every few seconds.
    @Published private(set) var livePartialAccessibilityValue = ""

    private let preferences: UserDefaults
    private let support: Bool
    private let input: Input
    private let speech: Speech
    private let modelTimeout: Duration
    private let stopTail: VoiceStopTail
    private let cancelConfirmationThreshold: Duration
    private let escapeConfirmGuard: Duration
    private let cancelConfirmationTimeout: Duration
    private let presentWindows: Bool
    private let modifierStore: ModifierShortcutStore
    private let accessibilityTrusted: @Sendable () -> Bool
    private let accessibilityPrompt: @Sendable () -> Void
    private let accessibilitySettingsOpener: @MainActor @Sendable () -> Void
    private let issueDismissDelay: Duration
    /// How long a recording Rasc could not read stays in memory for Retry.
    private let readingTimeout: Duration
    private let escapeReleaseDelay: Duration
    private let pasteboard: NSPasteboard
    private let insertText: (@MainActor @Sendable (String, NSRunningApplication?, NSPasteboard) -> VoiceTextInsertion.Result)?
    private let deliverExternalText: (@MainActor @Sendable (String, NSRunningApplication?, NSPasteboard, Bool, Int) async -> VoiceTextInsertion.Result?)?
    private let insertInCurrentApp: @MainActor @Sendable (String, NSWindow?, NSResponder?) -> Bool
    private let isCurrentAppFrontmost: @MainActor @Sendable () -> Bool
    private let frontmostApplicationProvider: @MainActor @Sendable () -> NSRunningApplication?
    private let systemFocusedApplicationProvider: @MainActor @Sendable (NSRunningApplication?) -> NSRunningApplication?
    private lazy var modifierMonitor = ModifierShortcutMonitor()
    private var repository: NoteRepository?
    private var glossary: VoiceGlossary?
    private lazy var windows = VoiceCaptureWindows(capture: self)
    private var handlesShortcut = false
    private var setupTask: Task<Void, Never>?
    private var shouldDownloadAfterCheck = false
    private var downloadResume: Task<Void, Never>?
    private var downloadPace = VoiceDownloadPace()
    private var owesReadyNotice = false
    private var readyNotice: Task<Void, Never>?
    private var reprepareTask: Task<Void, Never>?
    private var pressure: DispatchSourceMemoryPressure?
    private var sleepObserver: (any NSObjectProtocol)?
    private var wakeObserver: (any NSObjectProtocol)?
    private var screenLockObserver: ScreenLockObserver?
    private var sessionObserver: (any NSObjectProtocol)?
    private var releasedForResourceConstraint = false
    private var operation: Task<Void, Never>?
    private var watchdog: Task<Void, Never>?
    private var slowPreparation: Task<Void, Never>?
    private var releaseAfterCapture = false
    private var meter: Task<Void, Never>?
    private var livePreview: (token: UUID, task: Task<Void, Never>)?
    private var liveSessionToken: UUID?
    /// The recording the light model reads along with.
    private var followedToken: UUID?
    private var languagesObserver: AnyCancellable?
    /// The speech end the latest pause decode of this recording was started for.
    private var pauseDecodedSpeechEnd: (token: UUID, speechEnd: Int)?
    private var cancelConfirmationTimeoutTask: Task<Void, Never>?
    private var id: UUID?
    private var decodeID: UUID?
    private var buffer: MicBuffer?
    private var retryAudio: VoiceAudio?
    private var pendingTranscript: String?
    private var pendingClipboardTranscript: String?
    /// The held transcript was not saved in Rasc either.
    private var heldTranscriptIsOnlyCopy = false
    /// The screen locked during this recording: its text waits for the person instead of being inserted.
    private var holdsNextDelivery = false
    private var initialPasteboardChangeCount = 0
    private var pendingConfirmedDelivery: (text: String, token: UUID)?
    private var capturedScratchID: UUID?
    private var captureWasInterrupted: Bool { interruptionReason != .none }
    private var announcedTimeLimitWarning = false
    private var deliveryDismissTask: Task<Void, Never>?
    private var standaloneHistoryTask: Task<Void, Never>?
    private var escapeReleaseTask: Task<Void, Never>?
    private var accessibilityWatchTask: Task<Void, Never>?
    private var microphoneWatchTask: Task<Void, Never>?
    private var lastActivation: ContinuousClock.Instant?
    private var shortcutHold = VoiceShortcutHold()
    private var activatedAt: ContinuousClock.Instant?
    private var recordingStartedAt: ContinuousClock.Instant?
    private var confirmingCancelStartedAt: ContinuousClock.Instant?
    private var recordedAudioDuration: Duration = .zero
    private var legacyDefaultIntent: VoiceCaptureIntent?
    private lazy var modelUpkeep = VoiceModelUpkeep(preferences: preferences)
    #if DEBUG
    private var debugDeliveryObserver: NSObjectProtocol?
    /// Runs in place of drawing the capsule in tests.
    var onShowStatus: (() -> Void)?
    #endif

    var modelDownloadSizeBytes: Int64 {
        speech.downloadSizeBytes()
    }

    var canChangeEnabled: Bool {
        setup != .importing && phase != .saving && phase != .opening && pendingTranscript == nil && !holdsUnsavedText
    }

    var hasUnsavedAudio: Bool {
        phase == .listening || phase == .finishing || retryAudio != nil
    }

    var needsMicrophoneAccess: Bool {
        phase == .issue(.permission) && input.authorization() != .authorized
    }

    var onNotesChanged: (() -> Void)?
    var onOpenScratch: ((UUID, Bool) async -> Bool)?
    var onRefreshGlobalModifiers: (() -> Void)?

    init(
        preferences: UserDefaults = .standard,
        supported: Bool = VoiceCapture.isSupported,
        input: Input = .microphone(),
        presentWindows: Bool = true,
        speech: Speech = .local(),
        languages: VoiceLanguageLibrary? = nil,
        modelTimeout: Duration = .seconds(90),
        stopTail: VoiceStopTail = VoiceStopTail(),
        cancelConfirmationThreshold: Duration = .seconds(30),
        escapeConfirmGuard: Duration = .milliseconds(400),
        cancelConfirmationTimeout: Duration = .seconds(6),
        modifierStore: ModifierShortcutStore = .shared,
        accessibilityTrusted: @escaping @Sendable () -> Bool = { ModifierShortcutAccess.isTrusted },
        accessibilityPrompt: @escaping @Sendable () -> Void = { ModifierShortcutAccess.request() },
        accessibilitySettingsOpener: @escaping @MainActor @Sendable () -> Void = {
            ModifierShortcutAccess.openSettings()
        },
        issueDismissDelay: Duration = .seconds(4),
        readingTimeout: Duration = .seconds(30),
        escapeReleaseDelay: Duration = .seconds(4),
        pasteboard: NSPasteboard = .general,
        insertText: (@MainActor @Sendable (String, NSRunningApplication?, NSPasteboard) -> VoiceTextInsertion.Result)? = nil,
        deliverExternalText: (@MainActor @Sendable (String, NSRunningApplication?, NSPasteboard, Bool, Int) async -> VoiceTextInsertion.Result?)? = nil,
        insertInCurrentApp: @escaping @MainActor @Sendable (String, NSWindow?, NSResponder?) -> Bool = { text, _, _ in
            guard NSApp.isActive,
                  NSWorkspace.shared.frontmostApplication == .current,
                  let window = NSApp.keyWindow
            else {
                return false
            }
            return VoiceTextInsertion.insertIntoWindowEditor(
                text,
                window: window,
                responder: nil
            )
        },
        isCurrentAppFrontmost: @escaping @MainActor @Sendable () -> Bool = {
            NSWorkspace.shared.frontmostApplication == .current
        },
        frontmostApplicationProvider: @escaping @MainActor @Sendable () -> NSRunningApplication? = {
            NSWorkspace.shared.frontmostApplication
        },
        systemFocusedApplicationProvider: @escaping @MainActor @Sendable (NSRunningApplication?) -> NSRunningApplication? = {
            VoiceTextInsertion.systemFocusedApplication(frontmost: $0)
        }
    ) {
        self.preferences = preferences
        support = supported
        enabled = supported && preferences.bool(forKey: Self.preferenceKey)
        self.input = input
        self.presentWindows = presentWindows
        self.speech = speech
        self.languages = languages ?? (preferences === UserDefaults.standard ? .shared : VoiceLanguageLibrary(files: .none))
        chosenReader = VoiceReader.stored(in: preferences)
        self.modelTimeout = modelTimeout
        self.stopTail = stopTail
        self.cancelConfirmationThreshold = cancelConfirmationThreshold
        self.escapeConfirmGuard = escapeConfirmGuard
        self.cancelConfirmationTimeout = cancelConfirmationTimeout
        self.modifierStore = modifierStore
        self.accessibilityTrusted = accessibilityTrusted
        self.accessibilityPrompt = accessibilityPrompt
        self.issueDismissDelay = issueDismissDelay
        self.readingTimeout = readingTimeout
        self.escapeReleaseDelay = escapeReleaseDelay
        self.accessibilitySettingsOpener = accessibilitySettingsOpener
        self.pasteboard = pasteboard
        self.insertText = insertText
        self.deliverExternalText = deliverExternalText
        self.insertInCurrentApp = insertInCurrentApp
        self.isCurrentAppFrontmost = isCurrentAppFrontmost
        self.frontmostApplicationProvider = frontmostApplicationProvider
        self.systemFocusedApplicationProvider = systemFocusedApplicationProvider
        modifierShortcut = modifierStore.shortcut
        let trusted = accessibilityTrusted()
        modifierShortcutHasAccess = trusted
        hasAccessibilityAccess = trusted
        let initialOutput = VoiceCaptureOutput(rawValue: preferences.string(forKey: Self.outputPreferenceKey) ?? "") ?? .scratchpad
        output = initialOutput
        recorderPosition = preferences.string(forKey: Self.recorderPositionPreferenceKey)
            .flatMap(VoiceRecorderPosition.init(rawValue:)) ?? .bottom
        recorderStyle = preferences.string(forKey: Self.recorderStylePreferenceKey)
            .flatMap(VoiceRecorderStyle.init(rawValue:)) ?? .full
        recorderShowsWords = preferences.object(forKey: Self.recorderShowsWordsPreferenceKey) as? Bool ?? true
        if let storedDelivery = preferences.string(forKey: Self.dictationDeliveryPreferenceKey).flatMap(VoiceDictationDelivery.init(rawValue:)) {
            dictationDelivery = storedDelivery
        } else {
            dictationDelivery = (initialOutput == .clipboard) ? .clipboard : .insertAtCursor
        }
        if preferences.object(forKey: Self.dictationAlsoClipboardPreferenceKey) != nil {
            dictationAlsoCopiesToClipboard = preferences.bool(forKey: Self.dictationAlsoClipboardPreferenceKey)
        } else {
            dictationAlsoCopiesToClipboard = true
        }
        if preferences.object(forKey: Self.dictationSaveCopyPreferenceKey) != nil {
            standaloneKeepsHistory = preferences.bool(forKey: Self.dictationSaveCopyPreferenceKey)
        } else if preferences.object(forKey: Self.standaloneHistoryPreferenceKey) != nil {
            standaloneKeepsHistory = preferences.bool(forKey: Self.standaloneHistoryPreferenceKey)
        } else {
            standaloneKeepsHistory = true
        }
        inputDeviceUID = preferences.string(forKey: VoiceInputDevices.uidPreferenceKey)
        inputDeviceName = preferences.string(forKey: VoiceInputDevices.namePreferenceKey)
        if initialOutput != .scratchpad && preferences.string(forKey: Self.dictationDeliveryPreferenceKey) == nil {
            legacyDefaultIntent = .dictate
        }
        languagesObserver = self.languages.objectWillChange.sink { [weak self] in self?.objectWillChange.send() }
        self.languages.onLightReady = { [weak self] in self?.lightModelArrived() }
        #if DEBUG
        // Deterministic delivery harness for real-app validation. It exercises
        // the production destination capture and delivery path with a fixed
        // transcript; it is never compiled into Release builds.
        debugDeliveryObserver = DistributedNotificationCenter.default().addObserver(
            forName: .init("app.rasc.debugDeliverTranscript"),
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let text = note.userInfo?["text"] as? String else { return }
            Task { @MainActor in
                self?.debugDeliverTranscript(text)
            }
        }
        #endif
    }

    #if DEBUG
    func debugDeliverTranscript(_ text: String) {
        guard repository != nil, !text.isEmpty else { return }
        // While a real capture is listening, replace only the transcription
        // step so current focus guards and delivery path match production.
        if phase == .listening, let token = id {
            operation?.cancel()
            transition(.transcribing)
            meter?.cancel()
            stopLivePreview(endingSession: true)
            inputLevel.update(0)
            operation = Task {
                await input.stop(token)
                guard owns(token) else { return }
                await deliverTranscript(text, owner: token)
            }
            return
        }
        guard phase == .idle else { return }
        resetInput()
        interruptionReason = .none
        timeLimitWarningSeconds = nil
        lastFallbackReason = nil
        fallbackNeedsCopy = false
        pendingClipboardTranscript = nil
        initialPasteboardChangeCount = pasteboard.changeCount
        let token = UUID()
        id = token
        activeIntent = .dictate
        transition(.transcribing)
        operation = Task { await deliverTranscript(text, owner: token) }
    }
    #endif

    func makeMeetingDecoder() -> any MeetingTranscriptDecoding {
        SharedVoiceModelMeetingDecoder(speech: speech)
    }

    func connect(repository: NoteRepository) {
        self.repository = repository
        Task { await reloadCustomWords() }
        if presentWindows && preferences === UserDefaults.standard {
            GlobalShortcutStore.shared.migrateLegacyPreferencesIfNeeded()
            reloadDictationPreferences()
        }
        if enabled { checkSetup(prepare: false) }
        guard support, presentWindows, !handlesShortcut else { return }
        handlesShortcut = true
        if !enabled {
            KeyboardShortcuts.disable(.voiceCapture)
            KeyboardShortcuts.disable(.voiceDictate)
        }
        KeyboardShortcuts.onKeyDown(for: .voiceCapture) { [weak self] in
            Self.logger.debug("Global Voice to Scratchpad shortcut received")
            self?.noteExternalChordInput()
            self?.shortcutPressed(intent: .scratchpad)
        }
        KeyboardShortcuts.onKeyUp(for: .voiceCapture) { [weak self] in
            self?.shortcutReleased()
        }
        KeyboardShortcuts.onKeyDown(for: .voiceDictate) { [weak self] in
            Self.logger.debug("Global Dictate shortcut received")
            self?.noteExternalChordInput()
            self?.shortcutPressed(intent: .dictate)
        }
        KeyboardShortcuts.onKeyUp(for: .voiceDictate) { [weak self] in
            self?.shortcutReleased()
        }
        refreshShortcut()
        refreshModifierShortcut()
        modelUpkeep.start { [weak self] in
            // Turning Voice on, or downloading the model, prepares it anyway.
            guard let self, self.enabled, self.setup != .missing, self.chosenReader == .recommended else { return true }
            guard self.setup == .installed, self.phase == .idle, !self.isMeetingActive() else { return false }
            self.prepareModel()
            return true
        }
    }

    func setEnabled(_ value: Bool) {
        guard support, value != enabled, canChangeEnabled else { return }
        enabled = value
        preferences.set(value, forKey: Self.preferenceKey)
        refreshShortcut()
        if value {
            checkSetup(prepare: true)
            onRefreshGlobalModifiers?()
        } else {
            shouldDownloadAfterCheck = false
            forgetDownload()
            languages.cancel()
            isPreparingFirstTime = false
            setupTask?.cancel()
            setupTask = nil
            reprepareTask?.cancel()
            reprepareTask = nil
            releasedForResourceConstraint = false
            setup = .unchecked
            canRemoveInstalledModel = false
            if let sleepObserver { NSWorkspace.shared.notificationCenter.removeObserver(sleepObserver) }
            sleepObserver = nil
            if let wakeObserver { NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver) }
            wakeObserver = nil
            screenLockObserver = nil
            if let sessionObserver { NSWorkspace.shared.notificationCenter.removeObserver(sessionObserver) }
            sessionObserver = nil
            pressure?.cancel()
            pressure = nil
            modifierMonitor.stop()
            modifierShortcutIsActive = false
            onRefreshGlobalModifiers?()
            Task { if !enabled { await speech.release() } }
            cancel()
        }
    }

    /// Assign (or clear) the modifier-only global trigger for Voice to Scratchpad.
    func setModifierShortcut(_ shortcut: ModifierShortcut?) {
        modifierStore.set(shortcut)
        if modifierStore === ModifierShortcutStore.shared {
            if let shortcut {
                _ = GlobalShortcutStore.shared.set(.modifier(shortcut), for: .voiceScratchpad)
            } else if GlobalShortcutStore.shared.trigger(for: .voiceScratchpad)?.asModifier != nil {
                _ = GlobalShortcutStore.shared.set(nil, for: .voiceScratchpad)
            }
        }
        modifierShortcut = modifierStore.shortcut
        refreshModifierShortcut()
    }

    func refreshModifierShortcut() {
        let usesSharedStore = (modifierStore === ModifierShortcutStore.shared)
        if usesSharedStore {
            modifierShortcut = GlobalShortcutStore.shared.trigger(for: .voiceScratchpad)?.asModifier
        } else {
            modifierShortcut = modifierStore.shortcut
        }
        let hadAccess = modifierShortcutHasAccess
        let hasAccess = accessibilityTrusted()
        modifierShortcutHasAccess = hasAccess
        hasAccessibilityAccess = hasAccess
        guard support, presentWindows else { return }

        if usesSharedStore {
            modifierMonitor.stop()
            onRefreshGlobalModifiers?()
            modifierShortcutIsActive = enabled
                && modifierShortcut != nil
                && GlobalModifierDispatcher.shared.activeShortcut(for: .voiceScratchpad) != nil
            return
        }

        guard enabled, let shortcut = modifierStore.shortcut else {
            modifierMonitor.stop()
            modifierShortcutIsActive = false
            return
        }
        if hasAccess, !hadAccess { modifierMonitor.stop() }
        modifierMonitor.start(shortcut: shortcut) { [weak self] in
            self?.activate(fromShortcut: true)
        }
        modifierShortcutIsActive = modifierMonitor.isRunning
    }

    /// Suppress modifier triggering while a settings recorder is capturing a key.
    func setModifierShortcutRecording(_ recording: Bool) {
        modifierMonitor.isSuspended = recording
        GlobalModifierDispatcher.shared.isSuspended = recording
    }

    /// Legacy compatibility setter used by existing migration/voice tests.
    func setOutput(_ output: VoiceCaptureOutput) {
        self.output = output
        preferences.set(output.rawValue, forKey: Self.outputPreferenceKey)
        switch output {
        case .scratchpad:
            legacyDefaultIntent = .scratchpad
        case .clipboard:
            legacyDefaultIntent = .dictate
            setDictationDelivery(.clipboard)
        case .insertAtCursor:
            legacyDefaultIntent = .dictate
            setDictationDelivery(.insertAtCursor)
        }
    }

    func setDictationDelivery(_ delivery: VoiceDictationDelivery) {
        guard delivery != dictationDelivery else { return }
        dictationDelivery = delivery
        preferences.set(delivery.rawValue, forKey: Self.dictationDeliveryPreferenceKey)
    }

    func setDictationAlsoCopiesToClipboard(_ value: Bool) {
        guard value != dictationAlsoCopiesToClipboard else { return }
        dictationAlsoCopiesToClipboard = value
        preferences.set(value, forKey: Self.dictationAlsoClipboardPreferenceKey)
    }

    func setRecorderPosition(_ value: VoiceRecorderPosition) {
        guard value != recorderPosition else { return }
        recorderPosition = value
        preferences.set(value.rawValue, forKey: Self.recorderPositionPreferenceKey)
    }

    func setRecorderStyle(_ value: VoiceRecorderStyle) {
        guard value != recorderStyle else { return }
        recorderStyle = value
        preferences.set(value.rawValue, forKey: Self.recorderStylePreferenceKey)
    }

    func setRecorderShowsWords(_ value: Bool) {
        guard value != recorderShowsWords else { return }
        recorderShowsWords = value
        preferences.set(value, forKey: Self.recorderShowsWordsPreferenceKey)
    }

    /// Chooses the microphone for the next recording; nil follows the system default.
    func setInputDevice(_ device: VoiceInputDevice?) {
        guard device?.uid != inputDeviceUID else { return }
        inputDeviceUID = device?.uid
        inputDeviceName = device?.name
        if let device {
            preferences.set(device.uid, forKey: VoiceInputDevices.uidPreferenceKey)
            preferences.set(device.name, forKey: VoiceInputDevices.namePreferenceKey)
        } else {
            preferences.removeObject(forKey: VoiceInputDevices.uidPreferenceKey)
            preferences.removeObject(forKey: VoiceInputDevices.namePreferenceKey)
        }
    }

    /// Independent preference for saving an extra local copy in Rasc during Dictate.
    func setStandaloneKeepsHistory(_ value: Bool) {
        guard value != standaloneKeepsHistory else { return }
        standaloneKeepsHistory = value
        preferences.set(value, forKey: Self.dictationSaveCopyPreferenceKey)
        preferences.set(value, forKey: Self.standaloneHistoryPreferenceKey)
    }

    // MARK: - Custom Words

    func reloadCustomWords() async {
        guard let repository, let words = try? await repository.voiceCustomWords() else { return }
        applyCustomWords(words)
    }

    /// Saves a Custom Word. Returns a plain-language problem, or nil once it is saved.
    func addCustomWord(term: String, alias: String) async -> String? {
        guard let repository else { return String(localized: "Custom Words are available once your notes finish loading.") }
        do {
            let word = try VoiceCustomWord.make(term: term, alias: alias, existing: customWords)
            try await repository.addVoiceCustomWord(word)
            applyCustomWords(customWords + [word])
            return nil
        } catch let problem as VoiceCustomWord.Problem {
            return problem.message
        } catch {
            return String(localized: "Couldn’t save this word. Your list was not changed.")
        }
    }

    /// Removes a Custom Word. Returns a plain-language problem, or nil once it is removed.
    func removeCustomWord(id: UUID) async -> String? {
        guard let repository else { return String(localized: "Custom Words are available once your notes finish loading.") }
        do {
            try await repository.removeVoiceCustomWord(id: id)
            applyCustomWords(customWords.filter { $0.id != id })
            return nil
        } catch {
            return String(localized: "Couldn’t remove this word. Your list was not changed.")
        }
    }

    /// Adds what was typed or pasted: one entry, a list separated by new lines or commas, or another
    /// app's export with a misspelling and its correction on each line.
    /// `message` is nil after a single successful add; `alias` applies to a single entry only.
    func addCustomWords(_ text: String, alias: String) async -> (added: Int, message: String?) {
        let list = VoiceCustomWordList(text)
        let entries = list.entries
        guard entries.count > 1 || list.isPaired || list.leftOut > 0 else {
            let problem = await addCustomWord(term: entries.first?.term ?? text, alias: alias)
            return (problem == nil ? 1 : 0, problem)
        }
        var added = 0, listed = 0, long = 0, over = 0
        var everyday: [String] = []
        for entry in entries {
            guard let repository else { return (added, String(localized: "Custom Words are available once your notes finish loading.")) }
            do {
                let word = try VoiceCustomWord.make(term: entry.term, alias: entry.alias, existing: customWords)
                try await repository.addVoiceCustomWord(word)
                applyCustomWords(customWords + [word])
                added += 1
                if let alias = word.alias, let note = VoiceCustomWord.everydayWordNote(alias: alias, term: word.term) { everyday.append(note) }
            } catch let problem as VoiceCustomWord.Problem {
                switch problem {
                case .duplicate: listed += 1
                case .tooLong: long += 1
                case .limitReached: over += 1
                case .empty: break
                }
            } catch {
                return (added, String(localized: "Added \(added). Couldn’t save the rest."))
            }
        }
        var parts = [String(localized: "Added \(added).")]
        if list.isPaired, added > 0 { parts.append(String(localized: "The first column is how they sound.")) }
        if everyday.count == 1 { parts += everyday }
        if everyday.count > 1 { parts.append(String(localized: "\(everyday.count) are everyday words. Every use of them will change.")) }
        if list.leftOut > 0 {
            parts.append(String(localized: "\(list.leftOut) looked like a misspelling of the word beside them and were left out."))
        }
        if listed > 0 { parts.append(String(localized: "\(listed) were already there.")) }
        if long > 0 { parts.append(String(localized: "\(long) were over \(VoiceCustomWord.maximumLength.formatted()) characters.")) }
        if over > 0 { parts.append(String(localized: "\(over) didn’t fit: the list holds \(VoiceCustomWord.maximumCount.formatted()).")) }
        return (added, parts.joined(separator: " "))
    }

    /// Saves an edited entry in place. Returns a plain-language problem, or nil once it is saved.
    func updateCustomWord(id: UUID, term: String, alias: String) async -> String? {
        guard let repository else { return String(localized: "Custom Words are available once your notes finish loading.") }
        guard let current = customWords.first(where: { $0.id == id }) else { return String(localized: "That word is no longer in your list.") }
        do {
            let checked = try VoiceCustomWord.make(term: term, alias: alias, existing: customWords.filter { $0.id != id })
            let word = VoiceCustomWord(id: id, term: checked.term, alias: checked.alias, createdAt: current.createdAt)
            try await repository.updateVoiceCustomWord(word)
            applyCustomWords(customWords.map { $0.id == id ? word : $0 })
            return nil
        } catch let problem as VoiceCustomWord.Problem {
            return problem.message
        } catch {
            return String(localized: "Couldn’t save this word. Your list was not changed.")
        }
    }

    /// Puts a removed entry back where it was.
    func restoreCustomWord(_ word: VoiceCustomWord) async -> String? {
        guard let repository else { return String(localized: "Custom Words are available once your notes finish loading.") }
        // It may have been added again since, for example from a note.
        guard customWord(spelled: word.term) == nil else { return VoiceCustomWord.Problem.duplicate(word.term).message }
        guard customWords.count < VoiceCustomWord.maximumCount else { return VoiceCustomWord.Problem.limitReached.message }
        do {
            try await repository.addVoiceCustomWord(word)
            applyCustomWords((customWords + [word]).sorted { $0.createdAt < $1.createdAt })
            return nil
        } catch {
            return String(localized: "Couldn’t restore this word.")
        }
    }

    /// The entry already spelled like `spelling`, ignoring case and spacing.
    func customWord(spelled spelling: String) -> VoiceCustomWord? {
        let key = VoiceCustomWord.duplicateKey(spelling)
        return customWords.first { VoiceCustomWord.duplicateKey($0.term) == key }
    }

    /// A correction made where the mistake was seen: Rasc heard `heard`, the user spells it `spelling`.
    func teachCustomWord(heard: String, spelling: String) async -> String? {
        guard let current = customWord(spelled: spelling) else {
            return await addCustomWord(term: spelling, alias: heard)
        }
        let others = customWords.filter { $0.id != current.id }
        let alias = (try? VoiceCustomWord.make(term: spelling, alias: heard, existing: others))?.alias
        return await updateCustomWord(id: current.id, term: spelling, alias: alias ?? current.alias ?? "")
    }

    // MARK: - Last dictation

    /// Copies the newest dictation saved in Rasc.
    func copyLastDictation() async {
        await standaloneHistoryTask?.value
        guard let repository,
              let note = try? await repository.fetchAllNonDeleted()
                .filter({ $0.origin == .dictation })
                .max(by: { $0.createdAt < $1.createdAt })
        else { return }
        VoiceTextInsertion.copy(note.content, to: pasteboard)
        guard phase == .idle else { return }
        activeIntent = .dictate
        if presentWindows { windows.showStatus() }
        transition(.copied)
        scheduleDeliveryDismiss(.copied, after: .milliseconds(1400))
    }

    /// Menu bar item shown when a single-key Voice shortcut is dead outside Rasc.
    static func accessibilityMenuTitle(
        enabled: Bool, trusted: Bool, dictate: ModifierShortcut?, scratchpad: ModifierShortcut?
    ) -> String? {
        guard enabled, !trusted, let modifier = dictate ?? scratchpad else { return nil }
        return String(localized: "Allow Accessibility to use \(modifier.displayString)…")
    }

    /// The state of either model. With Voice off, nothing has been looked at.
    func setup(of reader: VoiceReader) -> Setup {
        guard reader == .light else { return setup }
        guard enabled else { return .unchecked }
        if let download = languages.download, download.isForLight { return .downloading(downloaded: download.downloaded, total: download.total) }
        if languages.lightProblem != nil { return .downloadFailed }
        return languages.isLightReady ? .installed : .missing
    }

    /// What Voice and Dictate are waiting for, if anything. One more language on its way is nothing to wait for.
    var voiceSetup: Setup { enabled && reader == .light && languages.isLightReady ? .installed : setup(of: reader) }

    func problem(of reader: VoiceReader) -> String? {
        reader == .light ? languages.lightProblem : modelProblem?.message
    }

    func downloadBytes(of reader: VoiceReader) -> Int64 {
        reader == .light ? languages.lightBytes : speech.downloadSizeBytes()
    }

    /// Download progress of the model Voice uses, when one is running.
    var modelDownloadPercent: Int? {
        guard case .downloading(let downloaded, let total) = voiceSetup else { return nil }
        return total > 0 ? Int(min(downloaded, total) * 100 / total) : 0
    }

    /// "274 of 652 MB · about 2 min left", while a model downloads.
    func modelDownloadText(of reader: VoiceReader) -> String? {
        guard case .downloading(let downloaded, let total) = setup(of: reader) else { return nil }
        let size = VoiceModelSize.progress(downloaded, of: total)
        guard reader == .recommended, let left = modelDownloadTimeLeft else { return size }
        return "\(size) · \(left)"
    }

    private var modelDownloadTimeLeft: String? {
        guard case .downloading(_, let total) = setup else { return nil }
        return downloadPace.secondsLeft(of: total).map(VoiceDownloadPace.text)
    }

    /// One line for the menu bar while the model is on its way.
    var modelMenuTitle: String? {
        switch setup {
        case .downloading(let downloaded, let total):
            let percent = total > 0 ? Int(min(downloaded, total) * 100 / total) : 0
            return if let timeLeft = modelDownloadTimeLeft {
                String(localized: "Speech model: \(percent)%, \(timeLeft)")
            } else {
                String(localized: "Speech model: \(percent)%")
            }
        case .preparing where owesReadyNotice: return String(localized: "Getting the speech model ready…")
        case .downloadFailed where modelProblem == .connection: return String(localized: "Speech model: waiting for the internet")
        default: return modelDownloadPercent.map { String(localized: "Speech model: \($0)%") }
        }
    }

    /// Text that exists nowhere else yet: only an explicit button may discard it.
    var holdsUnsavedText: Bool {
        switch phase {
        case .issue(.persistence): pendingTranscript != nil
        case .copiedFallback: fallbackNeedsCopy && heldTranscriptIsOnlyCopy
        default: false
        }
    }

    /// A recording that could not be read and is long enough to ask before discarding it: Escape,
    /// meant for another app, does not settle it.
    private var holdsLongRecording: Bool {
        guard case .issue = phase else { return false }
        return retryAudio.map { .seconds($0.seconds) >= cancelConfirmationThreshold } == true
    }

    private func applyCustomWords(_ words: [VoiceCustomWord]) {
        customWords = words
        // The user's list is what Settings shows. The built-in vocabulary, when on,
        // is only extra input to the same corrector and is not stored.
        let builtIn = VoiceDeveloperVocabulary.builtIn(excluding: words)
        glossary = words.isEmpty && builtIn.isEmpty ? nil : VoiceGlossary(words: words, builtIn: builtIn)
        onCustomWordsChanged(words)
    }

    /// True when Accessibility is required for legacy `.output` insertion mode.
    var outputNeedsAccessibility: Bool {
        output == .insertAtCursor && !modifierShortcutHasAccess
    }

    /// True when Dictate is configured for `.insertAtCursor` without Accessibility permission.
    var dictationInsertionNeedsAccessibility: Bool {
        dictationDelivery == .insertAtCursor && !hasAccessibilityAccess
    }

    /// Concrete resolution for ad-hoc builds: macOS may keep one Rasc entry
    /// that belongs to an older build and silently skip the prompt, so the user
    /// must replace that entry with this exact app bundle.
    var accessibilitySetupInstructions: String {
        String(localized: "Open System Settings → Privacy & Security → Accessibility and enable Rasc. If Rasc isn't listed, click + and select it from Applications.")
    }

    func refreshAccessibilityStatus() {
        let wasTrusted = hasAccessibilityAccess
        let trusted = accessibilityTrusted()
        hasAccessibilityAccess = trusted
        modifierShortcutHasAccess = trusted
        if trusted {
            accessibilitySetupGuidance = false
            stopAccessibilityTrustWatch()
        }
        if !wasTrusted && trusted {
            refreshModifierShortcut()
        }
    }

    func beginAccessibilityTrustWatch(timeout: Duration = .seconds(90)) {
        refreshAccessibilityStatus()
        guard !hasAccessibilityAccess, accessibilityWatchTask == nil else { return }
        accessibilityWatchTask = Task { [weak self] in
            let deadline = ContinuousClock.now.advanced(by: timeout)
            while !Task.isCancelled, ContinuousClock.now < deadline {
                do { try await Task.sleep(for: .milliseconds(650)) } catch { return }
                guard let self, !Task.isCancelled else { return }
                self.refreshAccessibilityStatus()
                if self.hasAccessibilityAccess { return }
            }
            self?.accessibilityWatchTask = nil
        }
    }

    func stopAccessibilityTrustWatch() {
        accessibilityWatchTask?.cancel()
        accessibilityWatchTask = nil
    }

    /// The first request shows only the macOS prompt; asking again opens System Settings.
    /// macOS shows that prompt at most once per app identity, so the second click is the way through
    /// when an older Rasc entry suppressed it.
    func requestAccessibilityForInsertion() {
        deliveryDismissTask?.cancel()
        deliveryDismissTask = nil
        guard !accessibilitySetupGuidance else {
            openAccessibilitySettings()
            return
        }
        accessibilityPrompt()
        refreshAccessibilityStatus()
        refreshModifierShortcut()
        guard !hasAccessibilityAccess else { return }
        accessibilitySetupGuidance = true
        beginAccessibilityTrustWatch()
    }

    func openAccessibilitySettings() {
        deliveryDismissTask?.cancel()
        deliveryDismissTask = nil
        accessibilitySettingsOpener()
        refreshAccessibilityStatus()
        if !hasAccessibilityAccess {
            accessibilitySetupGuidance = true
            beginAccessibilityTrustWatch()
        }
    }

    func resetModifierShortcutState() {
        modifierMonitor.reset()
        GlobalModifierDispatcher.shared.reset()
    }

    func noteExternalChordInput() {
        modifierMonitor.noteOtherKeyDown()
        GlobalModifierDispatcher.shared.noteOtherKeyDown()
    }

    func refreshShortcut() {
        refreshModifierShortcut()
        guard handlesShortcut else { return }
        if enabled {
            KeyboardShortcuts.enable(.voiceCapture)
            KeyboardShortcuts.enable(.voiceDictate)
        } else {
            KeyboardShortcuts.disable(.voiceCapture)
            KeyboardShortcuts.disable(.voiceDictate)
        }
        let active = KeyboardShortcuts.isEnabled(for: .voiceCapture)
        if shortcutIsActive != active { shortcutIsActive = active }
        let dictateActive = KeyboardShortcuts.isEnabled(for: .voiceDictate)
        if dictateShortcutIsActive != dictateActive { dictateShortcutIsActive = dictateActive }
    }

    func handleScratchpadShortcut(_ event: NSEvent) -> Bool {
        guard enabled else { return false }
        let eventShortcut = KeyboardShortcuts.Shortcut(event: event)
        if shortcutIsActive,
           let scratch = KeyboardShortcuts.getShortcut(for: .voiceCapture),
           eventShortcut == scratch {
            if !event.isARepeat {
                noteExternalChordInput()
                shortcutPressed(intent: .scratchpad)
            }
            return true
        }
        if dictateShortcutIsActive,
           let dictate = KeyboardShortcuts.getShortcut(for: .voiceDictate),
           eventShortcut == dictate {
            if !event.isARepeat {
                noteExternalChordInput()
                shortcutPressed(intent: .dictate)
            }
            return true
        }
        return false
    }

    private func reloadDictationPreferences() {
        if let raw = preferences.string(forKey: Self.dictationDeliveryPreferenceKey),
           let delivery = VoiceDictationDelivery(rawValue: raw) {
            dictationDelivery = delivery
        }
        if preferences.object(forKey: Self.dictationAlsoClipboardPreferenceKey) != nil {
            dictationAlsoCopiesToClipboard = preferences.bool(forKey: Self.dictationAlsoClipboardPreferenceKey)
        }
        if preferences.object(forKey: Self.dictationSaveCopyPreferenceKey) != nil {
            standaloneKeepsHistory = preferences.bool(forKey: Self.dictationSaveCopyPreferenceKey)
        } else if preferences.object(forKey: Self.standaloneHistoryPreferenceKey) != nil {
            standaloneKeepsHistory = preferences.bool(forKey: Self.standaloneHistoryPreferenceKey)
        }
    }

    /// Enables Voice Capture and initiates model preparation or background download
    /// as soon as asset availability finishes resolving.
    func enableAndDownloadIfMissing() {
        guard support, canChangeEnabled else { return }
        if !enabled {
            enabled = true
            preferences.set(true, forKey: Self.preferenceKey)
            refreshShortcut()
            onRefreshGlobalModifiers?()
            checkSetup(prepare: true, downloadIfMissing: chosenReader == .recommended)
            if chosenReader == .light { languages.addForLight() }
            return
        }
        if chosenReader == .light {
            languages.addForLight()
            return
        }
        switch setup {
        case .installed:
            prepareModel()
        case .missing:
            downloadModel()
        case .downloadFailed, .failed, .lowDiskSpace:
            if speech.assetsAvailable() {
                prepareModel()
            } else {
                downloadModel()
            }
        case .unchecked:
            checkSetup(prepare: true, downloadIfMissing: true)
        default:
            break
        }
    }

    func checkSetup(prepare: Bool = false, downloadIfMissing: Bool = false) {
        if downloadIfMissing {
            shouldDownloadAfterCheck = true
        }
        guard enabled, setupTask == nil else { return }
        let speech = self.speech
        setupTask = Task(priority: .utility) {
            let (available, installed) = await Task.detached(priority: .utility) {
                (speech.assetsAvailable(), speech.hasInstalledAssets())
            }.value
            guard !Task.isCancelled else { return }
            let downloadPending = shouldDownloadAfterCheck
            shouldDownloadAfterCheck = false
            setupTask = nil
            canRemoveInstalledModel = installed
            setup = available ? .installed : .missing
            if available, prepare, chosenReader == .recommended {
                prepareModel()
            } else if !available, downloadPending {
                downloadModel()
            }
        }
    }

    // MARK: The accurate or the light model

    /// The model that reads Voice now: the chosen one, or the other while the chosen one is not ready.
    var reader: VoiceReader {
        isUsable(chosenReader) || !isUsable(chosenReader.other) ? chosenReader : chosenReader.other
    }

    private func isUsable(_ reader: VoiceReader) -> Bool {
        guard reader == .recommended else { return languages.isLightReady }
        return switch setup {
        // Until it is looked at, the usual case is that it is here.
        case .unchecked: true
        case .installed, .preparing: !isPreparingFirstTime
        case .missing, .importing, .downloading, .downloadFailed, .failed, .lowDiskSpace: false
        }
    }

    func isReady(_ reader: VoiceReader) -> Bool {
        reader == .light ? languages.isLightReady : hasSpeechModel
    }

    /// Downloads the model when it is not here. The other one keeps reading until this one is ready.
    /// With Voice off it is only remembered: nothing is downloaded before the person turns Voice on.
    func choose(_ new: VoiceReader) {
        guard support, phase == .idle else { return }
        if new != chosenReader {
            setChosenReader(new)
            if new == .light { shouldDownloadAfterCheck = false }
            if new == .light, setup == .installed { releaseModelWhenSafe() }
        }
        guard enabled else { return }
        if new == .light {
            languages.addForLight()
        } else if setup == .unchecked {
            checkSetup(prepare: true, downloadIfMissing: true)
        } else if speech.assetsAvailable() {
            prepareModel()
        } else if !isFetchingModel {
            downloadModel()
        }
    }

    /// Tries again to get a model ready, without choosing it.
    func retry(_ reader: VoiceReader) {
        if reader == .light { languages.addForLight() }
        else if !enabled { enableAndDownloadIfMissing() }
        else if speech.assetsAvailable() { prepareModel() }
        else { downloadModel() }
    }

    /// The accurate model is not ready yet, or could not arrive: the light one can read until then.
    var canUseLightMeanwhile: Bool {
        guard enabled, chosenReader == .recommended, VoiceLanguage.notRead() == nil else { return false }
        return switch setup {
        case .downloading, .downloadFailed, .failed, .lowDiskSpace: true
        case .preparing: isPreparingFirstTime
        case .unchecked, .missing, .importing, .installed: false
        }
    }

    private func setChosenReader(_ new: VoiceReader) {
        chosenReader = new
        preferences.set(new.rawValue, forKey: Self.readerPreferenceKey)
    }

    private func lightModelArrived() {
        guard enabled, reader == .light, !hasSpeechModel else { return }
        owesReadyNotice = true
        noticeReadyModel()
    }

    func cancelDownload(of reader: VoiceReader) {
        if reader == .light { languages.cancel() } else { cancelModelDownload() }
        if chosenReader == reader, isReady(reader.other) { setChosenReader(reader.other) }
    }

    /// Removes one of the two. With the other one here, it takes over.
    func remove(_ reader: VoiceReader) {
        guard enabled, phase == .idle else { return }
        if reader == .light {
            languages.removeLight(keepingAdded: hasSpeechModel)
            if chosenReader == .light, hasSpeechModel { choose(.recommended) }
        } else {
            removeInstalledModel()
        }
    }

    /// Meetings need the model with Voice off.
    var hasSpeechModel: Bool { setup == .installed || speech.assetsAvailable() }
    var speechModelBytes: Int64 { speech.downloadSizeBytes() }

    func downloadModel(forMeeting: Bool = false) {
        startDownload(forMeeting: forMeeting, attempt: 0, from: 0)
    }

    private func startDownload(forMeeting: Bool, attempt: Int, from start: Int64) {
        guard enabled || forMeeting, setupTask == nil, phase == .idle else { return }
        forgetDownload()
        setup = .downloading(downloaded: start, total: speech.downloadSizeBytes())
        setupTask = Task {
            do {
                try await speech.download { [weak self] downloaded, totalBytes in
                    Task { @MainActor [weak self] in
                        guard let self, case .downloading = self.setup else { return }
                        self.downloadPace.record(downloaded)
                        self.setup = .downloading(downloaded: downloaded, total: totalBytes)
                    }
                }
                try Task.checkCancellation()
                setupTask = nil
                canRemoveInstalledModel = speech.hasInstalledAssets()
                // With the light model here, Voice was ready before.
                owesReadyNotice = enabled && !languages.isLightReady
                isPreparingFirstTime = true
                setup = .installed
                prepareModel()
                if setup == .installed { noticeReadyModel() }
            } catch is CancellationError {
                guard !Task.isCancelled else { return }
                setupTask = nil
                setup = .missing
            } catch let error as URLError where error.code == .cancelled {
                guard !Task.isCancelled else { return }
                setupTask = nil
                setup = .missing
            } catch {
                guard !Task.isCancelled else { return }
                setupTask = nil
                var reached = start
                if case .downloading(let downloaded, _) = setup { reached = downloaded }
                let next = reached > start ? 1 : attempt + 1
                let problem = VoiceModelProblem(downloadError: error)
                guard problem == .connection, next <= VoiceModelNetwork.maximumAttempts else {
                    fail(problem == .connection ? .download : problem)
                    return
                }
                fail(.connection)
                resumeDownload(forMeeting: forMeeting, attempt: next, from: reached)
            }
        }
    }

    /// The person already asked for this download, so a dropped connection does not need them again.
    private func resumeDownload(forMeeting: Bool, attempt: Int, from start: Int64) {
        let waitForNetwork = speech.waitForNetwork
        downloadResume = Task { [weak self] in
            await waitForNetwork(attempt)
            while let self, !Task.isCancelled, self.phase != .idle || self.setupTask != nil {
                try? await Task.sleep(for: .milliseconds(500))
            }
            guard !Task.isCancelled, let self, self.modelProblem == .connection else { return }
            self.startDownload(forMeeting: forMeeting, attempt: attempt, from: start)
        }
    }

    private func forgetDownload() {
        downloadResume?.cancel()
        downloadResume = nil
        downloadPace = VoiceDownloadPace()
        owesReadyNotice = false
        readyNotice?.cancel()
        readyNotice = nil
    }

    private func fail(_ problem: VoiceModelProblem) {
        modelProblem = problem
        setup = problem.setup
    }

    /// Waits out a recording or a meeting: news about the model is never worth interrupting one.
    private func noticeReadyModel() {
        guard owesReadyNotice, readyNotice == nil else { return }
        readyNotice = Task { [weak self] in
            while let self, !Task.isCancelled,
                  self.phase != .idle || self.isMeetingActive() || self.presentWindows && NotchSurfaceController.shared.isVisible {
                try? await Task.sleep(for: .milliseconds(500))
            }
            guard !Task.isCancelled, let self else { return }
            self.readyNotice = nil
            guard self.owesReadyNotice else { return }
            self.owesReadyNotice = false
            self.onModelReady()
        }
    }

    /// Downloading, or waiting for the connection to come back to go on.
    var isFetchingModel: Bool {
        if case .downloading = setup { return true }
        return modelProblem == .connection
    }

    func cancelModelDownload() {
        guard isFetchingModel else { return }
        forgetDownload()
        setupTask?.cancel()
        setupTask = nil
        setup = .missing
    }

    func removeInstalledModel() {
        guard !isMeetingActive(), enabled, phase == .idle, setupTask == nil, speech.hasInstalledAssets() else { return }
        forgetDownload()
        let speech = self.speech
        setupTask = Task {
            await speech.release()
            do {
                try await Task.detached(priority: .utility) {
                    try speech.removeInstalled()
                }.value
                guard !Task.isCancelled else { return }
                setupTask = nil
                canRemoveInstalledModel = false
                setup = .missing
                if languages.isLightReady, !speech.assetsAvailable() { setChosenReader(.light) }
            } catch {
                guard !Task.isCancelled else { return }
                setupTask = nil
                canRemoveInstalledModel = speech.hasInstalledAssets()
                setup = canRemoveInstalledModel ? .installed : .missing
            }
        }
    }

    func importModel(from folder: URL) {
        guard enabled, setupTask == nil, phase == .idle else { return }
        forgetDownload()
        let install = Task.detached(priority: .userInitiated) { try VoiceModelAssets.install(from: folder) }
        setup = .importing
        setupTask = Task {
            do {
                try await withTaskCancellationHandler {
                    try await install.value
                } onCancel: { install.cancel() }
                try Task.checkCancellation()
                setupTask = nil
                canRemoveInstalledModel = speech.hasInstalledAssets()
                isPreparingFirstTime = true
                setup = .installed
                prepareModel()
            } catch {
                guard !Task.isCancelled else { return }
                setupTask = nil
                fail(VoiceModelProblem(importError: error))
            }
        }
    }

    func prepareModel() {
        guard enabled, setupTask == nil, phase == .idle || phase == .listening else { return }
        reprepareTask?.cancel()
        reprepareTask = nil
        releasedForResourceConstraint = false
        observeResources()
        setup = .preparing
        setupTask = Task(priority: .utility) {
            do {
                try await speech.prepare()
                try Task.checkCancellation()
                setup = .installed
                isPreparingFirstTime = false
                noticeReadyModel()
                modelUpkeep.modelLoaded()
            } catch is CancellationError {
                guard !Task.isCancelled else { return }
                setup = .installed
                isPreparingFirstTime = false
            } catch {
                guard !Task.isCancelled else { return }
                isPreparingFirstTime = false
                fail(VoiceModelProblem(prepareError: error))
            }
            setupTask = nil
        }
    }

    private func observeResources() {
        guard presentWindows, pressure == nil else { return }
        let pressure = DispatchSource.makeMemoryPressureSource(eventMask: [.normal, .warning, .critical], queue: .main)
        pressure.setEventHandler { [weak self, weak pressure] in
            guard let pressure else { return }
            let data = pressure.data
            Task { @MainActor in
                guard let self else { return }
                if data.contains(.warning) || data.contains(.critical) {
                    self.handleResourceConstraint()
                } else if data.contains(.normal) {
                    self.scheduleReprepareAfterConstraint(delay: .seconds(2))
                }
            }
        }
        self.pressure = pressure
        pressure.activate()
        sleepObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.willSleepNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                if self.phase == .checking { self.cancel() }
                else { self.interruptInput(.sleep) }
                self.handleResourceConstraint()
            }
        }
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.scheduleReprepareAfterConstraint(delay: .milliseconds(1500))
            }
        }
        // The microphone never stays open behind a locked screen or another person's session.
        screenLockObserver = ScreenLockObserver { [weak self] isLocked in
            if isLocked { self?.handleSessionLocked() }
        }
        sessionObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.sessionDidResignActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.handleSessionLocked() }
        }
    }

    /// Closes the microphone and transcribes what was said. A dictation then waits as
    /// "Text ready" instead of going to whatever has focus by then.
    func handleSessionLocked() {
        switch phase {
        case .checking, .starting:
            cancel()
        case .listening:
            holdsNextDelivery = true
            finish(interruption: .none, quietIfSilent: true)
        case .finishing, .waitingForModel, .transcribing:
            holdsNextDelivery = true
        default:
            break
        }
    }

    func handleResourceConstraint() {
        // Under memory pressure or going to sleep, a long recording keeps what was already read: letting
        // it go would mean reading all of it at once at Stop, which takes far more.
        if buffer.map(Self.isLong) != true { stopLivePreview(endingSession: true) }
        reprepareTask?.cancel()
        reprepareTask = nil
        releasedForResourceConstraint = true
        releaseModelWhenSafe()
    }

    func scheduleReprepareAfterConstraint(delay: Duration = .seconds(2)) {
        guard enabled, releasedForResourceConstraint, reprepareTask == nil else { return }
        reprepareTask = Task {
            do { try await Task.sleep(for: delay) } catch { return }
            reprepareTask = nil
            guard enabled, releasedForResourceConstraint, phase == .idle, setup == .installed, chosenReader == .recommended else { return }
            prepareModel()
        }
    }

    func releaseModelWhenSafe() {
        switch phase {
        case .checking, .starting, .listening, .finishing, .waitingForModel, .transcribing:
            releaseAfterCapture = true
        default:
            releaseAfterCapture = false
            Task { await speech.release() }
        }
    }

    func activate(intent: VoiceCaptureIntent? = nil, fromShortcut: Bool = false) {
        guard support else { return }
        refreshAccessibilityStatus()
        guard enabled else {
            if !fromShortcut { SettingsNavigation.revealVoiceCapture() }
            return
        }
        if fromShortcut {
            let now = ContinuousClock.now
            if let lastActivation, lastActivation.duration(to: now) < .milliseconds(180) { return }
            lastActivation = now
        }
        let resolvedIntent = intent ?? legacyDefaultIntent ?? .scratchpad
        switch phase {
        case .idle:
            activeIntent = resolvedIntent
            begin()
        case .issue(.permission) where fromShortcut && needsMicrophoneAccess:
            if presentWindows { windows.showStatus() }
        case .issue:
            recover()
        case .listening:
            finish()
        case .ready:
            if resolvedIntent == .dictate {
                dismiss()
                activeIntent = .dictate
                begin()
            } else {
                transition(.opening)
                operation = Task { await openSavedScratch() }
            }
        case .checking where resolvedIntent == activeIntent,
             .starting where resolvedIntent == activeIntent:
            cancel()
        case .copiedFallback where holdsUnsavedText:
            // Starting over would drop the only copy of the last dictation.
            if presentWindows {
                windows.showStatus()
                windows.announce(phase)
            }
        case .copied, .inserted, .insertedAndCopied, .copiedFallback:
            dismiss()
            activeIntent = resolvedIntent
            begin()
        case .finishing, .waitingForModel, .transcribing:
            // Nothing is being recorded: on a slow Mac someone could start talking without noticing.
            guard fromShortcut, !isStillReading else { return }
            isStillReading = true
            if presentWindows { windows.announceStillReading() }
        default:
            break
        }
    }

    // MARK: Push-to-talk

    /// A Voice shortcut went down. Behaves exactly like a tap (start, or
    /// finish when already recording) and remembers a press that started a
    /// capture, so holding it past `VoiceShortcutHold.threshold` finishes on
    /// release instead.
    func shortcutPressed(intent: VoiceCaptureIntent, at instant: ContinuousClock.Instant = .now) {
        let previous = (id, phase)
        activate(intent: intent, fromShortcut: true)
        if let id, id != previous.0, phase == .checking || phase == .starting {
            shortcutHold.pressed(owner: id, at: instant)
        } else if id != previous.0 || phase != previous.1 {
            shortcutHold.reset()
        }
        // Otherwise the press was a debounced duplicate (Carbon and the panel
        // can both see one chord); keep the hold it belongs to.
    }

    /// The Voice shortcut was released: finishes a capture held while
    /// listening, and leaves a tapped capture, or one whose microphone had not
    /// opened yet, recording until the next press.
    func shortcutReleased(at now: ContinuousClock.Instant = .now) {
        guard shortcutHold.isPressed else { return }
        switch shortcutHold.released(owner: id, state: holdCaptureState, at: now) {
        case .finish: finish(interruption: .none, quietIfSilent: true)
        case .discard: cancel()
        case .none: break
        }
    }

    /// Push-to-talk events from a modifier-only Voice trigger.
    func handleModifierHold(_ event: ModifierHoldEvent, intent: VoiceCaptureIntent) {
        switch event {
        case let .began(pressedAt):
            shortcutPressed(intent: intent, at: pressedAt)
        case .ended:
            shortcutReleased()
        case .interrupted:
            guard shortcutHold.isPressed else { return }
            switch shortcutHold.interrupted(owner: id, state: holdCaptureState, at: .now) {
            case .finish: finish(interruption: .none, quietIfSilent: true)
            case .discard: cancel()
            case .none: break
            }
        case .cancelled:
            guard shortcutHold.isPressed else { return }
            shortcutHold.reset()
            requestCancel(fromEscape: true)
        }
    }

    private var holdCaptureState: VoiceShortcutHold.CaptureState {
        switch phase {
        // Waiting on the first microphone prompt is not an accidental hold.
        case .checking where awaitingMicrophonePermission: .other
        case .checking, .starting: .preparing
        case .listening: .recording
        default: .other
        }
    }

    private func showStatus() {
        #if DEBUG
        onShowStatus?()
        #endif
        if presentWindows { windows.showStatus() }
    }

    private func begin() {
        guard repository != nil, setup != .importing else { return }
        refreshAccessibilityStatus()
        resetInput()
        interruptionReason = .none
        timeLimitWarningSeconds = nil
        lastFallbackReason = nil
        fallbackNeedsCopy = false
        pendingClipboardTranscript = nil
        initialPasteboardChangeCount = pasteboard.changeCount
        announcedTimeLimitWarning = false
        let token = UUID()
        id = token
        if presentWindows, windows.hasBlockingSheet {
            windows.showStatus()
            transition(.issue(.blocked))
            return
        }
        activatedAt = .now
        if activeIntent == .dictate && isSecureFieldOrInputActive() {
            showStatus()
            transition(.issue(.secureInputBlocked))
            return
        }
        transition(.checking)
        observeResources()

        // The capsule takes 12–17 ms to build, and up to 200 the first time, so the
        // microphone starts first and the capsule is drawn while it opens.
        operation = Task {
            var reader = self.reader
            var available = await isAvailable(reader)
            guard owns(token) else { return }
            if !available {
                if reader == .light { languages.refresh() }
                else if case .downloading = setup { } else if !setup.isProblem { setup = .missing }
                if self.reader != reader {
                    reader = self.reader
                    available = await isAvailable(reader)
                    guard owns(token) else { return }
                }
            }
            guard available else {
                showStatus()
                transition(.issue(.speechModelNeeded))
                return
            }

            switch input.authorization() {
            case .authorized: break
            case .notDetermined:
                awaitingMicrophonePermission = true
                showStatus()
                let granted = await input.requestAccess()
                guard owns(token) else { return }
                if presentWindows { windows.restorePreviousApplicationAfterPermission() }
                awaitingMicrophonePermission = false
                guard granted else {
                    transition(.issue(.permission))
                    return
                }
                if presentWindows && activeIntent == .dictate && dictationDelivery == .insertAtCursor {
                    do { try await Task.sleep(for: .milliseconds(160)) } catch { return }
                    guard owns(token) else { return }
                    if isSecureFieldOrInputActive() {
                        transition(.issue(.secureInputBlocked))
                        return
                    }
                }
            default:
                showStatus()
                transition(.issue(.permission))
                return
            }
            transition(.starting)
            let input = self.input
            async let opening = input.start(token) { [weak self] in
                Task { @MainActor in
                    guard self?.id == token else { return }
                    self?.interruptInput()
                }
            }
            showStatus()
            do {
                let audio = try await opening
                guard owns(token) else { await input.stop(token); return }
                buffer = audio
                monitor(audio, owner: token, reader: reader)
                // Mic readiness takes priority over a cold encoder specialization;
                // once open, re-warm expired Core ML models while the user speaks. The user is
                // waiting on this load: at .utility, a few reloads on battery took 1.4–4 s and
                // were still running at Stop (Experiments/VoiceCapture/Round8).
                let speech = self.speech
                let warm = reader == .light ? speech.light.warm : speech.warmIfNeeded
                Task(priority: .userInitiated) { await warm() }
                if activeIntent == .dictate { await VoiceTextInsertion.warmTextFitting() }
            } catch {
                if owns(token) {
                    await input.stop(token)
                    if owns(token) { transition(.issue(.microphone)) }
                }
            }
        }
    }

    private func isAvailable(_ reader: VoiceReader) async -> Bool {
        await Task.detached(operation: reader == .light ? speech.light.isReady : speech.assetsAvailable).value
    }

    private func monitor(_ audio: MicBuffer, owner token: UUID, reader: VoiceReader) {
        let started = ContinuousClock.now
        meter = Task {
            while owns(token) {
                let state = audio.status()
                if phase == .starting, state.first != nil {
                    if let activatedAt {
                        Self.logger.debug("Shortcut to microphone: \(Self.ms(activatedAt), privacy: .public) ms")
                    }
                    recordingStartedAt = .now
                    recordingElapsedSeconds = 0
                    transition(.listening)
                    if reader == .light {
                        followWithLight(audio, owner: token)
                    } else {
                        prepareModel()
                        startLivePreview(audio, owner: token)
                    }
                }
                if phase == .starting, started.duration(to: .now) > .seconds(5.5) {
                    interruptInput()
                    return
                }
                if phase == .listening {
                    inputLevel.update(state.rms)
                    if let recordingStartedAt {
                        let elapsed = Int((recordingStartedAt.duration(to: .now) / .seconds(1)).rounded(.towardZero))
                        if elapsed != recordingElapsedSeconds {
                            recordingElapsedSeconds = elapsed
                        }
                    }
                    if state.remainingSeconds <= 15 && state.remainingSeconds > 0 {
                        let remaining = max(1, Int(ceil(state.remainingSeconds)))
                        if timeLimitWarningSeconds != remaining {
                            timeLimitWarningSeconds = remaining
                        }
                        if !announcedTimeLimitWarning {
                            announcedTimeLimitWarning = true
                            if presentWindows { windows.announceTimeLimitWarning(seconds: remaining) }
                        }
                    } else if timeLimitWarningSeconds != nil {
                        timeLimitWarningSeconds = nil
                    }
                    let notice: MicrophoneNotice? = if state.isSwitching {
                        .switching
                    } else if state.deadSeconds >= MicrophoneNotice.deadAfterSeconds
                        || state.last.map({ $0.duration(to: .now) > MicrophoneNotice.quietAfter }) == true {
                        .noSound(microphone: audio.microphoneName)
                    } else {
                        nil
                    }
                    if notice != microphoneNotice {
                        microphoneNotice = notice
                        if let notice, presentWindows { windows.announce(notice) }
                    }
                    if state.full {
                        finish(interruption: .timeLimit)
                        return
                    }
                    // Read again: the work above may have taken long on a busy Mac.
                    if let last = audio.status().last, last.duration(to: .now) > MicrophoneNotice.givenUpAfter {
                        finish(interruption: state.isSwitching ? .hardwareInterrupted : .inputSilence)
                        return
                    }
                }
                do { try await Task.sleep(for: .milliseconds(32)) } catch { return }
            }
        }
    }

    /// Whether the recorder shows live words at all: its settings offer them everywhere but in the
    /// minimal capsule. VoiceOver reads the same words, so it misses nothing when they are hidden.
    private var showsLiveWords: Bool {
        recorderShowsWords && (recorderPosition == .top || recorderStyle == .full)
    }

    /// With no speech heard since the last read, the next one waits this long. It still comes: speech
    /// close to the noise of the room escapes `VoicePauseDetector`, but not always the model.
    nonisolated static let idleReadInterval: Duration = .seconds(2)

    /// The time between live reads. Hidden words need none, but a read also finishes the 15 s windows
    /// of a long recording, which Stop would otherwise have to do; pauses usually see to that sooner.
    nonisolated static func liveReadInterval(showsWords: Bool, isLowPower: Bool) -> Duration {
        guard showsWords else { return .seconds(10) }
        return isLowPower ? .milliseconds(1_500) : .milliseconds(500)
    }

    /// Previews run at most every `liveReadInterval`; a slow decode only delays the next one.
    /// 450 ms into a pause, the final decode runs in place of the next preview so Stop
    /// can commit it without waiting; previews then rest until speech resumes.
    /// If a preview fails or falls far behind, previews stop silently and Stop still
    /// commits the batch text.
    private func startLivePreview(_ audio: MicBuffer, owner token: UUID) {
        stopLivePreview(endingSession: true)
        liveSessionToken = token
        let speech = self.speech
        let task = Task { [weak self] in
            guard await speech.startLive(token) else { return }
            guard let self, self.owns(token) else {
                await speech.endLive(token)
                return
            }
            var spokenAt: ContinuousClock.Instant?
            /// 16 kHz samples recorded when the last read began.
            var readTo = 0
            // The first words are read at once when they are shown.
            var lastRead = ContinuousClock.now
            if self.showsLiveWords { lastRead = lastRead.advanced(by: .seconds(-2)) }
            while self.owns(token), self.phase == .listening {
                let tick = ContinuousClock.now
                let state = audio.pauseState()
                let decoded = self.pauseDecodedSpeechEnd.flatMap { $0.token == token ? $0.speechEnd : nil }
                let interval = Self.liveReadInterval(
                    showsWords: self.showsLiveWords, isLowPower: ProcessInfo.processInfo.isLowPowerModeEnabled
                )
                // The last word needs the pause after it to be read whole.
                let hasNewSpeech = state.speechEnd.map { $0 + VoicePauseReuse.decodeAfter > readTo } ?? false
                let raw: String
                if VoicePauseReuse.shouldDecode(state, decodedSpeechEnd: decoded), let end = state.speechEnd {
                    self.pauseDecodedSpeechEnd = (token, end)
                    guard let result = await speech.decodeLive(token, audio),
                          tick.duration(to: .now) < .seconds(2)
                    else { break }
                    raw = result.text
                } else if decoded == nil || decoded != state.speechEnd,
                          lastRead.duration(to: tick) >= (hasNewSpeech ? interval : max(interval, Self.idleReadInterval)) {
                    guard let text = await speech.previewLive(token, audio),
                          tick.duration(to: .now) < .seconds(2)
                    else { break }
                    raw = text
                } else {
                    do { try await Task.sleep(for: .milliseconds(40)) } catch { return }
                    continue
                }
                lastRead = tick
                readTo = state.analyzed
                guard self.owns(token), self.phase == .listening else { return }
                // Nothing is shown while a secure text field is active.
                let text = self.isSecureFieldOrInputActive() ? "" : Self.partialTail(raw)
                if text != self.livePartial { self.livePartial = text }
                if text.isEmpty || spokenAt.map({ $0.duration(to: .now) >= .seconds(5) }) ?? true {
                    spokenAt = text.isEmpty ? nil : .now
                    if text != self.livePartialAccessibilityValue { self.livePartialAccessibilityValue = text }
                }
                do { try await Task.sleep(for: .milliseconds(40)) } catch { return }
            }
            if self.livePreview?.token == token { self.clearLivePartial() }
            await self.keepReading(audio, owner: token)
        }
        livePreview = (token, task)
    }

    /// The light model reads each phrase once, soon after it is said: Stop has only the last one left to read.
    private func followWithLight(_ audio: MicBuffer, owner token: UUID) {
        stopLivePreview(endingSession: true)
        followedToken = token
        let follow = speech.light.follow
        let task = Task { [weak self] in
            while let self, self.owns(token), self.phase == .listening {
                do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
                guard self.owns(token), self.phase == .listening else { return }
                guard let raw = await follow(token, audio) else { break }
                guard self.owns(token), self.phase == .listening else { return }
                let text = self.isSecureFieldOrInputActive() ? "" : Self.partialTail(raw)
                if text != self.livePartial {
                    self.livePartial = text
                    self.livePartialAccessibilityValue = text
                }
            }
            if let self, self.livePreview?.token == token { self.clearLivePartial() }
        }
        livePreview = (token, task)
    }

    /// Past 5 minutes Stop cannot read a whole recording in a moment, so after the live words stop, on a
    /// slow read, its windows are still read, without showing them.
    private func keepReading(_ audio: MicBuffer, owner token: UUID) async {
        while owns(token), phase == .listening {
            do { try await Task.sleep(for: .seconds(10)) } catch { return }
            guard owns(token), phase == .listening else { return }
            if Self.isLong(audio), await speech.previewLive(token, audio) == nil { return }
        }
    }

    private static func isLong(_ audio: MicBuffer) -> Bool {
        audio.status().elapsedSeconds > MicBuffer.shortRecordingSeconds
    }

    private func stopLivePreview(endingSession: Bool) {
        if let preview = livePreview {
            livePreview = nil
            preview.task.cancel()
        }
        clearLivePartial()
        guard endingSession else { return }
        let speech = self.speech
        if let sessionToken = liveSessionToken {
            liveSessionToken = nil
            Task { await speech.endLive(sessionToken) }
        }
        if let followed = followedToken {
            followedToken = nil
            Task { await speech.light.forget(followed) }
        }
    }

    private func clearLivePartial() {
        if !livePartial.isEmpty { livePartial = "" }
        if !livePartialAccessibilityValue.isEmpty { livePartialAccessibilityValue = "" }
    }

    /// The last words of a raw preview, cleaned like the committed text. Only the
    /// tail is shown, so only the tail is cleaned.
    nonisolated static func partialTail(_ raw: String, limit: Int = 90) -> String {
        guard raw.count > limit else { return VoiceTranscriptSanitizer.clean(raw) }
        var tail = raw.suffix(limit)
        if let space = tail.firstIndex(where: \.isWhitespace) { tail = tail[space...] }
        let cleaned = VoiceTranscriptSanitizer.clean(String(tail))
        return cleaned.isEmpty ? "" : "…" + cleaned
    }

    private func interruptInput(_ reason: VoiceCaptureInterruptionReason = .hardwareInterrupted) {
        if phase == .listening || phase == .finishing {
            finish(interruption: reason)
        } else if phase == .starting, let token = id {
            operation?.cancel()
            meter?.cancel()
            transition(.stopping)
            operation = Task {
                await input.stop(token)
                guard owns(token) else { return }
                transition(.issue(.microphone))
            }
        }
    }

    func finish(interrupted: Bool = false) {
        finish(interruption: interrupted ? .hardwareInterrupted : .none)
    }

    private func finish(interruption: VoiceCaptureInterruptionReason, quietIfSilent: Bool = false) {
        let interrupted = interruption != .none
        let stoppedAt = ContinuousClock.now
        guard phase == .listening || (interrupted && phase == .finishing),
              let token = id, let buffer else { return }
        if !interrupted {
            clearCancelConfirmation()
        }
        timeLimitWarningSeconds = nil
        microphoneNotice = nil
        if let recordingStartedAt {
            recordedAudioDuration = max(recordedAudioDuration, recordingStartedAt.duration(to: .now))
        }
        let plan = liveSessionToken == token
            ? VoicePauseReuse.plan(
                buffer.pauseState(),
                decodedSpeechEnd: pauseDecodedSpeechEnd.flatMap { $0.token == token ? $0.speechEnd : nil },
                interrupted: interrupted)
            : .ordinary
        operation?.cancel()
        transition(.finishing)
        meter?.cancel()
        stopLivePreview(endingSession: false)
        inputLevel.update(0)
        let speech = self.speech
        // Decode what is recorded while the tail records; Stop keeps it only if the tail is silent.
        let tailDecode = plan == .decodeDuringTail ? Task { _ = await speech.decodeLive(token, buffer) } : nil
        operation = Task {
            while !interrupted, !stopTail.isOver(
                buffer.status(), buffer.pauseState(), stoppedAt: stoppedAt, isRead: plan == .skipTail
            ) {
                do { try await Task.sleep(for: .milliseconds(8)) } catch { return }
            }
            let ending = interrupted ? interruption : Self.interruption(in: buffer.status(), stoppedAt: stoppedAt)
            await input.stop(token)
            guard owns(token) else { return }
            let audio = buffer.audio()
            self.buffer = nil
            recordedAudioDuration = max(recordedAudioDuration, .seconds(audio.activitySeconds))
            interruptionReason = ending
            // Only digital silence is settled here. Speech can be quieter than any fixed level,
            // so whether words were said is for the model to tell.
            guard audio.peak > MicBuffer.noSignal else {
                stopLivePreview(endingSession: true)
                nothingHeard(quietly: quietIfSilent)
                return
            }
            await tailDecode?.value
            guard owns(token) else { return }
            let reuse = plan == .ordinary ? nil : VoicePauseReuse.requiredCount(buffer.pauseState())
            transcribe(audio, owner: token, reusingDecodeCovering: reuse, quietIfSilent: quietIfSilent)
        }
    }

    /// What Stop has to say about sound said before it that never arrived.
    static func interruption(in status: MicBuffer.Status, stoppedAt: ContinuousClock.Instant) -> VoiceCaptureInterruptionReason {
        if status.isSwitching { return .hardwareInterrupted }
        guard !status.full, let heardUntil = status.heardUntil else { return .none }
        return heardUntil.duration(to: stoppedAt) > .milliseconds(500) ? .inputSilence : .none
    }

    /// The recording holds no words. A short push-to-talk hold with nothing said is not worth an error.
    private func nothingHeard(quietly: Bool) {
        clearCancelConfirmation()
        switch interruptionReason {
        case .none where quietly && recordedAudioDuration < .seconds(3): dismiss()
        case .none, .timeLimit, .sleep:
            showStatus()
            transition(.issue(.noSpeech))
        case .inputSilence, .hardwareInterrupted:
            showStatus()
            transition(.issue(.microphone))
        }
    }

    /// `minimumCount`: commit the decode made at the pause when it covers at least that
    /// many 16 kHz samples; otherwise, or when nil, decode the recording as usual.
    private func transcribe(
        _ audio: VoiceAudio, owner token: UUID, reusingDecodeCovering minimumCount: Int? = nil, quietIfSilent: Bool = false
    ) {
        // What read along finishes, even if the other model became ready meanwhile. Retry starts over.
        let isLight = liveSessionToken != token && (followedToken == token || reader == .light)
        // `speech.transcribe` takes ownership of the live session for this recording.
        if liveSessionToken == token { liveSessionToken = nil }
        let attempt = UUID()
        decodeID = attempt
        retryAudio = audio
        canRetryAudio = false
        recordedAudioDuration = max(recordedAudioDuration, .seconds(audio.activitySeconds))
        transition(.finishing)
        let start = ContinuousClock.now
        slowPreparation = Task {
            do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
            guard owns(token), decodeID == attempt else { return }
            transition(.waitingForModel)
        }
        armDeadline(modelTimeout, owner: token, attempt: attempt, issue: .modelTimeout)
        operation = Task {
            do {
                var reading: VoiceReading
                var needsAddedLanguage = true
                if isLight, let text = try await readWithLight(audio, owner: token, attempt: attempt, quietIfSilent: quietIfSilent) {
                    reading = VoiceReading(text)
                    needsAddedLanguage = false
                } else if let minimumCount, let kept = await speech.commitLive(token, audio, minimumCount) {
                    reading = kept
                } else {
                    reading = try await speech.transcribe(audio) { [weak self] in
                        await self?.modelIsWorking(owner: token, attempt: attempt)
                    }
                }
                guard owns(token), decodeID == attempt else { return }
                // The words are here. What follows has its own time limit and gives them back if it fails.
                clearDecodeTimers()
                if needsAddedLanguage {
                    reading = await speech.inAddedLanguage(reading, audio)
                    guard owns(token) else { return }
                }
                releaseAudio()
                var text = VoiceTranscriptSanitizer.clean(reading.text)
                if let glossary {
                    let isDictionaryWord = VoiceGlossary.dictionaryLookup(for: text)
                    let cleaned = text
                    text = await Task.detached(priority: .userInitiated) {
                        glossary.correct(cleaned, heard: reading.words, isDictionaryWord: isDictionaryWord)
                    }.value
                    // Decode timers are already cleared; a cancel during correction drops the token.
                    guard owns(token) else { return }
                }
                text = VoiceAddresses.format(text)
                guard text.contains(where: { $0.isLetter || $0.isNumber }) else {
                    nothingHeard(quietly: quietIfSilent)
                    return
                }
                pendingTranscript = text
                Self.logger.debug("Finish to transcript: \(Self.ms(start), privacy: .public) ms")
                if isConfirmingCancel {
                    // Hold delivery until the user decides whether to Keep or Discard.
                    pendingConfirmedDelivery = (text, token)
                    return
                }
                await deliverTranscript(text, owner: token)
            } catch {
                // A cancel before the reading took the live session over would keep the model loaded.
                await speech.endLive(token)
                guard owns(token), decodeID == attempt else { return }
                clearCancelConfirmation()
                let issue: Issue = switch error as? VoiceModel.PreparationError {
                case .lowDiskSpace: .lowDiskSpace
                case .unavailable: .modelUnavailable
                case nil: .transcription
                }
                transcriptionFailed(token, issue: issue)
            }
        }
    }

    /// Nil when the light model failed, or heard no words in a recording meant to have some, and the accurate
    /// one is here to read it.
    private func readWithLight(
        _ audio: VoiceAudio, owner token: UUID, attempt: UUID, quietIfSilent: Bool
    ) async throws -> String? {
        followedToken = nil
        let isAlone = await !isAvailable(.recommended)
        do {
            let text = try await speech.light.read(token, audio, isAlone) { [weak self] in
                await self?.modelIsWorking(owner: token, attempt: attempt)
            }
            guard text.isEmpty, !quietIfSilent, !isAlone else { return text }
        } catch {
            guard !Task.isCancelled, !isAlone else { throw error }
        }
        // It may have to load first.
        if owns(token), decodeID == attempt { armDeadline(modelTimeout, owner: token, attempt: attempt, issue: .modelTimeout) }
        return nil
    }

    /// The model has loaded, or has read one more piece. Only silence from it counts as stuck, so a slow
    /// Mac may take as long as it needs.
    private func modelIsWorking(owner token: UUID, attempt: UUID) {
        guard owns(token), decodeID == attempt else { return }
        slowPreparation?.cancel()
        slowPreparation = nil
        if reader == .recommended, setup == .failed || setup == .lowDiskSpace { setup = .installed }
        if phase != .transcribing { transition(.transcribing) }
        armDeadline(readingTimeout, owner: token, attempt: attempt, issue: .transcription)
    }

    private func armDeadline(_ duration: Duration, owner token: UUID, attempt: UUID, issue: Issue) {
        watchdog?.cancel()
        watchdog = Task {
            // Time asleep does not count.
            do { try await Task.sleep(for: duration, clock: .suspending) } catch { return }
            guard owns(token), decodeID == attempt else { return }
            operation?.cancel()
            transcriptionFailed(token, issue: issue)
        }
    }

    private func transcriptionFailed(_ token: UUID, issue: Issue) {
        clearDecodeTimers()
        canRetryAudio = retryAudio != nil
        // What was said is not dropped on a timer: it waits for Retry or for the person to discard it.
        transition(.issue(issue))
    }

    func recover() {
        guard case .issue = phase, let token = id else { return }
        if phase == .issue(.secureInputBlocked) {
            dismiss()
            return
        }
        if needsMicrophoneAccess {
            openMicrophoneSettings()
            return
        }
        if phase == .issue(.persistence), pendingTranscript != nil {
            transition(.saving)
            operation = Task { await saveAndOpenScratch() }
        } else if let retryAudio {
            transcribe(retryAudio, owner: token)
        } else {
            begin()
        }
    }

    /// Checks system-wide Secure Input and any active in-app `NSSecureTextField`.
    private func isSecureFieldOrInputActive() -> Bool {
        if VoiceTextInsertion.secureInputActive { return true }
        guard isCurrentAppFrontmost(), let responder = NSApp.keyWindow?.firstResponder else { return false }
        let owner = (responder as? NSTextView)?.delegate as? NSTextField ?? responder
        return owner is NSSecureTextField || NSStringFromClass(type(of: responder)) == "NSSecureTextView"
    }

    /// Nothing was copied since the recording began.
    private var isClipboardUntouched: Bool {
        VoiceTextInsertion.isUntouched(pasteboard, since: initialPasteboardChangeCount)
    }

    /// Deliver a finished transcript according to `activeIntent` and `dictationDelivery`.
    /// Delivers to whichever editable field is focused now; never steals focus or
    /// opens a Scratchpad window in `.dictate` mode.
    private func deliverTranscript(_ text: String, owner token: UUID) async {
        guard owns(token) else { return }
        switch activeIntent {
        case .scratchpad:
            await saveAndOpenScratch(owner: token)
        case .dictate:
            // The previous dictation may still be putting the clipboard back.
            await VoiceTextInsertion.clipboardRestored()
            guard owns(token) else { return }
            refreshAccessibilityStatus()
            pendingTranscript = nil
            lastFallbackReason = nil
            if holdsNextDelivery {
                holdPrivately(text, reason: .noTargetApplication)
                return
            }
            switch dictationDelivery {
            case .clipboard:
                if !isClipboardUntouched {
                    holdClipboardTranscript(text, reason: .deliveryUnconfirmed)
                } else {
                    VoiceTextInsertion.copy(text, to: pasteboard)
                    showDelivered(.copied)
                }
            case .insertAtCursor:
                let frontmostIsRasc = isCurrentAppFrontmost()
                let app = frontmostIsRasc ? nil : currentTargetApplication()
                if isSecureFieldOrInputActive() {
                    holdPrivately(text, reason: .secureInput)
                    return
                }
                if insertInCurrentApp(text, NSApp.keyWindow, NSApp.keyWindow?.firstResponder) {
                    commitInsertion(text, owner: token)
                } else if frontmostIsRasc {
                    // Rasc is frontmost with no editable field in focus; never leak into a background app.
                    copyFallback(text, reason: .noFocusedTextField)
                } else if let deliverExternalText {
                    let clipboardUntouched = isClipboardUntouched
                    guard let result = await deliverExternalText(
                        text,
                        app,
                        pasteboard,
                        dictationAlsoCopiesToClipboard,
                        initialPasteboardChangeCount
                    ), owns(token) else { return }
                    guard applyExternalDeliveryResult(result, text: text, clipboardUntouched: clipboardUntouched, owner: token) else { return }
                } else if let insertText {
                    let stagingPasteboard = NSPasteboard.withUniqueName()
                    defer { stagingPasteboard.releaseGlobally() }
                    let result = insertText(text, app, stagingPasteboard)
                    guard applyLegacyExternalDeliveryResult(result, text: text, owner: token) else { return }
                } else {
                    let clipboardUntouched = isClipboardUntouched
                    guard let result = await VoiceTextInsertion.deliver(
                        text,
                        target: app,
                        pasteboard: pasteboard,
                        alsoCopyToClipboard: dictationAlsoCopiesToClipboard,
                        initialPasteboardChangeCount: initialPasteboardChangeCount,
                        isTrusted: accessibilityTrusted
                    ), owns(token) else { return }
                    guard applyExternalDeliveryResult(result, text: text, clipboardUntouched: clipboardUntouched, owner: token) else { return }
                }
            }
            enqueueStandaloneHistoryIfNeeded(text)
        }
    }

    private func applyExternalDeliveryResult(
        _ result: VoiceTextInsertion.Result,
        text: String,
        clipboardUntouched: Bool,
        owner token: UUID
    ) -> Bool {
        guard owns(token) else { return false }
        switch result {
        case .inserted:
            showDelivered(.inserted)
            return true
        case .insertedAndCopied:
            showDelivered(.insertedAndCopied)
            return true
        case .copiedToClipboard(let reason):
            if clipboardUntouched, isClipboardUntouched { VoiceTextInsertion.copy(text, to: pasteboard) }
            // Something may have been copied while the delivery was under way.
            if clipboardUntouched, pasteboard.string(forType: .string) == text {
                lastFallbackReason = reason
                transition(.copiedFallback)
                if reason == .noAccessibilityPermission && presentWindows {
                    beginAccessibilityTrustWatch()
                }
                scheduleDeliveryDismiss(.copiedFallback, after: .seconds(4))
            } else {
                holdClipboardTranscript(text, reason: reason)
            }
            return true
        case .blockedBySecureInput:
            holdPrivately(text, reason: .secureInput)
            return false
        }
    }

    private func applyLegacyExternalDeliveryResult(
        _ result: VoiceTextInsertion.Result,
        text: String,
        owner token: UUID
    ) -> Bool {
        guard owns(token) else { return false }
        switch result {
        case .inserted:
            commitInsertion(text, owner: token)
            return true
        case .insertedAndCopied:
            showDelivered(.insertedAndCopied)
            return true
        case .copiedToClipboard(let reason):
            copyFallback(text, reason: reason)
            return true
        case .blockedBySecureInput:
            holdPrivately(text, reason: .secureInput)
            return false
        }
    }

    private func commitInsertion(_ text: String, owner token: UUID) {
        guard owns(token) else { return }
        if dictationAlsoCopiesToClipboard && isClipboardUntouched {
            VoiceTextInsertion.copy(text, to: pasteboard)
            showDelivered(.insertedAndCopied)
        } else {
            showDelivered(.inserted)
        }
    }

    /// Keep the transcript on the clipboard while briefly explaining the fallback.
    private func copyFallback(_ text: String, reason: VoiceTextInsertion.Reason) {
        guard isClipboardUntouched else {
            holdClipboardTranscript(text, reason: reason)
            return
        }
        VoiceTextInsertion.copy(text, to: pasteboard)
        lastFallbackReason = reason
        transition(.copiedFallback)
        if reason == .noAccessibilityPermission && presentWindows {
            beginAccessibilityTrustWatch()
        }
        scheduleDeliveryDismiss(.copiedFallback, after: .seconds(4))
    }

    private func holdClipboardTranscript(_ text: String, reason: VoiceTextInsertion.Reason, isOnlyCopy: Bool? = nil) {
        pendingClipboardTranscript = text
        heldTranscriptIsOnlyCopy = isOnlyCopy ?? !standaloneKeepsHistory
        fallbackNeedsCopy = true
        lastFallbackReason = reason
        transition(.copiedFallback)
    }

    /// Secure Input or a locked screen: nothing is inserted, copied or saved, and the words are
    /// not shown. They wait in memory until the person copies or dismisses them.
    private func holdPrivately(_ text: String, reason: VoiceTextInsertion.Reason) {
        holdClipboardTranscript(text, reason: reason, isOnlyCopy: true)
    }

    func copyPendingClipboardTranscript() {
        guard let text = pendingClipboardTranscript else { return }
        guard VoiceTextInsertion.copy(text, to: pasteboard) else { return }
        pendingClipboardTranscript = nil
        fallbackNeedsCopy = false
        transition(.copied)
        scheduleDeliveryDismiss(.copied, after: .seconds(4))
    }

    /// Saves a copy in Rasc's local store only when the user asked for standalone history.
    private func enqueueStandaloneHistoryIfNeeded(_ text: String) {
        guard standaloneKeepsHistory, let repository else { return }
        let previous = standaloneHistoryTask
        standaloneHistoryTask = Task { [weak self] in
            await previous?.value
            do {
                _ = try await repository.createScratch(content: text, origin: .dictation)
                self?.onNotesChanged?()
            } catch {
                // Standalone history must never block delivery of the transcript.
                Self.logger.error("Standalone history save failed")
                if let self, self.pendingClipboardTranscript == text { self.heldTranscriptIsOnlyCopy = true }
            }
        }
    }

    private func currentTargetApplication() -> NSRunningApplication? {
        let frontmost = frontmostApplicationProvider().flatMap { $0 == .current ? nil : $0 }
        if let systemFocused = systemFocusedApplicationProvider(frontmost), systemFocused != .current {
            return systemFocused
        }
        return frontmost
    }

    /// A result that needs nothing more from the person, unless part of what was said may be missing.
    private func showDelivered(_ phase: Phase) {
        transition(phase)
        scheduleDeliveryDismiss(phase, after: interruptionReason.savedTitle == nil ? .milliseconds(1400) : .seconds(4))
    }

    private func scheduleDeliveryDismiss(_ phase: Phase, after delay: Duration) {
        deliveryDismissTask?.cancel()
        deliveryDismissTask = Task { [weak self] in
            do { try await Task.sleep(for: delay) } catch { return }
            guard let self, self.phase == phase else { return }
            self.dismiss()
        }
    }

    private func saveAndOpenScratch(owner token: UUID? = nil) async {
        if let token { guard owns(token) else { return } }
        guard let repository, let transcript = pendingTranscript else { return }
        if phase != .saving { transition(.saving) }
        do {
            capturedScratchID = try await repository.createScratch(content: transcript).id
        } catch {
            transition(.issue(.persistence))
            return
        }
        pendingTranscript = nil
        await openSavedScratch()
        onNotesChanged?()
    }

    private func openSavedScratch() async {
        guard let id = capturedScratchID else { return }
        if phase != .opening { transition(.opening) }
        if await onOpenScratch?(id, captureWasInterrupted) == true || onOpenScratch == nil {
            dismiss()
        } else {
            transition(.ready)
        }
    }

    /// Leaves nothing that was said behind. A log out, restart or shutdown (`isSystemQuit`) is
    /// refused only if saving fails: a capture in progress is finished within `finishLimit` first.
    func flushForTermination(
        isSystemQuit: Bool = false,
        finishLimit: Duration = .seconds(10),
        askAboutHeldText: @MainActor (_ isSystemQuit: Bool) -> VoiceQuit.Choice = VoiceQuit.ask
    ) async -> Bool {
        if isSystemQuit {
            // The app it was meant for is quitting too, so the text is held rather than inserted.
            handleSessionLocked()
            if isConfirmingCancel { keepRecording() }
            let deadline = ContinuousClock.now.advanced(by: finishLimit)
            while isCaptureInFlight, ContinuousClock.now < deadline {
                try? await Task.sleep(for: .milliseconds(20))
            }
        } else if phase == .transcribing || phase == .waitingForModel, !hasUnsavedAudio {
            // Already transcribed and on its way to the other app.
            await operation?.value
        }
        if phase == .copiedFallback, holdsUnsavedText {
            return await settleHeldText(isSystemQuit: isSystemQuit, ask: askAboutHeldText)
        }
        await standaloneHistoryTask?.value
        await VoiceTextInsertion.clipboardRestored()
        if phase == .copied || phase == .inserted || phase == .insertedAndCopied || phase == .copiedFallback {
            return true
        }
        if phase == .saving || phase == .opening {
            await operation?.value
        }
        guard let pendingTranscript else { return true }
        guard let repository else { return false }
        do {
            _ = try await repository.createScratch(content: pendingTranscript)
            self.pendingTranscript = nil
            return true
        } catch {
            return false
        }
    }

    private var isCaptureInFlight: Bool {
        switch phase {
        case .checking, .starting, .listening, .finishing, .waitingForModel, .transcribing, .stopping: true
        default: false
        }
    }

    private func settleHeldText(isSystemQuit: Bool, ask: @MainActor (Bool) -> VoiceQuit.Choice) async -> Bool {
        guard let text = pendingClipboardTranscript else { return true }
        // Held only because the screen locked or the Mac is restarting: history is where it belongs.
        let belongsInHistory = standaloneKeepsHistory && lastFallbackReason != .secureInput
        guard (isSystemQuit && belongsInHistory) || ask(isSystemQuit) == .keep else { return true }
        guard isSystemQuit else {
            copyPendingClipboardTranscript()
            return pendingClipboardTranscript == nil
        }
        guard let repository, (try? await repository.createScratch(
            content: text, origin: belongsInHistory ? .dictation : .scratch
        )) != nil else { return false }
        // Something else may still refuse the quit, and Rasc goes on without this text.
        dismiss()
        return true
    }

    /// Unified entrypoint for Escape or `✕` button clicks during active capture.
    /// Recordings under `cancelConfirmationThreshold` (30s) cancel immediately;
    /// longer recordings prompt for confirmation without interrupting capture or stealing focus.
    func requestCancel(fromEscape: Bool = false) {
        if fromEscape && (holdsUnsavedText || holdsLongRecording) { return }
        if isConfirmingCancel {
            if fromEscape,
               let started = confirmingCancelStartedAt,
               started.duration(to: .now) < escapeConfirmGuard {
                return
            }
            confirmDiscard()
            return
        }

        switch phase {
        case .checking, .starting:
            cancel()
        case .listening:
            let elapsed = recordingElapsedDuration()
            if elapsed >= cancelConfirmationThreshold {
                beginCancelConfirmation(elapsed: elapsed)
            } else {
                cancel()
            }
        case .finishing, .waitingForModel, .transcribing:
            let elapsed = max(recordedAudioDuration, recordingElapsedDuration())
            if elapsed >= cancelConfirmationThreshold {
                beginCancelConfirmation(elapsed: elapsed)
            } else {
                cancel()
            }
        case .issue, .ready, .copied, .inserted, .insertedAndCopied, .copiedFallback:
            dismiss()
        default:
            break
        }
    }

    func confirmDiscard() {
        clearCancelConfirmation()
        cancel()
    }

    func keepRecording() {
        let heldDelivery = pendingConfirmedDelivery
        clearCancelConfirmation()
        if let heldDelivery, owns(heldDelivery.token) {
            // Quit waits for `operation`, and so for this text to arrive.
            operation = Task { [weak self] in
                await self?.deliverTranscript(heldDelivery.text, owner: heldDelivery.token)
            }
        }
    }

    func cancel() {
        modifierMonitor.reset()
        GlobalModifierDispatcher.shared.reset()
        clearCancelConfirmation()
        pendingConfirmedDelivery = nil
        switch phase {
        case .checking, .starting, .listening, .finishing, .waitingForModel, .transcribing:
            let owner = id
            id = nil
            decodeID = nil
            pendingTranscript = nil
            capturedScratchID = nil
            if awaitingMicrophonePermission, presentWindows { windows.restorePreviousApplicationAfterPermission() }
            awaitingMicrophonePermission = false
            operation?.cancel()
            resetInput()
            transition(.stopping)
            operation = Task {
                if let owner { await input.stop(owner) }
                dismiss()
            }
        case .issue, .ready, .copied, .inserted, .insertedAndCopied, .copiedFallback:
            dismiss()
        default:
            break
        }
    }

    private func recordingElapsedDuration() -> Duration {
        guard let recordingStartedAt else { return .zero }
        return max(.zero, recordingStartedAt.duration(to: .now))
    }

    private func beginCancelConfirmation(elapsed: Duration) {
        confirmingCancelStartedAt = .now
        confirmCancelDurationSeconds = max(1, Int((elapsed / .seconds(1)).rounded(.towardZero)))
        isConfirmingCancel = true
        if presentWindows {
            windows.announceCancelConfirmation(seconds: confirmCancelDurationSeconds)
        }
        cancelConfirmationTimeoutTask?.cancel()
        cancelConfirmationTimeoutTask = Task { [weak self] in
            do { try await Task.sleep(for: self?.cancelConfirmationTimeout ?? .seconds(6)) } catch { return }
            guard let self, self.isConfirmingCancel else { return }
            self.keepRecording()
        }
    }

    private func clearCancelConfirmation() {
        cancelConfirmationTimeoutTask?.cancel()
        cancelConfirmationTimeoutTask = nil
        confirmingCancelStartedAt = nil
        isConfirmingCancel = false
        confirmCancelDurationSeconds = 0
        pendingConfirmedDelivery = nil
    }

    func openMicrophoneSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") {
            NSWorkspace.shared.open(url)
        }
        beginMicrophonePermissionWatch()
    }

    func refreshMicrophonePermissionStatusIfNeeded() {
        guard phase == .issue(.permission), input.authorization() == .authorized else { return }
        microphoneWatchTask?.cancel()
        microphoneWatchTask = nil
        dismiss()
    }

    private func beginMicrophonePermissionWatch(timeout: Duration = .seconds(90)) {
        refreshMicrophonePermissionStatusIfNeeded()
        guard phase == .issue(.permission), microphoneWatchTask == nil else { return }
        microphoneWatchTask = Task { [weak self] in
            let deadline = ContinuousClock.now.advanced(by: timeout)
            while !Task.isCancelled, ContinuousClock.now < deadline {
                do { try await Task.sleep(for: .milliseconds(650)) } catch { return }
                guard let self, !Task.isCancelled, self.phase == .issue(.permission) else {
                    self?.microphoneWatchTask = nil
                    return
                }
                self.refreshMicrophonePermissionStatusIfNeeded()
                if self.phase != .issue(.permission) { return }
            }
            self?.microphoneWatchTask = nil
        }
    }

    private func owns(_ token: UUID) -> Bool {
        id == token && !Task.isCancelled
    }

    private func dismiss() {
        clearCancelConfirmation()
        deliveryDismissTask?.cancel()
        deliveryDismissTask = nil
        microphoneWatchTask?.cancel()
        microphoneWatchTask = nil
        modifierMonitor.reset()
        GlobalModifierDispatcher.shared.reset()
        resetInput()
        id = nil
        activatedAt = nil
        recordingStartedAt = nil
        recordingElapsedSeconds = 0
        recordedAudioDuration = .zero
        pendingTranscript = nil
        capturedScratchID = nil
        interruptionReason = .none
        timeLimitWarningSeconds = nil
        lastFallbackReason = nil
        pendingClipboardTranscript = nil
        fallbackNeedsCopy = false
        announcedTimeLimitWarning = false
        transition(.idle)
        if presentWindows { windows.hideStatus() }
    }

    private func resetInput() {
        if microphoneNotice != nil { microphoneNotice = nil }
        holdsNextDelivery = false
        meter?.cancel()
        meter = nil
        stopLivePreview(endingSession: true)
        buffer = nil
        inputLevel.update(0)
        clearDecodeTimers()
        releaseAudio()
    }

    private func clearDecodeTimers() {
        watchdog?.cancel()
        watchdog = nil
        slowPreparation?.cancel()
        slowPreparation = nil
        decodeID = nil
    }

    private func releaseAudio() {
        retryAudio = nil
        canRetryAudio = false
    }

    private func transition(_ next: Phase) {
        deliveryDismissTask?.cancel()
        phase = next
        updateEscapeInterceptor(for: next)
        switch next {
        case .finishing, .waitingForModel, .transcribing: break
        default: if isStillReading { isStillReading = false }
        }
        switch next {
        case .idle:
            if releaseAfterCapture { releaseModelWhenSafe() }
            // It arrived during the recording that just ended.
            else if isPreparingFirstTime, setup == .installed { prepareModel() }
            else if releasedForResourceConstraint { scheduleReprepareAfterConstraint(delay: .seconds(1)) }
        case .issue, .saving, .copied, .inserted, .insertedAndCopied, .copiedFallback:
            if releaseAfterCapture { releaseModelWhenSafe() }
        default:
            break
        }
        if presentWindows { windows.announce(next) }
        // An error with nothing to recover leaves by itself.
        if case .issue(let issue) = next, issue != .persistence, !canRetryAudio {
            // One that offers a button stays long enough to be read and clicked.
            let offersButton = [.permission, .speechModelNeeded].contains(issue)
            scheduleDeliveryDismiss(next, after: offersButton ? issueDismissDelay * 2 : issueDismissDelay)
        }
    }

    private func updateEscapeInterceptor(for phase: Phase) {
        escapeReleaseTask?.cancel()
        escapeReleaseTask = nil
        var settled = false
        let shouldArm: Bool
        switch phase {
        case .checking, .starting, .listening, .finishing, .waitingForModel, .transcribing:
            shouldArm = true
        case .copiedFallback, .ready, .issue:
            settled = true
            shouldArm = !holdsUnsavedText && !holdsLongRecording
        // A delivered text closes by itself: Escape belongs to the app it went to.
        default:
            shouldArm = false
        }
        isEscapeCancelArmed = shouldArm
        // Once nothing is in flight, Escape goes back to the other apps after a moment.
        if shouldArm && settled {
            let delay = escapeReleaseDelay
            escapeReleaseTask = Task { [weak self] in
                do { try await Task.sleep(for: delay) } catch { return }
                guard let self, !Task.isCancelled else { return }
                self.isEscapeCancelArmed = false
                if self.presentWindows { ActiveCaptureEscapeInterceptor.shared.releaseGlobalHotKey() }
            }
        }
        guard presentWindows else { return }
        if shouldArm {
            ActiveCaptureEscapeInterceptor.shared.start(
                onEscape: { [weak self] in
                    self?.requestCancel(fromEscape: true)
                },
                onReturn: { [weak self] in
                    self?.handleReturnKey() ?? false
                }
            )
        } else {
            ActiveCaptureEscapeInterceptor.shared.stop()
        }
    }

    @discardableResult
    func handleReturnKey() -> Bool {
        guard isConfirmingCancel else { return false }
        confirmDiscard()
        return true
    }

    private static func ms(_ start: ContinuousClock.Instant) -> Int {
        Int((start.duration(to: .now) / .milliseconds(1)).rounded())
    }
}
