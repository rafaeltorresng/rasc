import Foundation
import Testing
@testable import Rasc

@MainActor
@Suite struct ScreenLockObserverTests {
    @Test func hearsLockAndUnlock() async throws {
        let prefix = "com.rafaeltorres.rasc.test.\(UUID().uuidString)."
        var heard: [Bool] = []
        let observer = ScreenLockObserver(prefix: prefix) { heard.append($0) }
        let center = DistributedNotificationCenter.default()
        for name in ["Locked", "Unlocked"] {
            center.postNotificationName(.init(prefix + name), object: nil, deliverImmediately: false)
        }
        let deadline = ContinuousClock.now + .seconds(10)
        while heard.count < 2, .now < deadline { try await Task.sleep(for: .milliseconds(20)) }
        #expect(heard == [true, false])
        withExtendedLifetime(observer) {}
    }
}
