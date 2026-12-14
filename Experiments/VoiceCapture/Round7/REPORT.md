# Round 7 — built-in developer vocabulary (synthetic proxy)

**Date:** 2026-12-11 · **Branch:** `exp/dev-vocabulary` (base `main @ 06dfefe`) · **Machine:** Apple M3 Pro, macOS 26.5.1
**Engine:** shipped pack `fluidParakeetPro` rev `3b9d38a9…` (APFS-cloned to scratch), FluidAudio `386f719`, Core ML, Release. Same bench as Round 6 (`Round6Bench`, new `vocab` command).

**Caveat first:** these are macOS `say` voices, not people. TTS is a proxy: Round 6 saw synthetic and real speech respond differently to the same glossary (post-correction recall 67% vs 83%), and TTS mistakes repeat across voices of one sentence, so a spelling seen ×3 is usually one sentence heard three times, not three independent observations. **Human recordings are pending.** Nothing here should flip `VoiceDeveloperVocabulary.isEnabled` by itself.

## Setup

- **Code under test is the app's own:** `build_bench.py` copies `VoiceGlossary.swift`, `VoiceDeveloperVocabulary.swift` and `VoiceCustomWord.swift` (GRDB import/conformances and `import RascCore` removed, nothing else) next to the sanitizer. Per clip: raw Parakeet text (app batch path: 1 s pad, fresh `AsrManager`, Rasc windowing) → `VoiceTranscriptSanitizer.clean` (**off**) → `VoiceGlossary(words: VoiceDeveloperVocabulary.merged(with: [], enabled: true)).correct(_, isDictionaryWord: VoiceGlossary.dictionaryLookup(for:))` (**on**; same call as `VoiceCapture.swift:1504`, spell checkers en/pt_BR/es present). 115 built-in terms, no user words, no aliases. Correction costs ~0.1–0.2 ms per clip.
- **Corpus** (`corpus/sentences.json`): 93 term sentences (70 pt, 15 en, 8 es; 1–3 expected terms each, 176 term occurrences before voices) and 35 controls with no term (25 pt, 8 en, 2 es), including look-alike words: comitê, comité, pódio, merger, committed, a pod of whales, rio, resto, post, regra.
- **Voices:** pt: Luciana, Eddy, Flo, Reed (pt-BR); en: Samantha, Eddy (en-US); es: Eddy, Flo (es-MX). 446 clips (326 term, 120 control), 16 kHz mono.
- **Scoring** (`scripts/score_round7.py`): recall exact = case-sensitive whole token/phrase, loose = case/accent folded; false insertion = a built-in term in the output beyond its count in the reference; WER = Round 6 tokenizer, corpus level.

## Results (synthetic, 446 clips, first rule; strict numbers in results/synthetic.md)

| Lang | Term clips / controls | Recall exact off → **on** | Recall loose off → on | WER off → on | False insertions, controls | False insertions, term sentences | Clips better / worse |
|---|---|---|---|---|---|---|---|
| pt | 280 / 100 | 32.1% → **51.0%** (168/524 → 267) | 37.4% → 52.7% | 22.40% → 19.61% | **0/100** | 3 (one cause, below) | 71 / 0 |
| en | 30 / 16 | 50.0% → **63.8%** (29/58 → 37) | 60.3% → 70.7% | 8.48% → 6.97% | **0/16** | 0 | 4 / 0 |
| es | 16 / 4 | 31.2% → **37.5%** (10/32 → 12) | 31.2% → 37.5% | 44.20% → 42.75% | **0/4** | 0 | 2 / 0 |
| all | 326 / 120 | 33.7% → **51.5%** (207/614 → 316) | 39.3% → 53.6% | 21.97% → 19.35% | **0/120** | 3 | 77 / 0 |

No clip got worse (edit distance or term hits). Per-voice and per-clip tables: `results/synthetic.md`. Spanish is a handful of sentences and the es-MX voices are poor in Parakeet (WER 33–55%), so treat es as a smoke test only.

