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

/// Shared neutral surface rendered inside `NotchSurfacePanel`.
/// Invariants: pure black matching the notch, monochrome white/graphite inks only,
/// zero copper, zero orb, zero decorative looping motion.
struct NotchSurfaceView: View {
    @ObservedObject var model: NotchSurfaceModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    private var animation: Animation {
        NotchSurfaceMotion.animation(reduceMotion: reduceMotion)
    }

    private var primaryInk: Color { .white }
    private var secondaryInk: Color { .white.opacity(0.78) }
    private var metadataInk: Color { .white.opacity(0.68) }
    private var controlFill: Color { .white.opacity(0.14) }
    private var controlHoverFill: Color { .white.opacity(0.24) }
    private var contrastStrokeColor: Color { .white.opacity(contrast == .increased ? 0.62 : 0.14) }

    var body: some View {
        let state = model.displayState
        let layout = model.layout

        if state.isIdle {
            EmptyView()
        } else {
            Group {
                if layout.mode == .notch {
                    notchBody(state: state, layout: layout)
                } else {
                    floatingCapsuleBody(state: state, layout: layout)
                }
            }
            .contentShape(Rectangle())
            .onHover { hovering in
                model.setHovered(hovering)
            }
            .onTapGesture {
                model.actions.onTapBody?()
            }
            .animation(animation, value: state.layoutKind)
            .animation(animation, value: state)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(state.accessibilityLabel)
            .accessibilityValue(state.accessibilityValue)
        }
    }

    // MARK: - Notch Mode

