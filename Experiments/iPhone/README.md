# Rasc on iPhone: feasibility and design study

Status: direction approved by the maintainer (2026-12-10): build the iPhone app **with
sync**, using the approach in "Sync decision" below. Nothing here is built or verified on
an iPhone yet. The findings come from code reading, FluidAudio's docs and Apple's
docs and forums.

## Answer

**Yes, with caveats.** About a third of the Mac code moves over with little or no change.
The windowing and insertion layer does not. The first iPhone release ships **with iCloud
sync through the CloudKit private database** on both iPhone and Mac, chosen explicitly by
the user (see "Sync decision").

## What carries over

| Area | Evidence | iOS status |
| --- | --- | --- |
| Domain | `Rasc/Domain`, ~1.1k lines | Foundation only. Moves as is. |
| Persistence (GRDB, 11 migrations, FTS5) | `Rasc/Data`, ~1.2k lines | Moves. The one macOS hook (`NoteRepository.swift:888`, `NSApplicationWillTerminateNotification`) becomes a flush when `scenePhase` goes to background. |
| Refine and its guards | `Rasc/AI`, ~2.7k lines, no AppKit | Foundation Models also exists on iOS 26. Needs an Apple Intelligence iPhone (15 Pro or later). Keep it weak-linked and gated. |
| Home grouping and search model | `HomeSession`, `Home*Grouping`, `HistorySearchView` | Moves. |
| Voice engine | `VoiceModel.swift` (`AsrModels.loadLocalOnly(..., .fluidParakeetPro)`) | FluidAudio declares `.iOS(.v17)`. `VoiceCapture.swift` imports AppKit and KeyboardShortcuts and must be split. |
| AppKit shell | 15 of 20 `Platform` files, the NSTextView-based `ScratchpadView` (1.8k lines), `HomeView`, Settings, Onboarding, Sparkle, AX insertion, menu bar, NSPanel, global shortcuts | **Not portable.** Rewrite with a UITextView editor that keeps `NoteDocument`'s UTF-16 attachment contract (`Note.swift:296`). |

### Voice: feasible, with real risk to measure

- On the Mac, the Pro pack is 652 MB on disk, peaks at a 59 MB process footprint, and runs
  on CPU + ANE. FluidAudio's comment describes `fluidParakeetPro` as "an 8-bit Mac pack"
  (English fine-tune). **No iOS-validated Pro pack is documented.** FluidAudio's 110M model
  on iPhone measured about 400 MB of memory, a 19.9 s cold ANE compile and a 764 ms warm
  load. The Pro pack on iPhone has not been measured.
- Spike: Pro against `fluidParakeetMini`/`Pico` (same v3 contract) on a 6 GB and an 8 GB
  iPhone, measuring load, latency, jetsam headroom and battery.
- Keep the Mac rules: opt-in model download, release on background or memory warning,
  and a mic that opens only while recording.

### iOS entry points

| Entry point | Verdict | Notes |
| --- | --- | --- |
| Control Center / Lock Screen / Action button (iOS 18 `ControlWidget`) | Yes | One "New Scratch" control built on `OpenIntent`. Forums report that `openAppWhenRun` is unreliable. |
| One-press voice (`AudioRecordingIntent`) | Spike | Apple **requires a Live Activity** for the whole recording. Forum answers say a recording must start while the app is in the foreground, so the control opens the app already recording. |
| App Intent "Add to Rasc" (Shortcuts and Siri) | Yes | Takes text and adds a new scratch. Cheap to build and works without AI. |
| Widget | Yes | Tap target only. It never shows note content. |
| Share extension | Yes | Text or URL in, saved as a new scratch. |
| Keyboard extension for Dictate in any app | **No** | Extensions cannot use the microphone, even with Full Access. Bounce-to-app workarounds have no public API, broke in iOS 26.4, and risk rejection under guideline 4.4.1. |
| Apple Watch | No (MVP) | The model cannot run on the Watch, so it would only relay audio. |

## Sync decision

| Option | Value | Privacy / invariants | Cost |
| --- | --- | --- | --- |
| (a) Standalone | Pocket capture only. Notes never reach the Mac. | Keeps every invariant. | Low |
| (b) CloudKit private DB through `CKSyncEngine` (iOS 17 / macOS 14) | One scratchpad across devices. | No Rasc server or account; data stays in the user's own iCloud. Apple holds the keys unless **Advanced Data Protection** is on. ADP covers only fields declared `encryptedValues`, plus `CKAsset`s. Note content leaves the device. | Medium-high: iCloud and push entitlements on both apps; a provisioning profile for the Developer ID Mac build |
| (c) Peer / local network | Syncs only when both devices are nearby and awake. | Stays on device; needs a local-network permission and pairing UX. | High and fragile |
| (d) Export / import | One-off transfers. | Keeps every invariant. | Low; users won't keep doing it |

**Decision (2026-12-10): (b), shipped with the iPhone MVP on both apps at the same time.**
The maintainer decided the phone must sync, so sync moves out of a later phase and into the
first iPhone release (the Mac gets it in the same release). Why (b):

- No Rasc server, account, or backend to run, secure or pay for; data lives in the user's
  own private iCloud database, which Rasc cannot read.
- `CKSyncEngine` handles scheduling, push, retries, account changes and batching, so Rasc
  owns only the record mapping and conflict policy.
- Note content goes in `encryptedValues` (end-to-end with Advanced Data Protection;
  otherwise encrypted at rest with Apple-held keys). (c) is fragile; (d) is not sync.

Product rules for sync:

