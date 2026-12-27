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
- Autosave persists locally 200 ms after the last key, and every 2 s while typing goes on. Esc hides the panel and preserves the current scratch. If a save fails, the text stays in the Scratchpad with a warning, reopening it saves again, and the stored version never replaces what you typed.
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

Welcome offers two equal choices: **Start with Voice** (one 652 MB download, started at once) and
**Just notes** (nothing downloaded). First run then teaches the loop in the real panel: shortcut,
capture, optional Refine, Esc. While the speech model is not usable, the last screen says
**Your notes are ready.** and shows the download, or why it stopped, with **Retry**.
The Ready screen lists **Open Scratchpad**, **Open Home**, and **Command Palette**
("Search, Keep, Voice, and Settings") with live shortcuts, plus **Launch at Login** and
**Finish**; Refine optionality is presented during capture practice.
Established installs are migrated as onboarding-complete and never see a forced tour.

## Voice Capture and Dictate

On Apple silicon with macOS 15 or later, enable Voice in Settings and record either a
standard global shortcut or a clean single-modifier tap (`Option`, `Command`, `Control`,
or `Shift`; Accessibility permission is requested only when using global modifier-only
shortcuts or cursor insertion). The menu bar can also start, finish, or dismiss capture.
A quick tap of a Voice shortcut starts recording and the next tap finishes it; holding the shortcut is push-to-talk (a single-key shortcut begins after
  250 ms, or 400 ms if you typed in the last 2 seconds or moved the pointer; a release before 400 ms
  is still a tap), recording while held and finishing on
release (a hold of under 3 seconds with nothing said is dismissed quietly; a release before the microphone
is listening counts as a tap, so recording continues until the next press). Settings → Voice → **Microphone** chooses the input device (default: **System
default**); a saved device that is disconnected falls back to the system default.

- **Voice Capture** (max **30 minutes**, as Dictate, with a 15 s warning countdown): wait for
  Listening, speak naturally, then press again. The transcript opens in Scratchpad as a
  new unfinished thought (`origin = .scratch`) with the caret at the end. Continue writing,
  use Refine, or Keep or Discard with the usual commands; any previous scratch stays
  searchable in Home.
- **Recorder:** Settings → Voice → Recorder shapes the capsule shown while recording, with
  a live preview. **Position** is Bottom (default, above the Dock) or Notch, where it grows
  out of the camera housing (**Top**, under the menu bar, on a Mac without a notch).
  **Style** is Full or Minimal: only the ink line and the time, with the controls appearing
  when you point at it. **Show words as you speak** turns live text off in Full.
- **Live text:** while recording, the HUD shows the last words heard (one or two lines,
  refreshed at most every 500 ms, every 1.5 s in Low Power Mode, and every 2 s while no new
  speech is heard) in place of Listening/Dictating. Hidden words are not read for display. It is display-only:
  Dictate never inserts it, it is hidden while Secure Input is active, and on Stop the
  committed transcript is the full final decode of everything said, never the preview.
  VoiceOver reads it as the HUD's value, refreshed at most every 5 s.
- **Faster Stop after a pause:** when you pause about half a second before pressing Stop, the
  recording was already decoded during the pause, so the text arrives without waiting for
  a final decode. Rasc does this only when it can clearly tell the pause from speech; with
  a quiet voice, a noisy room or any doubt, Stop decodes the whole recording as before.
