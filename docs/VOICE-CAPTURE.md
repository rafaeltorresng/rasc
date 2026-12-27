# Voice Capture and Dictate

Voice Capture and Dictate are opt-in features for Apple silicon Macs running macOS 15
or later (the Fluid Speech Pro Core ML model requires macOS 15.0; before 0.2.8 the
features were gated to macOS 26). Rasc itself targets macOS 15.0. Speech recognition uses Fluid Speech Pro
in verbatim mode, plus `VoiceTranscriptSanitizer` cleanup of whitespace, recognizer
artifacts and standalone hesitation fillers ("um", "uh", "éé", "hã", "euh", "ähm"),
then the user's optional **Custom Words**.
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
  remembers a press that started a capture. Released before 400 ms (the modifier tap
  limit) it was a tap and the capture keeps recording until the next press; held longer
  while `listening`, release finishes it. A release while still `checking`/`starting` is
  treated as a tap, so a slow keypress on a cold start never cancels. A held capture in
  which the model finds no words is dismissed without the No Speech issue when it is under 3 s;
  a longer one says that no speech was heard. Stop rejects a
  recording by itself only when it is digital silence; anything louder goes to the model,
  because speech near -60 dBFS is transcribed as well as louder speech. Chords
  use the `KeyboardShortcuts` key-up event. Modifier-only triggers cannot start on press
  (the modifier may belong to another shortcut), so `ModifierTapRecognizer` begins a hold
  only after the modifier stays down with no other key, modifier, click or scroll: 250 ms
  when no key was pressed in the last 2 s and the pointer has not moved since the press,
  400 ms otherwise, because Option also types accents and picks up drags. While a recording
  runs it is always 400 ms. A release before 400 ms is still a tap even if the hold had
  begun, so a slow tap keeps recording; input during the hold interrupts
  it, discarding a capture younger than 1.5 s. After that only a key or another modifier finishes it:
  a click or scroll does not, so one can look around while talking. While a hold is active the monitor polls `NSEvent.modifierFlags` every 250 ms
  and ends the hold if the release was missed. Esc during a modifier hold cancels through the usual
  confirmation rules. A press while recording still finishes, and all starts go through
  the same `activate` path, so Secure Input refusal and per-start
  permission checks are unchanged. Toggle Scratchpad/Home modifier taps have no hold.
- **Microphone choice.** Settings → Voice → Microphone lists Core Audio devices with input
  channels (refreshed on device changes only while the Voice tab is visible) and stores
  the device UID (`voiceInputDeviceUID`). `VoiceMicrophone` resolves the UID once per
  recording and points the engine's input unit at it with
  `kAudioOutputUnitProperty_CurrentDevice`; a missing device, a refused selection, or a
  device that still fails on the last startup retry falls back to the system default
  without an error. Bluetooth handshake rebuilds reapply the same device.
- The capsule is a non-activating `.screenSaver`-level HUD during capture, or the
  [notch surface](meetings/NOTCH-SURFACE.md) when Recorder → Position is Notch or Top. It
  shows a countdown warning during the final 15 s of the **1,800 s (30-minute)** limit.
