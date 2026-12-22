import Testing
import NaturalLanguage
@testable import Rasc

/// Dictate fits the transcript to the text around the cursor, and the sanitizer drops
/// stutters and Portuguese hesitations.
struct DictateTextFitTests {
    private static let ordinary: Set<String> = ["devemos", "tudo", "a", "o", "mais", "the", "we", "fazer"]

    private static func fit(_ text: String, _ field: String, cursor: String.Index? = nil, selecting length: Int = 0) -> String {
        let location = (cursor ?? field.endIndex).utf16Offset(in: field)
        return VoiceTextInsertion.textFittedToInsertionPoint(
            text, in: field, location: location, length: length, isOrdinaryWord: { ordinary.contains($0) }
        )
    }

    @Test func midSentenceLowersAnOrdinaryFirstWord() {
        #expect(Self.fit("Devemos fazer o deploy.", "Eu acho que ") == "devemos fazer o deploy.")
        #expect(Self.fit("Devemos fazer o deploy.", "Eu acho que") == " devemos fazer o deploy.")
        #expect(Self.fit("Tudo bem?", "Oi Pedro, ") == "tudo bem?")
        #expect(Self.fit("A versão nova.", "Nota: ") == "a versão nova.")
    }

    @Test func keepsTheCapitalWhereASentenceStarts() {
        #expect(Self.fit("Devemos fazer o deploy.", "") == "Devemos fazer o deploy.")
        #expect(Self.fit("Devemos fazer o deploy.", "Feito. ") == "Devemos fazer o deploy.")
        #expect(Self.fit("Devemos fazer o deploy.", "Feito?") == " Devemos fazer o deploy.")
        #expect(Self.fit("Devemos fazer o deploy.", "Lista:\n") == "Devemos fazer o deploy.")
        #expect(Self.fit("Devemos fazer o deploy.", "Primeira linha\n") == "Devemos fazer o deploy.")
    }

    @Test func keepsNamesAcronymsAndI() {
        #expect(Self.fit("Maria aprovou.", "Ontem a ") == "Maria aprovou.")
        #expect(Self.fit("PR aberto.", "Ontem o ") == "PR aberto.")
        #expect(Self.fit("I think so.", "and ") == "I think so.")
        #expect(Self.fit("I'm in.", "and ") == "I'm in.")
        #expect(Self.fit("GitHub caiu.", "Hoje o ") == "GitHub caiu.")
    }

    @Test func keepsAProperNameAfterAnArticle() {
        let fit = { (text: String, field: String) in
            VoiceTextInsertion.textFittedToInsertionPoint(
                text, in: field, location: field.utf16.count, length: 0, isOrdinaryWord: { _ in true }
            )
        }
        #expect(fit("Santos ligou.", "Ontem a ") == "Santos ligou.")
        #expect(fit("Vitória ligou.", "Falei com o que a ") == "Vitória ligou.")
        #expect(fit("Costa agora.", "Moro em ") == "Costa agora.")
        #expect(fit("Hope agreed.", "In the ") == "Hope agreed.")
        #expect(fit("March we ship.", "Ship it before ") == "March we ship.")
        #expect(fit("English only.", "I think ") == "English only.")
        // Closed-class words are never names, and other words are lowered elsewhere as before.
        #expect(fit("We ship.", "Then in ") == "we ship.")
        #expect(fit("Deploy feito.", "Eu quero ") == "deploy feito.")
    }

    @Test func aSearchFieldTakesNoClosingPeriod() {
        let fit = { (text: String) in
            VoiceTextInsertion.textFittedToInsertionPoint(
                text, in: "", location: 0, length: 0, isSearchField: true, isOrdinaryWord: { _ in false }
            )
        }
        #expect(fit("Notas da reunião.") == "Notas da reunião")
        #expect(fit("Why not?") == "Why not?")
        #expect(fit("Espera...") == "Espera...")
        #expect(Self.fit("Notas.", "") == "Notas.")
    }

    @Test func beforeMoreTextDropsTheClosingPeriod() {
        let field = "Eu acho que agora."
        #expect(Self.fit("Devemos fazer.", field, cursor: field.index(field.startIndex, offsetBy: 12)) == "devemos fazer ")
        #expect(Self.fit("Devemos fazer.", field, cursor: field.index(field.startIndex, offsetBy: 11)) == " devemos fazer")
        let nextLine = "Eu acho que\nAgora."
        #expect(Self.fit("Devemos fazer.", nextLine, cursor: nextLine.index(nextLine.startIndex, offsetBy: 11)) == " devemos fazer.")
        let beforePeriod = "Terminei."
        #expect(Self.fit("Mais isso.", beforePeriod, cursor: beforePeriod.index(before: beforePeriod.endIndex)) == " mais isso")
        #expect(Self.fit("Mais?", beforePeriod, cursor: beforePeriod.index(before: beforePeriod.endIndex)) == " mais?")
        #expect(Self.fit("Espera...", "Ok ", cursor: nil) == "Espera...")
    }

