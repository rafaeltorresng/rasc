import Foundation
import Testing
@testable import RascCore

struct MeetingShapeTests {
    // MARK: - Windowing & stateless map-reduce orchestration

    @Test
    func windowingStaysUnderBudgetPreservesOrderAndMatchesStatelessCallCount() async throws {
        let noteID = UUID()
        // Build ~10,000+ bytes of Portuguese & English segments to force multiple 2,000-token windows.
        var segments: [MeetingSegment] = []
        let phrase = "Revisamos o contrato R$ 12.500 com Ana sobre o fluxo checkout_v2 e talvez sexta confirmemos a entrega da API."
        for i in 0..<60 {
            let startMs = Int64(i * 15_000)
            segments.append(
                MeetingSegment(
                    noteID: noteID,
                    track: i.isMultiple(of: 2) ? .you : .others,
                    startMs: startMs,
                    endMs: startMs + 12_000,
                    text: "Trecho \(i): \(phrase) \(phrase)"
                )
            )
        }
        // Shuffle input to confirm planner orders segments chronologically by startMs.
        let shuffled = segments.reversed()
        let windows = MeetingShapePlanner.makeWindows(from: Array(shuffled))

        #expect(windows.count >= 2)
        for window in windows {
            #expect(window.estimatedTokens <= MeetingShapePlanner.defaultWindowTokenBudget)
            let timestamps = window.segments.map(\.startMs)
            #expect(timestamps == timestamps.sorted())
        }
        let allSegmentCounts = windows.reduce(0) { $0 + $1.segments.count }
        #expect(allSegmentCounts == segments.count)

        let fake = FakeMeetingShapeClient(
            extractHandler: { _, index, total in
                "Window \(index + 1)/\(total): Ana revisou checkout_v2 (R$ 12.500)."
            },
            reduceSection: MeetingShapeSection(
                summary: ["Ana revisou o contrato de R$ 12.500 e o fluxo checkout_v2."],
                decisions: [],
                actionItems: ["Confirmar talvez sexta a entrega da API."],
                openQuestions: []
            )
        )
        let service = MeetingShapeService(client: fake)
        let result = try await service.shape(originalNotes: "Notas rápidas: checar Ana", segments: Array(shuffled))

        let extractCalls = await fake.extractCallCount
        let reduceCalls = await fake.reduceCallCount
        #expect(result.windowCount == windows.count)
        #expect(extractCalls == windows.count)
        #expect(reduceCalls == 1)
        #expect(extractCalls + reduceCalls == result.windowCount + 1)
        #expect(result.droppedLineCount == 0)
    }

    @Test
    func oversizedSingleSegmentIsSplitWithinBudget() {
        let noteID = UUID()
        let longText = Array(repeating: "discussion about migration timeline and database safety checks", count: 250)
            .joined(separator: " ")
        let segment = MeetingSegment(noteID: noteID, track: .others, startMs: 1_000, endMs: 30_000, text: longText)

        let windows = MeetingShapePlanner.makeWindows(from: [segment], tokenBudget: 2_000)

        #expect(windows.count >= 2)
        for window in windows {
            #expect(window.estimatedTokens <= 2_000)
        }
    }

