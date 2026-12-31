# Data, privacy and manual backup

Rasc works without an account or backend. Capture, autosave, Keep, Home and FTS
Search use a local SQLite database through GRDB. Refine uses the default on-device
Apple Foundation Models provider on eligible macOS 26+ systems. Each request uses a
new model session; there is no cloud fallback, analytics or Rasc network client.
Direct-distribution builds run without App Sandbox (Hardened Runtime, Developer ID
signed and notarized). Local processing and the absence of telemetry or remote
inference depend on the app's auditable implementation, not on sandbox network
restrictions. Only two components use the network: Sparkle update checks
(`https://rasc.app/appcast.xml`) and the opt-in speech model downloads, which run in
the separate sandboxed `VoiceModelDownloader.xpc` helper.

## Storage and retention

- Direct Release: `~/Library/Application Support/Rasc/Direct/Rasc.sqlite`.
- Debug: `~/Library/Application Support/Rasc/Development/Rasc.sqlite`.
- These stores are separate. Existing sandbox and older development stores are
  left untouched and are not imported automatically.
- Notes contain a UUID, text, creation and update dates, optional discard and
  Kept dates, a note `origin` (`scratch`, `dictation` or `meeting`), and an image indicator.
  Ordered GRDB migrations preserve earlier schemas. SQLite opens in
  WAL mode (`synchronous = NORMAL`, 5 s busy timeout), verifies `PRAGMA quick_check(1)`
  over every page, table and index before anything is written,
  refuses to open unknown newer schema versions without deleting user data (offering
  Retry / Reveal Data Folder / Quit Rasc), and runs `PRAGMA wal_checkpoint(TRUNCATE)` on
  app termination. Mixed thoughts store ordered text and original image bytes, with a
  separate text projection for search.
- FTS5 indexes note content with prefix matching and diacritic normalization.
  Discarded notes are filtered out of retrieval immediately; on app launch, soft-deleted
  notes older than 7 days and their `refinement_revisions` are permanently purged.
  Search reads through a second, read-only connection. After launch, each FTS5 index is
  checked (SQLite 3.44 or later) and, if damaged, built again from the notes, which are
  only read.
- Accepted refinements store both before and after text in `refinement_revisions`
  in the same transaction as the note update. There is no revision-browser UI.
- Discard is a soft deletion. In-session Undo is capped at the 50 most recent discards;
  recovery across restart and secure erasure are not product features.
- Rasc does not encrypt the database. FileVault, account security and system
  backups are managed by macOS/the user. No app-level encrypted vault is promised.
- UserDefaults stores preferences, window geometry, onboarding progress and the
  active note UUID, not note content. Runtime diagnostics contain timing/state
  labels rather than text. Historical eval tools can write synthetic input/output
  locally; they are DEBUG-only and excluded from the Release entry points.

## Clipboard History

Off by default. While off, Rasc runs no timer and creates no file. While on, it looks at the
clipboard's change count twice a second (not while the Mac sleeps, is locked or belongs to another
user) and saves what was copied in `clipboard.sqlite`, beside the notes database: owner-only
permissions, excluded from Time Machine, never part of **Back Up Database…**, deleted rows and
search terms overwritten. It is **not encrypted**. Nothing is sent anywhere or logged. Copying the
whole `Rasc` folder by hand copies this file too.

Skipped from the declared types, before any data is read: items marked concealed, transient or
auto-generated (nspasteboard.org and the older password-manager types), what Rasc writes while
pasting and restoring the clipboard, items from other devices, and copies made while a password
manager, Keychain Access, Passwords or an ignored app was in front. After reading, text that is
clearly a private key, a well-known API token or a card number is dropped. These rules cannot
recognise every secret. If macOS does not let Rasc read the clipboard, or would ask each time,
the history pauses and says so.

## Voice Capture and Dictate

