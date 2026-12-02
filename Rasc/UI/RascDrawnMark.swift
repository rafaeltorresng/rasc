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
        let ink = palette.noteText(for: colorScheme)
        let ghost = palette.secondaryText(for: colorScheme)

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
            style: StrokeStyle(lineWidth: 1.0, lineCap: .round)
        )

        let fullPath = settlingWavePath(phase: drift, baseY: baseY)

        // Subtle unfinished shadow across the full length
        context.stroke(
            fullPath,
            with: .color(ghost.opacity(0.32)),
            style: StrokeStyle(lineWidth: 1.1, lineCap: .round, lineJoin: .round)
        )

        if reduceMotion {
            let settled = fullPath.trimmedPath(from: 0, to: 0.92)
            context.stroke(
                settled,
                with: .color(ink),
                style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round)
            )
            let tip = settlingPoint(at: 0.92, phase: drift, baseY: baseY)
            drawInkTip(at: tip, radius: 1.15, in: &context, color: ink)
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
                style: StrokeStyle(lineWidth: 1.65, lineCap: .round, lineJoin: .round)
            )

            let tip = settlingPoint(at: toTrim, phase: drift, baseY: baseY)
            drawInkTip(at: tip, radius: 1.18, in: &context, color: ink)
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
