#if DEBUG
import AppKit
import RascCore
import SwiftUI

/// DEBUG-only renderer for eye-checking transient surfaces and meetings without a call,
/// a microphone or the note database.
///
/// `Rasc.app/Contents/MacOS/Rasc --ui-gallery <output dir> [meetings|readme|clipboard|languages] [contrast]` writes one PNG per state and
/// exits. `meetings` renders only the meeting window's moments; `readme` only the surfaces in the README; `clipboard` only Clipboard History; `languages` only Settings, onboarding, the palette and Quick Search; `contrast` renders with Increase Contrast.
/// Every string is a fixture; nothing personal is read.
enum UIGalleryCommandLine {
    static let launchArgument = "--ui-gallery"

    @MainActor static func runIfRequested() -> Bool {
        let args = ProcessInfo.processInfo.arguments
        guard let index = args.firstIndex(of: launchArgument), args.indices.contains(index + 1) else { return false }
        let output = URL(fileURLWithPath: args[index + 1], isDirectory: true)
        let options = args.dropFirst(index + 2)
        if options.contains("contrast") {
            UIFilmCommandLine.turnOn(#selector(getter: NSWorkspace.accessibilityDisplayShouldIncreaseContrast))
            UIGallery.increasesContrast = true
        }
        Task { @MainActor in
            do {
                try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
                if options.contains("readme") {
                    print("Rendered \(try await UIGallery.renderReadme(to: output)) images to \(output.path)")
                    exit(0)
                }
                if options.contains("clipboard") {
                    print("Rendered \(try await UIGallery.renderClipboard(to: output)) images to \(output.path)")
                    exit(0)
                }
                if options.contains("meetings") {
                    print("Rendered \(try await UIGallery.renderMoments(to: output)) images to \(output.path)")
                    exit(0)
                }
                if options.contains("languages") {
                    print("Rendered \(try await UIGallery.renderLanguages(to: output)) images to \(output.path)")
                    exit(0)
                }
                var count = try UIGallery.renderAll(to: output)
                count += try await UIGallery.renderCompositions(to: output)
                print("Rendered \(count) images to \(output.path)")
                exit(0)
            } catch {
                fputs("UI gallery failed: \(error)\n", stderr)
                exit(1)
            }
        }
        return true
    }
}

@MainActor
enum UIGallery {
    static var increasesContrast = false

    static let screen = NotchScreenDescriptor(
        frame: CGRect(x: 0, y: 0, width: 1512, height: 982),
        visibleFrame: CGRect(x: 0, y: 0, width: 1512, height: 944),
        safeAreaInsetsTop: 38,
        auxiliaryTopLeftArea: CGRect(x: 0, y: 944, width: 663, height: 38),
        auxiliaryTopRightArea: CGRect(x: 849, y: 944, width: 663, height: 38)
    )

    static let lines: [MeetingUITranscriptLine] = [
        .init(speaker: .others, startMilliseconds: 4_000, endMilliseconds: 9_000, text: "Bom dia, pessoal. Vamos começar pelo lançamento de sexta?"),
        .init(speaker: .you, startMilliseconds: 9_500, endMilliseconds: 14_000, text: "Vamos. A build está pronta, falta só validar o instalador."),
        .init(speaker: .others, startMilliseconds: 14_400, endMilliseconds: 21_000, text: "Ótimo. A Marina consegue revisar as notas de versão até quinta?"),
        .init(speaker: .others, startMilliseconds: 21_300, endMilliseconds: 27_000, text: "Se não der, a gente empurra o anúncio para segunda."),
        .init(speaker: .you, startMilliseconds: 28_000, endMilliseconds: 33_000, text: "Eu falo com ela hoje e confirmo no fim do dia."),
        .init(speaker: .others, startMilliseconds: 34_000, endMilliseconds: 41_000, text: "Perfeito. E o orçamento de janeiro, ficou em quanto?"),
    ]

