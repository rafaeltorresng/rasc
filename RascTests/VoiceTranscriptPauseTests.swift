import Testing
@testable import Rasc

/// Pauses the recognizer writes as "..." or "…" are removed after filler cleanup.
/// One pass in `VoiceTranscriptSanitizer.clean` covers Dictate, Voice to
/// Scratchpad, and the live preview (`VoiceCapture.partialTail`).
struct VoiceTranscriptPauseTests {
    @Test(arguments: [
        // Portuguese.
        ("vamos ... continuar", "vamos continuar"),
        ("vamos… continuar", "vamos continuar"),
        ("vamos   ...   continuar", "vamos continuar"),
        ("não ... sei", "não sei"),
        ("vamos ... à noite", "vamos à noite"),
        ("está ... aqui", "está aqui"),
        // English.
        ("we should ... keep going", "we should keep going"),
        ("we should… keep going", "we should keep going"),
        ("I don't ... know yet", "I don't know yet"),
        ("it's ... fine", "it's fine"),
        ("the boys' ... toys", "the boys' toys"),
        // Spanish, including accented lowercase.
        ("vamos ... a seguir", "vamos a seguir"),
        ("está ... aquí", "está aquí"),
        ("hola ... ñandú", "hola ñandú"),
        ("sí ... año nuevo", "sí año nuevo"),
    ])
    func removesAPauseBeforeALowercaseWord(input: String, expected: String) {
        #expect(VoiceTranscriptSanitizer.clean(input) == expected)
    }

    @Test(arguments: [
        ("shipped ... Then we test", "shipped Then we test"),
        ("shipped… Then we test", "shipped Then we test"),
        ("SHIPPED ... THEN", "SHIPPED THEN"),
        // A pause is a space before a name, an acronym, or "I".
        ("abre um ... PR", "abre um PR"),
        ("abre um … PR", "abre um PR"),
        ("so ... I think", "so I think"),
        ("so … I think", "so I think"),
        ("fala com ... Maria agora", "fala com Maria agora"),
        ("check the ... API first", "check the API first"),
        ("yes ... I can", "yes I can"),
        // Portuguese and Spanish capitals, including accented ones.
        ("pronto ... Depois a gente testa", "pronto Depois a gente testa"),
        ("sim ... É verdade", "sim É verdade"),
        ("ok ... Água na mesa", "ok Água na mesa"),
        ("listo ... Ahora seguimos", "listo Ahora seguimos"),
        ("hola ... Ángel llegó", "hola Ángel llegó"),
        ("listo ... Álvaro viene", "listo Álvaro viene"),
        ("vale ... Érika llama", "vale Érika llama"),
        ("bien ... Íñigo entra", "bien Íñigo entra"),
        ("luego ... Óscar habla", "luego Óscar habla"),
        ("pasa ... Úrsula sale", "pasa Úrsula sale"),
        ("mira ... Ñandú corre", "mira Ñandú corre"),
        ("a ... B ... c", "a B c"),
        ("... Hello", "Hello"),
        ("… Hello", "Hello"),
        ("Uh. ... Then", "Then"),
        ("Wait. ... Then", "Wait. Then"),
        ("Wait? ... Really", "Wait? Really"),
        ("Wait! ... Stop", "Wait! Stop"),
        ("\"Wait.\" ... Then", "\"Wait.\" Then"),
        ("a ... ... B", "a B"),
        ("So, ... Then", "So, Then"),
        ("- ... Buy", "- Buy"),
    ])
    func turnsAPauseBeforeACapitalIntoASpace(input: String, expected: String) {
        #expect(VoiceTranscriptSanitizer.clean(input) == expected)
    }

    @Test(arguments: [
        ("vamos ...", "vamos"),
        ("vamos…", "vamos"),
        ("vamos ...   ", "vamos"),
        ("español ...", "español"),
        ("maybe …", "maybe"),
        ("ship v1.2.3 ...", "ship v1.2.3"),
        // End of a line, not of the following line.
        ("vamos ...\ncontinuar agora", "vamos\ncontinuar agora"),
        ("shipped ...\nThen we test", "shipped\nThen we test"),
    ])
    func dropsAPauseAtTheEnd(input: String, expected: String) {
        #expect(VoiceTranscriptSanitizer.clean(input) == expected)
    }

