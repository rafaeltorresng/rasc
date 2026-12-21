# MeetingProbe (W0) Report

**Status:** Built and unit-tested; **awaiting maintainer real-call validation today**. No real-call metrics have been recorded yet.

## What was built

Swift package at `Experiments/MeetingCapture/MeetingProbe` (macOS 15+, Swift 6.2, FluidAudio fork pinned at `386f7195670b77f2954c7ee143ec63fcb50b6c3b`):

- **`MeetingProbeCore`** (pure testable library, zero external deps):
  - `CLIOptions` — flags `--model`, `--out`, `--aec on|off` (default `on`), `--max-minutes` (default `240`), `--keep-audio` (default off), optional `--vad-model <dir>`, `--help`
  - `AudioRingBuffer` — bounded `os_unfair_lock` circular buffer with host-time tracking and explicit overflow counters (flat memory over 4 h)
  - `PCMResampler16k` — continuous `AVAudioConverter` resampler (preserves FIR state across chunk boundaries)
  - `MeetingSegmenter` — per-track streaming segmenter (pause cuts, min 1 s, max 30 s with quietest 300 ms cut near 30 s, flush on stop); default offline adaptive-energy VAD (zero downloads)
  - `EchoGuard` — drops `You` segments overlapping `Others` (500 ms acoustic slack) with normalized Levenshtein similarity ≥ 0.8 (case/diacritic/punctuation folded)
  - `SilentTapDetector` — triggers once after 60 s of silent system buffers while default output device is actively running (`kAudioDevicePropertyDeviceIsRunningSomewhere`)
  - `TranscriptSanitizer` — conservative artifact, hesitation, stutter, and pause-mark cleanup adapted from `VoiceTranscriptSanitizer`
  - `MetricsReport` & `MarkdownTranscriptFormatter` — JSON metrics strictly exclude transcript text and audio content; Markdown outputs chronological `[mm:ss] You:` / `[mm:ss] Others:` lines
  - `WavWriter` — debug WAV writer used only when `--keep-audio` is explicitly passed
  - `ProcessMetricsSampler` — `task_vm_info` (`phys_footprint`) + `getrusage` CPU %
- **`MeetingProbe`** (executable):
  - `MicSource` — `AVAudioEngine` input; `--aec on` enables `setVoiceProcessingEnabled(true)` and `.min` other-audio ducking (macOS 14+); listens to `kAudioHardwarePropertyDefaultInputDevice` and `AVAudioEngineConfigurationChange`
  - `SystemSource` — Core Audio process tap (`CATapDescription(stereoGlobalTapButExcludeProcesses: [ownProcessObjectID])`, `muteBehavior = .unmuted`), private aggregate device, IOProc, clean reverse-order teardown, default output device change listener
  - `SileroVadEstimator` — optional local-only FluidAudio `VadManager` wrapper (loads via `MLModel.load(contentsOf:)`, never calls `DownloadUtils`)
  - `MeetingTranscriber` — single serial actor over local Fluid Speech Pro (`AsrModels.loadLocalOnly`), splits > 15 s segments at quiet encoder-frame boundaries, releases model on stop
  - `MeetingProbeApp` — `SIGINT`/`SIGTERM` (`DispatchSource`), `--max-minutes` timer, live stdout printing, writes `<yyyy-MM-dd-HHmmss>-meeting.md` and `<yyyy-MM-dd-HHmmss>-metrics.json` only to `--out`

## Verified locally

- `swift test` in `Experiments/MeetingCapture/MeetingProbe`: **24/24 tests passed** across 7 suites (`AudioRingBuffer`, `MeetingSegmenter`, `EchoGuard`, `SilentTapDetector`, `MetricsReport`, `CLIOptions`, `TranscriptSanitizer`).
- `swift build -c release` in `Experiments/MeetingCapture/MeetingProbe`: **succeeded**.
- `./.build/release/MeetingProbe --help`: **succeeded**; invalid arguments exit non-zero.
- `cp -Rc` clone of `~/Library/Application Support/Rasc/Direct/VoiceModels/3b9d38a93d606f84011e5a0a669b7ea146375a22` into scratch path `/tmp/rasc-meeting-probe-model-test`: **succeeded** and cleaned up immediately.
- Confirmed `~/Library/Application Support/FluidAudio/` does not exist on this Mac; default VAD is offline adaptive energy so zero network downloads occur at runtime.

## Not yet verified (requires real call in Terminal.app)

- Real microphone capture and permission prompt (Microphone)
- Real Core Audio process tap capture and permission prompt (Screen & System Audio Recording)
- Live transcript quality (PT-BR / EN, names, missing or duplicated lines)
- Echo cancellation with/without headphones and `--aec on` vs `--aec off`
- CPU %, peak memory, thermal behavior, and energy over a long call (`powermetrics` skipped unless run with root)
- Silent-tap alert on a real denied-permission run
- Mid-call input/output device switching

## Maintainer real-call test log (fill after running)

- **Date / duration:** _TBD_
- **App / call type:** _TBD_
- **Headphones phase (10+ min, `--aec on`):** _TBD_
- **Speakers phase (5 min, `--aec on` / `--aec off`):** _TBD_
- **Peak memory / avg CPU / max CPU (from metrics JSON):** _TBD_
- **Zero-filled system buffers / ring overflows / echo drops:** _TBD_
- **Lag behind real time (queueLagMs / RTF):** _TBD_
- **Transcript quality notes (PT-BR, EN, names, missing/duplicated lines):** _TBD_
- **Failures or warnings:** _TBD_
