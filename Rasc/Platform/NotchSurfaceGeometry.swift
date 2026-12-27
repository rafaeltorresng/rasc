import AppKit
import CoreGraphics

enum NotchSurfacePresentationMode: Equatable, Sendable {
    case notch
    case floatingCapsule
}

enum NotchSurfaceLayoutKind: Equatable, Sendable {
    case idle
    case listening
    case listeningWithLiveText
    case listeningControls
    case liveTextControls
    case transcribing
    case confirmation
    case error
    case callPrompt
    case meetingCompact
    case meetingExpanded
}

struct NotchScreenDescriptor: Equatable, Sendable {
    let frame: CGRect
    let visibleFrame: CGRect
    let safeAreaInsetsTop: CGFloat
    let auxiliaryTopLeftArea: CGRect?
    let auxiliaryTopRightArea: CGRect?
    let isMenuBarHidden: Bool

    init(
        frame: CGRect,
        visibleFrame: CGRect,
        safeAreaInsetsTop: CGFloat = 0,
        auxiliaryTopLeftArea: CGRect? = nil,
        auxiliaryTopRightArea: CGRect? = nil,
        isMenuBarHidden: Bool = false
    ) {
        self.frame = frame
        self.visibleFrame = visibleFrame
        self.safeAreaInsetsTop = max(0, safeAreaInsetsTop)
        self.auxiliaryTopLeftArea = auxiliaryTopLeftArea
        self.auxiliaryTopRightArea = auxiliaryTopRightArea
        self.isMenuBarHidden = isMenuBarHidden
    }

    init(screen: NSScreen) {
        let frame = screen.frame
        let visibleFrame = screen.visibleFrame
        let safeTop = max(0, screen.safeAreaInsets.top)
        let auxLeft = screen.auxiliaryTopLeftArea
        let auxRight = screen.auxiliaryTopRightArea
        let hasValidAuxAreas =
            (auxLeft.map { $0.width > 0 && $0.height > 0 } ?? false)
            && (auxRight.map { $0.width > 0 && $0.height > 0 } ?? false)
        let topGap = max(0, frame.maxY - visibleFrame.maxY)

        // When auto-hide or a full-screen app hides the menu bar on a notched display,
        // visibleFrame expands up to frame.maxY while safeAreaInsets.top may stay non-zero.
        let menuBarHidden: Bool
        if safeTop > 0 {
            menuBarHidden = (topGap < safeTop * 0.5) || (topGap < 1 && !hasValidAuxAreas)
        } else {
            menuBarHidden = topGap < 1
        }

        self.init(
            frame: frame,
            visibleFrame: visibleFrame,
            safeAreaInsetsTop: safeTop,
            auxiliaryTopLeftArea: auxLeft,
            auxiliaryTopRightArea: auxRight,
            isMenuBarHidden: menuBarHidden
        )
    }
}

struct NotchSurfaceMetrics: Equatable, Sendable {
    static let standard = Self()

    var defaultNotchWidth: CGFloat = 188
    var minimumNotchHeight: CGFloat = 32
    var topEarRadius: CGFloat = 10
    var bottomCornerRadius: CGFloat = 14
    var minimumAuxClearance: CGFloat = 12
    var screenEdgeMargin: CGFloat = 12

    // Both wings always share one width, so the surface stays centered on the camera.
    var compactWingWidth: CGFloat = 66
    /// The smallest surface: a mark on one side, a line of ink on the other.
    var meetingWingWidth: CGFloat = 48
    var maximumWingWidth: CGFloat = 148
    var wingLabelPadding: CGFloat = 26

    // Distance from content to the side edge, the same on both sides.
    var compactInset: CGFloat = 14
    var bodyInset: CGFloat = 18
    var bodyBottomInset: CGFloat = 12

    // Body below the band. Words keep one column, so resting the pointer only adds room beside them.
    var liveTextColumnWidth: CGFloat = 282
    var narrowBodyWidth: CGFloat = 318
    var wideBodyWidth: CGFloat = 436
    var questionBodyWidth: CGFloat = 400
    var maximumQuestionBodyWidth: CGFloat = 560
    func questionBody(fitting row: CGFloat) -> CGFloat {
        min(maximumQuestionBodyWidth, max(questionBodyWidth, 2 * ceil(row / 2)))
    }
    var bodyRowHeight: CGFloat = 36
    var meetingRowHeight: CGFloat = 48

    // Capsule under the menu bar for displays without a visible notch.
    var floatingCapsuleTopInset: CGFloat = 8
    var floatingCapsuleCompactHeight: CGFloat = 40
    var floatingCapsuleInset: CGFloat = 16
    var meetingCapsuleSize = CGSize(width: 76, height: 30)
    var meetingCapsuleInset: CGFloat = 12
    var questionCapsuleHeight: CGFloat = 56
    var floatingCapsuleMaximumCompactWidth: CGFloat = 300
    /// Between what the capsule says and its controls, and from a control to the capsule's round end.
    var controlsGap: CGFloat = 16
    var controlsInset: CGFloat = 7
    var inkWidth: CGFloat = 42
    var checkWidth: CGFloat = 15
    var clockWidth: CGFloat = 28
}