    static func renderAll(to directory: URL) throws -> Int {
        var count = 0
        func save<V: View>(_ name: String, _ size: CGSize, _ scheme: ColorScheme, @ViewBuilder _ view: () -> V) throws {
            try render(view(), size: size, scheme: scheme, to: directory.appending(path: "\(name)-\(scheme == .dark ? "dark" : "light").png"))
            count += 1
        }

        let notchStates: [(String, NotchSurfaceDisplayState)] = [
            ("listening", .listening(modeLabel: "Dictating", elapsedSeconds: 12, level: 0.6, liveText: nil, isSecureInput: false)),
            ("live", .listening(modeLabel: "Dictating", elapsedSeconds: 12, level: 0.6, liveText: "vamos mandar a proposta revisada ainda hoje e marcar a conversa com o time na quinta de manhã", isSecureInput: false)),
            ("transcribing", .transcribing(elapsedSeconds: 12, statusLabel: String(localized: "Transcribing"))),
            ("done", .confirmation(label: String(localized: "Inserted"))),
            ("error", .error(message: String(localized: "Microphone access needed"), actionTitle: String(localized: "Settings"))),
            ("discard", .error(message: String(localized: "Discard \("0:42")?"), actionTitle: String(localized: "Discard Esc"), secondaryTitle: String(localized: "Resume"))),
            ("meeting", .meetingCompact(elapsedSeconds: 724, youLevel: 0.2, othersLevel: 0.7, isMutedOrSilentWarning: false)),
            ("meeting-finishing", .transcribing(elapsedSeconds: 0, statusLabel: MeetingCopy.finishingStatus)),
            ("meeting-alert", .meetingCompact(elapsedSeconds: 724, youLevel: 0.2, othersLevel: 0, isMutedOrSilentWarning: true)),
            ("call-started", MeetingCallWatcher.Prompt.started(CallApp(name: "Zoom")).displayState),
            ("call-ended", MeetingCallWatcher.Prompt.ended(CallApp(name: "Zoom")).displayState),
            ("call-next", MeetingCallWatcher.Prompt.next(CallApp(name: "Zoom")).displayState),
            ("meeting-hover", .meetingExpanded(elapsedSeconds: 724, youLevel: 0.2, othersLevel: 0.7, lastSpeakerLabel: MeetingCopy.speakerOthers, lastLine: "Perfeito. E o orçamento de janeiro, ficou em quanto?", warningText: nil)),
            ("meeting-paused", .meetingCompact(elapsedSeconds: 724, isMutedOrSilentWarning: false)),
            ("meeting-paused-hover", .meetingExpanded(elapsedSeconds: 724, lastSpeakerLabel: MeetingCopy.speakerOthers, lastLine: "Perfeito.", warningText: nil)),
            ("meeting-warning", .meetingExpanded(elapsedSeconds: 724, youLevel: 0.5, othersLevel: 0, lastSpeakerLabel: nil, lastLine: nil, warningText: MeetingCopy.systemAudioDeniedBanner)),
        ]
        for (name, state) in notchStates {
            for hasNotch in [true, false] {
                try save("\(hasNotch ? "notch" : "capsule")-\(name)", CGSize(width: 640, height: 150), .light) {
                    surface(state, hasNotch: hasNotch, paused: name.contains("paused"))
                }
                if name == "listening" || name == "live" {
                    try save("\(hasNotch ? "notch" : "capsule")-\(name)-hover", CGSize(width: 640, height: 150), .light) {
                        surface(state, hasNotch: hasNotch, kind: state.visibleLiveText == nil ? .listeningControls : .liveTextControls)
                    }
                }
            }
        }

        for scheme in [ColorScheme.light, .dark] {
            for position in VoiceRecorderPosition.allCases {
                for style in VoiceRecorderStyle.allCases where position == .bottom || style == .full {
                    for hasNotch in [true, false] where position == .top || hasNotch {
                        try save("settings-preview-\(position)-\(style)-\(hasNotch ? "notch" : "plain")", CGSize(width: 500, height: 160), scheme) {
                            VoiceRecorderPreview(position: position, style: style, showsWords: true, hasNotch: hasNotch).padding(10)
                        }
                    }
                }
            }
        }
        return count
    }

