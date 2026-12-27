import RascCore
import SwiftUI

enum RascMotion {
    static let microDuration: Double = 0.15
    static let selectionDuration: Double = 0.135
    static let bodyContentDuration: Double = 0.2
    static let surfaceDuration: Double = 0.2
    static let morphDuration: Double = 0.3
    static let heroSettleDuration: Double = 0.5

    static let micro = Animation.easeOut(duration: microDuration)
    static let surface = Animation.easeOut(duration: surfaceDuration)
    static let morph = Animation.spring(response: 0.32, dampingFraction: 0.86)
    static let heroSettle = Animation.easeOut(duration: heroSettleDuration)
    /// Press feedback: a short, well-damped spring with no visible overshoot.
    static let keycapPress = Animation.spring(response: 0.22, dampingFraction: 0.92)

    static func micro(reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : micro
    }

    static func selection(reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : .easeOut(duration: selectionDuration)
    }

    static func bodyContentAnimation(reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : .easeOut(duration: bodyContentDuration)
    }

    static func surface(reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : surface
    }

    static func morph(reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : morph
    }

    static func heroSettle(reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : heroSettle
    }

    static func stageTransition(reduceMotion: Bool) -> AnyTransition {
        if reduceMotion {
            return .opacity
        }
        return .opacity.combined(with: .scale(scale: 0.985))
    }
}
