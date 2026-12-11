# Cohere Transcribe 2.0 Nano on Metal vs. Rasc Fluid Speech Pro — Paired Re-run

**Date:** 2026-12-09
**Machine:** MacBook Pro, Apple M3 Pro (11-core CPU, **14-core GPU**, 16-core Neural Engine), 18 GB, macOS 26.5.1 (25F80), on AC power. Not an M3 Ultra (60/80-core GPU).
**Question:** a public post says Metal kernels run Cohere Transcribe at **38.88 ms for 25.7 s of audio on an M3 Ultra**, 2× faster than before. Does that change Rasc's speech-model choice on a typical Apple-silicon Mac?
**Scope:** research spike. No product code or dependency changes.

## Recommendation

**Keep Fluid Speech Pro as Rasc's only speech model. Do not add Cohere as an option now.**

The Metal ports close the latency gap that ruled Cohere out in [CohereNano/REPORT.md](../CohereNano/REPORT.md). They do not fix the other problems, and they add new ones:

1. **The speed claim holds; on this Mac latency is now about even.** Warm batch=1 p50 on FLEURS-60 is 49.5 ms (cohere-metal) and 56.7 ms (nanoattention) vs 56.6 ms for Fluid. That is down from 238 ms for Cohere Nano on Core ML. The 25.7 s clip takes 102 ms (cohere-metal) and 120 ms (nanoattention) here, not 38.88 ms: speed scales with GPU cores, and this M3 Pro has 14 against the Ultra's 60.
2. **Both ports are GPU-only, so they slow down when other apps use the GPU.** With another process running a steady Metal load, p50 rose to **620 ms (cohere-metal)** and **674 ms (nanoattention)**, about 12×. Fluid runs on the Neural Engine and went from 56.6 ms to 59.4 ms. People dictate while a browser, video call or editor is drawing, so this matters more than the idle-machine numbers.
3. **Accuracy gains are small and come with the same failure modes as before.** Cohere is 0.4–1.3 pp better on short clips (FLEURS, VoiceArena, Round 3 overall, Portuguese). It is worse on AMI meetings (15.8% vs 12.6%) and on long-form audio (8.5% with its own chunking, 5.1% with 20 s pause chunks, vs **4.7%** for Fluid). In `auto` mode, 3 of 33 short Portuguese clips still came back in Japanese or Arabic script.
4. **Fewer languages.** Cohere covers 14 languages; Rasc promises 25. Only 9 overlap, so **16 of Rasc's languages would be lost**. Cohere adds 5 (Arabic, Japanese, Korean, Vietnamese, Chinese).
5. **Higher idle and resident cost.** cohere-metal keeps **1,042 MiB** in Metal buffers while loaded. Per minute of audio it uses about 1.3–1.8× Fluid's chip energy. To get fast finish latency after a pause, it needs `keepWarm()` every 200 ms while recording, which costs about **+0.3 W** for the whole recording.
6. **Platform and maturity.** cohere-metal needs **macOS 26** (Metal 4 tensor ops), but Rasc supports macOS 15. nanoattention compiles for macOS 15 but needs a Zig 0.17 toolchain or a vendored static library. Neither has a cancel API. The repos were first committed on 2026-12-07 and 2026-11-24, each has one author, and the benchmarks are their own. cohere-metal's 210 MB model could not be built here because its calibration step crashes on M3.

**When to look again:** if Rasc decides to offer an opt-in **CJK or Arabic** language pack. In that case nanoattention is the better base (MIT, C ABI, 451 MB Q8, Metal 3, macOS 15 at compile level), routed only for those languages and with the GPU-contention risk measured on real devices. It does not justify switching, or adding a general alternative to Fluid, for the European languages Rasc serves today.

---

## 1. What was tested

