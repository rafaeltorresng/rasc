# Voice Capture and Dictate

Voice Capture and Dictate are opt-in features for Apple silicon Macs running macOS 15
or later (the Fluid Speech Pro Core ML model requires macOS 15.0; before 0.2.8 the
features were gated to macOS 26). Rasc itself still targets macOS 14. Speech recognition uses Fluid Speech Pro
in verbatim mode (plus `VoiceTranscriptSanitizer` whitespace/hallucination cleanup).
Voice Capture opens the transcript in Scratchpad as an unfinished thought (`origin = .scratch`),
while Dictate inserts into the focused external app via `AXSelectedText` or copies to the
clipboard (and optionally keeps a local note with `origin = .dictation`). Refine remains a
separate explicit Scratchpad action.

## Try the local build (contributors only)

Regular users install the release DMG and enable Voice in Settings; the preview below is for development.

1. Open **Rasc Voice Preview.app**. This build has its own bundle identity
   (`com.rafaeltorres.rasc.voicepreview`), preferences, and microphone permission,
   while sharing the `Direct/Rasc.sqlite` note store (`~/Library/Application Support/Rasc/Direct/Rasc.sqlite`)
   used by Release builds. It includes the pinned speech model.
2. In Settings → Voice, enable the feature and choose a free global
   shortcut. You can also start from the menu bar. Wait for **Listening**
   before speaking. The first recording is when macOS asks for microphone access.
3. Press the shortcut again to finish (or hold it while speaking and release
   to finish). Scratchpad opens with the transcript
   and the caret at the end. Continue writing or use the usual Scratchpad
   commands for Refine, Keep, and Discard. Escape dismisses the Scratchpad
   and preserves the unfinished thought.
4. To check that both thoughts survive, start a typed scratch before recording.
   After the transcript opens, find the typed thought again in Home or Search.
   If an open dialog or concurrent edit delays the switch, the capsule offers
   **Open**. To retry microphone access after a denial, open System Settings
   from the status panel.

To build another isolated signed preview:

```sh
python3 Scripts/stage-voice-model.py /tmp/rasc-voice-model
Scripts/build-voice-preview.sh /tmp/rasc-voice-model
```

Staging downloads only pinned model files. To use a verified cached copy,
pass `--from path/to/model` to the staging script. The preview is ad-hoc
signed and contains no updater. A regular build without the packaged model
can import that same directory through **Choose Model Folder…**.

## Engineering and validation

- Shortcuts support both `KeyboardShortcuts` chords and clean single-modifier taps
  (`Option`, `Command`, `Control`, or `Shift` via `ModifierShortcutMonitor`, checking
  Accessibility trust without keylogging unrelated events). When Scratchpad already has
  focus, its native key handler also consumes the assigned shortcut so it cannot type into
  the note.
- **Tap versus hold (push-to-talk).** `VoiceShortcutHold` (pure, in `VoiceCapture.swift`)
  remembers a press that started a capture. Released before 300 ms it was a tap and the
  capture keeps recording until the next press; held longer, release finishes it, a
  release while still `checking`/`starting` discards it (no capture of silence), and a
  held capture with no detected speech is dismissed without the No Speech issue. Chords
  use the `KeyboardShortcuts` key-up event. Modifier-only triggers cannot start on press
  (the modifier may belong to another shortcut), so `ModifierTapRecognizer` begins a hold
  only after the modifier stays down 300 ms with no other key, modifier, click or scroll;
  input during the hold interrupts it, discarding a capture younger than 1.5 s and
  otherwise keeping it recording. Esc during a modifier hold cancels through the usual
  confirmation rules. A press while recording still finishes, and all starts go through
  the same `activate` path, so Secure Input refusal, Dictate target capture and per-start
  permission checks are unchanged. Toggle Scratchpad/Home modifier taps have no hold.
- **Microphone choice.** Settings → Voice → Microphone lists Core Audio devices with input
  channels (refreshed on device changes only while the Voice tab is visible) and stores
  the device UID (`voiceInputDeviceUID`). `VoiceMicrophone` resolves the UID once per
  recording and points the engine's input unit at it with
  `kAudioOutputUnitProperty_CurrentDevice`; a missing device, a refused selection, or a
  device that still fails on the last startup retry falls back to the system default
  without an error. Bluetooth handshake rebuilds reapply the same device.
