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
- **Send to**, next to Share, hands one Kept thought's text to Obsidian, Things, or Apple Notes after that destination is chosen. A destination that is not installed is left out of the menu. Obsidian and Things are not opened when the link would be longer than 8000 characters, instead of sending a shortened note, and say so plainly without offering Retry. Obsidian receives the whole thought as the note text, with a cleaned first line as its file name. Unkept thoughts, empty thoughts, and thoughts with images do not offer it; images stay on Share and Export. The menu-bar item is shown only while that scratch is the key window.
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
A quick tap of a Voice shortcut starts recording and the next tap finishes it; holding the
shortcut longer than 400 ms is push-to-talk, recording while held and finishing on
release (a hold with nothing said is dismissed quietly; a release before the microphone
is listening counts as a tap, so recording continues until the next press). Settings → Voice → **Microphone** chooses the input device (default: **System
default**); a saved device that is disconnected falls back to the system default.

- **Voice Capture** (max **5 minutes / 300 s** with a 15 s warning countdown): wait for
  Listening, speak naturally, then press again. The transcript opens in Scratchpad as a
  new unfinished thought (`origin = .scratch`) with the caret at the end. Continue writing,
  use Refine, or Keep or Discard with the usual commands; any previous scratch stays
  searchable in Home.
- **Live text:** while recording, the HUD shows the last words heard (one or two lines,
  refreshed at most every 500 ms) in place of Listening/Dictating. It is display-only:
  Dictate never inserts it, it is hidden while Secure Input is active, and on Stop the
  committed transcript is the same full-recording transcript as without previews.
  VoiceOver reads it as the HUD's value, refreshed at most every 5 s.
- **Dictate:** inserts verbatim into the text field that has keyboard focus when the
  transcript is ready, refusing Secure Input / password fields (nothing is inserted or
  copied). Native editors get an Accessibility `AXSelectedText` write, or a
  `AXValue` range replacement when the selection is not settable, both verified
  against the field's resulting value. Apps built on Electron, CEF, Chromium or
  Gecko, Chrome and Safari web apps, Spotlight, and native fields without AX text
  writes get a synthesized `⌘V` paste instead; multiline transcripts take the same
  path as single lines (one paste, no Return or Tab keystrokes). Before pasting,
  Rasc waits up to about 1 s for held modifier keys to be released and checks that
  the target app is still frontmost. Unless the transcript should stay on the
  clipboard, Rasc snapshots every clipboard item, stages the transcript marked as
  transient (`org.nspasteboard.TransientType` / `AutoGeneratedType`), pastes, and
  300 ms later restores the snapshot if nothing else wrote to the clipboard in
  between. A paste is not read back. If insertion is unavailable or a write cannot
  be verified, Dictate copies the transcript to the clipboard with a brief
  non-activating HUD feedback capsule (`.copiedFallback` auto-dismisses after 4
  seconds, or stays visible until `Esc`, dismissal, or **Allow…** when
  Accessibility permission is missing). If you copied something else while
  recording, Rasc leaves your clipboard alone and the HUD offers **Copy** instead.
  Defaults keep a copy on the clipboard and save a local note in Rasc
  (`origin = .dictation`). Home separates these automatic copies into
  **Dictation History** while keeping written notes, Voice to Scratchpad, and
  any Kept dictation in **Thoughts**. See [VOICE-CAPTURE.md](VOICE-CAPTURE.md).
