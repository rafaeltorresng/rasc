import RascCore
import SwiftUI

/// Authorial animated ink mark aligned with Graphite Paper (`docs/BRAND.md`)
/// and the editorial ink language on rasc.app (`HeroInkTraces`, `unfinished-thought`).
enum RascDrawnPhase: Equatable {
    case preparing
    case listening(level: Double)
    case shaping
}

private struct RascDrawnFrozenTimeKey: EnvironmentKey {
    static let defaultValue: Double? = nil
}

extension EnvironmentValues {
    var rascDrawnFrozenTime: Double? {
        get { self[RascDrawnFrozenTimeKey.self] }
        set { self[RascDrawnFrozenTimeKey.self] = newValue }
    }
}

extension View {
    func rascDrawnFrozenTime(_ time: Double?) -> some View {
        environment(\.rascDrawnFrozenTime, time)
    }
}

/// Compact `20×20` living graphite ink trace.
/// - `.listening(level)`: fluid tapered ink ribbon whose amplitude swells with speech.
/// - `.shaping`: an unfinished wave that glides and settles into a clean baseline.
/// - `.preparing`: a gentle open calligraphic arc sweeping in.
struct RascDrawnMark: View {
    let phase: RascDrawnPhase
    var pointSize: CGFloat = RascSurfaceLayout.orbSize
    /// Overrides the palette ink on surfaces that are not paper, such as the notch.
    var inkColor: Color?
    /// Thins the settling stroke when the mark is drawn larger than its 20 pt design size.
    var strokeScale: CGFloat = 1

    @Environment(\.rascPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.rascDrawnFrozenTime) private var frozenTime
    @State private var windowIsVisible = false

    var body: some View {
        let shouldPause = reduceMotion || (!windowIsVisible && frozenTime == nil)
        Group {
            if let frozenTime {
                drawnCanvas(t: frozenTime)
            } else {
                TimelineView(.animation(paused: shouldPause)) { timeline in
                    let t = shouldPause ? 0.9 : timeline.date.timeIntervalSinceReferenceDate
                    drawnCanvas(t: t)
                }
            }
        }
        .frame(width: pointSize, height: pointSize)
        .accessibilityHidden(true)
        .background {
            OrbWindowVisibilityReader(isVisible: $windowIsVisible)
                .frame(width: 0, height: 0)
                .allowsHitTesting(false)
        }
    }

    private func drawnCanvas(t: Double) -> some View {
        let ink = inkColor ?? palette.noteText(for: colorScheme)
        let ghost = inkColor ?? palette.secondaryText(for: colorScheme)

        return Canvas(rendersAsynchronously: false) { context, canvasSize in
            let side = min(canvasSize.width, canvasSize.height)
            guard side > 0 else { return }
            let scale = side / 20.0
            context.scaleBy(x: scale, y: scale)

            switch phase {
            case .listening(let level):
                drawListeningWave(in: &context, t: t, level: level, ink: ink, ghost: ghost)
            case .shaping:
                drawSettlingTrace(in: &context, t: t, ink: ink, ghost: ghost)
            case .preparing:
                drawPreparingArc(in: &context, t: t, ink: ink, ghost: ghost)
            }
        }
    }

    // MARK: - Listening: Clean organic ink ribbon with ghost echo

    private func drawListeningWave(
        in context: inout GraphicsContext,
        t: Double,
        level: Double,
        ink: Color,
        ghost: Color
    ) {
        let clamped = max(0, min(1, level))
        let shapedLevel = pow(clamped, 0.78)
        let amplitude = reduceMotion ? 1.55 : (1.35 + shapedLevel * 3.85)
        let phase = reduceMotion ? 0.65 : t * 4.4

        // Secondary ghost ink trace behind the primary stroke
        let echoPath = inkWavePath(
            phase: phase - 0.55,
            amplitude: amplitude * 0.66,
            yCenter: 10.6,
            cycles: 1.85
        )
        context.stroke(
            echoPath,
            with: .color(ghost.opacity(0.28 + shapedLevel * 0.10)),
            style: StrokeStyle(lineWidth: 1.05, lineCap: .round, lineJoin: .round)
        )

        // Primary calligraphic wave anchored cleanly at both ends
        let primaryPath = inkWavePath(
            phase: phase,
            amplitude: amplitude,
            yCenter: 9.8,
            cycles: 1.85
        )
        context.stroke(
            primaryPath,
            with: .color(ink),
            style: StrokeStyle(lineWidth: 1.65, lineCap: .round, lineJoin: .round)
        )
    }

