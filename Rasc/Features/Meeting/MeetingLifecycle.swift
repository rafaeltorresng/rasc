import AppKit
import Foundation
import Observation

/// What the rest of the app needs to know about the meeting: enough to warn, announce and mark.
struct MeetingStatus: Equatable, Sendable {
    static let idle = Self(state: .idle)

    var state: MeetingUIState
    var isPaused = false
    var warning: String?
    var endReason: MeetingEndReason?
    var hasUnsavedLines = false

    /// An update must not relaunch now: words would be cut off or dropped.
    var holdsRelaunch: Bool { state.isActive || hasUnsavedLines }

    @MainActor
    init(_ session: any MeetingSessionControlling) {
        state = session.state
        isPaused = session.isPaused
        warning = MeetingCopy.activeWarning(
            capture: session.captureWarning, isSystemAudioDenied: session.isSystemAudioDenied
        )
        endReason = session.endReason
        hasUnsavedLines = session.hasUnsavedLines
    }

    init(
        state: MeetingUIState, isPaused: Bool = false, warning: String? = nil,
        endReason: MeetingEndReason? = nil, hasUnsavedLines: Bool = false
    ) {
        self.state = state
        self.isPaused = isPaused
        self.warning = warning
        self.endReason = endReason
        self.hasUnsavedLines = hasUnsavedLines
    }

    /// What VoiceOver says when the meeting changes. A meeting that stops on its own says why.
    static func announcement(from old: Self, to new: Self) -> String? {
        let wasRecording = old.state == .recording || old.state == .finishing
        if wasRecording, !new.state.isActive, new.hasUnsavedLines { return MeetingCopy.notSavedTitle }
        if wasRecording, new.state == .saved || new.state == .idle {
            return switch new.endReason {
            case .sleep: MeetingCopy.endedBySleep
            case .timeLimit: MeetingCopy.endedByLimit
            case .callEnded: MeetingCopy.endedByCall
            case .stopped, nil: String(localized: "Meeting transcription stopped")
            }
        }
        guard new.state == .recording else { return nil }
        if old.state != .recording { return String(localized: "Meeting transcription started") }
        if old.isPaused != new.isPaused { return new.isPaused ? String(localized: "Meeting paused") : String(localized: "Meeting resumed") }
        if let warning = new.warning, warning != old.warning { return warning }
        return nil
    }
}

/// Calls back on every change of `MeetingStatus`, never for levels or the clock.
@MainActor
final class MeetingStatusObserver {
    private let session: any MeetingSessionControlling
    private let changed: @MainActor (_ old: MeetingStatus, _ new: MeetingStatus) -> Void
    private var status: MeetingStatus

    init(
        session: any MeetingSessionControlling,
        changed: @escaping @MainActor (_ old: MeetingStatus, _ new: MeetingStatus) -> Void
    ) {
        self.session = session
        self.changed = changed
        status = MeetingStatus(session)
        observe()
    }

    private func observe() {
        withObservationTracking {
            _ = MeetingStatus(session)
        } onChange: { [weak self] in
            // Called before the value changes: read it on the next turn.
            Task { @MainActor [weak self] in
                guard let self else { return }
                let old = status
                status = MeetingStatus(session)
                observe()
                if old != status { changed(old, status) }
            }
        }
    }
}

enum MeetingQuit {
    enum Decision: Equatable {
        case quit
        case ask
        /// Logging out or shutting down is never held for a question.
        case stopAndQuit
    }

    static let question = String(localized: "A meeting is being transcribed.")
    static let detail = String(localized: "Quitting stops it. What has been said so far is saved.")
    static let keep = String(localized: "Keep transcribing", comment: "Button, verb: continue instead of quitting")
    static let stop = String(localized: "Stop and quit")

    static func decision(isMeetingActive: Bool, isSystemQuit: Bool) -> Decision {
        guard isMeetingActive else { return .quit }
        return isSystemQuit ? .stopAndQuit : .ask
    }

