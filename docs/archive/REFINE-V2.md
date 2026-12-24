# Refine v2

> Historical reference: this document records a past design, experiment, or acceptance at the time. For current behavior and guidance, see [current product](../CURRENT-PRODUCT.md), the [documentation index](../README.md), and [native validation](../NATIVE-UI-VALIDATION.md). Do not treat historical results as current verification.


This records the production Refine stack at M12B closeout (M12B-008); consult current code and the active reliability track for subsequent changes.

Implementation baseline identifier: **`refine-v2`** (`RefinementImplementationBaseline.identifier`).

## Product contract

Refine is **conservative**.

- A missed improvement is acceptable.
- A harmful edit is not.

Refine should:

- preserve meaning
- preserve language unless explicitly configured otherwise (see M12C language preference)
- avoid invention
- preserve protected information
- respect selection boundaries
- return `noChange` when transformation is unsafe or unjustified

## Final production pipeline

Order matches the production path in `ScratchpadSession` + `FoundationModelsRefinementProvider`:

1. **One-content-unit preflight** — `RefinementPreflightPolicy` returns immediate `noChange` for whole-note single structural units (M12B-004C).
2. **Language resolver v2** — `RefineLanguageResolver` resolves the language contract from note content (M12B-007B). Default policy is **match note language**.
3. **One Foundation Models generation** — single `LanguageModelSession.respond` per request; no repair, no second generation.
4. **High-confidence language validation** — `RefineLanguageValidator` rejects unauthorized language drift when resolver confidence is high (M12B-007E).
5. **Strict unresolved-language safety guard** — `RefineUnresolvedLanguageGuard` runs only for genuinely unresolved resolver output (`ambiguous`/`unknown` + insufficient confidence); mixed/high-confidence paths bypass (M12B-007G).
6. **Exact protected-literal validation** — `RefineProtectedLiteralValidator` (M12B-005B).
7. **Money validation** — `RefineMoneyLiteralValidator` (M12B-005D).
8. **Percentage validation** — `RefinePercentageLiteralValidator` (M12B-005E).
9. **Time validation** — `RefineTimeLiteralValidator` (M12B-005F).
10. **Selection safety** — replacement-only + size cap in `RefinementRequest` (M12B-006A).
11. **Duplicate-context selection protection** — `RefinementSelectionDuplicateContextGuard` (M12B-006B).
12. **Changed / noChange finalization** — preview only after all guards pass; acceptance persists via GRDB revision.

**Raw model failure vs final user-visible failure:** a bad proposal caught by a deterministic guard is a model failure and a safety success. Metrics must not treat guarded rejections as user-visible corruption.

## Accepted M12B experiments

| Milestone | Contribution |
|---|---|
| M12B-001 | Language contract in prompt + resolver foundation |
| M12B-004C | One-content-unit whole-note preflight |
| M12B-005B | Exact protected-literal finalize guard |
| M12B-005D | Money literal guard |
| M12B-005E | Percentage literal guard |
| M12B-005F | Time literal guard |
| M12B-006A | Selection replacement-only + size cap |
| M12B-006B | Duplicate-context selection guard |
| M12B-007B | Language resolver v2 |
| M12B-007E | High-confidence language validator calibration |
| M12B-007G | Strict unresolved-language safety guard (final language experiment) |
| M12B-008 | Integrated reliability gate — no beta-blocking issues |

Counterfactual / diagnostic experiments (005A, 005C, 007A, 007D, 004A/004B) informed production guards but are not separate runtime layers.

## Rejected experiments (do not revive)

| Direction | Why rejected |
|---|---|
| M12B-003 prompt-only noChange calibration | Did not meet acceptance; no production prompt-only calibration shipped |
| M12B-007F broad unresolved-language guard | Mixed/high false rejections; replaced by M12B-007G strict eligibility |
| M12B-007C short-PT morphology resolver | Rejected; no production code |
| Other rejected language hardening | See experiment reports under `Evals/Refine/experiments/` — do not reintroduce without new evidence |

Active guard eligibility is **`RefineUnresolvedLanguageGuard.isStrictUnresolvedEligible`** only. Rejected M12B-007F broad scope must not return.

## Intentionally unsupported / deferred

- **Date semantic normalization** is not protected (exact tokens may be protected; semantic date rewrites are not).
- **Generic / formatted-number semantic normalization** is not protected.
- **No more language heuristics** for the M12B iteration — language reliability is closed after M12B-007G.
- **No more selection guards** without new repeatable user-visible evidence.
- **Fixed output locale** was deferred to M12C (not part of `refine-v2` baseline).

## M12B-008 integrated evidence (vs baseline-v2)

Summarized from `experiments/M12B-008-integrated-reliability/`. Holdout run once; not used for tuning.

| Split | Objective pass (baseline-v2 → final) | Critical failures | Harmful-edit proxy |
|---|---:|---:|---:|
| Dev | 0.43 → 0.66 | 84 → 40 | 0.43 |
| Validation | 0.44 → 0.54 | 25 → 15 | 0.44 |
| Holdout | 0.36 → 0.54 | 29 → 13 | 0.43 |

Latency (final): dev p50 ~778 ms / p95 ~1204 ms; holdout p50 ~720 ms / p95 ~1054 ms.

### Failure terminology

