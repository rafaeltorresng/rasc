import Foundation
import Testing
@testable import Rasc

@Suite
struct MeetingCallDetectorTests {
    private static let zoom = "us.zoom.xos"
    private static let zen = "app.zen-browser.zen"

    private static func process(_ id: String, mic: Bool = true, audio: Bool = true) -> CallAudioProcess {
        CallAudioProcess(bundleID: id, usesMicrophone: mic, playsAudio: audio)
    }

    @Test
    func onlyCallAppsAndTheirHelpersMatch() {
        #expect(CallApp.matching(bundleID: "us.zoom.xos")?.name == "Zoom")
        #expect(CallApp.matching(bundleID: "com.google.Chrome.helper")?.name == "Chrome")
        #expect(CallApp.matching(bundleID: "com.microsoft.teams2")?.name == "Teams")
        #expect(CallApp.matching(bundleID: "com.google.ChromeRemoteDesktop") == nil)
        #expect(CallApp.matching(bundleID: "com.apple.CoreSpeech") == nil)
        #expect(CallApp.matching(bundleID: "com.rafaeltorres.rasc") == nil)
    }

    /// The ids are those of the apps themselves, read from the installed app or its published sources.
    @Test(arguments: [
        ("us.zoom.ZoomMeeting", "Zoom"), ("us.zoom.ZoomHybridConf", "Zoom"), ("us.zoom.ZoomPhone", "Zoom"),
        ("com.apple.mobilephone", "Phone"), ("com.hnc.DiscordPTB", "Discord"), ("com.hnc.DiscordCanary.helper", "Discord"),
        ("ru.keepcoder.Telegram", "Telegram"), ("com.tdesktop.Telegram", "Telegram"),
        ("org.whispersystems.signal-desktop.helper.Renderer", "Signal"), ("org.chromium.Chromium.helper", "Chromium"),
        ("com.openai.atlas", "Atlas"), ("com.kagi.kagimacOS", "Orion"),
    ])
    func everyProcessThatCanHoldACallIsRecognised(id: String, name: String) {
        #expect(CallApp.matching(bundleID: id)?.name == name)
    }

    @Test
    func recordersAndLookalikesAreNotCalls() {
        for id in ["us.zoom.ZoomClips", "us.zoom.ZoomClips.helper", "us.zoomer.app", "com.openai.codex", "com.loom.desktop"] {
            #expect(CallApp.matching(bundleID: id) == nil)
        }
    }

    @Test
    func aZoomCallSplitAcrossItsProcessesIsOneCall() {
        var tracker = CallTracker()
        for time in [0.0, 4] {
            tracker.observe([
                Self.process("us.zoom.ZoomMeeting", audio: false), Self.process(Self.zoom, mic: false),
            ], at: time)
        }
        #expect(tracker.takeOffer()?.name == "Zoom")
        #expect(tracker.takeOffer() == nil)
    }

    @Test
    func aCallIsOfferedOnceAfterItSettles() {
        var tracker = CallTracker()
        tracker.observe([Self.process(Self.zoom)], at: 0)
        #expect(tracker.takeOffer() == nil)
        tracker.observe([Self.process(Self.zoom)], at: 4)
        #expect(tracker.takeOffer()?.name == "Zoom")
        tracker.observe([Self.process(Self.zoom)], at: 8)
        #expect(tracker.takeOffer() == nil)
    }

    @Test
    func musicDictationAndShortProbesAreNotCalls() {
        var tracker = CallTracker()
        for time in stride(from: 0.0, through: 20, by: 2) {
            tracker.observe([
                Self.process(Self.zen, mic: false), Self.process(Self.zoom, audio: false),
                Self.process("com.apple.CoreSpeech"),
            ], at: time)
            #expect(tracker.takeOffer() == nil)
        }
        tracker = CallTracker()
        tracker.observe([Self.process(Self.zoom)], at: 0)
        tracker.observe([], at: 2)
        tracker.observe([Self.process(Self.zoom)], at: 4)
        #expect(tracker.takeOffer() == nil)
    }

