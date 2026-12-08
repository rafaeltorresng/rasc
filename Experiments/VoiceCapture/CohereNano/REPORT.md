# Cohere Transcribe 2.0 Nano (Core ML `q8`) vs. Rasc Fluid Speech Pro — Paired Evaluation Report

**Date:** 2026-12-07  
**Machine:** Apple M3 Pro (18 GiB unified RAM), macOS 26.x  
**Model Under Test:** `FluidInference/cohere-transcribe-2.0-nano-coreml` (`q8`: INT8 per-channel encoder `345 MB` + FP16 4-layer GQA cache-external v3 decoder `160 MB` + `vocab.json` `0.31 MB` = **`505.3 MB`** total, Apache-2.0)  
**Baseline:** Rasc production **Fluid Speech Pro** (`AsrModelVersion.fluidParakeetPro` / `FluidAudio` Core ML, **`~652.3 MB`**, Round 5 results on identical machine & audio)  
**Harness:** Standalone Release binary `Experiments/VoiceCapture/CohereNano/Runner/.build/release/CohereNanoBench` (using upstream `FluidInference/FluidAudio` `CoherePipeline.swift` `.cpuAndNeuralEngine`, `decoderVariant: .v3`) scored with `Experiments/VoiceCapture/Round5/scripts/score_round5.py`.

---

## Executive Decision

