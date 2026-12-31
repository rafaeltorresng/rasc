import SwiftUI

/// The downloads of the light model, for Settings: whole, or only the languages the accurate one lacks.
@MainActor
final class VoiceLanguageLibrary: ObservableObject {
    static let shared = VoiceLanguageLibrary()

    struct Download: Equatable {
        let languages: [VoiceLanguage]
        /// For the light model itself, not for one more language.
        let isForLight: Bool
        var downloaded: Int64
        var total: Int64
    }

    typealias Progress = @Sendable (Int64, Int64) -> Void
    struct Files: Sendable {
        var added: @Sendable () -> [VoiceLanguage] = {
            (try? VoiceLanguageFiles.defaultFolder()).map(VoiceLanguageFiles.added) ?? []
        }
        var add: @Sendable ([VoiceLanguage], @escaping Progress) async throws -> Void = {
            try await VoiceLanguageFiles.add($0, in: VoiceLanguageFiles.defaultFolder(), progress: $1)
        }
        var remove: @Sendable (VoiceLanguage) throws -> Void = {
            try VoiceLanguageFiles.remove($0, in: VoiceLanguageFiles.defaultFolder())
        }

        /// For tests and pictures: nothing here, and nothing to download.
        static let none = Files(added: { [] }, add: { _, _ in throw VoiceModelAssets.Issue.missing }, remove: { _ in })
    }

    @Published private(set) var added: [VoiceLanguage] = []
    @Published private(set) var download: Download?
    /// Why the last language was not added, until another try.
    @Published private(set) var problem: String?
    /// Why the light model did not arrive, until another try.
    @Published private(set) var lightProblem: String?
    var onLightReady: @MainActor () -> Void = {}

    private let files: Files
    private var task: Task<Void, Never>?

    init(files: Files = Files()) {
        self.files = files
        refresh()
    }

    var isLightReady: Bool { Self.isLightReady(with: added) }

    /// A language added to the accurate model is not yet the light one, unless it is what this Mac speaks.
    nonisolated static func isLightReady(with added: [VoiceLanguage]) -> Bool {
        !added.isEmpty && (added.contains(where: \.isAlreadyRead) || VoiceLanguage.needed().contains(where: added.contains))
    }

    /// What the light model takes to download on this Mac.
    var lightBytes: Int64 { VoiceLanguageFiles.packedBytes(VoiceLanguage.needed()) }

    /// What removing the light model gives back.
    func lightBytesHere(for reader: VoiceReader) -> Int64 {
        onlyLight(for: reader).reduce(0) { $0 + Int64(VoiceLanguageFiles.pack($1).bytes) }
    }

    func added(for reader: VoiceReader) -> [VoiceLanguage] {
        reader == .light ? added : added.filter { !$0.isAlreadyRead }
    }

    func available(for reader: VoiceReader) -> [VoiceLanguage] {
        Self.sorted(VoiceLanguage.allCases.filter { !added.contains($0) && (reader == .light || !$0.isAlreadyRead) })
    }

    /// The light model is never left without a language.
    func canRemove(_ language: VoiceLanguage, for reader: VoiceReader) -> Bool {
        reader == .recommended || Self.isLightReady(with: added.filter { $0 != language })
    }

    func refresh() {
        added = Self.sorted(files.added())
    }

    func addForLight() {
        guard !isLightReady else { return }
        add(VoiceLanguage.needed(), isForLight: true)
    }

    func add(_ language: VoiceLanguage) {
        guard !added.contains(language) else { return }
        add([language], isForLight: false)
    }