    /// Whole surfaces over a temporary database and defaults suite, never the user's.
    static func renderCompositions(to directory: URL) async throws -> Int {
        var count = 0
        let suite = "UIGallery.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suite) else { throw CocoaError(.featureUnsupported) }
        let root = FileManager.default.temporaryDirectory.appending(path: suite)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
        let repository = try NoteRepository(databaseURL: root.appending(path: "gallery.sqlite"))

        let long = (0..<6).flatMap { round in
            lines.map { line in
                MeetingUITranscriptLine(
                    speaker: line.speaker,
                    startMilliseconds: line.startMilliseconds + round * 70_000,
                    endMilliseconds: line.endMilliseconds + round * 70_000,
                    text: line.text
                )
            }
        }
        let notes = "Perguntar sobre o orçamento de janeiro.\nMarina revisa as notas até quinta.\n\nMandar o instalador para o time antes do anúncio."
        func meeting(
            _ name: String, size: CGSize = MeetingWindowController.defaultSize, state: MeetingUIState,
            lines: [MeetingUITranscriptLine] = lines, saying: [MeetingUITranscriptLine] = [], others: Double = 0.7,
            denied: Bool = false, minutesLeft: Int? = nil, paused: Bool = false, ownNotes: String = "",
            speakers: MeetingSpeakers = .init(), warning: MeetingCaptureWarning? = nil, unsaved: Bool = false,
            microphone: MeetingPermissionState = .granted, prepare: (MeetingWindowModel) -> Void = { _ in }
        ) throws {
            let stub = StubMeetingSessionController(
                defaults: defaults, state: state, elapsedSeconds: 724, levels: .init(you: 0.2, others: others),
                transcriptLines: lines, liveLines: saying, permissionStatus: .init(microphone: microphone, systemAudio: .needsPrompt),
                isSystemAudioDenied: denied, remainingWarningMinutes: minutesLeft, isPaused: paused, ownNotes: ownNotes,
                speakers: speakers, captureWarning: warning, hasUnsavedLines: unsaved
            )
            let model = MeetingWindowModel(session: stub, repository: repository, defaults: defaults)
            prepare(model)
            try draw(model, name, size)
        }
        func draw(_ model: MeetingWindowModel, _ name: String, _ size: CGSize) throws {
            for scheme in [ColorScheme.light, .dark] {
                try render(MeetingView(model: model), size: size, scheme: scheme, titled: true, to: directory.appending(path: "meeting-\(name)-\(scheme == .dark ? "dark" : "light").png"))
                count += 1
            }
        }
        let narrow = CGSize(width: 500, height: 600)
        try meeting("first-run", state: .firstRunConsent)
        try meeting("first-run-small", size: MeetingWindowController.minimumSize, state: .firstRunConsent)
        try meeting("ready", state: .idle, lines: [])
        try meeting("preparing", state: .preparing, lines: [], others: 0)
        try meeting("live-empty", state: .recording, lines: [], others: 0)
        try meeting("live", state: .recording, ownNotes: notes)
        try meeting("live-margin-empty", state: .recording)
        try meeting("live-margin-hidden", state: .recording, prepare: { $0.toggleNotes(isWide: true) })
        defaults.removeObject(forKey: MeetingWindowModel.marginCollapsedKey)
        try meeting("live-saying", state: .recording, saying: [
            MeetingUITranscriptLine(speaker: .others, startMilliseconds: 41_000, endMilliseconds: 44_000, text: "Acho que dá para fechar"),
            MeetingUITranscriptLine(speaker: .you, startMilliseconds: 43_000, endMilliseconds: 45_000, text: "Isso, eu mando"),
        ])
        try meeting("live-long", state: .recording, lines: long)
        try meeting("live-narrow", size: narrow, state: .recording)
        try meeting("live-narrow-notes", size: narrow, state: .recording, ownNotes: notes, prepare: { $0.showsNotesTab = true })
        try meeting("live-small", size: MeetingWindowController.minimumSize, state: .recording, minutesLeft: 5)
        try meeting("live-320", size: CGSize(width: 320, height: 420), state: .recording)
        try meeting("live-700", size: CGSize(width: 700, height: 500), state: .recording, ownNotes: notes)
        try meeting("live-wide", size: CGSize(width: 1_100, height: 640), state: .recording, lines: long, ownNotes: notes)
        try meeting("paused", state: .recording, paused: true, ownNotes: notes)
        try meeting("paused-small", size: MeetingWindowController.minimumSize, state: .recording, paused: true)
        try meeting("live-named", state: .recording, speakers: .init(names: [0: "Marina Costa"]))
        try meeting("discard-confirm", state: .recording, prepare: { $0.isConfirmingDiscard = true })
        try meeting("discard-confirm-small", size: MeetingWindowController.minimumSize, state: .recording, prepare: { $0.isConfirmingDiscard = true })
        try meeting("live-denied", state: .recording, lines: [], others: 0, denied: true)
        try meeting("warning-silent", state: .recording, warning: .microphoneSilent)
        try meeting("warning-not-saving", size: narrow, state: .recording, warning: .notSaving)
        try meeting("saving", state: .finishing)
        for (name, size) in [("unsaved", MeetingWindowController.defaultSize), ("unsaved-small", MeetingWindowController.minimumSize)] {
            try meeting(name, size: size, state: .failed(MeetingCopy.transcriptNotSaved), unsaved: true)
        }
        try meeting("unsaved-discard", size: narrow, state: .failed(MeetingCopy.transcriptNotSaved), unsaved: true, prepare: { $0.isConfirmingDiscard = true })
        let thrownAway = StubMeetingSessionController(defaults: defaults, state: .recording)
        let afterDiscard = MeetingWindowModel(session: thrownAway, repository: repository, defaults: defaults)
        afterDiscard.discardLive()
        let (gone, _) = try await repository.createMeetingNote()
        thrownAway.lastDiscardReceipt = try await repository.delete(id: gone.id)
        try draw(afterDiscard, "discarded-live", MeetingWindowController.defaultSize)
        let loading = StubMeetingSessionController(defaults: defaults, state: .recording)
        loading.isLoadingModel = true
        try draw(MeetingWindowModel(session: loading, repository: repository, defaults: defaults), "live-loading", MeetingWindowController.defaultSize)
        for (name, unheard) in [("ended-unheard", MeetingUISpeaker.others), ("ended-unheard-microphone", .you)] {
            let ended = StubMeetingSessionController(defaults: defaults, state: .idle)
            ended.unheardSource = unheard
            let model = MeetingWindowModel(session: ended, repository: repository, defaults: defaults)
            await model.sessionChanged(from: .finishing, to: .idle)
            try draw(model, name, MeetingWindowController.minimumSize)
        }
        try meeting("failed", state: .failed("Couldn't load the local speech model."))
        try meeting("failed-microphone", state: .failed("Rasc needs Microphone access to transcribe a meeting."), microphone: .denied)

        for (name, outcome) in [("model-missing", ModelOutcome.idle), ("model-downloading", .downloading), ("model-failed", .failed)] {
            let voice = VoiceCapture(
                preferences: defaults, supported: true, presentWindows: false,
                speech: .init(assetsAvailable: { false }, download: { progress in
                    if outcome == .failed { throw URLError(.notConnectedToInternet) }
                    progress(274_000_000, 652_304_885)
                    try await Task.sleep(for: .seconds(60))
                }, prepare: {}, transcribe: { _, _ in "" }, release: {})
            )
            let model = MeetingWindowModel(session: StubMeetingSessionController(defaults: defaults), repository: repository, voice: voice, defaults: defaults)
            model.start()
            if outcome != .idle { voice.downloadModel(forMeeting: true) }
            try await Task.sleep(for: .milliseconds(100))
            try draw(model, name, MeetingWindowController.defaultSize)
            voice.cancelModelDownload()
        }

        for scheme in [ColorScheme.light, .dark] {
            let suffix = scheme == .dark ? "dark" : "light"
            let turn = MeetingTurn.preview(speaker: nil)
            try render(
                HStack(alignment: .top, spacing: 16) {
                    MeetingSpeakerEditor(turn: turn, speakers: .init(), offersSingleLines: true, onSave: { _, _ in }, onCancel: {})
                    MeetingSpeakerEditor(turn: turn, speakers: .init(names: [0: "Marina", 1: "João Pedro", 2: "Ana"]), offersSingleLines: true, onSave: { _, _ in }, onCancel: {})
                    MeetingSpeakerEditor(turn: MeetingTurn.preview(speaker: 1), speakers: .init(names: [1: "João Pedro"]), offersSingleLines: true, onSave: { _, _ in }, onCancel: {})
                    MeetingSpeakerEditor(turn: turn, speakers: .init(), offersSingleLines: false, onSave: { _, _ in }, onCancel: {})
                }.padding(16),
                size: CGSize(width: 1_060, height: 190), scheme: scheme, to: directory.appending(path: "meeting-renaming-\(suffix).png")
            )
            try render(
                HStack(spacing: 24) {
                    ForEach(Array([false, true].enumerated()), id: \.offset) { _, paused in
                        Image(nsImage: MenuBarController.meetingIcon(NSImage(named: "MenuBarIcon") ?? NSImage(), isPaused: paused))
                            .renderingMode(.template).resizable().frame(width: 72, height: 72)
                    }
                }.padding(16),
                size: CGSize(width: 200, height: 104), scheme: scheme, to: directory.appending(path: "meeting-menubar-icons-\(suffix).png")
            )
            count += 2
            let alert = MeetingQuit.alert()
            alert.window.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
            alert.layout()
            if let view = alert.window.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                view.cacheDisplay(in: view.bounds, to: rep)
                try rep.representation(using: .png, properties: [:])?.write(to: directory.appending(path: "meeting-quit-alert-\(suffix).png"))
                count += 1
            }
        }

