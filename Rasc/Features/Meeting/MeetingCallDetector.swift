import CoreAudio
import Foundation

/// An app people hold calls in. Browsers are here because most calls happen in one.
struct CallApp: Equatable, Hashable, Sendable {
    let name: String

    /// Matches an app and its helper processes. Anything not listed is never offered.
    static func matching(bundleID: String) -> CallApp? {
        let id = bundleID.lowercased()
        // Zoom's recorder of video messages also listens, to nobody.
        guard !id.hasPrefix("us.zoom.zoomclips") else { return nil }
        return known.first { id == $0.id || id.hasPrefix($0.id + ".") }.map { CallApp(name: $0.name) }
    }

    private static let known: [(id: String, name: String)] = [
        // All of Zoom: a call may run in its own process, such as `us.zoom.ZoomMeeting` in 7.2.5.
        ("us.zoom", "Zoom"),
        ("com.microsoft.teams2", "Teams"),
        ("com.microsoft.teams", "Teams"),
        ("com.apple.facetime", "FaceTime"),
        ("com.apple.avconferenced", "FaceTime"),
        ("com.apple.mobilephone", "Phone"),
        ("com.tinyspeck.slackmacgap", "Slack"),
        ("com.hnc.discord", "Discord"),
        ("com.hnc.discordptb", "Discord"),
        ("com.hnc.discordcanary", "Discord"),
        ("com.cisco.webexmeetingsapp", "Webex"),
        ("cisco-systems.spark", "Webex"),
        ("net.whatsapp.whatsapp", "WhatsApp"),
        ("ru.keepcoder.telegram", "Telegram"),
        ("com.tdesktop.telegram", "Telegram"),
        ("org.whispersystems.signal-desktop", "Signal"),
        ("com.google.chrome", "Chrome"),
        ("org.chromium.chromium", "Chromium"),
        ("com.apple.safari", "Safari"),
        ("com.apple.webkit.gpu", "Safari"),
        ("company.thebrowser.browser", "Arc"),
        ("company.thebrowser.dia", "Dia"),
        ("com.brave.browser", "Brave"),
        ("com.microsoft.edgemac", "Edge"),
        ("org.mozilla.firefox", "Firefox"),
        ("org.mozilla.firefoxdeveloperedition", "Firefox"),
        ("org.mozilla.nightly", "Firefox"),
        ("app.zen-browser.zen", "Zen"),
        ("com.vivaldi.vivaldi", "Vivaldi"),
        ("com.operasoftware.opera", "Opera"),
        ("com.operasoftware.operagx", "Opera"),
        ("com.operasoftware.operaair", "Opera"),
        ("ai.perplexity.comet", "Comet"),
        ("com.openai.atlas", "Atlas"),
        ("com.kagi.kagimacos", "Orion"),
    ]
}

/// Which app holds the microphone and which plays sound. macOS shares this without a permission,
/// and it carries no audio and nothing about what is on screen.
struct CallAudioProcess: Equatable, Sendable {
    let bundleID: String
    let usesMicrophone: Bool
    let playsAudio: Bool
}

/// Tells a call from everything else that opens a microphone: a call listens and talks at once,
/// for more than a moment. An app's own mute button cannot be seen, and a voice assistant in a
/// browser looks like a call. Pure, so every timing rule is testable.
struct CallTracker {
    /// Long enough to skip a permission probe or a device check in a call lobby.
    static let settleTime: TimeInterval = 3
    static let endedAfter: TimeInterval = 20
    /// Some browsers let go of the microphone on mute, so a muted call may look finished.
    static let mutedEndsAfter: TimeInterval = 60
    static let mutedForgottenAfter: TimeInterval = 300
    /// Switching a headset takes less than this.
    static let hungUpAfter: TimeInterval = 8
    /// Hanging up lets go of the microphone and of the sound within two looks. Muting only lets go of the first.
    static let hangsUpWithin: TimeInterval = 4
    /// Some browsers play and listen in the lobby already, so an offer nobody answered there comes back once in the call.
    static let offeredAgainAfter: TimeInterval = 120

