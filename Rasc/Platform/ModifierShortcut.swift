import RascCore
import AppKit
import ApplicationServices
import Foundation

/// A single modifier key used as a global trigger. Unlike `KeyboardShortcuts`,
/// this cannot be registered with Carbon, so it relies on a global event monitor
/// and therefore on Accessibility access for events from other applications.
enum ModifierShortcut: String, CaseIterable, Codable, Sendable, Identifiable {
    case option
    case control
    case shift
    case command

    var id: String { rawValue }

    var flag: NSEvent.ModifierFlags {
        switch self {
        case .option: .option
        case .control: .control
        case .shift: .shift
        case .command: .command
        }
    }

    var displayString: String {
        switch self {
        case .option: "⌥"
        case .control: "⌃"
        case .shift: "⇧"
        case .command: "⌘"
        }
    }

    var displayName: String {
        switch self {
        case .option: String(localized: "Option (⌥)")
        case .control: String(localized: "Control (⌃)")
        case .shift: String(localized: "Shift (⇧)")
        case .command: String(localized: "Command (⌘)")
        }
    }

    static let relevantMask: NSEvent.ModifierFlags = [.command, .option, .control, .shift]

    static func matching(_ flags: NSEvent.ModifierFlags) -> ModifierShortcut? {
        let flags = flags.intersection(relevantMask)
        return allCases.first { flags.contains($0.flag) }
    }

    static func exclusive(in flags: NSEvent.ModifierFlags) -> ModifierShortcut? {
        let relevant = flags.intersection(relevantMask)
        guard let shortcut = allCases.first(where: { relevant.contains($0.flag) }),
              relevant.subtracting(shortcut.flag).isEmpty else {
            return nil
        }
        return shortcut
    }
}

/// The pure part of modifier tap detection. Kept free of AppKit so the
/// isolated-tap versus chord rules can be tested without event monitors.
///
/// With a `holdThreshold`, the recognizer also reports push-to-talk holds: a
/// clean press of the configured modifier that stays down past the threshold
/// with no other input begins a hold, and its release ends it. Releasing before
/// the threshold is still a tap. Any other key, modifier or pointer input
/// interrupts a hold, because the modifier is then part of another shortcut.
///
/// `holdThreshold` applies on a quiet keyboard. Option also types accents, and in
/// the middle of typing many people take longer than that to reach the letter, so
/// within `typingPause` of a key a hold waits for `maximumTapDuration` instead.
struct ModifierTapRecognizer: Equatable {
    static let defaultMaximumTapDuration: Duration = .milliseconds(400)
    static let quietHoldThreshold: Duration = .milliseconds(250)
    /// The usual boundary between bursts of writing.
    static let typingPause: Duration = .seconds(2)

    enum Input: Equatable {
        case modifierPressed(ModifierShortcut, otherModifiersDown: Bool)
        case modifierReleased(ModifierShortcut, otherModifiersDown: Bool)
        case otherKeyDown
        case otherInput
        case escapeKeyDown
        case holdTimerElapsed
        /// The press may still belong to something else: wait the full tap time.
        case deferHold
        /// Clears state after focus, sleep or session changes. A hold survives
        /// only while its modifier is still physically down; otherwise its
        /// release was missed and the hold ends.
        case resync(modifierDown: Bool)
        case reset
    }

    enum Output: Equatable {
        case none
        case tap
        case holdBegan(pressedAt: ContinuousClock.Instant)
        case holdEnded
        case holdInterrupted
        case holdCancelled
    }

    var shortcut: ModifierShortcut?
    var maximumTapDuration: Duration = Self.defaultMaximumTapDuration
    var holdThreshold: Duration?
    private(set) var candidateStartedAt: ContinuousClock.Instant?
    private(set) var interfered = false
    private(set) var isHolding = false
    private var lastKeyDownAt: ContinuousClock.Instant?
    private var candidateHoldThreshold: Duration?

    init(
        shortcut: ModifierShortcut? = nil,
        maximumTapDuration: Duration = Self.defaultMaximumTapDuration,
        holdThreshold: Duration? = nil
    ) {
        self.shortcut = shortcut
        self.maximumTapDuration = maximumTapDuration
        self.holdThreshold = holdThreshold
    }