    @Test
    func emptyTranscriptWithNotesSkipsMapAndRunsReduceOnce() async throws {
        let fake = FakeMeetingShapeClient(
            reduceSection: MeetingShapeSection(
                summary: ["Review the migration checklist before launch."],
                decisions: [],
                actionItems: [],
                openQuestions: []
            )
        )
        let service = MeetingShapeService(client: fake)
        let result = try await service.shape(
            originalNotes: "Need to review migration checklist before launch",
            segments: []
        )

        #expect(result.windowCount == 0)
        #expect(await fake.extractCallCount == 0)
        #expect(await fake.reduceCallCount == 1)
        #expect(MeetingShapePlanner.preservesVerbatimNotes(
            originalNotes: "Need to review migration checklist before launch",
            in: result.proposedNoteContent
        ))
    }

    @Test
    func emptyNotesAndEmptyTranscriptThrowsNothingToShape() async {
        let service = MeetingShapeService(client: FakeMeetingShapeClient())
        await #expect(throws: MeetingShapeError.nothingToShape) {
            try await service.shape(originalNotes: "   \n  ", segments: [])
        }
    }

    @Test
    func unavailableClientThrowsPlainLanguageReason() async {
        let reason = MeetingShapeAvailability.unsupportedEnvironmentReason
        let fake = FakeMeetingShapeClient(availabilityResult: .unavailable(reason: reason))
        let service = MeetingShapeService(client: fake)

        await #expect(throws: MeetingShapeError.unavailable(reason: reason)) {
            try await service.shape(originalNotes: "Quick note", segments: [])
        }
        #expect(await fake.extractCallCount == 0)
        #expect(await fake.reduceCallCount == 0)
    }

    // MARK: - Formatting, verbatim preservation, and reversibility

    @Test
    func notesStayByteForByteVerbatimIncludingTrailingWhitespaceAndAccents() async throws {
        let noteID = UUID()
        let rawNotes = "rascunho rapido — revisão com José e Cláudia  \n  typo aqui sem ponto   \n"
        let segments = [
            MeetingSegment(
                noteID: noteID,
                track: .you,
                startMs: 12_000,
                endMs: 25_000,
                text: "Ficou combinado revisar a revisão com José e Cláudia na quarta."
            ),
        ]
        let fake = FakeMeetingShapeClient(
            reduceSection: MeetingShapeSection(
                summary: ["Revisão com José e Cláudia combinada para quarta."],
                decisions: ["Fazer a revisão na quarta."],
                actionItems: [],
                openQuestions: []
            )
        )
        let service = MeetingShapeService(client: fake)
        let result = try await service.shape(originalNotes: rawNotes, segments: segments)

        #expect(result.proposedNoteContent.utf8.starts(with: rawNotes.utf8))
        #expect(MeetingShapePlanner.preservesVerbatimNotes(originalNotes: rawNotes, in: result.proposedNoteContent))
        #expect(result.proposedNoteContent.contains("---\n\n## Summary\n"))
        #expect(!result.shapedSection.contains("## Action items"))
        #expect(!result.shapedSection.contains("## Open questions"))

        // Reversibility round-trip compatible with RefinementRevision.
        let draft = MeetingShapePlanner.makeRevisionDraft(for: result)
        let revision = draft.makeRevision(noteID: noteID)
        #expect(revision.beforeContent == rawNotes)
        #expect(revision.afterContent == result.proposedNoteContent)
        #expect(MeetingShapePlanner.revertNoteContent(result.proposedNoteContent, using: revision) == rawNotes)
        #expect(MeetingShapePlanner.revertNoteContent(result.proposedNoteContent + " edited", using: revision) == nil)

        let refinementResult = MeetingShapePlanner.makeRefinementResult(from: result)
        #expect(refinementResult.decision == .changed)
        #expect(refinementResult.kind == .meeting)
        #expect(refinementResult.text == result.proposedNoteContent)
    }

    @Test
    func summaryIsCappedAtThreeBulletsAfterGuardFilteringAndEmptySectionsOmitted() {
        let noteID = UUID()
        let segments = [
            MeetingSegment(
                noteID: noteID,
                track: .others,
                startMs: 0,
                endMs: 10_000,
                text: "We aligned on shipping the new parser, keeping SQLite local, reviewing latency, and updating docs."
            ),
        ]
        let raw = MeetingShapeSection(
            summary: [
                "Aligned on shipping the new parser.",
                "Carlos will rewrite the auth layer.", // hallucinated name -> dropped before cap!
                "Keeping SQLite local.",
                "Reviewing latency.",
                "Updating docs.", // 4th valid bullet -> capped out
            ],
            decisions: [],
            actionItems: ["   ", "-  "],
            openQuestions: []
        )
        let guarded = MeetingShapeGuard.sanitize(raw, originalNotes: "", segments: segments)
        let markdown = MeetingShapePlanner.formatSection(guarded.section)

        #expect(guarded.droppedLineCount == 1)
        #expect(guarded.section.summary == [
            "Aligned on shipping the new parser.",
            "Keeping SQLite local.",
            "Reviewing latency.",
        ])
        #expect(markdown.contains("## Summary"))
        #expect(!markdown.contains("## Decisions"))
        #expect(!markdown.contains("## Action items"))
        #expect(!markdown.contains("## Open questions"))
    }

    @Test
    func availabilityMappingsUsePlainLanguageReasons() {
        #expect(MeetingShapeAvailability.from(.available) == .available)
        #expect(
            MeetingShapeAvailability.from(.unavailable(.unsupportedEnvironment)).reason?
                .contains("macOS 26") == true
        )
        #expect(
            MeetingShapeAvailability.from(.unavailable(.appleIntelligenceNotEnabled)).reason?
                .contains("Apple Intelligence") == true
        )
        #expect(
            MeetingShapeAvailability.from(.unavailable(.deviceNotEligible)).reason?
                .contains("requires a Mac") == true
        )
        #expect(
            MeetingShapeAvailability.from(.unavailable(.modelNotReady)).reason?
                .contains("getting ready") == true
        )
    }

    @Test
    func guardBlocksTimestampNumberLeakButAllowsMatchingTimestampReference() {
        let noteID = UUID()
        let segments = [
            MeetingSegment(
                noteID: noteID,
                track: .others,
                startMs: 312_000, // 05:12
                endMs: 325_000,
                text: "Let's keep the current export format without extra flags."
            ),
        ]
        let raw = MeetingShapeSection(
            summary: [
                "Keep the current export format [05:12].", // valid timestamp in formatted transcript
                "Support 12 extra flags.", // hallucinated number matching timestamp seconds
                "Budget cap is $5.", // hallucinated money matching timestamp minutes
            ]
        )
        let guarded = MeetingShapeGuard.sanitize(raw, originalNotes: "", segments: segments)
        #expect(guarded.droppedLineCount == 2)
        #expect(guarded.section.summary == ["Keep the current export format [05:12]."])
    }

    @Test
    func guardDropsMultiWordHallucinatedCombinationAndBoldOwner() {
        let noteID = UUID()
        let segments = [
            MeetingSegment(
                noteID: noteID,
                track: .others,
                startMs: 0,
                endMs: 10_000,
                text: "Falei com o João sobre o rascunho e o Pedro Silva mandou o link."
            ),
        ]
        let raw = MeetingShapeSection(
            actionItems: [
                "João e Pedro Silva revisam o rascunho.", // valid
                "João Silva revisa o rascunho.", // invented combination!
                "**Carlos**: enviar orçamento.", // bold hallucinated owner!
            ]
        )
        let guarded = MeetingShapeGuard.sanitize(raw, originalNotes: "", segments: segments)
        #expect(guarded.droppedLineCount == 2)
        #expect(guarded.section.actionItems == ["João e Pedro Silva revisam o rascunho."])
    }

    @Test
    func guardCatchesUncertaintyHedgeLoss() {
        let noteID = UUID()
        let segments = [
            MeetingSegment(
                noteID: noteID,
                track: .others,
                startMs: 0,
                endMs: 10_000,
                text: "Maybe Friday we ship the migration fix. Talvez sexta a gente feche o escopo."
            ),
        ]
        let raw = MeetingShapeSection(
            decisions: [
                "Ship the migration fix Friday.", // lost "maybe" -> dropped
                "Fechar o escopo sexta.", // lost "talvez" -> dropped
                "Maybe Friday we ship the migration fix.", // hedge preserved -> kept
                "Talvez sexta fechemos o escopo.", // hedge preserved -> kept
            ]
        )
        let guarded = MeetingShapeGuard.sanitize(raw, originalNotes: "", segments: segments)
        #expect(guarded.droppedLineCount == 2)
        #expect(guarded.section.decisions == [
            "Maybe Friday we ship the migration fix.",
            "Talvez sexta fechemos o escopo.",
        ])
    }

    @Test
    func guardAllowsLowercaseAsrNameMatchAndRejectsRelativeDeadlineHallucination() {
        let noteID = UUID()
        let segments = [
            MeetingSegment(
                noteID: noteID,
                track: .others,
                startMs: 0,
                endMs: 10_000,
                text: "falei com a ana e o joao sobre o relatorio de vendas."
            ),
        ]
        let raw = MeetingShapeSection(
            actionItems: [
                "Ana e João revisam o relatório de vendas.", // matches lowercase ASR tokens
                "Ana entrega o relatório amanhã.", // hallucinated relative deadline
                "João envia o relatório tomorrow.", // hallucinated EN relative deadline
            ]
        )
        let guarded = MeetingShapeGuard.sanitize(raw, originalNotes: "", segments: segments)
        #expect(guarded.droppedLineCount == 2)
        #expect(guarded.section.actionItems == ["Ana e João revisam o relatório de vendas."])
    }

    // MARK: - 10-meeting synthetic PT/EN evaluation suite

    @Test
    func tenMeetingSyntheticPtEnEvaluationDropsAllHallucinationsAndPreservesValidLines() async throws {
        let cases = Self.syntheticMeetings
        #expect(cases.count == 10)
        #expect(cases.filter { $0.language == "pt-BR" }.count == 5)
        #expect(cases.filter { $0.language == "en" }.count == 5)

        var totalValidExpected = 0
        var totalValidKept = 0
        var totalHallucinatedInjected = 0
        var totalDropped = 0

        for meeting in cases {
            let fake = FakeMeetingShapeClient(
                extractHandler: { _, index, _ in
                    "Extract \(index + 1): \(meeting.name)"
                },
                reduceSection: meeting.modelOutput
            )
            let service = MeetingShapeService(client: fake)
            let result = try await service.shape(
                originalNotes: meeting.originalNotes,
                segments: meeting.segments
            )

            // 1. User notes remain byte-for-byte verbatim at top.
            #expect(
                MeetingShapePlanner.preservesVerbatimNotes(
                    originalNotes: meeting.originalNotes,
                    in: result.proposedNoteContent
                ),
                "Original notes altered in \(meeting.name)"
            )

            // 2. Summary strictly capped at <= 3 bullets.
            #expect(result.section.summary.count <= 3, "Summary exceeded 3 bullets in \(meeting.name)")

            // 3. Reversibility via RefinementRevision.
            let draft = MeetingShapePlanner.makeRevisionDraft(for: result)
            let revision = draft.makeRevision(noteID: meeting.noteID)
            #expect(
                MeetingShapePlanner.revertNoteContent(result.proposedNoteContent, using: revision) == meeting.originalNotes,
                "Revert failed in \(meeting.name)"
            )

            // 4. Every valid line survived; every hallucinated line dropped.
            let survivingLines = result.section.summary
                + result.section.decisions
                + result.section.actionItems
                + result.section.openQuestions

            #expect(
                result.droppedLineCount == meeting.hallucinatedCount,
                "[\(meeting.name)] expected \(meeting.hallucinatedCount) drops, got \(result.droppedLineCount); surviving: \(survivingLines)"
            )
            #expect(
                result.section == meeting.expectedSection,
                "[\(meeting.name)] section mismatch.\nExpected: \(meeting.expectedSection)\nActual: \(result.section)"
            )

            for forbidden in meeting.forbiddenSubstrings {
                #expect(
                    !result.shapedSection.localizedCaseInsensitiveContains(forbidden),
                    "[\(meeting.name)] forbidden hallucination '\(forbidden)' survived in:\n\(result.shapedSection)"
                )
            }

            totalValidExpected += meeting.expectedSection.summary.count
                + meeting.expectedSection.decisions.count
                + meeting.expectedSection.actionItems.count
                + meeting.expectedSection.openQuestions.count
            totalValidKept += survivingLines.count
            totalHallucinatedInjected += meeting.hallucinatedCount
            totalDropped += result.droppedLineCount
        }

        #expect(totalValidKept == totalValidExpected)
        #expect(totalDropped == totalHallucinatedInjected)
    }

    // MARK: - Synthetic evaluation fixtures (5 PT-BR + 5 EN)

    private struct EvalMeeting {
        let name: String
        let language: String
        let noteID: UUID
        let originalNotes: String
        let segments: [MeetingSegment]
        let modelOutput: MeetingShapeSection
        let expectedSection: MeetingShapeSection
        let hallucinatedCount: Int
        let forbiddenSubstrings: [String]
    }

    private static var syntheticMeetings: [EvalMeeting] {
        [
            ptBudgetSync(),
            ptMigrationPlanning(),
            ptHiringDebrief(),
            ptClientOnboarding(),
            ptReleaseRetro(),
            enArchitectureReview(),
            enPricingAlignment(),
            enIncidentPostmortem(),
            enSprintKickoff(),
            enDesignCritique(),
        ]
    }

    private static func ptBudgetSync() -> EvalMeeting {
        let id = UUID()
        let notes = "orçamento Q1 — rever R$ 45.000 com Mariana  \n"
        let segments = [
            MeetingSegment(noteID: id, track: .you, startMs: 0, endMs: 14_000, text: "Mariana, o teto continua em R$ 45.000 ou sobe 10% para março?"),
            MeetingSegment(noteID: id, track: .others, startMs: 15_000, endMs: 32_000, text: "Acho que mantemos R$ 45.000 e revisamos dia 18/03. Talvez sexta o financeiro confirme."),
        ]
        return EvalMeeting(
            name: "PT-1 Orçamento",
            language: "pt-BR",
            noteID: id,
            originalNotes: notes,
            segments: segments,
            modelOutput: MeetingShapeSection(
                summary: [
                    "Mariana avaliou manter o orçamento em R$ 45.000.",
                    "Aumento de 25% aprovado pela diretoria.", // hallucinated %
                ],
                decisions: [
                    "Talvez sexta o financeiro confirme o valor.",
                    "Teto alterado para R$ 60.000.", // hallucinated money
                ],
                actionItems: [
                    "Revisar o orçamento em 18/03.",
                    "Roberto envia a planilha atualizada.", // hallucinated name
                ],
                openQuestions: [
                    "O teto sobe 10% para março?",
                ]
            ),
            expectedSection: MeetingShapeSection(
                summary: ["Mariana avaliou manter o orçamento em R$ 45.000."],
                decisions: ["Talvez sexta o financeiro confirme o valor."],
                actionItems: ["Revisar o orçamento em 18/03."],
                openQuestions: ["O teto sobe 10% para março?"]
            ),
            hallucinatedCount: 3,
            forbiddenSubstrings: ["25%", "60.000", "Roberto"]
        )
    }

    private static func ptMigrationPlanning() -> EvalMeeting {
        let id = UUID()
        let notes = "migração v13_meeting_notes — testar backup\n"
        let segments = [
            MeetingSegment(noteID: id, track: .you, startMs: 5_000, endMs: 20_000, text: "Rafael abriu o PR-177 com a migration v13_meeting_notes e cobertura de 92%."),
            MeetingSegment(noteID: id, track: .others, startMs: 21_000, endMs: 40_000, text: "Boa, Beatriz vai rodar o smoke test na quinta-feira antes da release v0.3.0."),
        ]
        return EvalMeeting(
            name: "PT-2 Migração",
            language: "pt-BR",
            noteID: id,
            originalNotes: notes,
            segments: segments,
            modelOutput: MeetingShapeSection(
                summary: [
                    "Rafael abriu o PR-177 com v13_meeting_notes e cobertura de 92%.",
                    "Beatriz roda smoke test antes da release v0.3.0.",
                ],
                decisions: [
                    "Manter v13_meeting_notes até validar backup.",
                    "Publicar v0.4.0 na segunda-feira.", // hallucinated version + weekday
                ],
                actionItems: [
                    "Beatriz rodar smoke test na quinta-feira.",
                    "Thiago revisar o PR-199.", // hallucinated name + PR id
                ],
                openQuestions: []
            ),
            expectedSection: MeetingShapeSection(
                summary: [
                    "Rafael abriu o PR-177 com v13_meeting_notes e cobertura de 92%.",
                    "Beatriz roda smoke test antes da release v0.3.0.",
                ],
                decisions: ["Manter v13_meeting_notes até validar backup."],
                actionItems: ["Beatriz rodar smoke test na quinta-feira."],
                openQuestions: []
            ),
            hallucinatedCount: 2,
            forbiddenSubstrings: ["v0.4.0", "segunda-feira", "Thiago", "PR-199"]
        )
    }

    private static func ptHiringDebrief() -> EvalMeeting {
        let id = UUID()
        let notes = "debrief vaga backend — Camila\n"
        let segments = [
            MeetingSegment(noteID: id, track: .others, startMs: 0, endMs: 18_000, text: "Gostei da Camila na parte de SQLite e concorrência. Faltou alinhar pretensão de R$ 18.000."),
            MeetingSegment(noteID: id, track: .you, startMs: 19_000, endMs: 36_000, text: "Pode ser que avancemos com ela, mas precisamos checar com o Lucas na terça."),
        ]
        return EvalMeeting(
            name: "PT-3 Contratação",
            language: "pt-BR",
            noteID: id,
            originalNotes: notes,
            segments: segments,
            modelOutput: MeetingShapeSection(
                summary: [
                    "Camila foi bem em SQLite e concorrência.",
                    "A vaga paga R$ 22.000 em julho.", // hallucinated money + month
                ],
                decisions: [],
                actionItems: [
                    "Checar com Lucas na terça.",
                    "Fernanda agendar entrevista final em 2026-12-30.", // hallucinated name + ISO date
                ],
                openQuestions: [
                    "A pretensão de R$ 18.000 fecha dentro do budget?",
                ]
            ),
            expectedSection: MeetingShapeSection(
                summary: ["Camila foi bem em SQLite e concorrência."],
                decisions: [],
                actionItems: ["Checar com Lucas na terça."],
                openQuestions: ["A pretensão de R$ 18.000 fecha dentro do budget?"]
            ),
            hallucinatedCount: 2,
            forbiddenSubstrings: ["22.000", "julho", "Fernanda", "2026-12-30"]
        )
    }

    private static func ptClientOnboarding() -> EvalMeeting {
        let id = UUID()
        let notes = "onboarding ACME — dúvidas de SSO  "
        let segments = [
            MeetingSegment(noteID: id, track: .others, startMs: 0, endMs: 22_000, text: "O time da ACME precisa migrar 350 contas até 2026-01-15."),
            MeetingSegment(noteID: id, track: .you, startMs: 23_000, endMs: 44_000, text: "Enviamos o guia https://docs.rasc.app/sso e validamos em 14h30 com o Gabriel."),
        ]
        return EvalMeeting(
            name: "PT-4 Onboarding",
            language: "pt-BR",
            noteID: id,
            originalNotes: notes,
            segments: segments,
            modelOutput: MeetingShapeSection(
                summary: [
                    "ACME precisa migrar 350 contas até 2026-01-15.",
                    "Validação marcada às 14h30 com Gabriel.",
                ],
                decisions: [
                    "Compartilhar o guia https://docs.rasc.app/sso.",
                ],
                actionItems: [
                    "Gabriel acompanhar as 350 contas.",
                    "Enviar link https://evil.example/sso amanhã.", // hallucinated URL + relative deadline
                ],
                openQuestions: [
                    "Existem dúvidas de SSO pendentes?",
                    "Precisamos migrar 900 contas?", // hallucinated number
                ]
            ),
            expectedSection: MeetingShapeSection(
                summary: [
                    "ACME precisa migrar 350 contas até 2026-01-15.",
                    "Validação marcada às 14h30 com Gabriel.",
                ],
                decisions: ["Compartilhar o guia https://docs.rasc.app/sso."],
                actionItems: ["Gabriel acompanhar as 350 contas."],
                openQuestions: ["Existem dúvidas de SSO pendentes?"]
            ),
            hallucinatedCount: 2,
            forbiddenSubstrings: ["evil.example", "amanhã", "900"]
        )
    }

    private static func ptReleaseRetro() -> EvalMeeting {
        let id = UUID()
        let notes = "retro 0.2.9 — latência de voz\n\n"
        let segments = [
            MeetingSegment(noteID: id, track: .you, startMs: 0, endMs: 20_000, text: "O uso de memória caiu 18% após corrigir o VoiceModel e o erro #174 sumiu."),
            MeetingSegment(noteID: id, track: .others, startMs: 21_000, endMs: 42_000, text: "Em português ainda temos 22% de WER. Talvez em janeiro testemos outro modelo com o Diego."),
        ]
        return EvalMeeting(
            name: "PT-5 Retro",
            language: "pt-BR",
            noteID: id,
            originalNotes: notes,
            segments: segments,
            modelOutput: MeetingShapeSection(
                summary: [
                    "Memória caiu 18% e o erro #174 foi resolvido.",
                    "WER em português segue em 22%.",
                ],
                decisions: [
                    "Corrigir VoiceModel resolveu o erro #174.",
                    "Trocar modelo em fevereiro com Marcelo.", // hallucinated month + name
                ],
                actionItems: [
                    "Talvez em janeiro testar outro modelo com Diego.",
                    "Fechar o ticket #888 antes de sexta.", // hallucinated ticket + weekday
                ],
                openQuestions: []
            ),
            expectedSection: MeetingShapeSection(
                summary: [
                    "Memória caiu 18% e o erro #174 foi resolvido.",
                    "WER em português segue em 22%.",
                ],
                decisions: ["Corrigir VoiceModel resolveu o erro #174."],
                actionItems: ["Talvez em janeiro testar outro modelo com Diego."],
                openQuestions: []
            ),
            hallucinatedCount: 2,
            forbiddenSubstrings: ["fevereiro", "Marcelo", "#888", "sexta"]
        )
    }

    private static func enArchitectureReview() -> EvalMeeting {
        let id = UUID()
        let notes = "meeting shape arch — keep FoundationModels macOS 26 only  "
        let segments = [
            MeetingSegment(noteID: id, track: .you, startMs: 0, endMs: 18_000, text: "We should keep windowing around 2000 tokens for meeting_shape_guard."),
            MeetingSegment(noteID: id, track: .others, startMs: 19_000, endMs: 38_000, text: "Agreed. Sarah mentioned macOS 15 must still launch cleanly with zero crashes."),
        ]
        return EvalMeeting(
            name: "EN-1 Architecture",
            language: "en",
            noteID: id,
            originalNotes: notes,
            segments: segments,
            modelOutput: MeetingShapeSection(
                summary: [
                    "Keep windowing around 2000 tokens for meeting_shape_guard.",
                    "Sarah confirmed macOS 15 must still launch cleanly.",
                ],
                decisions: [
                    "Keep FoundationModels gated behind macOS 26.",
                    "Raise target to macOS 26 next week.", // hallucinated relative deadline
                ],
                actionItems: [
                    "David will refactor audio_tap_engine.", // hallucinated name + identifier
                ],
                openQuestions: []
            ),
            expectedSection: MeetingShapeSection(
                summary: [
                    "Keep windowing around 2000 tokens for meeting_shape_guard.",
                    "Sarah confirmed macOS 15 must still launch cleanly.",
                ],
                decisions: ["Keep FoundationModels gated behind macOS 26."],
                actionItems: [],
                openQuestions: []
            ),
            hallucinatedCount: 2,
            forbiddenSubstrings: ["next week", "David", "audio_tap_engine"]
        )
    }

    private static func enPricingAlignment() -> EvalMeeting {
        let id = UUID()
        let notes = "pricing sync — annual tier?"
        let segments = [
            MeetingSegment(noteID: id, track: .others, startMs: 0, endMs: 20_000, text: "Current annual plan is $120 and churn dropped 4.5% in October."),
            MeetingSegment(noteID: id, track: .you, startMs: 21_000, endMs: 42_000, text: "Maybe Friday Claire shares the breakdown for EU pricing at €99."),
        ]
        return EvalMeeting(
            name: "EN-2 Pricing",
            language: "en",
            noteID: id,
            originalNotes: notes,
            segments: segments,
            modelOutput: MeetingShapeSection(
                summary: [
                    "Annual plan is $120 with churn down 4.5% in October.",
                    "Annual plan increased to $180.", // hallucinated money
                ],
                decisions: [
                    "Maybe Friday Claire shares the EU pricing breakdown at €99.",
                    "Friday Claire launches the €99 plan.", // hedge loss!
                ],
                actionItems: [
                    "Kevin updates the Stripe coupon by 12/05.", // hallucinated name + date
                ],
                openQuestions: [
                    "Should we keep the annual tier at $120?",
                ]
            ),
            expectedSection: MeetingShapeSection(
                summary: ["Annual plan is $120 with churn down 4.5% in October."],
                decisions: ["Maybe Friday Claire shares the EU pricing breakdown at €99."],
                actionItems: [],
                openQuestions: ["Should we keep the annual tier at $120?"]
            ),
            hallucinatedCount: 3,
            forbiddenSubstrings: ["$180", "Friday Claire launches", "Kevin", "12/05"]
        )
    }

    private static func enIncidentPostmortem() -> EvalMeeting {
        let id = UUID()
        let notes = "INC-402 postmortem — queue stall\n"
        let segments = [
            MeetingSegment(noteID: id, track: .you, startMs: 0, endMs: 25_000, text: "INC-402 started at 09:15 and lasted 17 minutes before Hannah rolled back PR-205."),
            MeetingSegment(noteID: id, track: .others, startMs: 26_000, endMs: 45_000, text: "Root cause was missing retry backoff in syncWorker. No data was lost."),
        ]
        return EvalMeeting(
            name: "EN-3 Postmortem",
            language: "en",
            noteID: id,
            originalNotes: notes,
            segments: segments,
            modelOutput: MeetingShapeSection(
                summary: [
                    "INC-402 lasted 17 minutes starting at 09:15.",
                    "Hannah rolled back PR-205; root cause was missing retry backoff in syncWorker.",
                ],
                decisions: [
                    "No data was lost during INC-402.",
                    "Outage lasted 45 minutes on Thursday.", // hallucinated number + weekday
                ],
                actionItems: [
                    "Add retry backoff in syncWorker.",
                    "Mark will close INC-499.", // hallucinated name + ID
                ],
                openQuestions: []
            ),
            expectedSection: MeetingShapeSection(
                summary: [
                    "INC-402 lasted 17 minutes starting at 09:15.",
                    "Hannah rolled back PR-205; root cause was missing retry backoff in syncWorker.",
                ],
                decisions: ["No data was lost during INC-402."],
                actionItems: ["Add retry backoff in syncWorker."],
                openQuestions: []
            ),
            hallucinatedCount: 2,
            forbiddenSubstrings: ["45 minutes", "Thursday", "Mark", "INC-499"]
        )
    }

    private static func enSprintKickoff() -> EvalMeeting {
        let id = UUID()
        let notes = "sprint kickoff — focus on search latency\n"
        let segments = [
            MeetingSegment(noteID: id, track: .others, startMs: 0, endMs: 19_000, text: "Goal is p95 under 80 ms before 2026-02-01. Oliver owns the FTS benchmark."),
            MeetingSegment(noteID: id, track: .you, startMs: 20_000, endMs: 39_000, text: "I will check issue #312 after the call. Possibly we ship v1.4.0 in February."),
        ]
        return EvalMeeting(
            name: "EN-4 Sprint Kickoff",
            language: "en",
            noteID: id,
            originalNotes: notes,
            segments: segments,
            modelOutput: MeetingShapeSection(
                summary: [
                    "Target p95 under 80 ms before 2026-02-01.",
                    "Oliver owns the FTS benchmark.",
                ],
                decisions: [
                    "Possibly ship v1.4.0 in February.",
                    "Guaranteed launch of v1.5.0 in March.", // hallucinated version + month
                ],
                actionItems: [
                    "Check issue #312 after the call.",
                    "Emily will ship PR-312 tomorrow.", // hallucinated name + PR + relative deadline
                ],
                openQuestions: []
            ),
            expectedSection: MeetingShapeSection(
                summary: [
                    "Target p95 under 80 ms before 2026-02-01.",
                    "Oliver owns the FTS benchmark.",
                ],
                decisions: ["Possibly ship v1.4.0 in February."],
                actionItems: ["Check issue #312 after the call."],
                openQuestions: []
            ),
            hallucinatedCount: 2,
            forbiddenSubstrings: ["v1.5.0", "March", "Emily", "PR-312", "tomorrow"]
        )
    }

    private static func enDesignCritique() -> EvalMeeting {
        let id = UUID()
        let notes = "notch capsule critique — keep it quiet  \n"
        let segments = [
            MeetingSegment(noteID: id, track: .you, startMs: 0, endMs: 16_000, text: "Animation should stay under 250 ms and Daniel noted Reduce Motion needs cross-fade."),
            MeetingSegment(noteID: id, track: .others, startMs: 17_000, endMs: 36_000, text: "No copper at rest. Maybe Monday we test on the external monitor with Grace."),
        ]
        return EvalMeeting(
            name: "EN-5 Design Critique",
            language: "en",
            noteID: id,
            originalNotes: notes,
            segments: segments,
            modelOutput: MeetingShapeSection(
                summary: [
                    "Keep animation under 250 ms with no copper at rest.",
                    "Daniel noted Reduce Motion needs cross-fade.",
                ],
                decisions: [
                    "No copper at rest.",
                ],
                actionItems: [
                    "Maybe Monday test on the external monitor with Grace.",
                    "Sophia updates animation timing to 600 ms.", // hallucinated name + number
                ],
                openQuestions: [
                    "Will the external monitor test run Monday with Grace?",
                    "Should we ship copper badges on 04/22?", // hallucinated numeric date
                ]
            ),
            expectedSection: MeetingShapeSection(
                summary: [
                    "Keep animation under 250 ms with no copper at rest.",
                    "Daniel noted Reduce Motion needs cross-fade.",
                ],
                decisions: ["No copper at rest."],
                actionItems: ["Maybe Monday test on the external monitor with Grace."],
                openQuestions: ["Will the external monitor test run Monday with Grace?"]
            ),
            hallucinatedCount: 2,
            forbiddenSubstrings: ["Sophia", "600", "04/22"]
        )
    }
}

private actor FakeMeetingShapeClient: MeetingShapeModelClient {
    let availabilityResult: MeetingShapeAvailability
    let extractHandler: @Sendable (String, Int, Int) -> String
    let reduceSection: MeetingShapeSection

    private(set) var extractCallCount = 0
    private(set) var reduceCallCount = 0

    init(
        availabilityResult: MeetingShapeAvailability = .available,
        extractHandler: @escaping @Sendable (String, Int, Int) -> String = { text, _, _ in text },
        reduceSection: MeetingShapeSection = MeetingShapeSection()
    ) {
        self.availabilityResult = availabilityResult
        self.extractHandler = extractHandler
        self.reduceSection = reduceSection
    }

    func availability() async -> MeetingShapeAvailability {
        availabilityResult
    }

    func extractWindow(transcriptText: String, windowIndex: Int, totalWindows: Int) async throws -> String {
        extractCallCount += 1
        return extractHandler(transcriptText, windowIndex, totalWindows)
    }

    func reduce(notes: String, windowExtracts: [String]) async throws -> MeetingShapeSection {
        reduceCallCount += 1
        return reduceSection
    }
}
