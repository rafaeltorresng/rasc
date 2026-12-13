import Foundation
import Testing
@testable import Rasc
@testable import RascCore

/// Built-in developer vocabulary. False insertions are blocking; recall is not measured here.
struct VoiceDeveloperVocabularyTests {
    private struct Prompt {
        let sentence: String
        let term: String
    }

    /// What the maintainer records for Parakeet recall. One expected term each.
    private static let portuguesePrompts: [Prompt] = [
        Prompt(sentence: "Abre um PR com essa correção.", term: "PR"),
        Prompt(sentence: "Faz o merge quando os testes passarem.", term: "merge"),
        Prompt(sentence: "Cria uma branch nova para o ajuste.", term: "branch"),
        Prompt(sentence: "Faz o commit dessa alteração.", term: "commit"),
        Prompt(sentence: "Pode fazer o deploy agora.", term: "deploy"),
        Prompt(sentence: "Faz o rebase antes de publicar.", term: "rebase"),
        Prompt(sentence: "Sobe esse serviço no Kubernetes.", term: "Kubernetes"),
        Prompt(sentence: "Confere a tabela no PostgreSQL.", term: "PostgreSQL"),
        Prompt(sentence: "A API precisa de um limite.", term: "API"),
        Prompt(sentence: "Gera o token no GitHub.", term: "GitHub"),
        Prompt(sentence: "Revisa o pull request com calma.", term: "pull request"),
        Prompt(sentence: "Limpa a fila do Kafka.", term: "Kafka"),
        Prompt(sentence: "Roda o lint antes de enviar.", term: "lint"),
        Prompt(sentence: "O pod reiniciou de manhã.", term: "pod"),
        Prompt(sentence: "Escreve o teste em pytest.", term: "pytest"),
    ]

    private static let englishPrompts: [Prompt] = [
        Prompt(sentence: "Open a pull request for this fix.", term: "pull request"),
        Prompt(sentence: "Rebase before you publish.", term: "rebase"),
        Prompt(sentence: "Deploy this build tonight.", term: "deploy"),
        Prompt(sentence: "Check the backup in PostgreSQL.", term: "PostgreSQL"),
        Prompt(sentence: "Switch the client to GraphQL.", term: "GraphQL"),
        Prompt(sentence: "Rotate the JWT before Friday.", term: "JWT"),
        Prompt(sentence: "The GitHub check failed.", term: "GitHub"),
        Prompt(sentence: "Write this change in Alembic.", term: "Alembic"),
        Prompt(sentence: "Run the linter on this file.", term: "linter"),
        Prompt(sentence: "Copy the stack from stdout.", term: "stdout"),
    ]

    private static let spanishPrompts: [Prompt] = [
        Prompt(sentence: "Abre un pull request con este cambio.", term: "pull request"),
        Prompt(sentence: "Haz el merge cuando pasen las pruebas.", term: "merge"),
        Prompt(sentence: "Crea una branch para el arreglo.", term: "branch"),
        Prompt(sentence: "Haz el commit de este cambio.", term: "commit"),
        Prompt(sentence: "Haz el deploy en cuanto esté listo.", term: "deploy"),
        Prompt(sentence: "Haz el rebase antes de publicar.", term: "rebase"),
        Prompt(sentence: "Revisa la tabla en PostgreSQL.", term: "PostgreSQL"),
        Prompt(sentence: "La API tiene que devolver un error claro.", term: "API"),
        Prompt(sentence: "El pod se reinició dos veces.", term: "pod"),
        Prompt(sentence: "Genera el token en GitHub.", term: "GitHub"),
    ]