- The capsule is a non-activating `.screenSaver`-level HUD during capture
  and shows a countdown warning during the final 15 s of the **300 s (5-minute)** limit.
- Audio capture allocates memory lazily in 5 s chunks up to the capture limit (`MicBuffer`), selects
  the active channel via `vDSP.maximumMagnitude` on multi-channel/USB interfaces, compacts
  short captures off the CoreAudio callback, resamples non-16 kHz streams through a reusable
  continuous `15 s` chunked `AVAudioConverter` loop inside `autoreleasepool` without
  resetting FIR filter state (`VoiceAudio.mono16k()`), guards audio-engine startup with a
  5.5 s HAL watchdog, and applies a dynamic transcription timeout
  (`max(30, audioSeconds * 0.5 + 15)`).
- Dictate (`VoiceTextInsertion`) wakes Electron accessibility trees (`AXManualAccessibility` /
  `AXEnhancedUserInterface`), refuses Secure Input (`IsSecureEventInputEnabled()` and
  `AXSecureTextField`), and inserts with `textWithSmartLeadingSpace` through
  `AXSelectedText`, falling back to a verified `AXValue` range replacement for editors
  that do not implement `AXSelectedText`. Electron/CEF bundles and
  Chromium/Firefox-family browsers are detected from their bundled framework or XUL
  executable rather than a bundle-ID allowlist; because those editors acknowledge AX
  writes without reliably applying or undoing them, they receive one Unicode keyboard
  event whose result is verified against the field. Multiline text is
  never replayed as keystrokes (Return could submit a chat composer) and stays on the
  clipboard. Focused elements are resolved from the app, the system-wide AX element
  and the app's main window; in-app delivery uses the captured SwiftUI field editor rather
  than only a bare first responder. Dictate never activates another app and
  preserves the focused app, window, first responder and caret across the cycle. Delivery is
  restricted to the target captured at start; a changed app or editor window produces an
  honest clipboard fallback instead of inserting elsewhere. The HUD distinguishes missing
  Accessibility, no focused field, incompatible target, failed insertion, and focus changes.
  Accessibility trust is re-read when Rasc becomes active, before capture, and before delivery,
  so the **Allow…** action appears only while this running app lacks permission. **Allow…**
  prompts for macOS Accessibility access and, if trust has not changed, opens Accessibility
  Settings once with clear instructions to enable Rasc.
- Standard Rasc distributions do not bundle the 622 MiB speech model. When you
  enable Voice Capture and choose **Download Speech Model**, an embedded
  sandboxed XPC helper (`com.rafaeltorres.rasc.VoiceModelDownloader.xpc`,
  with only `app-sandbox` and `network.client` entitlements) downloads the
  pinned files with HTTP `Range` resume support into its own cache and hands
  read-only file handles back to Rasc. Direct-distribution builds of the main app
  run without App Sandbox and carry no network client for Voice Capture; Rasc
  verifies every byte size and SHA-256 hash against
  `VoiceModelManifest.json`, atomically installs into
  `~/Library/Application Support/Rasc/Direct/VoiceModels/<revision>/` (Release) or
  `~/Library/Application Support/Rasc/Development/VoiceModels/<revision>/` (Debug),
  prunes older revisions,
  and clears the helper cache. You can also remove the installed model from
  Settings to reclaim storage, or import a local folder with **Choose Model Folder…**.
- Rasc does not load the speech model at launch. It warms the model in parallel
  when the microphone opens, so a recording shares the in-progress load. The
  microphone opens only when recording starts. The fixed 120 ms end buffer preserves
  speech near Finish. Silence never triggers Finish. The socket-free inference
  path loads one cleanly versioned Core ML pack with CPU + Neural Engine.
  Rasc releases the pack after 60 seconds idle, on sleep, under memory pressure,
  when removed, or when the feature is disabled, and loads it again on the next
  recording.
  A load needed by an active capture is protected until that capture finishes. Core ML can still specialize the model again on
  a cache miss. If a load fails with low available disk space, the capsule
  offers a disk-space message and **Retry** for the same recording.
- SQLite saves the transcript as an ordinary unfinished thought. The existing
  Scratchpad opening path flushes the previous thought and guards against
  concurrent edits before switching. If the switch must wait, the transcript
  is already searchable in Home. Recovery from a failed save retries the text.
  Older preview transcripts migrate from their pending review into normal notes.
