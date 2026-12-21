# Reuse the decode made at the pause: validation

Step 1 of the Round 8 plan ([Round8/REPORT.md](../Round8/REPORT.md)). Once speech has been silent for a while
during recording, the live session decodes the recording through its final path. At Stop, that text is
committed if nothing was said after it. This folder holds the bench that tested the shipped code, how to
run it, and the scores it produced. Transcripts are not stored here.

## What was measured

`Bench/main.swift` (PauseBench) builds against the app's own `VoiceModel.swift` and `VoiceMicrophone.swift`,
copied in unchanged by `scripts/build.py`. Those files contain `MicBuffer`, `VoicePauseDetector` and
`VoicePauseReuse`. The bench feeds 48 kHz 512-frame blocks in place of the microphone and follows
`VoiceCapture`'s sequence.

- **accuracy** (logical time). For each clip, variant and pause P before Stop, there are two flows:
  - *today*: the recording up to P plus the 120 ms end buffer, decoded in batch.
  - *reuse*: the same audio streamed through the detector, following `VoicePauseReuse`'s plan, then either
    committing the kept decode or decoding as today.

  WER uses the Round 5 tokenizer. The difference has a paired bootstrap 95% CI.
  *lost end* flags reused texts whose ending lost words that today's text has. Each flag was then read by hand.
- **latency** (wall clock). Blocks arrive at recording pace, with previews every 500 ms and the app's 40 ms
  loop. The bench measures Stop → raw text for both flows.

Speech model: Fluid Speech Pro (Parakeet TDT v3, revision `3b9d38a9`), read-only APFS clone. Apple silicon,
macOS 26.

### Corpus (deviation from the brief)

The Round 8 corpus (voicearena, round3-held, longform) is no longer on disk; it was in a cleaned temporary
folder. These runs use the Round 4 corpus instead:

- FLEURS: 30 EN and 30 PT clips.
- 75 perturbed clips (base variant only). `scripts/make_manifest.py` builds the manifest.
- Synthetic variants of the FLEURS clips, applied to the 16 kHz audio:

| variant | what it models |
|---|---|
| base | as recorded |
| quiet20 / quiet30 | speaker 20 / 30 dB quieter |
| noise10 / noise5 | white noise 10 / 5 dB under the speech, whole recording |
| room | steady noise 40 dB under the speech (quiet room, laptop mic) |
| roomquiet | room, speaker 20 dB quieter |
| fade / roomfade | the last second of speech falls 20 dB (a trailing-off last word) |

After the last word, the recording continues with the clip's own trailing audio, then its quietest
200 ms repeated as room tone. No human recordings and no Rasc user data were used. Real microphone
input was **not** tested.

## Threshold: 450 ms, not 300 ms

The first version decoded at 300 ms of silence and committed with 260 ms of audio after the last
speech. Results are in `results/accuracy-300ms-rejected.json`:

- Pooled WER was equal to today's (7.29% vs 7.30%).
- It lost a real final word: *fade* and *roomfade* `en_us-1741`, "wilderness". The first lens check below
  shows why.

A batch decode of that clip cut k ms after the true end gives:

| k (ms) | 0 to 270 | 300 | 330 and above |
|---|---|---|---|
| fade | "uninhabited" / "well" | "well" | "wilderness" |

So the model needs ~330 ms of audio after a faded last word. The causal detector ended speech 70 ms
early on it. The decode now runs at **450 ms** of silence (`decodeAfter = 7_200`), and a decode is
committed only when it holds **410 ms** after the last speech (`minimumTrailing = 6_560`, 40 ms of resampler
slack).

## Results at 450 ms (`results/accuracy-450ms.json`, 3,060 recordings)

Pooled WER: today **7.04%**, reuse **7.06%**. Every per-cell 95% CI of the difference includes zero. Pause
decodes were reused in 424 of 3,060 recordings.