    private func inkWavePath(
        phase: Double,
        amplitude: Double,
        yCenter: Double,
        cycles: Double
    ) -> Path {
        let steps = 28
        var points: [CGPoint] = []
        points.reserveCapacity(steps + 1)

        for i in 0...steps {
            let u = Double(i) / Double(steps)
            let x = 2.0 + u * 16.0
            // Squared sine tapers smoothly to 0 slope at both margins
            let envelope = pow(sin(.pi * u), 1.85)
            let fundamental = sin(u * .pi * cycles * 2.0 - phase)
            let overtone = 0.28 * cos(u * .pi * 3.1 + phase * 0.6)
            let y = yCenter - envelope * amplitude * (fundamental + overtone)
            points.append(CGPoint(x: x, y: y))
        }
        return smoothCurve(through: points)
    }

    // MARK: - Shaping (Transcribing / Refining): Unfinished wave settling into calm line

    private func drawSettlingTrace(
        in context: inout GraphicsContext,
        t: Double,
        ink: Color,
        ghost: Color
    ) {
        let baseY = 10.4
        let drift = reduceMotion ? 0.45 : t * 3.2

        // Quiet paper guide line underneath the settling wave
        var guide = Path()
        guide.move(to: CGPoint(x: 2.2, y: baseY + 0.35))
        guide.addLine(to: CGPoint(x: 17.8, y: baseY + 0.35))
        context.stroke(
            guide,
            with: .color(ghost.opacity(0.20)),
            style: StrokeStyle(lineWidth: 1.0 * strokeScale, lineCap: .round)
        )

        let fullPath = settlingWavePath(phase: drift, baseY: baseY)

        // Subtle unfinished shadow across the full length
        context.stroke(
            fullPath,
            with: .color(ghost.opacity(0.32)),
            style: StrokeStyle(lineWidth: 1.1 * strokeScale, lineCap: .round, lineJoin: .round)
        )

        if reduceMotion {
            let settled = fullPath.trimmedPath(from: 0, to: 0.92)
            context.stroke(
                settled,
                with: .color(ink),
                style: StrokeStyle(lineWidth: 1.6 * strokeScale, lineCap: .round, lineJoin: .round)
            )
            let tip = settlingPoint(at: 0.92, phase: drift, baseY: baseY)
            drawInkTip(at: tip, radius: 1.15 * strokeScale, in: &context, color: ink)
        } else {
            // Smooth easeInOut write-then-release stroke
            let cycle = (t * 0.62).truncatingRemainder(dividingBy: 1.0)
            let writeProgress = smoothstep(min(1.0, cycle / 0.64))
            let tailProgress = cycle > 0.48 ? smoothstep(min(1.0, (cycle - 0.48) / 0.52)) : 0.0
            let fromTrim = min(0.92, tailProgress)
            let toTrim = max(fromTrim + 0.08, writeProgress)

            let active = fullPath.trimmedPath(from: fromTrim, to: toTrim)
            context.stroke(
                active,
                with: .color(ink),
                style: StrokeStyle(lineWidth: 1.65 * strokeScale, lineCap: .round, lineJoin: .round)
            )

            let tip = settlingPoint(at: toTrim, phase: drift, baseY: baseY)
            drawInkTip(at: tip, radius: 1.18 * strokeScale, in: &context, color: ink)
        }
    }

    private func settlingPoint(at u: Double, phase: Double, baseY: Double) -> CGPoint {
        let x = 2.2 + u * 15.6
        // Oscillation dissipates by u = 0.58, settling into a calm straight line
        let decay = pow(max(0, 1.0 - u / 0.62), 1.65)
        let rise = sin(.pi * min(1.0, u / 0.62))
        let oscillation = sin(u * .pi * 4.4 - phase)
        let y = baseY - rise * decay * 2.9 * oscillation
        return CGPoint(x: x, y: y)
    }

    private func settlingWavePath(phase: Double, baseY: Double) -> Path {
        let steps = 28
        var points: [CGPoint] = []
        points.reserveCapacity(steps + 1)
        for i in 0...steps {
            let u = Double(i) / Double(steps)
            points.append(settlingPoint(at: u, phase: phase, baseY: baseY))
        }
        return smoothCurve(through: points)
    }

    // MARK: - Preparing: Smooth sweeping open arc

