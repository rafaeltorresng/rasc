import Foundation
import GRDB
import Testing
@testable import Rasc
@testable import RascCore

/// Guard cases ported from the Round 6 bench (`Experiments/VoiceCapture/Round6`).
struct VoiceGlossaryTests {
    /// Deterministic stand-in for the system spelling dictionaries.
    private static let dictionary: Set<String> = [
        "a", "about", "after", "amanhã", "and", "are", "at", "bar", "beer", "before", "call", "check", "com",
        "da", "dave", "data", "de", "do", "dog", "e", "em", "engine", "for", "form", "from", "hoje", "i", "in",
        "is", "it", "like", "make", "me", "migrate", "migrar", "models", "na", "neural", "no", "not", "o",
        "on", "open", "para", "pelo", "precisamos", "pull", "query", "reunião", "review", "runs", "send",
        "the", "then", "there", "this", "to", "uses", "vamos", "we", "when", "with", "with", "you", "abre",
        "às", "oito", "falei", "sobre", "pagar", "usar", "um", "uma", "deploy", "tomorrow", "team", "plan",
        "think", "let", "file", "fast", "api", "base", "super", "write", "pay", "linear", "need", "will", "meet",
    ]

    /// The Round 6 core terms plus the ordinary-word distractors that caused v1 false insertions.
    private static let words: [VoiceCustomWord] = [
        word("Pydantic"), word("FastAPI"), word("Datadog"), word("Zelle"), word("Django"), word("Dockerfile"),
        word("Alembic"), word("Tailwind"), word("Okafor", alias: "O'Caffer"), word("ILIKE"), word("Nginx"),
        word("Bear"), word("Notion"), word("Terraform"), word("Davi"), word("Linear"),
    ]

    private static func word(_ term: String, alias: String? = nil) -> VoiceCustomWord {
        VoiceCustomWord(id: UUID(), term: term, alias: alias, createdAt: Date())
    }

    private func corrected(_ text: String, words: [VoiceCustomWord] = Self.words) -> String {
        VoiceGlossary(words: words).correct(text) { Self.dictionary.contains($0) }
    }

    @Test(arguments: [
        ("We validate it with Pyndanic models.", "We validate it with Pydantic models."),
        ("The FAST API service runs.", "The FastAPI service runs."),
        ("Check the data dog dashboard.", "Check the Datadog dashboard."),
        ("I can pay you with Zell.", "I can pay you with Zelle."),
        ("Migrate to Dejango then.", "Migrate to Django then."),
        ("Write the Docker file.", "Write the Dockerfile."),
        ("Run alumbic before the deploy.", "Run Alembic before the deploy."),
        ("It uses Telwind classes.", "It uses Tailwind classes."),
        ("Call O'Caffer tomorrow.", "Call Okafor tomorrow."),
        ("The query uses ILIK.", "The query uses ILIKE."),
    ])
    func repairsMisheardTerms(input: String, expected: String) {
        #expect(corrected(input) == expected)
    }

    @Test(arguments: [
        "I like the plan.",
        "The Neural Engine runs it.",
        "Meet me at the bar after.",
        "A beer with the team.",
        "Not when the team is there.",
        "Is there a form for this?",
        "Dave will send it.",
        "We need a linear plan.",
        "Let me think about the plan for tomorrow and send it to the team.",
    ])
    func leavesOrdinaryWordsAlone(input: String) {
        #expect(corrected(input) == input)
    }

    @Test(arguments: [
        ("Precisamos migrar para o data dog amanhã.", "Precisamos migrar para o Datadog amanhã."),
        ("Vamos pagar pelo Zell hoje.", "Vamos pagar pelo Zelle hoje."),
        ("Falei com o O'Caffer sobre o deploy.", "Falei com o Okafor sobre o deploy."),
        ("O bar abre às oito.", "O bar abre às oito."),
        ("Vamos usar um form na reunião.", "Vamos usar um form na reunião."),
    ])
    func correctsPortugueseTranscriptsConservatively(input: String, expected: String) {
        #expect(corrected(input) == expected)
    }

