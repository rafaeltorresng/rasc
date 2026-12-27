import AppKit

/// Looks at the clipboard's change count twice a second, and not at all while the Mac sleeps,
/// is locked or belongs to another user. Reading the count reads nothing that was copied.
/// AppKit only, so `Scripts/measure-clipboard-idle.swift` can measure this very code.
@MainActor
final class ClipboardWatcher {
    private enum Pause { case sleep, screen, lock, session }

    private let pasteboard: NSPasteboard
    private let frontApp: () -> String?
    private let onChange: ([String]) -> Void
    private var timer: Timer?
    private var lastCount = 0
    private var frontApps: [String] = []
    private var pauses: Set<Pause> = []
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private(set) var isRunning = false

    var isPolling: Bool { timer != nil }

    init(
        pasteboard: NSPasteboard,
        frontApp: @escaping () -> String? = { NSWorkspace.shared.frontmostApplication?.bundleIdentifier },
        onChange: @escaping ([String]) -> Void
    ) {
        self.pasteboard = pasteboard
        self.frontApp = frontApp
        self.onChange = onChange
    }

    func start() {
        guard !isRunning else { return }
        isRunning = true
        let workspace = NSWorkspace.shared.notificationCenter
        observe(workspace, NSWorkspace.willSleepNotification) { $0.pause(.sleep) }
        observe(workspace, NSWorkspace.didWakeNotification) { $0.resume(.sleep) }
        observe(workspace, NSWorkspace.screensDidSleepNotification) { $0.pause(.screen) }
        observe(workspace, NSWorkspace.screensDidWakeNotification) { $0.resume(.screen) }
        observe(workspace, NSWorkspace.sessionDidResignActiveNotification) { $0.pause(.session) }
        observe(workspace, NSWorkspace.sessionDidBecomeActiveNotification) { $0.resume(.session) }
        let distributed = DistributedNotificationCenter.default()
        observe(distributed, Notification.Name("com.apple.screenIsLocked")) { $0.pause(.lock) }
        observe(distributed, Notification.Name("com.apple.screenIsUnlocked")) { $0.resume(.lock) }
        // A password manager may be left before the next look, so every app passed through counts.
        observe(workspace, NSWorkspace.didActivateApplicationNotification) { watcher in
            if let app = watcher.frontApp() { watcher.frontApps.append(app) }
        }
        schedule()
    }

    func stop() {
        guard isRunning else { return }
        isRunning = false
        timer?.invalidate()
        timer = nil
        pauses = []
        observers.forEach { $0.0.removeObserver($0.1) }
        observers = []
    }

    /// What is on the clipboard now is not recorded: it was copied before anyone asked for history.
    private func schedule() {
        lastCount = pasteboard.changeCount
        frontApps = frontApp().map { [$0] } ?? []
        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        timer.tolerance = 0.25
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func tick() {
        let count = pasteboard.changeCount
        // One read: an app activated after it is added by the activation observer.
        let front = frontApp().map { [$0] } ?? []
        let apps = frontApps + front
        frontApps = front
        guard count != lastCount else { return }
        lastCount = count
        onChange(apps)
    }

    private func pause(_ reason: Pause) {
        pauses.insert(reason)
        timer?.invalidate()
        timer = nil
    }

    private func resume(_ reason: Pause) {
        guard pauses.remove(reason) != nil, pauses.isEmpty, timer == nil else { return }
        schedule()
    }

    private func observe(_ center: NotificationCenter, _ name: Notification.Name, _ action: @escaping @MainActor (ClipboardWatcher) -> Void) {
        let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                if let self { action(self) }
            }
        }
        observers.append((center, token))
    }
}
