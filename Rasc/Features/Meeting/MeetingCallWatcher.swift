import Foundation

/// Whether Rasc offers a transcript when a call starts. On until turned off in Settings.
enum MeetingCallOfferStore {
    static let defaultsKey = "meeting.offersOnCall"

    static func isEnabled(in defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: defaultsKey) as? Bool ?? true
    }

    static func set(_ enabled: Bool, in defaults: UserDefaults = .standard) {
        defaults.set(enabled, forKey: defaultsKey)
    }
}

/// Offers a transcript when a call starts, a new one when the next call starts, and to stop when it ends. It only asks: nothing is
/// recorded, and the microphone stays closed, until the answer is yes.
@MainActor
final class MeetingCallWatcher {
    enum Prompt: Equatable {
        case started(CallApp)
        case ended(CallApp)
        /// Another call began while the last one is still being transcribed.
        case next(CallApp)
    }

    static let pollInterval: Duration = .seconds(2)
    /// An unanswered offer leaves on its own. The end-of-call question stays: a recording is still running.
    static let offerDuration: TimeInterval = 45
    /// A meeting nobody answers about is saved after this long without the call's microphone or a word.
    static let forgottenAfter: TimeInterval = 600

    private let session: any MeetingSessionControlling
    private let processes: @Sendable () async -> [CallAudioProcess]
    private let now: @MainActor () -> TimeInterval
    private var tracker = CallTracker()
    private var pollTask: Task<Void, Never>?
    private var observer: MicrophoneUseObserver?
    private var promptedAt: TimeInterval = 0
    private var call: CallApp?
    private var accepted: CallApp?
    private var keepsGoing = false
    private var lastOthersAt: TimeInterval = 0
    private var lastSpeechAt: TimeInterval = 0
    private var microphoneReleasedAt: TimeInterval?
    private var lineCount = 0
    private var lastOwnSpeechAt: TimeInterval = 0
    private var ownLineCount = 0
    private(set) var prompt: Prompt? {
        didSet { if prompt != oldValue { onPrompt(prompt) } }
    }

    var onPrompt: @MainActor (Prompt?) -> Void = { _ in }
    /// False when turned off, or when a transcript could not start anyway. The end of a call is asked about either way.
    var canOffer: @MainActor () -> Bool = { true }

    init(
        session: any MeetingSessionControlling,
        processes: @escaping @Sendable () async -> [CallAudioProcess] = { await Task.detached(priority: .utility) { CallAudioProcesses.snapshot() }.value },
        now: @escaping @MainActor () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    ) {
        self.session = session
        self.processes = processes
        self.now = now
    }

    func start() {
        guard observer == nil else { return }
        let observer = MicrophoneUseObserver { [weak self] in self?.pollWhileNeeded() }
        self.observer = observer
        observer.start()
        pollWhileNeeded()
    }

    func stop() {
        observer?.stop()
        observer = nil
        pollTask?.cancel()
        pollTask = nil
        tracker = CallTracker()
        call = nil
        prompt = nil
    }

    /// The app whose offer was accepted, for the meeting that is starting.
    var acceptedAppName: String? { accepted?.name }

    /// The app of the call going on, for a meeting started by hand.
    var currentAppName: String? { tracker.current?.name }

    func accept() {
        switch prompt {
        case let .started(app), let .next(app): accepted = app
        case .ended, nil: break
        }
        prompt = nil
    }

    /// "Not now", "Keep Going" or "Same Call": the same call is not asked about again.
    func dismiss() {
        if case .ended = prompt { keepsGoing = true }
        prompt = nil
    }

    private func pollWhileNeeded() {
        guard pollTask == nil, observer?.isInUse == true else { return }
        pollTask = Task { @MainActor [weak self] in
            while !Task.isCancelled, let self, self.observer != nil {
                await self.poll()
                guard !Task.isCancelled else { return }
                guard self.observer?.isInUse == true || !self.tracker.isIdle || self.session.state.isActive
                    || self.prompt != nil else { break }
                do { try await Task.sleep(for: Self.pollInterval) } catch { return }
            }
            if !Task.isCancelled { self?.pollTask = nil }
        }
    }

    func poll() async {
        let snapshot = await processes()
        guard !Task.isCancelled else { return }
        let time = now()
        tracker.observe(snapshot, at: time, following: call)
        if session.state.isActive {
            followRecording(at: time)
        } else {
            offerIfCallStarted(at: time)
        }
    }