- **Explicit choice, never silent.** First launch of the iPhone app and the first Mac launch
  after the update ask once: "Sync thoughts with iCloud?" with a one-line privacy
  explanation; Settings has an on/off switch. No account screens; it uses the device's iCloud.
- **Local-first stays true.** SQLite remains the source of truth; capture, Keep, search
  and Refine never wait for the network; offline edits sync later. Turning sync off stops
  syncing and never deletes local notes.
- **Never lose text.** Keep-both conflicts, tombstones, no merges, and sync never resets
  the local database.
- What syncs: notes (content, document, images, dates, Kept state, origin). What stays
  local: FTS index, refinement history, voice review data, speech model, Custom Words,
  settings.

**GRDB to CloudKit mapping**

- One custom zone. Each note is a `CKRecord` named by `Note.id` (already a UUID).
  `content`, the `NoteDocument` blob and the dates go in `encryptedValues`; images go in
  `CKAsset`s.
- FTS, `refinement_revisions`, `voice_review`, the speech model and settings stay local.
- An additive migration adds sync metadata and the engine state. Sync never resets the
  local database.
- Conflicts: if only one side changed, take that side. If both changed, **keep both**: the
  server version stays in place and the local text becomes a new scratch marked as a
  conflicted copy. There is no merging and no text loss.
- Discard syncs as a `deletedAt` tombstone. A device purges it after 7 days only once the
  tombstone has propagated.
- Testing needs real devices, because CloudKit push does not work in the simulator.

## iPhone MVP (iOS 18 floor; Refine on iOS 26)

1. Launch opens a **blank scratch with the keyboard up**, with autosave.
2. **Keep/Kept** (copper accent), and Discard with Undo.
3. **Thoughts list and search**, using the same repository and FTS5.
4. **Voice to Scratchpad** after the opt-in model download.
5. One Control, the "Add to Rasc" intent and a share extension.
6. Markdown export.

**Do not build:** a keyboard extension or Dictate, a Watch app, iPad-specific layouts (the
same SwiftUI app runs on iPad), widgets that show content, Command Palette, Refine before
the core loop is solid, or Settings beyond the model (and later the sync toggle).

## Architecture

- Add a **`RascCore`** local package in the repo (not a new dependency) holding Domain,
  Data, AI and the voice engine, for `.macOS(.v14)` and `.iOS(.v18)`. Move files without
  changing behavior. The Mac app and `Scripts/test-domain.py`, which already builds all
  sources as a SwiftPM package, depend on it.
- Targets: `Rasc` (the macOS shell, unchanged) and `RascMobile` (app, control/widget
  extension and share extension). They share one **App Group** GRDB database.
- iOS hazards:
  - **`0xdead10cc` termination.** Holding SQLite locks in a shared container during
    suspension gets the app killed.
  - **File protection.** Use `CompleteUntilFirstUserAuthentication`.
  - **Writes from extensions.** Keep them to one small write API.
- GRDB and FluidAudio support iOS. KeyboardShortcuts and Sparkle stay Mac-only.

## Distribution

- **App Store and TestFlight only.** Every update goes through review, and TestFlight
  replaces Sparkle betas. The Mac stays on Developer ID + Sparkle. There is no universal
  purchase across the two channels, which affects pricing.
- **Privacy label:** "Data Not Collected" for (a) and (d). For CloudKit data the developer
  cannot access, the label likely stays "Not Collected", but confirm before submitting.
- **Model delivery:** either the existing pinned-manifest download or Apple-hosted
  Background Assets. Either way it is opt-in and verified. Expect review questions about
  the download, the mic purpose string and the Live Activity.

## Phased plan (one engineer, rough)

| Phase | Scope | Effort |
| --- | --- | --- |
| 0 Spikes | Voice packs on iPhones; Control → recording with a Live Activity; GRDB in an App Group | 1–2 wk |
| 1 Core split | `RascCore`, domain tests on an iOS simulator | 1 wk |
| 2 MVP | Editor, Keep, list/search, voice, entry points, export | 5–7 wk |
| 3 Sync | `CKSyncEngine` on iPhone and Mac, explicit choice, multi-device tests | 4–6 wk |
| 4 Ship | TestFlight, review, privacy label, Mac release with sync, docs and website facts | 2–3 wk |
| 5 Optional | Refine on iOS 26, iPad keyboard polish | 2–3 wk |

## Risks

- **Voice may not fit older iPhones.** Gate per device or use Mini, and say why in plain
  language. Text capture stays intact.
- **Cold-start recording** may not work from a control; the fallback opens the app and
  starts recording.
- **Sync bugs** (duplicates, lost edits) are release blockers. Mitigation: keep-both
  conflicts, tombstones, device tests, and sync off by default.
- **Two UI shells and an App Store release cadence** add maintenance. The shared core
  limits how much logic is duplicated.

## Decisions

1. **Build the iPhone app** — approved (2026-12-10). Floor: iOS 18; Refine on iOS 26.
2. **iCloud sync** — approved (2026-12-10) as described in "Sync decision". When it ships,
   update the invariants in AGENTS.md and `docs/DATA-AND-PRIVACY.md` ("no sync", "network only
   for Sparkle and the model download", "never send note content off-device") to: sync
   only to the user's private iCloud after an explicit choice, with encrypted note fields.
   Until then the current invariants describe the shipped app.
3. **Accept App Store distribution** for iOS, and set pricing across the two channels.
4. **`RascCore` refactor** — follows from 1.
5. **Verify before building:** CloudKit entitlement and provisioning for the Developer ID
   Mac build (direct distribution), and App Review handling of the speech-model download.