| | Fluid Speech Pro (Rasc baseline) | `cohere-metal` | `nanoattention` |
|---|---|---|---|
| Repo | `altic-dev/FluidAudio` @ `386f719` (Rasc's pin), model rev `3b9d38a` | [`BradleyFarquharson/cohere-metal`](https://github.com/BradleyFarquharson/cohere-metal) @ `2583302` | [`justrach/nanoattention`](https://github.com/justrach/nanoattention) @ `6e5db4a` (v0.3.77), the open-source repo from Rach Pradhan's [standardharness.com write-up](https://standardharness.com/research/apple-silicon-speech) |
| License | Apache-2.0 (FluidAudio), model CC-BY-4.0 | **MIT**; weights Apache-2.0 | **MIT**, with embedded MIT/Apache-2.0 notices (MLX, `rec`, others; see its `THIRD_PARTY_NOTICES.md`); weights Apache-2.0 |
| Apache-2.0 compatible | yes (shipping) | yes: keep the MIT notice | yes: keep the MIT notice and the bundled third-party notices |
| Runtime | Core ML, CPU + **Neural Engine** | Swift + hand-written Metal 4 kernels, **GPU** (an optional ANE encoder exists but was not tested) | Zig + Metal 3 kernels, **GPU**, C ABI (`libcohere.a`) |
| Weights tested | 652.3 MB (21 files) | 913.9 MB bundle (fp16 encoder, decoder packed to 4-bit at load), exported locally with `tools/export.py` | 472.6 MB affine Q8 g64, converted locally with `cohere convert` (not the pre-converted download from codegraff.com) |
| Upstream model | Parakeet TDT 0.6B v3 | `CohereLabs/cohere-transcribe-2.0-nano` @ `5c711e6` (Apache-2.0, ungated) | same |
| Mode | Rasc production path: 1 s pad, `VoiceRecordingTranscription` windowing, `VoiceTranscriptSanitizer` | `clean`, language `auto` unless noted | `clean`, punctuation on, language `auto` unless noted |
| OS floor | macOS 14 (Rasc supports 15) | **macOS 26** (Metal 4 / MetalPerformancePrimitives) | Builds with `-Dtarget=aarch64-macos.15.0` (`minos 15.0`, MSL 3.2); **not run on 15** |

All three engines run in **one harness** ([Runner](Runner/)) with the same audio loader, timers and process counters. They run one at a time, never at once. Every transcript is scored by the unchanged [`Round5/scripts/score_round5.py`](../Round5/scripts/score_round5.py).

**Fluid baseline check.** On the 97 VoiceArena clips of 15 s or less, the harness's Fluid transcripts are byte-identical to Round 5. All 45 differences are clips over 15 s, where Rasc's windowing changed on 2026-12-03 (`581ff9b`, `ee6ae3c`). So this baseline is **today's shipped code**, not Round 5's. That shift has a side effect, covered in §7.

## 2. Accuracy (WER %, lower is better)

Language `auto`, which matches Rasc's zero-config shortcut. Fluid takes no language hint.

| Engine | FLEURS-60 | en / pt | VoiceArena spoken | VoiceArena intended normCER | Num/Email/URL kept | Round 3 held | AMI en-meeting | Tarsila pt | CS PT-EN | Long-form (11 clips, 30–300 s) | Empty (R3) |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| **Fluid Speech Pro** | 5.12 | 5.96 / 4.26 | 8.12 | 6.61 | 57.1 | 14.24 | **12.60** | 22.34 | 8.46 | **4.72** | 5 |
| cohere-metal | **4.25** | 5.65 / **2.84** | 7.74 | **6.22** | **59.0** | 12.99 | 15.75 | 19.00 | 6.55 | 8.50 | **2** |
| nanoattention | 4.57 | 5.96 / 3.16 | **7.65** | 6.27 | 58.5 | **12.90** | 15.95 | **18.74** | **6.45** | 8.56 | **2** |

Cohere-only variants:

| Engine | FLEURS-60, fixed language | Round 3, fixed language | Long-form, 20 s pause chunks | 300 s clips (en 16k / en 48k / PT+EN mixed) |
|---|---:|---:|---:|---|
| cohere-metal | 4.49 | 12.67 | 5.11 | 4.88 / 5.84 / 8.90 |
| nanoattention | 4.57 | 12.81 | 5.11 | 4.79 / 5.50 / 8.90 |
| *Fluid (native, for reference)* | — | — | *4.72* | *5.51 / 6.01 / 4.09* |

- **Same model, same answers.** The two ports score within noise of each other and of the Core ML port in CohereNano (FLEURS 4.57%, Round 3 13.03%, VoiceArena 7.80%). Neither runtime changes the model's accuracy. The ports claim exact or near-exact parity with Cohere's PyTorch code.
- **Long-form code-switching is Cohere's weak point.** With each engine's own 35 s chunking, the PT+EN mixed clips score 16.95% (180 s) and 20.82% (300 s), against 4.02% and 4.09% for Fluid. Whole language-switched sentences are dropped (461 of 556 words come back). Rasc-style 20 s pause chunks bring this down to 8.90%, still twice Fluid.
- **Short-clip language hijacking is unchanged.** Under `auto`, `pt-r3-00800`, `pt-r3-00805` and `pt-r3-06612` came back as `"まずは私。"`, `"آه..."` / `"إخواتي..."` and `"何?"` in both ports, the same 3/33 as CohereNano. A fixed `pt` prompt fixes these (short PT WER 38.4% → 32.5%), but Rasc has no per-recording language setting.

## 3. batch=1 finish latency (ms)

Time from 16 kHz samples in memory to final text. "Warm" means clips back to back, first clip excluded.

| Engine | FLEURS-60 p50 / p95 | VoiceArena p50 / p95 / max | Round 3 p50 / p95 | Long-form p50 / max | **5 s idle before each clip** p50 / p95 | 5 s idle + `keepWarm` every 200 ms | **Another app using the GPU** p50 / p95 |
|---|---:|---:|---:|---:|---:|---:|---:|
| **Fluid Speech Pro** | 56.6 / 104.2 | 59.9 / 343 / 455 | 42.1 / 67.6 | 1,249 / 2,337 | 98.1 / 140.6 | n/a | **59.4 / 114.8** |
| cohere-metal | **49.5 / 76.8** | **53.8 / 307 / 383** | **23.7** / 67.3 | **738 / 1,294** | 93.1 / 130.4 | 52.4 / 73.6 | 620.4 / 917.4 |
| nanoattention | 56.7 / 90.0 | 64.3 / 377 / 468 | 27.8 / 83.6 | 885 / 1,511 | 90.8 / 118.0 | 58.9 / 81.3 | 673.9 / 1,177.3 |

The posted M3 Ultra claim, reproduced on this M3 Pro with the authors' own CLIs on `en_us-1852` (25.68 s):

| | Claimed on M3 Ultra (60-core GPU) | Measured here (14-core GPU) |
|---|---:|---:|
| nanoattention v0.3.77 | 38.88 ms | 120.3 ms (`--repeats=6`) |
| cohere-metal | 39.45 ms (INT4, per standardharness) | 102.0 ms p50 (`bench`, 10 runs) |

- On an idle machine the Metal ports now **tie or beat Fluid** on short dictation, and they are 1.4–1.7× faster on long-form. The old "3.5–4.5× slower" objection no longer holds.
- **Real dictation comes after an idle gap.** After 5 s of idle, all three engines land at 91–98 ms p50. The Cohere ports only keep their edge with `keepWarm()` running during recording, and that costs power (§5).
- **GPU contention is the deciding result.** The other process was this harness's `stress` command, a constant Metal compute loop that ran at 106 passes/s alone. Its throughput barely moved (−3% to −4%), so the GPU scheduler gives the ASR job a small share and the ASR job waits. Fluid on the Neural Engine was unaffected (1.05×).
- The GPU path scales with GPU cores and the Neural Engine path does not: every M-series Mac has a 16-core Neural Engine, but a base MacBook Air has 8–10 GPU cores against 14 here. On the Macs most people own, the Cohere ports will be slower than measured here, while Fluid should stay about the same. This is an inference: no base-model Mac was tested.

## 4. Load, idle and memory

FLEURS-60 run; post-idle reload follows release, then 10 s of idle.

| Engine | Model on disk | First-ever load (new binary; shaders/ANE compile) | Cold load (new process) + first clip | Reload after idle + first clip | Process footprint after load / peak (all runs) | GPU-resident weights | Footprint after release |
|---|---:|---:|---:|---:|---:|---:|---:|
| **Fluid Speech Pro** | 652.3 MB | 13.5 s | 354 + 125 ms | 227 + 65 ms | 64 / 232 MiB | n/a (held by the ANE service, not measurable per process) | 74 MiB |
| cohere-metal | 913.9 MB | 2.1 s | 647 + 65 ms | 308 + 54 ms | 172 / 427 MiB | **1,042 MiB** (`MTLDevice.currentAllocatedSize`) | 54 MiB |
| nanoattention | 472.6 MB | 0.6 s (+284 ms first clip) | **43 + 320 ms** | **26 + 171 ms** | 56 / 441 MiB | ~451 MiB mmap-backed Q8 (no device query in the C API) | 56 MiB |

- Release works for all three: footprint returns to about 55–75 MiB. The bench process baseline is about 7 MiB; the rest is frameworks and malloc slack. Unloaded idle cost is about equal.
- While a model is loaded, the Cohere ports keep their weights in GPU-visible memory. cohere-metal's 1 GB is the largest resident cost of any engine Rasc has evaluated (mlx-whisper turbo excepted). nanoattention's first transcription pays about 170–320 ms of pipeline setup, so time to first text is similar to Fluid's.
- A system-wide used-memory delta was also recorded (`systemUsedDelta*` in the meta files). On this 18 GB Mac with 8 GB of swap in use and Spotlight's `mediaanalysisd` running, it ranged from −51 to +1,235 MiB with no consistent pattern, so it is **not reported as evidence**.

## 5. Energy and GPU use

macOS sampled through [`macmon`](https://github.com/vladkens/macmon) (IOReport, no sudo, 200 ms) and integrated over each run's timed loop, minus the idle baseline. The idle baseline was 1.44 W chip. Values are J per minute of audio.

| Engine / run | CPU | GPU | ANE | **Chip** | GPU busy |
|---|---:|---:|---:|---:|---:|
| Fluid / FLEURS-60 | 1.97 | 0.00 | 1.17 | **3.86** | 5% |
| cohere-metal / FLEURS-60 | 0.10 | 3.31 | 0.00 | 4.38 | 97% |
| nanoattention / FLEURS-60 | 0.71 | 4.11 | 0.00 | 5.93 | 87% |
| Fluid / VoiceArena | 1.47 | 0.00 | 1.07 | **3.20** | 6% |
| cohere-metal / VoiceArena | 1.39 | 3.44 | 0.00 | 5.83 | 100% |
| nanoattention / VoiceArena | 0.47 | 4.44 | 0.00 | 6.17 | 99% |
| Fluid / long-form | 1.88 | 0.00 | 1.63 | 4.41 | 5% |
| cohere-metal / long-form | 0.26 | 3.21 | 0.00 | **4.26** | 98% |
| nanoattention / long-form | 0.62 | 4.22 | 0.00 | 5.87 | 98% |

- These windows are short (3–15 s), so treat the numbers as approximate (±20%). In absolute terms all three are small: about 0.2–0.4 Wh per hour of dictated audio.
- **`keepWarm()`:** across the 5 s idle-gap runs, keep-warm pings raised average GPU power from 0.10 → 0.28 W (cohere-metal) and 0.12 → 0.36 W (nanoattention). Median chip power went from 0.97 → 1.31 W, and the GPU clock stayed at about 850 MHz instead of 338 MHz. That is the cost of keeping the low post-idle latency, paid during every second of recording. Fluid's idle-gap power window was contaminated by `mediaanalysisd`: the Fluid process itself used only 3.1 CPU-s in that 161 s run. It is excluded.
- Fluid spends more CPU per clip than the GPU ports (16.9 CPU-s over the VoiceArena loop, against 0.3–0.4). The total chip energy is still lower.

## 6. Language coverage vs. Rasc's 25

| | Languages |
|---|---|
| Both (9) | English, German, Greek, Spanish, French, Italian, Dutch, Polish, Portuguese |
| **Fluid only (16), lost on switch** | Bulgarian, Croatian, Czech, Danish, Estonian, Finnish, Hungarian, Latvian, Lithuanian, Maltese, Romanian, Russian, Slovak, Slovenian, Swedish, Ukrainian |
| Cohere only (5) | Arabic, Japanese, Korean, Vietnamese, Chinese |

Only English and Portuguese were measured here. Both ports were spot-checked by their authors on other languages. nanoattention reports 56/56 exact matches against NeMo on Cohere's 28-clip, 14-language sample set.

## 7. Integration from Swift without a server or socket

Both ports work in-process from Swift. Neither needs a localhost server.

| | cohere-metal | nanoattention |
|---|---|---|
| API | Swift package `CohereMetal`: `Engine(folder:)`, `transcribe([Float], mode:, language:)`, `keepWarm()` | C ABI: `cohere_asr_open`, `cohere_asr_transcribe(pcm, n, options, &text)`, `cohere_asr_close`. Wrapped here in ~40 lines ([Engines.swift](Runner/Sources/ASRBench/Engines.swift)) |
| Fits Rasc's macOS 15 floor | **No**: the package declares macOS 26 and `GPU()` throws `needsMacOS26`. It would need vendoring, `@available(macOS 26, *)` and a second engine for macOS 15–25 | Compiles with `minos 15.0`; runtime on macOS 15 **not verified** |
| Build | SwiftPM, Swift 5 language mode (not Swift 6 strict concurrency); `Engine` is a non-`Sendable` class and calls block | Needs Zig 0.17 in the build, or a vendored prebuilt `libcohere.a` (4.2 MB) like Sparkle; the full `zig build` fails on an unrelated `nano` target, but `libcohere.a` builds |
| Shaders | Compiled from `.metal` source at first load (2.1 s first ever, ~0.3–0.6 s after) | Embedded source compiled at open (0.6 s first ever, ~40 ms after) |
| Cancellation | None: a call runs to completion | None |
| Model distribution | Rasc would host the exported 914 MB bundle; export needs PyTorch + transformers (pinned git commit) | Rasc would host the 451 MB Q8 checkpoint; conversion is in the Zig CLI, no Python needed |
| Silence handling | Skips chunks with peak < −60 dBFS. Rasc levels quiet speech down to about −67 dBFS, so this needs care | Energy-based chunking at 35 s |
| Maturity | First commit 2026-12-07, 32 commits, one author | First commit 2026-11-24, 86 commits, one author; a broad multi-model engine repo |

**cohere-metal's 210 MB compact model** (3-bit GPTQ encoder) would be the smallest download of any option. It could not be reproduced: `cohere-metal calibrate` crashes with `EXC_BAD_ACCESS` in `Engine.collectEncoderHessians` on this M3 Pro, even with 4 clips. Its calibration also uses only English LibriSpeech, a risk for other languages. The author's numbers (1.84% LibriSpeech test-clean) remain unverified.

**A separate finding for Rasc:** compared with Round 5, Fluid's VoiceArena intended-text scores moved on clips over 15 s. Spoken WER improved from 8.93% to 8.12% and long-form from 9.61% to 4.72%, but intended normCER went from 5.64% to 6.61% and number/email/URL retention from 68.8% to 57.1%. Example: `dict_0077` now reads *"sixty two per cent … ten weeks"* where it used to read *"62% … 10 weeks"*. All differences trace to the Dec 3 windowing change. This is worth a separate look; it is not caused by this spike.

## 8. Method and reproduction

- **Harness:** [`Runner/`](Runner/) (`ASRBench`). Audio is decoded and resampled to 16 kHz mono before timing (same loader as CohereNano: most active channel, `AVAudioConverter`). The Fluid path compiles Rasc's real `VoiceRecordingTranscription` and `VoiceTranscriptSanitizer`, copied from `VoiceModel.swift` by [`scripts/sync-rasc-sources.sh`](scripts/sync-rasc-sources.sh). The Fluid model is the installed Release copy.
- **Corpora:** FLEURS-60 (`Round4/corpus`), VoiceArena 151, Round 3 held 168 (AMI / Tarsila / CS-FLEURS) and long-form 11, the last three staged by `Round5/scripts/stage_*.py` into `/tmp/rasc-round5-corpora`. They are the same corpora as CohereNano and Round 5.
- **Runs:** [`scripts/run-all.sh`](scripts/run-all.sh) (about 20 min). [`scripts/summarize.py`](scripts/summarize.py) scores and prints [`results/summary.md`](results/summary.md). Raw rows and meta are in [`results/raw/`](results/raw/), scored JSON in [`results/scored/`](results/scored/), and power samples (trimmed fields) in `results/raw/power_macmon.jsonl`.
- **Setup:** [`scripts/setup.sh`](scripts/setup.sh) clones the pinned commits, exports and converts the weights from the Hugging Face snapshot, and writes `env.sh`. Nothing lands in the app or in Rasc's packages.
- **Limits:** one machine, one run per configuration. Background load included `mediaanalysisd` (about 1 core) and heavy swap. Per-process GPU and ANE energy cannot be read without root, so whole-chip IOReport deltas were used. No base-model (8–10-core GPU) Mac and no macOS 15 machine were tested. The cohere-metal Neural Engine encoder (17-minute Core ML export) was not tested; it would only move the encoder, not the GPU-bound decoder.