struct NotchSurfaceLayout: Equatable, Sendable {
    let kind: NotchSurfaceLayoutKind
    let mode: NotchSurfacePresentationMode
    let hasUsableNotch: Bool
    let notchRect: CGRect
    let panelRect: CGRect
    let leftWingWidth: CGFloat
    let rightWingWidth: CGFloat
    let notchGapWidth: CGFloat
    let notchBandHeight: CGFloat
    let dropDownHeight: CGFloat
    let topEarWidth: CGFloat

    var isExpandedBelowNotch: Bool {
        mode == .notch && dropDownHeight > 0
    }

    /// Whether anything is written below the band, or instead of it. The capsule has no camera to write
    /// around, so its controls join the same row.
    var hasBody: Bool {
        switch kind {
        case .idle, .listening, .transcribing, .confirmation, .meetingCompact: false
        case .listeningControls: mode == .notch
        default: true
        }
    }

    static let idle = Self(
        kind: .idle,
        mode: .floatingCapsule,
        hasUsableNotch: false,
        notchRect: .zero,
        panelRect: .zero,
        leftWingWidth: 0,
        rightWingWidth: 0,
        notchGapWidth: 0,
        notchBandHeight: 0,
        dropDownHeight: 0,
        topEarWidth: 0
    )
}

enum NotchSurfaceGeometry {
    static func displayID(for screen: NSScreen) -> CGDirectDisplayID? {
        screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
    }

    /// Selects the active display by `CGDirectDisplayID` instead of comparing screen frames.
    static func matchingDisplayID(
        preferredID: CGDirectDisplayID?,
        availableIDs: [CGDirectDisplayID],
        fallbackID: CGDirectDisplayID?
    ) -> CGDirectDisplayID? {
        if let preferredID, availableIDs.contains(preferredID) {
            return preferredID
        }
        if let fallbackID, availableIDs.contains(fallbackID) {
            return fallbackID
        }
        return availableIDs.first
    }

    static func notchRect(
        for screen: NotchScreenDescriptor,
        metrics: NotchSurfaceMetrics = .standard
    ) -> CGRect {
        guard screen.safeAreaInsetsTop > 0, screen.frame.width > 0, screen.frame.height > 0 else {
            return .zero
        }

        if let left = screen.auxiliaryTopLeftArea,
           let right = screen.auxiliaryTopRightArea,
           left.width > 0, left.height > 0,
           right.width > 0, right.height > 0,
           right.minX > left.maxX {
            let notchWidth = right.minX - left.maxX
            let notchHeight = max(screen.safeAreaInsetsTop, min(left.height, right.height))
            return CGRect(
                x: left.maxX,
                y: screen.frame.maxY - notchHeight,
                width: notchWidth,
                height: notchHeight
            )
        }

        let maxFallbackWidth = max(0, screen.frame.width - 2 * metrics.screenEdgeMargin)
        let notchWidth = min(metrics.defaultNotchWidth, maxFallbackWidth)
        guard notchWidth > 0 else { return .zero }

        let notchHeight = max(screen.safeAreaInsetsTop, min(metrics.minimumNotchHeight, screen.frame.height))
        return CGRect(
            x: screen.frame.midX - notchWidth / 2,
            y: screen.frame.maxY - notchHeight,
            width: notchWidth,
            height: notchHeight
        )
    }

    static func hasUsableNotch(
        for screen: NotchScreenDescriptor,
        metrics: NotchSurfaceMetrics = .standard
    ) -> Bool {
        let notch = notchRect(for: screen, metrics: metrics)
        guard notch.width > 0, notch.height > 0 else { return false }
        let minimumSideSpace = metrics.screenEdgeMargin + metrics.topEarRadius
        return (notch.minX - screen.frame.minX) >= minimumSideSpace
            && (screen.frame.maxX - notch.maxX) >= minimumSideSpace
    }

    static func presentationMode(
        for screen: NotchScreenDescriptor,
        metrics: NotchSurfaceMetrics = .standard
    ) -> NotchSurfacePresentationMode {
        guard !screen.isMenuBarHidden, hasUsableNotch(for: screen, metrics: metrics) else {
            return .floatingCapsule
        }
        return .notch
    }

