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
    case transcribing
    case confirmation
    case error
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

    // Notch-mode wing widths (content area on each side of the physical notch gap).
    var listeningLeftWingWidth: CGFloat = 54
    var listeningRightWingWidth: CGFloat = 64
    var transcribingLeftWingWidth: CGFloat = 44
    var transcribingRightWingWidth: CGFloat = 104
    var confirmationLeftWingWidth: CGFloat = 40
    var confirmationRightWingWidth: CGFloat = 96
    var meetingCompactLeftWingWidth: CGFloat = 62
    var meetingCompactRightWingWidth: CGFloat = 64

    // Notch-mode drop-down dimensions below the physical notch band.
    var liveTextMinBodyWidth: CGFloat = 320
    var liveTextMaxBodyWidth: CGFloat = 420
    var liveTextDropHeight: CGFloat = 46

    var errorMinBodyWidth: CGFloat = 340
    var errorMaxBodyWidth: CGFloat = 440
    var errorDropHeight: CGFloat = 44

    var meetingExpandedMinBodyWidth: CGFloat = 410
    var meetingExpandedMaxBodyWidth: CGFloat = 490
    var meetingExpandedDropHeight: CGFloat = 58

    // Floating capsule fallback (non-notched displays, external monitors, hidden menu bar).
    var floatingCapsuleBottomInset: CGFloat = 18
    var floatingCapsuleCompactHeight: CGFloat = 44
    var floatingCapsuleExpandedHeight: CGFloat = 86
    var floatingCapsuleListeningWidth: CGFloat = 296
    var floatingCapsuleLiveTextWidth: CGFloat = 404
    var floatingCapsuleTranscribingWidth: CGFloat = 248
    var floatingCapsuleConfirmationWidth: CGFloat = 216
    var floatingCapsuleErrorWidth: CGFloat = 396
    var floatingCapsuleMeetingCompactWidth: CGFloat = 214
    var floatingCapsuleMeetingExpandedWidth: CGFloat = 424
    var floatingCapsuleMeetingExpandedHeight: CGFloat = 90
}

struct NotchSurfaceLayout: Equatable, Sendable {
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