    @Test func preservesPunctuationPossessivesAndSurroundingCase() {
        #expect(corrected("we shipped fastapi, then pyndanic!") == "we shipped FastAPI, then Pydantic!")
        #expect(corrected("O'Caffer's review is in.") == "Okafor's review is in.")
        #expect(corrected("“Pyndanic” (v2)\nThen data dog.") == "“Pydantic” (v2)\nThen Datadog.")
        // Never joins words across punctuation.
        #expect(corrected("Check the data, dog walkers.") == "Check the data, dog walkers.")
        // Already spelled the user's way.
        #expect(corrected("Pydantic and FastAPI.") == "Pydantic and FastAPI.")
    }

    @Test func capitalizedDictionaryWordKeepsItsCase() {
        let glossary = VoiceGlossary(words: [Self.word("merge"), Self.word("HEAD"), Self.word("main")])
        let dictionary: (String) -> Bool = {
            ["merge", "head", "main", "the", "piles", "of", "line", "street", "is", "closed"].contains($0)
        }
        #expect(glossary.correct("Merge the piles.", isDictionaryWord: dictionary) == "Merge the piles.")
        #expect(glossary.correct("Head of the line.", isDictionaryWord: dictionary) == "Head of the line.")
        #expect(glossary.correct("Main Street is closed.", isDictionaryWord: dictionary) == "Main Street is closed.")
    }

    @Test func emptyListChangesNothing() {
        let glossary = VoiceGlossary(words: [])
        #expect(glossary.isEmpty)
        let text = "We validate it with Pyndanic models,  and   data dog."
        #expect(glossary.correct(text) { _ in Issue.record("Dictionary consulted"); return false } == text)
    }

    @Test func realSpellingDictionaryKeepsOrdinaryTextAndFixesTerms() async {
        let words = Self.words
        let check: @MainActor (String) -> String = { text in
            VoiceGlossary(words: words).correct(text, isDictionaryWord: VoiceGlossary.dictionaryLookup(for: text))
        }
        for sentence in [
            "The Neural Engine runs it.",
            "Meet me at the bar after a beer.",
            "Let me think about the plan for tomorrow and send it to the team.",
            "Não sei se o bar abre amanhã.",
        ] {
            #expect(await check(sentence) == sentence)
        }
        #expect(await check("We validate it with Pyndanic models.") == "We validate it with Pydantic models.")
    }

    @Test func hundredTermsOnALongTranscriptStayFast() {
        var words = Self.words
        for index in 0..<(100 - words.count) {
            words.append(Self.word("Product\(index)name", alias: index.isMultiple(of: 3) ? "prod \(index) nem" : nil))
        }
        let sentence = "We validate it with Pyndanic models and check the data dog dashboard before the deploy, then I like the plan. "
        let transcript = String(repeating: sentence, count: 40)
        let glossary = VoiceGlossary(words: words)
        let clock = ContinuousClock()
        var output = ""
        // Other suites run at the same time, so one reading can be mostly waiting.
        var elapsed = Duration.seconds(60)
        for _ in 0..<3 where elapsed >= .seconds(5) {
            elapsed = min(elapsed, clock.measure {
                output = glossary.correct(transcript) { Self.dictionary.contains($0) }
            })
        }
        #expect(output.components(separatedBy: "Pydantic").count == 41)
        #expect(output.components(separatedBy: "I like the plan").count == 41)
        // About 12 ms optimized; the generous bound covers unoptimized test builds on slower Macs.
        #expect(elapsed < .seconds(5),"Correcting \(transcript.split(separator: " ").count) words took \(elapsed)")
    }

    @Test func aSoundsLikeThatIsARealWordApplies() {
        let claude = [Self.word("Claude", alias: "cloud")]
        let dictionary: (String) -> Bool = { ["ask", "cloud", "clouds", "to", "review", "claude"].contains($0) }
        let glossary = VoiceGlossary(words: claude)
        #expect(glossary.correct("Ask cloud to review.", isDictionaryWord: dictionary) == "Ask Claude to review.")
        #expect(glossary.correct("Cloud, review.", isDictionaryWord: dictionary) == "Claude, review.")
        // Only the word typed: not a near one, and the term's own casing guard stays.
        #expect(glossary.correct("Ask clouds.", isDictionaryWord: dictionary) == "Ask clouds.")
        let merge = VoiceGlossary(words: [Self.word("merge", alias: "murge")])
        #expect(merge.correct("Merge it.") { ["merge", "it"].contains($0) } == "Merge it.")
    }