- **Dictate:** inserts verbatim into the text field that has keyboard focus when the
  transcript is ready, refusing Secure Input / password fields: nothing is
  inserted, copied or saved, and the text waits as **Text ready**, without showing its words,
  until you copy or dismiss it. A locked screen or a switch to another user ends the recording
  and holds its text the same way. Native editors get an Accessibility `AXSelectedText` write, or a
  `AXValue` range replacement when the selection is not settable, both verified
  against the field's resulting value. Apps built on Electron, CEF, Chromium or
  Gecko, Chrome and Safari web apps, Spotlight, and native fields without AX text
  writes get a synthesized `⌘V` paste instead; multiline transcripts take the same
  path as single lines (one paste, no Return or Tab keystrokes). Before pasting,
  Rasc waits up to about 1 s for held modifier keys to be released and checks that
  the target app is still frontmost. Unless the transcript should stay on the
  clipboard, Rasc snapshots every clipboard item, stages the transcript marked as
  transient (`org.nspasteboard.TransientType` / `AutoGeneratedType`), pastes, and
  restores the snapshot once an app has read the transcript (at least 300 ms later) if nothing
  else wrote to the clipboard in between. If nothing reads it within 3 s, the paste is not
  reported as inserted and the transcript stays on the clipboard, or waits behind **Copy** if
  you copied something else. If insertion is unavailable or a write cannot
  be verified, Dictate copies the transcript to the clipboard with a brief
  non-activating HUD feedback capsule (`.copiedFallback` auto-dismisses after 4
  seconds, or stays visible until `Esc`, dismissal, or **Allow…** when
  Accessibility permission is missing). If you copied something else while
  recording, Rasc leaves your clipboard alone and the HUD offers **Copy** instead; with no
  local copy saved, only **Copy** or dismiss closes that capsule, so the next shortcut or
  `Esc` cannot lose the text. Errors with nothing to retry leave after about 4 seconds,
  and other settled states give `Esc` back to other apps after the same time. Without the
  speech model the capsule says so (with download progress, or **Set up**) instead of
  opening Settings. With **Save a copy** on, the menu bar offers **Copy Last Dictation**,
  and Quick Search copies the selected result with `⌘↩`. A single-key Voice shortcut
  without Accessibility adds **Allow Accessibility to use …** to the menu; the first
  Allow shows the macOS prompt and a second one opens System Settings.
  Defaults keep a copy on the clipboard and save a copy in
  **Dictation History** (`origin = .dictation`). Home separates these automatic copies into
  **Dictation History** while keeping written notes, Voice to Scratchpad, and
  any Kept dictation in **Thoughts**. See [VOICE-CAPTURE.md](VOICE-CAPTURE.md).
- **Microphone:** if it changes while you speak, the recording goes on with the new one and Rasc
  says so. One that sends only digital silence is named after 2 s, and one that stops responding
  cannot block Rasc. Quitting with text still waiting asks first.
- **Speech model download:** shows progress and time left in Settings and the menu bar, continues
  by itself after a dropped connection while Rasc is open, and ends with one capsule that never
  takes focus. It needs about 0.9 GB free, or 1.6 GB on a disk without APFS cloning.
- **Transcript cleanup (both modes):** standalone hesitation fillers such as "um",
  "uh", "hmm", "éé", "hã", "euh" or "ähm" are removed with the commas the recognizer
  put around them, without a setting; words such as
  "like", "tipo", "maybe" or "talvez" stay. A phrase of up to four words begun twice in a row
  ("did you did you feed") keeps one copy; deliberate repeats and numbers stay. A dictated
  address is joined when it can be nothing else: "ana.silva arroba empresa.com" becomes
  ana.silva@empresa.com and "fieldbook.app slash new" becomes fieldbook.app/new, while "look at
  github.com" stays. A pause written as "..." or "…" then goes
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
  "bar", "not when"). Known names and places stay too ("Tailândia" is not Tailwind), unless they
  sound the same as your word or are almost the same and the model was unsure. Where the model
  was unsure of an unknown word, a looser match is enough. A dictionary word that already has the term's letters keeps the
  case that was spoken ("Merge" stays Merge). With an empty list this pass changes nothing.
  The list is stored in the local notes database and included in **Back Up Database…**.
  A paste separated by new lines or commas adds every entry; lines with a misspelling and its
  correction, as other apps export them, become "sounds like" and word. When a "sounds like" is
  an everyday word, Settings says that every use of it will change. Entries are listed newest
  first, edited in place, filtered once there are more than 12, and a removal can be
  undone. Symbols count, so C, C++ and C# are separate entries. Selecting a wrong word in
  Scratchpad and choosing **Add to Custom Words…** (context menu or Command Palette) asks
  how to spell it, saves the selection as how it sounds, and corrects it in the note
  (undoable). The Command Palette also opens **Custom Words** and **Dictation History**.
- **Developer vocabulary (both modes):** A built-in list of 114 programming terms (PR,
  pull request, merge, branch, commit, deploy, rebase, Git, API, PostgreSQL, and the rest)
  goes through that same on-device pass, with stricter
  matching. Ordinary English words were removed. It is not stored, not shown in Settings, and has no guessed
  "sounds like" spellings. A term saved in Custom Words keeps that spelling when it is the
  same word.