Voice Capture is off by default. Rasc requests microphone permission when you
explicitly start a recording, or when you press the permission button in the
Welcome Guide. It activates the microphone only for a recording, including up to
a second after Stop so that the last word is heard, and then releases the tap and
engine. Speech is recognized on this Mac while you record and right after. Rasc caps a recording at **30 minutes** and
records microphone input only. The audio is held in memory only; a recording that could not be read
stays there until you retry, discard it or quit.

The accurate model, Fluid Speech Pro, transcribes on this Mac using Core ML. The main app has no
network client for Voice Capture, no remote fallback and no speech or audio
telemetry. When you opt in with **Start with Voice** in the Welcome Guide or
**Download** in Settings, an embedded
sandboxed XPC helper (`com.rafaeltorres.rasc.VoiceModelDownloader.xpc`, holding
only `app-sandbox` and `network.client` entitlements) fetches only the pinned
model files into its own cache and passes read-only file handles back to Rasc.
If the connection drops, Rasc watches for it to return, on this Mac only, and
continues that same download.
Rasc verifies every file against the built-in byte size and SHA-256 manifest
before moving the pack into `~/Library/Application Support/Rasc/Direct/VoiceModels/<revision>/`
(Release) or `~/Library/Application Support/Rasc/Development/VoiceModels/<revision>/` (Debug). After installation,
transcription runs completely offline, and you can remove the installed model
from Settings to reclaim storage. A manual **Choose Model Folder…** import path
also remains available. Model preparation can occur without microphone access.

The light model and the languages you add use TinyASR, and are downloaded only when you ask for
them, by the same helper and with the same checks, into `VoiceLanguages/` next to `VoiceModels/`.
A second sandboxed helper (`com.rafaeltorres.rasc.VoiceLanguageReader.xpc`, holding only
`app-sandbox`, with no network and no access to your files) receives the audio from Rasc in memory,
returns the text and keeps nothing.

Audio stays in memory. After a recognition failure it waits until you retry or discard it, however long
that takes. Audio recovery ends when Rasc quits or crashes. For **Voice Capture**, Rasc saves the text as a regular unfinished thought
(`origin = .scratch`) in SQLite and opens it in Scratchpad. For **Dictate**, Rasc
requests Accessibility permission only when explicitly needed, writes to the focused
field via a verified `AXSelectedText` replacement (falling back to a verified
`AXValue` range replacement), or pastes with a synthesized `⌘V` in Electron,
Chromium and Gecko editors, web apps, and fields without AX text writes. For a
paste, the transcript is staged on the clipboard as a transient item and the
previous clipboard contents are restored once the app has read it, at least 300 ms later,
unless something else was copied in between (or you chose to keep a copy on the clipboard).
If macOS does not let Rasc read those contents, it cannot restore them: the transcript stays
there instead, on this Mac only, and Rasc says it was copied.
If no app reads it within 3 s, the transcript stays on the clipboard as an ordinary copy,
or waits behind **Copy** when something else was copied during the recording. Return and
Tab are never synthesized. Secure Input and `AXSecureTextField` targets are
refused, and unverified delivery copies to the clipboard. When Secure Input is active as
the text gets ready, or the screen locks or another user takes over during a dictation,
Rasc inserts, copies and saves nothing by itself: the text waits in memory behind
**Copy**, without its words being shown, until you copy or dismiss it. If optional
local history saving is enabled, Dictate persists the note with `origin = .dictation`,
shown in Home's **Dictation History** view unless intentionally Kept (which preserves
`origin = .dictation` and moves it to **Thoughts**).

**Custom Words** (Settings → Voice) are stored only in the same local SQLite database
(`voice_custom_words`: term, optional "sounds like" spelling, creation date), never in
preferences, logs or diagnostics, and are included in **Back Up Database…**. They are
applied on-device to the final transcript text; nothing about them leaves the Mac.

## Meetings

