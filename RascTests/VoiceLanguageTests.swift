import Foundation
import Testing
@testable import Rasc

struct VoiceLanguageTests {
    private static let audio = VoiceAudio(
        samples: [Float](repeating: 0.1, count: 32_000), rate: 16_000, peak: 0.1, activitySeconds: 2)
    private static let sure = VoiceReading("Bom dia", words: [.init(text: "Bom", confidence: 0.98), .init(text: "dia", confidence: 0.96)])
    private static let unsure = VoiceReading("Uh nehi", words: [.init(text: "Uh", confidence: 0.4), .init(text: "nehi", confidence: 0.5)])

    private func reading(
        added: [VoiceLanguage] = [.hindi], code: String = "hi", likelihood: Float = 0.9, text: String? = "नमस्ते"
    ) -> VoiceLanguageReading {
        VoiceLanguageReading(added: { added }, detect: { _, _ in (code, likelihood) }, read: { _, _, _ in text })
    }

    @Test func anAddedLanguageReplacesWhatTheSpeechModelMadeOfIt() async {
        #expect(await reading().reading(Self.unsure, of: Self.audio).text == "नमस्ते")
    }

    @Test func aLanguageTheSpeechModelReadsKeepsItsWords() async {
        #expect(await reading(code: "pt").reading(Self.sure, of: Self.audio) == Self.sure)
    }

    @Test func withoutAnAddedLanguageNothingIsAsked() async {
        let asked = VoiceLanguageReading(
            added: { [] },
            detect: { _, _ in Issue.record("asked for the language"); return nil },
            read: { _, _, _ in Issue.record("read again"); return nil })
        #expect(await asked.reading(Self.sure, of: Self.audio) == Self.sure)
        // The light model's languages are the accurate one's already.
        var light = asked
        light.added = { [.englishSpanishItalianPortuguese] }
        #expect(await light.reading(Self.sure, of: Self.audio) == Self.sure)
    }

    /// The helper ended, stopped answering, or read nothing.
    @Test(arguments: [nil, "", " … "] as [String?]) func whenTheOtherReadingFailsTheWordsAreKept(text: String?) async {
        #expect(await reading(text: text).reading(Self.unsure, of: Self.audio) == Self.unsure)
        let silent = VoiceLanguageReading(added: { [.hindi] }, detect: { _, _ in nil }, read: { _, _, _ in "नमस्ते" })
        #expect(await silent.reading(Self.unsure, of: Self.audio) == Self.unsure)
    }

    @Test func aDoubtfulGuessNeedsDoubtfulWords() {
        #expect(VoiceLanguage.isSpoken(likelihood: 0.6, confidence: 0.99))
        #expect(VoiceLanguage.isSpoken(likelihood: 0.4, confidence: 0.69))
        #expect(VoiceLanguage.isSpoken(likelihood: 0.4, confidence: nil))
        #expect(!VoiceLanguage.isSpoken(likelihood: 0.59, confidence: 0.7))
    }