    @Test
    func aMuteKeepsTheCallAndTheNextCallIsOfferedAgain() {
        var tracker = CallTracker()
        tracker.observe([Self.process(Self.zoom)], at: 0)
        tracker.observe([Self.process(Self.zoom)], at: 4)
        #expect(tracker.takeOffer() != nil)
        for time in stride(from: 6.0, through: 100, by: 2) { tracker.observe([Self.process(Self.zoom, mic: false)], at: time) }
        tracker.observe([Self.process(Self.zoom)], at: 102)
        tracker.observe([Self.process(Self.zoom)], at: 106)
        #expect(tracker.takeOffer() == nil)

        tracker.observe([], at: 108)
        tracker.observe([], at: 130)
        #expect(tracker.isIdle)
        tracker.observe([Self.process(Self.zoom)], at: 132)
        tracker.observe([Self.process(Self.zoom)], at: 136)
        #expect(tracker.takeOffer()?.name == "Zoom")
    }

    @Test
    func aLongMuteWithSomeoneTalkingIsNeverAnEnding() throws {
        var tracker = CallTracker()
        tracker.observe([Self.process(Self.zen)], at: 0)
        tracker.observe([Self.process(Self.zen)], at: 4)
        let app = try #require(tracker.current)
        for time in stride(from: 6.0, through: 900, by: 2) {
            tracker.observe([Self.process(Self.zen, mic: false)], at: time, following: app)
        }
        #expect(!tracker.hasEnded(app, silentFor: 2))
        #expect(!tracker.hasEnded(app, silentFor: 30))
        #expect(tracker.hasEnded(app, silentFor: 60))
    }

    @MainActor
    private final class Scene {
        nonisolated let running = LockedProcesses()
        var time: TimeInterval = 0
        let session: StubMeetingSessionController
        lazy var watcher = MeetingCallWatcher(
            session: session, processes: { [running] in running.value }, now: { [unowned self] in time }
        )
        init(_ session: StubMeetingSessionController) { self.session = session }

        func pass(_ seconds: TimeInterval, _ processes: [CallAudioProcess]) async {
            running.value = processes
            let end = time + seconds
            while time < end {
                time += 2
                await watcher.poll()
            }
        }
    }

