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
        ("com.operasoftware.OperaGX.helper", "Opera"), ("com.operasoftware.OperaAir", "Opera"),
        ("org.mozilla.firefoxdeveloperedition", "Firefox"), ("org.mozilla.nightly", "Firefox"),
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

    /// People around a table, an hour after a call was discarded: silence must not end their meeting.
    @Test
    @MainActor
    func aDiscardedCallIsForgottenByTheNextMeeting() async {
        let suite = "RascTests.MeetingWatcher.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        MeetingConsentStore.markAccepted(in: defaults)
        let session = StubMeetingSessionController(defaults: defaults)
        let scene = Scene(session)
        await scene.pass(6, [Self.process(Self.zoom)])
        scene.watcher.accept()
        session.requestStart()
        await scene.pass(20, [Self.process(Self.zoom)])
        session.discard()
        await scene.pass(60, [])
        #expect(scene.watcher.acceptedAppName == nil)

        session.requestStart()
        await scene.pass(800, [])
        #expect(scene.watcher.prompt == nil)
        #expect(session.state == .recording)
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

    /// The question while nothing is recorded, and what the meeting asks after it.
    @MainActor
    private func recordedScene(_ app: String) async -> (Scene, StubMeetingSessionController, () -> Void) {
        let (defaults, cleanup) = Self.consentedDefaults()
        let session = StubMeetingSessionController(defaults: defaults)
        let scene = Scene(session)
        await scene.pass(6, [Self.process(app)])
        scene.watcher.accept()
        session.requestStart()
        await scene.pass(600, [Self.process(app)])
        return (scene, session, cleanup)
    }

    @Test
    @MainActor
    func musicAfterHangingUpNeitherHidesTheEndNorKeepsTheMeetingGoing() async {
        let (scene, session, cleanup) = await recordedScene(Self.zen)
        defer { cleanup() }
        let music = [Self.process("com.spotify.client", mic: false)]
        session.setLevels(MeetingAudioLevels(you: 0, others: 0.4))
        await scene.pass(4, [])
        await scene.pass(10, music)
        #expect(scene.watcher.prompt == .ended(CallApp(name: "Zen")))
        // Its lyrics are written under Others until the meeting is saved by itself.
        for step in 0..<70 {
            session.appendLine(MeetingUITranscriptLine(speaker: .others, startMilliseconds: step, endMilliseconds: step + 1, text: "La"))
            await scene.pass(10, music)
        }
        #expect(session.state == .saved)
    }

    @Test(arguments: [true, false])
    @MainActor
    func theNextCallIsOfferedSoonAfterOneThatWasDeclinedOrStoppedByHand(declined: Bool) async {
        let next: Scene
        if declined {
            next = Scene(StubMeetingSessionController())
            await next.pass(6, [Self.process(Self.zen)])
            next.watcher.dismiss()
            await next.pass(600, [Self.process(Self.zen)])
            await next.pass(12, [])
        } else {
            let (scene, session, cleanup) = await recordedScene(Self.zen)
            defer { cleanup() }
            next = scene
            await next.pass(4, [])
            session.stop()
            await next.pass(10, [])
        }
        #expect(next.watcher.prompt == nil)
        await next.pass(8, [Self.process(Self.zen)])
        #expect(next.watcher.prompt == .started(CallApp(name: "Zen")))
    }

    @Test
    @MainActor
    func stoppingInsteadOfAnsweringAboutTheNextCallStillOffersIt() async {
        let (scene, session, cleanup) = await recordedScene(Self.zen)
        defer { cleanup() }
        let zen = CallApp(name: "Zen"), inCall = [Self.process(Self.zen)]
        await scene.pass(14, [])
        await scene.pass(6, inCall)
        #expect(scene.watcher.prompt == .next(zen))
        session.enter(.finishing)
        await scene.pass(4, inCall)
        #expect(scene.watcher.prompt == nil)
        session.enter(.saved)
        await scene.pass(4, inCall)
        #expect(scene.watcher.prompt == .started(zen))
    }

    @Test
    @MainActor
    func aCallThatBeginsWhileTheLastOneIsWrittenIsOfferedAfterwards() async {
        let (scene, session, cleanup) = await recordedScene(Self.zen)
        defer { cleanup() }
        await scene.pass(10, [])
        session.enter(.finishing)
        await scene.pass(10, [Self.process(Self.zen)])
        #expect(scene.watcher.prompt == nil)
        session.enter(.saved)
        await scene.pass(4, [Self.process(Self.zen)])
        #expect(scene.watcher.prompt == .started(CallApp(name: "Zen")))
    }

    @Test
    @MainActor
    func theRestOfACallIsOfferedAfterSleep() async {
        let (scene, session, cleanup) = await recordedScene(Self.zen)
        defer { cleanup() }
        session.enter(.saved, endReason: .sleep)
        await scene.pass(8, [Self.process(Self.zen)])
        #expect(scene.watcher.prompt == .started(CallApp(name: "Zen")))
        // Stopping by hand is an answer, so the same call is left alone.
        scene.watcher.accept()
        session.enter(.recording)
        await scene.pass(20, [Self.process(Self.zen)])
        session.enter(.saved, endReason: .stopped)
        await scene.pass(400, [Self.process(Self.zen)])
        #expect(scene.watcher.prompt == nil)
    }

    /// Firefox and Zen already play and listen on Meet's page before joining.
    @Test(arguments: [true, false])
    @MainActor
    func anOfferNobodyAnsweredComesBackOnce(answered: Bool) async {
        let scene = Scene(StubMeetingSessionController())
        var offers = 0
        scene.watcher.onPrompt = { if $0 != nil { offers += 1 } }
        await scene.pass(6, [Self.process(Self.zen)])
        if answered { scene.watcher.dismiss() }
        await scene.pass(100, [Self.process(Self.zen)])
        #expect(offers == 1)
        await scene.pass(1_200, [Self.process(Self.zen)])
        #expect(offers == (answered ? 1 : 2))
        #expect(scene.watcher.prompt == nil)
    }

    @Test
    @MainActor
    func keepGoingInAQuietMinuteDoesNotHideTheRealEnd() async {
        let (scene, _, cleanup) = await recordedScene(Self.zoom)
        defer { cleanup() }
        await scene.pass(70, [Self.process(Self.zoom, mic: false)])
        #expect(scene.watcher.prompt == .ended(CallApp(name: "Zoom")))
        scene.watcher.dismiss()
        await scene.pass(60, [Self.process(Self.zoom)])
        #expect(scene.watcher.prompt == nil)
        await scene.pass(24, [])
        #expect(scene.watcher.prompt == .ended(CallApp(name: "Zoom")))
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

        // A call again: this question withdraws for the one about a new call.
        await scene.pass(2, [Self.process(Self.zoom)])
        #expect(scene.watcher.prompt == nil)
        await scene.pass(4, [Self.process(Self.zoom)])
        #expect(scene.watcher.prompt == .next(zoom))
        scene.watcher.dismiss()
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

    /// Every question asked while one call was transcribed, in order.
    @MainActor
    private func questions(_ steps: [(TimeInterval, [CallAudioProcess])]) async -> [MeetingCallWatcher.Prompt] {
        let scene = Scene(StubMeetingSessionController(state: .recording))
        var asked: [MeetingCallWatcher.Prompt] = []
        scene.watcher.onPrompt = { if let prompt = $0 { asked.append(prompt) } }
        for (seconds, processes) in steps { await scene.pass(seconds, processes) }
        return asked
    }

    @MainActor
    private func asksAboutANextCall(_ steps: [(TimeInterval, [CallAudioProcess])]) async -> Bool {
        await questions(steps).contains { if case .next = $0 { true } else { false } }
    }

    @Test(arguments: [10.0, 30, 45, 70, 120, 900])
    @MainActor
    func theNextCallInTheSameAppIsAskedAboutOnce(gap: TimeInterval) async {
        let session = StubMeetingSessionController(state: .recording)
        // Someone is always heard, so the ten quiet minutes never end the meeting by themselves.
        let inCall = [Self.process(Self.zen)]
        let scene = Scene(session)
        var asked = 0
        scene.watcher.onPrompt = { if case .next = $0 { asked += 1 } }
        await scene.pass(600, inCall)
        for step in stride(from: 0, to: gap, by: 10) {
            session.appendLine(MeetingUITranscriptLine(speaker: .you, startMilliseconds: Int(step), endMilliseconds: Int(step) + 1, text: "."))
            await scene.pass(10, [])
        }
        await scene.pass(2, inCall)
        #expect(asked == 0)
        await scene.pass(6, inCall)
        #expect(scene.watcher.prompt == .next(CallApp(name: "Zen")))
        // No answer keeps the transcript, and nobody is asked about this call again.
        await scene.pass(300, inCall)
        #expect(scene.watcher.prompt == nil)
        #expect(asked == 1)
        #expect(session.state == .recording)
    }

    @Test
    @MainActor
    func theNextCallInAnotherAppIsAskedAboutAndThenFollowed() async {
        let zen = CallApp(name: "Zen")
        let scene = Scene(StubMeetingSessionController(state: .recording))
        await scene.pass(60, [Self.process(Self.zoom)])
        await scene.pass(4, [])
        await scene.pass(12, [Self.process(Self.zen)])
        #expect(scene.watcher.prompt == .next(zen))
        scene.watcher.dismiss()
        await scene.pass(60, [Self.process(Self.zen)])
        #expect(scene.watcher.prompt == nil)
        // The end that matters now is the second call's.
        await scene.pass(40, [])
        #expect(scene.watcher.prompt == .ended(zen))
    }

    @Test
    @MainActor
    func aNewTranscriptIsForTheNextCall() async {
        let scene = Scene(StubMeetingSessionController(state: .recording))
        await scene.pass(60, [Self.process(Self.zoom)])
        await scene.pass(20, [])
        await scene.pass(6, [Self.process(Self.zoom)])
        scene.watcher.accept()
        #expect(scene.watcher.acceptedAppName == "Zoom")
        #expect(scene.watcher.prompt == nil)
        scene.session.stop()
        await scene.pass(10, [Self.process(Self.zoom)])
        #expect(scene.watcher.prompt == nil)
    }

    @Test
    @MainActor
    func mutingIsNeverANewCall() async {
        let inCall = Self.process(Self.zen), muted = Self.process(Self.zen, mic: false)
        for seconds in [10.0, 30, 120, 900] {
            #expect(await asksAboutANextCall([(60, [inCall]), (seconds, [muted]), (60, [inCall])]) == false)
        }
        // Muted, and then nobody speaks for a while, so the app stops playing too.
        for quiet in [10.0, 18] {
            #expect(await asksAboutANextCall([(60, [inCall]), (10, [muted]), (quiet, []), (60, [inCall])]) == false)
        }
        let long = await questions([(60, [inCall]), (10, [muted]), (60, []), (60, [inCall])])
        #expect(long == [.ended(CallApp(name: "Zen"))])
        // Muted while alone in the call: nothing was playing in the first place.
        #expect(await asksAboutANextCall([(60, [inCall]), (20, [Self.process(Self.zen, audio: false)]), (14, []), (60, [inCall])]) == false)
    }

    @Test
    @MainActor
    func aHeadsetSwitchOrASecondAppDuringTheCallIsNotANewCall() async {
        let zoom = Self.process(Self.zoom), zen = Self.process(Self.zen)
        #expect(await asksAboutANextCall([(60, [zoom]), (4, []), (60, [zoom])]) == false)
        #expect(await asksAboutANextCall([(60, [zoom]), (30, [zoom, zen]), (30, [zoom])]) == false)
        // It began while the first call was still going on.
        #expect(await asksAboutANextCall([(60, [zoom]), (30, [zoom, zen]), (16, [zen])]) == false)
    }

    @Test
    @MainActor
    func theNextCallIsNotAskedAboutWhenOffersAreOff() async {
        let scene = Scene(StubMeetingSessionController(state: .recording))
        scene.watcher.canOffer = { false }
        await scene.pass(60, [Self.process(Self.zoom)])
        await scene.pass(20, [])
        await scene.pass(20, [Self.process(Self.zoom)])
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