    @Test func onlyThreeDownloadsAreForTheLightModelAlone() {
        #expect(VoiceLanguage.alreadyRead.split(separator: ",").count == 25)
        #expect(VoiceLanguage.allCases.filter(\.isAlreadyRead)
            == [.englishRussianUkrainian, .englishSpanishItalianPortuguese, .frenchGerman])
        #expect(VoiceLanguage.allCases.filter { !$0.isAlreadyRead }.allSatisfy { $0.codes.count == 1 })
    }

    /// The fewest downloads that read the languages of the Mac.
    @Test(arguments: [
        (["pt-BR"], [.englishSpanishItalianPortuguese]),
        (["en-US"], [.englishRussianUkrainian]),
        (["en-US", "pt-BR"], [.englishSpanishItalianPortuguese]),
        (["uk-UA", "en-US"], [.englishRussianUkrainian]),
        (["de-DE", "ja-JP"], [.frenchGerman, .japanese]),
        (["zh-Hans-CN", "zh-Hant-TW"], [.chinese]),
        (["pl-PL"], [.englishRussianUkrainian]),
        ([], [.englishRussianUkrainian])
    ] as [([String], [VoiceLanguage])]) func theLightModelComesWithTheLanguagesOfTheMac(preferred: [String], needed: [VoiceLanguage]) {
        #expect(VoiceLanguage.needed(for: preferred) == needed)
    }

    @Test func aLanguageTheLightModelLacksIsNamed() {
        #expect(VoiceLanguage.notRead(["pl-PL", "en-US"]) != nil)
        #expect(VoiceLanguage.notRead(["pt-BR"]) == nil)
        #expect(VoiceLanguage.notRead([]) == nil)
    }

    /// A short phrase in Portuguese is easily taken for Spanish.
    @Test func aDoubtfulLanguageGivesWayToOneOfTheMac() async throws {
        func found(_ code: String, _ likelihood: Float, preferred: [String]) async throws -> String? {
            let reading = VoiceLanguageReading(
                added: { [.englishSpanishItalianPortuguese] },
                detect: { _, codes in codes.contains(code) ? (code, likelihood) : (codes[0], 0.9) },
                read: { _, _, _ in nil })
            return try await reading.lightLanguage(of: [0.1], preferred: preferred)?.code
        }
        #expect(try await found("es", 0.5, preferred: ["pt", "en"]) == "pt")
        #expect(try await found("es", 0.6, preferred: ["pt", "en"]) == "es")
        #expect(try await found("en", 0.5, preferred: ["pt", "en"]) == "en")
        #expect(try await found("es", 0.5, preferred: ["ja"]) == "es")
    }

    /// Someone who thinks for a minute before speaking, in half minutes of sound: what each one says.
    @Test func theLanguageIsLookedForWhereThePersonSpeaks() async throws {
        func found(_ parts: [(String, Float)?]) async throws -> String? {
            let reading = VoiceLanguageReading(
                added: { [.englishSpanishItalianPortuguese] },
                detect: { samples, _ in parts[Int(samples[0])] },
                read: { _, _, _ in nil })
            let samples = parts.indices.flatMap { [Float](repeating: Float($0), count: VoiceLanguageReading.window) }
            return try await reading.lightLanguage(of: samples, preferred: [])?.code
        }
        #expect(try await found([nil, nil, ("es", 0.9)]) == "es")
        #expect(try await found([("it", 0.4), ("es", 0.9)]) == "es")
        #expect(try await found([("it", 0.4), nil]) == "it")
        #expect(try await found([("it", 0.4), nil, ("es", 0.9)]) == "es")
        #expect(try await found([nil, nil]) == nil)
    }

    /// A helper that ended is not someone who said nothing: the first language of the Mac would be a guess.
    @Test func aHelperThatCannotTellIsAFailure() async {
        let reading = VoiceLanguageReading(
            added: { [.englishSpanishItalianPortuguese] }, detect: { _, _ in throw URLError(.unknown) }, read: { _, _, _ in nil })
        await #expect(throws: URLError.self) { try await reading.lightLanguage(of: [0.1]) }
    }

    /// gzip of "Rasc", as `gzip -n` writes it.
    private static let packed = Data([0x1f, 0x8b, 8, 0, 0, 0, 0, 0, 0, 3, 0x0b, 0x4a, 0x2c, 0x4e, 0x06, 0,
                                      0xf5, 0xa3, 0xfc, 0xd9, 4, 0, 0, 0])

    @Test func onlyThePinnedFileIsInstalled() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "VoiceLanguageTests-\(UUID())")
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(try VoiceLanguageFiles.unpacked(Self.packed) == Data("Rasc".utf8))
        // Some of the files carry their name after the header.
        var named = Self.packed
        named[3] = 8
        named.insert(contentsOf: Data("ja.tzf\0".utf8), at: 10)
        #expect(try VoiceLanguageFiles.unpacked(named) == Data("Rasc".utf8))
        #expect(throws: VoiceModelAssets.Issue.self) {
            try VoiceLanguageFiles.install(VoiceLanguageFiles.detector, from: Self.packed, in: folder)
        }
        #expect(!FileManager.default.fileExists(atPath: folder.path))
    }

    @Test func aLanguageIsAddedOnlyWithEverythingItNeeds() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "VoiceLanguageTests-\(UUID())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        // Files of the right size that take no space.
        func place(_ file: VoiceLanguageFiles.File) throws {
            let url = folder.appending(path: file.name)
            FileManager.default.createFile(atPath: url.path, contents: nil)
            let handle = try FileHandle(forWritingTo: url)
            try handle.truncate(atOffset: UInt64(file.bytes))
            try handle.close()
        }
        try place(VoiceLanguageFiles.pack(.korean))
        try place(VoiceLanguageFiles.detector)
        #expect(VoiceLanguageFiles.added(in: folder).isEmpty)
        #expect(VoiceLanguageFiles.missing(for: [.korean], in: folder) == [VoiceLanguageFiles.activity])
        try place(VoiceLanguageFiles.activity)
        #expect(VoiceLanguageFiles.added(in: folder) == [.korean])
        try place(VoiceLanguageFiles.pack(.thai))
        try VoiceLanguageFiles.remove(.korean, in: folder)
        #expect(VoiceLanguageFiles.added(in: folder) == [.thai])
        try VoiceLanguageFiles.remove(.thai, in: folder)
        #expect(!FileManager.default.fileExists(atPath: folder.path))
    }

    /// Portuguese speech would be written as Japanese.
    @Test func oneAddedLanguageIsNotTheLightModel() {
        #expect(!VoiceLanguageLibrary.isLightReady(with: [.japanese], preferred: ["pt-BR", "ja-JP"]))
        #expect(VoiceLanguageLibrary.isLightReady(with: [.japanese], preferred: ["ja-JP", "pt-BR"]))
        #expect(VoiceLanguageLibrary.isLightReady(with: [.frenchGerman], preferred: ["pt-BR"]))
        #expect(!VoiceLanguageLibrary.isLightReady(with: [], preferred: ["pt-BR"]))
    }

    /// The download counts on the files all languages share, and removing the last language takes them away.
    @MainActor @Test func nothingIsRemovedDuringADownload() async throws {
        let removals = Attempts()
        let library = VoiceLanguageLibrary(files: .init(
            added: { [.japanese] },
            add: { _, _ in try await Task.sleep(for: .seconds(3_600)) },
            remove: { _ in _ = removals.next() }))
        library.add(.korean)
        library.remove(.japanese)
        library.removeLight(keepingAdded: false)
        #expect(removals.count == 0)
        library.cancel()
        library.remove(.japanese)
        #expect(removals.count == 1)
    }

    @MainActor @Test func aFailedDownloadSaysSoAndCanBeTriedAgain() async throws {
        let attempts = Attempts()
        let library = VoiceLanguageLibrary(files: .init(
            added: { attempts.count > 1 ? [.japanese] : [] },
            add: { _, _ in if attempts.next() == 1 { throw URLError(.networkConnectionLost) } },
            remove: { _ in }))
        library.add(.japanese)
        try await waitUntil { library.download == nil }
        #expect(library.problem != nil)
        #expect(library.added.isEmpty)
        library.add(.japanese)
        try await waitUntil { library.download == nil }
        #expect(library.problem == nil)
        #expect(library.added == [.japanese])
    }

    @MainActor private func waitUntil(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(30)
        while !condition() {
            try #require(ContinuousClock.now < deadline)
            try await Task.sleep(for: .milliseconds(5))
        }
    }
}

private final class Attempts: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0
    var count: Int { lock.withLock { value } }
    func next() -> Int { lock.withLock { value += 1; return value } }
}