**What the corrector fixes:** case and spelling repairs of terms Parakeet nearly got: `NPM/PNPM → npm/pnpm`, `Next JS → Next.js`, `Node JS → Node.js`, `ansible → Ansible`, `supabase → Supabase`, `Monorepo → monorepo`, `artefact → artifact`, `terraforme → Terraform`, `VIT → Vite`, `jetlab → GitLab`, `Bjango → Django`, `MongoDebe → MongoDB`, `comite → commit`, `Gitube → GitHub`, `branche → branch`, `submodulo → submodule`.

## False insertions

One cause, 3 clips (pt35 with Eddy, Flo, Reed): **`grapic → gRPC`**. The speaker said GraphQL; Parakeet wrote `grapic`; the glossary picked the other built-in term that is a few letters away. Net effect on the recall metric is neutral (term missed either way) but the text now names the wrong technology. A heard-as alias `grapic → GraphQL` removes it (see below). Zero insertions on all 120 controls, including `comitê/comité/commit`, `pódio/pod`, `merger/merge`, `committed`, `a pod of whales`: those stay untouched.

## Missed terms: what Parakeet wrote

All spans are aligned from the sanitized transcript (`results/synthetic.json`, `missed_off` = vocabulary off, `missed_on` = still missed with it on). Top 20 still missed with the vocabulary on (missed/expected over all voices; pt unless noted):

| Term | Missed | Parakeet wrote |
|---|---:|---|
| GitHub | 9/12 | `YouTube` ×3, (dropped) ×2, `Rabbi`, `tubi`, `Gitune`, `Gitume` |
| CI | 8/8 | `sei` ×5, `C` ×2, `impress` |
| stderr | 8/8 | `D` ×2, `xider`, `os`, `céu`, `der`, `nustider`, `técnicos` |
| Vercel | 7/8 | `versão` ×3, `cell` ×2, `cellul`, `ourselves` (en: `Versal` ×2) |
| API | 6/8 | `P` ×3, `SAP` ×2, `САП` |
| async | 6/8 | `SNC`, `Senke`, `zinc`, `SINC`, `пора`, (dropped) |
| commit | 5/8 | `comitê` ×3, (dropped) ×2 |
| Alembic | 4/4 | `limite` ×2, `alembic` (case only), `Alimic` |
| CLI | 4/4 | `clima`, `azul`, `clina`, (dropped) |
| Cypress | 4/4 | `presses` ×2, `saipras`, `the` |
| Docker | 4/4 | `blocker` ×2, `locker`, `docker` (case only) |
| ESLint | 4/4 | `Lint`, `zinch`, `linked`, (dropped) |
| GraphQL | 4/4 | `gRPC` ×3 (corrector, from `grapic`), `L` |
| ILIKE | 4/4 | `que` ×2, `elíquia`, (dropped) |
| Lambda | 4/4 | `lâmina` ×2, `lambda` ×2 (case only) |
| MySQL | 4/4 | `Miskill` ×2, `Misco`, `Míski` |
| Nginx | 4/4 | `Jinx` ×2, `GIMPs`, `GIX` |
| OAuth | 4/4 | `Alt` ×2, `lout`, `aute` |
| Playwright | 4/4 | `complete` ×3, `Playurity` |
| Rails | 4/4 | `raios` ×2, `raio` ×2 |

Next in line: Redis (`registro`), Tailwind (`Taiwan` ×3), await (`white`, `alight`), diff (`dia` ×3), lint (`lente` ×3), pod (`pódio` ×3), pytest (`teste` ×3), squash (`quase` ×3), upstream (`estreão` ×2), TypeScript (`script` ×3), checkout (`coach` ×3). Overall 298 of 614 expected occurrences are still missed with the vocabulary on; 13 of those are case only (`prettier`, `Prisma`/`prisma`, `lambda`, `docker`, `alembic`, sentence-initial `Merge`/`Rebase`): Parakeet has the right letters, the glossary leaves a dictionary word's case alone.

## Aliases

Only spellings Parakeet actually produced, seen ≥2 times, and not an ordinary word in pt/en/es (an alias fires whenever that spelling appears: `comitê → commit` would rewrite "o comitê aprovou", `script → TypeScript`, `pódio → pod`, `cores → CORS`, `Taiwan → Tailwind`, `sei → CI` are all out). Trialled on the same transcripts without re-running ASR (`corpus/alias_candidates.json`, `Round6Bench vocab --reuse --aliases`):