- **Polish** (Settings → Voice → Dictate, off by default): when on, Dictate applies
  local spoken commands in English and Portuguese — new line, new paragraph, scratch
  that (only the previous phrase in this dictation), and spoken lists — after filler
  removal. A command counts only when it is the whole phrase: isolated by a pause or
  by punctuation, or at the end of the dictation, with no further words before the next
  boundary. "nova linha", "abre o arquivo. nova linha", and "abre o arquivo ... nova linha"
  still insert a break. "adicione uma nova linha no arquivo" stays one sentence, and
  "apaga isso do código e refaz" leaves the previous phrase. Pause marks are read from
  the transcript before cleanup removes them. Voice to Scratchpad is unchanged. The app that is frontmost when the
  transcript is ready decides the result: Terminal and code editors get the raw
  transcript, Mail gets paragraphs, and every other app gets the commands plus, on
  macOS 26, a guarded on-device cleanup of about 1.5 seconds. If that cleanup is
  unavailable, fails, times out, or would drop a name, number, date, or identifier,
  Rasc inserts the command-processed text. Nothing leaves the Mac. Dictation History
  stores the raw transcript; the inserted or copied text may be polished.
- **Transcript cleanup (both modes):** standalone hesitation fillers such as "um",
  "uh", "hmm", "éé", "hã", "euh" or "ähm" are removed with the commas the recognizer
  put around them, without a setting; every other word stays as spoken, including
  "like", "tipo", "maybe" or "talvez". A pause written as "..." or "…" then goes
  too: it becomes one space before a lowercase word, a capital, a name, an acronym,
  or "I" ("vamos ... continuar", "abre um ... PR", "so ... I think"), and at the
  start or end of a line it is removed. The recognizer already punctuates the end
  of a sentence, so a pause never becomes a period. A pause after . ? or ! does
  not add a second mark. An ellipsis in quotes, code, or a path stays. A very short clip that
  first decodes blank is retried with leading silence, and the retry is kept only
  when two attempts agree.
- **Custom Words (both modes):** Settings → Voice → **Custom Words** holds names and terms
  Rasc should spell your way (up to 200 entries of 60 characters), each with an optional
  "sounds like" spelling (for example **Okafor**, sounds like "O'Caffer"). After filler
  removal, a deterministic on-device pass replaces close mishearings ("Pyndanic" →
  Pydantic, "data dog" → Datadog) and leaves ordinary dictionary words alone ("I like",
  "bar", "not when"). A dictionary word that already has the term's letters keeps the
  case that was spoken ("Merge" stays Merge). With an empty list transcripts are unchanged.
  The list is stored in the local notes database and included in **Back Up Database…**.
- **Developer vocabulary (both modes):** A built-in list of 115 programming terms (PR,
  pull request, merge, branch, commit, deploy, rebase, Git, API, PostgreSQL, and the rest)
  is ready for that same on-device pass. Ordinary English words were removed. It is still
  off until recorded speech is measured in Portuguese, English, and Spanish, so this list
  does not change transcripts. It is not stored, not shown in Settings, and has no guessed
  "sounds like" spellings. A term saved in Custom Words keeps that spelling when it is the
  same word.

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
model are available. Rasc requires macOS 15+ (Voice and Dictate included); the deployment
target is macOS 15.0, and Macs on macOS 14 stay on 0.2.8. Capture, Keep and retrieval do not
depend on Refine availability. When
Refine is unavailable, Rasc states the specific reason: older macOS, Apple
Intelligence turned off, model not ready yet, Mac not eligible, or unsupported
language.

Each request is isolated. A suggestion remains pending, with three comparison views:
Suggested (the proposed text), Changes (a word-level strike/underline diff) and
Original. Left and Right arrows cycle them; Return accepts, Esc uses the original.
Selection previews show the whole note with only the selected passage replaced.
Use original/Esc leaves the original intact. Accept suggestion persists
only after revision/snapshot validation and supports Undo.

For a one-off change, type `refine` and a short instruction in the Command Palette
(for example `refine shorter`, `refine more formal`, `refine in English` or
`refine as a bullet list`) and press Return. The instruction applies to that request
only and is never remembered; there are no named modes or presets. The suggestion is
previewed and accepted exactly like plain Refine, with the instruction shown in the
preview heading. Names, numbers, dates and identifiers are still preserved; an
instruction that explicitly asks for English, Portuguese or Spanish (`translate…`,
`in English`, `para inglês`, `al español`) translates the note while keeping names and
identifiers; naming the note's own language (`fix the English grammar`) does not. If the instruction cannot be applied safely, Rasc
says so and leaves the note unchanged.

