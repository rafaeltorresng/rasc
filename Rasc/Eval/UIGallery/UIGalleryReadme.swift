#if DEBUG
import AppKit
import RascCore
import SwiftUI

/// The app surfaces shown in the repository README, drawn by the app itself.
/// `Scripts/assets/readme-images.swift` sets them on their backgrounds.
/// Every name and sentence is invented.
extension UIGallery {
    static func renderReadme(to directory: URL) async throws -> Int {
        let suite = "UIGalleryReadme.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suite) else { throw CocoaError(.featureUnsupported) }
        let root = FileManager.default.temporaryDirectory.appending(path: suite)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
        func image(_ name: String) -> URL { directory.appending(path: "\(name).png") }

        // Dictate: the capsule with the words as they are heard.
        let words = "Yes, Thursday works. Tell Anaïs I’ll bring the prints"
        let state = NotchSurfaceDisplayState.listening(modeLabel: "Dictating", elapsedSeconds: 4, level: 0.6, liveText: words, isSecureInput: false)
        let plain = NotchScreenDescriptor(frame: screen.frame, visibleFrame: screen.visibleFrame)
        let actions = NotchSurfaceActions(onPrimaryAction: {}, onSecondaryAction: {}, onDismiss: {})
        let layout = NotchSurfaceGeometry.layout(
            for: state.layoutKind, screen: plain, labelWidth: NotchSurfaceController.labelWidth(for: state),
            rowWidth: NotchSurfaceController.controlsRowWidth(for: state, actions: actions)
        )
        let capsule = NotchSurfaceModel()
        capsule.apply(displayState: state, layout: layout, actions: actions)
        capsule.setPresented(true)
        try render(NotchSurfaceView(model: capsule), size: layout.panelRect.size, scheme: .light, to: image("dictate"))

        // Meetings: Moments, after a call.
        let meetings = try NoteRepository(databaseURL: root.appending(path: "meetings.sqlite"))
        let start = Date(timeIntervalSince1970: 1_766_000_000)
        let meeting = try await meetings.createMeetingNote(startedAt: start, initialText: "Moving the workshop", callApp: "Zoom").note.id
        let said: [(MeetingTrack, Double, Double, String)] = [
            (.others, 6, 11, "Could we move the workshop to Thursday the fourteenth?"),
            (.you, 12, 16, "Thursday works. Is the studio free that day?"),
            (.others, 17, 23, "It is. Tom opens up at nine, and we have it until six."),
            (.others, 61, 68, "One more thing: we’re twelve now, not ten, so we need extra aprons."),
            (.you, 69, 72, "I’ll borrow two from the school."),
        ]
        for (track, from, to, text) in said {
            try await meetings.appendMeetingSegment(noteID: meeting, track: track, startMs: Int64(from * 1_000), endMs: Int64(to * 1_000), text: text)
        }
        try await meetings.nameMeetingSpeaker(0, as: "Ana", noteID: meeting)
        _ = try await meetings.setMeetingNotes(
            MeetingNotes(text: "Thu 14, Tom opens at nine\ntwelve people: extra aprons", times: [0: 22_000, 1: 67_000]), noteID: meeting
        )
        _ = try await meetings.finalizeMeeting(noteID: meeting, endedAt: start.addingTimeInterval(96))
        let window = MeetingWindowModel(
            session: StubMeetingSessionController(defaults: defaults), repository: meetings,
            voice: VoiceCapture(preferences: defaults, supported: true, presentWindows: false), defaults: defaults
        )
        await window.open(noteID: meeting)
        try render(MeetingView(model: window), size: CGSize(width: 860, height: 550), scheme: .light, titled: true, to: image("meeting"))

        // Scratchpad, and Refine over it.
        func scratchpad(_ session: ScratchpadSession, _ name: String, height: CGFloat) throws {
            let view = ScratchpadView(session: session, onEscape: {}, onPaletteCommand: { _ in }, onOpenHome: {}, onKeep: {}, onUnkeep: {})
            try render(view, size: CGSize(width: 620, height: height), scheme: .light, titled: true, to: image(name))
        }
        let scratches = try NoteRepository(databaseURL: root.appending(path: "scratches.sqlite"))
        let draft = ScratchpadSession(repository: scratches, userDefaults: defaults)
        draft.text = "Ask the library if the small room is free on Sunday.\n\nIf not, maybe the café on the corner? They close at six."
        try await draft.flush()
        try scratchpad(draft, "scratchpad", height: 370)

        let refining = ScratchpadSession(repository: scratches, refinementProvider: ReadmeRefinement(), userDefaults: defaults)
        refining.text = ReadmeRefinement.original
        refining.startRefinement()
        for _ in 0..<1_000 where refining.surface != .refinementPreview { try await Task.sleep(for: .milliseconds(10)) }
        guard refining.surface == .refinementPreview else { throw CocoaError(.featureUnsupported) }
        refining.previewMode = .changes
        try scratchpad(refining, "refine", height: 250)

        // Home.
        let thoughts = try NoteRepository(databaseURL: root.appending(path: "home.sqlite"))
        for (text, kept) in [
            ("Ask the library if the small room is free on Sunday.", false),
            ("Extra mic stand\nCheck whether Thursday’s rehearsal still needs it.", false),
            ("Yes, Thursday works. Tell Anaïs I’ll bring the prints.", true),
            ("On paying attention\nFrom the book: stillness before deciding.", true),
        ] {
            let note = try await thoughts.createScratch(content: text)
            if kept { _ = try await thoughts.keep(id: note.id) }
        }
        let discovery = OnboardingStore(userDefaults: defaults)
        discovery.dismissHistoryHint()
        let home = HomeSession(repository: thoughts, discoveryStore: discovery)
        await home.reloadImmediately()
        let view = HomeView(session: home, onOpenNote: { _ in }, onNewScratch: {}, onNoteDiscarded: { _ in }, onNoteUnkept: { _ in }, onExportThought: { _ in })
        try render(view, size: CGSize(width: 760, height: 480), scheme: .light, to: image("home"))
        return 5
    }
}

/// A stand-in for the on-device model: small corrections, nothing added.
private struct ReadmeRefinement: RefinementProvider {
    static let original = "We should of sent the draft on Monday, but Ana wasnt sure about the budget"
    static let refined = "We should have sent the draft on Monday, but Ana wasn’t sure about the budget."
    let metadata = RefinementMetadata(provider: "gallery", modelIdentifier: "gallery", promptVersion: "gallery")

    func availability(for _: RefinementRequest) async -> RefinementAvailability { .available }

    func refine(_: RefinementRequest) async throws -> RefinementResult {
        RefinementResult(decision: .changed, kind: .messyText, text: Self.refined)
    }
}
#endif