    private func drawPreparingArc(
        in context: inout GraphicsContext,
        t: Double,
        ink: Color,
        ghost: Color
    ) {
        let center = CGPoint(x: 10, y: 10)
        var track = Path()
        track.addArc(center: center, radius: 5.6, startAngle: .zero, endAngle: .degrees(360), clockwise: false)
        context.stroke(track, with: .color(ghost.opacity(0.22)), style: StrokeStyle(lineWidth: 1.1))

        let spin = reduceMotion ? -0.6 : t * 2.6
        let cycle = reduceMotion ? 0.5 : (sin(t * 2.2) * 0.5 + 0.5)
        let sweep = 1.65 + cycle * 1.45

        let steps = 20
        var points: [CGPoint] = []
        points.reserveCapacity(steps + 1)
        for i in 0...steps {
            let u = Double(i) / Double(steps)
            let angle = spin + u * sweep
            let r = 5.6 + 0.22 * sin(angle * 2.0)
            points.append(CGPoint(x: center.x + cos(angle) * r, y: center.y + sin(angle) * r))
        }
        let arc = smoothCurve(through: points)
        context.stroke(arc, with: .color(ink), style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
        if let end = points.last {
            drawInkTip(at: end, radius: 1.1, in: &context, color: ink)
        }
    }

    // MARK: - Geometry Helpers

    private func drawInkTip(
        at point: CGPoint,
        radius: Double,
        in context: inout GraphicsContext,
        color: Color
    ) {
        let rect = CGRect(x: point.x - radius, y: point.y - radius, width: radius * 2, height: radius * 2)
        context.fill(Path(ellipseIn: rect), with: .color(color))
    }

    private func smoothstep(_ x: Double) -> Double {
        let clamped = max(0, min(1, x))
        return clamped * clamped * (3.0 - 2.0 * clamped)
    }

    private func smoothCurve(through points: [CGPoint]) -> Path {
        var path = Path()
        guard let first = points.first else { return path }
        path.move(to: first)
        guard points.count > 1 else { return path }

        for index in 1..<(points.count - 1) {
            let current = points[index]
            let next = points[index + 1]
            let mid = CGPoint(x: (current.x + next.x) * 0.5, y: (current.y + next.y) * 0.5)
            path.addQuadCurve(to: mid, control: current)
        }
        if let last = points.last {
            path.addLine(to: last)
        }
        return path
    }
}

// MARK: - Shared Helper

private func buildSmoothInkCurve(through points: [CGPoint]) -> Path {
    var path = Path()
    guard let first = points.first else { return path }
    path.move(to: first)
    guard points.count > 1 else { return path }

    for index in 1..<(points.count - 1) {
        let current = points[index]
        let next = points[index + 1]
        let mid = CGPoint(x: (current.x + next.x) * 0.5, y: (current.y + next.y) * 0.5)
        path.addQuadCurve(to: mid, control: current)
    }
    if let last = points.last {
        path.addLine(to: last)
    }
    return path
}

// MARK: - Quiet Drawn Vignettes (Empty states & Editorial pauses)

/// Quiet hand-drawn ink vignettes aligned with `HeroInkTraces` and `RoughVignette` on rasc.app.
/// Static at rest (`Quiet at rest` in DESIGN-SYSTEM.md), rendered crisply via `Canvas`.
struct RascDrawnVignette: View {
    enum Kind {
        /// Loose coil of ink settling into a calm horizontal line with trailing ink bead.
        case unfinishedThought
        /// Hand-drawn voice strokes echoing `voice-wave` for dictation empty states.
        case voiceWaves
        /// Two open strokes suggesting an unsearched blank sheet.
        case openSearch
        /// Short calligraphic rule divider used in quiet onboarding moments.
        case shortRule

        var defaultSize: CGSize {
            switch self {
            case .unfinishedThought: CGSize(width: 128, height: 28)
            case .voiceWaves: CGSize(width: 96, height: 28)
            case .openSearch: CGSize(width: 76, height: 22)
            case .shortRule: CGSize(width: 72, height: 10)
            }
        }
    }

    let kind: Kind
    var size: CGSize? = nil

    @Environment(\.rascPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let resolvedSize = size ?? kind.defaultSize
        let ink = palette.noteText(for: colorScheme)
        let ghost = palette.secondaryText(for: colorScheme)

        Canvas(rendersAsynchronously: false) { context, canvasSize in
            let ref = kind.defaultSize
            guard ref.width > 0, ref.height > 0 else { return }
            context.scaleBy(
                x: canvasSize.width / ref.width,
                y: canvasSize.height / ref.height
            )

            switch kind {
            case .unfinishedThought:
                drawUnfinishedThought(in: &context, ink: ink, ghost: ghost)
            case .voiceWaves:
                drawVoiceWaves(in: &context, ink: ink, ghost: ghost)
            case .openSearch:
                drawOpenSearch(in: &context, ink: ink, ghost: ghost)
            case .shortRule:
                drawShortRule(in: &context, ink: ink, ghost: ghost)
            }
        }
        .frame(width: resolvedSize.width, height: resolvedSize.height)
        .accessibilityHidden(true)
    }

