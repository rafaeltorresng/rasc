import Foundation

/// The first key searches at once; keys arriving in a burst wait for each other.
struct SearchPace {
    private var lastKeyAt: ContinuousClock.Instant?

    mutating func delay(at now: ContinuousClock.Instant = .now) -> Duration? {
        defer { lastKeyAt = now }
        guard let lastKeyAt, lastKeyAt.duration(to: now) < .milliseconds(100) else { return nil }
        return .milliseconds(30)
    }
}