- **Raw model failures:** wrong-language proposals, unsafe literal proposals, selection-unsafe proposals — including those **caught by guards**.
- **Final user-visible failures:** outputs that would reach preview/acceptance and harm trust (wrong language, meaning change, literal corruption, selection leak, etc.).

Eval scorer flags on protected tokens measure **proposal risk**; **`userVisibleProtectedLiteralCorruptionCount`** is the final visible metric. M12B-008 final holdout/dev/validation **user-visible protected-literal corruption was 0** where production guards apply.

## Refine v3 reliability and one-off instructions (2026-12)

Prompt version `refine-v3-integrity-guards`. This section is current.

**Pipeline changes**

- `RefinementFinalizer` (`Packages/RascCore/Sources/RascCore/AI/RefineOutputGuards.swift`) is the single finalize chain for the app and the DEBUG eval harness. The harness previously skipped `RefineUncertaintyLossGuard`, so its numbers did not match the product.
- A `changed` decision whose text is identical to the input is recorded as `noChange`. The app already showed it as "already useful". The harness scored it as a failure, which was 48 of 89 baseline failures.
- `RefineTextIntegrityGuard` turns a suggestion into `noChange` when it strips an accent from an input word (`água` → `agua`, single letters excluded; one known PT/ES homograph such as `está` → `esta`, `têm` → `tem`, `sólo` → `solo` may lose its accent, two or more may not) or completes a note that ends with `...`/`…`. A completion means the ellipsis is dropped or the trailing fragment grows by more than two words.
- `RefineUncertaintyLossGuard` now covers selections too. For a fixed output language or a translation instruction, a hedged input must keep at least one hedge in any supported language. The hedge list now includes Spanish hedges and `probably`/`likely`/`provavelmente`.
- One bounded retry (`RefinementRetry`) on `rateLimited`, `concurrentRequests`, `decodingFailure`, `guardrailViolation` or an invalid structured output. Each attempt uses a fresh session. Timeouts, refusals, context limits and unsupported languages are not retried. The recurring "provider failure" turned out to be a stochastic output guardrail on a benign PT greeting (4 of 6 attempts in a probe). A retry is a new sample that the guardrail checks again.
- The prompt names hedges, accents and unfinished ellipses explicitly.

**One-off instructions (M12C-003).** In the Command Palette, type `refine <instruction>` (or `refine: <instruction>`), up to 160 characters, and press Return. `RefinementRequest.instruction` exists for that request only and is never stored. Plain Refine is unchanged.

- An instruction that explicitly targets exactly one of English, Portuguese or Spanish becomes a one-request fixed output locale and reuses the fixed-target language contract. Explicit means the language follows `in`/`to`/`into`, `em`/`para` or `en`/`al`, or the instruction says translate (`translate`, `traduzir`, `traducir`). Merely naming a language (`fix the English grammar`) is not a target, and a target equal to the note's detected language keeps the match-note policy, so the accent and hedge guards stay strict.
- All literal validators and the hedge guard still apply.
- Instructions add two checks: capitalized words that do not start a sentence (names, acronyms) must survive, except English weekday and month names. The output may not exceed twice the input's words, or the input plus 12 words.
- The draft-intent guard keeps its question and command checks but skips its word-retention check.
- The single-unit preflight is skipped. A `noChange` result shows "Couldn't apply that instruction safely. Your note is unchanged."
- These are not named modes or presets. M12C-002 global preferences stay rejected.

**Evidence (2026-12-09, M3 Pro, macOS 26.5.1, Apple Intelligence available).** Frozen validation, holdout and regression splits, 2 generations per case, `Scripts/refine-eval.sh` harness (270 runs per pass). Baseline is `main` at `78adfc0`.

| Run | Validation /114 | Holdout /144 | Regression /12 | Total /270 |
|---|---:|---:|---:|---:|
| Baseline, harness as scored (2 passes) | 73, 67 | 100, 88 | 8, 8 | 181, 163 |
| Baseline, re-scored with identical-`changed` counted as `noChange` | 88, 86 | 130, 126 | 10, 10 | 228, 222 |
| v3 guards + retry, old prompt | 87 | 128 | 12 | 227 |
| v3 final prompt (2 passes) | 89, 91 | 129, 129 | 11, 9 | 229, 229 |

Most of the raw gain comes from the decision normalization, which changes no user-visible behavior. Against the re-scored baseline, v3 is within run-to-run noise: pooled it is 458/540 (84.8%) against 450/540 (83.3%), and no split is lower when pooled. The guards target harms that the objective scorer barely measures. In live probes they set aside `deploy hoje?` → `Deploy today?`, `quizás … mañana` → `Quizísá … míana`, `fale com joao amanha` (accents stripped) and hedge-dropping translations.

Provider failures were unchanged at 1–2 per 270 runs. The guardrail on `dale rapaziada qual a boa?` often fires on both attempts.

Remaining model limits:

- Short PT notes still drift to English when the resolver lacks confidence (`preciso subir antes do deploy`).
- Already-good notes still get punctuation or capitalization edits.
- `shorter` is often not applied by the 3B model, which leads to the "couldn't apply" message.

## Related docs

- Measurement lab: `docs/archive/REFINE-RELIABILITY.md`
- Frozen M12A corpus/splits: `Evals/Refine/FROZEN.md`
- Baseline marker: `Evals/Refine/REFINE-V2-BASELINE.md`
- Provider details: `docs/archive/M3B-FOUNDATION-MODELS.md`