        let day = Date(timeIntervalSince1970: 1_766_000_000)
        var savedIDs: [UUID] = []
        for (index, typed) in ["", "Lançamento de sexta", "Plano\n- validar instalador\n- Marina revisa até quinta"].enumerated() {
            let start = day.addingTimeInterval(Double(index) * 86_400)
            let saved = try await repository.createMeetingNote(startedAt: start, initialText: typed)
            for line in lines {
                _ = try await repository.appendMeetingSegment(
                    noteID: saved.note.id,
                    track: line.speaker == .you ? .you : .others,
                    startMs: Int64(line.startMilliseconds),
                    endMs: Int64(line.endMilliseconds),
                    text: line.text
                )
            }
            _ = try await repository.finalizeMeeting(noteID: saved.note.id, endedAt: start.addingTimeInterval(2_520))
            savedIDs.append(saved.note.id)
        }
        _ = try await repository.setMeetingNotes(notes, noteID: savedIDs[1])
        func saved(_ name: String, _ id: UUID, size: CGSize = MeetingWindowController.defaultSize, find: String = "", prepare: (MeetingWindowModel) async throws -> Void = { _ in }) async throws {
            let model = MeetingWindowModel(session: StubMeetingSessionController(defaults: defaults), repository: repository, defaults: defaults)
            await model.open(noteID: id, find: find)
            try await prepare(model)
            try draw(model, name, size)
        }
        for (name, id) in zip(["saved-unnamed", "saved", "saved-older"], savedIDs) {
            try await saved(name, id)
        }
        try await saved("saved-narrow", savedIDs[1], size: narrow)
        try await saved("saved-small", savedIDs[1], size: MeetingWindowController.minimumSize)
        try await saved("saved-narrow-notes", savedIDs[1], size: narrow) { $0.showsNotesTab = true }
        try await saved("find", savedIDs[1], find: "orçamento")