| Term | Alias heard | Seen |
|---|---|---|
| branch | `branche`, `brancha` | ×4, ×3 (not words in pt/en/es) |
| AppKit | `apliquete` | ×3 |
| FastAPI | `Fastup` | ×3 |
| GraphQL | `grapic` | ×3 (also fixes the false gRPC) |
| Kotlin | `cotlin` | ×3 (cotlin ×2, Cotlin ×1) |
| MongoDB | `Mugim` | ×2 |
| MySQL | `Miskill` | ×2 |
| upstream | `estreão` | ×2 |
| middleware | `midware` | ×2 |
| Vercel | `Versal` | ×2 (en) |

Result with these 11 aliases: recall 51.5% → **53.9%** all (pt 53.8%), WER 19.35% → 18.94%, **false insertions 3 → 0**, controls still 0/120, 90 clips better / 0 worse. They are synthetic-voice spellings from 1–2 sentences each, so they are candidates to check against human recordings, not to ship. Most large losses (GitHub→YouTube, CI→sei, commit→comitê, TypeScript→script, API→SAP, Docker→blocker, Redis→registro, diff→dia) are real words in some language: an alias is unsafe there, and the right fix is acoustic (user Custom Words with context they choose) or leaving the term to the user's own list.

## Portuguese verb forms

The corpus has no Portuguese verb forms (commitar, mergear, deployar, rebasear, pushar), so nothing measured there. In the transcripts the only inflected neighbours were English ones in controls (`committed` ×2, `committing` ×2, `merger` ×2, `Push` ×2) and all came back unchanged, which is the wanted behaviour. Parakeet wrote the PT noun `commit` as `comitê` ×3, `comite`, `cômite`, `committe` (6 of 8 occurrences; 2 dropped), so a spoken `commitei`/`commitar` would likely come out as `comitei`/`comitar`. The glossary has no stem or verb rule, and adding aliases for them is the only lever. Recommendation: add 10–15 verb sentences (commitei, commitar, mergeei, deployar, rebaseei, pushar) to the human recording script before deciding.

## Recommendation before human recordings (superseded below)

1. **Do not enable on this evidence alone.** Synthetic recall nearly doubles in pt (32% → 51%) with no loss and no control insertion, but half of the terms are still missed and the missed spellings are mostly different real words; real speech needs confirmation (Round 6 saw synthetic and real recall move differently).
2. The one false insertion (`grapic → gRPC`) shows the risk pattern for this list: two built-in terms that are close in letters (GraphQL/gRPC, Redis/registro). A safe ship list may need the confusable pairs checked once on human recordings.
3. Next measurement: run `scripts/run_all.sh human` on the same 93+35 sentences read aloud by a developer (pt/en/es), then re-derive aliases from those spellings only.

## Human recordings (maintainer, pt, 30 term + 10 control sentences, MacBook Pro microphone)

Parakeet alone already got 64% of the terms right (34/53). With the vocabulary on as first written, recall rose to **84.9%** (45/53), 0 of 10 controls changed, but 3 term sentences gained a wrong term: `Deploya → deploy`, `Rebazia → rebase`, `rodus → Redis` (from "roda os"). All three came from the sound-alike path (consonant skeleton) or from a verb form that starts with the term.

Fix, built-in terms only (`VoiceGlossary(words:builtIn:)`; Custom Words unchanged):
- no sound-alike match without close letters (letter similarity ≥ 0.75), and
- a single word longer than a term that starts with it is a verb form or plural and stays ("deploya", "commitar", "mergear", "rebaseia", "commits"); across words only a plural ("pull requests"; "pull request" before);
- a short term (≤ 4 letters) takes at most one extra letter (`grapic` no longer becomes gRPC).