    static let idle = Self(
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
        metrics: NotchSurfaceMetrics = .standard
    ) -> NotchSurfaceLayout {
        let notch = notchRect(for: screen, metrics: metrics)
        let usableNotch = hasUsableNotch(for: screen, metrics: metrics)
        let mode = presentationMode(for: screen, metrics: metrics)

        if kind == .idle {
            return NotchSurfaceLayout(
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
            return notchLayout(for: kind, screen: screen, notch: notch, metrics: metrics)
        case .floatingCapsule:
            return floatingCapsuleLayout(
                for: kind,
                screen: screen,
                hasUsableNotch: usableNotch,
                notch: usableNotch ? notch : .zero,
                metrics: metrics
            )
        }
    }

    private static func notchLayout(
        for kind: NotchSurfaceLayoutKind,
        screen: NotchScreenDescriptor,
        notch: CGRect,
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

        let desiredLeft: CGFloat
        let desiredRight: CGFloat
        let dropDownHeight: CGFloat

        switch kind {
        case .idle:
            return .idle
        case .listening:
            desiredLeft = metrics.listeningLeftWingWidth
            desiredRight = metrics.listeningRightWingWidth
            dropDownHeight = 0
        case .listeningWithLiveText:
            let wing = expandedWingWidth(
                minBodyWidth: metrics.liveTextMinBodyWidth,
                maxBodyWidth: metrics.liveTextMaxBodyWidth,
                minimumWing: max(metrics.listeningLeftWingWidth, metrics.listeningRightWingWidth),
                notchWidth: notch.width
            )
            desiredLeft = wing
            desiredRight = wing
            dropDownHeight = metrics.liveTextDropHeight
        case .transcribing:
            desiredLeft = metrics.transcribingLeftWingWidth
            desiredRight = metrics.transcribingRightWingWidth
            dropDownHeight = 0
        case .confirmation:
            desiredLeft = metrics.confirmationLeftWingWidth
            desiredRight = metrics.confirmationRightWingWidth
            dropDownHeight = 0
        case .error:
            let wing = expandedWingWidth(
                minBodyWidth: metrics.errorMinBodyWidth,
                maxBodyWidth: metrics.errorMaxBodyWidth,
                minimumWing: metrics.confirmationLeftWingWidth,
                notchWidth: notch.width
            )
            desiredLeft = wing
            desiredRight = wing
            dropDownHeight = metrics.errorDropHeight
        case .meetingCompact:
            desiredLeft = metrics.meetingCompactLeftWingWidth
            desiredRight = metrics.meetingCompactRightWingWidth
            dropDownHeight = 0
        case .meetingExpanded:
            let wing = expandedWingWidth(
                minBodyWidth: metrics.meetingExpandedMinBodyWidth,
                maxBodyWidth: metrics.meetingExpandedMaxBodyWidth,
                minimumWing: max(metrics.meetingCompactLeftWingWidth, metrics.meetingCompactRightWingWidth),
                notchWidth: notch.width
            )
            desiredLeft = wing
            desiredRight = wing
            dropDownHeight = metrics.meetingExpandedDropHeight
        }

        let leftWing = floor(min(desiredLeft, maxLeftWing))
        let rightWing = floor(min(desiredRight, maxRightWing))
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
        metrics: NotchSurfaceMetrics
    ) -> NotchSurfaceLayout {
        let baseFrame = screen.visibleFrame.width > 0 && screen.visibleFrame.height > 0
            ? screen.visibleFrame
            : screen.frame

        let desiredSize: CGSize
        switch kind {
        case .idle:
            return .idle
        case .listening:
            desiredSize = CGSize(width: metrics.floatingCapsuleListeningWidth, height: metrics.floatingCapsuleCompactHeight)
        case .listeningWithLiveText:
            desiredSize = CGSize(width: metrics.floatingCapsuleLiveTextWidth, height: metrics.floatingCapsuleExpandedHeight)
        case .transcribing:
            desiredSize = CGSize(width: metrics.floatingCapsuleTranscribingWidth, height: metrics.floatingCapsuleCompactHeight)
        case .confirmation:
            desiredSize = CGSize(width: metrics.floatingCapsuleConfirmationWidth, height: metrics.floatingCapsuleCompactHeight)
        case .error:
            desiredSize = CGSize(width: metrics.floatingCapsuleErrorWidth, height: 56)
        case .meetingCompact:
            desiredSize = CGSize(width: metrics.floatingCapsuleMeetingCompactWidth, height: metrics.floatingCapsuleCompactHeight)
        case .meetingExpanded:
            desiredSize = CGSize(width: metrics.floatingCapsuleMeetingExpandedWidth, height: metrics.floatingCapsuleMeetingExpandedHeight)
        }

        let maxWidth = max(1, baseFrame.width - 2 * metrics.screenEdgeMargin)
        let maxHeight = max(1, baseFrame.height - metrics.floatingCapsuleBottomInset - metrics.screenEdgeMargin)
        let width = min(desiredSize.width, maxWidth)
        let height = min(desiredSize.height, maxHeight)

        let rawX = baseFrame.midX - width / 2
        let clampedX = clamp(
            rawX,
            min: baseFrame.minX + metrics.screenEdgeMargin,
            max: max(baseFrame.minX + metrics.screenEdgeMargin, baseFrame.maxX - metrics.screenEdgeMargin - width)
        )
        let rawY = baseFrame.minY + metrics.floatingCapsuleBottomInset
        let clampedY = clamp(
            rawY,
            min: baseFrame.minY,
            max: max(baseFrame.minY, baseFrame.maxY - height)
        )

        return NotchSurfaceLayout(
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

    private static func expandedWingWidth(
        minBodyWidth: CGFloat,
        maxBodyWidth: CGFloat,
        minimumWing: CGFloat,
        notchWidth: CGFloat
    ) -> CGFloat {
        let clampedTarget = min(maxBodyWidth, max(minBodyWidth, notchWidth + 2 * minimumWing))
        return max(minimumWing, ceil((clampedTarget - notchWidth) / 2))
    }

    private static func clamp(_ value: CGFloat, min lower: CGFloat, max upper: CGFloat) -> CGFloat {
        Swift.min(Swift.max(value, lower), upper)
    }
}
