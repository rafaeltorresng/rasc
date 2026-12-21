# Round 8 — is there a faster transcription engine for Rasc?

**Date:** 2026-12-16 · **Machine:** Apple M3 Pro (14-core GPU, 18 GB), macOS 26.5.1 · **App code compared:** `origin/main` at 0.2.10, FluidAudio `386f719`
Numbers are my own measurements unless marked **[author]**. Earlier numbers come from Rounds 6/7 and PR #149 on the same machine.

## Recommendation: do not switch engines

No candidate is faster without losing accuracy. The engine is also no longer the largest part of the wait: after Stop, Rasc always waits a fixed 120 ms for trailing audio and only then decodes, which takes 81–104 ms at the app's cadence. Even an engine with zero decode time would leave those 120 ms.

**Do this instead: decode at the pause, and reuse it at Stop** (same model, same download). If the user paused for about 300 ms before pressing Stop, the text is already decoded and the decode and tail waits (about 224 ms for a 10 s clip) drop to about 0. In the offline test, decoding 200 ms into the pause was not measurably less accurate than decoding at 500 ms (WER 9.00 vs 8.90%).

| Option | Verdict | Deciding reason |
|---|---|---|
| Reuse the decode made at the pause | **Do next** | Largest gain, no new model, no accuracy loss measured |
| Same weights with 5/10/15 s windows ("ladder") | Not now | Saves 12–26 ms across two runs; first load 12 → about 40 s; we would host our own model |
| Cohere Transcribe 2 Nano, Whisper Notes' Core ML | **Test more**, for accuracy rather than speed | Best Portuguese and developer terms, but slower above 3 s and does not detect language |
| TranscribePsy2 250M | No | 1.5–2× as fast and less than half the size, but less accurate, mostly in Portuguese |
| Cohere Transcribe 2 on GPU, suniye's approach | No, even as an extra | Its headline gain comes from decoding during pauses, which Rasc can do today |
| cohere-redux (1.58-bit) | No | No runnable engine published; its author reports almost double the WER of its teacher |
| Darian | Discard | Text-to-speech, English only; no speech recognition variant found |
| Fine-tuning | No | Does not add speed; see below |

**Phase 2 (below) measured the app's own flow, model reload included, and confirms it:** Stop → text is about 175–275 ms in every state, the model reload is almost never the cause, and keeping the model loaded longer does not help. The one change it adds is cheap: reload at `.userInitiated` (PR #173), which removes rare 0.5–1.2 s stalls on battery.

## Comparison

"App cadence" leaves 620 ms between decodes, like the 500 ms live preview plus the 120 ms tail. The hardware slows down between decodes, so this is closer to real use than back-to-back runs.

| | Fluid Speech Pro (today) | Same weights, ladder | Cohere 2 Nano (Core ML) | TranscribePsy2 250M |
|---|--:|--:|--:|--:|
| **Latency, app cadence, p50 / p95 ms** (n ≈ 30) | | | | |
| 3 s clip | 81 / 86 | **58 / 78** | 81 / 104 | 44 / 48 |
| 10 s clip | 104 / 130 | **92 / 111** | 150 / 165 | 68 / 78 |
| **Latency, back to back, p50 / p95 ms** | | | | |
| 3 s (n = 179) | 40 / 44 | 23 / 27 | 33 / 43 | 14 / 17 |
| 10 s (n = 90) | 56 / 65 | 41 / 49 | 88 / 112 | 28 / 34 |
| 60 s, whole file (n = 30) | 425 / 811 | 388 / 667 | 470 / 528 | 251 / 410 |
| 60 s, live session as in the app (n = 50) | 48 / 150 | 36 / 85 | no live session | not run |
| **After 5 s idle, p50 ms**, 3 s / 10 s (n ≈ 12) | 118 / 149 | 97 / 138 | 126 / 195 | 81 / 112 |
| **Speed vs real time**, 3 / 10 / 60 s | 75 / 179 / 142× | 130 / 243 / 155× | 91 / 114 / 128× | 210 / 353 / 240× |
| **WER %, 390 clips** | 7.95 | 8.04 | 8.22 ¹ | **9.03** ² |
| English: FLEURS / VoiceArena / AMI | 5.97 / 8.12 / 13.19 | 5.97 / 8.08 / 13.19 | 5.97 / 7.31 / 11.42 | 6.28 / 8.42 / 13.58 |
| Portuguese: FLEURS / Tarsila | 4.27 / 21.95 | 4.27 / 22.34 | 3.32 / **18.10** ² | 5.06 / **26.70** ² |
| Portuguese + English: CS-FLEURS / long | 8.46 / 4.07 | 8.67 / 4.62 | 7.08 / **20.55** ² | **10.68** ² / **6.37** ² |
| **Developer terms recalled**, vocabulary off → on | 33 → 46% | 33 → 47% | **45 → 55%** | 23 → 36% |
| **Disk** | 622 MiB | 617 MiB | 571 MiB | **264 MiB** |
| First load ever (Neural Engine compile) | 11–12 s | 36–43 s | 29 s | 37 s |
| Later loads, new process | 0.12 s | 0.7–1.2 s | 0.45–0.65 s | 0.63 s |
| Idle / peak process memory ³ | 62 / 68 MiB | 94 / 100 MiB | 101–108 / 107–114 MiB | 95 / 101 MiB |
| Languages | 25, detected | 25, detected | 14 [author], **must be told** | 8, detected |
| License | CC-BY-4.0 | CC-BY-4.0 | Apache-2.0 | Apache-2.0 |

