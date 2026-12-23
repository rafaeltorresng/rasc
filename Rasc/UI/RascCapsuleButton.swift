import SwiftUI

/// The one button every capsule uses, in the notch, under the menu bar, and at the bottom of the screen:
/// a pill of the surface's own color that deepens under the pointer and gives a little when pressed.
struct RascCapsuleButtonStyle: ButtonStyle {
    static let height: CGFloat = 26

    let fill: Color
    let hoverFill: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        Surface(style: self, configuration: configuration, reduceMotion: reduceMotion)
    }

    /// A style is rebuilt on every update, so hover lives in a view of its own.
    private struct Surface: View {
        let style: RascCapsuleButtonStyle
        let configuration: Configuration
        let reduceMotion: Bool
        @State private var isHovered = false

        var body: some View {
            let isLit = isHovered || configuration.isPressed
            configuration.label
                .frame(minWidth: RascCapsuleButtonStyle.height, minHeight: RascCapsuleButtonStyle.height)
                .background(isLit ? style.hoverFill : style.fill, in: Capsule(style: .continuous))
                .scaleEffect(configuration.isPressed && !reduceMotion ? 0.95 : 1)
                // The target reaches past the pill, so a near miss still counts.
                .contentShape(Capsule().inset(by: -4))
                .onHover { isHovered = $0 }
                .animation(.easeOut(duration: 0.12), value: isLit)
                .animation(.easeOut(duration: 0.12), value: style.fill)
                .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
        }
    }
}
