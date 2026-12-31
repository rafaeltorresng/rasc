# Dictate: measurements with no other copy

Taken from the old voice guide on 2026-12-27. They say what was measured on that day, on an M3 Pro, not how Rasc works now.

## Text while recording

- Validation (2026-12-10, M3 Pro, shipped pack cloned with `cp -c`, engine and batch code
  copied verbatim from `VoiceModel.swift`): committed text identical to the batch path on
  **168/168** Round 5 long-form and VoiceArena clips (70 over 15 s, 68 with frozen windows;
  98 short clips take the batch call directly). Stop→text on the long-form clips:
  60 s 433–442 → 95–96 ms, 180 s 1,069–1,485 → 43–53 ms, 300 s 793–2,775 → 38–186 ms
  (accelerated feed). Real-time 180 s mixed EN/PT: Stop→text **1,578 → 62 ms**; CPU while
  recording **0.24 cores** (batch: ~0); preview lag p50/p95/max 114/138/338 ms; peak
  process footprint 73.5 vs 56.5 MiB (bench process, not the app). `RascTests`
  `VoiceIncrementalTranscriptionTests` checks the same equivalence call by call with a
  deterministic fake model (gap and short-clip retries exercised). Needs manual check:
  real microphone, HUD layout, VoiceOver, Instruments energy, macOS 15.

## Other models, inside the app (2026-12-22)

16 clean conversations (Portuguese, English and mixed) through Dictate and the live meeting path, on an M3 Pro.
The current model stayed: neither of the others was clearly better at the same energy.

| | Fluid Speech Pro (current) | TranscribePsy2 0.6B | Cohere 2 Nano |
|---|--:|--:|--:|
| Word errors, Dictate / Others / You | 6.7 / 6.5 / 6.7% | 6.7 / 6.9 / 6.7% | 7.0 / 6.5 / 6.7% |
| Portuguese alone | 5.0 / 5.2 / 5.2% | 5.4 / 5.9 / 5.6% | 5.3 / 4.9 / 4.9% |
| Chip energy for one conversation, median | 107 J | about the same | 149 J |
| Memory | 91 MB | 97 MB | 193 MB (its process alone) |
| Typical read | 53 ms | 54 ms | 86 ms |

On spontaneous Portuguese (Round 8), Nano made fewer errors than the current model, 18.10 against 21.95%, but only when
told the right language; told the wrong one, 31.45%. TranscribePsy2 0.6B was not measured there. Look again
only at a model with clearly fewer errors in Portuguese for the same energy.

## TinyASR (2026-12-30)

Telegram's TinyASR (commit `c2e03f2`, pack `en-es-it-pt`), through its own C interface, against the app's current code
on the 390 clips of Round 8, on an M3 Pro. The current model stayed: TinyASR made about twice the errors.

| | Fluid Speech Pro (current) | TinyASR, told the language | TinyASR, choosing Portuguese or English |
|---|--:|--:|--:|
| Word errors, 390 clips | 8.21% | 16.67% | 16.92% |
| Portuguese: read / spontaneous | 4.11 / 22.08% | 6.79 / 27.09% | 6.79 / 30.30% |
| English: read / dictation / meetings | 5.81 / 8.37 / 16.73% | 10.36 / 12.40 / 40.35% | 10.36 / 12.40 / 40.55% |
| Portuguese and English mixed: short / long | 8.67 / 4.07% | 22.41 / 55.71% | 23.47 / 55.71% |
| Clips read as nothing | 5 | 39 | 46 |
| Text invented on 50 recorded noises | 1 | 0 | 0 |
| Wait for 3 / 10 / 60 s, whole recording, median | 52 / 69 / 686 ms | 61 / 91 / 338 ms | 59 / 121 / 492 ms |
| Chip energy for the same 26 minutes, median of 3 | 146 J | not measured | 205 J (175 J on one thread) |
| Process memory, peak | 73 MB | 166 MB | 228 MB |
| Model on disk | 623 MiB | 37 MiB | 42 MiB |

- It takes one language per recording. Told the wrong one, it wrote almost nothing right (94.53%). Its own detector
  was right on every read or dictated clip, and wrong on 9 of 64 short turns of spontaneous Portuguese.
- The use of it was checked against its published FLEURS numbers: 6.79 here and 6.5 there in Portuguese, 7.54 and 7.8
  in English with the pack `en-ru-uk`. That pack was still behind in English: 7.54 / 11.62 / 29.72%.
- A second of silence on each side, its live mode and a wider search did not close the gap.
- Neural Engine memory is not charged to the process, so the current model's memory is an underestimate. Energy is the
  whole machine on battery, idle use included. The live reading that shortens the wait in the app was off.
- Not measured: its other languages, other Macs, a real microphone.

## The last word

- **The end of the recording.** Simulated on 85 FLEURS sentence endings (EN/PT; clean, room noise,
  faded) with the speech model, Stop from 150 ms before to 300 ms after the last word, 20 to 250 ms of
  delay, idle and busy: last word lost or garbled **14.7% → 0.4%** (built-in microphone on an idle Mac
  1.8% → 0.3%; 250 ms of delay on a busy Mac 47.8% → 0.4%). Pressing Stop 100 to 300 ms after the last
  word on a built-in microphone waits about 230 ms instead of 120. Adding silence before decoding was
  measured and rejected: no reliable gain, and it can invent words. Needs manual check: a real
  Bluetooth headset, whose reported delay may be wrong.
- **A word is never left alone after a cut.** A recording over 15 s is read in windows, and the last one
  used to be as short as 1 s: a single word there was misheard or dropped ("tarde" became "Touch"). Every
  cut now leaves at least 3 s. With 600 ms of pause before the last word, on 57 FLEURS clips it was kept in
  44 → 54 at 15.3 s, 41 → 55 at 16 s, 53 → 54 at 16.6 s and 52 → 54 at 30.3 s; word errors overall did not rise.
- **Slow or busy Macs (2026-12-24).** Speed changes when the text comes, not the text: in 94 real-time
  recordings of 3 to 60 s under 10 setups (efficiency cores, competing load, CPU or GPU only, up to 2.5 s
  added to every model call, main thread blocked again and again) the text at Stop was identical to an
  unhurried decode, including where live reading had stopped. Stop→text was 0.2 to 0.4 s on an M3 Pro
  and up to 1.4 s on busy efficiency cores. The rest is about the edges: a microphone that sends nothing
  is said after 1 s and given up after 4 s (it was 850 ms, sooner than macOS may report a changed
  headset); the model has 90 s to load, and a recording it could not read waits for Retry or Discard;
  and a modifier tap is timed by when it happened, not by when Rasc got to it. Not
  run on a real M1.

## macOS 15

- **macOS 15 on real hardware** *(passed, 2026-12-09)*. The maintainer installed the
  published Rasc 0.2.8 on an Apple-silicon Mac running macOS 15 and reported Rasc,
  Voice to Scratchpad and Dictate working as expected. This is a manual check: the
  exact 15.x version and Mac model were not recorded here.