    @Test(arguments: [
        // Quotes, including the characters VoiceTranscriptSanitizer already lists.
        ("He said \"wait ... go\" today.", "He said \"wait ... go\" today."),
        ("He said \"wait\" ... then go.", "He said \"wait\" then go."),
        ("He said \"don't ... go\" today.", "He said \"don't ... go\" today."),
        ("He said \"don't go\" ... today.", "He said \"don't go\" today."),
        ("Ella dijo «espera ... más» hoy.", "Ella dijo «espera ... más» hoy."),
        ("Ella dijo «espera» ... más.", "Ella dijo «espera» más."),
        ("he said “wait ... go” today", "he said “wait ... go” today"),
        ("he said “wait” ... then go", "he said “wait” then go"),
        ("he said ‘don’t ... go’ today", "he said ‘don’t ... go’ today"),
        ("he said ‘go’ ... today", "he said ‘go’ today"),
        // One unmatched quote keeps every ellipsis on that line only.
        ("she said \"wait ... here", "she said \"wait ... here"),
        ("start ... and \"still ... going", "start ... and \"still ... going"),
        ("go ... on\nshe said \"wait ...", "go on\nshe said \"wait ..."),
        ("wait ... » more", "wait ... » more"),
        // Code, glued tokens, and paths.
        ("run `echo ... hi` please", "run `echo ... hi` please"),
        ("use `...` as dots", "use `...` as dots"),
        ("see foo...bar today", "see foo...bar today"),
        ("see foo…bar today", "see foo…bar today"),
        ("open ../docs and keep .../hidden", "open ../docs and keep .../hidden"),
        ("look in dir/.../file", "look in dir/.../file"),
        ("read /usr/.../bin now", "read /usr/.../bin now"),
        (#"copy C:\...\Windows"#, #"copy C:\...\Windows"#),
        ("ship v1.2.3 today", "ship v1.2.3 today"),
        ("range is v1...2 only", "range is v1...2 only"),
    ])
    func keepsEllipsesInQuotesCodeAndPaths(input: String, expected: String) {
        #expect(VoiceTranscriptSanitizer.clean(input) == expected)
    }

    @Test(arguments: [
        ("wait .... then", "wait .... then"),
        ("hold….. on", "hold….. on"),
        ("hold .… on", "hold .… on"),
        ("hold …… on", "hold …… on"),
        ("version 1....", "version 1...."),
        ("section ... 3 starts", "section ... 3 starts"),
        ("done ...!", "done ...!"),
        ("done ... ?", "done ... ?"),
        ("listo ... ¿Seguimos?", "listo ... ¿Seguimos?"),
        ("end ... / start", "end ... / start"),
        ("not a path ... to the file", "not a path to the file"),
    ])
    func keepsDigitsSymbolsAndLongerDotRuns(input: String, expected: String) {
        #expect(VoiceTranscriptSanitizer.clean(input) == expected)
    }

    @Test(arguments: [
        ("Um, so we ship.", "So we ship."),
        ("Uh, we ship.", "We ship."),
        ("I think uh we should ship.", "I think we should ship."),
        ("I think, uh, we should ship.", "I think, we should ship."),
        ("apples, uh, oranges", "apples, oranges"),
        ("We ship, uh.", "We ship."),
        ("We ship uh.", "We ship."),
        ("We ship. Uh. Then we test.", "We ship. Then we test."),
        ("We ship. Um, then we test.", "We ship. Then we test."),
        ("So, um... we ship.", "So, we ship."),
        ("So, umm… we ship.", "So, we ship."),
        ("Uhm, hmm, okay.", "Okay."),
        ("Uh, um, so.", "So."),
        ("Erm, the v2.1 release", "The v2.1 release"),
        ("Ehh, not sure", "Not sure"),
        ("UH, THE PLAN", "THE PLAN"),
        ("Um, iPhone sales are up.", "iPhone sales are up."),
        ("- Um, buy milk", "- Buy milk"),
        ("Éé, então a gente vai.", "Então a gente vai."),
        ("Eu acho que, um, a gente pode.", "Eu acho que, a gente pode."),
        ("Hã, não sei.", "Não sei."),
        ("Ahn, talvez amanhã.", "Talvez amanhã."),
        ("Hum, talvez.", "Talvez."),
        ("Eh, quizás mañana.", "Quizás mañana."),
        ("Ähm, wir treffen uns.", "Wir treffen uns."),
        ("Euh, je pense que oui.", "Je pense que oui."),
        ("Ehm, non lo so.", "Non lo so."),
        ("Uh, first line\nUm, second line", "First line\nSecond line"),
        ("Eu tenho um carro.", "Eu tenho um carro."),
        ("He said \"um\" a lot.", "He said \"um\" a lot."),
        ("Open uh.json and hmm/notes.md.", "Open uh.json and hmm/notes.md."),
    ])
    func existingFillerSentencesStillPass(input: String, expected: String) {
        #expect(VoiceTranscriptSanitizer.clean(input) == expected)
    }

    @Test func hesitationOnlyTranscriptStaysEmpty() {
        #expect(VoiceTranscriptSanitizer.clean("Uh.").isEmpty)
        #expect(VoiceTranscriptSanitizer.clean("Hmm, uhm...").isEmpty)
        #expect(VoiceTranscriptSanitizer.clean(" <unk> Uh. ").isEmpty)
        #expect(VoiceTranscriptSanitizer.clean("...").isEmpty)
        #expect(VoiceTranscriptSanitizer.clean("…").isEmpty)
    }

    @Test func livePreviewUsesTheSamePass() {
        #expect(VoiceCapture.partialTail("vamos ... continuar") == "vamos continuar")
        #expect(VoiceCapture.partialTail("shipped ... Then we test") == "shipped Then we test")
        let long = String(repeating: "word ", count: 40) + "vamos ... continuar"
        let tail = VoiceCapture.partialTail(long)
        #expect(tail.hasPrefix("…"))
        #expect(tail.hasSuffix("vamos continuar"))
    }

    @Test(arguments: [
        ("Custa... 50 reais.", "Custa 50 reais."),
        ("Temos... \"três\" opções.", "Temos \"três\" opções."),
        ("Espera 1... 2... 3.", "Espera 1... 2... 3."),
        ("See v...2 now.", "See v...2 now."),
    ])
    func dropsAPauseBeforeANumberOrAQuote(input: String, expected: String) {
        #expect(VoiceTranscriptSanitizer.clean(input) == expected)
    }
}