## Meetings

A meeting is a transcript of a call, not a
note. When a call app or browser uses the microphone, Rasc asks whether to transcribe it, asks
whether to stop when the call ends, and whether to start a new transcript when another call follows.
It listens from the start, also while the speech model loads. A small capsule shows that it is running and opens the live
transcript, with **You** and **Others** apart. It can be paused, a margin holds your own notes, each with the time
it was written, and a click on a name says who it was. After the call, **Moments** shows each of
those notes with the exact words said around it; the full transcript is one step away, and a click on
a time leads there. Saved transcripts are in Home → **Meetings**, on the day
they were held, where they can be named, copied, exported and searched. Search finds a meeting when each
word stands somewhere in it: its name, your notes, any line or a speaker's name. A word can be corrected everywhere in a saved transcript and a
line can be removed, both with Undo; the transcript is otherwise not editable. There is no summary, and Rasc does not recognize people by
their voice. On speakers, Rasc takes the others' echo out of
your side itself and leaves the microphone as the call hears it. Everything runs on this Mac, audio is never saved
or sent, and Refine does not touch a meeting. If much speech is still waiting to be read, Rasc asks you to
keep it open until it has caught up, and it says so when some audio could not be kept. After Stop the
capsule shows **Saving…**, with no Stop. See [Meetings](meetings/MEETING.md).

### Transcribing a file

