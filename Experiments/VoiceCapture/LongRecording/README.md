# Long recordings (30 minute limit)

Does raising the limit from 5 to 30 minutes leave short dictation as it was, and what do long ones cost?

`Bench/main.swift` runs the app's own `VoiceModel`, `MicBuffer`, live engine and text passes, fed from
a file in 512-frame 48 kHz blocks, with a live read every 500 ms of audio. No microphone and no Rasc
data. **Before** is origin/main at `3aeac21`; past 5 minutes it runs with its limit raised to 30, and
also with one decode of the whole recording after Stop (**whole**).

```sh
python3 scripts/make_audio.py <audio>   # `say` into files, plus the FLEURS clips in Round4/examples
python3 scripts/build.py <pkg> --app <repo> --fluidaudio <checkout> --repositories <SwiftPM repositories>
python3 scripts/run.py <audio> <model folder> <out> <before>/LongBench <after>/LongBench
```

Results: [`results/summary.md`](results/summary.md), Apple silicon, 2026-12-26, with other builds
running on the same Mac, so times are upper bounds more than exact figures.

Limits of the measurement: peak memory is the process footprint, which leaves out what the Neural
Engine holds for the model; audio is fed faster than real time; the voices are synthetic, plus five
FLEURS clips repeated; no memory pressure, sleep or real microphone.