- On an M3 Pro with 18 GB and macOS 26.5.1, a signed probe built from the
  integrated recognition and audio sources loaded the model in 18.09 s
  on its first run at that path and 201 ms after restarting at the same path.
  On two short EN/PT fixtures, inference took 38–63 ms. This excludes the
  microphone, the finish buffer, Scratchpad presentation and SQLite. Probe process footprint
  was 25 MB immediately after load, peaked at 59 MB across those observations,
  and dropped to 31 MB after release. The model occupies 652,304,885 bytes.
  A separate run retained the Release sandbox entitlements, received EPERM
  when connecting to a listening local socket, then transcribed both fixtures.
  This is an egress-denied inference test, with microphone and full-app
  latency measured separately in the earlier study. Path and configuration
  affect Core ML's device-specific cache. [Apple Core ML lifecycle](https://developer.apple.com/videos/play/wwdc2023/10049/)
- Audio up to 15 s uses one Fluid Speech Pro window. Longer audio decodes in contiguous
  windows chosen near pauses, in recording order. A bounded retry can recover a gap
  that contains audio energy. The retry adjusts gain only for wide level differences
  and is accepted only when it accounts for more audio and retains most earlier token IDs.
  Captures are capped at **300 s (5 minutes)** with streaming `16 kHz` chunk compaction (`MicBuffer`).
  [Long-form follow-up](../Experiments/VoiceCapture/Round5/REPORT.md#reliability-follow-up-after-5c4e5ad)
- The pinned batch path uses no streaming decoder or vocabulary rescoring.
  `VoiceTranscriptSanitizer.clean` normalizes spacing and strips
  isolated ASR filler/hallucination artifacts; Scratchpad and Dictate remain
  verbatim. Refine is invoked separately by the user. Recognition diagnostics
  record timing only. For current metrics see:
  - Round 4 FLEURS (`5.354%` pooled WER, `69.90 ms` p50 warm): `Experiments/VoiceCapture/Round4/RESULTS.md`.
  - Historical engine comparisons, software timing endpoints and the final reliability follow-up have separate provenance. [Voice evidence](evidence/voice-competitive-web-data.json)

## Release gates

- **macOS 15 on real hardware** *(passed, 2026-12-09)*. The maintainer installed the
  published Rasc 0.2.8 on an Apple-silicon Mac running macOS 15 and reported Rasc,
  Voice to Scratchpad and Dictate working as expected. This is a manual check: the
  exact 15.x version and Mac model were not recorded here.
- **Microphone consent across Sparkle updates** *(historical, ad-hoc era; since 0.2.5 releases share a stable Developer ID designated requirement)*. Two strict-verified
  integrated app builds shared the same bundle identifier, but their ad-hoc
  designated requirements failed cross-verification. The prior genuine local
  Sparkle trial also reproduced a microphone grant reverting to undetermined.
  Rasc checks authorization anew each explicit start and explains how to
  reauthorize. A release that promises permission continuity needs a genuine
  Sparkle test between two builds signed with a stable publisher identity.
  This Mac had no valid Developer ID Application identity. Signing policy and
  production update configuration are unchanged. [Apple TN3127](https://developer.apple.com/documentation/technotes/tn3127-inside-code-signing-requirements)
- **Model delivery and release packaging** *(resolved: releases ship without the model; the sandboxed `VoiceModelDownloader.xpc` downloads a verified pack on opt-in)*. The original gate was to choose between an included model
  and a separately distributed verified pack, then verify the signed release
  artifact and Sparkle upgrade size. The local preview includes the pack and
  has no model setup download. Imported assets have a stable path across app
  replacement. A fresh install, relocation, macOS cache eviction or model
  revision can still incur Core ML specialization.
- **Integrated native checks.** Real microphone permission and acoustic
  boundaries require a recording on the signed preview. Full VoiceOver and
  Full Keyboard Access interaction, physical key chords, Bluetooth route
  changes, separate displays, fullscreen Spaces, Stage Manager, and sleep
  on an actual capture still need device-level checks. The software fixtures
  cover states and outcomes but do not reproduce those physical conditions.
- **Fidelity and resource targets.** The study measured occasional errors
  that change meaning in PT/EN and mixed speech. The transcript opens as
  editable, unfinished text. Repeat cold capture, physical readiness and
  energy checks on memory-constrained Apple silicon before publishing.
