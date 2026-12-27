import SwiftUI

/// Dynamic-Island-style silhouette anchored flush with the screen top edge in `.notch` mode.
/// Concave top corners ("ears") blend into the display bezel; bottom corners are continuous.
struct NotchSilhouetteShape: Shape {
    var topEarRadius: CGFloat
    var bottomCornerRadius: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(topEarRadius, bottomCornerRadius) }
        set {
            topEarRadius = newValue.first
            bottomCornerRadius = newValue.second
        }
    }

    func path(in rect: CGRect) -> Path {
        let ear = min(max(0, topEarRadius), rect.width / 4, rect.height / 2)
        let bottom = min(max(0, bottomCornerRadius), (rect.width - 2 * ear) / 2, rect.height - ear)

        var path = Path()
        // Start at top-left outer corner meeting the bezel.
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        // Concave top-left ear curving down into the left vertical edge.
        path.addQuadCurve(
            to: CGPoint(x: rect.minX + ear, y: rect.minY + ear),
            control: CGPoint(x: rect.minX + ear, y: rect.minY)
        )
        // Left vertical side down to bottom-left corner.
        path.addLine(to: CGPoint(x: rect.minX + ear, y: rect.maxY - bottom))
        // Smooth bottom-left corner.
        path.addQuadCurve(
            to: CGPoint(x: rect.minX + ear + bottom, y: rect.maxY),
            control: CGPoint(x: rect.minX + ear, y: rect.maxY)
        )
        // Bottom edge.
        path.addLine(to: CGPoint(x: rect.maxX - ear - bottom, y: rect.maxY))
        // Smooth bottom-right corner.
        path.addQuadCurve(
            to: CGPoint(x: rect.maxX - ear, y: rect.maxY - bottom),
            control: CGPoint(x: rect.maxX - ear, y: rect.maxY)
        )
        // Right vertical side up to top-right ear.
        path.addLine(to: CGPoint(x: rect.maxX - ear, y: rect.minY + ear))
        // Concave top-right ear flaring back to the bezel.
        path.addQuadCurve(
            to: CGPoint(x: rect.maxX, y: rect.minY),
            control: CGPoint(x: rect.maxX - ear, y: rect.minY)
        )
        path.closeSubpath()
        return path
    }
}

/// The outline of the surface on one frame of its motion.
private struct SurfaceFrame {
    var width: CGFloat
    var height: CGFloat
    var corner: CGFloat
    var ear: CGFloat
    var inset: CGFloat
}

/// Lays the surface out again on every animation frame. Animating a plain `.frame` moves the size but not
/// the position, so a centered surface would jump to one side and grow from there.
private struct MorphingSurface<Content: View>: View, Animatable {
    var frame: SurfaceFrame
    @ViewBuilder let content: (SurfaceFrame) -> Content

    nonisolated var animatableData: AnimatablePair<AnimatablePair<CGFloat, CGFloat>, AnimatablePair<CGFloat, AnimatablePair<CGFloat, CGFloat>>> {
        get { .init(.init(frame.width, frame.height), .init(frame.corner, .init(frame.ear, frame.inset))) }
        set {
            frame.width = newValue.first.first
            frame.height = newValue.first.second
            frame.corner = newValue.second.first
            frame.ear = newValue.second.second.first
            frame.inset = newValue.second.second.second
        }
    }

    var body: some View { content(frame) }
}

/// Shared surface rendered inside `NotchSurfacePanel`: black continuing the camera housing on a notched
/// display, a paper capsule under the menu bar elsewhere. Voice is always drawn as a line of ink.
struct NotchSurfaceView: View {
    @ObservedObject var model: NotchSurfaceModel
    @Environment(\.rascPalette) private var palette
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast

    private struct Inks {
        let primary, secondary, metadata, ghost, control, controlHover, prominent, prominentLabel: Color
    }

    private static let swap = NotchSurfaceMotion.swap
    private let metrics = NotchSurfaceMetrics.standard

    private var isNotch: Bool { model.layout.mode == .notch }

