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

    /// What leaves goes at once and what arrives fades in, so two labels never overlap.
    private static let swap = AnyTransition.asymmetric(insertion: .opacity, removal: .identity)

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
                Group {
                    if isNotch {
                        notchBody(state: state, layout: layout)
                    } else {
                        capsuleBody(state: state, layout: layout)
                    }
                }
                .onHover { model.actions.onHoverChanged?($0) }
                .onTapGesture {
                    // Anywhere on a running meeting opens it, not just the mark.
                    if state.isMeetingState { model.actions.onTapBody?() }
                }
                .animation(motion, value: layout)
                .animation(motion, value: model.isPresented)
                .accessibilityElement(children: .contain)
                .accessibilityLabel(state.accessibilityLabel)
                .accessibilityValue(state.accessibilityValue(
                    isMeetingPaused: model.isMeetingPaused, meetingWarning: model.meetingWarning
                ))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    // MARK: - Notch

    private func notchBody(state: NotchSurfaceDisplayState, layout: NotchSurfaceLayout) -> some View {
        let isOpen = model.isPresented
        let size = isOpen ? layout.panelRect.size : NotchSurfaceGeometry.collapsedSize(for: layout)
        let shape = NotchSilhouetteShape(
            topEarRadius: isOpen ? layout.topEarWidth : 0,
            bottomCornerRadius: layout.isExpandedBelowNotch ? 20 : NotchSurfaceMetrics.standard.bottomCornerRadius
        )

        return VStack(spacing: 0) {
            HStack(spacing: 0) {
                // The stacks hold each wing's width even when it has nothing to show.
                // With a body below, the band lines up with its text and buttons.
                ZStack { leading(state) }
                    .padding(.leading, layout.isExpandedBelowNotch ? 18 : 0)
                    .frame(
                        width: layout.leftWingWidth, height: layout.notchBandHeight,
                        alignment: layout.isExpandedBelowNotch ? .leading : .center
                    )
                // Physical camera housing: nothing is drawn or clickable here.
                Color.clear
                    .frame(width: layout.notchGapWidth, height: layout.notchBandHeight)
                    .accessibilityHidden(true)
                ZStack { trailing(state) }
                    .padding(.trailing, layout.isExpandedBelowNotch ? 18 : 0)
                    .frame(
                        width: layout.rightWingWidth, height: layout.notchBandHeight,
                        alignment: layout.isExpandedBelowNotch ? .trailing : .center
                    )
            }
            if layout.isExpandedBelowNotch {
                detail(state, kind: layout.kind)
                    .padding(.leading, 18)
                    .padding(.trailing, 12)
                    .padding(.bottom, 6)
                    .frame(width: layout.panelRect.width - 2 * layout.topEarWidth, height: layout.dropDownHeight)
                    .transition(.opacity)
            }
        }
        .fixedSize()
        .opacity(isOpen ? 1 : 0)
        .frame(width: size.width, height: size.height, alignment: .top)
        .background { shape.fill(Color.black) }
        .overlay {
            if contrast == .increased {
                // Clipped below, so a 3 pt stroke leaves a crisp 1.5 pt inner border.
                shape.stroke(.white.opacity(0.62), lineWidth: 3).allowsHitTesting(false)
            }
        }
        .clipShape(shape)
        .contentShape(shape)
    }

    // MARK: - Capsule

    private func capsuleBody(state: NotchSurfaceDisplayState, layout: NotchSurfaceLayout) -> some View {
        let isOpen = model.isPresented
        let isCompact = layout.panelRect.height <= NotchSurfaceMetrics.standard.floatingCapsuleCompactHeight
        let isError = layout.kind == .error || layout.kind == .callPrompt
        let isMeeting = layout.kind == .meetingCompact
        let shape = RoundedRectangle(cornerRadius: isCompact ? layout.panelRect.height / 2 : 18, style: .continuous)

        return VStack(spacing: 0) {
            if !isError {
                HStack(spacing: 10) {
                    leading(state)
                    if isCompact, state.trailingLabel != nil {
                        trailing(state)
                    } else {
                        Spacer(minLength: isMeeting ? 0 : 8)
                        trailing(state)
                    }
                }
                .frame(height: isCompact ? layout.panelRect.height : 38)
            }
            if !isCompact || isError {
                detail(state, kind: layout.kind)
                    .frame(maxHeight: .infinity)
                    .padding(.bottom, isError ? 0 : 8)
            }
        }
        .padding(.horizontal, isMeeting ? 11 : 16)
        .frame(width: layout.panelRect.width, height: layout.panelRect.height)
        .background { shape.fill(palette.raisedFill(for: scheme)) }
        .overlay {
            shape.strokeBorder(
                contrast == .increased ? inks.primary : palette.border(for: scheme),
                lineWidth: contrast == .increased ? 1.5 : 1
            )
            .allowsHitTesting(false)
        }
        .clipShape(shape)
        .contentShape(shape)
        .opacity(isOpen ? 1 : 0)
        .scaleEffect(isOpen || reduceMotion ? 1 : 0.94, anchor: .top)
    }

    // MARK: - Band

    @ViewBuilder
    private func leading(_ state: NotchSurfaceDisplayState) -> some View {
        switch state {
        case let .listening(_, _, level, _, _, _):
            RascInkLine(level: level, ink: inks.primary, ghost: inks.ghost)
                .frame(width: 42, height: 20)
                .transition(Self.swap)
        case .preparing:
            RascDrawnMark(phase: .preparing, pointSize: 20, inkColor: inks.primary)
                .transition(Self.swap)
        case .transcribing:
            RascDrawnMark(phase: .shaping, pointSize: 44, inkColor: inks.primary, strokeScale: 0.5)
                .transition(Self.swap)
        case .confirmation:
            RascInkGlyph(kind: .check, ink: inks.primary, size: 15, drawsOn: true)
                .transition(Self.swap)
        case .callPrompt where isNotch:
            rascMark
        case .meetingCompact:
            openTarget { rascMark }
        case let .meetingExpanded(_, you, others, _, _, warning):
            openTarget { meetingLines(you: you, others: others, showsWarning: warning != nil) }
        case .error, .callPrompt, .idle:
            EmptyView()
        }
    }

    @ViewBuilder
    private func trailing(_ state: NotchSurfaceDisplayState) -> some View {
        switch state {
        case let .listening(_, elapsed, _, _, _, remaining):
            if let remaining {
                clock("\(max(0, remaining))s left", ink: inks.primary, weight: .semibold)
            } else {
                clock(NotchSurfaceDisplayState.formattedElapsed(elapsed), ink: inks.metadata)
            }
        case .transcribing where model.layout.kind == .listeningControls,
             .confirmation where model.layout.kind == .listeningControls:
            // The label moves below the notch, next to the controls.
            EmptyView()
        case let .transcribing(_, label):
            Text(NotchSurfaceDisplayState.wingLabel(label))
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(inks.secondary)
                .lineLimit(1)
                .contentTransition(.identity)
                .transition(Self.swap)
                .accessibilityHidden(true)
        case let .confirmation(label):
            let text = Text(label)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(inks.primary)
                .lineLimit(1)
                .transition(Self.swap)
            if let onTapBody = model.actions.onTapBody {
                Button(action: onTapBody) { text.contentShape(Rectangle()) }
                    .buttonStyle(.plain)
                    .accessibilityLabel(label)
                    .accessibilityHint("Opens the captured thought")
            } else {
                text.accessibilityHidden(true)
            }
        case let .meetingCompact(_, you, others, warning):
            openTarget {
                if model.isMeetingPaused {
                    RascInkGlyph(kind: .pause, ink: inks.primary, size: 13)
                } else if warning {
                    RascInkGlyph(kind: .alert, ink: inks.primary, size: 13)
                } else {
                    RascInkLine(level: max(you, others), ink: inks.primary, ghost: inks.ghost, weight: 1.6)
                        .frame(width: 26, height: 16)
                }
            }
        case let .meetingExpanded(elapsed, _, _, _, _, _):
            openTarget {
                clock(
                    model.isMeetingPaused ? MeetingCopy.paused : NotchSurfaceDisplayState.formattedElapsed(elapsed),
                    ink: model.isMeetingPaused ? inks.primary : inks.metadata
                )
            }
        case .error, .callPrompt, .idle, .preparing:
            EmptyView()
        }
    }

    private func clock(_ text: String, ink: Color, weight: Font.Weight = .medium) -> some View {
        Text(text)
            .font(.system(size: 12, weight: weight))
            .monospacedDigit()
            .foregroundStyle(ink)
            .lineLimit(1)
            .contentTransition(.identity)
            .transition(Self.swap)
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
        HStack(spacing: 5) {
            if model.isMeetingPaused {
                RascInkGlyph(kind: .pause, ink: inks.primary, size: 12)
            } else if showsWarning {
                RascInkGlyph(kind: .alert, ink: inks.primary, size: 12)
            }
            VStack(spacing: 0) {
                RascInkLine(level: model.isMeetingPaused ? 0 : you, ink: inks.primary, ghost: inks.ghost, weight: 1.5)
                    .frame(height: 11)
                RascInkLine(level: model.isMeetingPaused ? 0 : others, ink: inks.primary, ghost: inks.ghost, seed: 1.9, weight: 1.5)
                    .frame(height: 11)
            }
            .frame(width: showsWarning || model.isMeetingPaused ? 32 : 40)
        }
    }

    // MARK: - Detail

    @ViewBuilder
    private func detail(_ state: NotchSurfaceDisplayState, kind: NotchSurfaceLayoutKind) -> some View {
        switch state {
        case let .listening(modeLabel, _, _, _, _, _):
            HStack(spacing: 8) {
                Group {
                    if let live = state.visibleLiveText {
                        liveText(live, limit: kind == .listeningControls ? 62 : 104)
                    } else {
                        Text(modeLabel)
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(inks.primary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if kind == .listeningControls {
                    if let onDismiss = model.actions.onDismiss {
                        iconButton(.cross, label: "Cancel recording", action: onDismiss)
                    }
                    if let onFinish = model.actions.onPrimaryAction {
                        actionButton("Finish", isProminent: true, label: "Finish recording", action: onFinish)
                    }
                }
            }
        case let .preparing(label), let .transcribing(_, label), let .confirmation(label):
            if kind == .listeningControls {
                HStack(spacing: 8) {
                    Text(label)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(inks.primary)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if let onDismiss = model.actions.onDismiss {
                        iconButton(.cross, label: model.actions.onTapBody == nil ? "Cancel recording" : "Dismiss", action: onDismiss)
                    }
                    if let onOpen = model.actions.onTapBody {
                        actionButton("Open", isProminent: true, label: "Open thought", action: onOpen)
                    }
                }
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
                    actionButton(actionTitle, isProminent: true, label: actionTitle, action: onPrimary)
                }
                if secondaryTitle == nil, let onDismiss = model.actions.onDismiss {
                    iconButton(.cross, label: "Dismiss", action: onDismiss)
                }
            }
        case let .callPrompt(title, detail, decline, accept):
            HStack(spacing: 8) {
                if !isNotch { rascMark }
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
                    .frame(maxWidth: .infinity, alignment: .leading)
                // Paused, the next step is to carry on; a click anywhere else still opens the transcript.
                let onResume = model.isMeetingPaused ? model.actions.onSecondaryAction : nil
                if let onResume {
                    actionButton(
                        MeetingCopy.resumeButtonTitle, isProminent: true, label: MeetingCopy.resumeCommand, action: onResume
                    )
                } else if let onOpen = model.actions.onTapBody {
                    actionButton("Open", label: "Open transcript", action: onOpen)
                }
                if let onStop = model.actions.onPrimaryAction {
                    actionButton("Stop", isProminent: onResume == nil, label: MeetingCopy.stopCommand, action: onStop)
                }
            }
        default:
            EmptyView()
        }
    }

    /// The newest words carry full ink; earlier ones recede.
    private func liveText(_ text: String, limit: Int) -> some View {
        let words = NotchSurfaceDisplayState.recentWords(of: text, limit: limit)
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
            Text("\(MeetingCopy.paused). Nothing is being heard.")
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
        label: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(isProminent ? inks.prominentLabel : inks.primary)
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 12)
                .frame(height: 26)
        }
        .buttonStyle(NotchControlButtonStyle(
            fill: isProminent ? inks.prominent : inks.control,
            hoverFill: isProminent ? inks.prominent.opacity(0.86) : inks.controlHover,
            reduceMotion: reduceMotion
        ))
        .accessibilityLabel(label)
    }

    private func iconButton(_ glyph: RascInkGlyph.Kind, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            RascInkGlyph(kind: glyph, ink: inks.primary, size: 11)
                .frame(width: 26, height: 26)
        }
        .buttonStyle(NotchControlButtonStyle(fill: inks.control, hoverFill: inks.controlHover, reduceMotion: reduceMotion))
        .accessibilityLabel(label)
        .help(label)
    }
}

private struct NotchControlButtonStyle: ButtonStyle {
    let fill: Color
    let hoverFill: Color
    let reduceMotion: Bool
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(isHovered || configuration.isPressed ? hoverFill : fill, in: Capsule(style: .continuous))
            .contentShape(Capsule())
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.96 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: isHovered)
            .onHover { isHovered = $0 }
    }
}
