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
- Two known bugs were worked around in a second pass: half a second of silence on each side, and a second reading
  with the simplest search when the first returned nothing. Errors went from 16.67 to 16.30%, and clips read as
  nothing from 39 to 26. The conclusion is the same.

### Languages the current model does not read

40 FLEURS clips each, with the two workarounds. Errors are by character in Chinese, Cantonese, Japanese, Korean and
Thai, and by word in the others. Where the current model does read the language, it is better: Spanish 3.2 against
4.5%, French 4.6 against 8.8%, German 3.2 against 7.6%.

| | TinyASR | Fluid Speech Pro | In the app, noticed by itself | Noticed at 4 s | at 2 s |
|---|--:|--:|--:|--:|--:|
| Korean | 3.4% | 190% | 3.4% | 39 of 40 | 35 of 40 |
| Indonesian | 4.7% | 93% | 4.7% | 36 | 28 |
| Arabic | 5.4% | 122% | 5.4% | 39 | 34 |
| Vietnamese | 6.2% | 99% | 6.2% | 40 | 35 |
| Japanese | 7.0% | 174% | 7.0% | 35 | 13 |
| Persian | 7.1% | 101% | 7.1% | 35 | 17 |
| Cantonese | 8.9% | 210% | 24.7% | 39 | 35 |
| Thai | 9.2% | 101% | 9.2% | 39 | 35 |
| Chinese | 10.9% | 144% | 10.9% | 40 | 36 |
| Hindi | 10.9% | 99.7% | 16.7% | 37 | 27 |
| Turkish | 12.3% | 97% | 12.3% | 38 | 22 |
| Bengali | 12.4% | 102% | 12.4% | 40 | 36 |
| Hebrew | 25.1% | 108% | not tried | | |

- **Noticing the language.** The detector picks the likeliest of the current model's 25 languages and the added ones.
  An added one counts when it is at least 60% likely, or when the current model was less than 70% sure of its own
  words, on average. "In the app" is the prototype with all 12 added at once: none of the 390 clips in Portuguese and
  English was taken for another language. With one language added, 2-second and 4-second cuts of them were, at most
  2 of 390. Three of 40 whole recordings in Cantonese, and three in Hindi, were taken for another language.
- **The wait.** Adding Japanese made a Portuguese or English recording of about 10 s wait 96 ms instead of 54
  (median), with the same text in 60 of 60. A Japanese one of 12 s took 312 ms.
- **When it fails.** The reader runs in its own process, without network. Killed twice during 240 readings, and with a
  damaged file, the first reading was kept every time and the longest wait was 0.7 s.
- Not measured: other Macs, a real microphone, two languages in one recording, meetings.

### As a light model for Voice and Dictate (2026-12-31)

TinyASR in place of the current model, through the app's own path: each recording is read a second at a time as it is
said, and Stop reads what is left. Same 390 clips, same M3 Pro, two threads, the pack `en-es-it-pt` and a Mac in
Portuguese and English.

| | Fluid Speech Pro (current) | TinyASR, light |
|---|--:|--:|
| Download | 652 MB | 38 MB |
| First time ready, once downloaded | 15.9 s | 0.13 s |
| Word errors, 390 clips | 8.21% | 16.06% |
| Portuguese, read | 4.11% | 6.16% |
| English: read / meetings | 5.81 / 16.7% | 10.36 / 31.1% |
| Portuguese and English mixed, long | 4.07% | 48.57% |
| Clips read as nothing | 5 | 32, all but 3 of them of 2 s or less |
| Wait for 3 / 10 / 60 s, whole recording, median | 42 / 57 / 666 ms | 81 / 105 / 588 ms |
| Energy above idle for the same clips | 73 J | 72 J |

- **What it is for:** a small download that is ready at once. It is not faster for a short dictation and does not
  spend less battery, so the app says neither.
- **Wait after Stop, reading along:** 103 ms median, 281 ms at the 95th percentile, 469 ms at most. A recording of 30
  minutes, with 40 s of silence first, took 198 ms, and the helper held 257 MB.
- **Threads.** Four read a short recording in 60 ms but spent 93 J. One spent 76 J and took 127 ms.
- **Language.** A guess under 60% gives way to the likeliest language of the Mac: 13 of 390 clips were then read in the
  wrong language, instead of 19. Clips in Spanish and French, on a Mac without them, were still noticed in 40 and 40 of
  40; German in 34.
- **When it fails.** Its process was killed twice during 200 readings: all 200 had the same text as undisturbed. The
  longest wait was 16 s, because macOS holds a process that ended before starting it again.
- Not measured: other Macs, a real microphone.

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