    private func followRecording(at time: TimeInterval) {
        if case .started = prompt { prompt = nil }
        if session.levels.others > 0.05 || call == nil { lastOthersAt = time }
        if call == nil {
            call = accepted ?? tracker.current
            lastSpeechAt = time
            microphoneReleasedAt = nil
        }
        guard let followed = call else {
            // The offer is moot for a call already being transcribed, also after it is stopped by hand.
            while tracker.takeOffer() != nil {}
            prompt = nil
            return
        }
        // The next call can begin while this meeting is still being written; it is offered once that is done.
        guard session.state == .recording else {
            if case let .next(app) = prompt { tracker.offerWasCutShort(app) }
            prompt = nil
            return
        }
        if let next = tracker.takeCall(after: followed) {
            // Whatever the answer, this is the call that is heard from now on.
            call = next
            keepsGoing = false
            microphoneReleasedAt = nil
            (lastOthersAt, lastSpeechAt, promptedAt) = (time, time, time)
            prompt = canOffer() ? .next(next) : nil
        }
        guard let call else { return }
        // A pause says nothing about who is talking, so it never counts as silence.
        if session.isPaused || session.levels.others > 0.05 || !session.liveLines.isEmpty
            || session.transcriptLines.count != lineCount {
            lastSpeechAt = time
        }
        let ownLines = session.transcriptLines.count { $0.speaker == .you }
        if session.isPaused || ownLines != ownLineCount { lastOwnSpeechAt = time }
        ownLineCount = ownLines
        lineCount = session.transcriptLines.count
        if tracker.usesMicrophone(call) {
            // "Keep Going" was about a silence that is now over. The end is still to come.
            if microphoneReleasedAt != nil { keepsGoing = false }
            microphoneReleasedAt = nil
        } else {
            microphoneReleasedAt = microphoneReleasedAt ?? time
        }
        if case .next = prompt {
            // No answer keeps the transcript as it is.
            if time - promptedAt >= Self.offerDuration || tracker.hasEnded(call, silentFor: .infinity) { prompt = nil }
        } else if tracker.hasEnded(call, silentFor: time - lastOthersAt) {
            if !keepsGoing { prompt = .ended(call) }
        } else {
            prompt = nil
        }
        // After a hang-up, what this Mac plays is not the call, so music does not keep a forgotten meeting going.
        if case .ended = prompt, let released = microphoneReleasedAt,
           time - (tracker.hasHungUp(call) ? max(released, lastOwnSpeechAt) : max(released, lastSpeechAt)) >= Self.forgottenAfter {
            prompt = nil
            if let meeting = session as? MeetingSession { meeting.stop(reason: .callEnded) } else { session.stop() }
        }
    }

    private func offerIfCallStarted(at time: TimeInterval) {
        // Sleep ended the meeting and hid its call: whatever is on after waking is a call to ask about.
        if call != nil, session.endReason == .sleep { tracker = CallTracker() }
        // A discarded meeting goes back to idle, like one that has not begun yet, but its call was followed.
        if call != nil || session.state != .idle { accepted = nil }
        call = nil
        keepsGoing = false
        microphoneReleasedAt = nil
        lineCount = 0
        ownLineCount = 0
        switch prompt {
        case .ended: prompt = nil
        case let .next(app):
            tracker.offerWasCutShort(app)
            prompt = nil
        case .started, nil: break
        }
        if case let .started(app) = prompt {
            if time - promptedAt >= Self.offerDuration {
                tracker.offerWasMissed(app)
                prompt = nil
            } else if tracker.hasEnded(app, silentFor: .infinity) {
                prompt = nil
            }
            return
        }
        // `canOffer` looks at the disk, so it is asked only when there is a call to offer.
        guard tracker.hasOffer, canOffer(), let app = tracker.takeOffer() else { return }
        promptedAt = time
        prompt = .started(app)
    }
}

extension MeetingCallWatcher.Prompt {
    var displayState: NotchSurfaceDisplayState {
        switch self {
        case let .started(app):
            .callPrompt(
                title: MeetingCopy.callStartedTitle, detail: MeetingCopy.callStartedDetail(app: app.name),
                decline: MeetingCopy.callStartedDecline, accept: MeetingCopy.callStartedAccept
            )
        case .ended:
            .callPrompt(
                title: MeetingCopy.callEndedTitle, detail: MeetingCopy.callEndedDetail,
                decline: MeetingCopy.callEndedDecline, accept: MeetingCopy.callEndedAccept
            )
        case .next:
            .callPrompt(
                title: MeetingCopy.nextCallTitle, detail: MeetingCopy.nextCallDetail,
                decline: MeetingCopy.nextCallDecline, accept: MeetingCopy.nextCallAccept
            )
        }
    }
}