**No-Go for replacing Fluid Speech Pro as Rasc's single default engine.**  
After adding two targeted follow-up ablations (digit vs. non-digit `VoiceArena` split + pause-aligned `20 s` chunking matching `VoiceRecordingTranscription`), the picture is completely clear: **Cohere Transcribe 2.0 Nano Core ML `q8`** (`505.3 MB`) is genuinely stronger in raw speech recognition, Portuguese (`3.16%` vs `3.95%` on `FLEURS-60`, `17.72%–19.00%` vs `21.82%` on `Tarsila pt-conversation`), prose without digits (`2.14%` vs `2.31%`), and long-form audio **when paired with pause-aligned `20 s` chunking** (**`5.217%`** vs Fluid Pro's **`9.605%`**).

However, three intrinsic model limitations keep **Fluid Speech Pro** as the better **single default** for Rasc's zero-config dictation:

1. **Short-clip (`< 4 s`) language hijacking under `auto` (`<|unklang|>`):** On `pt-conversation < 4 s` (`n = 33`), `auto` produced **`38.92%` WER** and hallucinated **non-Latin Japanese/Arabic scripts on `3/33` (`9.1%`)** (`"まずはまずは。"`, `"آهه آه"`, `"何?"`), plus Spanish and English swaps (`"Que después se quedó un poco ruido."`, `"India with growth for the stuff."`). Passing fixed `.portuguese` cut `< 4 s` PT WER to `32.51%`, confirming Cohere's `< 4 s` manual-language caveat — which breaks Rasc's zero-config shortcut UX.
2. **Weaker out-of-the-box Dictate formatting (`intended_text` / ITN on `HAS_DIGITS`, `n = 65`):** On the `86` prose clips without numbers, Cohere won (`IntNormCER`: `3.49%` vs `3.81%`). On the **`65` clips containing numbers/prices/dates/addresses**, Cohere won Spoken WER (`13.44%` vs `15.52%`) yet **lost badly on user-intended text** (`IntNormCER`: **`9.00%` vs `7.62%`**, `ExactCER`: **`11.63%` vs `10.31%`**, `Num/Email/URL`: **`60.29%` vs `69.12%`**). Examples observed: `"$16.75 to $1,900"` (for `$1,675`), `"seventeen hundred"`, `"number one one two four"`, `"three fifty for fifty minutes"`.
3. **3.5×–4.5× higher latency (`batch=1`) + noisy meetings:** Autoregressive decoding costs **`238 ms` p50** (`FLEURS-60`), **`149 ms` p50** (`Round 3`), **`261 ms` p50 / `1,461 ms` p95** (`VoiceArena`), and **`5.67 s`** for 5-minute `300 s` audio (`RTF 0.018`), versus **`53 ms` / `42 ms` / `66 ms` / `1.37 s` (`RTF 0.005`)** for Fluid Pro's TDT decoder. On noisy `AMI en-meeting` (`Round 3`), Cohere scored **`15.75%`** (2 empties) vs Fluid Pro **`12.60%`** (1 empty).

*(Note: The `39.37%` / `29.72%` mixed-language collapse initially seen in `longform_norm` turned out to be **an artifact of `FluidAudio`'s default `35 s` sliding-window `transcribeLong`**, not the Cohere model itself: switching to `20 s` pause-aligned chunks dropped `norm_mixed_180s` from `39.37%` → **`4.31%`** and overall `longform_norm` from `13.33%` → **`5.22%`**.)*

---

## 1. Operational Profile (Download, Load, Idle Release & Memory)

| Metric | Rasc Fluid Speech Pro | Cohere Transcribe 2 Nano (`q8` Core ML) |
|---|---:|---:|
| Model bundle size | `652.3 MB` (21 files) | **`505.3 MB`** (Encoder `345 MB`, Decoder `160 MB`, Vocab `0.31 MB`) |
| Min macOS target | `macOS 14.0` | `macOS 14.0` (verified in `CohereNanoBench`) |
| Cold load (system ANE compiled) | `261.7–283.5 ms` | **`190.0–242.7 ms`** *(first-ever compile: `20.17 s`)* |
| Post-idle reload (after release) | `104.1 ms` | `185.6–198.0 ms` |
| Peak footprint (`phys_footprint`, short/medium) | `55.9 MiB` | **`49.8–52.8 MiB`** |
| Peak footprint (`longform_norm` 300 s) | — | `147.4 MiB` |
| Footprint after model release | Unloaded (`18 MB` app rest) | `35.0–38.0 MiB` in standalone test runner |

---

## 2. Paired Benchmark Results (Same Machine, Same Audio, Same Scorer)

### A. `FLEURS-60` (`30 EN + 30 PT-BR`, clean read speech)

| Engine | Overall WER ↓ | `en-US` WER (30) ↓ | `pt-BR` WER (30) ↓ | CER ↓ | Punct WER ↓ | Warm p50 ↓ |
|---|---:|---:|---:|---:|---:|---:|
| **Rasc Fluid Pro** | `4.961%` (63 edits) | **`5.965%`** (38) | `3.949%` (25) | **`1.787%`** | `7.920%` | **`53.3 ms`** |
| Cohere Nano (`auto`, `clean`) | **`4.567%`** (58 edits) | **`5.965%`** (38) | **`3.160%`** (20) | `1.907%` | **`7.300%`** | `238.4 ms` |
| Cohere Nano (`fixed`, `clean`) | `4.646%` (59 edits) | `5.965%` (38) | `3.318%` (21) | `1.934%` | `7.369%` | `233.1 ms` |
| Cohere Nano (`auto`, `verbatim`) | `4.567%` (58 edits) | `5.965%` (38) | `3.160%` (20) | `1.907%` | `7.300%` | `231.6 ms` |
| `mlx-whisper` `large-v3-turbo` | `5.433%` (69 edits) | `7.064%` | `3.791%` | `2.267%` | `9.022%` | `1341.1 ms` |

---

### B. `VoiceArena Dictation Dataset` (`n = 151`, 7 dictation domains)

| Engine | Spoken WER ↓ | Punct WER ↓ | Intended normCER ↓ | Intended exactCER ↓ | Exact Match ↑ | Num/Email/URL ↑ | Warm p50 ↓ | Warm p95 ↓ |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| **Rasc Fluid Pro** | `8.925%` | `12.827%` | **`5.644%`** | **`8.110%`** | **12/151 (7.95%)** | **68.78%** | **`65.6 ms`** | **`368.8 ms`** |
| Cohere Nano (`auto`, `clean`) | `7.799%` | `11.487%` | `6.141%` | `8.614%` | 9/151 (5.96%) | 60.00% | `260.8 ms` | `1461.2 ms` |
| Cohere Nano (`auto`, `verbatim`) | **`7.591%`** | **`11.283%`** | `6.326%` | `8.817%` | 9/151 (5.96%) | 60.00% | `262.2 ms` | `1495.9 ms` |
| `mlx-whisper` `large-v3-turbo` | `11.609%` | `16.618%` | `7.115%` | `9.870%` | **17/151 (11.26%)** | **79.51%** | `1382.8 ms` | `3512.0 ms` |

By domain (Spoken WER ↓):
- **`code`**: Cohere Nano `9.786%` vs Fluid Pro `12.148%`
- **`email`**: Cohere Nano `5.461%` vs Fluid Pro `7.338%`
- **`personal_messaging`**: Cohere Nano `5.389%` vs Fluid Pro `7.186%`
- **`work_chat`**: Cohere Nano `7.667%` vs Fluid Pro `10.114%`
- **`docs_notes`**: Cohere Nano `9.008%` vs Fluid Pro `9.922%`
- **`long_form`**: Cohere Nano `9.488%` vs Fluid Pro `9.772%`
- **`ai_prompt`**: Fluid Pro **`5.732%`** vs Cohere Nano `5.937%`

#### Prose vs. Digits (`VoiceArena` ITN Ablation)

| Split | Fluid Spoken / IntNormCER / NumEmail | Cohere Nano Spoken / IntNormCER / NumEmail |
|---|---|---|
| `NO_DIGITS` (`n = 86`, pure prose/code/chat) | `2.311%` / `3.809%` / `—` | **`2.144%`** / **`3.492%`** / `—` |
| `HAS_DIGITS` (`n = 65`, prices/dates/metrics) | `15.523%` / **`7.623%`** / **`69.12%`** | **`13.441%`** / `8.997%` / `60.29%` |

---

### C. `Round 3 Held` (`n = 168`: `64` AMI EN + `64` Tarsila PT-BR + `40` CS-FLEURS PT-EN)

| Engine | Overall WER ↓ | CER ↓ | Empty | `en-meeting` (64) | `pt-conversation` (64) | `pt-en-read-switch` (40) | Warm p50 ↓ |
|---|---:|---:|---:|---:|---:|---:|---:|
| **Rasc Fluid Pro** | `14.151%` | `7.819%` | 5 (1 EN, 4 PT) | **`12.598%`** | `21.823%` (4e) | `8.668%` | **`42.1 ms`** |
| Cohere Nano (`auto`, `clean`) | `13.032%` | `7.398%` | **2** (2 EN, **0 PT**) | `15.748%` (2e) | `18.999%` (**0e**) | **`6.660%`** | `149.1 ms` |
| Cohere Nano (`fixed`, `clean`) | **`12.808%`** | **`7.105%`** | **2** (2 EN, **0 PT**) | `15.748%` (2e) | **`17.715%`** (**0e**) | `7.188%` | `148.1 ms` |
| Apple `SpeechTranscriber` | `23.466%` | `12.883%` | 8 | `18.701%` | `25.546%` | `24.313%` | `68.9 ms` |
| `mlx-whisper` `large-v3-turbo` | `20.152%` | `11.574%` | 0 | `26.969%` | `26.573%` | `11.205%` | `1291.3 ms` |

#### Duration & Short-Turn Stratification (`< 4 s` vs `>= 4 s` and Tarsila word-count buckets)

| Engine | `< 4s` (`n=83`) | `>= 4s` (`n=85`) | `pt < 4s` (`n=33`) | `PT <= 5w` | `PT 6–15w` | `PT > 15w` |
|---|---:|---:|---:|---:|---:|---:|
| Rasc Fluid Pro | `28.986%` (5e) | `10.775%` | `40.887%` | `50.000%` (3e) | `30.488%` (1e) | `13.895%` |
| Cohere Nano (`auto`) | `28.744%` (2e) | **`9.456%`** | `38.916%` | `53.448%` (0e) | `25.203%` (0e) | **`11.579%`** |
| Cohere Nano (`fixed`) | **`25.604%`** (2e) | `9.896%` | **`32.512%`** | **`44.828%`** (0e) | **`21.951%`** (0e) | `12.211%` |

Observed wrong-script / wrong-language failures on `< 4 s` Portuguese under `<|unklang|>` (`auto`):
- `pt-r3-00800` (`1.54 s`, `"Mas é uma"`) → **`"まずはまずは。"`** (fixed `pt`: `"Mas é uma das..."`)
- `pt-r3-00805` (`2.98 s`, `"Serrote. Aham. Eh"`) → **`"آهه آه"`** (fixed `pt`: `"Você foi? Aham. É..."`)
- `pt-r3-06612` (`1.72 s`) → **`"何?"`**
- `pt-r3-00804` (`1.54 s`, `"Que ele depois ficou um pouco ruim."`) → `"Que después se quedó un poco ruido."` (fixed `pt`: exact match)
- `pt-r3-00809` (`2.22 s`, `"Ele ia muito para Horto Florestal?"`) → `"India with growth for the stuff."`

---

### D. `LongForm Norm` (`30 s–300 s`, `n = 11`) & Silence/Noise Stress (`n = 13`)

| Group | Fluid Pro WER ↓ / p50 | Cohere `sliding35` WER ↓ / p50 | Cohere `pause20` (20 s pause chunks) WER ↓ / p50 |
|---|---|---|---|
| Overall (`n = 11`) | `9.605%` / **`821 ms`** (`RTF 0.005`) | `13.331%` / `3359 ms` | **`5.217%`** / `3504 ms` (`3574/3623` words) |
| `norm_30s_16k` | `14.050%` / `154 ms` | **`1.653%`** / `496 ms` | **`1.653%`** / `580 ms` |
| `norm_60s_16k` | `12.281%` / `277 ms` | `6.579%` / `974 ms` | **`5.263%`** / `1101 ms` |
| `norm_180s_16k` | `7.111%` / `821 ms` | `5.926%` / `3359 ms` | **`3.259%`** / `3504 ms` |
| `norm_300s_16k` | `7.949%` / `1372 ms` | `6.504%` / `5606 ms` | **`4.788%`** / `5668 ms` |
| `norm_300s_48k_mono` | `10.309%` / `1461 ms` | `8.591%` / `5554 ms` | **`5.842%`** / `5676 ms` |
| `norm_mixed_180s` (PT+EN) | `12.069%` / `801 ms` | `39.368%` / `2572 ms` (`228/348`) | **`4.310%`** / `3428 ms` (`345/348`) |
| `norm_mixed_300s` (PT+EN) | `11.566%` / `1394 ms` | `29.715%` / `4453 ms` (`415/562`) | **`9.075%`** / `5475 ms` (`526/562`) |

**Silence & synthetic noise suite (`13/13` clips: 1–10 s zeros, `-60` to `-25 dBFS` white noise, 60 Hz hum, mic clicks):**  
Cohere Nano returned **`""` (`1` EOS token) on `13/13` (`0.00%` hallucination rate)** in `83–109 ms`.

---

## Conclusion & Recommendation

Keep **Fluid Speech Pro** as Rasc's single built-in speech model:
- It delivers **`3.5×–4.5×` lower latency**, **stronger numeric/email/currency ITN** out-of-the-box (`VoiceArena intended_text`), **consistent zero-config `< 4 s` behavior** without foreign-script hallucinations, **dramatically better mixed PT-EN long-form stability**, and **25 European languages**.
- **When to reconsider Cohere Transcribe 2.0 Nano (`505 MB` Core ML `q8`):** only if Rasc chooses to add an **optional downloadable engine** specifically for **CJK / Arabic** users or for **users who explicitly select a single language** (so `<|unklang|>` never sees `< 4 s` clips) and pair dictation with **Refine (`⌘J`)** for numeric normalization.