    private func add(_ languages: [VoiceLanguage], isForLight: Bool) {
        guard download == nil else { return }
        problem = nil
        lightProblem = nil
        download = Download(languages: languages, isForLight: isForLight, downloaded: 0,
                            total: isForLight ? lightBytes : languages.reduce(0) { $0 + Int64(VoiceLanguageFiles.pack($1).packedBytes) })
        let files = self.files
        task = Task { [weak self] in
            var failure: Error?
            do {
                try await files.add(languages) { downloaded, total in
                    Task { @MainActor in
                        guard self?.download?.languages == languages else { return }
                        self?.download?.downloaded = downloaded
                        self?.download?.total = total
                    }
                }
            } catch {
                failure = error
            }
            guard !Task.isCancelled, let self else { return }
            let wasReady = self.isLightReady
            self.refresh()
            if let failure {
                let message = Self.message(failure, name: isForLight ? nil : languages.first?.name)
                if isForLight { self.lightProblem = message } else { self.problem = message }
            }
            self.task = nil
            self.download = nil
            if !wasReady, self.isLightReady { self.onLightReady() }
        }
    }

    func cancel() {
        task?.cancel()
        task = nil
        download = nil
        lightProblem = nil
        refresh()
    }

    func remove(_ language: VoiceLanguage) {
        do {
            try files.remove(language)
            problem = nil
        } catch {
            problem = String(localized: "\(language.name) couldn’t be removed. Try again.")
        }
        refresh()
    }

    /// What only the light model uses. Languages added to the accurate one stay, unless `reader` is the light one.
    func onlyLight(for reader: VoiceReader) -> [VoiceLanguage] {
        reader == .light ? added : added.filter(\.isAlreadyRead)
    }

    func removeLight(for reader: VoiceReader) {
        for language in onlyLight(for: reader) { try? files.remove(language) }
        refresh()
    }

    private static func sorted(_ languages: [VoiceLanguage]) -> [VoiceLanguage] {
        languages.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private static func message(_ error: Error, name: String?) -> String {
        if case .space(let needed) = VoiceModelProblem(downloadError: error) { return VoiceModelProblem.space(needed: needed).message }
        guard let name else { return String(localized: "The light model didn’t finish downloading. Check your connection and try again.") }
        return String(localized: "\(name) didn’t finish downloading. Check your connection and try again.")
    }
}

struct VoiceLanguagesSection: View {
    var reader: VoiceReader = .recommended
    @ObservedObject var library: VoiceLanguageLibrary = .shared

    var body: some View {
        let added = library.added(for: reader)
        SettingsSectionCard(
            title: String(localized: "Languages"),
            footer: library.problem ?? (added.isEmpty ? nil
                : String(localized: "Rasc notices which language you’re speaking. Use one language per recording."))
        ) {
            EmptyView()
        } content: {
            SettingsRow(
                title: String(localized: "Add a language"),
                subtitle: reader == .light
                    ? String(localized: "The light model understands the languages below.")
                    : String(localized: "Rasc already understands English, Spanish, Portuguese and 22 other European languages.")
            ) {
                Menu("Add") {
                    ForEach(library.available(for: reader)) { language in
                        Button(language.name) { library.add(language) }
                    }
                }
                .fixedSize()
                .disabled(library.download != nil || library.available(for: reader).isEmpty)
                .accessibilityLabel("Add a language")
            }

            if let download = library.download, !download.isForLight, let language = download.languages.first {
                SettingsRowDivider()
                SettingsRow(
                    title: language.name,
                    subtitle: VoiceModelSize.progress(download.downloaded, of: download.total)
                ) {
                    Button("Cancel") { library.cancel() }
                        .buttonStyle(SettingsPillButtonStyle())
                }
            }

            ForEach(added) { language in
                SettingsRowDivider()
                SettingsRow(
                    title: language.name,
                    subtitle: VoiceModelSize.text(Int64(VoiceLanguageFiles.pack(language).bytes))
                ) {
                    if library.canRemove(language, for: reader) {
                        Button("Remove") { library.remove(language) }
                            .buttonStyle(SettingsPillButtonStyle())
                            .accessibilityLabel("Remove \(language.name)")
                    }
                }
            }
        }
        .onAppear { library.refresh() }
    }
}
