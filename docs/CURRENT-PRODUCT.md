# Current Rasc product

This describes the current source. The latest published build and its installation requirements are listed in the [repository README](../README.md); source changes after that release are not yet shipped.

Rasc is **a scratchpad for unfinished thoughts**: the place before the note.
The core flow is Invoke → Capture → optional Refine → Keep → return to work.
The project is open source under the Apache License 2.0 (`LICENSE`, `NOTICE`); the
Rasc name and Twin Fish brand assets remain reserved under `TRADEMARKS.md`. GitHub is
source/transparency; download remains the primary product action when a verified
artifact is available.
Private-beta access requests, checkout and licensing are not current priorities.

## Lifecycle

- Invoke opens the panel with the current scratch. Capture does not require a title or destination.
- Autosave persists locally. Esc hides the panel and preserves the current scratch.
- Keep persists a kept timestamp, clears the active scratch and returns to work.
- Unkeep returns the thought to unfinished status. Copy and Share are explicit handoffs.
- Export Thought saves a portable Markdown copy with any images. Export Thoughts
  offers Kept, All, and an explicit searchable selection. All includes unfinished
  thoughts. Export preserves the source thought and its lifecycle state.
- Discard soft-deletes. Undo restores its content, original dates and Kept state while
  the repository/session remains alive (up to 50 recent discard entries). No Trash
  screen or recovery across restart is promised; expired discards older than 7 days
  are purged automatically on app launch. A stale Undo receipt cannot restore a later
  discard.
- Settings → General also provides **Back Up Database…** to write a consistent SQLite
  snapshot without quitting Rasc.
- Undo never overwrites a newly typed scratch merely to bring back a discarded one;
  the restored thought remains available in Home.

## First run

First run teaches the loop in the real panel: shortcut, capture, optional Refine, Esc.
The Ready screen lists **Open Scratchpad**, **Open Home**, and **Command Palette**
("Search, Keep, Voice, and Settings") with live shortcuts, plus **Launch at Login** and
**Finish**; Refine optionality is presented during capture practice. After at least three
notes and a second Home visit, Home shows a one-time, dismissible Search tip.
Established installs are migrated as onboarding-complete and never see a forced tour.

## Voice Capture and Dictate

On Apple silicon with macOS 15 or later, enable Voice in Settings and record either a
standard global shortcut or a clean single-modifier tap (`Option`, `Command`, `Control`,
or `Shift`; Accessibility permission is requested only when using global modifier-only
shortcuts or cursor insertion). The menu bar can also start, finish, or dismiss capture.

- **Voice Capture** (max **5 minutes / 300 s** with a 15 s warning countdown): wait for
  Listening, speak naturally, then press again. The transcript opens in Scratchpad as a
  new unfinished thought (`origin = .scratch`) with the caret at the end. Continue writing,
  use Refine, or Keep or Discard with the usual commands; any previous scratch stays
  searchable in Home.
- **Dictate:** inserts verbatim directly into the focused external text field via
  Accessibility `AXSelectedText` (verified against the field's resulting value, and
  refusing Secure Input / password fields). Native editors that do not expose a
  settable selection use a verified `AXValue` range replacement. Electron targets
  that acknowledge AX writes without applying them receive one Unicode keyboard
  event instead, verified against the field; multiline transcripts stay on the
  clipboard so Return is never synthesized. If insertion cannot be verified,
  Dictate copies to the clipboard with a brief non-activating HUD feedback
  capsule (`.copiedFallback` auto-dismisses after 4 seconds, or stays visible
  until `Esc`, dismissal, or **Allow…** when Accessibility permission is missing).
  Defaults keep a copy on the clipboard and save a local note in Rasc
  (`origin = .dictation`). Home separates these automatic copies into
  **Dictation History** while keeping written notes, Voice to Scratchpad, and
  any Kept dictation in **Thoughts**. See [VOICE-CAPTURE.md](VOICE-CAPTURE.md).

## Integrations

Other apps can hand Rasc text or open it; nothing leaves the Mac and no integration can
Keep, Discard, edit an existing thought, or run anything else.

- **Shortcuts and Spotlight** (App Intents, running in the Rasc process):
  - **New Thought** (optional Text). With text, saves it as a new unfinished thought
    (`origin = .scratch`) in **Thoughts** without opening a window or touching the current
    scratch, and confirms "Saved to Thoughts in Rasc." Without text, opens Scratchpad on a new
    blank thought, like **New Scratch**.
  - **Open Scratchpad** opens the panel with the current scratch, as the global shortcut does.
  - **Search Thoughts** (optional Query) opens Quick Search with the query filled in.
  - **Start Voice to Scratchpad** starts a recording only when Voice is on and the speech model
    is set up; otherwise it explains why (unsupported Mac, Voice off, model not ready, or a
    capture already in progress).
- **Links:** `rasc://new?text=…` (same as New Thought; `rasc://new` alone opens a blank
  thought), `rasc://open`, and `rasc://search?q=…`. Other actions, extra path segments,
  credentials, ports and fragments are ignored. Saving text from a link does not bring a Rasc
  window forward and hands focus back to the app you were in.
- **Services:** select text in any app and choose **Services → New Rasc Thought from
  Selection** to save it as a new unfinished thought without opening a window.

Incoming text has line endings normalized, control characters (except newline and tab)
removed and surrounding whitespace trimmed; it is otherwise saved verbatim. Text is limited
to 100,000 characters and search queries to 500. Over-long input is refused
(Shortcuts shows why; Services and links save nothing). If saving fails, Rasc shows an alert
rather than dropping the text silently.

## Refine