    /// When the configured modifier is down cleanly and a hold could still
    /// begin, the instant at which it should.
    var pendingHoldDeadline: ContinuousClock.Instant? {
        guard let candidateHoldThreshold, let candidateStartedAt, !interfered, !isHolding else { return nil }
        return candidateStartedAt.advanced(by: candidateHoldThreshold)
    }

    /// Returns true only for a clean press and release of the configured
    /// modifier, with no other modifier, key or pointer input in between and
    /// within the tap threshold.
    @discardableResult
    mutating func handle(_ input: Input, at now: ContinuousClock.Instant = .now) -> Bool {
        process(input, at: now) == .tap
    }

    mutating func process(_ input: Input, at now: ContinuousClock.Instant = .now) -> Output {
        switch input {
        case let .modifierPressed(modifier, otherModifiersDown):
            guard modifier == shortcut else {
                return interfere()
            }
            if candidateStartedAt != nil {
                // Keep prior interference sticky until a release or explicit reset.
                return interfere()
            }
            candidateStartedAt = now
            interfered = otherModifiersDown
            candidateHoldThreshold = holdThreshold
            if let lastKeyDownAt, lastKeyDownAt.duration(to: now) < Self.typingPause { deferHold() }
            return .none

        case let .modifierReleased(modifier, otherModifiersDown):
            guard modifier == shortcut, let started = candidateStartedAt else { return .none }
            if isHolding {
                clear()
                return .holdEnded
            }
            // A release before the hold began is a tap, even if a busy main
            // thread delayed the hold timer past the threshold.
            // It may be dated before the press, if that one was handled late.
            let elapsed = max(.zero, started.duration(to: now))
            let isCleanTap = !interfered
                && !otherModifiersDown
                && elapsed <= maximumTapDuration
            clear()
            return isCleanTap ? .tap : .none

        case .otherKeyDown:
            lastKeyDownAt = now
            return interfere()

        case .otherInput:
            // Scrolling or clicking around while talking does not end a hold that is clearly push-to-talk.
            if isHolding, let candidateStartedAt,
               candidateStartedAt.duration(to: now) >= VoiceShortcutHold.accidentalWindow { return .none }
            return interfere()

        case .escapeKeyDown:
            lastKeyDownAt = now
            if isHolding {
                isHolding = false
                interfered = true
                return .holdCancelled
            }
            clear()
            return .none

        case .holdTimerElapsed:
            guard let deadline = pendingHoldDeadline, now >= deadline, let started = candidateStartedAt else {
                return .none
            }
            isHolding = true
            return .holdBegan(pressedAt: started)

        case .deferHold:
            deferHold()
            return .none

        case let .resync(modifierDown):
            if isHolding && modifierDown { return .none }
            let wasHolding = isHolding
            clear()
            return wasHolding ? .holdEnded : .none

        case .reset:
            clear()
            return .none
        }
    }

    private mutating func deferHold() {
        candidateHoldThreshold = candidateHoldThreshold.map { max($0, maximumTapDuration) }
    }

    private mutating func interfere() -> Output {
        guard candidateStartedAt != nil else { return .none }
        interfered = true
        if isHolding {
            isHolding = false
            return .holdInterrupted
        }
        return .none
    }

    private mutating func clear() {
        candidateStartedAt = nil
        candidateHoldThreshold = nil
        interfered = false
        isHolding = false
    }
}

enum ModifierShortcutAccess {
    static var isTrusted: Bool { AXIsProcessTrusted() }

    static func request() {
        let options = ["AXTrustedCheckOptionPrompt" as CFString: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    static func openSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }
}

@MainActor
final class ModifierShortcutStore: ObservableObject {
    static let shared = ModifierShortcutStore()
    static let didChange = Notification.Name("RascModifierShortcutDidChange")
    static let preferenceKey = "voiceCaptureModifierShortcut"

    @Published private(set) var shortcut: ModifierShortcut?

    private let defaults: UserDefaults

    init(userDefaults: UserDefaults = .standard) {
        defaults = userDefaults
        shortcut = userDefaults.string(forKey: Self.preferenceKey).flatMap(ModifierShortcut.init(rawValue:))
    }