- **Live text (Round 6 go, `Experiments/VoiceCapture/Round6/REPORT.md` §B).** When
  Listening starts, `VoiceModel.startLive` opens a session with two `AsrManager`s on the
  loaded model: `windows` makes exactly the calls the batch path would make, in order;
  `previews` decodes only display text. Every ≤500 ms (1.5 s in Low Power Mode, 10 s when the
  words are not shown, which only keeps long recordings quick to Stop) `VoiceCapture` calls `previewLive`,
  or every 2 s while `VoicePauseDetector` hears nothing new: resting completely would hide the live
  words of speech close to the room noise, which the detector misses and the model may not. It
  reads the new 16 kHz samples from `MicBuffer.liveSamples(from:)` (a partly filled
  capture chunk is handed to the streaming resampler early; `AVAudioConverter` output is
  bit-identical for any block size, so the recording is unchanged) and feeds
  `VoiceIncrementalTranscription`. A window is frozen (decoded with its gap-recovery
  retry) once its cut is final, `count ≥ start + 15 s − 1 frame + 3 s`; the preview is the
  frozen windows plus a plain decode of the current tail, cut provisionally once it passes 15 s. Ticks never overlap, so a slow
  decode coalesces into the next one. On Stop, `transcribe` checks that the audio seen
  live is a byte-exact prefix of the recording and decodes only the rest with the batch
  loop (with nothing frozen, it is the batch call itself, short-clip retry included);
  otherwise it decodes the whole recording on a fresh manager. `VoiceTranscriptSanitizer`
  then runs on the result exactly as before. Previews stop silently if a tick fails or
  takes over 2 s; memory pressure, cancel and model release end the session. The HUD
  shows the cleaned trailing ~90 characters (two lines, head-truncated, `secondaryText`),
  nothing while Secure Input is active, and VoiceOver gets it as the HUD value at most
  every 5 s. Push-to-talk, the cap and the countdown are unchanged.
  Validation (2026-12-10, M3 Pro, shipped pack cloned with `cp -c`, engine and batch code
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
- **Reuse the decode made at the pause (Round 8 plan, step 1).** `MicBuffer` feeds every
  10 ms window to `VoicePauseDetector`, which tracks the end of speech as audio arrives.
  A window is sound 6 dB over the noise floor (the quietest 50 ms of the last 1.5 s), or
  3 dB over it when that is within 40 dB of the speech level; speech starts when 3 of the
  last 5 windows are sound, so a key click does not count. The end is `reliable` only with
  150 ms of speech 15 dB over the floor, a speech level of at least -60 dBFS, and 20 dB
  between the speech level and the average noise. Exact digital silence never sets the
  floor. Once a reliable pause reaches 450 ms, the live preview loop runs
  `VoiceModel.decodeLive` in place of the next preview: the final path (frozen windows,
  last window with its retries, short-clip retry) on a copy of the live engine, kept with
  the 16 kHz sample count it covers. The HUD shows that text, and previews rest until
  speech resumes. On Stop (`VoicePauseReuse.plan`): if that decode was made for the
  current end of speech, the microphone stops as soon as the sound from before Stop has
  arrived (see *The end of the recording*); if speech resumed
  and paused 450 ms again before the next pause decode, the recording is decoded while
  the tail records; otherwise, and always after an interruption, the time limit or with
  an unreliable end, Stop is unchanged. The sealed recording's detector state then sets
  the minimum the kept decode must cover: its end of speech plus 410 ms.
  `VoiceModel.commitLive` commits the kept text only when it covers that much and the live
  audio is a byte-exact prefix of the recording; anything else decodes the recording as
  before. Nothing is inserted before Stop, so the committed text never changes on screen.
  Sanitizer, Custom Words and delivery are unchanged.
  Validated with the app's own files in `Experiments/VoiceCapture/PauseReuse` on Round 4
  FLEURS EN/PT, perturbed clips and synthetic quiet, noisy, room and fading variants (the
  Round 8 corpus was no longer on disk): pooled WER 7.04% today vs 7.06% with reuse over
  3,060 recordings, every per-cell 95% CI including zero; quiet and noisy clips lost no
  final word; 424 recordings reused. 300 ms was rejected: a last word that fades out needs
  ~330 ms of audio after it and the detector can end speech ~70 ms early. Stop→text p50
  (pt-BR): 3 s with a 500 ms pause 192 → 25 ms, 800 ms 193 → 1 ms; 8 s 221 → 54 and
  201 → 1 ms; pauses under 450 ms are unchanged. Needs manual check: real microphone,
  macOS 15, energy.
- **The end of the recording (`VoiceStopTail`).** macOS hands over sound at least 100 ms at a time
  (the tap's documented range is 100 to 400 ms, whatever size is asked for), and later still from a
  headset or on a busy Mac. A fixed wait after Stop could therefore close the microphone before the
  last word had arrived. `MicBuffer.heardUntil` tracks when the newest sample reached the microphone
  (the block's host time plus the device's `presentationLatency`), and Stop closes the microphone only
  once sound up to 120 ms after Stop has arrived (up to Stop itself when the pause decode is reused)
  and speech has been quiet for 200 ms, so a word still being said is finished. Speech that goes on is
  cut 400 ms after Stop, and a microphone that sends nothing is given up after 1 s. An interruption
  and the time limit do not wait. Simulated on 85 FLEURS sentence endings (EN/PT; clean, room noise,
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
- Audio capture allocates memory lazily in 5 s chunks up to the capture limit (`MicBuffer`), selects
  the active channel via `vDSP.maximumMagnitude` on multi-channel/USB interfaces, compacts
  short captures off the CoreAudio callback, resamples non-16 kHz streams while recording, one
  5 s chunk at a time (audio that still needs it at Stop goes through a continuous `15 s` chunked
  `AVAudioConverter` loop inside `autoreleasepool` without
  resetting FIR filter state, `VoiceAudio.mono16k()`), guards audio-engine startup with a
  5.5 s HAL watchdog (counted from the open microphone to its first frame), and applies a dynamic transcription timeout
  (`max(30, audioSeconds * 0.5 + 15)`).
- Dictate (`VoiceTextInsertion`) wakes Electron accessibility trees (`AXManualAccessibility` /
  `AXEnhancedUserInterface`), refuses Secure Input (`IsSecureEventInputEnabled()` and
  `AXSecureTextField`), and inserts with `textWithSmartLeadingSpace` through
  `AXSelectedText`, falling back to a verified `AXValue` range replacement for editors
  that do not implement `AXSelectedText`. Electron/CEF bundles and
  Chromium/Firefox-family browsers are detected from their bundled framework or XUL
  executable rather than a bundle-ID allowlist; because those editors acknowledge AX
  writes without reliably applying or undoing them, they skip AX and, like Chrome and
  Safari web apps, Spotlight, and native fields where AX writes are unavailable, receive
  a synthesized `⌘V` (`atomicPaste`). Multiline transcripts take the same paths as single
  lines: AX writes insert them directly, and paste inserts them in one `⌘V`; Return and
  Tab are never synthesized. Before pasting, Rasc waits up to 1 s (50 × 20 ms) for
  `⌥⌘⌃⇧` to be released and confirms the target is still frontmost (otherwise it falls
  back to the clipboard). Clipboard handling: when **Also copy to clipboard** is on and
  the clipboard is unchanged since recording began, the transcript is placed there and
  left there. Otherwise Rasc snapshots every pasteboard item and type, stages the
  transcript as one item marked `org.nspasteboard.TransientType` and
  `org.nspasteboard.AutoGeneratedType` (so clipboard managers skip it), posts `⌘V`,
  and restores the snapshot only if the pasteboard `changeCount` still
  matches the staged write, so anything copied in the meantime is never overwritten;
  the snapshot is also restored if `⌘V` cannot be posted. The staged text is a promise
  (`NSPasteboardItemDataProvider`), so Rasc learns when the app reads it: only then is the paste
  reported as inserted, at once, and the snapshot returns in the background at least 300 ms
  after `⌘V` (the next paste waits for that). If nothing reads it in 3 s, the paste is
  unconfirmed: with the clipboard unchanged since recording began the text stays there as an
  ordinary copy, so a very late paste is still right; otherwise the snapshot returns and the HUD
  holds the text. A clipboard manager that reads transient items counts as the reader. An AX write that changes the field unexpectedly is not
  followed by a paste (avoiding duplicates) and falls back to the clipboard. Fallbacks
  copy the transcript only if the clipboard is unchanged since recording began;
  otherwise the HUD holds it behind **Copy**. Focused elements are resolved from the
  app, the system-wide AX element and the app's main window; in-app delivery uses the
  focused SwiftUI field editor rather than only a bare first responder. Dictate never
  activates another app. The target is the app and field focused when the transcript
  is ready, not a target captured when recording began. The HUD distinguishes missing
  Accessibility, no focused field, no target app, unconfirmed delivery, and failed
  insertion.
  Accessibility calls wait at most 0.5 s each, and after one that runs out of time nothing more
  is asked of that app (`AccessibilityPatience`), so a hung app holds Rasc once rather than for
  every question. A write that got no answer is never repeated by another route.
  Accessibility trust is re-read when Rasc becomes active, before capture, and before delivery,
  so the **Allow…** action appears only while this running app lacks permission. **Allow…**
  shows the macOS Accessibility prompt; choosing it again opens Accessibility Settings with
  instructions to enable Rasc.
- Standard Rasc distributions do not bundle the 652 MB speech model. It downloads
  only after an explicit yes: **Start with Voice** in the Welcome Guide, which states the
  size, or **Download** in Settings or the capsule. If the connection drops during a
  download you approved, Rasc waits for the network and continues by itself, up to
  six times in a row, while the app stays open. Other failures say why and offer **Retry**.
  The download needs about 0.9 GB free, or 1.6 GB on a disk without APFS cloning.
  When the model is ready, one capsule says so without taking focus. It waits for a
  recording or a meeting to end. An embedded
  sandboxed XPC helper (`com.rafaeltorres.rasc.VoiceModelDownloader.xpc`,
  with only `app-sandbox` and `network.client` entitlements) downloads the
  pinned files with HTTP `Range` resume support into its own cache and hands
  read-only file handles back to Rasc. Direct-distribution builds of the main app
  run without App Sandbox and carry no network client for Voice Capture; Rasc
  clones each file from the read-only handle (or copies it where cloning is not
  possible), then verifies the byte size and SHA-256 hash of its own file against
  `VoiceModelManifest.json`, atomically installs into
  `~/Library/Application Support/Rasc/Direct/VoiceModels/<revision>/` (Release) or
  `~/Library/Application Support/Rasc/Development/VoiceModels/<revision>/` (Debug),
  prunes older revisions,
  and clears the helper cache. You can also remove the installed model from
  Settings to reclaim storage, or import a local folder with **Choose Model Folder…**.
- Rasc does not load the speech model at launch. It warms the model in parallel
  when the microphone opens, so a recording shares the in-progress load. The
  microphone opens only when recording starts. After Finish it
  stays open until everything said before has arrived (*The end of the recording*, above). Silence never triggers Finish. The socket-free inference
  path loads one cleanly versioned Core ML pack with CPU + Neural Engine.
  Rasc releases the pack after 60 seconds idle, on sleep, under memory pressure,
  when removed, or when the feature is disabled, and loads it again on the next
  recording.
  A load needed by an active capture is protected until that capture finishes. Core ML can still specialize the model again on
  a cache miss. If a load fails with low available disk space, the capsule
  offers a disk-space message and **Retry** for the same recording.
- macOS keeps its prepared copy of the model per system build, so the first load after a
  macOS update prepares it again. `VoiceModelUpkeep` does that load once per system version,
  with Voice on, the model installed, no recording or meeting, 2 minutes without input, on
  power, not in Low Power Mode and not hot. It opens no microphone, and the model is released
  as after any recording. Any successful load counts, a recording's included.
- The microphone starts before the capsule is drawn. Spelling and name checks used to fit a
  dictation are warmed once it is open, not when the text is ready.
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
- Audio up to 15 s uses one Fluid Speech Pro window, of up to 600 tokens (the library stops at 150,
  which cut the end off fast speech). It gets the same gap retry as the windows of a longer
  recording, so a soft second sentence is not dropped. Longer audio decodes in contiguous
  windows chosen near pauses, in recording order. A bounded retry can recover a gap
  that contains audio energy. The retry adjusts gain only for wide level differences
  and is accepted only when it accounts for more audio and retains most earlier token IDs.
  Captures are capped at **1,800 s (30 minutes)** with streaming `16 kHz` chunk compaction (`MicBuffer`);
  see *Recordings over 5 minutes* below.
  [Long-form follow-up](../Experiments/VoiceCapture/Round5/REPORT.md#reliability-follow-up-after-5c4e5ad),
  [300 s re-check](../Experiments/VoiceCapture/Round5/REPORT.md#300-s-re-check-after-the-leveled-whole-window-retry-2026-12-09)
- Each window is read on its own, so the model can close one with a period, or open the next with a
  capital, in the middle of a sentence. A lowercase next word removes the period. Otherwise the 14 s
  around the cut is read once more, and only that reading can change the period or the capital;
  words never change. Over 56 joins of continuous speech, wrong periods fell from 33 to 3 and wrong
  capitals from 25 to 3; over 71 joins of speech with pauses, from 31 to 2 and from 28 to 4. None of
  the 119 real sentence ends was lost, and word errors did not change. The cost is one extra decode
  for each doubtful join; the time it adds at Stop has not been measured.
- A clip that fits one window and decodes to no words, although it holds
  audio above the silence floor, is decoded twice more with 200 ms and 1 s of
  leading silence. Rasc keeps the result only when both retries produce the
  same words; otherwise the capture still ends as no speech. On 2,316 short
  crops (0.5–2.5 s) of the Round 3 and VoiceArena fixtures, 327 first passes
  were blank. The agreeing retries recovered 82 of them, with 83.9% of their
  words found in the full-clip transcript, against 82.5% for ordinary
  first-pass crops. Accepting the first non-empty retry instead recovered 204
  at 70.2%, often as confident text in the wrong language, so it was not
  adopted. Synthetic silence, noise, hum and click controls produced no text.
  [Short-clip study](../Experiments/VoiceCapture/Round5/REPORT.md#short-clip-blank-recovery)
- The pinned batch path uses no streaming decoder or acoustic vocabulary rescoring.
  `VoiceTranscriptSanitizer.clean` normalizes spacing, strips recognizer
  artifacts and removes standalone hesitation fillers, together with the pause
  commas or ellipses attached to them, recapitalizing a sentence that started
  with one. Sounds that are never words (EN "um"/"uh"/"uhm"/"erm"/"hmm",
  PT "éé"/"ã"/"ãh", DE "äh"/"ähm", FR "euh", IT "ehm", elongated "ehh") are removed
  anywhere. A short function word said twice in a row ("o o problema", "the the
  bug", "eu eu acho") keeps one copy; only words never doubled on purpose count,
  so "o que que é", "no no", "la la" and "that that" stay, as does any repeat
  with punctuation between. A phrase of two to four words begun twice in the
  middle of a sentence ("Did you did you feed the dog", "a gente a gente vai")
  keeps one copy too (`VoiceRestarts`): only an exact repeat with nothing but
  spaces between and a word right after it. Repeats that belong to the sentence
  stay ("step by step by the book", "quando eu vou eu vou de carro", "a friend of
  a friend of mine"), as does anything with a number. "um", "hm", "eh", "hã",
  "ahn" and "hum" are also real words or questions ("um carro", "um 5 Uhr",
  "I hum", "¿eh?", "hã?"), so they are removed only when set off by punctuation, as in "Um, so…". Discourse and
  uncertainty words ("like", "so", "tipo", "bueno", "maybe", "talvez",
  "quizás"), hyphenated answers ("uh-huh", "mm-hmm"), quoted mentions and
  identifiers stay. Removal applies to Voice to Scratchpad and Dictate alike,
  with no setting. Every other word stays verbatim, apart from Custom Words and
  dictated addresses below. Refine is invoked separately by the user.
  Recognition diagnostics record timing only. For current metrics see:
  - Round 4 FLEURS (`5.354%` pooled WER, `69.90 ms` p50 warm): `Experiments/VoiceCapture/Round4/RESULTS.md`.
  - Historical engine comparisons, software timing endpoints and the final reliability follow-up have separate provenance. [Voice evidence](evidence/voice-competitive-web-data.json)
- **Emails and web addresses** (`VoiceAddresses`) are the last text step. The model
  already writes the dots of an address, so nothing starts without a complete
  domain: "ana.silva arroba empresa.com" becomes `ana.silva@empresa.com`, and
  "fieldbook.app slash new" (or "barra") becomes `fieldbook.app/new`. "arroba"
  joins what is before it; "at" only when that can be nothing but a mailbox
  ("priya.raman at northwind.io", "the username should be ops at northwind.io").
  "Look at github.com", "contact us at example.com" and "an email to Maria at
  booking.com" stay. Times, prices and phone numbers are never touched. When the
  model hears "arroba" as a dot (`financeiro.padaria.com.br`), nothing can tell.
- **Custom Words** (`VoiceGlossary`, Settings → Voice) run right after
  `VoiceTranscriptSanitizer.clean`, for Voice to Scratchpad and Dictate, together with
  the built-in developer vocabulary (`VoiceDeveloperVocabulary`), so the pass runs even with an empty list. The pass is text-only and deterministic: no model,
  audio or network. A span of one to a few words becomes a saved term (or its
  optional "sounds like" spelling) when its letters match closely (≥ 0.75
  similarity), or a coarse phonetic key matches. Guards keep it conservative:
  ordinary dictionary words (English, Brazilian Portuguese and the user's
  spelling languages, via `NSSpellChecker`) need ≥ 0.9 letter similarity, never
  become a term of four letters or fewer, and a dictionary word is never recased
  when it already has the term's letters ("Merge" stays Merge; "Github" can still
  become GitHub); spans never cross punctuation or start or end on a stopword
  ("I like" stays, not ILIKE). A capitalized name the dictionaries or the macOS word
  list know ("Tailândia", "Justin") is protected the same way, unless it sounds the
  same as the term ("Thomas" for Tomas); names are also checked in Spanish. Each word
  carries the model's confidence (`VoiceReading`, the lowest of its tokens). Below 0.8
  the model was guessing: a word no dictionary knows then needs only 0.7 similarity in
  letters or sound, and a known name gives way to a term written almost the same (0.85:
  "Everton" for Weverton, not "Justin" for Austin). An ordinary word still stays. An
  exact "sounds like" always applies, so one that is an everyday word changes every use
  of it, and Settings says so as it is typed. Words inside a written address are never
  corrected. Meetings use the same corrector and confidence. Casing of the saved term,
  surrounding punctuation and possessives are kept. On the Round 6 set (271 clips, 43
  terms plus 64 distractors) exact term recall rose from 41.2% to 69.3% (real speech 40%
  → 83%), WER 10.01% → 9.03%, with one false insertion ("I like", since guarded) in 144
  term-free clips; about 10 ms per transcript.
  [Round 6](../Experiments/VoiceCapture/Round6/REPORT.md) Spellings far from the
  term (Voicek/Wojciech) need a "sounds like" entry. The list lives in the
  `voice_custom_words` table of the local notes database (migration
  `v12_voice_custom_words`), never in preferences or logs. A pasted list whose lines
  hold two fields, mostly two spellings of one word (`Whisper Flow,Wispr Flow`, as other
  apps export), or under a `wrong,right` header, is read as "sounds like" and word. When
  only some lines look like that, the likely misspelling is left out and Settings says so.

A built-in developer vocabulary (`VoiceDeveloperVocabulary`, 114 programming terms,
no aliases) runs in that same pass for Voice to Scratchpad and Dictate, on by
default. Ordinary English words were removed. Built-in terms are matched more
strictly than Custom Words: letters must be close on their own (no sound-alike
match), a longer word that starts with a term is a Portuguese or Spanish verb form
or plural ("deploya", "commitar", "commits") and stays as spoken, as does a plural
of a two-word term ("pull requests"), a four-letter term (gRPC, Vite) takes at
most one extra letter, and a term of three letters or fewer (PR, Git, API) only
fixes case and spacing ("jit" stays). A word of the macOS word list
(`/usr/share/dict/words`) is never replaced by a built-in term, which protects names
and rare words the spell checkers miss ("Jason", "Ural"); the list is memory-mapped
and searched only for a word about to be replaced. Run over all 235,976 entries of
that list, the built-in terms change none. A user term with the same letters
replaces the built-in spelling. [Round 7](../Experiments/VoiceCapture/Round7/REPORT.md)
measured it: on recorded Portuguese speech, term recall went from 64% to 85% with no
false insertion; on synthetic pt/en/es voices, 34% to 47% with 0 of 120 control
sentences changed. Terms Parakeet hears as other real words (async → sync,
Redis → heads, GitHub → YouTube) are not fixed, by design. The list is compiled into the app: no network, no extra model,
and it is not written to the notes database, Settings, or logs.

## Recordings over 5 minutes

The limit was 300 s before it was raised to 30 minutes. Up to 300 s nothing below applies: the calls to
the model and the memory held are those of before.

- **Same text as one decode.** A long recording is read in the same windows, cut at the quietest frame
  near 15 s, with the same join repair. Nothing new is cut or joined.
- **Stop stays short** because windows are read while you speak: about 1 s at 30 minutes, most of it
  cleanup, Custom Words, developer vocabulary and addresses, which run once over the whole text.
  Reading 30 minutes only after Stop took 16–18 s; that happens if no live session is left, for example
  after memory pressure in the first 5 minutes.
- **Memory.** The recording is kept whole, as 16 kHz Float32 (3.8 MB a minute, 110 MB at 30 minutes),
  so a failed decode can be retried from the start. Past 300 s the live engine lets go of the audio it
  has read (`releaseReadAudio`), keeping the 7 s a join looks back on, so there is one copy of the
  recording, not two. It drops whole encoder frames, so later cuts do not move.
- **Memory pressure and sleep** keep the live session of a recording over 300 s: dropping it would mean
  decoding everything at once at Stop. A slow live read stops the live words as before, and windows
  are then still read every 10 s without showing them.
- **A failed decode**, of any length, does not expire: it waits for Retry or Discard. The shortcut tries
  it again, Escape leaves one of 30 s or more where it is, and quitting Rasc is refused. A log out or
  restart does not wait for it, as before.
- **A slow Mac** is not given up on. The 30 s limit counts from the last sign of work (the model loaded,
  or one more piece read), not from Stop, and not while the Mac sleeps.
- **A forgotten recording** ends at 30 minutes like any other and delivers its text. No reminder was
  added: the capsule and the macOS microphone indicator stay visible, and a locked screen ends it.

Measurements: [`Experiments/VoiceCapture/LongRecording`](../Experiments/VoiceCapture/LongRecording/README.md).

## Dictate at the cursor

When the focused field exposes its text (`AXValue` and `AXSelectedTextRange`, or
an in-app editor), Dictate fits the transcript to the cursor. The recognizer
writes every dictation as a sentence, with a capital and a closing period.

- After a word, a digit or `, ; : (` on the same line, the first word loses its
  capital ("Eu acho que |" + "Devemos ir." → "devemos ir."). It keeps it when it
  is "I", has more capitals (PR, GitHub), or is a capitalized developer term
  (Docker) or a product named like a word (Slack, Notion). Closed-class words of
  English, Portuguese and Spanish (pronouns, articles, conjunctions, prepositions,
  frequent adverbs, never names) always lose it. Any other word loses it only when
  the system dictionaries know it and the macOS name tagger does not read it as a
  person, place or organization (Maria, Paris), and only on a Mac where the tagger
  first proves itself by finding the names in a known sentence for that language.
  Its models differ between Macs (on a CI runner it missed Maria and Paris), and the
  dictionaries accept "maria" and "paris", so without a working tagger the capital
  stays.
- Before a word or a digit later on the same line, the closing period is dropped
  and a space added when none is there. Before `. , ; : ! ?` the closing period
  is dropped.
- In a one-line field (`AXTextField`, `AXComboBox`) that holds no sentence yet, a single
  phrase of up to six words loses its closing period, as in a search field: names, titles,
  addresses and file names take none. Longer sentences keep it.
- At the start of a field or line, or after `. ! ?`, nothing else changes. Fields that
  do not expose their text get the transcript as before, with a space in front when it follows
  the last paste into the same app and nothing was typed or clicked since (`LastPaste`, which
  counts input events and never reads them). A shortcut with a letter counts as typing, so
  there the space is not added.

The clipboard copy and Dictation History keep the transcript unchanged.

## When the microphone fails

`VoiceMicrophoneHost` owns the microphone and never waits on macOS audio without a limit: 8 s to
open it, 1.5 s to close it, including on cancel. Past the limit the hung `VoiceMicrophone`, which
runs on its own queue, is replaced by a fresh one and closes as soon as macOS lets go of it. At
Stop, what was captured is transcribed all the same. With two still hung, new recordings fail at
once with **Microphone unavailable**.

A microphone that has sent only digital silence for 2 s (hardware mute, a virtual device with no
source) is named in the recorder: **No sound from <microphone>**. The first real sample clears it
for the rest of the recording, so pauses and quiet rooms never show it. Recording goes on.

When the microphone changes during a recording (a headset connects or runs out), the recording goes
on with the current one: `VoiceMicrophone` opens it, converts it to the rate the recording started
with, and appends to the same `MicBuffer` after 200 ms of silence. The recorder says **Switching
microphone…** until it delivers; what is said in that moment is lost. After three changes, or 4 s
without a new microphone, the recording ends and is transcribed.

A recording the microphone ended says so beside its result (**Inserted — microphone changed**,
**… microphone stopped**) and stays for 4 s.

## When the text cannot be delivered

Finished text waits as **Text ready — Copy** (`holdClipboardTranscript`) whenever copying it
would replace something copied during the recording. Two cases always wait there, with
nothing inserted, copied or saved to Dictation History, and without showing the words
(`holdPrivately`):

- Secure Input, or a secure text field, is active when the text is ready. Starting in a
  secure field is still refused with **Secure field active**.
- The screen locked or another user's session took over during the recording. The microphone
  closes at once, what was said is transcribed, and a dictation waits. Voice to Scratchpad
  saves its thought as usual.

Text that exists nowhere else ignores Esc and the next shortcut and has no timer. Only
**Copy** or the dismiss button ends it, and Voice cannot be turned off meanwhile. Quitting
Rasc asks first: **Copy and quit** or **Quit**. A log out, restart or shutdown goes on, unless
saving fails: a capture in progress is finished within 10 s and its text held instead of inserted; it is then
saved to Dictation History when that is on and Secure Input did not cause the wait, and otherwise
Rasc asks **Save and quit** or **Quit**, going on without saving after 30 s with no answer.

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