        // Named by hand: everyone else, and one paragraph given to someone else.
        _ = try await repository.nameMeetingSpeaker(0, as: "Marina", noteID: savedIDs[0])
        let segments = try await repository.fetchMeetingSegments(noteID: savedIDs[0])
        _ = try await repository.nameMeetingSpeaker(1, as: "João Pedro", noteID: savedIDs[0])
        _ = try await repository.assignMeetingSpeakers([segments[2].id!: 1, segments[3].id!: 1], noteID: savedIDs[0])
        _ = try await repository.keep(id: savedIDs[0])
        try await saved("saved-named-kept", savedIDs[0])
        for (name, reason, unread) in [("saved-ended-by-call", MeetingEndReason.callEnded, false), ("saved-speech-not-read", .sleep, true)] {
            let ended = StubMeetingSessionController(defaults: defaults, state: .saved, activeNoteID: savedIDs[2], endReason: reason)
            ended.endedWithFailedTranscription = unread
            let model = MeetingWindowModel(session: ended, repository: repository, defaults: defaults)
            await model.open(noteID: savedIDs[2])
            try draw(model, name, MeetingWindowController.defaultSize)
        }
        let (silent, _) = try await repository.createMeetingNote()
        try await saved("saved-no-words", silent.id)
        try await saved("discarded", savedIDs[2]) { await $0.discardSaved() }
        let during = MeetingWindowModel(session: StubMeetingSessionController(defaults: defaults, state: .recording, elapsedSeconds: 724, levels: .init(you: 0.2, others: 0.7)), repository: repository, defaults: defaults)
        await during.open(noteID: savedIDs[1])
        try draw(during, "saved-during-live", MeetingWindowController.defaultSize)
        _ = try await repository.createScratch(content: "Lista de viagem\npassaporte\ncarregador")
        let empty = try NoteRepository(databaseURL: root.appending(path: "empty.sqlite"))
        for (name, query, view) in [("list", "", HomeSession.BrowseView.thoughts), ("meetings", "", .meetings), ("meetings-search", "orçamento", .meetings), ("meetings-empty", "", .meetings)] {
            let home = HomeSession(repository: name == "meetings-empty" ? empty : repository)
            home.browseView = view
            home.searchQuery = query
            await home.reloadImmediately()
            for scheme in [ColorScheme.light, .dark] {
                let view = HomeView(session: home, onOpenNote: { _ in }, onNewScratch: {}, onNoteDiscarded: { _ in }, onNoteUnkept: { _ in }, onExportThought: { _ in })
                try render(view, size: CGSize(width: 760, height: 480), scheme: scheme, to: directory.appending(path: "home-\(name)-\(scheme == .dark ? "dark" : "light").png"))
                count += 1
            }
        }