    static func layout(
        for kind: NotchSurfaceLayoutKind,
        screen: NotchScreenDescriptor,
        labelWidth: CGFloat = 0,
        rowWidth: CGFloat = 0,
        metrics: NotchSurfaceMetrics = .standard
    ) -> NotchSurfaceLayout {
        let notch = notchRect(for: screen, metrics: metrics)
        let usableNotch = hasUsableNotch(for: screen, metrics: metrics)
        let mode = presentationMode(for: screen, metrics: metrics)

        if kind == .idle {
            return NotchSurfaceLayout(
                kind: kind,
                mode: mode,
                hasUsableNotch: usableNotch,
                notchRect: usableNotch ? notch : .zero,
                panelRect: .zero,
                leftWingWidth: 0,
                rightWingWidth: 0,
                notchGapWidth: 0,
                notchBandHeight: 0,
                dropDownHeight: 0,
                topEarWidth: 0
            )
        }

        switch mode {
        case .notch:
            return notchLayout(
                for: kind, screen: screen, notch: notch, labelWidth: labelWidth, rowWidth: rowWidth, metrics: metrics
            )
        case .floatingCapsule:
            return floatingCapsuleLayout(
                for: kind,
                screen: screen,
                hasUsableNotch: usableNotch,
                notch: usableNotch ? notch : .zero,
                labelWidth: labelWidth,
                rowWidth: rowWidth,
                metrics: metrics
            )
        }
    }

    private static func notchLayout(
        for kind: NotchSurfaceLayoutKind,
        screen: NotchScreenDescriptor,
        notch: CGRect,
        labelWidth: CGFloat,
        rowWidth: CGFloat,
        metrics: NotchSurfaceMetrics
    ) -> NotchSurfaceLayout {
        let earWidth = metrics.topEarRadius

        // Hard screen bounds keep the panel (including flared top ears) strictly inside the display.
        let maxLeftByScreen = max(0, (notch.minX - screen.frame.minX) - metrics.screenEdgeMargin - earWidth)
        let maxRightByScreen = max(0, (screen.frame.maxX - notch.maxX) - metrics.screenEdgeMargin - earWidth)

        // Also respect menu bar auxiliary areas so wings never swallow the whole top bar.
        let maxLeftByAux = screen.auxiliaryTopLeftArea.flatMap { rect -> CGFloat? in
            rect.width > 0 ? max(0, rect.width - metrics.minimumAuxClearance - earWidth) : nil
        } ?? maxLeftByScreen
        let maxRightByAux = screen.auxiliaryTopRightArea.flatMap { rect -> CGFloat? in
            rect.width > 0 ? max(0, rect.width - metrics.minimumAuxClearance - earWidth) : nil
        } ?? maxRightByScreen

        let maxLeftWing = min(maxLeftByScreen, maxLeftByAux)
        let maxRightWing = min(maxRightByScreen, maxRightByAux)

        let desiredWing: CGFloat
        let dropDownHeight: CGFloat

        func wing(forBody width: CGFloat) -> CGFloat {
            max(metrics.compactWingWidth, ceil((width - notch.width) / 2))
        }

        switch kind {
        case .idle:
            return .idle
        case .listening, .transcribing, .confirmation:
            desiredWing = min(metrics.maximumWingWidth, max(metrics.compactWingWidth, ceil(labelWidth) + metrics.wingLabelPadding))
            dropDownHeight = 0
        case .meetingCompact:
            desiredWing = metrics.meetingWingWidth
            dropDownHeight = 0
        case .listeningWithLiveText, .listeningControls:
            desiredWing = wing(forBody: metrics.narrowBodyWidth)
            dropDownHeight = metrics.bodyRowHeight + metrics.bodyBottomInset
        case .liveTextControls:
            desiredWing = wing(forBody: metrics.wideBodyWidth)
            dropDownHeight = metrics.bodyRowHeight + metrics.bodyBottomInset
        case .error, .callPrompt:
            desiredWing = wing(forBody: metrics.questionBody(fitting: rowWidth))
            dropDownHeight = metrics.bodyRowHeight + metrics.bodyBottomInset
        case .meetingExpanded:
            desiredWing = wing(forBody: metrics.wideBodyWidth)
            dropDownHeight = metrics.meetingRowHeight + metrics.bodyBottomInset
        }

        let sharedWing = floor(min(desiredWing, maxLeftWing, maxRightWing))
        let leftWing = sharedWing
        let rightWing = sharedWing
        let panelWidth = leftWing + notch.width + rightWing + 2 * earWidth
        let panelHeight = min(notch.height + dropDownHeight, max(notch.height, screen.frame.height - metrics.screenEdgeMargin))
        let actualDropHeight = max(0, panelHeight - notch.height)

        let rawMinX = notch.minX - leftWing - earWidth
        let clampedMinX = clamp(
            rawMinX,
            min: screen.frame.minX,
            max: max(screen.frame.minX, screen.frame.maxX - panelWidth)
        )
        let panelRect = CGRect(
            x: clampedMinX,
            y: screen.frame.maxY - panelHeight,
            width: panelWidth,
            height: panelHeight
        )

        return NotchSurfaceLayout(
            kind: kind,
            mode: .notch,
            hasUsableNotch: true,
            notchRect: notch,
            panelRect: panelRect,
            leftWingWidth: leftWing,
            rightWingWidth: rightWing,
            notchGapWidth: notch.width,
            notchBandHeight: notch.height,
            dropDownHeight: actualDropHeight,
            topEarWidth: earWidth
        )
    }