**Transcribe File…** in the Command Palette and in Home → **Meetings**, or a file dropped on Home,
turns an audio or video file (m4a, mp3, wav, aiff, caf, flac, ogg, opus, mp4, mov, m4v) into a transcript
in the same place and window as meetings. It is named after the file, dated when it was transcribed,
and its times are times in the file. It has one voice, shown with no name until you give one. Progress
is shown and can be cancelled. Quitting meanwhile asks first. A transcript that could not be saved stays
in the window with **Try Again** and **Discard…**: another file and an update wait for it, and Quit asks. See [Transcribing a file](meetings/MEETING.md#transcribing-a-file).

## Clipboard History

Off by default; while off there is no timer and no file. Turned on in **Settings → General →
Clipboard History**, which also sets a global shortcut (empty by default), how long to keep items
(1, 7, 30 or 90 days; 30 by default), ignored apps and **Clear…**. Turning it off asks whether to
delete what is saved; a file you kept can still be removed with **Clear…** while it is off. If the
file cannot be written or deleted, the panel or Settings says so. It opens in its own panel, which does not bring Rasc forward, from the
shortcut, the Command Palette (which opens Settings while it is off) and, only while on, the menu
bar. It never appears in Home or Quick Search.

The panel lists pinned items, then the rest newest first, with a preview, the app each came from
and when, and searches as you type. `↑↓` move, `↩` pastes into the app that was in front, `⇧↩`
pastes plain text, `⌘↩` only copies, `⌘.` pins, `⌃X` deletes, `⌘S` saves text as a thought,
`⌘1`–`⌘9` paste that row and `Esc` closes. The pasted item stays on the clipboard. Password
fields are refused. When Rasc cannot paste for you (no Accessibility permission, or a Rasc window
with no text field), the item is copied, the panel lets go of the keyboard so your `⌘V` reaches
where you were, and it closes by itself.

It keeps text (with its rich form), links, colors, file references (not the files) and images up
to 10 MB, 500 MB in all, dropping the oldest unpinned first. A repeat moves to the top. See
[Data and privacy](DATA-AND-PRIVACY.md#clipboard-history) for what is never kept.

## Interface language

The interface is in English, Brazilian Portuguese and Spanish ([Translations](LOCALIZATION.md)). It follows the language of the Mac; macOS can also set one for Rasc alone in System Settings → General → Language & Region → Applications. There is no language setting in Rasc. The interface language never changes what is recognized, how text is cleaned up, Custom Words or Refine, which answers in the language of the note. The headings and speaker labels of copied and exported transcripts follow it. The Command Palette finds a command by its translated or English name.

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
Export…, Discard (asking confirmation above 10 items, which Return does not accept), and Clear. With the list focused, `⌘C`
copies and `⌘⌫` discards the selected thought, Keep keeps it, and the next thought is selected after a
discard. The same actions are in the Edit menu, gray when nothing can act, and in VoiceOver's actions. Home Search
scopes to the active view (**Thoughts** or **Dictation History**). Both retrieval
surfaces use local FTS5 (not AI), prioritizing Kept notes (`-0.15` on BM25) and
scratch thoughts (`-0.05` on BM25). A single letter lists matches newest first. Quick Search (`⌘P`) shows recent **Thoughts**
when the query is empty and searches globally across **Thoughts** and **Dictation
History** once you type, showing a dictated marker on dictation results.
Snippets prefer context around an actual query term. Quick Search shows up to 12 results
with a truncation hint; Home Search shows up to 500 with a hint to narrow the query. The
visible action is Search Thoughts (`⌘P`); the Command Palette also matches
hidden everyday words in English and Portuguese, title matches first and Discard last. With no match
it offers **Search Thoughts for “…”** and **New Scratch with “…”**; Quick Search offers the second.

## Presentation

Graphite Paper is the default, with warm paper, neutral graphite, and copper for Keep and Kept. Settings → Appearance offers Graphite Paper, Slate, Porcelain, and Custom in System, Light, or Dark mode. Custom has independent Background and Note Text colors for Light and Dark, a live preview, and a palette reset. Apply saves the chosen colors after the palette passes contrast checks. Restore Default Theme switches to System and Graphite Paper and retains the saved Custom palette.

Note Text Size offers Small, Default, and Large for Scratchpad, Refine comparisons, and Home and Search note content and search fields. The default Scratchpad body is 16 pt. See the [design system](DESIGN-SYSTEM.md) and [brand](BRAND.md).

## Known limitations and scope boundaries

- **Direct distribution & signing:** Published builds target Apple silicon (`arm64`), run without App Sandbox (with `VoiceModelDownloader.xpc` sandboxed), and are Developer ID signed and Apple-notarized with Hardened Runtime (since `0.2.5`; the latest release is `0.4.3`, build 49). Sparkle checks `https://rasc.app/appcast.xml` passively in the background and installs only after explicit confirmation. A new version puts a dot on the menu bar icon, **Update Rasc to …** first in its menu, and a button in Home and Settings; `Check for Updates…` is there otherwise.
- **Dictate & Voice Capture:** Requires macOS 15+ on Apple silicon and the opt-in `622.09 MiB` (`~650 MB`) offline speech model. Recordings have a `1,800 s` (30-minute) cap. Dictate delivers to the field focused when the transcript is ready, which may differ from the one focused when recording began. A paste counts as inserted once something reads it from the clipboard, which is not proof that the target put it in the field.
- **Refine:** Requires macOS 26+ on a compatible Mac with Apple Intelligence enabled; may still alter a detail or decline an edit, which is why acceptance is always explicit.
- **No added product scope:** No backend, account, sync, cloud AI fallback, telemetry, folders, tags, or automatic deletion/retention policies for thoughts (Clipboard History items expire). Custom Words correct only the final transcript text; there is no acoustic vocabulary boosting or pronunciation training.
- **iPhone:** The RascMobile target in this repository is in development and is not released. It is not part of the Mac download, and there is no App Store, TestFlight, or downloadable iPhone build. The source currently implements a local capture loop: a blank scratch, autosave, Keep, Discard with Undo, Thoughts, search, and Markdown export of one thought, in a SQLite file on the phone. Sync and voice are not implemented yet.

## Validation boundaries

Automated domain tests cannot validate VoiceOver, Full Keyboard Access, active-window
focus or Spaces (`1,293` domain tests + `AppReliabilityScaleTests`, and `1,287` tests in `101`
suites in the full `xcodebuild test` run in CI, pass for 0.4.3; synthetic
Light/Dark UI captures in [docs/evidence/screenshots/](evidence/screenshots/manifest.json)
are historical layout evidence from `30c5c14`). Physical desktop interaction items
remain tracked in the [manual checklist](NATIVE-UI-VALIDATION.md).

No notes, clipboard contents or credentials belong in diagnostics. Streaming `16 kHz`
audio resampling (`VoiceAudio.mono16k()` in `VoiceMicrophone.swift`), fail-closed SQLite
WAL + `v16_meeting_from_file`, and Developer ID + notarized Sparkle distribution
(`Scripts/release/build-signed-release.sh`) are current on
`main` (earlier `0.1.16` build 22/31 records remain historical provenance in
[RELEASE.md](RELEASE.md)).