    private func drawUnfinishedThought(in context: inout GraphicsContext, ink: Color, ghost: Color) {
        let points: [CGPoint] = (0...44).map { idx in
            let u = Double(idx) / 44.0
            let x = 6.0 + u * 108.0
            let decay = pow(max(0, 1.0 - u / 0.56), 1.7)
            let rise = sin(.pi * min(1.0, u / 0.56))
            let wave = sin(u * .pi * 5.2 + 0.4) * 7.8 + cos(u * .pi * 3.1) * 1.4
            let micro = 0.35 * sin(u * 13.0)
            let y = 14.5 - rise * decay * wave + micro
            return CGPoint(x: x, y: y)
        }

        var ghostPath = buildSmoothInkCurve(through: points.map { CGPoint(x: $0.x - 0.6, y: $0.y + 1.4) })
        context.stroke(
            ghostPath,
            with: .color(ghost.opacity(0.24)),
            style: StrokeStyle(lineWidth: 1.05, lineCap: .round, lineJoin: .round)
        )

        let mainPath = buildSmoothInkCurve(through: points)
        context.stroke(
            mainPath,
            with: .color(ink.opacity(0.66)),
            style: StrokeStyle(lineWidth: 1.45, lineCap: .round, lineJoin: .round)
        )

        let bead = CGRect(x: 118.5 - 2.1, y: 14.5 - 2.1, width: 4.2, height: 4.2)
        context.fill(Path(ellipseIn: bead), with: .color(ink.opacity(0.72)))
    }

    private func drawVoiceWaves(in context: inout GraphicsContext, ink: Color, ghost: Color) {
        let heights: [Double] = [7, 13, 20, 14, 23, 12, 17, 9, 6]
        let bends: [Double] = [0.25, -0.35, 0.4, -0.2, 0.35, -0.3, 0.25, -0.2, 0.15]
        let startX = 12.0
        let stepX = 9.0
        let midY = 14.0

        for (index, height) in heights.enumerated() {
            let x = startX + Double(index) * stepX
            let half = height * 0.5
            let bend = bends[index]

            var ghostBar = Path()
            ghostBar.move(to: CGPoint(x: x + 0.9, y: midY - half + 0.6))
            ghostBar.addQuadCurve(
                to: CGPoint(x: x + 0.9, y: midY + half + 0.6),
                control: CGPoint(x: x + 0.9 + bend, y: midY + 0.6)
            )
            context.stroke(
                ghostBar,
                with: .color(ghost.opacity(0.22)),
                style: StrokeStyle(lineWidth: 1.1, lineCap: .round)
            )

            var bar = Path()
            bar.move(to: CGPoint(x: x, y: midY - half))
            bar.addQuadCurve(
                to: CGPoint(x: x, y: midY + half),
                control: CGPoint(x: x + bend, y: midY)
            )
            context.stroke(
                bar,
                with: .color(ink.opacity(0.64)),
                style: StrokeStyle(lineWidth: 1.5, lineCap: .round)
            )
        }
    }

    private func drawOpenSearch(in context: inout GraphicsContext, ink: Color, ghost: Color) {
        let leftPts: [CGPoint] = (0...16).map { i in
            let u = Double(i) / 16.0
            return CGPoint(x: 6 + u * 26, y: 11 + sin(u * .pi) * 1.4 - 0.5)
        }
        let rightPts: [CGPoint] = (0...14).map { i in
            let u = Double(i) / 14.0
            return CGPoint(x: 42 + u * 26, y: 11 - sin(u * .pi) * 1.1 + 0.4)
        }
        context.stroke(
            buildSmoothInkCurve(through: leftPts),
            with: .color(ink.opacity(0.55)),
            style: StrokeStyle(lineWidth: 1.4, lineCap: .round)
        )
        context.stroke(
            buildSmoothInkCurve(through: rightPts),
            with: .color(ghost.opacity(0.50)),
            style: StrokeStyle(lineWidth: 1.25, lineCap: .round)
        )
    }