    func set(_ shortcut: ModifierShortcut?) {
        guard shortcut != self.shortcut else { return }
        self.shortcut = shortcut
        if let shortcut {
            defaults.set(shortcut.rawValue, forKey: Self.preferenceKey)
        } else {
            defaults.removeObject(forKey: Self.preferenceKey)
        }
        objectWillChange.send()
        NotificationCenter.default.post(name: Self.didChange, object: self)
    }
}

/// Push-to-talk events for a modifier-only trigger held past its threshold.
enum ModifierHoldEvent: Equatable {
    case began(pressedAt: ContinuousClock.Instant)
    case ended
    case interrupted
    case cancelled
}

/// Installs global and local `flagsChanged` monitoring for the configured
/// modifier. Global events require Accessibility trust; local events work
/// whenever Rasc is the active application.
@MainActor
final class ModifierShortcutMonitor {
    private nonisolated(unsafe) var globalMonitor: Any?
    private nonisolated(unsafe) var localMonitor: Any?
    private nonisolated(unsafe) var globalScrollMonitor: Any?
    private nonisolated(unsafe) var localScrollMonitor: Any?
    private nonisolated(unsafe) var workspaceObservers: [any NSObjectProtocol] = []
    private nonisolated(unsafe) var appObservers: [any NSObjectProtocol] = []
    private var recognizers: [ModifierShortcut: ModifierTapRecognizer] = [:]
    private var handlers: [ModifierShortcut: () -> Void] = [:]
    private var holdHandlers: [ModifierShortcut: (ModifierHoldEvent) -> Void] = [:]
    private var holdTimers: [ModifierShortcut: Task<Void, Never>] = [:]
    private var holdPoll: Task<Void, Never>?
    private var lastFlags: NSEvent.ModifierFlags = []
    private let trustProvider: () -> Bool
    private let pointer: () -> Pointer
    private var pressPointer: Pointer?
    private var allowsQuietHold: () -> Bool = { true }
    private var startedWithTrust = false

    struct Pointer: Equatable {
        var location: CGPoint
        var isPressed = false
    }

    init(
        trustProvider: @escaping () -> Bool = { AXIsProcessTrusted() },
        pointer: @escaping () -> Pointer = {
            Pointer(location: NSEvent.mouseLocation, isPressed: NSEvent.pressedMouseButtons != 0)
        }
    ) {
        self.trustProvider = trustProvider
        self.pointer = pointer
    }

    var isSuspended = false {
        didSet {
            if isSuspended {
                resetRecognizers()
                syncScrollMonitors()
            } else {
                lastFlags = currentFlags()
            }
        }
    }

    var isRunning: Bool { globalMonitor != nil || localMonitor != nil }
    var isMonitoringScroll: Bool { globalScrollMonitor != nil || localScrollMonitor != nil }
    private(set) var monitorGeneration = 0

    deinit {
        for timer in holdTimers.values { timer.cancel() }
        holdPoll?.cancel()
        if let globalMonitor { NSEvent.removeMonitor(globalMonitor) }
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }
        if let globalScrollMonitor { NSEvent.removeMonitor(globalScrollMonitor) }
        if let localScrollMonitor { NSEvent.removeMonitor(localScrollMonitor) }
        for observer in workspaceObservers { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        for observer in appObservers { NotificationCenter.default.removeObserver(observer) }
    }

    func start(shortcut: ModifierShortcut, onTap: @escaping () -> Void) {
        start(bindings: [shortcut: onTap])
    }

