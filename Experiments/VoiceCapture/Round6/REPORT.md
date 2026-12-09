# Round 6 — custom vocabulary and live partial text

**Date:** 2026-12-09 · **Branch:** `spike/voice-vocabulary-streaming` (base `main @ 78adfc0`) · **Machine:** Apple M3 Pro (Mac15,6, 18 GB), macOS 26.5.1, Swift 6.2.3
**Engine:** shipped pack `fluidParakeetPro` rev `3b9d38a9…` (APFS-cloned to scratch), FluidAudio `386f719` (app pin), Core ML `cpuAndNeuralEngine`, Release.
"Batch" = today's app code: `build_bench.py` copies `VoiceRecordingTranscription` and `VoiceTranscriptSanitizer` verbatim from `VoiceModel.swift` (only `private` dropped); the bench reproduces `VoiceModel.transcribe` (1 s pad, fresh `AsrManager`, Rasc windowing, sanitizer). Measured before the filler removal and short-clip retry on `feat/voice-quality`.

## Verdicts

| | Verdict | Why |
|---|---|---|
| **A. Custom vocabulary** | **Go: text-only glossary post-correction (v2 rules), opt-in list in Settings → Voice.** No-go for now: FluidAudio CTC boosting (not measured, download held) and pronunciation enrollment. | Exact term recall 41.2% → 69.3% (real speech 40% → 83%); WER 10.01% → 9.03%; 1 false insertion in 144 term-free clips; ~10 ms, no model, no download. |
| **B. Live partials** | **Go: Rasc-window incremental decoding in the Voice HUD, committing exactly the batch text.** No-go on committing FluidAudio `ParakeetIncrementalSession` output. | Rasc engine final == batch on 56/56 clips >15 s and 7/7 long-form; Stop→text 50 ms vs 440 ms (60 s) and 1,596 ms (180 s). Library session on long audio: WER 4.26% → 13.3%. |

## A. Custom vocabulary

FluidAudio options at the pinned revision:

- **CTC boosting** (`AsrManager.configureVocabularyBoosting`) works with the TDT batch path as a post-pass after every `transcribe()`, including each Rasc window (`AsrTranscription.swift:89/117`); it does not need the sliding-window path. It needs a second model, `parakeet-ctc-110m-coreml` (105,987,616 bytes, English-only, about +64 MB RAM per FluidAudio docs), and always loads its tokenizer from `CtcModels.defaultCacheDirectory`, so the pack would have to sit at that path or FluidAudio would need a patch.
- **Decode-time biasing** (`CustomVocabularyTerm.tokenIds`) is documented but never read by `TdtDecoderV3`: no TDT decode-time biasing exists.
- **`PronunciationCustomization`** works with TDT without an extra model but needs 3–10 user recordings per term; FluidAudio keeps it default-off.

**Test set (271 clips):** `synthetic` 100 (25 sentences — 14 EN, 8 PT-BR, 3 mixed — × 5 EN and 3 PT `say` voices); `voicearena` 151 real human clips (glossary includes every term Rasc missed in Round 5); `controls` 20 from `corpus.json`. **Glossary:** 43 core terms present in references + 64 distractors never present (13 are ordinary words: Linear, Notion, Bear…). 144 clips contain no glossary term.

| System | Set | WER | Recall exact (loose) | False insertions | Term-free clips with insertion | Clips better / worse |
|---|---|---:|---:|---:|---:|---:|
| Baseline | synthetic / VA / all | 20.26 / 8.30 / **10.01%** | 40.5 / 40.0 / **41.2%** (46.2) | 0 | 0/144 | – |
| Post-correct v1, core | all | 8.99% | 71.1% (71.8) | 7 | 2/144 | 55 / 2 |
| Post-correct v1, +distractors | VA / all | 8.20 / 9.09% | 82.9 / 71.1% | 7 / 12 | 6/144 | 55 / 7 |
| **Post-correct v2, +distractors** | synthetic / VA / all | 14.30 / **8.06** / **9.03%** | 67.1 / **82.9** / **69.3%** | 0 / 1 / **1** | **1/144** | **52 / 1** |
| Pronunciation (3 TTS enrollments/term, other voices) | VA / all | 9.13 / 10.38% | 45.7 / 49.1% | 1 | 1/144 | 28 / 23 |
| CTC boosting | – | not run (download held) | | | | |

