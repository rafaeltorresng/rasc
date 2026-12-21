# MeetingProbe (W0)

Standalone macOS CLI probe for **Rasc Meeting Notes**: captures your microphone (`You`) and this Mac's audio (`Others`) via a Core Audio process tap, transcribes both locally with Fluid Speech Pro, prints live lines, and writes a Markdown transcript plus text-free metrics JSON when you stop.

> **Never write to or modify** `~/Library/Application Support/Rasc/`. Always clone the installed speech model into a separate directory with `cp -cR`.

## Step-by-step in Terminal.app

Run from **Terminal.app** (macOS attaches Microphone and Screen & System Audio Recording permissions to the launching terminal app).

### 1. Build the release binary

```bash
cd Experiments/MeetingCapture/MeetingProbe
swift build -c release
```

### 2. Clone the installed Fluid Speech Pro model (copy-on-write, read-only source)

```bash
cp -cR "$HOME/Library/Application Support/Rasc/Direct/VoiceModels/3b9d38a93d606f84011e5a0a669b7ea146375a22" \
  "$HOME/rasc-probe-model"
```

- `cp -cR` uses APFS copy-on-write cloning (near-instant, minimal extra disk space).
- Never point `--model` at `~/Library/Application Support/Rasc/` directly.
- Delete `$HOME/rasc-probe-model` when you are done testing if you want.

### 3. Run `.build/release/MeetingProbe` directly (do NOT use `swift run`)

Running the binary directly keeps permissions attached cleanly and avoids `swift run` signal/build overhead:

```bash
.build/release/MeetingProbe \
  --model "$HOME/rasc-probe-model" \
  --out "$HOME/Documents/Rasc Meeting Probe" \
  --aec on \
  --max-minutes 240
```

Options:
- `--aec on|off` (default: `on`) — enables `AVAudioEngine` voice processing with minimal other-audio ducking.
- `--max-minutes <n>` (default: `240`) — automatic stop limit.
- `--keep-audio` (default: **off**) — only pass for explicit debugging; otherwise no audio file is ever written to disk.
- `--vad-model <dir>` — optional local directory containing `silero-vad-unified-256ms-v6.0.0.mlmodelc`. Without it, MeetingProbe uses offline adaptive energy VAD (zero downloads).

### 4. Grant permissions

1. **Microphone:** System Settings → Privacy & Security → Microphone → enable **Terminal**.
2. **Screen & System Audio Recording:** System Settings → Privacy & Security → Screen & System Audio Recording → enable **Terminal**.
   - If no prompt appears or `Others` stays silent for 60 s while sound is playing (and no non-zero system audio has ever arrived since start), MeetingProbe prints instructions to stderr. Enable the permission, quit, and rerun.

### 5. Do a 30-second smoke test before the call

1. Start MeetingProbe and play a short clip or video in another app.
2. Speak a sentence into your mic.
3. Confirm both:
   - You can still hear system audio normally (not muted or severely ducked).
   - Both `[mm:ss] You: …` and `[mm:ss] Others: …` appear in Terminal.
4. Press `Ctrl-C` once to stop cleanly (a second `Ctrl-C` forces immediate exit with code `130`).

### 6. When to use `--aec off`

Use `--aec off` when:
- You are wearing **headphones** (little or no speaker bleed to cancel).
- `AVAudioEngine` voice processing degrades call playback quality or causes Bluetooth headsets (e.g. AirPods) to switch into a worse route/sample rate.

## Stopping and outputs

- Press **`Ctrl-C` once** for graceful shutdown: stops capture, flushes queued segments (including held `You` segments), releases the model, writes the final files, and removes the `.partial` file.
- Press **`Ctrl-C` a second time** to force immediate exit (`130`). Any lines already transcribed stay preserved in `<stamp>-meeting.md.partial`.
- Outputs are written **only** to `--out`:
  - `<yyyy-MM-dd-HHmmss>-meeting.md.partial` — written and flushed line-by-line during the call; removed on clean shutdown.
  - `<yyyy-MM-dd-HHmmss>-meeting.md` — chronological transcript with echo-dropped lines audited as HTML comments (`<!-- echo-dropped [mm:ss] (sim=0.xx): ... -->`).
  - `<yyyy-MM-dd-HHmmss>-metrics.json` — timings, RTF, CPU %, peak memory, buffer/echo counters. **No transcript text or audio.**