Every suggestion passes deterministic checks before preview. Rasc sets aside a
suggestion that drops a hedge such as "maybe" or "talvez", strips accents
("água" → "agua"), or completes a note that ends with an ellipsis, and treats it as
no change. A transient on-device model error is retried once.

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

Home shows **Older than a week** above that list when a note was never Kept and was created more than seven days ago. The section lists the oldest five Thoughts (Dictate copies stay in Dictation History) and is absent when none qualify, while searching, in Dictation History, or after Hide. It is optional: if loading it fails, only the section is omitted. Its buttons are reachable with Tab and Full Keyboard Access. Hide is stored on this Mac and has no Settings row. While the section is hidden, the Command Palette includes Show Older than a week; choosing it clears that, opens Home, and the section can appear again. Each row offers Keep, Refine, Discard, and Not now. Keep is the same Home Keep action. Refine opens that note in the existing Refine preview and leaves the text unchanged until the suggestion is accepted. Discard registers the same Undo receipt as any other Home discard. Not now stores only that note's id, in dismissal order, and keeps at most 100, dropping the oldest when another is added. The next oldest fills the open slot; the text stays in the main list, the row shows the creation time, and a dismissed id stays dismissed while it remains in that list.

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

- **Direct distribution & signing:** Published builds target Apple silicon (`arm64`), run without App Sandbox (with `VoiceModelDownloader.xpc` sandboxed), and are Developer ID signed and Apple-notarized with Hardened Runtime (since `0.2.5`; the latest release is `0.2.9`, build 41). Sparkle checks `https://rasc.app/appcast.xml` passively in the background and installs only after explicit confirmation (`Check for Updates…` is also available).
- **Dictate & Voice Capture:** Requires macOS 15+ on Apple silicon and the opt-in `622.09 MiB` (`~650 MB`) offline speech model. Recordings have a `300 s` (5-minute) cap. Dictate delivers to the field focused when the transcript is ready, which may differ from the one focused when recording began. Paste deliveries are not read back, so a target that ignores `⌘V` receives nothing while the HUD reports Inserted.
- **Refine:** Requires macOS 26+ on a compatible Mac with Apple Intelligence enabled; may still alter a detail or decline an edit, which is why acceptance is always explicit.
- **No added product scope:** No backend, account, sync, cloud AI fallback, telemetry, folders, tags, or automatic deletion/retention policies. Custom Words correct only the final transcript text; there is no acoustic vocabulary boosting or pronunciation training.
- **iPhone:** The RascMobile target in this repository is in development and is not released. It is not part of the Mac download, and there is no App Store, TestFlight, or downloadable iPhone build. The source currently implements a local capture loop: a blank scratch, autosave, Keep, Discard with Undo, Thoughts, search, and Markdown export of one thought, in a SQLite file on the phone. Sync and voice are not implemented yet.

## Validation boundaries

Automated domain tests cannot validate VoiceOver, Full Keyboard Access, active-window
focus or Spaces (`738` domain tests + `AppReliabilityScaleTests`, and `793` tests in `64`
suites in the full `xcodebuild test` run pass for 0.2.9; synthetic
Light/Dark UI captures in [docs/evidence/screenshots/](evidence/screenshots/manifest.json)
are historical layout evidence from `30c5c14`). Physical desktop interaction items
remain tracked in the [manual checklist](NATIVE-UI-VALIDATION.md).

No notes, clipboard contents or credentials belong in diagnostics. Streaming `16 kHz`
audio resampling (`VoiceAudio.mono16k()` in `VoiceMicrophone.swift`), fail-closed SQLite
WAL + `v12_voice_custom_words`, and Developer ID + notarized Sparkle distribution
(`Scripts/release/build-signed-release.sh`) are current on
`main` (earlier `0.1.16` build 22/31 records remain historical provenance in
[RELEASE.md](RELEASE.md)).