    private func notchBody(state: NotchSurfaceDisplayState, layout: NotchSurfaceLayout) -> some View {
        let shape = NotchSilhouetteShape(
            topEarRadius: layout.topEarWidth,
            bottomCornerRadius: NotchSurfaceMetrics.standard.bottomCornerRadius
        )

        return VStack(spacing: 0) {
            HStack(spacing: 0) {
                notchLeftWing(state: state, width: layout.leftWingWidth)
                    .frame(width: layout.leftWingWidth, height: layout.notchBandHeight, alignment: .trailing)
                // Physical camera housing — never draw content here.
                Color.clear
                    .frame(width: layout.notchGapWidth, height: layout.notchBandHeight)
                    .accessibilityHidden(true)
                notchRightWing(state: state, width: layout.rightWingWidth)
                    .frame(width: layout.rightWingWidth, height: layout.notchBandHeight, alignment: .leading)
            }
            .padding(.horizontal, layout.topEarWidth)

            if layout.isExpandedBelowNotch {
                dropDownContent(state: state)
                    .frame(
                        maxWidth: max(0, layout.panelRect.width - 2 * layout.topEarWidth),
                        minHeight: layout.dropDownHeight,
                        maxHeight: layout.dropDownHeight,
                        alignment: .center
                    )
                    .padding(.horizontal, layout.topEarWidth + 12)
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.98, anchor: .top)))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background {
            shape.fill(Color.black)
        }
        .overlay {
            if contrast == .increased {
                // Clipped by `shape` below, so a 3pt stroke draws a crisp 1.5pt inner border.
                shape.stroke(contrastStrokeColor, lineWidth: 3)
                    .allowsHitTesting(false)
            }
        }
        .clipShape(shape)
    }

    @ViewBuilder
    private func notchLeftWing(state: NotchSurfaceDisplayState, width: CGFloat) -> some View {
        switch state {
        case let .listening(_, _, level, _, _, _):
            NotchLevelBars(level: level, reduceMotion: reduceMotion)
                .padding(.trailing, 8)
                .accessibilityHidden(true)
        case .transcribing:
            NotchQuietIndicator()
                .padding(.trailing, 8)
                .accessibilityHidden(true)
        case .confirmation:
            Image(systemName: "checkmark")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(primaryInk)
                .padding(.trailing, 8)
                .accessibilityHidden(true)
        case .error:
            Image(systemName: "exclamationmark.circle")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(primaryInk)
                .padding(.trailing, 8)
                .accessibilityHidden(true)
        case let .meetingCompact(_, isWarning):
            meetingRecordingDot(hasWarning: isWarning)
                .padding(.trailing, 8)
                .accessibilityHidden(true)
        case let .meetingExpanded(_, _, _, warningText):
            meetingRecordingDot(hasWarning: warningText != nil)
                .padding(.trailing, 8)
                .accessibilityHidden(true)
        case .idle:
            EmptyView()
        }
    }

    @ViewBuilder
    private func notchRightWing(state: NotchSurfaceDisplayState, width: CGFloat) -> some View {
        switch state {
        case let .listening(_, elapsedSeconds, _, _, _, warningSeconds):
            if let warningSeconds {
                Text("\(max(0, warningSeconds))s")
                    .font(.system(size: 11.5, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(primaryInk)
                    .padding(.leading, 8)
                    .accessibilityHidden(true)
            } else {
                Text(NotchSurfaceDisplayState.formattedElapsed(elapsedSeconds))
                    .font(.system(size: 11.5, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(metadataInk)
                    .padding(.leading, 8)
                    .accessibilityHidden(true)
            }
        case let .transcribing(_, statusLabel):
            Text(statusLabel)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(secondaryInk)
                .lineLimit(1)
                .truncationMode(.tail)
                .padding(.leading, 8)
                .accessibilityHidden(true)
        case let .confirmation(label):
            Text(label)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(primaryInk)
                .lineLimit(1)
                .truncationMode(.tail)
                .padding(.leading, 8)
                .accessibilityHidden(true)
        case .error:
            EmptyView()
        case let .meetingCompact(elapsedSeconds, _), let .meetingExpanded(elapsedSeconds, _, _, _):
            Text(NotchSurfaceDisplayState.formattedElapsed(elapsedSeconds))
                .font(.system(size: 11.5, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(primaryInk)
                .padding(.leading, 8)
                .accessibilityHidden(true)
        case .idle:
            EmptyView()
        }
    }

    // MARK: - Floating Capsule Mode (non-notched / external / hidden menu bar)

    private func floatingCapsuleBody(state: NotchSurfaceDisplayState, layout: NotchSurfaceLayout) -> some View {
        let cornerRadius: CGFloat = layout.panelRect.height <= 46 ? layout.panelRect.height / 2 : 16
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)

        return VStack(spacing: 4) {
            switch state {
            case let .listening(modeLabel, elapsedSeconds, level, _, _, warningSeconds):
                HStack(spacing: 10) {
                    NotchLevelBars(level: level, reduceMotion: reduceMotion)
                        .accessibilityHidden(true)
                    Text(modeLabel)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(primaryInk)
                        .lineLimit(1)
                    Spacer(minLength: 6)
                    if let warningSeconds {
                        Text("\(max(0, warningSeconds))s left")
                            .font(.system(size: 11.5, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(primaryInk)
                    } else {
                        Text(NotchSurfaceDisplayState.formattedElapsed(elapsedSeconds))
                            .font(.system(size: 11.5, weight: .medium))
                            .monospacedDigit()
                            .foregroundStyle(metadataInk)
                    }
                }
                if let live = state.visibleLiveText {
                    Text(live)
                        .font(.system(size: 12))
                        .foregroundStyle(secondaryInk)
                        .lineLimit(2)
                        .truncationMode(.head)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityHidden(true)
                }
            case let .transcribing(elapsedSeconds, statusLabel):
                HStack(spacing: 10) {
                    NotchQuietIndicator()
                        .accessibilityHidden(true)
                    Text(statusLabel)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(primaryInk)
                        .lineLimit(1)
                    Spacer(minLength: 6)
                    if elapsedSeconds > 0 {
                        Text(NotchSurfaceDisplayState.formattedElapsed(elapsedSeconds))
                            .font(.system(size: 11.5, weight: .medium))
                            .monospacedDigit()
                            .foregroundStyle(metadataInk)
                    }
                }
            case let .confirmation(label):
                HStack(spacing: 8) {
                    Image(systemName: "checkmark")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(primaryInk)
                        .accessibilityHidden(true)
                    Text(label)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(primaryInk)
                        .lineLimit(1)
                }
            case let .error(message, actionTitle):
                errorRow(message: message, actionTitle: actionTitle)
            case let .meetingCompact(elapsedSeconds, isWarning):
                HStack(spacing: 8) {
                    meetingRecordingDot(hasWarning: isWarning)
                        .accessibilityHidden(true)
                    Text("Meeting")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(secondaryInk)
                        .lineLimit(1)
                    Spacer(minLength: 6)
                    Text(NotchSurfaceDisplayState.formattedElapsed(elapsedSeconds))
                        .font(.system(size: 12, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(primaryInk)
                }
                .accessibilityHint("Click to open meeting note")
            case let .meetingExpanded(elapsedSeconds, lastSpeaker, lastLine, warningText):
                HStack(spacing: 8) {
                    meetingRecordingDot(hasWarning: warningText != nil)
                        .accessibilityHidden(true)
                    Text("Meeting")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(secondaryInk)
                    Spacer(minLength: 6)
                    Text(NotchSurfaceDisplayState.formattedElapsed(elapsedSeconds))
                        .font(.system(size: 12, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(primaryInk)
                }
                meetingExpandedRow(lastSpeaker: lastSpeaker, lastLine: lastLine, warningText: warningText)
            case .idle:
                EmptyView()
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        .background {
            if reduceTransparency {
                shape.fill(Color.black)
            } else {
                shape.fill(Color.black.opacity(0.94))
            }
        }
        .overlay {
            shape.strokeBorder(
                contrastStrokeColor,
                lineWidth: contrast == .increased ? 1.5 : 1
            )
            .allowsHitTesting(false)
        }
        .clipShape(shape)
    }

    // MARK: - Shared Drop-Down & Row Content

    @ViewBuilder
    private func dropDownContent(state: NotchSurfaceDisplayState) -> some View {
        switch state {
        case .listening:
            if let live = state.visibleLiveText {
                Text(live)
                    .font(.system(size: 12))
                    .foregroundStyle(secondaryInk)
                    .lineLimit(2)
                    .truncationMode(.head)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 4)
                    .accessibilityHidden(true)
            }
        case let .error(message, actionTitle):
            errorRow(message: message, actionTitle: actionTitle)
        case let .meetingExpanded(_, lastSpeaker, lastLine, warningText):
            meetingExpandedRow(lastSpeaker: lastSpeaker, lastLine: lastLine, warningText: warningText)
        default:
            EmptyView()
        }
    }

    private func errorRow(message: String, actionTitle: String?) -> some View {
        HStack(spacing: 10) {
            Text(message)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(primaryInk)
                .lineLimit(2)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)

            if let actionTitle {
                actionButton(
                    actionTitle,
                    accessibilityLabel: actionTitle,
                    accessibilityHint: "Runs the suggested recovery action"
                ) {
                    model.actions.onPrimaryAction?()
                }
            }
        }
    }

    private func meetingExpandedRow(
        lastSpeaker: String?,
        lastLine: String?,
        warningText: String?
    ) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                if let warningText, !warningText.isEmpty {
                    Text(warningText)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(primaryInk)
                        .lineLimit(2)
                } else if let line = lastLine?.trimmingCharacters(in: .whitespacesAndNewlines), !line.isEmpty {
                    if let speaker = lastSpeaker?.trimmingCharacters(in: .whitespacesAndNewlines), !speaker.isEmpty {
                        Text(speaker)
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(metadataInk)
                            .lineLimit(1)
                    }
                    Text(line)
                        .font(.system(size: 11.5))
                        .foregroundStyle(secondaryInk)
                        .lineLimit(2)
                        .truncationMode(.tail)
                } else {
                    Text("Recording in progress")
                        .font(.system(size: 11.5))
                        .foregroundStyle(secondaryInk)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityHint("Click to open meeting note")

            actionButton(
                "Stop",
                accessibilityLabel: "Stop Meeting Notes",
                accessibilityHint: "Stops recording and saves the transcript"
            ) {
                model.actions.onPrimaryAction?()
            }
        }
    }

    private func meetingRecordingDot(hasWarning: Bool) -> some View {
        ZStack {
            if hasWarning {
                Circle()
                    .strokeBorder(primaryInk.opacity(0.9), lineWidth: 1.5)
                    .frame(width: 8, height: 8)
            } else {
                Circle()
                    .fill(primaryInk)
                    .frame(width: 6.5, height: 6.5)
            }
        }
        .frame(width: 10, height: 10)
    }

    private func actionButton(
        _ title: String,
        accessibilityLabel: String,
        accessibilityHint: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(primaryInk)
                .padding(.horizontal, 10)
                .frame(height: 24)
                .background(
                    Capsule(style: .continuous)
                        .fill(controlFill)
                )
        }
        .buttonStyle(NotchControlButtonStyle(hoverFill: controlHoverFill, reduceMotion: reduceMotion))
        .accessibilityLabel(accessibilityLabel)
        .accessibilityHint(accessibilityHint)
    }
}

private struct NotchControlButtonStyle: ButtonStyle {
    let hoverFill: Color
    let reduceMotion: Bool
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background {
                if isHovered || configuration.isPressed {
                    Capsule(style: .continuous)
                        .fill(hoverFill)
                }
            }
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.96 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: isHovered)
            .onHover { isHovered = $0 }
    }
}

/// Subtle neutral level bars (no copper, no orb, calm at rest).
private struct NotchLevelBars: View {
    let level: Double
    let reduceMotion: Bool
    private static let weights: [Double] = [0.45, 0.95, 0.65, 0.38]

    var body: some View {
        let clamped = min(1, max(0, level))
        HStack(spacing: 2) {
            ForEach(0..<Self.weights.count, id: \.self) { index in
                let shaped = pow(clamped, 0.85) * Self.weights[index]
                let height = 3.0 + shaped * 10.0
                Capsule(style: .continuous)
                    .fill(Color.white.opacity(0.35 + shaped * 0.65))
                    .frame(width: 2, height: height)
            }
        }
        .frame(width: 16, height: 14, alignment: .center)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.08), value: clamped)
    }
}

/// Quiet monochrome indicator for transcribing / preparing states (no spinner, no orb).
private struct NotchQuietIndicator: View {
    var body: some View {
        HStack(spacing: 3) {
            ForEach(0..<3, id: \.self) { index in
                Circle()
                    .fill(Color.white.opacity(index == 1 ? 0.85 : 0.45))
                    .frame(width: 3.5, height: 3.5)
            }
        }
        .frame(width: 18, height: 12)
    }
}