Foundation Models operates on-device on macOS 26+ when Apple Intelligence and its
model are available. Rasc supports macOS 15+ (Voice and Dictate included). Rasc 0.2.8 still
launches on macOS 14, which is no longer supported; the next release raises the deployment
target to 15. Capture, Keep and retrieval do not depend on Refine availability. When
Refine is unavailable, Rasc states the specific reason: older macOS, Apple
Intelligence turned off, model not ready yet, Mac not eligible, or unsupported
language.

Each request is isolated. A suggestion remains pending, with three comparison views:
Suggested (the proposed text), Changes (a word-level strike/underline diff) and
Original. Left and Right arrows cycle them; Return accepts, Esc uses the original.
Selection previews show the whole note with only the selected passage replaced.
Use original/Esc leaves the original intact. Accept suggestion persists
only after revision/snapshot validation and supports Undo.

Neutral confirmations can disappear; errors and instructions remain until dismissed
or the user changes the thought. Save failures take precedence over onboarding hints.

## Retrieval and keyboard behavior

Home offers two discrete views without folders, tags, or a sidebar:
**Thoughts** (initial and primary: written notes, Voice to Scratchpad, and
intentionally Kept dictations) and **Dictation History** (chronological local
copies saved by Dictate that have not been Kept). Using **Keep** on a dictation
preserves `origin = .dictation` without duplicating the note and moves it into
**Thoughts**; **Unkeep** returns a kept dictation to **Dictation History**.

In **Thoughts**, Home separates Kept and temporal groups. Initially it shows the newest 12 Kept,
with explicit Show all/Show fewer access to every remaining Kept. The default view
is the compact list: kept marker (kept rows only), single-line title, optional
single-line excerpt, right-aligned timestamp. A toggle in the header switches to a
card view that shows a multi-line excerpt of each note; ordering, search, selection
and keyboard navigation are identical in both views, and the choice is remembered.

Arrows move within the visible order in both views — by row in the list, by cell in
the card view; there is no horizontal wrap. Search-field caret editing stays
distinct from list navigation; Down or Return transfers focus to results.

Home supports multi-selection (`⌘`-click, `Shift`-click/arrows, `⌘A`) with batch Copy,
Export…, Discard (asking confirmation above 10 items), and Clear. Home Search
scopes to the active view (**Thoughts** or **Dictation History**). Both retrieval
surfaces use local FTS5 (not AI), prioritizing Kept notes (`-0.15` on BM25) and
scratch thoughts (`-0.05` on BM25). Quick Search (`⌘P`) shows recent **Thoughts**
when the query is empty and searches globally across **Thoughts** and **Dictation
History** once you type, showing a dictated marker on dictation results.
Snippets prefer context around an actual query term. Quick Search shows up to 12 results
with a truncation hint; Home Search shows up to 500 with a hint to narrow the query. The
visible action is Search thoughts (`⌘P`); legacy “find” remains a palette search alias.

## Presentation

Graphite Paper is the default, with warm paper, neutral graphite, and copper for Keep and Kept. Settings → Appearance offers Graphite Paper, Slate, Porcelain, and Custom in System, Rasc Light, or Rasc Dark mode. Custom has independent Background and Note Text colors for Light and Dark, a live preview, and a palette reset. Apply saves the chosen colors after the palette passes contrast checks. Restore Default Theme switches to System and Graphite Paper and retains the saved Custom palette.

Note Text Size offers Small, Default, and Large for Scratchpad, Refine comparisons, and Home and Search note content and search fields. The default Scratchpad body is 16 pt. See the [design system](DESIGN-SYSTEM.md) and [brand](BRAND.md).

## Known limitations and scope boundaries

- **Direct distribution & signing:** Published builds target Apple silicon (`arm64`), run without App Sandbox (with `VoiceModelDownloader.xpc` sandboxed), and are Developer ID signed and Apple-notarized with Hardened Runtime (since `0.2.5`; the latest published release is `0.2.8`, build 40). Sparkle checks `https://rasc.app/appcast.xml` passively in the background and installs only after explicit confirmation (`Check for Updates…` is also available).
- **Dictate & Voice Capture:** Requires macOS 15+ on Apple silicon and the opt-in `622.09 MiB` (`~650 MB`) offline speech model. Recordings have a `300 s` (5-minute) cap. Multiline Dictate transcripts stay on the clipboard rather than replaying `Return`, and target-app focus changes during capture fall back to the clipboard (`Focus changed — copied`).
- **Refine:** Requires macOS 26+ on a compatible Mac with Apple Intelligence enabled; may still alter a detail or decline an edit, which is why acceptance is always explicit.
- **No added product scope:** No backend, account, sync, cloud AI fallback, telemetry, folders, tags, or automatic deletion/retention policies. Future capabilities (such as optional vocabulary customization) are not shipped.

## Validation boundaries

Automated domain tests cannot validate VoiceOver, Full Keyboard Access, active-window
focus or Spaces (`658` domain tests + `AppReliabilityScaleTests`, and `713` tests in `56`
suites in the full `xcodebuild test` run pass for 0.2.8; synthetic
Light/Dark UI captures in [docs/evidence/screenshots/](evidence/screenshots/manifest.json)
are historical layout evidence from `30c5c14`). Physical desktop interaction items
remain tracked in the [manual checklist](NATIVE-UI-VALIDATION.md).

No notes, clipboard contents or credentials belong in diagnostics. Streaming `16 kHz`
audio resampling (`VoiceAudio.mono16k()` in `VoiceMicrophone.swift`), fail-closed SQLite
WAL + `v11_scale_indexes_and_origin`, and Developer ID + notarized Sparkle distribution
(`Scripts/release/build-signed-release.sh`) are current on
`main` (earlier `0.1.16` build 22/31 records remain historical provenance in
[RELEASE.md](RELEASE.md)).
