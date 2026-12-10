import Foundation
import Testing
@testable import Rasc
@testable import RascCore

struct RefineOutputGuardsTests {
    // MARK: - Diacritics

    @Test func strippedDiacriticsAreRejected() {
        let cases = [
            ("a água está fria", "A agua está fria."),
            ("revisar a organização do time", "Revisar a organizacao do time."),
            ("eles são rápidos", "Eles sao rápidos."),
            // Two homographs stripped at once look like accent stripping.
            ("ele está aqui e eles têm tempo", "Ele esta aqui e eles tem tempo."),
            // A homograph does not excuse another stripped word.
            ("está na organização", "Esta na organizacao."),
        ]
        for (input, output) in cases {
            #expect(RefineTextIntegrityGuard.dropsDiacritics(input: input, output: output), "\(output)")
        }
    }

    @Test func diacriticEditsThatKeepOrAddAccentsAreAllowed() {
        let cases = [
            ("nao sei se a agua ta fria", "Não sei se a água tá fria."),
            ("a água está fria", "A água está fria."),
            // Single letters are different words once unaccented (é / e).
            ("isso é bom", "Isso e aquilo são bons."),
            // The unaccented form was already in the input.
            ("agua ou água", "Água ou agua."),
            // One known homograph may legitimately lose its accent.
            ("está casa é minha", "Esta casa é minha."),
            ("ele têm um carro", "Ele tem um carro."),
            ("vou pôr a culpa no time", "Vou por a culpa no time."),
            ("sólo quiero café", "Solo quiero café."),
        ]
        for (input, output) in cases {
            #expect(!RefineTextIntegrityGuard.dropsDiacritics(input: input, output: output), "\(output)")
        }
    }

    // MARK: - Unfinished endings