    private final class LockedProcesses: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: [CallAudioProcess] = []
        var value: [CallAudioProcess] {
            get { lock.withLock { stored } }
            set { lock.withLock { stored = newValue } }
        }
    }

    @Test
    @MainActor
    func theOfferLeavesByItselfAndNotNowIsRemembered() async {
        let scene = Scene(StubMeetingSessionController())
        await scene.pass(6, [Self.process(Self.zoom)])
        #expect(scene.watcher.prompt == .started(CallApp(name: "Zoom")))
        // Still there for someone who needs a while to reach it.
        await scene.pass(30, [Self.process(Self.zoom)])
        #expect(scene.watcher.prompt != nil)
        await scene.pass(20, [Self.process(Self.zoom)])
        #expect(scene.watcher.prompt == nil)

        await scene.pass(30, [])
        await scene.pass(6, [Self.process(Self.zoom)])
        #expect(scene.watcher.prompt != nil)
        scene.watcher.dismiss()
        await scene.pass(60, [Self.process(Self.zoom)])
        #expect(scene.watcher.prompt == nil)
    }

    @Test
    @MainActor
    func aNewCallIsOfferedWhileADeclinedAppIsStillActive() async {
        let scene = Scene(StubMeetingSessionController())
        await scene.pass(6, [Self.process(Self.zen)])
        #expect(scene.watcher.prompt == .started(CallApp(name: "Zen")))
        scene.watcher.dismiss()
        await scene.pass(8, [Self.process(Self.zen), Self.process(Self.zoom)])
        #expect(scene.watcher.prompt == .started(CallApp(name: "Zoom")))
    }

    @Test
    @MainActor
    func anUnansweredMeetingIsSavedAfterTenQuietMinutesWithoutTheCallsMicrophone() async throws {
        let (defaults, cleanup) = Self.consentedDefaults()
        defer { cleanup() }
        let session = StubMeetingSessionController(defaults: defaults)
        let scene = Scene(session)
        await scene.pass(6, [Self.process(Self.zoom)])
        scene.watcher.accept()
        #expect(scene.watcher.acceptedAppName == "Zoom")
        session.requestStart()
        await scene.pass(6, [Self.process(Self.zoom)])

        await scene.pass(400, [])
        #expect(scene.watcher.prompt == .ended(CallApp(name: "Zoom")))
        // A word starts the ten minutes over, and so does the app taking the microphone back.
        session.appendLine(MeetingUITranscriptLine(speaker: .you, startMilliseconds: 0, endMilliseconds: 1, text: "Still here"))
        await scene.pass(400, [])
        #expect(session.state == .recording)
        await scene.pass(10, [Self.process(Self.zoom)])
        await scene.pass(590, [])
        #expect(session.state == .recording)
        await scene.pass(30, [])
        #expect(session.state == .saved)
        #expect(scene.watcher.prompt == nil)
    }

    @Test
    @MainActor
    func aPausedOrKeptGoingOrHandStartedMeetingIsNeverStoppedByItself() async {
        let (defaults, cleanup) = Self.consentedDefaults()
        defer { cleanup() }
        let byHand = StubMeetingSessionController(defaults: defaults)
        byHand.requestStart()
        await Scene(byHand).pass(1_200, [])
        #expect(byHand.state == .recording)

        let paused = StubMeetingSessionController(defaults: defaults)
        let pausedScene = Scene(paused)
        paused.requestStart()
        await pausedScene.pass(6, [Self.process(Self.zoom)])
        paused.pause()
        await pausedScene.pass(1_200, [])
        #expect(paused.state == .recording)

        let kept = StubMeetingSessionController(defaults: defaults)
        let keptScene = Scene(kept)
        kept.requestStart()
        await keptScene.pass(6, [Self.process(Self.zoom)])
        await keptScene.pass(100, [])
        keptScene.watcher.dismiss()
        await keptScene.pass(1_200, [])
        #expect(kept.state == .recording)
    }

    private static func consentedDefaults() -> (UserDefaults, () -> Void) {
        let suite = "RascTests.MeetingWatcher.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        MeetingConsentStore.markAccepted(in: defaults)
        return (defaults, { defaults.removePersistentDomain(forName: suite) })
    }

    @Test
    @MainActor
    func nothingIsOfferedWhenItCouldNotStart() async {
        let scene = Scene(StubMeetingSessionController())
        scene.watcher.canOffer = { false }
        await scene.pass(20, [Self.process(Self.zoom)])
        #expect(scene.watcher.prompt == nil)
    }

    @Test
    @MainActor
    func theEndOfTheCallAsksOnceAndWaitsForAnAnswer() async {
        let zoom = CallApp(name: "Zoom")
        let scene = Scene(StubMeetingSessionController(state: .recording))
        await scene.pass(20, [Self.process(Self.zoom)])
        #expect(scene.watcher.prompt == nil)
        await scene.pass(6, [])
        #expect(scene.watcher.prompt == nil)
        await scene.pass(120, [])
        #expect(scene.watcher.prompt == .ended(zoom))

        // Back in the call: the question withdraws.
        await scene.pass(6, [Self.process(Self.zoom)])
        #expect(scene.watcher.prompt == nil)
        await scene.pass(30, [])
        #expect(scene.watcher.prompt == .ended(zoom))
        scene.watcher.dismiss()
        await scene.pass(60, [])
        #expect(scene.watcher.prompt == nil)

        scene.session.stop()
        await scene.pass(4, [])
        #expect(scene.watcher.prompt == nil)
    }

    @Test
    @MainActor
    func aMeetingWithoutACallIsNeverInterrupted() async {
        let scene = Scene(StubMeetingSessionController(state: .recording))
        await scene.pass(600, [])
        #expect(scene.watcher.prompt == nil)
    }

    @Test
    func offersAreOnUntilTurnedOff() {
        let suite = "RascTests.CallOffer.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        #expect(MeetingCallOfferStore.isEnabled(in: defaults))
        MeetingCallOfferStore.set(false, in: defaults)
        #expect(!MeetingCallOfferStore.isEnabled(in: defaults))
    }
}
