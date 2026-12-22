import AppKit
import SwiftUI

/// Pure geometry for the drawn ink line: a calligraphic ribbon, thin at both ends, that lies almost
/// flat in silence and swells with speech.
enum RascInkGeometry {
    /// Closed outline of a ribbon following the wave, so the stroke tapers like a pen.
    static func ribbon(
        in size: CGSize,
        level: Double,
        phase: Double,
        seed: Double = 0,
        weight: Double = 1.7
    ) -> Path {
        guard size.width > 2, size.height > 2 else { return Path() }
        let level = min(1, max(0, level))
        let steps = max(18, Int(size.width / 1.5))
        let inset = 1.0
        let span = size.width - 2 * inset
        let swell = pow(level, 0.78) * (size.height / 2 - weight)
        let cycles = max(1.2, size.width / 17)

        let points = (0...steps).map { index -> CGPoint in
            let u = Double(index) / Double(steps)
            let envelope = pow(sin(.pi * u), 1.35)
            // A resting hand is never ruler-straight.
            let hand = 0.55 * sin(u * .pi * 2.3 + seed) * sin(.pi * u)
            let wave = sin(u * .pi * 2 * cycles - phase + seed)
                + 0.32 * sin(u * .pi * 3.1 * cycles + phase * 0.55 + seed * 2)
            return CGPoint(x: inset + u * span, y: size.height / 2 + hand - envelope * swell * wave / 1.32)
        }

        var upper: [CGPoint] = []
        var lower: [CGPoint] = []
        for (index, point) in points.enumerated() {
            let before = points[max(0, index - 1)], after = points[min(steps, index + 1)]
            let dx = after.x - before.x, dy = after.y - before.y
            let length = max(0.001, hypot(dx, dy))
            let u = Double(index) / Double(steps)
            let half = weight / 2 * (0.42 + 0.58 * pow(sin(.pi * u), 0.6))
            upper.append(CGPoint(x: point.x - dy / length * half, y: point.y + dx / length * half))
            lower.append(CGPoint(x: point.x + dy / length * half, y: point.y - dx / length * half))
        }
        var path = Path()
        path.addLines(upper + lower.reversed())
        path.closeSubpath()
        return path
    }
}

/// One voice as one line of ink. Used by the notch, the recorder capsule and Meeting, so
/// "someone is speaking" looks the same everywhere. Motionless in silence and under Reduce Motion.
struct RascInkLine: View {
    let level: Double
    var ink: Color
    var ghost: Color
    /// Gives two lines shown together a different hand.
    var seed: Double = 0
    var weight: Double = 1.7

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.rascDrawnFrozenTime) private var frozenTime

    var body: some View {
        Group {
            if let frozenTime {
                InkLineCanvas(level: level, time: frozenTime, ink: ink, ghost: ghost, seed: seed, weight: weight)
            } else if reduceMotion {
                // Loudness reads as ink density instead of movement.
                InkLineCanvas(level: 0.35, time: 0.4, ink: ink, ghost: ghost, seed: seed, weight: weight)
                    .opacity(0.5 + 0.5 * min(1, max(0, level)))
            } else {
                MovingInkLine(level: level, ink: ink, ghost: ghost, seed: seed, weight: weight)
            }
        }
        .accessibilityHidden(true)
    }
}

/// The moving line. It is on screen for whole meetings, so it draws two layers itself: the same line as
/// a SwiftUI timeline costs many times more than transcribing does.
private struct MovingInkLine: NSViewRepresentable {
    let level: Double
    let ink: Color
    let ghost: Color
    let seed: Double
    let weight: Double

    func makeNSView(context: Context) -> InkLineView { InkLineView() }

    func updateNSView(_ view: InkLineView, context: Context) {
        view.show(level: level, ink: NSColor(ink), ghost: NSColor(ghost.opacity(0.42)), seed: seed, weight: weight)
    }
}

/// Moves only while there is a voice and someone can see it.
final class InkLineView: NSView {
    private let inkLayer = CAShapeLayer()
    private let ghostLayer = CAShapeLayer()
    private var link: CADisplayLink?
    private var level = 0.0
    private var drawnLevel = 0.0
    private var phase = 0.0
    private var seed = 0.0
    private var weight = 1.7

    var isMoving: Bool { link.map { !$0.isPaused } ?? false }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        for shape in [ghostLayer, inkLayer] { layer?.addSublayer(shape) }
        setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func show(level: Double, ink: NSColor, ghost: NSColor, seed: Double, weight: Double) {
        self.level = min(1, max(0, level))
        (self.seed, self.weight) = (seed, weight)
        withoutImplicitAnimation {
            inkLayer.fillColor = ink.cgColor
            ghostLayer.fillColor = ghost.cgColor
        }
        updateMotion()
    }