        for style in VoiceRecorderStyle.allCases {
            let capture = VoiceCapture(
                preferences: defaults,
                supported: true,
                input: .init(authorization: { .authorized }, requestAccess: { true }, start: { _, _ in
                    let buffer = MicBuffer(rate: 16_000)
                    let tone = (0..<16_000).map { Float(sin(Double($0) * 0.09)) * 0.2 }
                    tone.withUnsafeBufferPointer { buffer.append($0) }
                    return buffer
                }, stop: { _ in }),
                presentWindows: false,
                speech: .init(assetsAvailable: { true }, prepare: {}, transcribe: { _, _ in "" }, release: {})
            )
            capture.setEnabled(true)
            capture.connect(repository: repository)
            capture.setRecorderStyle(style)
            capture.activate(intent: .dictate)
            for _ in 0..<800 where capture.phase != .listening { try await Task.sleep(for: .milliseconds(10)) }
            if capture.phase != .listening { print("voice phase stayed at \(capture.phase)") }
            capture.inputLevel.update(0.085)
            for scheme in [ColorScheme.light, .dark] {
                try render(VoiceStatusView(capture: capture), size: CGSize(width: 472, height: 78), scheme: scheme, to: directory.appending(path: "voice-\(style)-\(scheme == .dark ? "dark" : "light").png"))
                try render(MeetingSettingsSection().padding(16), size: CGSize(width: 550, height: 130), scheme: scheme, to: directory.appending(path: "settings-meetings-\(scheme == .dark ? "dark" : "light").png"))
                let languages = VoiceLanguageLibrary(files: .init(
                    added: { [.japanese, .hindi] },
                    add: { _, _ in try await Task.sleep(for: .seconds(3_600)) },
                    remove: { _ in }))
                languages.add(.korean)
                try render(VoiceLanguagesSection(library: languages).padding(16), size: CGSize(width: 550, height: 290), scheme: scheme, to: directory.appending(path: "settings-languages-\(scheme == .dark ? "dark" : "light").png"))
                try render(VoiceRecorderSettingsSection(capture: capture, hasNotch: true).padding(16), size: CGSize(width: 550, height: 420), scheme: scheme, to: directory.appending(path: "settings-section-\(style)-\(scheme == .dark ? "dark" : "light").png"))
                count += 2
            }
            capture.cancel()
        }
        count += try await renderVoiceWords(to: directory, defaults: defaults, repository: repository)
        count += try await renderMoments(to: directory)
        return count
    }