    /// Ordinary sentences. None of these may gain or lose a term.
    private static let unchanged: [String] = [
        "I like this.",
        "I like this",
        "o mercado fechou",
        "el compromiso",
        "The market closed early today.",
        "We emerged from the tunnel before dark.",
        "Emergency crews closed the road.",
        "She committed to the idea before lunch.",
        "The branches of the tree were heavy with fruit.",
        "Go home",
        "the Swift river",
        "push the door",
        "pull the door",
        "main street",
        "the build of the house",
        "Please pull the door and do not push it.",
        "There is a patch of sun on the kitchen floor.",
        "The remote village had no road.",
        "Go home and rest.",
        "Main Street is closed for the parade.",
        "Head of the line, please wait.",
        "Rest before dinner.",
        "Spring came late this year.",
        "The rust stained the iron gate.",
        "A ruby set in a gold ring.",
        "React calmly and listen.",
        "Release the bird from the cage.",
        "Build the shelf on Saturday.",
        "Fetch the coats from the hall.",
        "A tag fell off the bag.",
        "Index cards are in the drawer.",
        "Await the evening train.",
        "The migration of the birds starts in March.",
        "A cluster of grapes ripened on the vine.",
        "A container of milk sat on the step.",
        "There is a long queue outside the bakery.",
        "The transaction at the bank was quick.",
        "The payload of the truck was gravel.",
        "Lint covered the dryer screen.",
        "What is the difference between these two shirts?",
        "Not when the team is there.",
        "Is there a form for this?",
        "Meet me at the bar after work.",
        "I will go home after lunch.",
        "Read me a story before bed.",
        "The end point of the trail is the lake.",
        "Roll back the rug and wash it.",
        "The back end of the car was dented.",
        "The front end of the shop was painted.",
        "The run time of the film is two hours.",
        "Cherry pick the ripe fruit in the bowl.",
        "The work flow of the kitchen is awkward.",
        "Leave a name space on the form.",
        "The origin of the story is an old letter.",
        "She keeps a change log of the household expenses.",
        "Please make file folders for the letters.",
        "Force push the wheelbarrow up the hill.",
        "O mercado fechou cedo hoje.",
        "Vamos almoçar depois do trabalho.",
        "O branco da parede ficou manchado.",
        "Ela gosta de café sem açúcar.",
        "A praia estava cheia no domingo.",
        "Não sei se ele vem amanhã.",
        "O compromisso é amanhã de manhã.",
        "Fecha a janela, por favor.",
        "O canário cantou cedo.",
        "O canario cantou cedo.",
        "Quero um copo de água.",
        "Ela pode esperar na sala.",
        "Obrigado por tudo que você fez.",
        "O rubi é vermelho.",
        "A lente da câmera riscou.",
        "El compromiso es mañana.",
        "Me gusta este lugar.",
        "El mercado cerró temprano.",
        "Vamos a comer después del trabajo.",
        "La rama del árbol se cayó.",
        "No sé si viene mañana.",
        "Quiero un vaso de agua.",
        "Cierra la ventana, por favor.",
        "Hoy hace mucho calor.",
        "El perro duerme en el sofá.",
        "La lente de la cámara está sucia.",
        "Todo está bien en casa.",
        "Puede esperar un momento.",
        "Gracias por venir hoy.",
        "El clon de la planta creció.",
        "La carne cruda está en la mesa.",
        "La paginación del libro falló.",
        "La operación es idempotente.",
        "El producto llegó tarde.",
        "La producción de la fábrica paró.",
        "La migración de las aves empezó.",
        "El origen del río es la montaña.",
        "El conflicto duró poco.",
        "La transacción del banco falló.",
        "Hay que revertir la decisión.",
        "Tiene mucho caché.",
        "El rubí del anillo es rojo.",
        "La latencia del tren fue larga.",
        "A cup of cocoa before bed.",
        "He said it in jest.",
        "A cypress grew by the wall.",
        "The sentry stood at the gate.",
        "The cargo was grain.",
    ]

    private static func builtInWords(enabled: Bool) -> [VoiceCustomWord] {
        VoiceDeveloperVocabulary.builtIn(excluding: [], enabled: enabled)
    }

    private static func builtInGlossary() -> VoiceGlossary {
        VoiceGlossary(words: [], builtIn: builtInWords(enabled: true))
    }

    @Test func vocabularyIsOnAndCarriesNoAliases() {
        #expect(VoiceDeveloperVocabulary.isEnabled)
        #expect(VoiceDeveloperVocabulary.terms.count == 115)
        let keys = VoiceDeveloperVocabulary.terms.map { VoiceGlossary.letters($0) }
        #expect(Set(keys).count == keys.count)
        #expect(VoiceGlossary(words: Self.builtInWords(enabled: false)).isEmpty)
        let enabled = Self.builtInWords(enabled: true)
        #expect(enabled.count == 115)
        #expect(enabled.allSatisfy { $0.alias == nil })
        #expect(enabled.contains { $0.term == "PostgreSQL" })
        #expect(enabled.contains { $0.term == "PR" })
    }

    @Test func userTermWinsWhenTheVocabularyIsOn() {
        let user = VoiceCustomWord(id: UUID(), term: "Github", alias: "get hub", createdAt: Date())
        #expect(VoiceDeveloperVocabulary.merged(with: [user], enabled: false).map(\.term) == ["Github"])
        #expect(VoiceDeveloperVocabulary.builtIn(excluding: [user]).count == 114)
        let enabled = VoiceDeveloperVocabulary.merged(with: [user], enabled: true)
        #expect(enabled.first?.term == "Github")
        #expect(enabled.first?.alias == "get hub")
        #expect(enabled.filter { VoiceGlossary.letters($0.term) == "github" }.count == 1)
        #expect(enabled.contains { $0.term == "PostgreSQL" })
        #expect(enabled.count == 115)
    }

    @Test func joinsSplitProperNounsWithoutTouchingOrdinaryCase() async {
        let glossary = Self.builtInGlossary()
        let check: @MainActor (String) -> String = { text in
            glossary.correct(text, isDictionaryWord: VoiceGlossary.dictionaryLookup(for: text))
        }
        #expect(await check("Check Github and git hub, then re base.") == "Check GitHub and GitHub, then rebase.")
        #expect(await check("The FAST API service runs.") == "The FastAPI service runs.")
        #expect(await check("Run alembic before the deploy.") == "Run alembic before the deploy.")
        #expect(await check("Check postgres tomorrow.") == "Check PostgreSQL tomorrow.")
        #expect(await check("Merge the piles of paper.") == "Merge the piles of paper.")
        #expect(await check("I like this.") == "I like this.")
    }