    @Test func replacingASelectionLooksPastIt() {
        let field = "Eu acho que XXX agora."
        let cursor = field.index(field.startIndex, offsetBy: 12)
        #expect(Self.fit("Devemos.", field, cursor: cursor, selecting: 3) == "devemos")
    }

    @Test(arguments: [
        ("Mm, I think so.", "I think so."),
        ("Mmm, não sei.", "Não sei."),
        ("Ahm, vamos lá.", "Vamos lá."),
        ("Ãhn, qual era a pergunta?", "Qual era a pergunta?"),
        ("Eee, deixa pra lá.", "Deixa pra lá."),
        ("Uh uh, never.", "Uh uh, never."),
        ("Uh, uh, I think so.", "I think so."),
        ("Use 5 mm, depois corte.", "Use 5 mm, depois corte."),
        ("The EEE program.", "The EEE program."),
        ("Er sagt nein.", "Er sagt nein."),
    ])
    func dropsHesitationsButNotWords(input: String, expected: String) {
        #expect(VoiceTranscriptSanitizer.clean(input) == expected)
    }

    @Test(arguments: [
        ("O o problema é aqui.", "O problema é aqui."),
        ("The the bug is here.", "The bug is here."),
        ("Eu eu acho que sim.", "Eu acho que sim."),
        ("Faz o o o deploy.", "Faz o deploy."),
        ("Abre um um PR.", "Abre um PR."),
        ("Usa el el servidor.", "Usa el servidor."),
        ("We we should go.", "We should go."),
        ("Com com certeza.", "Com certeza."),
        ("Mas mas e o prazo?", "Mas e o prazo?"),
        ("It's it's broken.", "It's broken."),
    ])
    func dropsStutters(input: String, expected: String) {
        #expect(VoiceTranscriptSanitizer.clean(input) == expected)
    }

    @Test(arguments: [
        "O que que é isso?",
        "No no, that's wrong.",
        "No no.",
        "La la land.",
        "What it is is fine.",
        "I said that that was fine.",
        "O, o problema.",
        "Vamos vamos lá.",
        "o_o",
        "Go to rasc.com com certeza.",
        "Más mas no.",
        "Bora bora.",
    ])
    func keepsDeliberateRepeats(input: String) {
        #expect(VoiceTranscriptSanitizer.clean(input) == input)
    }

    @Test(arguments: [
        ("Ã, eu acho que funciona.", "Eu acho que funciona."),
        ("Ãh, vamos ver.", "Vamos ver."),
        ("Ããh... então tá.", "Então tá."),
        ("Bom, ã, roda os testes.", "Bom, roda os testes."),
    ])
    func dropsPortugueseHesitations(input: String, expected: String) {
        #expect(VoiceTranscriptSanitizer.clean(input) == expected)
    }

    @MainActor @Test func realDictionariesLowerWordsButNotNames() {
        func fit(_ text: String, _ field: String) -> String {
            VoiceTextInsertion.textFittedToInsertionPoint(
                text, in: field, location: field.utf16.count, length: 0,
                isOrdinaryWord: { VoiceTextInsertion.isOrdinaryFirstWord($0, of: text) }
            )
        }
        // Closed-class words are lowered on every Mac, whatever the name tagger can do.
        #expect(fit("Devemos fazer o deploy.", "Eu acho que ") == "devemos fazer o deploy.")
        #expect(fit("We should ship it.", "I think ") == "we should ship it.")
        #expect(fit("Que tal amanhã?", "Pode ser, ") == "que tal amanhã?")
        #expect(fit("Docker caiu.", "Hoje o ") == "Docker caiu.")
        // Names keep their capital on every Mac: with a working tagger it reads them as names,
        // and without one only closed-class words are lowered.
        for name in ["Maria", "João", "Pedro", "London", "Paris", "Lisboa", "Claude", "Slack"] {
            #expect(fit("\(name) respondeu.", "Ontem ") == "\(name) respondeu.", "\(name)")
        }
        // An open-class word is lowered only where the tagger proved it finds names.
        let reliable = VoiceTextInsertion.nameTaggerIsReliable(for: .portuguese)
        #expect(fit("Funciona bem agora.", "Acho que ") == (reliable ? "funciona bem agora." : "Funciona bem agora."))
    }

    @Test func closedClassWordsLeaveOutNames() {
        for name in ["will", "may", "rosa", "ali", "mark", "bill", "maria", "paris"] {
            #expect(!VoiceTextInsertion.alwaysOrdinaryWords.contains(name), "\(name)")
        }
        for word in ["que", "nao", "voce", "the", "we", "entonces", "tambien"] {
            #expect(VoiceTextInsertion.alwaysOrdinaryWords.contains(word), "\(word)")
        }
    }
}