    /// `holdBindings` opt a modifier into push-to-talk: held past
    /// `holdThreshold` it reports `.began`, then `.ended` on release. A quick
    /// tap still calls the tap binding. While `allowsQuietHold` is false, or when
    /// the pointer moved since the press (⌥-click), a hold waits the full tap time.
    func start(
        bindings: [ModifierShortcut: () -> Void],
        holdBindings: [ModifierShortcut: (ModifierHoldEvent) -> Void] = [:],
        holdThreshold: Duration = ModifierTapRecognizer.quietHoldThreshold,
        allowsQuietHold: @escaping () -> Bool = { true }
    ) {
        guard !bindings.isEmpty else {
            stop()
            return
        }
        let holdBindings = holdBindings.filter { bindings[$0.key] != nil }
        self.allowsQuietHold = allowsQuietHold
        let currentlyTrusted = trustProvider()
        // Recreate the global monitor whenever Accessibility trust flips so
        // pre-grant dead global monitors begin receiving external events live.
        if isRunning, Set(bindings.keys) == Set(recognizers.keys),
           Set(holdBindings.keys) == Set(holdHandlers.keys),
           currentlyTrusted == startedWithTrust {
            handlers = bindings
            holdHandlers = holdBindings
            return
        }
        stop()
        startedWithTrust = currentlyTrusted
        monitorGeneration &+= 1
        recognizers = Dictionary(uniqueKeysWithValues: bindings.keys.map { key in
            (key, ModifierTapRecognizer(
                shortcut: key,
                holdThreshold: holdBindings[key] == nil ? nil : holdThreshold
            ))
        })
        handlers = bindings
        holdHandlers = holdBindings
        lastFlags = currentFlags()

        let mask: NSEvent.EventTypeMask = [
            .flagsChanged, .keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown
        ]
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] event in
            MainActor.assumeIsolated {
                self?.process(event)
            }
        }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
            MainActor.assumeIsolated {
                self?.process(event)
            }
            return event
        }
        syncScrollMonitors()
        for name in [
            NSWorkspace.didActivateApplicationNotification,
            NSWorkspace.willSleepNotification,
            NSWorkspace.didWakeNotification,
            NSWorkspace.sessionDidResignActiveNotification
        ] {
            workspaceObservers.append(
                NSWorkspace.shared.notificationCenter.addObserver(
                    forName: name,
                    object: nil,
                    queue: .main
                ) { [weak self] _ in
                    MainActor.assumeIsolated {
                        self?.reset()
                    }
                }
            )
        }
        for name in [NSApplication.didBecomeActiveNotification, NSApplication.didResignActiveNotification] {
            appObservers.append(
                NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated {
                        self?.reset()
                    }
                }
            )
        }
    }

    func stop() {
        for timer in holdTimers.values { timer.cancel() }
        holdTimers = [:]
        holdPoll?.cancel()
        holdPoll = nil
        if let globalMonitor { NSEvent.removeMonitor(globalMonitor) }
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }
        if let globalScrollMonitor { NSEvent.removeMonitor(globalScrollMonitor) }
        if let localScrollMonitor { NSEvent.removeMonitor(localScrollMonitor) }
        for observer in workspaceObservers { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        for observer in appObservers { NotificationCenter.default.removeObserver(observer) }
        globalMonitor = nil
        localMonitor = nil
        globalScrollMonitor = nil
        localScrollMonitor = nil
        workspaceObservers = []
        appObservers = []
        recognizers = [:]
        handlers = [:]
        holdHandlers = [:]
        lastFlags = []
        startedWithTrust = false
    }

    /// Clears tap candidates after focus, sleep or capture changes. An
    /// established hold survives while its modifier is still down, so a
    /// capture that started mid-hold still finishes on release. A hold whose
    /// modifier is already up ends; that event is delivered on the next turn
    /// because `reset()` is also called from inside capture transitions.
    func reset() {
        let flags = currentFlags()
        for key in Array(recognizers.keys) {
            guard recognizers[key]?.process(.resync(modifierDown: flags.contains(key.flag))) == .holdEnded,
                  let handler = holdHandlers[key] else { continue }
            Task { @MainActor in handler(.ended) }
        }
        syncHoldTimers()
        syncScrollMonitors()
        lastFlags = flags
    }

    /// Marks non-modifier key input when an external handler (such as Carbon
    /// hotkeys) consumes a chord before the global `keyDown` monitor receives it.
    func noteOtherKeyDown() {
        deliver(.otherKeyDown)
        syncHoldTimers()
        syncScrollMonitors()
    }

    private func resetRecognizers() {
        for key in recognizers.keys {
            _ = recognizers[key]?.handle(.reset)
        }
        syncHoldTimers()
    }

    /// Feeds one input to every recognizer and dispatches taps and hold events.
    private func deliver(_ input: ModifierTapRecognizer.Input, at now: ContinuousClock.Instant = .now) {
        for key in Array(recognizers.keys) {
            guard let output = recognizers[key]?.process(input, at: now) else { continue }
            dispatch(output, for: key)
        }
    }

    private func dispatch(_ output: ModifierTapRecognizer.Output, for key: ModifierShortcut) {
        switch output {
        case .none:
            break
        case .tap:
            handlers[key]?()
        case let .holdBegan(pressedAt):
            holdHandlers[key]?(.began(pressedAt: pressedAt))
        case .holdEnded:
            holdHandlers[key]?(.ended)
        case .holdInterrupted:
            holdHandlers[key]?(.interrupted)
        case .holdCancelled:
            holdHandlers[key]?(.cancelled)
        }
    }

    /// Arms a one-shot timer for each clean candidate that could become a
    /// hold; cancels timers whose candidate was released or interfered with.
    private func syncHoldTimers() {
        for key in Array(holdTimers.keys) where recognizers[key]?.pendingHoldDeadline == nil {
            holdTimers.removeValue(forKey: key)?.cancel()
        }
        syncHoldPoll()
        guard !isSuspended else { return }
        for (key, recognizer) in recognizers where holdTimers[key] == nil {
            guard let deadline = recognizer.pendingHoldDeadline else { continue }
            holdTimers[key] = Task { [weak self] in
                do {
                    try await Task.sleep(until: deadline, clock: .continuous)
                    // Woken late, the release may be waiting to be handled: a tap must not become a hold.
                    if deadline.duration(to: .now) > .milliseconds(80) { try await Task.sleep(for: .milliseconds(40)) }
                } catch { return }
                self?.holdTimerFired(for: key)
            }
        }
    }

    private func holdTimerFired(for key: ModifierShortcut) {
        holdTimers[key] = nil
        guard !isSuspended else { return }
        if pointer() != pressPointer || !allowsQuietHold() {
            _ = recognizers[key]?.process(.deferHold)
        }
        guard let output = recognizers[key]?.process(.holdTimerElapsed) else { return }
        dispatch(output, for: key)
        syncHoldTimers() // re-arms if the timer woke before the deadline or the hold was deferred
        syncScrollMonitors()
    }

    /// While a hold is active, checks the physical modifier state so a
    /// release the event monitors never saw (Secure Input, another event tap)
    /// cannot leave the hold, and its microphone, stuck.
    private func syncHoldPoll() {
        let holding = !isSuspended && recognizers.values.contains { $0.isHolding }
        guard holding != (holdPoll != nil) else { return }
        if holding {
            holdPoll = Task { [weak self] in
                while !Task.isCancelled {
                    do { try await Task.sleep(for: Self.holdPollInterval) } catch { return }
                    self?.pollHeldModifiers()
                }
            }
        } else {
            holdPoll?.cancel()
            holdPoll = nil
        }
    }

    static let holdPollInterval: Duration = .milliseconds(250)

    private func pollHeldModifiers() {
        let flags = currentFlags()
        for key in Array(recognizers.keys) where recognizers[key]?.isHolding == true && !flags.contains(key.flag) {
            guard let output = recognizers[key]?.process(.resync(modifierDown: false)) else { continue }
            // The missed release also left `lastFlags` stale; without this the
            // next press of the modifier would not register as a press.
            lastFlags.remove(key.flag)
            dispatch(output, for: key)
        }
        syncHoldTimers()
        syncScrollMonitors()
    }

    private var hasActiveCandidate: Bool {
        recognizers.values.contains { $0.candidateStartedAt != nil }
    }

    private func syncScrollMonitors() {
        let shouldMonitor = isRunning && !isSuspended && hasActiveCandidate
        if shouldMonitor {
            guard globalScrollMonitor == nil && localScrollMonitor == nil else { return }
            globalScrollMonitor = NSEvent.addGlobalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                MainActor.assumeIsolated {
                    self?.process(event)
                }
            }
            localScrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                MainActor.assumeIsolated {
                    self?.process(event)
                }
                return event
            }
        } else {
            if let globalScrollMonitor { NSEvent.removeMonitor(globalScrollMonitor) }
            if let localScrollMonitor { NSEvent.removeMonitor(localScrollMonitor) }
            globalScrollMonitor = nil
            localScrollMonitor = nil
        }
    }

    #if DEBUG || RASC_EFFICIENCY_BENCHMARK
    func benchmarkProcess(_ event: NSEvent) {
        process(event)
    }
    #endif

    private func process(_ event: NSEvent) {
        guard !isSuspended else {
            if event.type == .flagsChanged { lastFlags = relevantFlags(event) }
            return
        }
        switch event.type {
        case .flagsChanged:
            let next = relevantFlags(event)
            let pressed = next.subtracting(lastFlags)
            let released = lastFlags.subtracting(next)
            lastFlags = next
            if !pressed.isEmpty { pressPointer = pointer() }
            for modifier in ModifierShortcut.allCases {
                if pressed.contains(modifier.flag) {
                    let others = !next.subtracting(modifier.flag).isEmpty
                    deliver(.modifierPressed(modifier, otherModifiersDown: others))
                    // Pressed during a drag, the modifier belongs to the drag (⌥ copies).
                    if pressPointer?.isPressed == true { deliver(.otherInput) }
                }
                if released.contains(modifier.flag) {
                    deliver(.modifierReleased(modifier, otherModifiersDown: !next.isEmpty), at: .now - Self.delay(of: event))
                }
            }
        case .keyDown:
            if event.keyCode == 53 {
                deliver(.escapeKeyDown)
            } else {
                deliver(.otherKeyDown)
            }
        case .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel:
            deliver(.otherInput)
        default:
            break
        }
        syncHoldTimers()
        syncScrollMonitors()
    }

    /// How late an event is handled. A busy main thread must not turn a tap into something longer.
    static func delay(of event: NSEvent, now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Duration {
        let delay = now - event.timestamp
        return delay > 0 && delay < 10 ? .seconds(delay) : .zero
    }

    private func relevantFlags(_ event: NSEvent) -> NSEvent.ModifierFlags {
        event.modifierFlags.intersection(ModifierShortcut.relevantMask)
    }

    private func currentFlags() -> NSEvent.ModifierFlags {
        NSEvent.modifierFlags.intersection(ModifierShortcut.relevantMask)
    }
}