    /// Custom Words, its popover, Settings → Voice before and after setup, and the capsules that ask for it.
    static func renderVoiceWords(to directory: URL, defaults: UserDefaults, repository: NoteRepository) async throws -> Int {
        var count = 0
        func save<V: View>(_ name: String, _ size: CGSize, @ViewBuilder _ view: () -> V) throws {
            for scheme in [ColorScheme.light, .dark] {
                try render(view(), size: size, scheme: scheme, to: directory.appending(path: "\(name)-\(scheme == .dark ? "dark" : "light").png"))
                count += 1
            }
        }
        func makeCapture(installed: Bool) async throws -> VoiceCapture {
            let capture = VoiceCapture(
                preferences: defaults,
                supported: true,
                input: .init(authorization: { .authorized }, requestAccess: { true }, start: { _, _ in MicBuffer(rate: 16_000) }, stop: { _ in }),
                presentWindows: false,
                speech: .init(assetsAvailable: { installed }, prepare: {}, transcribe: { _, _ in "" }, release: {}),
                issueDismissDelay: .seconds(60)
            )
            capture.setEnabled(true)
            capture.connect(repository: repository)
            let expected: VoiceCapture.Setup = installed ? .installed : .missing
            for _ in 0..<300 where capture.setup != expected { try await Task.sleep(for: .milliseconds(10)) }
            return capture
        }

        let capture = try await makeCapture(installed: true)
        try save("words-empty", CGSize(width: 550, height: 220)) { VoiceCustomWordsSection(capture: capture).padding(16) }
        for (term, alias) in [("Kubeflow", ""), ("Okafor", "o caffer"), ("Joule", "jewel"), ("C++", "see plus plus")] {
            _ = await capture.addCustomWord(term: term, alias: alias)
        }
        try save("words-few", CGSize(width: 550, height: 400)) { VoiceCustomWordsSection(capture: capture).padding(16) }
        if capture.customWords.count > 2 {
            try save("words-editing", CGSize(width: 550, height: 460)) {
                VoiceCustomWordsSection(
                    capture: capture, editing: capture.customWords[2],
                    removed: VoiceCustomWord(id: UUID(), term: "Zelle", alias: nil, createdAt: Date()), message: "Added 18. 2 were already there."
                ).padding(16)
            }
        }
        _ = await capture.addCustomWords(
            "Pydantic, FastAPI, Datadog, Zelle, Django, Alembic, Tailwind, Nginx, Terraform, Supabase, Figma, Postgres", alias: ""
        )
        try save("words-many", CGSize(width: 550, height: 860)) { VoiceCustomWordsSection(capture: capture).padding(16) }
        try save("words-popover", CGSize(width: 260, height: 160)) {
            AddCustomWordView(heard: "jewel", replacedAlias: { _ in "jool" }, onSave: { _ in nil }, onCancel: {})
        }
        try save("settings-voice-installed", CGSize(width: 550, height: 1_900)) { VoiceCaptureSettings(capture: capture).padding(16) }

        // The two models: each state of the choice.
        func makeChoice(
            _ name: String, accurate: Bool, light: Bool, chosen: VoiceReader = .recommended, height: CGFloat = 210,
            act: (VoiceCapture) -> Void = { _ in }, until: (VoiceCapture) -> Bool = { _ in true }
        ) async throws {
            defaults.set(true, forKey: VoiceCapture.preferenceKey)
            defaults.set(chosen.rawValue, forKey: VoiceCapture.readerPreferenceKey)
            var speech = VoiceCapture.Speech(assetsAvailable: { accurate }, hasInstalledAssets: { accurate }, download: { report in
                report(274_000_000, 652_304_885)
                try await Task.sleep(for: .seconds(3_600))
            }, prepare: {}, transcribe: { _, _ in "" }, release: {})
            speech.light.isReady = { light }
            let choice = VoiceCapture(
                preferences: defaults, supported: true,
                input: .init(authorization: { .authorized }, requestAccess: { true }, start: { _, _ in MicBuffer(rate: 16_000) }, stop: { _ in }),
                presentWindows: false, speech: speech,
                languages: VoiceLanguageLibrary(files: .init(
                    added: { light ? VoiceLanguage.needed() : [] },
                    add: { _, report in
                        report(12_000_000, 38_100_000)
                        try await Task.sleep(for: .seconds(3_600))
                    },
                    remove: { _ in }))
            )
            choice.connect(repository: repository)
            for _ in 0..<300 where choice.setup == .unchecked { try await Task.sleep(for: .milliseconds(10)) }
            act(choice)
            for _ in 0..<300 where !until(choice) { try await Task.sleep(for: .milliseconds(10)) }
            try save("settings-model-\(name)", CGSize(width: 550, height: height)) { VoiceModelSection(capture: choice).padding(16) }
            choice.languages.cancel()
            choice.cancelModelDownload()
            defaults.removeObject(forKey: VoiceCapture.readerPreferenceKey)
        }
        try await makeChoice("none", accurate: false, light: false)
        try await makeChoice("accurate", accurate: true, light: false)
        try await makeChoice("both", accurate: true, light: true)
        try await makeChoice("light", accurate: false, light: true, chosen: .light)
        try await makeChoice("downloading", accurate: false, light: false, height: 270,
                             act: { $0.choose(.recommended) }, until: { $0.modelDownloadPercent == 42 })
        try await makeChoice("meanwhile", accurate: false, light: true, height: 270,
                             act: { $0.choose(.recommended) }, until: { $0.setup(of: .recommended).isDownloading })
        try await makeChoice("light-downloading", accurate: true, light: false, height: 260,
                             act: { $0.choose(.light) }, until: { $0.languages.download?.downloaded == 12_000_000 })

        let missing = try await makeCapture(installed: false)
        // Only the first screenful: what a new user sees without scrolling.
        try save("settings-voice-missing", CGSize(width: 550, height: 900)) {
            VoiceCaptureSettings(capture: missing).padding(16)
                .fixedSize(horizontal: false, vertical: true)
                .frame(height: 900, alignment: .top)
        }
        missing.activate(intent: .dictate)
        for _ in 0..<300 where missing.phase != .issue(.speechModelNeeded) { try await Task.sleep(for: .milliseconds(10)) }
        try save("voice-model-needed", CGSize(width: 472, height: 78)) { VoiceStatusView(capture: missing) }
        missing.cancel()

        // A recording that could not be read, and the shortcut pressed while one is being read.
        for fails in [true, false] {
            let reading = VoiceCapture(
                preferences: defaults, supported: true,
                input: .init(authorization: { .authorized }, requestAccess: { true }, start: { _, _ in
                    let buffer = MicBuffer(rate: 16_000)
                    [Float](repeating: 0.2, count: 16_000).withUnsafeBufferPointer { buffer.append($0) }
                    return buffer
                }, stop: { _ in }),
                presentWindows: false,
                speech: .init(assetsAvailable: { true }, prepare: {}, transcribe: { _, ready in
                    await ready()
                    if fails { throw VoiceAudioIssue.conversion }
                    try await Task.sleep(for: .seconds(600))
                    return ""
                }, release: {})
            )
            reading.setEnabled(true)
            reading.connect(repository: repository)
            reading.setRecorderStyle(.full)
            reading.activate(intent: .dictate)
            for _ in 0..<300 where reading.phase != .listening { try await Task.sleep(for: .milliseconds(10)) }
            reading.finish()
            for _ in 0..<300 where reading.phase == .listening || reading.phase == .finishing { try await Task.sleep(for: .milliseconds(10)) }
            if fails {
                for _ in 0..<300 where !reading.canRetryAudio { try await Task.sleep(for: .milliseconds(10)) }
            } else {
                reading.activate(intent: .dictate, fromShortcut: true)
            }
            try save(fails ? "voice-recording-kept" : "voice-still-reading", CGSize(width: 472, height: 78)) { VoiceStatusView(capture: reading) }
            reading.cancel()
        }
        return count
    }