v2 adds two rules after reading v1's errors (so its synthetic numbers are optimistic; v1's rules were fixed before any run): a span made only of dictionary words needs ≥0.9 letter similarity, and a dictionary word never becomes a term of ≤4 letters. They removed `Neural Engine → Neural Nginx`, `bar/beer → Bear`, `Dave → Davi`, `not when → Notion`, `there a form → Terraform`, at a cost of −2 recall points (`super base`, `post gris` no longer repaired).

Real-speech fixes: Zell → Zelle, Pyndanic → Pydantic, FAST API → FastAPI, Dejango → Django, Docker file → Dockerfile, alumbic → Alembic, Telwind → Tailwind, O'Caffer → Okafor, ILIK → ILIKE, data dog → Datadog. Remaining false insertion: `I like → ILIKE`. Spellings far from the term (Voicek/Wojciech, Chavan/Siobhan, Eva/Aoife) need user aliases (supported by the corrector) or acoustic evidence.

Pronunciation is a worst case here (TTS enrollments, never the test speaker), and its library session made 20 long clips worse before any replacement.

**Cost:** post-correction 8 / 72 ms p50/p95 with 43 terms, 11 / 52 ms with 107 terms; no memory, model or disk cost. Pronunciation 68 ms p50 per clip; enrolling 129 clips took 13.5 s.

## B. Live partial text

Previews every 500 ms of audio (append → preview → show); real-time runs pace audio at wall-clock speed.

| Metric | FluidAudio `ParakeetIncrementalSession` | Rasc-window engine (`RascIncremental.swift`) |
|---|---|---|
| Preview compute p50 / p95 (real time) | 70 / 109 ms (≤15 s), 76 / 107 ms (>15 s) | 72 / 96 ms |
| Display lag p50 / p95 | 74 / 116 ms (+ ≤500 ms tick wait) | 75 / 104 ms (max 284 ms when a window freezes, ~every 14 s) |
| First non-empty partial | 1.09 s p50 (needs ≥1 s audio) | same |
| Average CPU while streaming | 0.15 cores (500 ms ticks); 0.09 (1,000 ms) | 0.18 cores |
| Peak memory | 81–100 MiB (batch-only process: 88 MiB) | 125–140 MiB (keeps full recording, as today) |
| Final text == batch | ≤15 s 215/215; >15 s 4/56; long-form 0/7 | **56/56 and 7/7** |
| Final WER, long-form | 13.3% (batch 4.26%); drops words (mixed 180 s: 265/339) | **4.26%, identical** |
| Stop latency, long-form | full re-decode 439 ms p50, 1,528 ms max | **50 ms p50, 160 ms max** |
| Prefix stability between partials | 88–90% | 87–91% |

How the Rasc engine works: a window's cut is final once `count ≥ start + 15 s − frame + 1 s`; that window and its gap-recovery retry are then decoded and frozen. On Stop only the remaining tail is decoded with the identical loop. Neural Engine use not measured (needs sudo `powermetrics`).

## Integration design (estimated risk)

**A. Glossary — low risk, ~1–2 days.** Corrector in a `VoiceGlossary` type (about as prototyped); storage in a small local list (GRDB table or JSON in Application Support — never UserDefaults or logs); Settings → Voice "Custom Words" editor (term + optional "heard as" alias, no per-term toggles); applied right after `VoiceTranscriptSanitizer.clean` for Voice to Scratchpad and Dictate; tests with the guard cases. Risks: near-name collisions (Thomas → Tomas); case-only rewrites of common words (mitigated by the dictionary guard).

**B. Live partials — medium risk, ~3–5 days.** `MicBuffer` already compacts to 16 kHz; expose new chunks to a `VoiceModel` live session (`RascIncremental`). The model loads at record start instead of at stop (higher cost while recording; release on cancel and memory pressure). The Voice HUD shows one or two lines of trailing partial text, read-only and neutral. Dictate never inserts partials. On Stop, commit the batch-identical result. Manual checks: real microphone, HUD layout and VoiceOver, energy in Instruments, macOS 15.

## Caveats

- Batch latency numbers are noisy: another process wrote into the shared scratch folder during runs (baseline batch p50 90 ms in one run, 240 ms in another).
- Not measured: Neural Engine use, real microphone, macOS 15, the HUD itself.
- **Held step:** CTC measurement needs `FluidInference/parakeet-ctc-110m-coreml` (~106 MB, English-only). After approval: `SCRATCH=… CTC_DIR=… scripts/run_all.sh ctc`.

**Reproduce:** `SCRATCH=/path Experiments/VoiceCapture/Round6/scripts/run_all.sh` (offline; Round 5 corpora under `/tmp/rasc-round5-corpora` read-only).