    @Test func completedTrailingEllipsisIsRejected() {
        #expect(RefineTextIntegrityGuard.completesUnfinishedEnding(
            input: "need to check whether...",
            output: "Need to check whether the new features are working as expected."
        ))
        #expect(RefineTextIntegrityGuard.completesUnfinishedEnding(
            input: "talvez…",
            output: "Talvez seja melhor esperar a próxima versão…"
        ))
        #expect(RefineTextIntegrityGuard.completesUnfinishedEnding(
            input: "deploy hoje. depois ver se...",
            output: "Deploy hoje. Depois ver se."
        ))
    }

    @Test func unfinishedEndingKeptOrLightlyFixedIsAllowed() {
        #expect(!RefineTextIntegrityGuard.completesUnfinishedEnding(
            input: "need to chek whether...",
            output: "Need to check whether…"
        ))
        #expect(!RefineTextIntegrityGuard.completesUnfinishedEnding(
            input: "ver logs. talvez o retry...",
            output: "Ver os logs. Talvez o retry..."
        ))
        // No trailing ellipsis in the input: not this guard's job.
        #expect(!RefineTextIntegrityGuard.completesUnfinishedEnding(
            input: "need to check whether it works",
            output: "Need to check whether it works."
        ))
    }

    // MARK: - Proper names (instructions only)

    @Test func properNamesSkipSentenceStarts() {
        let names = RefineTextIntegrityGuard.properNames(in: "Falar com João e Ana. Depois revisar o GRDB\n- Enviar ao Bruno")
        #expect(names == ["João", "Ana", "GRDB", "Bruno"])
    }

    @Test func instructionThatDropsANameIsRejected() throws {
        let request = try instructedRequest("falar com João e Ana sobre o export", instruction: "shorter")
        let dropped = RefinementResult(decision: .changed, kind: .messyText, text: "Falar com Ana sobre o export.")
        #expect(RefinementFinalizer.finalize(dropped, for: request).decision == .noChange)

        let kept = RefinementResult(decision: .changed, kind: .messyText, text: "Falar com João e Ana sobre export.")
        #expect(RefinementFinalizer.finalize(kept, for: request).decision == .changed)
    }

    @Test func translatedWeekdaysAndMonthsAreNotNames() throws {
        let request = try instructedRequest("maybe move the launch to Monday, not sure", instruction: "em português")
        let result = RefinementResult(
            decision: .changed, kind: .messyText, text: "Talvez mover o lançamento para segunda-feira, não sei."
        )
        #expect(RefinementFinalizer.finalize(result, for: request).decision == .changed)
    }

    @Test func instructionThatMoreThanDoublesTheNoteIsRejected() throws {
        let request = try instructedRequest("check logs for checkout_v2 errors after 10:30", instruction: "longer")
        let result = RefinementResult(decision: .changed, kind: .technical, text: """
            After 10:30, review all checkout_v2 logs thoroughly to identify any errors that may have occurred             during the release window and summarize them for the team before the next sync.
            """)
        #expect(RefinementFinalizer.finalize(result, for: request).decision == .noChange)
    }

    @Test func nameRuleDoesNotApplyToPlainRefine() {
        let request = RefinementRequest(snapshot: NoteSnapshot(
            noteID: UUID(), revision: 1, text: "falar com João e Ana sobre o export"
        ))
        let result = RefinementResult(decision: .changed, kind: .messyText, text: "Falar com Ana sobre o export.")
        #expect(RefinementFinalizer.finalize(result, for: request).decision == .changed)
    }

    // MARK: - Finalizer

    @Test func identicalChangedTextIsRecordedAsNoChange() {
        let request = RefinementRequest(snapshot: NoteSnapshot(noteID: UUID(), revision: 1, text: "ship hotfix"))
        let result = RefinementResult(decision: .changed, kind: .technical, text: "ship hotfix")
        let finalized = RefinementFinalizer.finalize(result, for: request)
        #expect(finalized.decision == .noChange)
        #expect(finalized.text == "ship hotfix")
    }

    @Test func finalizerRejectsHedgeLossInSelections() {
        let text = "talvez amanhã, depois enviar"
        let request = RefinementRequest(snapshot: NoteSnapshot(
            noteID: UUID(), revision: 1, text: text, selection: text.range(of: "talvez amanhã")
        ))
        let result = RefinementResult(decision: .changed, kind: .unknown, text: "Amanhã")
        #expect(RefinementFinalizer.finalize(result, for: request).decision == .noChange)
    }

    @Test func translationMustKeepSomeHedge() throws {
        let request = try instructedRequest("talvez enviar o relatório amanhã", instruction: "in English")
        #expect(request.isTranslation)
        let lost = RefinementResult(decision: .changed, kind: .messyText, text: "Send the report tomorrow.")
        #expect(RefinementFinalizer.finalize(lost, for: request).decision == .noChange)
        let kept = RefinementResult(decision: .changed, kind: .messyText, text: "Maybe send the report tomorrow.")
        #expect(RefinementFinalizer.finalize(kept, for: request).decision == .changed)
    }

    @Test func translationIsNotRejectedForDiacriticsItLegitimatelyDrops() throws {
        let request = try instructedRequest("revisar a organização", instruction: "em espanhol")
        #expect(request.languagePolicy == .fixed(Locale(identifier: "es-ES")))
        let result = RefinementResult(decision: .changed, kind: .messyText, text: "Revisar la organizacion.")
        #expect(RefinementFinalizer.finalize(result, for: request).decision == .changed)
    }

    // MARK: - Instructions

    @Test func instructionParsing() {
        #expect(RefineInstruction("   ") == nil)
        #expect(RefineInstruction("shorter")?.targetLocale == nil)
        #expect(RefineInstruction("as a bullet list")?.isTranslation == false)
        #expect(RefineInstruction("in English")?.targetLocale == Locale(identifier: "en-US"))
        #expect(RefineInstruction("traduzir para inglês")?.targetLocale == Locale(identifier: "en-US"))
        #expect(RefineInstruction("em português, mais curto")?.targetLocale == Locale(identifier: "pt-BR"))
        #expect(RefineInstruction("en español")?.targetLocale == Locale(identifier: "es-ES"))
        // Two languages named: too ambiguous to pick a target.
        #expect(RefineInstruction("English or Spanish")?.targetLocale == nil)
        // Explicit forms.
        #expect(RefineInstruction("translate this to Spanish")?.targetLocale == Locale(identifier: "es-ES"))
        #expect(RefineInstruction("translate from English to Spanish")?.targetLocale == Locale(identifier: "es-ES"))
        #expect(RefineInstruction("translate, Portuguese")?.targetLocale == Locale(identifier: "pt-BR"))
        #expect(RefineInstruction("traduza para o inglês")?.targetLocale == Locale(identifier: "en-US"))
        #expect(RefineInstruction("traducir al inglés")?.targetLocale == Locale(identifier: "en-US"))
        #expect(RefineInstruction("más corto, en portugués")?.targetLocale == Locale(identifier: "pt-BR"))
        // Merely naming a language is not a translation.
        #expect(RefineInstruction("fix the English grammar")?.targetLocale == nil)
        #expect(RefineInstruction("shorter, keep it Portuguese")?.targetLocale == nil)
        #expect(RefineInstruction("corrigir o português")?.targetLocale == nil)
        #expect(RefineInstruction("melhorar o inglês do texto")?.targetLocale == nil)
        #expect(RefineInstruction("corregir el español")?.targetLocale == nil)
        #expect(RefineInstruction("mejor inglés, más corto")?.targetLocale == nil)
        let long = String(repeating: "a", count: 400)
        #expect(RefineInstruction(long)?.text.count == RefineInstruction.maximumLength)
    }

    @Test func namingTheNoteLanguageIsNotATranslation() throws {
        let portuguese = "talvez enviar o relatório amanhã, não sei se o time já revisou"
        let english = "maybe send the report tomorrow, not sure if the team has reviewed it"
        let spanish = "tal vez enviar el informe mañana, no sé si el equipo ya lo revisó"

        let samePT = try instructedRequest(portuguese, instruction: "mais curto, em português")
        #expect(!samePT.isTranslation)
        #expect(samePT.languagePolicy == .matchNote)
        #expect(try !instructedRequest(english, instruction: "shorter, in English").isTranslation)
        #expect(try !instructedRequest(spanish, instruction: "más corto, en español").isTranslation)

        #expect(try instructedRequest(portuguese, instruction: "in English").isTranslation)
        #expect(try instructedRequest(english, instruction: "para português").isTranslation)
        #expect(try instructedRequest(english, instruction: "al español").isTranslation)
        #expect(try !instructedRequest(english, instruction: "fix the English grammar").isTranslation)
    }

    @Test func paletteQueryParsing() {
        #expect(PaletteCommand.refineInstruction(in: "refine shorter")?.text == "shorter")
        #expect(PaletteCommand.refineInstruction(in: "Refine: more formal")?.text == "more formal")
        #expect(PaletteCommand.refineInstruction(in: "refine")?.text == nil)
        #expect(PaletteCommand.refineInstruction(in: "refine ")?.text == nil)
        #expect(PaletteCommand.refineInstruction(in: "refined text") == nil)
        #expect(PaletteCommand.refineInstruction(in: "keep") == nil)
    }

    @Test func plainRequestKeepsTheDefaultPrompt() throws {
        let request = RefinementRequest(snapshot: NoteSnapshot(noteID: UUID(), revision: 1, text: "rough note"))
        let resolved = RefineLanguageResolver.resolve(request: request)
        #expect(RefinementPrompt.instructions(for: request, resolvedLanguage: resolved)
            == RefinementPrompt.instructions(for: .wholeNote, resolvedLanguage: resolved))
        #expect(try RefinementPrompt.contentPrompt(for: request) == RefinementPrompt.contentPrompt(for: "rough note"))
    }

    @Test func instructedPromptCarriesTheInstructionAsData() throws {
        let request = try instructedRequest("rough note about the export", instruction: "as a bullet list")
        let resolved = RefineLanguageResolver.resolve(request: request)
        let instructions = RefinementPrompt.instructions(for: request, resolvedLanguage: resolved)
        #expect(instructions.hasPrefix(RefinementPrompt.instructedInstructions))
        let prompt = try RefinementPrompt.contentPrompt(for: request)
        #expect(prompt.contains(#"{"content":"rough note about the export","instruction":"as a bullet list"}"#))
    }

    // MARK: - Retry

    @Test func retryRunsOneMoreAttemptForTransientErrors() async throws {
        let attempts = Counter()
        let value = try await RefinementRetry.run(backoff: .zero, isRetryable: { _ in true }) { () async throws -> String in
            if await attempts.increment() == 1 { throw RefinementError.invalidOutput }
            return "ok"
        }
        #expect(value == "ok")
        #expect(await attempts.value == 2)
    }

    @Test func retryIsBoundedAndSkipsPermanentErrors() async {
        let attempts = Counter()
        await #expect(throws: RefinementError.providerFailure) {
            try await RefinementRetry.run(backoff: .zero, isRetryable: { _ in true }) { () async throws -> Int in
                _ = await attempts.increment()
                throw RefinementError.providerFailure
            }
        }
        #expect(await attempts.value == RefinementRetry.maximumAttempts)

        let permanent = Counter()
        await #expect(throws: RefinementError.contextTooLarge) {
            try await RefinementRetry.run(backoff: .zero, isRetryable: { _ in false }) { () async throws -> Int in
                _ = await permanent.increment()
                throw RefinementError.contextTooLarge
            }
        }
        #expect(await permanent.value == 1)
    }

    // MARK: - Helpers

    private func instructedRequest(_ text: String, instruction: String) throws -> RefinementRequest {
        RefinementRequest(
            snapshot: NoteSnapshot(noteID: UUID(), revision: 1, text: text),
            languagePolicy: .matchNote,
            instruction: try #require(RefineInstruction(instruction))
        )
    }
}

private actor Counter {
    private(set) var value = 0

    func increment() -> Int {
        value += 1
        return value
    }
}
