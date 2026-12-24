#if DEBUG
import AppKit
import RascCore
import SwiftUI

/// The meeting window with notes that know when they were written: during the call, and after it.
/// Every name and sentence is invented.
extension UIGallery {
    private typealias Said = (track: MeetingTrack, start: Double, end: Double, text: String)

    private static let portuguese: [Said] = [
        (.others, 612, 618, "Então, sobre o piloto em Recife, a gente fechou com três escolas."),
        (.you, 619, 623, "Boa. E as três começam na mesma semana?"),
        (.others, 624, 634, "Duas começam no dia doze. A terceira pediu para esperar a reforma da biblioteca,"),
        (.others, 634.4, 641, "então ela entra só no fim do mês."),
        (.you, 642, 648, "Certo. Isso muda o que a gente precisa imprimir agora?"),
        (.others, 649, 660, "Muda sim. Dá para imprimir dois terços agora e o resto depois, sem pagar frete duas vezes."),
        (.you, 661, 664, "Perfeito, então faço o pedido menor."),
        (.others, 702, 713, "Outra coisa: o orçamento. O Danilo aprovou quarenta mil, mas pediu para separar o transporte."),
        (.you, 714, 720, "Separar em outra planilha ou só em outra linha?"),
        (.others, 721, 730, "Outra linha já resolve. Ele só quer ver quanto do total é transporte."),
        (.you, 731, 735, "Tranquilo. Mando a versão nova amanhã cedo."),
        (.others, 790, 799, "E quem fica com a visita na quinta? Eu estou em Olinda o dia inteiro."),
        (.you, 800, 804, "Eu vou. Só preciso do contato da diretora."),
        (.others, 805, 812, "Te passo o telefone dela depois da reunião."),
    ]

    private static let english: [Said] = [
        (.others, 95, 103, "The importer still drops rows when a column has a line break in it."),
        (.you, 104, 108, "Is that the same bug as last month?"),
        (.others, 109, 121, "Same symptom, different cause. This one happens before Pandra even sees the file."),
        (.you, 122, 128, "Okay. Can we ship without it and say so in the notes?"),
        (.others, 129, 138, "We can. It affects maybe one file in fifty, and nothing is written when it fails."),
        (.others, 184, 196, "On pricing, the smaller plan stays where it is. The team plan moves to eighteen a month."),
        (.you, 197, 201, "For new customers only?"),
        (.others, 202, 209, "New customers only. Everyone else keeps the old price for a year."),
        (.you, 210, 213, "Good. That is the part people will ask about."),
        (.others, 260, 268, "Last thing, Pandra needs a new owner while Tess is away."),
        (.you, 269, 273, "I can take it until March."),
    ]