/// Records a single modifier in a Settings control without triggering capture.
@MainActor
final class ModifierShortcutRecorderModel: ObservableObject {
    @Published private(set) var isRecording = false

    private nonisolated(unsafe) var monitor: Any?
    private var onAssign: ((ModifierShortcut?) -> Void)?
    private var pendingShortcut: ModifierShortcut?
    private var interfered = false

    deinit {
        if let monitor { NSEvent.removeMonitor(monitor) }
    }

    func begin(onAssign: @escaping (ModifierShortcut?) -> Void) {
        end()
        isRecording = true
        self.onAssign = onAssign
        pendingShortcut = nil
        interfered = false
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged, .keyDown]) { [weak self] event in
            let consume = MainActor.assumeIsolated {
                self?.handle(event) ?? false
            }
            return consume ? nil : event
        }
    }

    func end() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        isRecording = false
        onAssign = nil
        pendingShortcut = nil
        interfered = false
    }

    func cancel() { end() }

    func assign(_ shortcut: ModifierShortcut?) {
        onAssign?(shortcut)
        end()
    }

    /// Returns `true` when the event should be consumed while recording.
    private func handle(_ event: NSEvent) -> Bool {
        if event.type == .keyDown {
            if event.keyCode == 53 {
                cancel()
                return true
            }
            pendingShortcut = nil
            interfered = true
            return true
        }

        let relevant = event.modifierFlags.intersection(ModifierShortcut.relevantMask)
        if relevant.isEmpty {
            if !interfered, let pendingShortcut {
                assign(pendingShortcut)
                return false
            }
            pendingShortcut = nil
            interfered = false
            return false
        }

        if let exclusive = ModifierShortcut.exclusive(in: relevant) {
            if pendingShortcut == nil && !interfered {
                pendingShortcut = exclusive
            } else if pendingShortcut != exclusive {
                pendingShortcut = nil
                interfered = true
            }
        } else {
            pendingShortcut = nil
            interfered = true
        }
        return false
    }
}