¹ Nano was given the correct language for every clip, which Rasc does not know. Forced to English, Tarsila goes from 18.10 to 31.45%.
² The 95% paired bootstrap interval of the difference from today excludes zero. The two long mixed-language files are only two clips.
³ macOS does not charge Neural Engine memory to the process, so all four are underestimates.

The developer-term test uses 466 synthetic clips with 622 term occurrences, 532 of them in Portuguese. The human recordings from Round 7 are not in the repository and were not used. The vocabulary introduced no false insertions with any engine. Today's engine reproduces the PR #149 accuracy numbers.

## Why reuse at the pause wins

Today, for a 10 s clip: 120 ms fixed tail + 104 ms decode = **about 224 ms**. Microphone shutdown, resampling, the vocabulary pass and insertion come on top; I did not measure them.

| Pause between last word and Stop | Today | With pause reuse (estimate from the parts above) |
|---|--:|--:|
| under 200 ms | 224 ms | 120 ms: decode at Stop while the tail records; redo it if the tail had speech |
| 200 ms | 224 ms | about 104 ms |
| 300 ms or more | 224 ms | about 0 ms |

Accuracy check: 358 clips, each cut at several points after the detected end of speech, with today's engine.

| Decode made after | 0 ms | 120 ms | **200 ms** | 300 ms | 500 ms | 1000 ms |
|---|--:|--:|--:|--:|--:|--:|
| WER % | 9.30 | 9.10 | **9.00** | 9.04 | 8.90 | 9.48 |
| 95% interval vs 500 ms | −0.01..+0.84 | −0.14..+0.57 | **−0.22..+0.45** | −0.13..+0.44 | – | +0.20..+0.98 |

- The words at 200 ms and 500 ms are identical in only 80% of clips. The model is sensitive to how much silence follows, but the differences go both ways and cancel out. Nothing is inserted before Stop, so the user never sees text change.
- A full second of silence makes results slightly worse, so reuse may help people who stop late. Part of that silence was synthetic room tone.
- This is also where suniye's 695 → 48 ms **[author]** comes from: its code finds 350 ms of silence, decodes then, and skips its own tail. Its author's two real dictations took 346 and 460 ms **[author]**.

## Plan

**1. Pause reuse (my guess: 2–4 days of work, plus checks with a real microphone).**
- Track silence as audio arrives in `MicBuffer`. At 200 ms of silence, run the live session's *final* path, including its retries, in place of the next preview. Keep the text with its sample count.
- At Stop: if no speech arrived since, commit that text and skip the 120 ms tail. Otherwise decode immediately while the tail records, and commit only if the tail was silent.
- In any doubt (low level, noisy floor, interruption), take today's path.
- Accept when: WER matches today on this corpus with the streaming detector, quiet and noisy recordings lose no final words, and energy per minute does not rise noticeably.