    private func drawShortRule(in context: inout GraphicsContext, ink: Color, ghost: Color) {
        let pts: [CGPoint] = (0...20).map { i in
            let u = Double(i) / 20.0
            return CGPoint(x: 4 + u * 64, y: 5 + sin(u * .pi * 1.4) * 0.85)
        }
        context.stroke(
            buildSmoothInkCurve(through: pts.map { CGPoint(x: $0.x, y: $0.y + 1.0) }),
            with: .color(ghost.opacity(0.22)),
            style: StrokeStyle(lineWidth: 1.0, lineCap: .round)
        )
        context.stroke(
            buildSmoothInkCurve(through: pts),
            with: .color(ink.opacity(0.52)),
            style: StrokeStyle(lineWidth: 1.35, lineCap: .round)
        )
    }
}

// MARK: - Small Drawn Badge Glyphs (Onboarding voice pathways)

struct RascDrawnBadgeGlyph: View {
    enum Kind {
        case inkLine
        case voiceStroke
    }

    let kind: Kind
    var size: CGFloat = 15

    @Environment(\.rascPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let ink = palette.homeSectionLabel(for: colorScheme)

        Canvas(rendersAsynchronously: false) { context, canvasSize in
            let s = min(canvasSize.width, canvasSize.height) / 16.0
            guard s > 0 else { return }
            context.scaleBy(x: s, y: s)

            switch kind {
            case .inkLine:
                let wavePts: [CGPoint] = (0...16).map { i in
                    let u = Double(i) / 16.0
                    let x = 2.0 + u * 12.0
                    let decay = max(0, 1.0 - u / 0.72)
                    let y = 8.2 - sin(u * .pi * 2.5) * 2.4 * decay
                    return CGPoint(x: x, y: y)
                }
                context.stroke(
                    buildSmoothInkCurve(through: wavePts),
                    with: .color(ink),
                    style: StrokeStyle(lineWidth: 1.45, lineCap: .round, lineJoin: .round)
                )
                context.fill(
                    Path(ellipseIn: CGRect(x: 13.0, y: 7.4, width: 1.8, height: 1.8)),
                    with: .color(ink)
                )
            case .voiceStroke:
                let bars: [(x: Double, h: Double, bend: Double)] = [
                    (3.2, 5.2, 0.2),
                    (6.4, 9.6, -0.25),
                    (9.6, 11.4, 0.25),
                    (12.8, 6.4, -0.15)
                ]
                for bar in bars {
                    var p = Path()
                    p.move(to: CGPoint(x: bar.x, y: 8.0 - bar.h * 0.5))
                    p.addQuadCurve(
                        to: CGPoint(x: bar.x, y: 8.0 + bar.h * 0.5),
                        control: CGPoint(x: bar.x + bar.bend, y: 8.0)
                    )
                    context.stroke(p, with: .color(ink), style: StrokeStyle(lineWidth: 1.45, lineCap: .round))
                }
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

// Retained NSHostingViews can keep servicing TimelineView after orderOut.
// Observe the actual AppKit window instead of assuming SwiftUI pauses it.
struct OrbWindowVisibilityReader: NSViewRepresentable {
    @Binding var isVisible: Bool

    func makeNSView(context: Context) -> OrbWindowVisibilityView {
        let view = OrbWindowVisibilityView()
        view.onVisibilityChange = { isVisible = $0 }
        return view
    }

    func updateNSView(_ view: OrbWindowVisibilityView, context: Context) {
        view.onVisibilityChange = { isVisible = $0 }
    }
}

final class OrbWindowVisibilityView: NSView {
    var onVisibilityChange: ((Bool) -> Void)?
    private var visibilityObservation: NSKeyValueObservation?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        NotificationCenter.default.removeObserver(self)
        visibilityObservation?.invalidate()
        visibilityObservation = nil
        if let window {
            visibilityObservation = window.observe(\.isVisible, options: [.new]) { [weak self] _, _ in
                Task { @MainActor [weak self] in self?.reportVisibility() }
            }
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(windowVisibilityChanged),
                name: NSWindow.didChangeOcclusionStateNotification,
                object: window
            )
        }
        reportVisibility()
    }

    @objc private func windowVisibilityChanged(_ notification: Notification) {
        reportVisibility()
    }

    private func reportVisibility() {
        // Avoid mutating SwiftUI state during NSViewRepresentable attachment.
        Task { @MainActor [weak self] in
            guard let self else { return }
            onVisibilityChange?(window?.isVisible == true && window?.occlusionState.contains(.visible) == true)
        }
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }
}