| variant | pause | today WER | reuse WER | 95% CI diff | reused |
|---|---|---|---|---|---|
| base (132) | 500 | 6.31 | 6.38 | +0.00..+0.17 | 35 |
| base | 1000 | 5.37 | 5.37 | −0.10..+0.10 | 39 |
| quiet20 | 1000 | 4.80 | 4.72 | −0.25..+0.00 | 14 |
| quiet30 | 1000 | 4.72 | 4.65 | −0.25..+0.00 | 9 |
| noise10, noise5 | all | = | = | 0 | 0 (unreliable) |
| room | 1000 | 5.35 | 5.28 | −0.25..+0.00 | 18 |
| roomquiet | 500 | 5.67 | 6.14 | −0.08..+1.28 | 30 |
| fade | 500 | 6.30 | 6.38 | −0.16..+0.38 | 33 |
| roomfade | 1000 | 6.46 | 6.69 | −0.16..+0.82 | 39 |

At pauses of 0, 120 and 300 ms almost nothing is reused (the pause has not reached 450 ms), so texts are
identical to today's.

**Final words.** Five reused texts were flagged *lost end*. Read by hand:

- `pt_br-1891` (fade/roomfade): the enclitic "-o" in "acompanhando-o", on a 20 dB synthetic fade. Today's
  decode also drops it at some pause lengths (roomfade 1000).
- `en_us-1724`: "1100" written as "eleven hundred". No word lost.
- `en_us-1804`: reuse is correct ("Haiti"); today's had "heal". No word lost.

Quiet (20 and 30 dB) and noisy clips lost no final word. Under white noise 10 dB or less below the speech,
the detector marks the pause unreliable and Stop works as today.

## Latency (`results/latency-450ms-*.json`)

These are wall-clock medians of Stop → raw text in ms, on the same Mac as the accuracy runs. pt-BR uses
every third clip; en-US uses every fifth clip and has small n.

| language | length | pause before Stop | today p50 | reuse p50 | reused |
|---|---|---|---|---|---|
| pt-BR | 3 s | 0 | 196 | 199 | 0/10 |
| pt-BR | 3 s | 300 | 190 | 186 | 1/10 |
| pt-BR | 3 s | 500 | 192 | **25** | 8/10 |
| pt-BR | 3 s | 800 | 193 | **1** | 8/10 |
| pt-BR | 8 s | 500 | 221 | **54** | 7/7 |
| pt-BR | 8 s | 800 | 201 | **1** | 7/7 |
| en-US | 8 s | 500 | 221 | 111 | 1/2 |
| en-US | 8 s | 800 | 224 | 98 | 1/2 |

With a pause of about 500 ms or more before Stop, the text arrives almost at once. A 300 ms pause now
gets today's path; at the rejected 300 ms threshold, that case was 202 → 128 ms (3 s) and 212 → 127 ms
(8 s) (`results/latency-300ms-rejected-pt.json`). FLEURS EN clips reuse less often, because their pauses
carry non-stationary background about 20 dB under the speech, which the detector declines to trust.
Each pause decode replaces a preview, so decodes per recording rise by less than one.

## Not verified

- Real microphone input, AGC and voice processing, and real rooms.
- macOS 15.
- Energy use.
- The human-recorded Round 8 sets.

## Reproduce

```sh
# FluidAudio at the app's pin, and the SwiftPM repositories of its dependencies (from DerivedData)
python3 scripts/build.py <scratch>/pkg --app <repo> --fluidaudio <FluidAudio checkout> \
  --repositories <DerivedData>/SourcePackages/repositories
python3 scripts/make_manifest.py ../Round4/corpus <scratch>/manifest.json
B=<scratch>/pkg/.build/release/PauseBench
$B accuracy --models <model clone> --manifest <scratch>/manifest.json --out acc.jsonl \
  --pauses 0,120,300,500,1000 --variants base,fade,quiet20,quiet30,noise10,noise5,room,roomquiet,roomfade
$B latency --models <model clone> --manifest <scratch>/manifest.json --out lat.jsonl \
  --variant base --language pt-BR --every 3 --pauses 0,300,500,800 --seconds 3,8
python3 scripts/score.py accuracy acc.jsonl --out-json accuracy.json
python3 scripts/score.py latency lat.jsonl --out-json latency.json
```

`acc.jsonl` and `lat.jsonl` contain transcripts. Keep them outside the repository.
