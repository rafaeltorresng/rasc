import Foundation

/// Hears the screen lock and unlock at once. A distributed notification otherwise waits, by default,
/// until the app is active again, and Rasc is rarely the active app.
@MainActor
final class ScreenLockObserver: NSObject {
    private let onChange: (_ isLocked: Bool) -> Void

    init(
        center: DistributedNotificationCenter = .default(), prefix: String = "com.apple.screenIs",
        onChange: @escaping (_ isLocked: Bool) -> Void
    ) {
        self.onChange = onChange
        super.init()
        for (name, action) in [("Locked", #selector(locked)), ("Unlocked", #selector(unlocked))] {
            center.addObserver(
                self, selector: action, name: .init(prefix + name), object: nil,
                suspensionBehavior: .deliverImmediately
            )
        }
    }

    deinit { DistributedNotificationCenter.default().removeObserver(self) }

    // Delivered where the observer registered: the main thread.
    @objc private func locked() { onChange(true) }
    @objc private func unlocked() { onChange(false) }
}
