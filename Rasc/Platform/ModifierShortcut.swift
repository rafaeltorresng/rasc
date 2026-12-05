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
        case .option: "Option (⌥)"
        case .control: "Control (⌃)"
        case .shift: "Shift (⇧)"
        case .command: "Command (⌘)"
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
struct ModifierTapRecognizer: Equatable {
    enum Input: Equatable {
        case modifierPressed(ModifierShortcut, otherModifiersDown: Bool)
        case modifierReleased(ModifierShortcut, otherModifiersDown: Bool)
        case otherKeyDown
        case otherInput
        case reset
    }

    var shortcut: ModifierShortcut?
    var maximumTapDuration: Duration = .milliseconds(400)
    private(set) var candidateStartedAt: ContinuousClock.Instant?
    private(set) var interfered = false

    init(shortcut: ModifierShortcut? = nil, maximumTapDuration: Duration = .milliseconds(400)) {
        self.shortcut = shortcut
        self.maximumTapDuration = maximumTapDuration
    }

    /// Returns true only for a clean press and release of the configured
    /// modifier, with no other modifier, key or pointer input in between and
    /// within the tap threshold.
    @discardableResult
    mutating func handle(_ input: Input, at now: ContinuousClock.Instant = .now) -> Bool {
        switch input {
        case let .modifierPressed(modifier, otherModifiersDown):
            guard modifier == shortcut else {
                if candidateStartedAt != nil { interfered = true }
                return false
            }
            if candidateStartedAt != nil {
                // Keep prior interference sticky until a release or explicit reset.
                interfered = true
                return false
            }
            candidateStartedAt = now
            interfered = otherModifiersDown
            return false

        case let .modifierReleased(modifier, otherModifiersDown):
            guard modifier == shortcut, let started = candidateStartedAt else { return false }
            let elapsed = started.duration(to: now)
            let isCleanTap = !interfered
                && !otherModifiersDown
                && elapsed >= .zero
                && elapsed <= maximumTapDuration
            reset()
            return isCleanTap

        case .otherKeyDown, .otherInput:
            if candidateStartedAt != nil { interfered = true }
            return false

        case .reset:
            reset()
            return false
        }
    }

    private mutating func reset() {
        candidateStartedAt = nil
        interfered = false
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
    private var lastFlags: NSEvent.ModifierFlags = []
    private let trustProvider: () -> Bool
    private var startedWithTrust = false

    init(trustProvider: @escaping () -> Bool = { AXIsProcessTrusted() }) {
        self.trustProvider = trustProvider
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

    func start(bindings: [ModifierShortcut: () -> Void]) {
        guard !bindings.isEmpty else {
            stop()
            return
        }
        let currentlyTrusted = trustProvider()
        // Recreate the global monitor whenever Accessibility trust flips so
        // pre-grant dead global monitors begin receiving external events live.
        if isRunning, Set(bindings.keys) == Set(recognizers.keys), currentlyTrusted == startedWithTrust {
            handlers = bindings
            return
        }
        stop()
        startedWithTrust = currentlyTrusted
        monitorGeneration &+= 1
        recognizers = Dictionary(uniqueKeysWithValues: bindings.keys.map { ($0, ModifierTapRecognizer(shortcut: $0)) })
        handlers = bindings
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
        lastFlags = []
        startedWithTrust = false
    }

    func reset() {
        resetRecognizers()
        syncScrollMonitors()
        lastFlags = currentFlags()
    }

    /// Marks non-modifier key input when an external handler (such as Carbon
    /// hotkeys) consumes a chord before the global `keyDown` monitor receives it.
    func noteOtherKeyDown() {
        for key in recognizers.keys {
            _ = recognizers[key]?.handle(.otherKeyDown)
        }
        syncScrollMonitors()
    }

    private func resetRecognizers() {
        for key in recognizers.keys {
            _ = recognizers[key]?.handle(.reset)
        }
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
            let activeKeys = Array(recognizers.keys)
            for modifier in ModifierShortcut.allCases {
                if pressed.contains(modifier.flag) {
                    let others = !next.subtracting(modifier.flag).isEmpty
                    for key in activeKeys {
                        _ = recognizers[key]?.handle(.modifierPressed(modifier, otherModifiersDown: others))
                    }
                }
                if released.contains(modifier.flag) {
                    let others = !next.isEmpty
                    for key in activeKeys {
                        if recognizers[key]?.handle(.modifierReleased(modifier, otherModifiersDown: others)) == true {
                            handlers[key]?()
                        }
                    }
                }
            }
        case .keyDown:
            if event.keyCode == 53 {
                resetRecognizers()
            } else {
                noteOtherKeyDown()
            }
        case .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel:
            for key in recognizers.keys {
                _ = recognizers[key]?.handle(.otherInput)
            }
        default:
            break
        }
        syncScrollMonitors()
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