While a meeting is being transcribed, Rasc uses the microphone and this Mac's audio. Audio stays in memory and is never saved or sent; the transcript, your own notes beside it and when each line of them was written, the names you give and the name of the call app are stored in the local database, unencrypted like your thoughts, and are part of its backups. Pausing closes both sources. No bot joins the call, so telling the others is up to you. To offer a transcript when a call starts, Rasc reads which call apps are using the microphone. That gives it no audio, no window titles and no addresses, and nothing about it is stored or logged.

A transcribed audio or video file is stored the same way: its words, its name, its length and when it was transcribed. The file is only read, in pieces held in memory; its audio is never copied, saved or sent, and its location is not stored.

## Inbound integrations

Shortcuts/Spotlight actions (App Intents), `rasc://` links and the **New Rasc Thought from
Selection** Services item are inbound, local entry points. They run in the Rasc process and
save text only through the same repository insert as Voice to Scratchpad, as an unfinished
thought in the local SQLite database. They add no network access, never log or persist the
incoming text anywhere else (no UserDefaults, diagnostics or clipboard), and cannot Keep,
Discard, export, or read thoughts back out. Links accept only `new`, `open` and `search`;
anything else is ignored. Start Voice to Scratchpad uses the normal explicit-start path, so
microphone authorization is re-checked and the microphone opens only for that recording.

## Manual backup

1. Use **Settings → General → Back Up Database…** to write a consistent SQLite
   snapshot (`DatabaseQueue.backup(to:)`) to a user-selected location without quitting
   Rasc.
2. Or quit Rasc normally (if it reports a failed save, keep it open and retry or copy
   the unsaved text before proceeding) and copy the entire `Rasc` Application Support
   folder (`Rasc.sqlite`, `Rasc.sqlite-wal`, `Rasc.sqlite-shm`). Do not copy raw
   database files manually while the app is running.
3. Keep backups private; they include any not-yet-purged discarded thoughts, refinement originals and your Voice Custom Words.
4. Before restoring, quit Rasc and retain a copy of the current folder as well.
   Restore a compatible backup to the same store. Never reset/delete a database
   as an error-recovery step. Opening a newer schema with an older binary is not
   guaranteed to work; keep the matching release artifact with the backup.

## Export and handoff

- Use **Export Thought…** in the Scratchpad command palette or a Home thought’s
  context menu. Text-only thoughts save as a Markdown text file. Thoughts with
  images save as a folder with the text file and its images.
- Use **Export Thoughts…** in the Rasc menu bar or command palette for Kept,
  All, or Selected thoughts. All includes unfinished thoughts. In Selected,
  search and check the thoughts you want. Your checks stay selected as you search.
- Collection folders contain one Markdown file per thought, any images in
  `assets`, and a `manifest.json` with IDs and dates. Mixed-note entries also
  record the order and UTF-8 byte ranges of original text parts. Keep the folder
  together so relative image links continue to work. If a destination only accepts
  individual files, attach the Markdown and images separately.
- Exports include current saved content and exclude discarded thoughts and
  refinement history. The app receives write access to the location you choose
  in the macOS panel. Export leaves the thoughts in Rasc and produces files you
  can open and move independently. Use the manual backup steps for recovery.

Copy and Share remain available for quick handoff to compatible applications.
Feedback opens an email draft with version information and never attaches notes.

Refine proposals may still change meaning or uncertainty. Review Suggested, or the
word-level Changes diff, against Original before accepting. Automated language/literal
checks have limited semantic coverage. The reliability candidate also checks
that common questions and drafting instructions preserve their form. Cancellation,
guard rejection and failed acceptance keep the original intact.
[Intent and frozen-corpus results](evidence/refine-web-data.json)

Isolated container upgrade (`0.1.15` → `0.1.16-final-rc` under `com.rafaeltorres.rasc.rcverify`)
and backup/restore round-trip tests verify `v10 → v11_scale_indexes_and_origin` schema integrity,
`notes` (`origin`), `refinement_revisions`, and `FTS5` search preservation with personal databases
byte-identical (`shasum -a 256` verified before and after).