| Run | Recall exact off → on | WER off → on | False ins. controls | False ins. term sentences | Better / worse |
|---|---|---|---|---|---|
| Human pt, first rule | 64.2% → 84.9% | 13.79% → 11.78% | 0/10 | 3 | 6 / 1 |
| **Human pt, strict built-in** | 64.2% → **84.9%** | 13.79% → **11.49%** | **0/10** | **0** | **6 / 0** |
| Synthetic all, first rule | 33.7% → 51.5% | 21.97% → 19.35% | 0/120 | 3 | 77 / 0 |
| Synthetic all, strict built-in | 33.7% → 47.1% | 21.97% → 20.10% | 0/120 | 1 (`jit leb → Git leb`, said GitLab) | 53 / 0 |

A probe of 36 ordinary and developer sentences typed as transcripts (plurals, PT verb forms, "a sync", "pod of whales", "prisma", "Rua Redes") came back unchanged.

Strict matching costs 4 points on synthetic voices (TTS spellings that only the sound-alike path reached) and nothing on the human recording. Fixed on human speech: Aslint → ESLint, Preter → Prettier, Pydentic → Pydantic, rejex → regex, Senver → semver, Fast API → FastAPI, MonoREPL → monorepo, NPM/PNPM/PyTest case. Still missed, all real words or case of a dictionary word, so left alone: async → `sync` ×2, await → `wait`, CORS → `core`, Redis → `heads`, OAuth → `Alf`, branch → `Brent`, `docker`.

Verb forms (pt71–pt75) came out as `Cometa`, `emergiar Brent`, `Deploya`, `Rebazia`, `Build projet rodus test`: Parakeet itself mangles most of them, and the vocabulary now leaves them as heard instead of making them worse. The synthetic aliases (`results/synthetic_aliases.md`) were not produced by the human speaker and are not shipped.

Decision: **on by default** with the strict built-in rule (`VoiceDeveloperVocabulary.isEnabled = true`). Results: `results/human.md`, `results/synthetic.md`. One speaker and Portuguese only; English and Spanish rest on synthetic voices.

## Reproduce

Synthetic: `SCRATCH=/private/tmp/claude-501/s/960612203036/scratchpad/r7 Experiments/VoiceCapture/Round7/scripts/run_all.sh`
Your recordings (16 kHz mono WAV named by sentence id, e.g. `pt01.wav`, `cpt03.wav`, `en05.wav`; any subset):
`SCRATCH=… RECORDINGS=/path/to/dir Experiments/VoiceCapture/Round7/scripts/run_all.sh human` → `results/human.md`, `results/human.json`.
Raw transcripts (text only) and the manifest are in `results/raw/`; `score_round7.py <manifest> <vocab.jsonl>` rescoring needs no audio.

## Follow-up (2026-12-13): English word-list sweep and two safety rules

Without English or Spanish recordings, the risk side was measured exhaustively instead. Every entry of the macOS word list (`/usr/share/dict/words`, 235,976 words, 15 per sentence in `We talked about …, … yesterday.`) went through the shipped corrector (`Round6Bench vocab --reuse`, real spell checkers). **161 words were rewritten** into built-in terms: names (`Jason → JSON`, `Ural → URL`, `Aus → AWS`, `Corin → cron`, `Linder → linter`) and rare words the spell checkers do not know (`piperine → pipeline`, `rheobase → rebase`, `upsteam → upstream`, `artefact → artifact`).

Two rules followed:

- A word of that list is never replaced by a built-in term (single-word spans; checked only for a word about to be replaced, the file memory-mapped).
- A built-in term of three letters or fewer only fixes case and spacing: one changed letter is another word (`jit leb → Git leb`, the last synthetic false insertion).

| Run (same transcripts, no new ASR) | Recall exact | WER | False insertions | Word-list entries changed |
|---|---|---|---|---|
| Human pt (40 clips), before → after | 84.9% → 84.9% | 11.49% → 11.49% | 0 → 0 | — |
| Synthetic all (446 clips), before → after | 47.1% → 46.9% | 20.10% → 20.13% | 1 → 0 | — |
| English word list (15,732 sentences), before → after | — | — | — | 161 → 0 |

The one synthetic clip lost is `O artefact do build…`: "artefact" is a valid British spelling and now stays. Spanish synthetic recall stays at 31.2% before and after the corrector (the synthetic Spanish voice has 44% WER, so most terms never reach the corrector in a fixable shape); it is unmeasured on human speech.