    static func renderMoments(to directory: URL) async throws -> Int {
        let suite = "UIGalleryMoments.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suite) else { throw CocoaError(.featureUnsupported) }
        let root = FileManager.default.temporaryDirectory.appending(path: suite)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
        let repository = try NoteRepository(databaseURL: root.appending(path: "gallery.sqlite"))
        var count = 0
        let sizes: [(String, CGSize)] = [
            ("", MeetingWindowController.defaultSize), ("-large", CGSize(width: 1_280, height: 820)),
            ("-small", MeetingWindowController.minimumSize),
        ]
        func draw(_ name: String, _ size: CGSize, after wait: Duration? = nil, _ model: () async throws -> MeetingWindowModel) async throws {
            for scheme in [ColorScheme.light, .dark] {
                let suffix = "\(scheme == .dark ? "dark" : "light")\(increasesContrast ? "-contrast" : "")"
                let view = MeetingView(model: try await model())
                let url = directory.appending(path: "moments-\(name)-\(suffix).png")
                if let wait {
                    try await renderSettled(view, size: size, scheme: scheme, titled: true, after: wait, to: url)
                } else {
                    try render(view, size: size, scheme: scheme, titled: true, to: url)
                }
                count += 1
            }
        }

        // During the call.
        let live = portuguese.map {
            MeetingUITranscriptLine(
                speaker: $0.track == .you ? .you : .others, startMilliseconds: Int($0.start * 1_000),
                endMilliseconds: Int($0.end * 1_000), text: $0.text
            )
        }
        let pasted = "Pauta:\n- piloto\n- orçamento\n"
        func calling(_ notes: String, _ times: [Int: Int64]) -> MeetingWindowModel {
            MeetingWindowModel(session: StubMeetingSessionController(
                defaults: defaults, state: .recording, elapsedSeconds: 824, levels: .init(you: 0.2, others: 0.7),
                transcriptLines: live, permissionStatus: .init(microphone: .granted, systemAudio: .needsPrompt),
                ownNotes: notes, noteTimes: times, speakers: .init(names: [0: "Renata"])
            ), repository: repository, defaults: defaults)
        }
        let during = pasted + "\nterceira escola só no fim do mês, pedir menos caixas\ntransporte em linha separada!\nquinta: eu vou"
        let duringTimes: [Int: Int64] = [4: 645_000, 5: 728_000, 6: 803_000]
        for (suffix, size) in sizes {
            try await draw("call-before-notes\(suffix)", size) { calling("", [:]) }
            try await draw("call\(suffix)", size) { calling(during, duringTimes) }
        }
        try await draw("call-notes-small", MeetingWindowController.minimumSize) {
            let model = calling(during, duringTimes)
            model.showsNotesTab = true
            return model
        }
        try await draw("call-jump", MeetingWindowController.defaultSize, after: .seconds(1)) {
            let model = calling(during, duringTimes)
            model.show(atMs: 645_000)
            return model
        }
        try await draw("call-long", MeetingWindowController.defaultSize) {
            calling("primeira nota\nmais de uma hora depois", [0: 645_000, 1: 4_472_000])
        }

        // After it.
        func meeting(_ title: String, _ said: [Said], _ notes: MeetingNotes, app: String, names: [Int: String]) async throws -> UUID {
            let start = Date(timeIntervalSince1970: 1_766_000_000)
            let id = try await repository.createMeetingNote(startedAt: start, initialText: title, callApp: app).note.id
            for line in said {
                try await repository.appendMeetingSegment(
                    noteID: id, track: line.track, startMs: Int64(line.start * 1_000), endMs: Int64(line.end * 1_000), text: line.text
                )
            }
            for (speaker, name) in names { try await repository.nameMeetingSpeaker(speaker, as: name, noteID: id) }
            _ = try await repository.setMeetingNotes(notes, noteID: id)
            _ = try await repository.finalizeMeeting(noteID: id, endedAt: start.addingTimeInterval((said.last?.end ?? 0) + 40))
            return id
        }
        let recife = try await meeting(
            "Piloto em Recife", portuguese, MeetingNotes(text: during + "\nligar para a gráfica", times: duringTimes),
            app: "Google Meet", names: [0: "Renata"]
        )
        let importer = try await meeting(
            "Importer and pricing", english, MeetingNotes(
                text: "ship without the line break fix, say so in the notes\nteam plan 18, new customers only\nold price for a year\nI own Pandra until March",
                times: [0: 127_000, 1: 200_000, 2: 208_000, 3: 272_000]
            ), app: "Zoom", names: [:]
        )
        let plain = try await meeting("", english, MeetingNotes(), app: "Zoom", names: [:])
        let quiet = try await meeting("Quiet start", english, MeetingNotes(text: "- nobody here yet\n- importer", times: [0: 20_000, 1: 105_000]), app: "Zoom", names: [:])
        func saved(_ id: UUID, find: String = "", _ prepare: (MeetingWindowModel) async -> Void = { _ in }) async -> MeetingWindowModel {
            let model = MeetingWindowModel(
                session: StubMeetingSessionController(defaults: defaults), repository: repository,
                voice: VoiceCapture(preferences: defaults, supported: true, presentWindows: false), defaults: defaults
            )
            await model.open(noteID: id, find: find)
            await prepare(model)
            return model
        }
        for (suffix, size) in sizes {
            try await draw("after-portuguese\(suffix)", size) { await saved(recife) }
            try await draw("after-english\(suffix)", size) { await saved(importer) }
            try await draw("after-transcript\(suffix)", size) { await saved(recife) { $0.showsTranscript = true } }
            try await draw("after-no-notes\(suffix)", size) { await saved(plain) }
            try await draw("find\(suffix)", size) { await saved(importer, find: "pandra") }
        }
        try await draw("after-notes-small", MeetingWindowController.minimumSize) { await saved(recife) { $0.showsNotesTab = true } }
        try await draw("after-silence", MeetingWindowController.defaultSize) { await saved(quiet) }
        for (suffix, size) in [sizes[0], sizes[2]] {
            try await draw("find-in-transcript\(suffix)", size, after: .seconds(1)) { await saved(importer, find: "pandra") { $0.show(atMs: 109_000) } }
        }
        for (suffix, size) in [sizes[0], sizes[2]] {
            for scheme in [ColorScheme.light, .dark] {
                let model = await saved(importer)
                _ = await model.correct("Pandra", to: "Pandora")
                let ending = "\(suffix)-\(scheme == .dark ? "dark" : "light")\(increasesContrast ? "-contrast" : "")"
                try render(MeetingView(model: model), size: size, scheme: scheme, titled: true, to: directory.appending(path: "moments-corrected\(ending).png"))
                await model.undoLastEdit()
                count += 1
            }
        }
        for scheme in [ColorScheme.light, .dark] {
            let ending = "\(scheme == .dark ? "dark" : "light")\(increasesContrast ? "-contrast" : "")"
            try render(
                HStack(alignment: .top) {
                    MeetingCorrectionView(heard: "Pandra", count: 12, onSave: { _ in }, onCancel: {})
                    MeetingCorrectionView(heard: "Pandra", count: 1, onSave: { _ in }, onCancel: {})
                },
                size: CGSize(width: 540, height: 130), scheme: scheme, to: directory.appending(path: "moments-correcting-\(ending).png")
            )
            count += 1
        }
        return count
    }
}
#endif