    /// Spellings Parakeet wrote for the maintainer's recorded Portuguese (Round 7).
    @Test func fixesRecordedPortugueseMisspellings() async {
        let glossary = Self.builtInGlossary()
        let check: @MainActor (String) -> String = { text in
            glossary.correct(text, isDictionaryWord: VoiceGlossary.dictionaryLookup(for: text))
        }
        #expect(await check("Roda o Aslint e o Preter antes de subir.") == "Roda o ESLint e o Prettier antes de subir.")
        #expect(await check("Escreve um rejex que valida o formato do UUID.") == "Escreve um regex que valida o formato do UUID.")
        #expect(await check("Criou um modelo do Pydentic para validar o payload.") == "Criou um modelo do Pydantic para validar o payload.")
        #expect(await check("Publica o pacote no NPM e atualiza o Senver.") == "Publica o pacote no npm e atualiza o semver.")
    }

    /// Before the strict rule these became deploy, rebase and Redis on recorded speech.
    @Test func keepsVerbFormsAndSoundAlikesAsSpoken() async {
        let glossary = Self.builtInGlossary()
        let check: @MainActor (String) -> String = { text in
            glossary.correct(text, isDictionaryWord: VoiceGlossary.dictionaryLookup(for: text))
        }
        for sentence in [
            "Deploya de novo um staging que eu teste.",
            "Rebazia em cima da main e resolve os conflitos.",
            "Build projet rodus test.",
            "Commitei ontem e deployei hoje.",
            "Pode mergear quando aprovar.",
            "Revisa os pull requests de ontem.",
            "Abre dois merge requests e liga as feature flags.",
            "Os commits e os deploys falharam.",
            "Usa grapic em vez de REST nessa tela.",
            "Configura o jit leb antes do deploy.",
        ] {
            #expect(await check(sentence) == sentence)
        }
    }

    /// Names and rare English words the spell checkers miss stay as spoken: the macOS word list
    /// protects them. Found by running every word of /usr/share/dict/words through the corrector.
    @Test func wordsOfTheSystemWordListStay() async {
        let glossary = Self.builtInGlossary()
        let check: @MainActor (String) -> String = { text in
            glossary.correct(text, isDictionaryWord: VoiceGlossary.dictionaryLookup(for: text))
        }
        if VoiceGlossary.SystemWordList.contains("jason") {
            for sentence in [
                "Jason reviewed it yesterday.",
                "We flew over the Ural mountains.",
                "Corin and Linder joined the call.",
                "The piperine extract is bitter.",
            ] {
                #expect(await check(sentence) == sentence)
            }
        }
        // Terms the recognizer nearly got are still fixed: those spellings are not words.
        #expect(await check("O MongoDebe caiu.") == "O MongoDB caiu.")
    }

    @Test func systemWordListMatchesWholeEntries() {
        guard VoiceGlossary.SystemWordList.contains("jason") else { return }
        #expect(VoiceGlossary.SystemWordList.contains("ural"))
        #expect(VoiceGlossary.SystemWordList.contains("a"))
        #expect(!VoiceGlossary.SystemWordList.contains("jaso"))
        #expect(!VoiceGlossary.SystemWordList.contains("terraforme"))
        #expect(!VoiceGlossary.SystemWordList.contains(""))
    }

    @Test func customWordsKeepTheSoundAlikeMatch() async {
        let redis = VoiceCustomWord(id: UUID(), term: "Redis", alias: nil, createdAt: Date())
        let text = "Build projet rodus test."
        let user = VoiceGlossary(words: [redis])
        let builtIn = VoiceGlossary(words: [], builtIn: [redis])
        let lookup = await VoiceGlossary.dictionaryLookup(for: text)
        #expect(user.correct(text, isDictionaryWord: lookup) == "Build projet Redis test.")
        #expect(builtIn.correct(text, isDictionaryWord: lookup) == text)
    }

    @Test func ordinarySentencesGainNoTerms() async {
        let glossary = Self.builtInGlossary()
        let check: @MainActor (String) -> String = { text in
            glossary.correct(text, isDictionaryWord: VoiceGlossary.dictionaryLookup(for: text))
        }
        for sentence in Self.unchanged {
            let output = await check(sentence)
            #expect(output == sentence)
        }
    }

    @Test func recordingScriptNamesItsTerm() {
        #expect(Self.portuguesePrompts.count == 15)
        #expect(Self.englishPrompts.count == 10)
        #expect(Self.spanishPrompts.count == 10)
        let known = Set(VoiceDeveloperVocabulary.terms)
        for prompt in Self.portuguesePrompts + Self.englishPrompts + Self.spanishPrompts {
            #expect(known.contains(prompt.term))
            #expect(VoiceGlossary.letters(prompt.sentence).contains(VoiceGlossary.letters(prompt.term)))
        }
    }
}
