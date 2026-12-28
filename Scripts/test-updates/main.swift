// The app around the update code taken from AppDelegate.swift by run.py: real Sparkle, a local feed, no windows.
import AppKit
import Observation
import Sparkle

@MainActor
final class AppDelegate: NSObject {
    final class Gate {
        func postpone(isMeetingActive: Bool, relaunch: @escaping () -> Void) -> Bool { false }
    }
    let meetingRelaunchGate = Gate()
    let meetingHoldsRelaunch = false
}

/// Does what Sparkle's own windows do, without showing them: an update found in the background waits
/// unless the app wants it in front, and asking again while one waits brings that one forward.
@MainActor
final class QuietDriver: NSObject, SPUUserDriver {
    let app: AppDelegate
    var offered: [String] = []
    private var waiting: (item: SUAppcastItem, reply: (SPUUserUpdateChoice) -> Void)?
    init(app: AppDelegate) { self.app = app }

    func showUpdateFound(with item: SUAppcastItem, state: SPUUserUpdateState, reply: @escaping (SPUUserUpdateChoice) -> Void) {
        if !state.userInitiated, !app.standardUserDriverShouldHandleShowingScheduledUpdate(item, andInImmediateFocus: false) {
            waiting = (item, reply)
            app.standardUserDriverWillHandleShowingUpdate(false, forUpdate: item, state: state)
        } else {
            offered.append(item.displayVersionString)
            reply(.dismiss)
        }
    }
    func showUpdateInFocus() {
        guard let (item, reply) = waiting else { return }
        waiting = nil
        offered.append(item.displayVersionString)
        reply(.dismiss)
    }
    func showUpdateNotFoundWithError(_ error: any Error, acknowledgement: @escaping () -> Void) { offered.append("none"); acknowledgement() }
    func showUpdaterError(_ error: any Error, acknowledgement: @escaping () -> Void) { offered.append("error: \(error)"); acknowledgement() }
    func show(_ request: SPUUpdatePermissionRequest, reply: @escaping (SUUpdatePermissionResponse) -> Void) {}
    func showUserInitiatedUpdateCheck(cancellation: @escaping () -> Void) {}
    func showUpdateReleaseNotes(with downloadData: SPUDownloadData) {}
    func showUpdateReleaseNotesFailedToDownloadWithError(_ error: any Error) {}
    func showDownloadInitiated(cancellation: @escaping () -> Void) {}
    func showDownloadDidReceiveExpectedContentLength(_ expectedContentLength: UInt64) {}
    func showDownloadDidReceiveData(ofLength length: UInt64) {}
    func showDownloadDidStartExtractingUpdate() {}
    func showExtractionReceivedProgress(_ progress: Double) {}
    func showReady(toInstallAndRelaunch reply: @escaping (SPUUserUpdateChoice) -> Void) {}
    func showInstallingUpdate(withApplicationTerminated applicationTerminated: Bool, retryTerminatingApplication: @escaping () -> Void) {}
    func showUpdateInstalledAndRelaunched(_ relaunched: Bool, acknowledgement: @escaping () -> Void) {}
    func dismissUpdateInstallation() {}
}

@MainActor
func publish(_ versions: [Int]) throws {
    let items = versions.map { """
        <item><title>0.4.\($0 - 46)</title><sparkle:version>\($0)</sparkle:version>
        <sparkle:shortVersionString>0.4.\($0 - 46)</sparkle:shortVersionString>
        <enclosure url="http://localhost/none.dmg" length="1" type="application/octet-stream" sparkle:edSignature="none"/></item>
        """ }.joined()
    try """
    <?xml version="1.0"?><rss xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle" version="2.0"><channel>\(items)</channel></rss>
    """.write(toFile: ProcessInfo.processInfo.environment["FEED"]!, atomically: true, encoding: .utf8)
}

@MainActor
func wait(_ what: String, _ done: () -> Bool) async {
    let deadline = ContinuousClock.now + .seconds(20)
    while !done() {
        if .now > deadline { print("FAIL: gave up waiting: \(what)"); exit(1) }
        try? await Task.sleep(for: .milliseconds(20))
    }
}

@MainActor
func expect(_ what: String, _ found: String?, _ wanted: String?) {
    print(found == wanted ? "ok   \(what)" : "FAIL \(what): \(found ?? "nothing"), expected \(wanted ?? "nothing")")
    if found != wanted { failed = true }
}

var failed = false

Task { @MainActor in
    let app = AppDelegate(), state = AppUpdaterState.shared, driver = QuietDriver(app: app)
    let updater = SPUUpdater(hostBundle: .main, applicationBundle: .main, userDriver: driver, delegate: app)
    do {
        try publish([49, 48])
        try updater.start()
        updater.checkForUpdatesInBackground()
        await wait("the first update") { state.availableUpdate != nil && updater.canCheckForUpdates }
        expect("a background check names the update", state.availableUpdate?.displayVersion, "0.4.3")
        expect("and shows nothing", driver.offered.last, nil)

        try publish([50, 49, 48])
        updater.checkForUpdates()
        await wait("an offer") { !driver.offered.isEmpty && updater.canCheckForUpdates }
        expect("a click offers the newest version, not the one found before", driver.offered.last, "0.4.4")
        expect("and the menu names it", state.availableUpdate?.displayVersion, "0.4.4")

        await wait("the session to end") { !updater.sessionInProgress }
        try publish([51, 50])
        updater.checkForUpdatesInBackground()
        await wait("the next background check") { state.availableUpdate?.displayVersion == "0.4.5" }
        expect("the next background check names a newer one", state.availableUpdate?.displayVersion, "0.4.5")
        expect("and shows nothing", "\(driver.offered.count)", "1")

        await wait("the background check to end") { !updater.sessionInProgress }
        try publish([48])
        updater.checkForUpdatesInBackground()
        await wait("the withdrawn update to go") { state.availableUpdate == nil }
        expect("a version taken back is no longer named", state.availableUpdate?.displayVersion, nil)
    } catch {
        print("FAIL: \(error)"); failed = true
    }
    exit(failed ? 1 : 0)
}
NSApplication.shared.setActivationPolicy(.prohibited)
NSApplication.shared.run()