    private struct Call {
        var twoWaySince: TimeInterval?
        var lastTwoWay: TimeInterval?
        var lastMicrophone: TimeInterval
        var lastActivity: TimeInterval
        var wasOffered = false
        var offerAgainAt: TimeInterval?
        var wasOfferedAgain = false
    }

    private var calls: [CallApp: Call] = [:]
    private var now: TimeInterval = 0
    /// The app being followed has hung up. Its next call is another one, not the end of a mute.
    private var hungUp: CallApp?

    var isIdle: Bool { calls.isEmpty }

    /// `followed` is the call being transcribed. It is kept through any mute, so it is never mistaken for a finished one.
    mutating func observe(_ processes: [CallAudioProcess], at time: TimeInterval, following followed: CallApp? = nil) {
        now = time
        var active: [CallApp: (microphone: Bool, audio: Bool)] = [:]
        for process in processes {
            guard let app = CallApp.matching(bundleID: process.bundleID) else { continue }
            let known = active[app] ?? (false, false)
            active[app] = (known.microphone || process.usesMicrophone, known.audio || process.playsAudio)
        }
        for (app, use) in active where use.microphone || calls[app] != nil {
            var call = calls[app] ?? Call(lastMicrophone: time, lastActivity: time)
            if use.microphone { call.lastMicrophone = time }
            if use.microphone || use.audio { call.lastActivity = time }
            call.twoWaySince = use.microphone && use.audio ? (call.twoWaySince ?? time) : nil
            if call.twoWaySince != nil { call.lastTwoWay = time }
            calls[app] = call
        }
        for app in calls.keys where active[app] == nil { calls[app]?.twoWaySince = nil }
        if hungUp != followed { hungUp = nil }
        for (app, call) in calls {
            guard let lastTwoWay = call.lastTwoWay, time - call.lastActivity >= Self.hungUpAfter,
                  call.lastActivity - lastTwoWay <= Self.hangsUpWithin else { continue }
            if app == followed { hungUp = app }
            calls[app] = nil
        }
        for (app, call) in calls {
            if app == followed {
                calls[app]?.offerAgainAt = nil
            } else if let again = call.offerAgainAt, time >= again {
                calls[app]?.offerAgainAt = nil
                calls[app]?.wasOffered = false
            }
        }
        calls = calls.filter {
            time - $0.value.lastActivity < Self.endedAfter
                && ($0.key == followed || time - $0.value.lastMicrophone < Self.mutedForgottenAfter)
        }
    }

    /// Whether the app held the microphone at the last look.
    func usesMicrophone(_ app: CallApp) -> Bool { calls[app]?.lastMicrophone == now }

    /// Calls going on right now, the newest first.
    private var settled: [CallApp] {
        calls.compactMap { app, call in call.twoWaySince.map { (app, $0) } }
            .filter { now - $0.1 >= Self.settleTime }
            .sorted { $0.1 > $1.1 }
            .map(\.0)
    }

    var current: CallApp? { settled.first }

    var hasOffer: Bool { settled.contains { calls[$0]?.wasOffered == false } }

    /// Each call is offered once, whatever the answer was.
    mutating func takeOffer() -> CallApp? {
        guard let app = settled.first(where: { calls[$0]?.wasOffered == false }) else { return nil }
        calls[app]?.wasOffered = true
        return app
    }

    /// The offer left without an answer. Unlike "Not now", that may only mean nobody saw it.
    mutating func offerWasMissed(_ app: CallApp) {
        guard calls[app]?.wasOfferedAgain == false else { return }
        calls[app]?.wasOfferedAgain = true
        calls[app]?.offerAgainAt = now + Self.offeredAgainAfter
    }

    /// The question about the next call was overtaken by the end of the meeting, so the call is still to be offered.
    mutating func offerWasCutShort(_ app: CallApp) { calls[app]?.wasOffered = false }

    /// The app let go of the microphone and of the sound together: that is a hang-up, whatever else this Mac plays now.
    func hasHungUp(_ app: CallApp) -> Bool { hungUp == app && calls[app] == nil }