    private static func floatingCapsuleLayout(
        for kind: NotchSurfaceLayoutKind,
        screen: NotchScreenDescriptor,
        hasUsableNotch: Bool,
        notch: CGRect,
        labelWidth: CGFloat,
        rowWidth: CGFloat,
        metrics: NotchSurfaceMetrics
    ) -> NotchSurfaceLayout {
        let baseFrame = screen.visibleFrame.width > 0 && screen.visibleFrame.height > 0
            ? screen.visibleFrame
            : screen.frame

        // The compact capsule hugs what it says; an even width keeps it on whole pixels when centered.
        let mark = kind == .confirmation ? metrics.checkWidth + 8 : metrics.inkWidth + 12
        let hug = 2 * metrics.floatingCapsuleInset + mark + max(metrics.clockWidth, ceil(labelWidth))
        let compactWidth = min(metrics.floatingCapsuleMaximumCompactWidth, 2 * ceil(hug / 2))
        let bodyHeight = metrics.floatingCapsuleCompactHeight + metrics.bodyRowHeight + metrics.bodyBottomInset
        let desiredSize: CGSize
        switch kind {
        case .idle:
            return .idle
        case .meetingCompact:
            desiredSize = metrics.meetingCapsuleSize
        case .callPrompt, .error:
            desiredSize = CGSize(width: metrics.questionBody(fitting: rowWidth), height: metrics.questionCapsuleHeight)
        case .listening, .transcribing, .confirmation:
            desiredSize = CGSize(width: compactWidth, height: metrics.floatingCapsuleCompactHeight)
        case .listeningControls:
            let width = metrics.floatingCapsuleInset + rowWidth + metrics.controlsInset
            desiredSize = CGSize(width: 2 * ceil(width / 2), height: metrics.floatingCapsuleCompactHeight)
        case .listeningWithLiveText:
            desiredSize = CGSize(width: metrics.narrowBodyWidth, height: bodyHeight)
        case .liveTextControls:
            desiredSize = CGSize(width: metrics.wideBodyWidth, height: bodyHeight)
        case .meetingExpanded:
            desiredSize = CGSize(
                width: metrics.wideBodyWidth, height: bodyHeight - metrics.bodyRowHeight + metrics.meetingRowHeight
            )
        }

        let maxWidth = max(1, baseFrame.width - 2 * metrics.screenEdgeMargin)
        let maxHeight = max(1, baseFrame.height - metrics.floatingCapsuleTopInset - metrics.screenEdgeMargin)
        let width = min(desiredSize.width, maxWidth)
        let height = min(desiredSize.height, maxHeight)

        let rawX = baseFrame.midX - width / 2
        let clampedX = clamp(
            rawX,
            min: baseFrame.minX + metrics.screenEdgeMargin,
            max: max(baseFrame.minX + metrics.screenEdgeMargin, baseFrame.maxX - metrics.screenEdgeMargin - width)
        )
        // With the menu bar hidden on a notched display, stay clear of the camera housing.
        let housing = screen.isMenuBarHidden ? screen.safeAreaInsetsTop : 0
        let top = min(baseFrame.maxY, screen.frame.maxY - housing)
        let rawY = top - metrics.floatingCapsuleTopInset - height
        let clampedY = clamp(
            rawY,
            min: baseFrame.minY,
            max: max(baseFrame.minY, baseFrame.maxY - height)
        )

        return NotchSurfaceLayout(
            kind: kind,
            mode: .floatingCapsule,
            hasUsableNotch: hasUsableNotch,
            notchRect: notch,
            panelRect: CGRect(x: clampedX, y: clampedY, width: width, height: height),
            leftWingWidth: 0,
            rightWingWidth: 0,
            notchGapWidth: 0,
            notchBandHeight: 0,
            dropDownHeight: 0,
            topEarWidth: 0
        )
    }

    /// Silhouette hidden exactly behind the camera housing; the surface grows from it and returns to it.
    static func collapsedSize(for layout: NotchSurfaceLayout) -> CGSize {
        CGSize(width: layout.notchGapWidth, height: layout.notchBandHeight)
    }

    private static func clamp(_ value: CGFloat, min lower: CGFloat, max upper: CGFloat) -> CGFloat {
        Swift.min(Swift.max(value, lower), upper)
    }
}
