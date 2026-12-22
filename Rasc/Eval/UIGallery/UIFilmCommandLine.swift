#if DEBUG
import AppKit
import RascCore
import SwiftUI

/// DEBUG-only film of the capsules in motion, as the window server composites them: real growth,
/// shadows, fades and hover, which still renders and `cacheDisplay` cannot show.
///
/// `Rasc.app/Contents/MacOS/Rasc --ui-film <output dir> [scene] [light|dark] [reduce-motion] [contrast]`
/// writes `<scene>/<frame>.png` and exits. The display options apply to this process only.
/// `ui-cost` in place of a scene films nothing and prints the CPU each surface uses while it listens.
/// Every string is a fixture; no microphone, note database, clipboard or other app is touched.
enum UIFilmCommandLine {
    static let launchArgument = "--ui-film"

    @MainActor static func runIfRequested() -> Bool {
        let args = ProcessInfo.processInfo.arguments
        guard let index = args.firstIndex(of: launchArgument), args.indices.contains(index + 1) else { return false }
        let output = URL(fileURLWithPath: args[index + 1], isDirectory: true)
        let options = args.dropFirst(index + 2)
        let only = options.first { $0.contains("-") && $0 != "reduce-motion" }
        if options.contains("light") { NSApp.appearance = NSAppearance(named: .aqua) }
        if options.contains("dark") { NSApp.appearance = NSAppearance(named: .darkAqua) }
        if options.contains("reduce-motion") { turnOn(#selector(getter: NSWorkspace.accessibilityDisplayShouldReduceMotion)) }
        if options.contains("contrast") {
            turnOn(#selector(getter: NSWorkspace.accessibilityDisplayShouldIncreaseContrast))
            NSApp.appearance = NSAppearance(named: options.contains("light") ? .accessibilityHighContrastAqua : .accessibilityHighContrastDarkAqua)
        }
        Task { @MainActor in
            do {
                try await UIFilm(output: output, only: only).record()
                exit(0)
            } catch {
                fputs("UI film failed: \(error)\n", stderr)
                exit(1)
            }
        }
        return true
    }

    /// Answers yes to a system display option inside this process, leaving the Mac's own setting alone.
    private static func turnOn(_ option: Selector) {
        let yes: @convention(block) (AnyObject) -> Bool = { _ in true }
        guard let method = class_getInstanceMethod(NSWorkspace.self, option) else { return }
        method_setImplementation(method, imp_implementationWithBlock(yes))
    }
}

@MainActor
private final class UIFilm {
    private typealias CaptureWindow = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?

    private let output: URL
    private let only: String?
    private let captureWindow: CaptureWindow
    private let screen: NSScreen
    private var frames: [(name: String, image: CGImage?, milliseconds: Int)] = []

    init(output: URL, only: String?) throws {
        // Only this process's own windows are read, so no Screen Recording permission is involved.
        guard let symbol = dlsym(dlopen(nil, RTLD_NOW), "CGWindowListCreateImage"),
              let screen = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) ?? NSScreen.main
        else { throw CocoaError(.featureUnsupported) }
        captureWindow = unsafeBitCast(symbol, to: CaptureWindow.self)
        (self.output, self.only, self.screen) = (output, only, screen)
    }

    func record() async throws {
        if only == "ui-cost" { return try await measureCost() }
        let notched = NotchScreenDescriptor(screen: screen)
        let plain = NotchScreenDescriptor(frame: screen.frame, visibleFrame: screen.visibleFrame)
        for (name, descriptor) in [("notch", notched), ("capsule", plain)] {
            if name == "notch", !NotchSurfaceGeometry.hasUsableNotch(for: notched) { continue }
            if only == nil || only == "\(name)-dictate" { try await dictate("\(name)-dictate", descriptor) }
            if only == nil || only == "\(name)-meeting" { try await meeting("\(name)-meeting", descriptor) }
        }
        for style in VoiceRecorderStyle.allCases where only == nil || only == "bottom-\(style)" {
            try await bottom("bottom-\(style)", style: style)
        }
    }

    // MARK: - Scenes

    private func dictate(_ scene: String, _ descriptor: NotchScreenDescriptor) async throws {
        let controller = NotchSurfaceController(fixedScreen: descriptor)
        let actions = NotchSurfaceActions(onPrimaryAction: {}, onDismiss: {})
        func listening(_ seconds: Int, _ text: String?) -> NotchSurfaceDisplayState {
            .listening(modeLabel: "Dictating", elapsedSeconds: seconds, level: 0.6, liveText: text, isSecureInput: false)
        }
        func film(_ label: String, _ seconds: Double = 0.45) async { await self.film(label, seconds) { controller.panel } }

        controller.update(displayState: .preparing(statusLabel: "Getting ready…"), actions: actions)
        await film("open")
        controller.update(displayState: listening(0, nil), actions: actions)
        await film("listening")
        controller.model.actions.onHoverChanged?(true)
        await film("quiet-hover", 0.5)
        controller.model.actions.onHoverChanged?(false)
        await film("quiet-unhover", 0.6)
        controller.update(displayState: listening(2, "send the revised"), actions: actions)
        await film("words")
        controller.update(displayState: listening(3, "send the revised proposal today and book the call with the design team"), actions: actions)
        await film("more-words", 0.25)
        controller.model.actions.onHoverChanged?(true)
        await film("hover", 0.6)
        point(in: controller.panel, fromTopRight: CGPoint(x: 52, y: 26), of: controller.model.layout.panelRect.size)
        await film("hover-finish", 0.3)
        point(in: controller.panel, fromTopRight: CGPoint(x: 150, y: 26), of: controller.model.layout.panelRect.size)
        controller.model.actions.onHoverChanged?(false)
        await film("unhover", 0.75)
        controller.update(displayState: .transcribing(elapsedSeconds: 3, statusLabel: "Transcribing…"), actions: actions)
        await film("transcribing", 0.55)
        controller.update(displayState: .confirmation(label: "Inserted"))
        await film("inserted", 0.6)
        controller.update(displayState: .confirmation(label: "Thought saved"), actions: NotchSurfaceActions(onTapBody: {}, onDismiss: {}))
        await film("saved")
        controller.model.actions.onHoverChanged?(true)
        await film("saved-hover", 0.6)
        controller.update(displayState: .error(message: "Discard 42 s recording?", actionTitle: "Discard", secondaryTitle: "Resume"),
                          actions: NotchSurfaceActions(onPrimaryAction: {}, onSecondaryAction: {}, onDismiss: {}))
        await film("discard")
        controller.hide()
        await film("close", 0.4)
        try save(scene)
    }

    private func meeting(_ scene: String, _ descriptor: NotchScreenDescriptor) async throws {
        let controller = NotchSurfaceController(fixedScreen: descriptor)
        func film(_ label: String, _ seconds: Double = 0.45) async { await self.film(label, seconds) { controller.panel } }
        let answers = NotchSurfaceActions(onPrimaryAction: {}, onSecondaryAction: {})
        let actions = NotchSurfaceActions(onTapBody: {}, onPrimaryAction: {}, onSecondaryAction: {})
        func compact(_ seconds: Int, warning: Bool = false) -> NotchSurfaceDisplayState {
            .meetingCompact(elapsedSeconds: seconds, youLevel: 0.2, othersLevel: 0.7, isMutedOrSilentWarning: warning)
        }

        controller.update(displayState: MeetingCallWatcher.Prompt.started(.init(name: "Zoom")).displayState, actions: answers, owner: .callPrompt)
        await film("prompt")
        controller.update(displayState: compact(0), actions: actions, owner: .meeting)
        controller.hide(owner: .callPrompt)
        await film("compact")
        controller.setMeetingHoverContext(lastSpeaker: "Others", lastLine: "Perfeito. E o orçamento de janeiro, ficou em quanto?", warningText: nil)
        controller.model.actions.onHoverChanged?(true)
        await film("hover", 0.6)
        controller.setMeetingHoverContext(lastSpeaker: "You", lastLine: "Eu falo com ela hoje e confirmo no fim do dia.", warningText: nil)
        await film("next-line", 0.3)
        controller.setMeetingStatus(isPaused: true, warning: nil)
        await film("pause", 0.35)
        controller.setMeetingStatus(isPaused: false, warning: nil)
        controller.model.actions.onHoverChanged?(false)
        await film("unhover", 0.75)
        controller.update(displayState: compact(9, warning: true), actions: actions, owner: .meeting)
        await film("warning", 0.3)
        controller.update(
            displayState: .listening(modeLabel: "Dictating", elapsedSeconds: 0, level: 0.6, liveText: nil, isSecureInput: false),
            actions: NotchSurfaceActions(onPrimaryAction: {}, onDismiss: {})
        )
        await film("dictate-over")
        controller.hide()
        await film("back")
        controller.hide(owner: .meeting)
        await film("close", 0.4)
        try save(scene)
    }

    private func bottom(_ scene: String, style: VoiceRecorderStyle) async throws {
        let suite = "UIFilm.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suite) else { throw CocoaError(.featureUnsupported) }
        let root = FileManager.default.temporaryDirectory.appending(path: suite)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
        let words = FilmWords()
        let capture = VoiceCapture(
            preferences: defaults,
            supported: true,
            input: .init(authorization: { .authorized }, requestAccess: { true }, start: { _, _ in
                try await Task.sleep(for: .milliseconds(350))
                let buffer = MicBuffer(rate: 16_000)
                let tone = (0..<1_600).map { Float(sin(Double($0) * 0.09)) * 0.1 }
                Task {
                    for _ in 0..<120 {
                        tone.withUnsafeBufferPointer { buffer.append($0) }
                        try? await Task.sleep(for: .milliseconds(100))
                    }
                }
                return buffer
            }, stop: { _ in }),
            speech: .init(
                assetsAvailable: { true }, prepare: {},
                transcribe: { _, ready in
                    await ready()
                    try await Task.sleep(for: .milliseconds(600))
                    return "send the revised proposal today"
                },
                release: {}, startLive: { _ in true }, previewLive: { _, _ in await words.text }
            ),
            cancelConfirmationThreshold: .milliseconds(100),
            accessibilityTrusted: { true },
            pasteboard: NSPasteboard(name: .init(suite)),
            insertText: { _, _, _ in .inserted },
            isCurrentAppFrontmost: { false }
        )
        capture.setEnabled(true)
        capture.connect(repository: try NoteRepository(databaseURL: root.appending(path: "film.sqlite")))
        capture.setRecorderStyle(style)
        for _ in 0..<300 where capture.setup != .installed { try await Task.sleep(for: .milliseconds(10)) }
        func film(_ label: String, _ seconds: Double = 0.45) async {
            await self.film(label, seconds) { NSApp.windows.first { $0.title == "Voice" && $0.isVisible } }
        }
        let window = { NSApp.windows.first { $0.title == "Voice" && $0.isVisible } }

        capture.activate(intent: .dictate)
        await film("open", 0.85)
        await words.set("send the")
        await film("words", 0.75)
        await words.set("send the revised proposal today and book")
        await film("more-words", 0.75)
        await words.set("send the revised proposal today and book the call with the design team before Friday so nobody is surprised")
        await film("two-lines", 0.75)
        point(in: window(), at: CGPoint(x: 236, y: 39))
        await film("hover", 0.6)
        capture.requestCancel()
        await film("discard")
        capture.keepRecording()
        await film("resume")
        point(in: window(), at: CGPoint(x: 236, y: 500))
        await film("unhover", 0.6)
        capture.finish()
        await film("transcribing", 0.9)
        await film("inserted", 1.6)
        try save(scene)
        capture.cancel()
        try await Task.sleep(for: .milliseconds(300))
    }

    // MARK: - Cost

    private func measureCost() async throws {
        let controller = NotchSurfaceController()
        func cpu() -> Double { Double(clock()) / Double(CLOCKS_PER_SEC) }
        func measure(_ label: String, _ state: (Int, Double) -> NotchSurfaceDisplayState) async throws {
            controller.update(displayState: state(0, 0), actions: NotchSurfaceActions(onTapBody: {}, onPrimaryAction: {}, onDismiss: {}))
            try await Task.sleep(for: .seconds(1))
            let (start, used) = (ContinuousClock.now, cpu())
            for tick in 0..<80 {
                controller.update(displayState: state(tick / 10, 0.2 + 0.6 * abs(sin(Double(tick) * 0.7))), actions: controller.model.actions)
                try await Task.sleep(for: .milliseconds(100))
            }
            print(String(format: "%@: %.1f%% CPU", label, (cpu() - used) / (start.duration(to: .now) / .seconds(1)) * 100))
        }
        try await measure("meeting") { .meetingCompact(elapsedSeconds: $0, youLevel: $1, othersLevel: $1, isMutedOrSilentWarning: false) }
        try await measure("dictate") { .listening(modeLabel: "Dictating", elapsedSeconds: $0, level: $1, liveText: nil, isSecureInput: false) }
        try await measure("words") { .listening(modeLabel: "Dictating", elapsedSeconds: $0, level: $1, liveText: "send the revised proposal \($0)", isSecureInput: false) }
        controller.hide()
    }

    // MARK: - Camera

    /// Sends the real tracking events, so hover is the shipped hover and the user's pointer stays put.
    private func point(in window: NSWindow?, at point: CGPoint) {
        guard let window, let view = window.contentView else { return }
        let time = ProcessInfo.processInfo.systemUptime
        view.updateTrackingAreas()
        for area in view.trackingAreas {
            let isInside = view.bounds.contains(point)
            if let event = NSEvent.enterExitEvent(
                with: isInside ? .mouseEntered : .mouseExited, location: point, modifierFlags: [], timestamp: time,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, trackingNumber: unsafeBitCast(area, to: Int.self), userData: nil
            ) {
                if isInside { view.mouseEntered(with: event) } else { view.mouseExited(with: event) }
            }
        }
        if let event = NSEvent.mouseEvent(
            with: .mouseMoved, location: point, modifierFlags: [], timestamp: time,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0
        ) { view.mouseMoved(with: event) }
    }

    private func point(in window: NSWindow?, fromTopRight offset: CGPoint, of size: CGSize) {
        point(in: window, at: CGPoint(x: size.width - offset.x, y: offset.y))
    }

    private func film(_ label: String, _ seconds: Double, window: () -> NSWindow?) async {
        let start = ContinuousClock.now
        while start.duration(to: .now) < .seconds(seconds) {
            let elapsed = Int(start.duration(to: .now) / .milliseconds(1))
            frames.append((label, window().flatMap(shoot), elapsed))
            let next = start.advanced(by: .milliseconds(elapsed + 33))
            try? await Task.sleep(until: next, clock: .continuous)
        }
    }

    private func shoot(_ window: NSWindow) -> CGImage? {
        guard window.isVisible, let main = NSScreen.screens.first else { return nil }
        let isTop = window.frame.midY > screen.frame.midY && window.title != "Voice"
        let area = isTop
            ? CGRect(x: screen.frame.midX - 250, y: screen.frame.maxY - 150, width: 500, height: 150)
            : CGRect(x: window.frame.midX - 250, y: window.frame.minY - 10, width: 500, height: 100)
        let flipped = CGRect(x: area.minX, y: main.frame.maxY - area.maxY, width: area.width, height: area.height)
        // Including only this window, at the display's own resolution.
        return captureWindow(flipped, 1 << 3, UInt32(window.windowNumber), 1 << 3)?.takeRetainedValue()
    }

    private func save(_ scene: String) throws {
        let folder = output.appending(path: scene)
        try? FileManager.default.removeItem(at: folder)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let isTop = !scene.hasPrefix("bottom")
        let size = isTop ? CGSize(width: 500, height: 150) : CGSize(width: 500, height: 100)
        let housing = scene.hasPrefix("notch") ? NotchSurfaceGeometry.notchRect(for: NotchScreenDescriptor(screen: screen)) : .zero
        for (index, frame) in frames.enumerated() {
            guard let context = CGContext(
                data: nil, width: Int(size.width * 2), height: Int(size.height * 2) + 28, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
            ) else { continue }
            context.setFillColor(CGColor(red: 0.62, green: 0.67, blue: 0.72, alpha: 1))
            context.fill(CGRect(x: 0, y: 28, width: size.width * 2, height: size.height * 2))
            if let image = frame.image {
                context.draw(image, in: CGRect(x: 0, y: 28, width: size.width * 2, height: size.height * 2))
            }
            if housing != .zero {
                context.setFillColor(CGColor(red: 0.25, green: 0, blue: 0, alpha: 1))
                context.fill(CGRect(x: size.width - housing.width, y: 28 + (size.height - housing.height) * 2, width: housing.width * 2, height: housing.height * 2))
            }
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
            ("\(frame.name) \(frame.milliseconds)" as NSString).draw(
                at: CGPoint(x: 8, y: 1), withAttributes: [.font: NSFont.systemFont(ofSize: 20), .foregroundColor: NSColor.white]
            )
            NSGraphicsContext.restoreGraphicsState()
            guard let image = context.makeImage() else { continue }
            let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
            try data?.write(to: folder.appending(path: String(format: "%03d-%@.png", index, frame.name)))
        }
        print("\(scene): \(frames.count) frames")
        frames = []
    }
}

private actor FilmWords {
    private(set) var text = ""
    func set(_ value: String) { text = value }
}
#endif