    /// A call that began after `app` hung up, in the same app or in another one. Each is given once.
    mutating func takeCall(after app: CallApp) -> CallApp? {
        let isQuiet = calls[app].map { now - $0.lastActivity >= Self.hungUpAfter } ?? true
        let next = settled.first { calls[$0]?.wasOffered == false && ($0 == app ? hungUp == app : isQuiet) }
        if let next {
            calls[next]?.wasOffered = true
        } else if calls[app]?.lastActivity == now {
            // The call goes on, so whatever else has started is not the next one.
            while takeOffer() != nil {}
        }
        return next
    }

    /// Whether the call is over. `silentFor` is how long nobody else has been heard.
    func hasEnded(_ app: CallApp, silentFor: TimeInterval) -> Bool {
        if hasHungUp(app) { return true }
        guard silentFor >= Self.endedAfter else { return false }
        guard let call = calls[app] else { return true }
        let muted = now - call.lastMicrophone
        return muted >= Self.mutedEndsAfter && silentFor >= Self.mutedEndsAfter
    }
}

enum CallAudioProcesses {
    private static func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
    }

    static func objects(_ selector: AudioObjectPropertySelector) -> [AudioObjectID] {
        var address = address(selector)
        var size: UInt32 = 0
        let system = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &ids) == noErr else { return [] }
        return Array(ids.prefix(Int(size) / MemoryLayout<AudioObjectID>.size))
    }

    static func flag(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> Bool {
        var address = address(selector)
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr && value != 0
    }

    static func hasInput(_ device: AudioObjectID) -> Bool {
        var address = address(kAudioDevicePropertyStreams)
        address.mScope = kAudioObjectPropertyScopeInput
        var size: UInt32 = 0
        return AudioObjectGetPropertyDataSize(device, &address, 0, nil, &size) == noErr && size > 0
    }

    static func snapshot() -> [CallAudioProcess] {
        objects(kAudioHardwarePropertyProcessObjectList).compactMap { process in
            let microphone = flag(process, kAudioProcessPropertyIsRunningInput)
            let audio = flag(process, kAudioProcessPropertyIsRunningOutput)
            guard microphone || audio else { return nil }
            var address = address(kAudioProcessPropertyBundleID)
            var value: Unmanaged<CFString>?
            var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
            guard AudioObjectGetPropertyData(process, &address, 0, nil, &size, &value) == noErr, let value else { return nil }
            return CallAudioProcess(
                bundleID: value.takeRetainedValue() as String, usesMicrophone: microphone, playsAudio: audio
            )
        }
    }
}

/// Calls back when any microphone starts or stops being used, by any app. Costs nothing in between.
@MainActor
final class MicrophoneUseObserver {
    private let onChange: @MainActor () -> Void
    private var devices: Set<AudioObjectID> = []
    private var listener: AudioObjectPropertyListenerBlock?

    init(onChange: @escaping @MainActor () -> Void) {
        self.onChange = onChange
    }

    var isInUse: Bool {
        devices.contains { CallAudioProcesses.flag($0, kAudioDevicePropertyDeviceIsRunningSomewhere) }
    }

    func start() {
        guard listener == nil else { return }
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            MainActor.assumeIsolated {
                self?.attachDevices()
                self?.onChange()
            }
        }
        listener = block
        var address = Self.devicesAddress
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main, block)
        attachDevices()
    }

    func stop() {
        guard let listener else { return }
        var address = Self.devicesAddress
        AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main, listener)
        for device in devices {
            var address = Self.runningAddress
            AudioObjectRemovePropertyListenerBlock(device, &address, .main, listener)
        }
        devices = []
        self.listener = nil
    }

    private func attachDevices() {
        guard let listener else { return }
        let present = Set(CallAudioProcesses.objects(kAudioHardwarePropertyDevices).filter(CallAudioProcesses.hasInput))
        for device in present.subtracting(devices) {
            var address = Self.runningAddress
            AudioObjectAddPropertyListenerBlock(device, &address, .main, listener)
        }
        devices = present
    }

    private static let devicesAddress = AudioObjectPropertyAddress(
        mSelector: kAudioHardwarePropertyDevices,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain
    )
    private static let runningAddress = AudioObjectPropertyAddress(
        mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain
    )
}