**2. Ladder, only if FluidAudio ships it.** FluidAudio [#1019](https://github.com/FluidInference/FluidAudio/pull/1019) does this for another model. Ask for a Fluid Speech Pro version instead of hosting our own. Once step 1 exists, most of its gain is hidden before Stop. Load the extra windows in the background so the slow first load is not visible.

**3. Nano, as an accuracy project.** Reconsider if it gains reliable language detection, handles mixed Portuguese and English, and has live preview. The −3.9 points on conversational Portuguese and +9 points on developer terms are real advantages.

**Fine-tuning: not justified.** It would not make anything faster. The gaps it could close are conversational Portuguese and developer terms, and Nano already shows better results there without training. The vocabulary also recovers 13 points at no cost. Revisit only if real use shows those errors matter. It would then need tens of hours of licensed, transcribed Portuguese developer speech, which we do not have; I have no basis yet for a cost or gain figure.

## Risks and what was not tested

- **The silence detector in the prototype sees the whole clip.** A version that works while recording is unproven and is the main risk in step 1: quiet final words could be taken for silence.
- The pause estimates are sums of measured parts, not a working build. How long people pause before Stop is unknown; I did not look at personal data.
- Not run: macOS 15, any other Mac, a real microphone, energy use. Accuracy and most memory runs were on battery; the latency in the table was on AC power.
- The ladder and TranscribePsy2 are my own conversions. The ladder adds 0.09 points of WER from re-quantizing the weights. TranscribePsy2 without int8 scores 8.94%, so my quantization is not why it is less accurate.
- Nano ran with its "M5" profile, the only Mac profile offered. Changing language starts a new session; loading the longer windows then added about 300 ms to the first long clip.
- New speech models appear every week; this covers what was public on 2026-12-15.

## Phase 2 — Stop to text in the app's own flow

Phase 1 measured decoding with the model already loaded. In the app, the model is released 60 s after use (`VoiceModel(retention: .seconds(60))`), on sleep and on memory pressure, and reloads with `warmIfNeeded` at `.utility` when the microphone opens. `FlowBench` runs the app's own `VoiceModel`, `MicBuffer`, sanitizer and vocabulary (copied by `scripts/build_flow.py`) and repeats `VoiceCapture`'s sequence with a paced audio feeder instead of the microphone: warm at microphone open → live session → preview every 500 ms → Stop → 120 ms tail → final decode → clean → vocabulary. No microphone, no UI, no user data. Same M3 Pro, `results/flow.json` and `results/reload.json`.

**Stop → text, median / max ms** (n = 3–12 per cell)

| State before recording | AC 1.5 / 3 / 10 s | Battery 1.5 / 3 / 10 s |
|---|---|---|
| Loaded (used seconds ago) | 187/204 · 194/202 · 215/230 | 198/208 · 209/219 · 231/244 |
| Released by the 60 s retention | 181/209 · 186/205 · 211/223 | 193/209 · 202/228 · 223/268 |
| Released after memory pressure | 180/187 · 189/193 · 214/223 | 175/179 · 186/200 · 207/215 |
| Released, page cache evicted | 190/199 · 191/198 · 209/301 | 185/200 · 195/216 · 229/248 |
| Released by a forced unload | 188/196 · 196/204 · 214/225 | 191/**479** · 199/**1200** · 258/299 |
| Released, other apps keeping CPUs busy | 182/195 · 205/230 · – | 180/185 · 195/**1019** · – |
| Kept loaded 65 s ("hold it longer") | 182/202 · 184/248 · 229/283 | 187/217 · 195/203 · 269/348 |

Parts of the median: 120 ms tail (124–128 measured) + final decode 43–133 ms + 2–17 ms of the rest. The reload (150–450 ms) runs while the user speaks and in the medians always finished before Stop.

- **The bottleneck is the tail plus the final decode, in every state.** This is what reuse at the pause removes.
- **Keeping the model longer does not help.** Loaded, it holds about 598 MiB of Neural Engine memory outside the process footprint; macOS reclaims it by itself within 20 s idle (down to 12 MiB), and the next first decode is then slower (95–148 ms on AC instead of 52–59 ms after a reload). No gain in Stop → text.
- **Rare slow reloads at `.utility`.** On battery, 5 of 109 reloads in the app flow took 1.4–4.1 s, and 3 were still running at Stop, which delayed the text to 0.5–1.2 s. At `.userInitiated`, 0 of 62 passed 0.7 s. A reload-only run on AC (no recording) shows the same shift with ~80 samples each: median 403 → 225 ms, p95 631 → 398 ms, max 901 → 513 ms. Fixed in PR #173.

| Reload time, ms | n | p50 | p95 | max | over 1 s |
|---|--:|--:|--:|--:|--:|
| Battery, app flow, `.utility` | 109 | 343 | 734 | 4094 | 5 |
| Battery, app flow, `.userInitiated` | 62 | 341 | 427 | 700 | 0 |
| AC, reload only, `.utility` | 80 | 403 | 631 | 901 | 0 |
| AC, reload only, `.userInitiated` | 79 | 225 | 398 | 513 | 0 |

**Revised decision.** (a) Reuse the decode made at the pause: still the only change that shortens every use. (b) Reload at `.userInitiated`: do now, one line, removes the stalls. (c) Keep the model longer: no.

**Not measured in Phase 2:** real lid-close sleep, 10 minutes idle, the busy-CPU priority run on battery, and the reload-only run on battery (stopped by a flat battery). None of these can change the decision: sleep releases the model the same way as the measured unloads, and (b) only makes reloads faster.

## Candidates and sources

- **Nano Core ML:** [weights](https://huggingface.co/whispernotes/cohere-transcribe-2-nano-coreml), [runtime and benchmarks](https://github.com/WhisperNotesHQ/cohere-transcribe-2-nano-coreml). Claims 0.97 s for 80 s of audio on an M5 Air and 106 MiB peak **[author]**. My warm peak of 107–114 MiB agrees.
- **[cohere-redux](https://huggingface.co/d-s-b/cohere-nano-redux-1.58bit):** 167 MiB, about 370 ms for 10 s on an M2 CPU, WER 6.42 against 3.48 for its teacher **[author]**. The linked engine repository returned 404. Not measured.
- **[suniye](https://github.com/kishanhitk/suniye)** (MIT), using a fork of [cohere-metal](https://github.com/BradleyFarquharson/cohere-metal); needs macOS 26 and M3 or later. PR #149 measured that engine family: 50 / 77 ms on FLEURS, but 620 / 917 ms with a busy GPU, 914 MB on disk and about 1 GiB of GPU memory.
- **[TranscribePsy2-250M-EU-sub](https://huggingface.co/qvac/TranscribePsy2-250M-EU-sub):** published only as NeMo and GGUF; converted here.
- **[Fluid Speech Mini](https://huggingface.co/FluidVoice-Labs/fluid-speech-mini-coreml):** 253 MB, drop-in, but English only **[author]**. Not measured, because Rasc needs Portuguese.
- **[Voz](https://huggingface.co/desert-ant-labs/voz):** Parakeet TDT 0.6B v3 (today's model) compressed, 25 languages **[author]**. Found after the run. See Round 8b: not runnable from FluidAudio, not measured.

## Round 8b — Voz

**Date:** 2026-12-21. Desk check only; nothing was run, so there are no latency, WER or memory numbers. Figures below are from the model card and the file list (`results/voz.json`) and are **[author]** unless noted.

**Verdict: not a drop-in. Stopped at step 1.**

- **Format.** Voz is Parakeet TDT 0.6B v3 (today's model) converted and compressed. It ships as a proprietary `ant/encoder.antk` (388 MB, 387,874,848 bytes) plus `embedding.f16` and `vocab.json`, not a Core ML package. The Desert Ant SDK builds the Core ML encoder, decoder and mel programs from the `.antk` on the device. FluidAudio cannot load it.
- **Using it means a different runtime.** The license (Desert Ant Labs Source-Available 1.3, not CC-BY-4.0) requires loading `.antk` files only through the Desert Ant SDK, forbids reverse engineering or running its compiled kernels elsewhere, needs an API key or offline license for production use, and says the SDK reports usage. That conflicts with Rasc's no-telemetry invariant and adds a closed third-party dependency. I did not try the SDK.
- **No language detection.** The card says Voz does not detect language and returns fluent wrong text for unsupported ones; it suggests a separate model (Ear). Today's engine detects among 25 languages. Rasc would need an extra detector or to ask the user.
- **Size.** About 399 MB download, against 622 MiB today. That is the only clear gain, and it is not enough to justify the above. Its own accuracy claim (6.43% over six Open ASR Leaderboard sets) is not comparable to this corpus.
- **The second link** (`SolsticeAI/voz`) returned HTTP 401, so I could not read it.

Revisit only if the weights appear in a Core ML form that FluidAudio can load under an open license.

## Reproduce

Compact results are in `results/`. No transcripts or corpus text are stored, because several corpora are research-only.

1. Patch FluidAudio `386f719` with `patches/fluidaudio-386f719-round8.patch`.
2. Build with `scripts/build_bench.py`; make manifests with `scripts/make_manifests.py`.
3. Export the ladder or TranscribePsy2 with `scripts/export_encoder_ladder.py`.
4. Run `Round8Bench eval | stop | cuts | load`, and `NanoBench` for Nano. For Phase 2, build with `scripts/build_flow.py` and run `FlowBench flow | reload | idle`.
5. Score with `scripts/score.py accuracy | latency | cuts` and `scripts/score_flow.py`.

The installed model was only read from a `cp -c` clone. All inference ran on this Mac; the network was used only to download models and read public pages.
