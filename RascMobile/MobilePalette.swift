import SwiftUI

enum MobilePalette {
    static let paperLight = Color(red: 247 / 255, green: 245 / 255, blue: 240 / 255)
    static let paperDark = Color(red: 30 / 255, green: 30 / 255, blue: 29 / 255)
    static let inkLight = Color(red: 36 / 255, green: 36 / 255, blue: 35 / 255)
    static let inkDark = Color(red: 247 / 255, green: 245 / 255, blue: 240 / 255)
    static let keepAccentLight = Color(red: 156 / 255, green: 66 / 255, blue: 31 / 255)
    static let keepFillLight = Color(red: 245 / 255, green: 229 / 255, blue: 218 / 255)
    static let keepAccentDark = Color(red: 240 / 255, green: 167 / 255, blue: 128 / 255)
    static let keepFillDark = Color(red: 56 / 255, green: 40 / 255, blue: 34 / 255)
    static let destructiveLight = Color(red: 179 / 255, green: 38 / 255, blue: 30 / 255)
    static let destructiveDark = Color(red: 1, green: 138 / 255, blue: 128 / 255)

    static func paper(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? paperDark : paperLight
    }

    static func ink(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? inkDark : inkLight
    }

    static func keepAccent(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? keepAccentDark : keepAccentLight
    }

    static func keepFill(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? keepFillDark : keepFillLight
    }

    static func destructive(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? destructiveDark : destructiveLight
    }
}

struct KeepButtonStyle: ButtonStyle {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 15, weight: .semibold))
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .foregroundStyle(MobilePalette.keepAccent(scheme))
            .background(MobilePalette.keepFill(scheme), in: Capsule())
            .opacity(isEnabled ? (configuration.isPressed ? 0.75 : 1) : 0.35)
    }
}
