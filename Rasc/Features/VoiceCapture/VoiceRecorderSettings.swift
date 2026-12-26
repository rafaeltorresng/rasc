import AppKit
import SwiftUI

/// Settings for how the recorder looks, with a small drawing of the screen that always shows the result.
struct VoiceRecorderSettingsSection: View {
    @ObservedObject var capture: VoiceCapture
    var hasNotch = NSScreen.screens.contains {
        NotchSurfaceGeometry.hasUsableNotch(for: NotchScreenDescriptor(screen: $0))
    }

    private var positionDetail: String {
        switch capture.recorderPosition {
        case .top:
            hasNotch
                ? String(localized: "Grows out of the notch. On other displays it sits under the menu bar. Point at it for controls.")
                : String(localized: "Sits under the menu bar. Point at it for controls.")
        case .bottom:
            String(localized: "Floats above the Dock.")
        }
    }

    private var showsWordsRow: Bool {
        capture.recorderPosition == .top || capture.recorderStyle == .full
    }

    var body: some View {
        SettingsSectionCard(title: String(localized: "Recorder")) {
            EmptyView()
        } content: {
            VoiceRecorderPreview(
                position: capture.recorderPosition,
                style: capture.recorderStyle,
                showsWords: capture.recorderShowsWords,
                hasNotch: hasNotch
            )
            .padding(10)

            SettingsRowDivider()

            SettingsRow(title: String(localized: "Position"), subtitle: positionDetail) {
                Picker("Position", selection: Binding(
                    get: { capture.recorderPosition },
                    set: { capture.setRecorderPosition($0) }
                )) {
                    ForEach(VoiceRecorderPosition.allCases) { Text($0.title(hasNotch: hasNotch)).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .accessibilityLabel("Recorder position")
                .accessibilityHint(positionDetail)
            }

            if capture.recorderPosition == .bottom {
                SettingsRowDivider()
                SettingsRow(
                    title: String(localized: "Style"),
                    subtitle: capture.recorderStyle == .full
                        ? String(localized: "Shows the words, the time and the controls.")
                        : String(localized: "Just the ink and the time. Point at it for controls.")
                ) {
                    Picker("Style", selection: Binding(
                        get: { capture.recorderStyle },
                        set: { capture.setRecorderStyle($0) }
                    )) {
                        ForEach(VoiceRecorderStyle.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                    .accessibilityLabel("Recorder style")
                }
            }

            if showsWordsRow {
                SettingsRowDivider()
                SettingsRow(
                    title: String(localized: "Show words as you speak"),
                    subtitle: String(localized: "A live draft while you talk. The final text can differ.")
                ) {
                    Toggle("Show words as you speak", isOn: Binding(
                        get: { capture.recorderShowsWords },
                        set: { capture.setRecorderShowsWords($0) }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                }
            }
        }
    }
}

/// Shown only while Meeting is available.
struct MeetingSettingsSection: View {
    @State private var offersOnCall = MeetingCallOfferStore.isEnabled()

    var body: some View {
        SettingsSectionCard(title: String(localized: "Meetings")) {
            EmptyView()
        } content: {
            SettingsRow(title: MeetingCopy.callOfferSetting, subtitle: MeetingCopy.callOfferSettingDetail) {
                Toggle(MeetingCopy.callOfferSetting, isOn: $offersOnCall)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .onChange(of: offersOnCall) { _, value in MeetingCallOfferStore.set(value) }
            }
        }
    }
}

/// Still by default; the ink moves while the pointer rests on it.
struct VoiceRecorderPreview: View {
    let position: VoiceRecorderPosition
    let style: VoiceRecorderStyle
    let showsWords: Bool
    let hasNotch: Bool

    @Environment(\.rascPalette) private var palette
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false
    @StateObject private var model = NotchSurfaceModel()

    private static let words = String(localized: "send the proposal today")
    private static let size = CGSize(width: 760, height: 190)
    private static let scale: CGFloat = 0.74

    var body: some View {
        Rectangle()
            .fill(palette.subtleFill(for: scheme))
            .frame(height: Self.size.height * Self.scale)
            .overlay {
                screen
                    .frame(width: Self.size.width, height: Self.size.height)
                    .scaleEffect(Self.scale)
            }
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(palette.border(for: scheme).opacity(0.6), lineWidth: 1)
        }
        .rascDrawnFrozenTime(isHovered && !reduceMotion ? nil : 0.78)
        .onHover { isHovered = $0 }
        .onAppear(perform: sync)
        .onChange(of: [position.rawValue, "\(showsWords)"]) { sync() }
        .animation(RascMotion.morph(reduceMotion: reduceMotion), value: position)
        .animation(RascMotion.morph(reduceMotion: reduceMotion), value: style)
        .animation(RascMotion.morph(reduceMotion: reduceMotion), value: showsWords)
        .allowsHitTesting(true)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Preview of the recorder")
    }

    private var screen: some View {
        ZStack(alignment: .top) {
            Color.clear
            Rectangle()
                .fill(palette.noteText(for: scheme).opacity(0.05))
                .frame(height: 38)
            if hasNotch {
                UnevenRoundedRectangle(bottomLeadingRadius: 10, bottomTrailingRadius: 10, style: .continuous)
                    .fill(.black)
                    .frame(width: 186, height: 38)
            }
            if position == .top {
                NotchSurfaceView(model: model)
                    .padding(.top, hasNotch ? 0 : 46)
                    .allowsHitTesting(false)
                    .transition(.opacity)
            } else {
                VStack {
                    Spacer()
                    bottomCapsule
                        .padding(.bottom, 26)
                }
                .transition(.opacity)
            }
        }
    }

    private var bottomCapsule: some View {
        HStack(spacing: 10) {
            RascInkLine(level: 0.6, ink: palette.noteText(for: scheme), ghost: palette.secondaryText(for: scheme))
                .frame(width: RecorderCapsuleMetrics.markWidth, height: 22)
            if style == .full {
                Text(showsWords ? Self.words : String(localized: "Dictating"))
                    .font(.system(size: showsWords ? RecorderCapsuleMetrics.wordsSize : RecorderCapsuleMetrics.titleSize, weight: showsWords ? .regular : .semibold))
                    .foregroundStyle(palette.noteText(for: scheme))
                    .lineLimit(1)
                Spacer(minLength: 4)
            }
            Text(verbatim: "0:12")
                .font(.system(size: RecorderCapsuleMetrics.timeSize, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(palette.metadataText(for: scheme))
            if style == .full {
                HStack(spacing: 6) {
                    ForEach([RascInkGlyph.Kind.stop, .cross], id: \.self) { kind in
                        RascInkGlyph(kind: kind, ink: kind == .stop ? palette.noteText(for: scheme) : palette.secondaryText(for: scheme), size: kind == .stop ? 12 : 11)
                            .frame(width: RascCapsuleButtonStyle.height, height: RascCapsuleButtonStyle.height)
                            .background(palette.subtleFill(for: scheme), in: Circle())
                    }
                }
            }
        }
        .padding(.leading, RecorderCapsuleMetrics.leading)
        .padding(.trailing, style == .full ? RecorderCapsuleMetrics.trailing : RecorderCapsuleMetrics.compactTrailing)
        .frame(width: style == .full ? 380 : nil, height: style == .full ? 48 : 40)
        .fixedSize()
        .recorderCapsuleChrome()
    }

    private func sync() {
        let frame = CGRect(x: 0, y: 0, width: Self.size.width, height: 900)
        let side = (Self.size.width - 186) / 2
        let descriptor = hasNotch
            ? NotchScreenDescriptor(
                frame: frame, visibleFrame: frame.insetBy(dx: 0, dy: 38), safeAreaInsetsTop: 38,
                auxiliaryTopLeftArea: CGRect(x: 0, y: 862, width: side, height: 38),
                auxiliaryTopRightArea: CGRect(x: side + 186, y: 862, width: side, height: 38)
            )
            : NotchScreenDescriptor(frame: frame, visibleFrame: frame)
        let state = NotchSurfaceDisplayState.listening(
            modeLabel: String(localized: "Dictating"), elapsedSeconds: 12, level: 0.6,
            liveText: showsWords ? Self.words : nil, isSecureInput: false
        )
        model.apply(
            displayState: state,
            layout: NotchSurfaceGeometry.layout(for: state.layoutKind, screen: descriptor),
            actions: .none
        )
        model.setPresented(true)
    }
}

/// Sizes the bottom recorder and its preview in Settings must share.
enum RecorderCapsuleMetrics {
    static let titleSize: CGFloat = 13
    static let wordsSize: CGFloat = 12.5
    static let timeSize: CGFloat = 11.5
    static let leading: CGFloat = 14
    /// Leaves the last round button concentric with the end of the capsule.
    static let trailing: CGFloat = 11
    static let compactTrailing: CGFloat = 16
    static let markWidth: CGFloat = 34
    static let maximumWidth: CGFloat = 440
}

/// Paper capsule shared by the bottom recorder and its preview.
private struct RecorderCapsuleChrome: ViewModifier {
    var borderColor: Color?
    @Environment(\.rascPalette) private var palette
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        let outline = Capsule(style: .circular)
        content
            .clipShape(outline)
            .background {
                outline
                    .fill(palette.raisedFill(for: scheme))
                    .shadow(color: .black.opacity(scheme == .dark ? 0.34 : 0.13), radius: 10, y: 4)
            }
            .overlay {
                outline
                    .strokeBorder(borderColor ?? palette.border(for: scheme), lineWidth: contrast == .increased ? 2 : 1)
                    .allowsHitTesting(false)
            }
    }
}

extension View {
    func recorderCapsuleChrome(borderColor: Color? = nil) -> some View {
        modifier(RecorderCapsuleChrome(borderColor: borderColor))
    }
}
