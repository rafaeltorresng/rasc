import RascCore
import AppKit
import SwiftUI

/// Horizontal color swatch picker with fluid ring selection, adaptive contrast
/// checkmarks, and an integrated freeform system color slot.
struct RascSwatchPicker: View {
    let title: String
    let swatches: [CustomThemeSwatch]
    @Binding var selection: ThemeColor
    let customHelp: String
    let customLabel: String

    @Environment(\.rascPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var ringNamespace

    private var selectedSwatch: CustomThemeSwatch? {
        swatches.first { $0.color.isApproximatelyEqual(to: selection) }
    }

    private var isCustomSelected: Bool {
        selectedSwatch == nil
    }

    private var activeLabel: String {
        selectedSwatch?.name ?? String(localized: "Custom", comment: "A theme or color chosen by the person")
    }

    private var ringAnimation: Animation? {
        reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.78)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(palette.noteText(for: colorScheme))

                Spacer(minLength: 8)

                HStack(spacing: 6) {
                    Text(activeLabel)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(palette.secondaryText(for: colorScheme))

                    Text(verbatim: "·")
                        .font(.system(size: 11))
                        .foregroundStyle(palette.tertiaryText(for: colorScheme))
                        .accessibilityHidden(true)

                    Text(selection.hexString)
                        .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(palette.metadataText(for: colorScheme))
                }
                .lineLimit(1)
            }

            HStack(spacing: 8) {
                ForEach(swatches) { swatch in
                    let isSelected = selectedSwatch?.id == swatch.id
                    SwatchCircleButton(
                        swatch: swatch,
                        isSelected: isSelected,
                        ringColor: palette.noteText(for: colorScheme),
                        ringNamespace: ringNamespace,
                        reduceMotion: reduceMotion
                    ) {
                        withAnimation(ringAnimation) {
                            selection = swatch.color
                        }
                    }
                }

                Rectangle()
                    .fill(palette.border(for: colorScheme).opacity(0.6))
                    .frame(width: 1, height: 18)
                    .padding(.horizontal, 2)
                    .accessibilityHidden(true)

                CustomFreeformSwatchSlot(
                    help: customHelp,
                    label: customLabel,
                    selection: $selection,
                    isSelected: isCustomSelected,
                    ringColor: palette.noteText(for: colorScheme),
                    ringNamespace: ringNamespace,
                    reduceMotion: reduceMotion
                )
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .contain)
    }
}

private struct SwatchCircleButton: View {
    let swatch: CustomThemeSwatch
    let isSelected: Bool
    let ringColor: Color
    let ringNamespace: Namespace.ID
    let reduceMotion: Bool
    let action: () -> Void

    @State private var isHovered = false

    private var checkmarkColor: Color {
        swatch.color.relativeLuminance > 0.45
            ? Color.black.opacity(0.80)
            : Color.white
    }

    private var innerBorderColor: Color {
        swatch.color.relativeLuminance > 0.55
            ? Color.black.opacity(0.16)
            : Color.white.opacity(0.18)
    }

    var body: some View {
        Button(action: action) {
            ZStack {
                if isSelected {
                    Circle()
                        .strokeBorder(ringColor, lineWidth: 2)
                        .frame(width: 31, height: 31)
                        .matchedGeometryEffect(id: "selectionRing", in: ringNamespace)
                }

                Circle()
                    .fill(Color(nsColor: swatch.color.nsColor))
                    .frame(width: 24, height: 24)
                    .overlay {
                        Circle()
                            .strokeBorder(innerBorderColor, lineWidth: 1)
                    }
                    .overlay {
                        if isSelected {
                            Image(systemName: "checkmark")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(checkmarkColor)
                                .transition(reduceMotion ? .opacity : .scale(scale: 0.65).combined(with: .opacity))
                        }
                    }
                    .scaleEffect(isHovered && !isSelected ? 1.08 : 1.0)
            }
            .frame(width: 31, height: 31)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: isHovered)
        .help(Text(verbatim: "\(swatch.name) (\(swatch.color.hexString))"))
        .accessibilityLabel(Text(verbatim: "\(swatch.name), \(swatch.color.hexString)"))
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : [.isButton])
    }
}

private struct CustomFreeformSwatchSlot: View {
    let help: String
    let label: String
    @Binding var selection: ThemeColor
    let isSelected: Bool
    let ringColor: Color
    let ringNamespace: Namespace.ID
    let reduceMotion: Bool

    @Environment(\.rascPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered = false

    private var customIconColor: Color {
        guard isSelected else { return palette.secondaryText(for: colorScheme) }
        return selection.relativeLuminance > 0.45
            ? Color.black.opacity(0.80)
            : Color.white
    }

    var body: some View {
        Button {
            FreeformColorPanelCoordinator.shared.present(initialColor: selection.nsColor) { chosen in
                selection = chosen
            }
        } label: {
            ZStack {
                if isSelected {
                    Circle()
                        .strokeBorder(ringColor, lineWidth: 2)
                        .frame(width: 31, height: 31)
                        .matchedGeometryEffect(id: "selectionRing", in: ringNamespace)
                }

                Circle()
                    .fill(
                        isSelected
                            ? AnyShapeStyle(Color(nsColor: selection.nsColor))
                            : AnyShapeStyle(
                                AngularGradient(
                                    colors: [
                                        Color(red: 0.90, green: 0.45, blue: 0.40),
                                        Color(red: 0.92, green: 0.74, blue: 0.38),
                                        Color(red: 0.48, green: 0.78, blue: 0.56),
                                        Color(red: 0.42, green: 0.64, blue: 0.90),
                                        Color(red: 0.74, green: 0.52, blue: 0.88),
                                        Color(red: 0.90, green: 0.45, blue: 0.40),
                                    ],
                                    center: .center
                                )
                                .opacity(0.28)
                            )
                    )
                    .frame(width: 24, height: 24)
                    .overlay {
                        Circle()
                            .strokeBorder(
                                palette.border(for: colorScheme).opacity(isSelected ? 0.55 : 0.85),
                                lineWidth: 1
                            )
                    }
                    .overlay {
                        Image(systemName: isSelected ? "checkmark" : "eyedropper")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(customIconColor)
                    }
                    .scaleEffect(isHovered ? 1.08 : 1.0)
            }
            .frame(width: 31, height: 31)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: isHovered)
        .help(help)
        .accessibilityLabel(label)
        .accessibilityValue(selection.hexString)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : [.isButton])
    }
}

@MainActor
private final class FreeformColorPanelCoordinator: NSObject {
    static let shared = FreeformColorPanelCoordinator()
    private var onColorChange: ((ThemeColor) -> Void)?

    func present(initialColor: NSColor, onColorChange: @escaping (ThemeColor) -> Void) {
        self.onColorChange = nil
        let panel = NSColorPanel.shared
        panel.showsAlpha = false
        panel.color = initialColor
        panel.setTarget(self)
        panel.setAction(#selector(handleColorPanelChange(_:)))
        self.onColorChange = onColorChange
        panel.orderFront(nil)
    }

    @objc private func handleColorPanelChange(_ sender: NSColorPanel) {
        guard let chosen = ThemeColor(sender.color) else { return }
        onColorChange?(chosen)
    }
}