    private var inks: Inks {
        isNotch
            ? Inks(primary: .white, secondary: .white.opacity(0.78), metadata: .white.opacity(0.68), ghost: .white.opacity(0.7),
                   control: .white.opacity(0.14), controlHover: .white.opacity(0.24), prominent: .white, prominentLabel: .black)
            : Inks(primary: palette.noteText(for: scheme), secondary: palette.secondaryText(for: scheme),
                   metadata: palette.metadataText(for: scheme), ghost: palette.secondaryText(for: scheme),
                   control: palette.subtleFill(for: scheme), controlHover: palette.border(for: scheme),
                   prominent: palette.actionPrimaryFill(for: scheme), prominentLabel: palette.actionPrimaryLabel(for: scheme))
    }

    var body: some View {
        let state = model.displayState
        let layout = model.layout
        let motion = NotchSurfaceMotion.animation(reduceMotion: reduceMotion)

        Group {
            if !state.isIdle {
                surface(state: state, layout: layout)
                .onHover { model.actions.onHoverChanged?($0) }
                .onTapGesture {
                    // Anywhere on a running meeting opens it, not just the mark. Also while it starts or saves.
                    switch state {
                    case .meetingCompact, .meetingExpanded, .preparing, .transcribing: model.actions.onTapBody?()
                    default: break
                    }
                }
                .animation(reduceMotion ? nil : motion, value: layout)
                .animation(motion, value: model.isPresented)
                .animation(motion, value: contentKey)
                .accessibilityElement(children: .contain)
                .accessibilityLabel(state.accessibilityLabel)
                .accessibilityValue(state.accessibilityValue(
                    isMeetingPaused: model.isMeetingPaused, meetingWarning: model.meetingWarning
                ))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    /// Ticks and voice levels are left out: they redraw in place, without a transition.
    private var contentKey: String {
        "\(model.displayState.contentKey) \(model.isMeetingPaused) \(model.meetingWarning ?? "")"
    }

    // MARK: - Surface

    private func surface(state: NotchSurfaceDisplayState, layout: NotchSurfaceLayout) -> some View {
        let isOpen = model.isPresented
        // The question capsule is one row; everything else keeps its band and writes below it.
        let isOneRow = !isNotch && (layout.kind == .error || layout.kind == .callPrompt)
        let bandHeight = isNotch ? layout.notchBandHeight : min(layout.panelRect.height, metrics.floatingCapsuleCompactHeight)
        let bodyWidth = layout.panelRect.width - 2 * layout.topEarWidth - 2 * metrics.bodyInset
        let bodyHeight = isOneRow
            ? layout.panelRect.height
            : max(0, layout.panelRect.height - bandHeight - metrics.bodyBottomInset)

        return MorphingSurface(frame: target(for: layout, isOpen: isOpen)) { frame in
            ZStack(alignment: .topLeading) {
                if !isOneRow {
                    ZStack(alignment: .leading) {
                        leading(state)
                        trailing(state)
                        if !isNotch, layout.kind == .listeningControls {
                            // Placed where they end up; the capsule widens and uncovers them.
                            voiceControls(for: state)
                                .frame(width: layout.panelRect.width - metrics.floatingCapsuleInset - metrics.controlsInset, alignment: .trailing)
                                .transition(Self.swap)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, frame.ear + frame.inset)
                    .frame(width: frame.width, height: bandHeight, alignment: .leading)
                    .transition(Self.swap)
                }
                if layout.hasBody {
                    // Laid out at its final width and pinned to the leading edge: the shape uncovers it,
                    // and words never wrap again while it moves.
                    detail(state, kind: layout.kind)
                        .frame(width: bodyWidth, height: bodyHeight, alignment: .leading)
                        .padding(.leading, frame.ear + frame.inset)
                        .padding(.top, isOneRow ? 0 : bandHeight)
                        .id(bodyKey(state))
                        .transition(Self.swap)
                }
            }
            // Growing out of the housing, the shape leads and its content follows. A capsule fades in whole.
            .opacity(isOpen || !isNotch ? 1 : 0)
            .animation(isOpen ? .easeOut(duration: 0.16).delay(0.06) : .easeOut(duration: 0.1), value: isOpen)
            .frame(width: frame.width, height: frame.height, alignment: .topLeading)
            // What is leaving stays put inside the moving surface instead of on the screen behind it.
            .geometryGroup()
            .modifier(SurfaceChrome(
                isNotch: isNotch, frame: frame,
                fill: isNotch ? .black : palette.raisedFill(for: scheme),
                border: contrast == .increased
                    ? (isNotch ? .white.opacity(0.62) : inks.primary)
                    : (isNotch ? nil : palette.border(for: scheme)),
                borderWidth: contrast == .increased ? 1.5 : 1
            ))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            // The frame above already moves; letting positions animate too would pull the surface sideways.
            .transaction { $0.animation = nil }
        }
        .scaleEffect(isOpen || isNotch || reduceMotion ? 1 : 0.94, anchor: .top)
    }

    private func target(for layout: NotchSurfaceLayout, isOpen: Bool) -> SurfaceFrame {
        if isNotch {
            let closed = NotchSurfaceGeometry.collapsedSize(for: layout)
            return SurfaceFrame(
                width: isOpen ? layout.panelRect.width : closed.width,
                height: isOpen ? layout.panelRect.height : closed.height,
                corner: layout.hasBody && isOpen ? 20 : metrics.bottomCornerRadius,
                ear: isOpen ? layout.topEarWidth : 0,
                inset: layout.hasBody ? metrics.bodyInset : metrics.compactInset
            )
        }
        let inset = switch layout.kind {
        case .meetingCompact: metrics.meetingCapsuleInset
        case _ where layout.hasBody: metrics.bodyInset
        default: metrics.floatingCapsuleInset
        }
        return SurfaceFrame(
            width: layout.panelRect.width, height: layout.panelRect.height,
            corner: layout.hasBody ? 20 : layout.panelRect.height / 2, ear: 0, inset: inset
        )
    }

    /// The same key keeps the same content in place; a new one swaps it.
    private func bodyKey(_ state: NotchSurfaceDisplayState) -> String {
        switch state {
        case .meetingExpanded: "meeting"
        default: state.contentKey
        }
    }

    // MARK: - Band

    @ViewBuilder
    private func leading(_ state: NotchSurfaceDisplayState) -> some View {
        switch state {
        case let .listening(_, _, level, _, _, _):
            RascInkLine(level: level, ink: inks.primary, ghost: inks.ghost)
                .frame(width: metrics.inkWidth, height: 20)
                .transition(Self.swap)
        case .preparing:
            RascDrawnMark(phase: .preparing, pointSize: 20, inkColor: inks.primary)
                // Alone in the capsule it sits in the middle; beside the camera, where the ink will be.
                .frame(width: isNotch || model.layout.hasBody ? metrics.inkWidth : metrics.inkWidth + 12 + metrics.clockWidth)
                .transition(Self.swap)
        case .transcribing:
            RascDrawnMark(phase: .shaping, pointSize: 44, inkColor: inks.primary, strokeScale: 0.5)
                .frame(width: metrics.inkWidth, height: 20)
                .transition(Self.swap)
        case .confirmation:
            RascInkGlyph(kind: .check, ink: inks.primary, size: metrics.checkWidth, drawsOn: true)
                .transition(Self.swap)
        case .callPrompt where isNotch:
            rascMark
        case .meetingCompact:
            openTarget { rascMark }.transition(Self.swap)
        case let .meetingExpanded(_, you, others, _, _, warning):
            openTarget { meetingLines(you: you, others: others, showsWarning: warning != nil) }.transition(Self.swap)
        case .error, .callPrompt, .idle:
            EmptyView()
        }
    }

    @ViewBuilder
    private func trailing(_ state: NotchSurfaceDisplayState) -> some View {
        switch state {
        case let .listening(_, elapsed, _, _, _, remaining):
            if let remaining {
                placed(clock(NotchSurfaceDisplayState.remainingLabel(remaining), ink: inks.primary, weight: .semibold), for: state)
                    .transition(Self.swap)
            } else {
                placed(clock(NotchSurfaceDisplayState.formattedElapsed(elapsed), ink: inks.metadata), for: state)
                    .transition(Self.swap)
            }
        case .transcribing where isNotch && model.layout.kind == .listeningControls,
             .confirmation where isNotch && model.layout.kind == .listeningControls:
            // The label moves below the notch, next to the controls.
            EmptyView()
        case let .transcribing(_, label):
            let text = Text(NotchSurfaceDisplayState.wingLabel(label))
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(inks.secondary)
                .monospacedDigit()
                .lineLimit(1)
                .contentTransition(.identity)
            placed(text, for: state)
                .id(Self.withoutDigits(label))
                .transition(Self.swap)
                .accessibilityHidden(true)
        case let .confirmation(label):
            let text = Text(label)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(inks.primary)
                .lineLimit(1)
            placed(Group {
                if let onTapBody = model.actions.onTapBody {
                    Button(action: onTapBody) { text.contentShape(Rectangle()) }
                        .buttonStyle(.plain)
                        .accessibilityLabel(label)
                        .accessibilityHint("Opens the captured thought")
                } else {
                    text.accessibilityHidden(true)
                }
            }, for: state)
            .id(label)
            .transition(Self.swap)
        case let .meetingCompact(_, you, others, warning):
            placed(openTarget {
                ZStack {
                    if model.isMeetingPaused {
                        RascInkGlyph(kind: .pause, ink: inks.primary, size: 13).transition(Self.swap)
                    } else if warning {
                        RascInkGlyph(kind: .alert, ink: inks.primary, size: 13).transition(Self.swap)
                    } else {
                        RascInkLine(level: max(you, others), ink: inks.primary, ghost: inks.ghost, weight: 1.6)
                            .transition(Self.swap)
                    }
                }
                .frame(width: 24, height: 16)
            }, for: state)
            .transition(Self.swap)
        case let .meetingExpanded(elapsed, _, _, _, _, _):
            placed(openTarget {
                clock(NotchSurfaceDisplayState.formattedElapsed(elapsed), ink: inks.metadata)
            }, for: state)
            .transition(Self.swap)
        case .error, .callPrompt, .idle, .preparing:
            EmptyView()
        }
    }

    /// Beside the camera and above a body, the second piece ends at the trailing edge. In a one-row capsule
    /// it follows the mark at a fixed distance, so neither moves when the capsule widens for its controls.
    private func placed(_ content: some View, for state: NotchSurfaceDisplayState) -> some View {
        let followsMark = !isNotch && !model.layout.hasBody && !state.isMeetingState
        return content
            .fixedSize(horizontal: !isNotch, vertical: false)
            .frame(maxWidth: .infinity, alignment: followsMark ? .leading : .trailing)
            .padding(.leading, followsMark ? state.capsuleLabelOffset : 0)
    }

    private func clock(_ text: String, ink: Color, weight: Font.Weight = .medium) -> some View {
        Text(text)
            .font(.system(size: 12, weight: weight))
            .monospacedDigit()
            .foregroundStyle(ink)
            .lineLimit(1)
            .contentTransition(.identity)
            .accessibilityHidden(true)
    }

    private var rascMark: some View {
        Image("MenuBarIcon")
            .renderingMode(.template)
            .resizable()
            .interpolation(.high)
            .scaledToFit()
            .frame(width: 17, height: 17)
            .foregroundStyle(inks.primary)
            .transition(Self.swap)
            .accessibilityHidden(true)
    }

    /// You above, Others below: two hands on the same page.
    private func meetingLines(you: Double, others: Double, showsWarning: Bool) -> some View {
        ZStack(alignment: .leading) {
            if model.isMeetingPaused {
                RascInkGlyph(kind: .pause, ink: inks.primary, size: 14).transition(Self.swap)
            } else {
                HStack(spacing: 6) {
                    if showsWarning { RascInkGlyph(kind: .alert, ink: inks.primary, size: 13) }
                    VStack(spacing: 0) {
                        RascInkLine(level: you, ink: inks.primary, ghost: inks.ghost, weight: 1.5)
                            .frame(height: 11)
                        RascInkLine(level: others, ink: inks.primary, ghost: inks.ghost, seed: 1.9, weight: 1.5)
                            .frame(height: 11)
                    }
                    .frame(width: metrics.inkWidth)
                }
                .transition(Self.swap)
            }
        }
        .frame(minWidth: metrics.inkWidth, alignment: .leading)
    }

    /// A counting percentage updates in place; a different sentence is swapped.
    private static func withoutDigits(_ label: String) -> String { label.filter { !$0.isNumber } }

    // MARK: - Detail

    @ViewBuilder
    private func detail(_ state: NotchSurfaceDisplayState, kind: NotchSurfaceLayoutKind) -> some View {
        switch state {
        case let .listening(modeLabel, _, _, _, _, _):
            let hasControls = kind == .listeningControls || kind == .liveTextControls
            HStack(spacing: 8) {
                if let live = state.visibleLiveText {
                    // Starts at the top, so a second line arriving never lifts the first.
                    liveText(live)
                        .frame(width: metrics.liveTextColumnWidth, height: metrics.bodyRowHeight - 4, alignment: .topLeading)
                } else {
                    label(modeLabel)
                }
                Spacer(minLength: 0)
                if hasControls { voiceControls(for: state).transition(Self.swap) }
            }
        case let .preparing(text), let .transcribing(_, text), let .confirmation(text):
            HStack(spacing: 8) {
                label(text)
                Spacer(minLength: 0)
                voiceControls(for: state)
            }
        case let .error(message, actionTitle, secondaryTitle):
            HStack(spacing: 8) {
                RascInkGlyph(kind: .alert, ink: inks.primary, size: 14)
                Text(message)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(inks.primary)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let secondaryTitle, let onSecondary = model.actions.onSecondaryAction {
                    actionButton(secondaryTitle, label: secondaryTitle, action: onSecondary)
                }
                if let actionTitle, let onPrimary = model.actions.onPrimaryAction {
                    // A second button means this asks about discarding, which is never the filled one.
                    if secondaryTitle != nil {
                        actionButton(actionTitle, isDestructive: true, label: actionTitle, action: onPrimary)
                    } else {
                        actionButton(actionTitle, isProminent: true, label: actionTitle, action: onPrimary)
                    }
                }
                if secondaryTitle == nil, let onDismiss = model.actions.onDismiss {
                    iconButton(.cross, label: String(localized: "Dismiss"), action: onDismiss)
                }
            }
        case let .callPrompt(title, detail, decline, accept):
            HStack(spacing: 8) {
                if !isNotch { rascMark.padding(.trailing, 2) }
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(inks.primary)
                    Text(detail)
                        .font(.system(size: 11.5))
                        .foregroundStyle(inks.metadata)
                }
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                if let onDecline = model.actions.onSecondaryAction {
                    actionButton(decline, label: decline, action: onDecline)
                }
                if let onAccept = model.actions.onPrimaryAction {
                    actionButton(accept, isProminent: true, label: accept, action: onAccept)
                }
            }
        case let .meetingExpanded(_, _, _, speaker, line, warning):
            HStack(spacing: 8) {
                meetingSummary(speaker: speaker, line: line, warning: warning.map { model.meetingWarning ?? $0 })
                    .id("\(line ?? "") \(warning ?? "") \(model.isMeetingPaused)")
                    .transition(Self.swap)
                    .frame(maxWidth: .infinity, alignment: .leading)
                // Paused, the next step is to carry on; a click anywhere else still opens the transcript.
                let onResume = model.isMeetingPaused ? model.actions.onSecondaryAction : nil
                if let onResume {
                    actionButton(
                        MeetingCopy.resumeButtonTitle, isProminent: true, label: MeetingCopy.resumeCommand, action: onResume
                    )
                    .transition(Self.swap)
                } else if let onOpen = model.actions.onTapBody {
                    actionButton(String(localized: "Open", comment: "Button: opens the meeting transcript"), label: String(localized: "Open transcript"), action: onOpen)
                        .transition(Self.swap)
                }
                if let onStop = model.actions.onPrimaryAction {
                    actionButton(String(localized: "Stop", comment: "Button: stops the meeting"), isProminent: onResume == nil, label: MeetingCopy.stopCommand, action: onStop)
                }
            }
        default:
            EmptyView()
        }
    }

    private func voiceControls(for state: NotchSurfaceDisplayState) -> some View {
        let isDone = if case .confirmation = state { true } else { false }
        return HStack(spacing: 8) {
            if let onDismiss = model.actions.onDismiss {
                iconButton(.cross, label: isDone ? String(localized: "Dismiss") : String(localized: "Cancel recording"), action: onDismiss)
            }
            if let title = state.controlTitle, let action = isDone ? model.actions.onTapBody : model.actions.onPrimaryAction {
                actionButton(title, isProminent: true, label: isDone ? String(localized: "Open thought") : String(localized: "Finish recording"), action: action)
            }
        }
    }

    private func label(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12.5, weight: .medium))
            .monospacedDigit()
            .foregroundStyle(inks.primary)
            .lineLimit(1)
    }

    /// The newest words carry full ink; earlier ones recede.
    private func liveText(_ text: String) -> some View {
        let words = NotchSurfaceDisplayState.recentWords(of: text, limit: 78)
        let recent = words.suffix(4).joined(separator: " ")
        let earlier = words.dropLast(4).joined(separator: " ")
        let run = Text(earlier.isEmpty ? "" : earlier + " ").foregroundStyle(inks.metadata)
            + Text(recent).foregroundStyle(inks.primary)
        return run
            .font(.system(size: 12.5))
            .lineLimit(2)
            .truncationMode(.head)
            .accessibilityHidden(true)
    }

    @ViewBuilder
    private func meetingSummary(speaker: String?, line: String?, warning: String?) -> some View {
        if let warning, !warning.isEmpty {
            let text = Text(warning)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(inks.primary)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
            if let onWarning = model.actions.onWarningAction {
                Button(action: onWarning) { text.contentShape(Rectangle()) }
                    .buttonStyle(.plain)
                    .accessibilityHint("Opens System Settings")
            } else {
                text
            }
        } else if model.isMeetingPaused {
            Text("Paused. Nothing is being heard.")
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(inks.primary)
        } else if let line, !line.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                if let speaker, !speaker.isEmpty {
                    Text(speaker)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(inks.metadata)
                }
                Text(line)
                    .font(.system(size: 12.5))
                    .foregroundStyle(inks.primary)
                    .lineLimit(2)
                    .truncationMode(.head)
            }
        } else {
            Text("Listening for speech…")
                .font(.system(size: 12.5))
                .foregroundStyle(inks.metadata)
        }
    }

    // MARK: - Controls

    @ViewBuilder
    private func openTarget<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        if let onTapBody = model.actions.onTapBody {
            Button(action: onTapBody) {
                content()
                    .frame(minHeight: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Open transcript")
            .accessibilityHint("Shows what is being said")
        } else {
            content()
        }
    }

    private func actionButton(
        _ title: String,
        isProminent: Bool = false,
        isDestructive: Bool = false,
        label: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(isDestructive
                    ? palette.destructiveText(for: isNotch ? .dark : scheme)
                    : isProminent ? inks.prominentLabel : inks.primary)
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 12)
        }
        .buttonStyle(RascCapsuleButtonStyle(
            fill: isDestructive ? .clear : isProminent ? inks.prominent : inks.control,
            hoverFill: isProminent ? inks.prominent.opacity(0.84) : inks.controlHover
        ))
        .accessibilityLabel(label)
    }

    private func iconButton(_ glyph: RascInkGlyph.Kind, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            RascInkGlyph(kind: glyph, ink: inks.primary, size: 11)
        }
        .buttonStyle(RascCapsuleButtonStyle(fill: inks.control, hoverFill: inks.controlHover))
        .accessibilityLabel(label)
        .help(label)
    }
}

/// Black continuing the housing in the notch, paper with a hairline elsewhere.
private struct SurfaceChrome: ViewModifier {
    let isNotch: Bool
    let frame: SurfaceFrame
    let fill: Color
    let border: Color?
    let borderWidth: CGFloat

    func body(content: Content) -> some View {
        let shape = isNotch
            ? AnyShape(NotchSilhouetteShape(topEarRadius: frame.ear, bottomCornerRadius: frame.corner))
            : AnyShape(RoundedRectangle(cornerRadius: min(frame.corner, frame.height / 2), style: .continuous))
        content
            .background { shape.fill(fill) }
            .overlay {
                if let border {
                    // Clipped below, so twice the width leaves a crisp inner line.
                    shape.stroke(border, lineWidth: borderWidth * 2).allowsHitTesting(false)
                }
            }
            .clipShape(shape)
            .contentShape(shape)
    }
}
