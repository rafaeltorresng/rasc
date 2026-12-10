import RascCore
import SwiftUI

enum ShortcutKeycapStyle {
    case compact
    case standard
    case prominent
}

struct ShortcutKeycapView: View {
    let label: String
    var style: ShortcutKeycapStyle = .standard
    var isPressed: Bool = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.rascPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered = false

    var body: some View {
        HStack(spacing: keySpacing) {
            ForEach(Array(tokens.enumerated()), id: \.offset) { _, token in
                singleKeycap(token)
            }
        }
        .animation(reduceMotion ? nil : RascMotion.keycapPress, value: isPressed)
        .animation(RascMotion.micro(reduceMotion: reduceMotion), value: isHovered)
        .onHover { isHovered = $0 }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Shortcut \(label)")
    }

    private var tokens: [String] {
        Self.tokens(in: label)
    }

    nonisolated static func tokens(in label: String) -> [String] {
        let parts = label.split(separator: " ").map(String.init).filter { !$0.isEmpty }
        if parts.count > 1 {
            return parts.flatMap(splitModifiers)
        }
        return splitModifiers(label)
    }

    private nonisolated static let modifierGlyphs: Set<Character> = ["⌘", "⌥", "⇧", "⌃", "🌐"]

    private nonisolated static func splitModifiers(_ token: String) -> [String] {
        var tokens: [String] = []
        var current = ""
        for character in token {
            if modifierGlyphs.contains(character) {
                if !current.isEmpty {
                    tokens.append(current)
                    current = ""
                }
                tokens.append(String(character))
            } else {
                current.append(character)
            }
        }
        if !current.isEmpty {
            tokens.append(current)
        }
        return tokens
    }

    private var keySpacing: CGFloat {
        switch style {
        case .compact: 4
        case .standard: 6
        case .prominent: 8
        }
    }

    @ViewBuilder
    private func singleKeycap(_ token: String) -> some View {
        let pressed = isPressed
        let elevated = isHovered && !pressed

        Text(token)
            .font(font)
            .foregroundStyle(.primary)
            .padding(.horizontal, horizontalPadding)
            .padding(.vertical, verticalPadding)
            .background {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(palette.raisedFill(for: colorScheme))
                    .shadow(
                        color: .black.opacity(shadowOpacity(pressed: pressed, elevated: elevated)),
                        radius: shadowRadius(pressed: pressed, elevated: elevated),
                        y: shadowOffset(pressed: pressed, elevated: elevated)
                    )
                    .overlay {
                        RoundedRectangle(cornerRadius: cornerRadius - 1, style: .continuous)
                            .strokeBorder(
                                palette.innerHighlight(for: colorScheme),
                                lineWidth: 0.5
                            )
                            .padding(1)
                    }
            }
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(
                        palette.border(for: colorScheme).opacity(borderOpacityMultiplier),
                        lineWidth: 1
                    )
            }
            .scaleEffect(scale(pressed: pressed))
            .offset(y: pressed ? 1 : (elevated ? -0.5 : 0))
    }

    private var font: Font {
        switch style {
        case .compact:
            .caption.monospaced().weight(.semibold)
        case .standard:
            .callout.monospaced().weight(.medium)
        case .prominent:
            .title3.monospaced().weight(.medium)
        }
    }

    private var horizontalPadding: CGFloat {
        switch style {
        case .compact: 6
        case .standard: 10
        case .prominent: 16
        }
    }

    private var verticalPadding: CGFloat {
        switch style {
        case .compact: 3
        case .standard: 7
        case .prominent: 10
        }
    }

    private var cornerRadius: CGFloat {
        switch style {
        case .compact: 5
        case .standard: 8
        case .prominent: 10
        }
    }

    private var borderOpacityMultiplier: Double {
        switch style {
        case .compact: 0.82
        case .standard: 0.92
        case .prominent: 1
        }
    }

    private func scale(pressed: Bool) -> CGFloat {
        guard !reduceMotion else { return 1 }
        if pressed { return 0.975 }
        return 1
    }

    private func shadowOpacity(pressed: Bool, elevated: Bool) -> Double {
        if pressed { return 0.025 }
        if elevated { return 0.11 }
        return 0.075
    }

    private func shadowRadius(pressed: Bool, elevated: Bool) -> CGFloat {
        if pressed { return 0.5 }
        if elevated { return 6 }
        return 4
    }

    private func shadowOffset(pressed: Bool, elevated: Bool) -> CGFloat {
        if pressed { return 0 }
        if elevated { return 3 }
        return 2
    }
}
