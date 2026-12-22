# Meeting Notes in Rasc — orchestrator handoff

> **Superseded in part (2026-12-21).** The maintainer decided that a meeting is a transcript, not a note: no notes surface, quotes, Refine or Shape Meeting. Call detection is on by default. Current behavior is in [MEETING.md](MEETING.md); this file remains as the original plan.

**Date:** 2026-12-21 · **Authorized by the maintainer:** a new product front for meetings (explicit request; this satisfies AGENTS.md "do not add … product scope unless explicitly requested"). The maintainer authorized everything needed to build it and wants to **test in a real meeting today**.

Read first: `AGENTS.md`, `docs/CURRENT-PRODUCT.md`, `docs/VOICE-CAPTURE.md`, `docs/DESIGN-SYSTEM.md` §1–4, `docs/BRAND.md`, `docs/DATA-AND-PRIVACY.md`, `Experiments/VoiceCapture/Round8/REPORT.md`.

---

## 1. What we are building, in one paragraph

**Meeting Notes**: during any call (Meet, Zoom, Teams, Slack, FaceTime, a browser tab), you write rough notes in the Scratchpad while Rasc transcribes **you** (microphone) and **the others** (this Mac's audio) **on this Mac**. No bot joins the call, no account, no cloud, no audio saved. When the call ends, the Thought holds your notes plus the transcript; on macOS 26, Refine can shape them into decisions, action items and open questions, with your notes kept word for word and the change reversible. It is a Thought like any other: searchable, Keepable, exportable.

Positioning: *the scratchpad for the meeting* — not an "AI notetaker". Granola's notes-first idea, superwhisper's local engine, Apple Notes' "the transcript lives in the note", with Rasc's rules: local, quiet, reversible, no setup.

## 2. References — what to take, what to leave

| Product | Take | Leave |
|---|---|---|
| **Granola** ([how it works](https://docs.granola.ai/article/transcription), [recipes](https://www.granola.ai/blog/meeting-recipes-repeatable-formats), [teardown](https://aiuxplayground.com/teardowns/granola/meeting-notes)) | Notes-first: a plain notepad during the call; your typed notes steer the summary. Two sources shown as two sides (system audio left, your mic right). A small floating indicator while another app is in front; click returns to the note. "Enhance" happens **after** the call, can be redone. Audio deleted right after transcription. | Cloud transcription and accounts; calendar integration; templates/recipes/chat across meetings; folders; sharing. |
| **superwhisper Meetings** ([docs](https://superwhisper.com/docs/modes/speaker-separated-meetings), [page](https://superwhisper.com/meetings)) | Mic + system audio, bot-free, fully offline with local models. Live transcript with speaker labels; summary when the call ends. Detection setting: Off / Notify / Auto-record. | Auto-record (Rasc never opens the microphone without an explicit start). Modes and model pickers. |
| **Apple Notes** ([record and transcribe](https://support.apple.com/guide/notes/apdb5106e334), [summarize](https://support.apple.com/guide/mac-help/mchl2102c2ae/mac)) | The recording and its transcript live **inside the note**; transcript is searchable and copyable; summary is a separate, explicit action. Native, quiet. | Saving audio. |
| **Anarlog / Hyprnote** ([repo mirror](https://github.com/bahodirr/hyprnote), [review](https://www.promptquorum.com/power-local-llm/anarlog-review)) | Proof that a local, open-source, bot-free notepad works on Mac. | **Do not copy code** (GPL-3.0; Tauri/Rust). Read for ideas only. |
| **AudioCap** ([insidegui/AudioCap](https://github.com/insidegui/AudioCap)), Apple sample "Capturing system audio with Core Audio taps", [Recall.ai desktop recorder notes](https://www.recall.ai/blog/av-foundation) | Reference implementation of Core Audio process taps (`CATapDescription`, `AudioHardwareCreateProcessTap`, aggregate device). Listen to `kAudioHardwarePropertyDefaultInputDevice` changes mid-call. | Check AudioCap's license before reusing any line; prefer writing from Apple's docs. |

## 3. Product spec

### Names (use exactly)
- Feature: **Meeting Notes**. Command: **Start Meeting Notes** / **Stop Meeting Notes**.
- The saved item is a **Thought** (origin `meeting`). Sections inside: your notes, **Transcript**, and (after Refine) the shaped notes.
- Speakers: **You** and **Others** (later: Others 1, Others 2 with diarization).
- No "AI", no "notetaker", no "bot" in UI copy except "No bot joins the call" in onboarding.

### Start (explicit, always)
1. Command Palette → **Start Meeting Notes**.
2. Menu bar item → **Start Meeting Notes**.
3. Optional global shortcut in Settings → Voice (unset by default).
4. Phase 3 only: **Suggest when a call starts** (one toggle, off by default). When another app starts using the microphone (Core Audio process list, `kAudioProcessPropertyIsRunningInput`, macOS 14+), show a non-activating capsule "Call detected · Start Meeting Notes" for 10 s. Never auto-record.

First start only: a sheet — "Rasc transcribes your microphone and this Mac's audio on this Mac. Audio is never saved or sent. Let people in the call know you're taking notes." → **Continue**. Then the system prompts for Microphone and **Screen & System Audio Recording**.

### During the call
- The Scratchpad opens on a new Thought with a one-line header: `Meeting · 12:04 · You ▮ Others ▮` (elapsed time, two tiny live level bars, neutral graphite — no copper, no orb, no animation at rest). The caret is in the body: **typing notes is the main thing**.
- **Transcript drawer** (⌘T or header click): live lines, Others left / You right, newest at the bottom, follows unless scrolled. Closed by default — content first.
- Esc hides the panel; recording continues. A small **capsule** (reuse the Voice HUD capsule) stays on screen: elapsed time + stop button; click returns to the note. Position: top-right, draggable, non-activating, all Spaces, above full-screen apps.
- Stop: ⌘⇧⏎ in the panel, the capsule's stop button, the menu bar, or the Command Palette. No confirmation.
- If system audio is silent for 60 s while sound is playing on the output device, show in the header: "Others aren't being recorded · Open Settings" (a denied tap returns silence, not an error).
- Limit: 4 hours, with a 5-minute warning. Sleep or lid close stops and saves.

### After the call
- The Thought shows your notes, then a collapsed **Transcript** section (`You 12:04 — …`, `Others 12:05 — …`), copyable.
- **Refine** on macOS 26 offers **Shape Meeting**: adds, below your notes, **Summary** (≤3 bullets), **Decisions**, **Action items** (owner only if a name was said), **Open questions**. Your notes stay verbatim; names, numbers, dates and identifiers preserved; uncertainty kept ("maybe Friday" stays maybe). Shown in the existing Refine preview; accept/discard; stored in `refinement_revisions`. On macOS 15: no Shape Meeting, plain-language reason, everything else works.
- Keep / Discard / Export as usual. Export Markdown includes notes, shaped notes, transcript.
- Search (Quick Search and Home) finds words said in the transcript.
- Home: the Thought appears in **Thoughts** with metadata `Meeting · 42 min`. No new Home section in v1.

### Privacy and copy changes
- `DATA-AND-PRIVACY.md`: today says Rasc "records microphone input only" and caps recordings at 5 minutes — update for Meeting Notes (system audio, 4 h, no audio on disk, transcript stored in the local database).
- Audio stays in memory only, in chunks of at most ~30 s per track, discarded after transcription. Transcript segments are written to the database as they are produced, so a crash loses at most the current chunk.
- No transcript, note or audio text in logs, diagnostics or defaults (timings and counts only).

## 4. Architecture

```
MeetingSession (@MainActor state machine: idle → preparing → recording → finishing → saved | failed)
 ├─ MeetingAudioCapture
 │    ├─ MicSource     AVAudioEngine input; voice processing (AEC) ON if it measures better; set
 │    │                voiceProcessingOtherAudioDuckingConfiguration to minimal ducking (macOS 14+)
 │    └─ SystemSource  CATapDescription(stereoGlobalTapButExcludeProcesses: [own pid]) +
 │                     private aggregate device + IOProc; muteBehavior .unmuted
 │    → both resampled to 16 kHz mono Float32, timestamped by host time, into two bounded ring buffers
 ├─ MeetingSegmenter   per track: FluidAudio VadManager (streaming) → segment at pauses,
 │                     min 1 s, max 30 s (force cut at the quietest 300 ms near 30 s)
 ├─ MeetingTranscriber one serial queue over the existing VoiceModel actor (model held for the whole
 │                     session, released after); Fluid Speech Pro, language per segment;
 │                     same cleanup + Custom Words + developer vocabulary as Voice
 ├─ EchoGuard          drop a You segment that overlaps Others speech and whose normalized text is
 │                     ≥ 0.8 similar to it (speakers without headphones)
 └─ MeetingStore       append TranscriptSegment rows; finalize duration on stop
```

Persistence (RascCore, migration **v13_meeting_notes**, data-preserving):
- `Note.Origin` gains `meeting`.
- `meetings(note_id PK/FK→notes ON DELETE CASCADE, started_at, ended_at)`.
- `meeting_segments(id, note_id FK CASCADE, track TEXT CHECK IN ('you','others'), start_ms, end_ms, text)`, index on `(note_id, start_ms)`.
- FTS: index segment text so Search finds it (either a second FTS5 table joined in `SearchRepository`, or append to the note's search projection — pick whichever keeps current search tests green).
- Discard/purge cascades; Back Up Database includes it; Export writes it.

Info.plist: add `NSAudioCaptureUsageDescription` ("Rasc transcribes the other people in your call on this Mac. Audio is never saved or sent."). Entitlements: the direct build is not sandboxed; `com.apple.security.device.audio-input` already present. Floors: process taps need macOS 14.2+, our floor is 15 — no gating needed beyond Refine's macOS 26.

Shape Meeting (macOS 26, Foundation Models, 4,096-token context per session): map over transcript windows of ~2,000 tokens → extract decisions / actions / questions with timestamps (new session per window); reduce with the user's notes → final sections (new session). Stateless, never reuses sessions across notes. Deterministic guard: every name, number and date in the output must appear in notes or transcript, else drop that line.

## 5. Workstreams for the orchestrator

Rules for every agent: branch per workstream, PR to `main`, Conventional Commits, **no `Co-Authored-By` or any attribution trailer, no tool footer in PR bodies**; never push to `main`; never touch `~/Library/Application Support/Rasc/` except a read-only `cp -c` clone of `Direct/VoiceModels/3b9d38a93d606f84011e5a0a669b7ea146375a22/`; never kill the maintainer's running Rasc; run builds/tests needing the keychain, Desktop or TCC with the shell sandbox off; tests use isolated storage; window/focus/Spaces/permission behavior must be verified manually and never claimed otherwise. FluidAudio is pinned at `386f7195670b77f2954c7ee143ec63fcb50b6c3b`; do not bump it.

| # | Workstream | Files it owns | Depends on | Done when |
|---|---|---|---|---|
| **W0** | **MeetingProbe (today)** — CLI that captures both tracks, transcribes live, writes Markdown | `Experiments/MeetingCapture/**` | — | The maintainer ran it in a real call today and the report has numbers |
| W1 | Audio capture in the app | `Rasc/Features/Meeting/MeetingAudioCapture*.swift`, `Info.plist` key | W0 findings | Two timestamped tracks; device change, sleep and denied-permission handled; unit tests on the ring buffer and silence detection |
| W2 | Segmenter + transcriber + echo guard | `Rasc/Features/Meeting/MeetingTranscri*.swift`, `MeetingSegmenter.swift`, `EchoGuard.swift` | W0 | 60-min synthetic two-track run: no growth in memory, segments in order, WER per track within 1 pt of whole-file decode |
| W3 | Persistence, search, export | `Packages/RascCore/**` (migration v13, repository, FTS), export | — | Migration tests from v12 with data; search finds transcript words; discard/purge/backup/export cover segments |
| W4 | UI: start points, header, drawer, capsule, first-run sheet, Settings | `Rasc/Features/Meeting/*View*.swift`, Command Palette + menu bar entries | interfaces of W1–W3 (stub them) | Manual validation in light/dark, Reduce Motion/Transparency, Increase Contrast, full-screen call, second monitor |
| W5 | Shape Meeting (Refine) | `Rasc/AI/**` or the Refine module, new prompt + guard | W3 | Eval on 10 synthetic PT/EN meetings: no invented names/numbers, user notes verbatim, reversible |
| W6 | Call detection (Notify) | `Rasc/Features/Meeting/CallDetector.swift` | W4 | Detects Zoom, Meet (Chrome/Safari), Teams, Slack huddle, FaceTime; no false prompt from dictation or Rasc itself |
| W8 | **Notch surface** for the shared capsule (Dictate, Voice to Scratchpad, Meeting Notes) — see §9 | `Rasc/Platform/NotchSurface*.swift`, capsule views in `Rasc/Features/VoiceCapture/VoiceCaptureView.swift` (coordinate with W4) | — (W4 uses it) | Prototype behind a Debug flag; recordings of every state on a notched display, external display, full-screen app and Spaces; decision note in `docs/` |
| W7 | Docs, CHANGELOG, privacy, site copy | `docs/**`, `CHANGELOG.md`, `README.md`; `rasc-web` `src/content/facts.ts` in its own PR | all | Docs describe shipped behavior only |

Parallel now: **W0, W3, W8** (and W1/W2 start from W0's code once it runs). W4 starts with stubs after W1–W3 interfaces are agreed. W5 after W3. W6 and W7 last. Ship behind a hidden Debug flag until W1–W4 pass manual validation; then a release goes through `docs/RELEASE.md`.

## 6. W0 — MeetingProbe, buildable in a few hours

Swift package `Experiments/MeetingCapture/MeetingProbe` (executable, macOS 15, depends on FluidAudio at the pinned revision).

```
swift run -c release MeetingProbe \
  --model <scratch clone of the installed Fluid Speech Pro folder> \
  --out ~/Documents/Rasc\ Meeting\ Probe \
  [--aec on|off] [--max-minutes 240]
```

- Captures mic (AVAudioEngine) and system audio (process tap excluding its own pid) — the two-track design above.
- Streaming VAD per track → segments ≤ 30 s → Fluid Speech Pro → prints `[mm:ss] You: …` / `[mm:ss] Others: …` live.
- Ctrl-C (SIGINT) finishes the current segments and writes `<date>-meeting.md` (transcript by time, You/Others) and `<date>-metrics.json` (no text: per-segment durations, decode ms, real-time factor, queue lag, peak memory, CPU %, energy if `powermetrics` unavailable then skip, count of zero-filled system buffers, echo drops). Output goes **only** to `--out`, never to the repo.
- No audio on disk by default (`--keep-audio` exists only for the maintainer's own debugging and is off).
- Detects the silent-tap case and prints how to grant **Screen & System Audio Recording** to Terminal.
- Run it from **Terminal.app** (permissions attach to the launching app).

Report `Experiments/MeetingCapture/REPORT.md`: per-track quality notes from the maintainer, echo with/without headphones and AEC, lag behind real time, CPU/memory over the call, failures. Commit only code and the report.

### Test today (maintainer)
1. Tell the people in the call that you're transcribing locally.
2. Terminal.app → run the command above; allow Microphone and Screen & System Audio Recording when asked (System Settings → Privacy & Security if no prompt appears; then rerun).
3. First 10+ minutes **with headphones**, then 5 minutes **without** (to measure echo).
4. Ctrl-C at the end. Open the Markdown; note what's wrong (names, Portuguese, missing lines, duplicated lines).
5. Send the agent: the metrics JSON and your notes on quality. Not the transcript unless you choose to.

## 7. Risks and gates

1. **Conversational Portuguese**: Round 3/8 measured ~22% WER on PT conversation (13% EN meeting). Gate: the maintainer judges today's transcript useful. If not, Cohere 2 Nano (18.1% on the same set, Round 8) is the fallback engine to re-test, with explicit language.
2. **Echo without headphones** → duplicated lines. Gate: EchoGuard + AEC remove most duplicates in W0.
3. **Energy/heat over an hour** with the ANE busy. Gate: < 10% CPU average, no thermal throttling in 60 min on battery.
4. **Silent permission denial** of system audio. Gate: detected and explained within 60 s.
5. **Scope creep**: no calendar, no bots, no sharing, no chat, no templates, no cloud, no folders. Diarization of Others (FluidAudio Sortformer / LS-EEND; check model license per checkpoint — NVIDIA Open Model License for Sortformer) is a later, separate PR.
6. **Consent and law**: some places require all-party consent; the first-run sheet says so plainly; Rasc never records without an explicit start.

## 8. Acceptance for v1 (all must hold)

- Start → first live transcript line within 5 s of someone speaking; Stop → Thought saved within 2 s.
- Notes typed during the call are never lost (existing autosave) and never altered by Shape Meeting.
- No audio file exists on disk at any time without `--keep-audio` (probe only).
- 60-minute call: memory flat, transcript complete, CPU budget met.
- Capture, Keep, Home, Search work with Voice disabled and with Meeting Notes unavailable.
- macOS 15: everything except Shape Meeting; macOS 26: Shape Meeting.
- Docs, CHANGELOG, privacy updated in the same PRs.

## 9. W8 — the capsule in the notch

One surface for every transient Rasc state, grown out of the MacBook notch (Dynamic-Island style), used by Dictate and Voice to Scratchpad first and by Meeting Notes in place of the floating capsule.

- **Nothing in the notch at rest.** It appears only while something happens and returns to the bare notch after. No widgets, media or clock (that is what separates Rasc from NotchNook/Alcove).
- **Geometry:** `NSScreen.safeAreaInsets.top`, `auxiliaryTopLeftArea` / `auxiliaryTopRightArea`; borderless non-activating `NSPanel` at status-bar level, all Spaces, full-screen auxiliary; black fill matching the notch, continuous corners, no shadow at rest. Screens without a notch (external displays, older Macs, a full-screen app hiding the menu bar) use today's capsule position. One code path chooses by screen; **no setting** unless validation shows people need it.
- **States, morphing from the notch** (matched geometry, ≤ 250 ms; Reduce Motion = cross-fade): Listening (level left of the notch, elapsed time right) → live text (drops down to 1–2 lines) → Transcribing → Inserted / Copied (brief) → collapse. Errors carry one action (Allow…, Copy). Meeting Notes: compact elapsed + recording dot; hover expands to the last line and Stop; click opens the note.
- **Rules:** never steals focus; Esc dismisses as today; live text hidden during Secure Input; VoiceOver labels; readable with Increase Contrast and Reduce Transparency; neutral black/graphite, no copper (Keep only), no orb, no decorative motion.
- **References:** Boring Notch (MIT — ideas, and code only with attribution if reused), NotchNook and Alcove (proprietary — ideas only), Apple HIG Live Activities / Dynamic Island.
- **Validation (manual, never claimed otherwise):** built-in notched display, external display, both at once, full-screen call, Spaces switch, menu bar auto-hide, light/dark.