    /// The surface over a mock wallpaper and menu bar, with the camera housing drawn in.
    private static func surface(_ state: NotchSurfaceDisplayState, hasNotch: Bool, kind: NotchSurfaceLayoutKind? = nil, paused: Bool = false) -> some View {
        let descriptor = hasNotch ? screen : NotchScreenDescriptor(frame: screen.frame, visibleFrame: screen.visibleFrame)
        let model = NotchSurfaceModel()
        var actions = NotchSurfaceActions(onPrimaryAction: {}, onSecondaryAction: {}, onDismiss: {})
        if state.isMeetingState { actions.onTapBody = {} }
        let layout = NotchSurfaceGeometry.layout(for: kind ?? state.layoutKind, screen: descriptor, labelWidth: NotchSurfaceController.labelWidth(for: state), rowWidth: NotchSurfaceController.controlsRowWidth(for: state, actions: actions))
        model.apply(displayState: state, layout: layout, actions: actions)
        model.setMeetingStatus(isPaused: paused, warning: nil)
        model.setPresented(true)
        return ZStack(alignment: .top) {
            LinearGradient(colors: [Color(red: 0.55, green: 0.62, blue: 0.70), Color(red: 0.80, green: 0.76, blue: 0.70)], startPoint: .top, endPoint: .bottom)
            if hasNotch {
                Rectangle().fill(.white.opacity(0.28)).frame(height: 38)
                UnevenRoundedRectangle(bottomLeadingRadius: 10, bottomTrailingRadius: 10).fill(.black).frame(width: 186, height: 38)
            }
            NotchSurfaceView(model: model)
                .frame(width: layout.panelRect.width, height: layout.panelRect.height)
                .offset(y: hasNotch ? 0 : 30)
        }
    }

    private enum ModelOutcome { case idle, downloading, failed }

    static func render<V: View>(_ view: V, size: CGSize, scheme: ColorScheme, titled: Bool = false, to url: URL) throws {
        let window = stage(view, size: size, scheme: scheme, titled: titled)
        // One run-loop turn lets onAppear-driven state settle before the capture.
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        try capture(window, size: size, to: url)
    }

    /// For what a view does in a task, which a nested run loop never starts.
    static func renderSettled<V: View>(_ view: V, size: CGSize, scheme: ColorScheme, titled: Bool = false, after wait: Duration, to url: URL) async throws {
        let window = stage(view, size: size, scheme: scheme, titled: titled)
        try await Task.sleep(for: wait)
        try capture(window, size: size, to: url)
    }

    private static func stage<V: View>(_ view: V, size: CGSize, scheme: ColorScheme, titled: Bool) -> NSWindow {
        let palette = RascSurfacePalette.standard
        let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: size.width, height: size.height), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: increasesContrast
            ? (scheme == .dark ? .accessibilityHighContrastDarkAqua : .accessibilityHighContrastAqua)
            : (scheme == .dark ? .darkAqua : .aqua))
        let page = ZStack(alignment: .topLeading) {
            palette.canvas(for: scheme).ignoresSafeArea()
            view
        }
        .environment(\.colorScheme, scheme)
        .environment(\.rascPalette, palette)
        .rascDrawnFrozenTime(0.78)
        // A real title bar's scroll edge can't be captured offscreen, so its space is reserved the same way.
        let host: NSView = titled
            ? NSHostingView(rootView: page.safeAreaInset(edge: .top, spacing: 0) { Color.clear.frame(height: 32) })
            : NSHostingView(rootView: page.frame(width: size.width, height: size.height))
        host.frame = NSRect(origin: .zero, size: size)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        return window
    }

    private static func capture(_ window: NSWindow, size: CGSize, to url: URL) throws {
        guard let host = window.contentView else { throw CocoaError(.fileWriteUnknown) }
        window.displayIfNeeded()
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else {
            throw CocoaError(.fileWriteUnknown)
        }
        rep.size = size
        host.cacheDisplay(in: host.bounds, to: rep)
        guard let data = rep.representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
        try data.write(to: url)
        window.contentView = nil
        window.close()
    }
}
#endif