    @Test func possessivesOfMisheardTermsAreCorrected() async {
        let words = [Self.word("Kleiton"), Self.word("Pydantic")]
        let check: @MainActor (String) -> String = { text in
            VoiceGlossary(words: words).correct(text, isDictionaryWord: VoiceGlossary.dictionaryLookup(for: text))
        }
        #expect(await check("Cleiton's branch is broken.") == "Kleiton's branch is broken.")
        #expect(await check("Read Pyndanic’s docs.") == "Read Pydantic’s docs.")
        // An ordinary word stays ordinary with or without its ending.
        let isDictionary = await VoiceGlossary.dictionaryLookup(for: "The team's plan.")
        #expect(isDictionary("team"))
    }

    @Test(arguments: [
        ("Os datadogs da vida.", "Os Datadogs da vida."),
        ("Two data dogs.", "Two Datadogs."),
        ("Write the Docker files.", "Write the Dockerfiles."),
        ("Check the data dog dashboard.", "Check the Datadog dashboard."),
        // A dictionary word keeps its own spelling.
        ("We need bears.", "We need bears."),
    ])
    func pluralsKeepTheirEnding(input: String, expected: String) {
        let glossary = VoiceGlossary(words: Self.words)
        #expect(glossary.correct(input) { Self.dictionary.union(["bears"]).contains($0) } == expected)
    }

    @Test func ordinaryWordsAreNotJoinedIntoAPlural() {
        let glossary = VoiceGlossary(words: [Self.word("Deno")])
        #expect(glossary.correct("antes de nos reunirmos") { _ in true } == "antes de nos reunirmos")
    }

    @Test func namesThatDifferByAFinalVowelStayApart() {
        for (heard, saved) in [
            ("Rafaela", "Rafael"), ("Daniela", "Daniel"), ("Fernanda", "Fernando"),
            ("Gabriela", "Gabriel"), ("Adriana", "Adriano"), ("Andre", "Andrea"), ("Luciano", "Luciana"),
        ] {
            let text = "Hoje a \(heard) falou."
            #expect(corrected(text, words: [Self.word(saved)]) == text)
        }
        #expect(corrected("Hoje o Cleiton falou.", words: [Self.word("Kleiton")]) == "Hoje o Kleiton falou.")
        #expect(corrected("Hoje a Rafaela falou.", words: [Self.word("Rafael", alias: "Rafaela")]) == "Hoje a Rafael falou.")
    }

    // MARK: - Names and doubt

    /// Found by running 2,200 place and first names through the Round 6 list.
    @Test func realNamesAndPlacesAreNotCustomWords() async {
        let words = ["Tailwind", "Marcus", "Austin", "Dagny", "Prisma", "Bruna", "Chidi", "Priya", "Tomas"].map { Self.word($0) }
        let check: @MainActor (String) -> String = { text in
            VoiceGlossary(words: words).correct(text, isDictionaryWord: VoiceGlossary.dictionaryLookup(for: text))
        }
        for sentence in [
            "Fui para Tailândia.", "Fui para Marrocos.", "I went to Thailand.", "Ask Justin about it.", "Danny is here.",
            "Fui para Samoa.", "Fui para Brunei.", "Fui para Irã.",
            "Marruecos y Tailandia están lejos.",
        ] {
            #expect(await check(sentence) == sentence)
        }
        // The same name in another spelling is still the person on the list, and an unknown word a misheard term.
        #expect(await check("Ask Thomas about it.") == "Ask Tomas about it.")
        #expect(await check("It uses Telwind classes.") == "It uses Tailwind classes.")
    }

    @Test func aLooseMatchNeedsAWordTheModelDoubted() async {
        let words = ["Joaquim", "Tailwind", "Marcus", "Austin", "Weverton"].map { Self.word($0) }
        let check: @MainActor (String, Float) -> String = { text, confidence in
            let heard = text.split(separator: " ").map { VoiceReading.Word(text: String($0), confidence: confidence) }
            return VoiceGlossary(words: words).correct(text, heard: heard, isDictionaryWord: VoiceGlossary.dictionaryLookup(for: text))
        }
        #expect(await check("Shoakim asked about it.", 0.4) == "Joaquim asked about it.")
        #expect(await check("Shoakim asked about it.", 0.95) == "Shoakim asked about it.")
        // Neither a doubtful ordinary word nor a doubtful name gives way to something loosely alike.
        for sentence in ["Fui para Tailândia.", "Fui para Marrocos.", "Ask Justin about it."] {
            #expect(await check(sentence, 0.4) == sentence)
        }
        #expect(await check("O Everton aprovou.", 0.4) == "O Weverton aprovou.")
        #expect(await check("O Everton aprovou.", 0.95) == "O Everton aprovou.")
        #expect(await check("Fui de tailleur, amanhã volto.", 0.4) == "Fui de tailleur, amanhã volto.")
    }