    /// Whether the quit now being handled comes from logging out, restarting or shutting down.
    static func isSystemQuit(reason: OSType?) -> Bool {
        guard let reason else { return false }
        let system: [OSType] = [
            OSType(kAELogOut), OSType(kAEReallyLogOut), OSType(kAEShowRestartDialog),
            OSType(kAERestart), OSType(kAEShowShutdownDialog), OSType(kAEShutDown),
        ]
        return system.contains(reason)
    }

    @MainActor
    static var currentReason: OSType? {
        NSAppleEventManager.shared().currentAppleEvent?
            .attributeDescriptor(forKeyword: AEKeyword(kAEQuitReason))?.enumCodeValue
    }

    /// What quitting would lose of a file, if anything.
    enum FileLoss: Equatable {
        case unsavedTranscript
        case transcription
    }

    static let fileQuestion = String(localized: "A file is being transcribed.")
    static let fileDetail = String(localized: "Quitting stops it, and nothing from this file is saved.")
    static let unsavedDetail = String(localized: "Quitting now loses it.")
    static let keepOpen = String(localized: "Keep Rasc Open")
    static let quitAnyway = String(localized: "Quit Anyway")

    /// A system quit is never held for a question.
    static func fileLoss(isRunning: Bool, holdsUnsaved: Bool, isSystemQuit: Bool) -> FileLoss? {
        if isSystemQuit { return nil }
        if holdsUnsaved { return .unsavedTranscript }
        return isRunning ? .transcription : nil
    }

    @MainActor
    static func alert(for loss: FileLoss) -> NSAlert {
        let alert = NSAlert()
        alert.messageText = loss == .transcription ? fileQuestion : MeetingCopy.notSavedTitle
        alert.informativeText = loss == .transcription ? fileDetail : unsavedDetail
        // First is the default, as in the meeting's question.
        alert.addButton(withTitle: loss == .transcription ? keep : keepOpen)
        alert.addButton(withTitle: loss == .transcription ? stop : quitAnyway)
        return alert
    }

    @MainActor
    static func alert() -> NSAlert {
        let alert = NSAlert()
        alert.messageText = question
        alert.informativeText = detail
        // First is the default: a stray ⌘Q and Return leave the meeting running.
        alert.addButton(withTitle: keep)
        alert.addButton(withTitle: stop)
        return alert
    }
}

/// Holds an update's relaunch until the meeting is over.
@MainActor
final class MeetingRelaunchGate {
    private var pending: (() -> Void)?

    var isHolding: Bool { pending != nil }

    /// True when the relaunch waits; the caller must not relaunch itself.
    func postpone(isMeetingActive: Bool, relaunch: @escaping () -> Void) -> Bool {
        guard isMeetingActive else { return false }
        pending = relaunch
        return true
    }

    func meetingChanged(isActive: Bool) {
        guard !isActive, let relaunch = pending else { return }
        pending = nil
        relaunch()
    }
}

/// The meeting part of the menu bar menu.
struct MeetingMenuState: Equatable, Sendable {
    static let idle = Self(state: .idle)

    var state: MeetingUIState
    var isPaused = false
    var elapsedSeconds = 0
    var hasUnsavedLines = false

    var isActive: Bool { state.isActive }

    /// A line that says what is happening and for how long. `nil` when nothing is.
    var title: String? {
        switch state {
        case .preparing: MeetingCopy.preparingStatus
        case .finishing: MeetingCopy.finishingStatus
        case .recording:
            "\(isPaused ? MeetingCopy.paused : String(localized: "Transcribing", comment: "Status: a meeting is being transcribed")) · \(MeetingHeaderFormatting.elapsed(elapsedSeconds))"
        case .idle, .firstRunConsent, .saved, .failed: hasUnsavedLines ? String(localized: "Transcript not saved") : nil
        }
    }

    enum Command: Equatable, Sendable {
        case start, showTranscript, pause, resume, stop
    }

    var commands: [Command] {
        switch state {
        case .preparing: [.showTranscript, .stop]
        case .recording: [.showTranscript, isPaused ? .resume : .pause, .stop]
        case .finishing: [.showTranscript]
        case .idle, .firstRunConsent, .saved, .failed: hasUnsavedLines ? [.showTranscript] : [.start]
        }
    }
}
