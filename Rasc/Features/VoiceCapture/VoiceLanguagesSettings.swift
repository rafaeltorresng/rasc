import SwiftUI

/// The added languages, for Settings.
@MainActor
final class VoiceLanguageLibrary: ObservableObject {
    static let shared = VoiceLanguageLibrary()

    struct Download: Equatable {
        let language: VoiceLanguage
        var downloaded: Int64
        var total: Int64
    }

    typealias Progress = @Sendable (Int64, Int64) -> Void
    struct Files: Sendable {
        var added: @Sendable () -> [VoiceLanguage] = {
            (try? VoiceLanguageFiles.defaultFolder()).map(VoiceLanguageFiles.added) ?? []
        }
        var add: @Sendable (VoiceLanguage, @escaping Progress) async throws -> Void = {
            try await VoiceLanguageFiles.add($0, in: VoiceLanguageFiles.defaultFolder(), progress: $1)
        }
        var remove: @Sendable (VoiceLanguage) throws -> Void = {
            try VoiceLanguageFiles.remove($0, in: VoiceLanguageFiles.defaultFolder())
        }
    }

    @Published private(set) var added: [VoiceLanguage] = []
    @Published private(set) var download: Download?
    /// Why the last language was not added, until another try.
    @Published private(set) var problem: String?

    private let files: Files
    private var task: Task<Void, Never>?

    init(files: Files = Files()) {
        self.files = files
        refresh()
    }

    var available: [VoiceLanguage] {
        VoiceLanguage.allCases.filter { !added.contains($0) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    func refresh() {
        added = files.added().sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    func add(_ language: VoiceLanguage) {
        guard download == nil, !added.contains(language) else { return }
        problem = nil
        download = Download(language: language, downloaded: 0, total: Int64(VoiceLanguageFiles.pack(language).packedBytes))
        let files = self.files
        task = Task { [weak self] in
            do {
                try await files.add(language) { downloaded, total in
                    Task { @MainActor in
                        guard self?.download?.language == language else { return }
                        self?.download = Download(language: language, downloaded: downloaded, total: total)
                    }
                }
            } catch {
                if !Task.isCancelled { self?.problem = Self.message(error, language: language) }
            }
            guard !Task.isCancelled else { return }
            self?.task = nil
            self?.download = nil
            self?.refresh()
        }
    }

    func cancel() {
        task?.cancel()
        task = nil
        download = nil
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

    private static func message(_ error: Error, language: VoiceLanguage) -> String {
        if case .space(let needed) = VoiceModelProblem(downloadError: error) { return VoiceModelProblem.space(needed: needed).message }
        return String(localized: "\(language.name) didn’t finish downloading. Check your connection and try again.")
    }
}

struct VoiceLanguagesSection: View {
    @ObservedObject var library: VoiceLanguageLibrary = .shared

    var body: some View {
        SettingsSectionCard(
            title: String(localized: "Languages"),
            footer: library.problem ?? (library.added.isEmpty ? nil
                : String(localized: "Rasc notices which language you’re speaking. Use one language per recording."))
        ) {
            EmptyView()
        } content: {
            SettingsRow(
                title: String(localized: "Add a language"),
                subtitle: String(localized: "Rasc already understands English, Spanish, Portuguese and 22 other European languages.")
            ) {
                Menu("Add") {
                    ForEach(library.available) { language in
                        Button(language.name) { library.add(language) }
                    }
                }
                .fixedSize()
                .disabled(library.download != nil || library.available.isEmpty)
                .accessibilityLabel("Add a language")
            }

            if let download = library.download {
                SettingsRowDivider()
                SettingsRow(
                    title: download.language.name,
                    subtitle: VoiceModelSize.progress(download.downloaded, of: download.total)
                ) {
                    Button("Cancel") { library.cancel() }
                        .buttonStyle(SettingsPillButtonStyle())
                }
            }

            ForEach(library.added) { language in
                SettingsRowDivider()
                SettingsRow(
                    title: language.name,
                    subtitle: VoiceModelSize.text(Int64(VoiceLanguageFiles.pack(language).bytes))
                ) {
                    Button("Remove") { library.remove(language) }
                        .buttonStyle(SettingsPillButtonStyle())
                        .accessibilityLabel("Remove \(language.name)")
                }
            }
        }
        .onAppear { library.refresh() }
    }
}