    @Test func confidenceFollowsItsWordThroughTheCleanup() {
        let glossary = VoiceGlossary(words: [Self.word("Joaquim")])
        let heard = [("Uh,", 0.2), ("I", 0.9), ("I", 0.9), ("asked", 0.9), ("Shoakim.", 0.3), ("Shoakim", 0.95), ("left.", 0.9)]
            .map { VoiceReading.Word(text: $0.0, confidence: Float($0.1)) }
        let cleaned = VoiceTranscriptSanitizer.clean("Uh, I I asked Shoakim. Shoakim left.")
        #expect(cleaned == "I asked Shoakim. Shoakim left.")
        let known: Set<String> = ["i", "asked", "left"]
        #expect(glossary.correct(cleaned, heard: heard) { known.contains($0) } == "I asked Joaquim. Shoakim left.")
        // Without confidence nothing counts as doubtful.
        #expect(glossary.correct(cleaned) { known.contains($0) } == cleaned)
    }

    @Test func aSoundsLikeAppliesHoweverSureTheModelWas() {
        let glossary = VoiceGlossary(words: [Self.word("Joule", alias: "jewel")])
        for confidence: Float in [0.2, 1] {
            #expect(glossary.correct("Ask jewel.", heard: [.init(text: "Ask", confidence: 1), .init(text: "jewel.", confidence: confidence)]) { _ in true }
                == "Ask Joule.")
        }
    }

    @Test func prepositionsAreNotPartOfATerm() {
        let glossary = VoiceGlossary(words: [Self.word("Prisma")], builtIn: [Self.word("commit"), Self.word("Vercel")])
        for sentence in ["Fui para Samoa.", "Falei com Mitch.", "Fui com it."] {
            #expect(glossary.correct(sentence) { ["fui", "para", "falei", "com", "it"].contains($0) } == sentence)
        }
    }

    @Test func anEverydaySoundsLikeIsAnnounced() async {
        #expect(await VoiceCustomWord.everydayWordNote(alias: " jewel ", term: "Joule") == "“jewel” is an everyday word. Every use of it will change.")
        for (alias, term) in [("", "Joule"), ("jool", "Joule"), ("jewel", "Jewel"), ("get hub", "GitHub"), ("j", "Jay")] {
            #expect(await VoiceCustomWord.everydayWordNote(alias: alias, term: term) == nil)
        }
    }

    // MARK: - Pasted lists

    private static func listed(_ text: String) -> [String] {
        VoiceCustomWordList(text).entries.map { $0.alias.isEmpty ? $0.term : "\($0.alias) → \($0.term)" }
    }

    @Test func anExportWithTwoColumnsTeachesHowTheWordsSound() {
        #expect(Self.listed("Whisper Flow,Wispr Flow\n\"O'Caffer\",\"Okafor\"\nk8s,Kubernetes\n") == ["Whisper Flow → Wispr Flow", "O'Caffer → Okafor", "k8s → Kubernetes"])
        // Spreadsheets paste tabs; a header names the columns; a line may hold a word alone.
        #expect(Self.listed("wrong\tright\nbtw\tby the way\nZelle") == ["btw → by the way", "Zelle"])
        #expect(Self.listed("Smith and Suns,\"Smith, Sons\"\nOcafor,Okafor") == ["Smith and Suns → Smith, Sons", "Ocafor → Okafor"])
    }

    @Test func aPlainListStaysAList() {
        #expect(Self.listed("Github, Zelle") == ["Github", "Zelle"])
        #expect(Self.listed("Okafor, Zelle\nTailwind, Nginx") == ["Okafor", "Zelle", "Tailwind", "Nginx"])
        #expect(Self.listed("Daniel, Daniela\nBruno, Bruna") == ["Daniel", "Daniela", "Bruno", "Bruna"])
        #expect(Self.listed("C, C++, C#") == ["C", "C++", "C#"])
        #expect(Self.listed("GitHub, GitLab") == ["GitHub", "GitLab"])
        #expect(!VoiceCustomWordList("Okafor, Zelle\nTailwind, Nginx").isPaired)
    }

    @Test func aMisspellingInAnUnclearTableIsLeftOut() {
        let list = VoiceCustomWordList("Ana, Pedro\nOcafor, Okafor\nLoggi, Omie")
        #expect(!list.isPaired)
        #expect(list.leftOut == 1)
        #expect(list.entries.map(\.term) == ["Ana", "Pedro", "Okafor", "Loggi", "Omie"])
        // One line could be a list of two or a pair, so only the likely misspelling is dropped.
        #expect(Self.listed("Whisper Flow, Wispr Flow") == ["Wispr Flow"])
    }

    // MARK: - Entries

    @Test func entriesAreTrimmedValidatedAndLimited() throws {
        let saved = try VoiceCustomWord.make(term: "  Okafor ", alias: " O'Caffer  ", existing: [])
        #expect(saved.term == "Okafor")
        #expect(saved.alias == "O'Caffer")
        #expect(try VoiceCustomWord.make(term: "Fast  API", alias: "fastapi", existing: []).alias == nil)
        #expect(try VoiceCustomWord.make(term: "Zelle", alias: "  ", existing: []).alias == nil)

        #expect(throws: VoiceCustomWord.Problem.empty) { try VoiceCustomWord.make(term: " — ", alias: "", existing: []) }
        #expect(throws: VoiceCustomWord.Problem.tooLong) {
            try VoiceCustomWord.make(term: String(repeating: "a", count: 61), alias: "", existing: [])
        }
        #expect(throws: VoiceCustomWord.Problem.duplicate("Okafor")) {
            try VoiceCustomWord.make(term: "okafor", alias: "", existing: [saved])
        }
        let full = (0..<VoiceCustomWord.maximumCount).map { Self.word("Term\($0)") }
        #expect(throws: VoiceCustomWord.Problem.limitReached) {
            try VoiceCustomWord.make(term: "Another", alias: "", existing: full)
        }
    }

    // MARK: - Storage

    @Test func migrationAddsCustomWordsWithoutTouchingNotes() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "RascCustomWords-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appending(path: "rasc.sqlite")
        let oldQueue = try DatabaseQueue(path: url.path)
        try AppDatabase.migrator.migrate(oldQueue, upTo: "v11_scale_indexes_and_origin")
        let noteID = UUID()
        try await oldQueue.write { db in
            let now = Date()
            try db.execute(
                sql: """
                    INSERT INTO notes (id, content, created_at, updated_at, deleted_at, kept_at, has_images, origin)
                    VALUES (?, ?, ?, ?, NULL, ?, 0, 'dictation')
                    """,
                arguments: [noteID, "Kept before custom words", now, now, now]
            )
        }
        try oldQueue.close()

        let repository = try NoteRepository(databaseURL: url)
        defer { try? repository.closeForTesting() }
        let note = try #require(try await repository.fetch(id: noteID))
        #expect(note.content == "Kept before custom words")
        #expect(note.isKept)
        #expect(try await repository.voiceCustomWords().isEmpty)

        let first = try VoiceCustomWord.make(term: "Okafor", alias: "O'Caffer", existing: [], now: Date(timeIntervalSince1970: 10))
        let second = try VoiceCustomWord.make(term: "Zelle", alias: "", existing: [first], now: Date(timeIntervalSince1970: 20))
        try await repository.addVoiceCustomWord(first)
        try await repository.addVoiceCustomWord(second)
        #expect(try await repository.voiceCustomWords() == [first, second])

        let backup = directory.appending(path: "backup.sqlite")
        try await repository.backup(to: backup)
        let restored = try DatabaseQueue(path: backup.path)
        #expect(try await restored.read { try VoiceCustomWord.fetchAll($0) }.map(\.term) == ["Okafor", "Zelle"])
        try restored.close()

        try await repository.removeVoiceCustomWord(id: first.id)
        #expect(try await repository.voiceCustomWords() == [second])
    }
}