    override func layout() {
        super.layout()
        draw()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        let scale = window?.backingScaleFactor ?? 2
        for shape in [ghostLayer, inkLayer] { shape.contentsScale = scale }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        link?.invalidate()
        link = nil
        NotificationCenter.default.removeObserver(self)
        guard let window else { return }
        NotificationCenter.default.addObserver(
            self, selector: #selector(updateMotion), name: NSWindow.didChangeOcclusionStateNotification, object: window
        )
        let link = displayLink(target: self, selector: #selector(step))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 24, maximum: 30, preferred: 30)
        link.isPaused = true
        link.add(to: .main, forMode: .common)
        self.link = link
        draw()
        updateMotion()
    }

    @objc private func updateMotion() {
        let isVisible = window?.occlusionState.contains(.visible) == true
        link?.isPaused = !isVisible || (level < 0.03 && drawnLevel < 0.01)
    }

    @objc private func step(_ link: CADisplayLink) {
        phase = link.timestamp.truncatingRemainder(dividingBy: 3_600) * 5.2
        drawnLevel += ((level < 0.03 ? 0 : level) - drawnLevel) * 0.35
        draw()
        updateMotion()
    }

    private func draw() {
        withoutImplicitAnimation {
            for shape in [ghostLayer, inkLayer] { shape.frame = bounds }
            ghostLayer.frame.origin.y += 0.9
            ghostLayer.path = RascInkGeometry.ribbon(
                in: bounds.size, level: drawnLevel * 0.62, phase: phase - 0.7, seed: seed + 0.5, weight: weight * 0.6
            ).cgPath
            inkLayer.path = RascInkGeometry.ribbon(in: bounds.size, level: drawnLevel, phase: phase, seed: seed, weight: weight).cgPath
        }
    }

    private func withoutImplicitAnimation(_ change: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        change()
        CATransaction.commit()
    }
}

private struct InkRibbon: Shape {
    let level: Double
    let phase: Double
    let seed: Double
    let weight: Double

    func path(in rect: CGRect) -> Path {
        RascInkGeometry.ribbon(in: rect.size, level: level, phase: phase, seed: seed, weight: weight)
    }
}

private struct InkLineCanvas: View {
    let level: Double
    let time: Double
    let ink: Color
    let ghost: Color
    let seed: Double
    let weight: Double

    var body: some View {
        let phase = time * 5.2
        ZStack {
            InkRibbon(level: level * 0.62, phase: phase - 0.7, seed: seed + 0.5, weight: weight * 0.6)
                .fill(ghost.opacity(0.42))
                .offset(y: 0.9)
            InkRibbon(level: level, phase: phase, seed: seed, weight: weight)
                .fill(ink)
        }
    }
}

/// Small static marks drawn with the same pen as `RascInkLine`.
struct RascInkGlyph: View {
    enum Kind: Equatable {
        case check, alert, cross, stop, pause, margin
    }

    let kind: Kind
    var ink: Color
    var size: CGFloat = 14
    /// Writes the mark once when it appears. Ignored under Reduce Motion.
    var drawsOn = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.rascDrawnFrozenTime) private var frozenTime
    @State private var progress: CGFloat = 0

    var body: some View {
        let isStatic = !drawsOn || reduceMotion || frozenTime != nil
        Group {
            if kind == .stop {
                InkStrokes(kind: kind).fill(ink)
            } else {
                InkStrokes(kind: kind)
                    .trim(from: 0, to: isStatic ? 1 : progress)
                    .stroke(ink, style: StrokeStyle(lineWidth: 1.7 * size / 14, lineCap: .round, lineJoin: .round))
            }
        }
        .frame(width: size, height: size)
        .onAppear {
            guard !isStatic else { return }
            withAnimation(.easeOut(duration: 0.24).delay(0.04)) { progress = 1 }
        }
        .accessibilityHidden(true)
    }
}

private struct InkStrokes: Shape {
    let kind: RascInkGlyph.Kind

    func path(in rect: CGRect) -> Path {
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + x / 14 * rect.width, y: rect.minY + y / 14 * rect.height)
        }
        var path = Path()
        switch kind {
        case .check:
            path.move(to: p(2.3, 7.6))
            path.addQuadCurve(to: p(5.5, 11.2), control: p(4.3, 8.9))
            path.addQuadCurve(to: p(12, 2.9), control: p(8.0, 6.0))
        case .alert:
            path.move(to: p(7.2, 2.0))
            path.addQuadCurve(to: p(6.9, 8.4), control: p(6.7, 5.2))
            path.move(to: p(6.95, 11.7))
            path.addLine(to: p(7.05, 11.8))
        case .cross:
            path.move(to: p(3.2, 3.0))
            path.addQuadCurve(to: p(10.9, 11.1), control: p(7.4, 6.5))
            path.move(to: p(10.8, 3.2))
            path.addQuadCurve(to: p(3.1, 10.9), control: p(6.6, 7.4))
        case .stop:
            path.move(to: p(3.4, 3.1))
            path.addQuadCurve(to: p(10.7, 2.9), control: p(7.0, 2.6))
            path.addQuadCurve(to: p(11.0, 10.8), control: p(11.4, 6.8))
            path.addQuadCurve(to: p(3.2, 11.0), control: p(7.2, 11.4))
            path.addQuadCurve(to: p(3.4, 3.1), control: p(2.7, 7.0))
            path.closeSubpath()
        case .pause:
            path.move(to: p(4.6, 2.8))
            path.addQuadCurve(to: p(4.5, 11.2), control: p(4.2, 7.0))
            path.move(to: p(9.5, 2.9))
            path.addQuadCurve(to: p(9.4, 11.1), control: p(9.9, 7.0))
        case .margin:
            // A sheet with its margin ruled off.
            path.move(to: p(1.8, 2.4))
            path.addQuadCurve(to: p(12.2, 2.2), control: p(7.0, 1.6))
            path.addQuadCurve(to: p(12.1, 11.8), control: p(12.7, 7.0))
            path.addQuadCurve(to: p(1.9, 11.7), control: p(7.0, 12.3))
            path.addQuadCurve(to: p(1.8, 2.4), control: p(1.3, 7.0))
            path.move(to: p(8.7, 2.2))
            path.addQuadCurve(to: p(8.8, 11.9), control: p(8.3, 7.0))
        }
        return path
    }
}
