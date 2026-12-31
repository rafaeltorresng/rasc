# Changelog

All notable releases of Rasc are documented here and in [docs/releases](docs/releases/).

## [Unreleased]

- **A light speech model, for when 652 MB is too much.** It starts at about 38 MB and is ready in seconds, but makes about twice as many mistakes, so the accurate one is still recommended. Choose it on the first screen, before anything is downloaded, or in Settings, under Voice. Meetings and files need the accurate one.
- **Speak while the first download runs.** If the light model understands your language, use it until the accurate one arrives: Rasc changes by itself.
- **Speak in eleven more languages.** Add Arabic, Bengali, Chinese, Hindi, Indonesian, Japanese, Korean, Persian, Thai, Turkish or Vietnamese in Settings, under Voice. Rasc notices the language by itself, and reads it on this Mac.

## [0.4.5] (build 51) — 2026-12-30

- Developer ID signed and Apple-notarized (`Rasc-0.4.5.dmg`, `6.08 MiB`, `16.98 MiB` app bundle), with Sparkle deltas and `sparkle:minimumSystemVersion` `15.0`.
- Release notes: [v0.4.5](docs/releases/v0.4.5.md)

- **A meeting never gets stuck.** If macOS or the speech model stopped answering, the capsule could stay at the top of the screen for good, and Rasc would not quit. Stop now works at once while a meeting is starting, and one that cannot be finished ends with the words it has and says that some speech was not read. A slow Mac still gets the time it needs.
- **A meeting starts with your voice** even while macOS is still asking about this Mac's audio.
- **A Mac short of memory no longer loses a sentence** of a meeting, or a file's transcript, because the speech model was being loaded at that moment.
- **Words typed right as you Keep or Discard a thought** stay with it, instead of vanishing or coming back as another thought.
- **Quit is no longer refused** over the name of a transcript that was already discarded.
- **Update Rasc offers the newest version.** With Rasc open for days, the menu could offer an update found earlier after a newer one was out, so it took two updates to catch up.
- **The Dictate capsule leaves after it fades.** Sometimes it finished fading and stayed invisible on screen, so the next dictation could start under a leftover window.

## [0.4.4] (build 50) — 2026-12-28

- Developer ID signed and Apple-notarized (`Rasc-0.4.4.dmg`, `6.07 MiB`, `16.95 MiB` app bundle), with Sparkle deltas and `sparkle:minimumSystemVersion` `15.0`.
- Release notes: [v0.4.4](docs/releases/v0.4.4.md)

- **Dictate says when a copy stayed on the clipboard.** If macOS does not let Rasc read the clipboard, the dictated text stays there after it is inserted. Rasc now says so, and that copy stays on this Mac instead of reaching your other devices.

## [0.4.3] (build 49) — 2026-12-27

- Developer ID signed and Apple-notarized (`Rasc-0.4.3.dmg`, `6.07 MiB`, `16.95 MiB` app bundle), with Sparkle deltas and `sparkle:minimumSystemVersion` `15.0`.
- Release notes: [v0.4.3](docs/releases/v0.4.3.md)

- **Rasc in Portuguese and Spanish.** The whole app follows your Mac's language, with dates, numbers and lists written your way. To use another language only in Rasc, choose it in System Settings → General → Language & Region → Applications.
- **Clipboard History.** Turn it on in Settings to find what you copied, search it, pin it and paste it back. It is off until you do, stays on this Mac, skips what password managers mark as private, and is kept apart from your thoughts.
- **Copied and exported transcripts** say You, Others and their headings in the app's language.
- **Dictate no longer empties a clipboard it may not read.** When macOS withholds the clipboard's contents, the dictated text stays there instead.
- **A meeting no longer crashes on a long sentence without a pause.** An utterance cut just past 15 seconds could quit Rasc.
- **Transcribe an audio or video file.** Choose it with **Transcribe File…** (Command Palette, or Home → Meetings) or drop it on Home. WhatsApp voice messages work too. It is read on this Mac and becomes a transcript beside your meetings, named after the file. The audio is never copied or sent.
- **Dictate and Voice to Scratchpad record up to 30 minutes** (it was 5). Recordings up to 5 minutes work as before. In a longer one, what you say is still read while you speak.
- **A softer second sentence is kept.** In a dictation of up to 15 seconds, a sentence said more quietly than the one before it could be left out. Rasc now notices the gap and reads it again.
- **A recording that could not be read is not lost.** It used to be dropped after two minutes. It now waits until you choose Retry or Discard.
- **Slow Macs get the time they need.** Rasc gives up only when the speech model stops making progress, not after a fixed time.
- **Rasc says so** when the microphone stopped sending sound before you did, when nothing was heard in a longer hold, and when you press the shortcut while the last dictation is still being transcribed.
- **Scrolling or clicking while you hold the shortcut** no longer ends a dictation. A key still does.
- **Locking the Mac ends a dictation at once**, and Clipboard History stops looking, even when Rasc is in the background.
- **Meetings say when something is at risk:** when transcription has fallen far behind, and when some audio was lost. What you said just before Pause now appears right away, and after Stop the capsule shows Saving instead of looking live.
- **A file's transcript that could not be saved is kept** until you save or discard it, and quitting while a file is being transcribed asks first.
- **Discard is no longer the highlighted button** when Rasc asks about losing something.
- **A speech model download that stopped** offers Retry instead of the full download again.
- Meeting search results show times as the transcript does (0:34).
- **Text that could not be saved stays on screen** when the Scratchpad is reopened, and Rasc tries to save it again.
- **Clipboard History:** after "Press ⌘V to paste", ⌘V goes to your app at once. It says when its file can't be used or deleted, and can be cleared while it is off.
- **Return no longer discards** a large selection in Home.
- Fewer things on screen: the Scratchpad's search button and Home's search tip are gone. Search Thoughts stays on ⌘P, in the Command Palette and in the menu.

## [0.4.2] (build 48) — 2026-12-25

- Developer ID signed and Apple-notarized (`Rasc-0.4.2.dmg`, `5.91 MiB`, `15.97 MiB` app bundle), with Sparkle deltas and `sparkle:minimumSystemVersion` `15.0`.
- Release notes: [v0.4.2](docs/releases/v0.4.2.md)

- **Fast speech keeps its last words.** In 15 seconds of very fast speech, the end of the stretch could be dropped without a word. It is now written in full, in Dictate, Voice to Scratchpad and Meetings.
- **Typing without a pause is saved.** Rasc used to wait for a short pause before saving; it now also saves every two seconds while you keep typing.
- **Refine leaves more numbers alone.** A suggestion that changes a date such as 12/03, a decimal, a version such as v0.4.1 or a number at the end of a sentence is turned down, and so is one that turns "may" into a certainty.
- **Discarding a long recording** asks for Escape again. It used to offer Return too, which went to the app in front instead.
- **An error that offers Retry** leaves once its recording is no longer kept.
- The notices credit Moondream's Parakeet Ultra, which the speech model is also built on.

## [0.4.1] (build 47) — 2026-12-25

- Developer ID signed and Apple-notarized (`Rasc-0.4.1.dmg`, `5.90 MiB`, `15.97 MiB` app bundle), with Sparkle deltas and `sparkle:minimumSystemVersion` `15.0`.
- Release notes: [v0.4.1](docs/releases/v0.4.1.md)

- The welcome screen opens with Rasc's new line, "Put it into words."
- **Meetings are saved from the first second.** The meeting and your notes are on disk before the speech model has loaded, and a problem saving them is tried again while Rasc keeps listening.
- **The people in your call hear you at full volume.** With the sound on speakers, Rasc used to turn on macOS's echo cancellation, which made the built-in microphone much softer for the call itself, for example Google Meet in Chrome. Rasc now removes the echo on its own, after the fact, and leaves the microphone alone.
- **Talking over the others on speakers** keeps more of your words and fewer of theirs under You.
- **No more gaps in your side.** With headphones, the microphone could reopen every two seconds and lose half a second of speech each time.
- **"Bom dia" after "Bom dia" stays.** A short answer that repeats the others' words is no longer taken for an echo when nobody else is talking, or with headphones.
- **One side missing no longer costs the other.** If this Mac's audio can't be opened, Rasc says so, keeps writing your side and tries again. When it could not hear one side at all, it no longer says that nothing was said.
- **The call question comes back once** if nobody answered it, and after the Mac slept during a call. Music after hanging up no longer keeps a meeting open, and a call that starts right after another is noticed sooner. Firefox Developer Edition and Nightly, Opera GX and Opera Air count too.
- **Custom Words added during a call** count from the next line, and the capsule shows the names you gave.
- **Search finds more meetings.** Your words can be in different places: the name, your notes, different lines, or the name you gave a speaker. Quick Search shows meetings by name, or by app and time.
- **Meetings stay on the day they were held** in Home and Quick Search, also after you rename or keep them.
- **Copies and exports of a meeting** start with its name and date, and files are named after both. You can export a meeting while it is still being transcribed.
- **Discarding from Home a meeting that is still running** finishes writing it first, so Undo brings back everything that was said.
- **Smaller meeting fixes.** Correcting a word keeps the capitals you type, such as "iPhone". A meeting with only your notes can be kept, and Rasc says so when keeping or renaming didn't work.

## [0.4.0] (build 46) — 2026-12-24

- Developer ID signed and Apple-notarized (`Rasc-0.4.0.dmg`, `5.84 MiB`, `15.86 MiB` app bundle), with Sparkle deltas and `sparkle:minimumSystemVersion` `15.0`.
- Release notes: [v0.4.0](docs/releases/v0.4.0.md)

- **Moments: your notes, with what was being said.** Each note you write during a call remembers when you wrote it. Afterwards, Moments shows your notes with the exact words said around each one, who said them and when. It is made only of your notes and the transcript: no summary, nothing nobody said. The full transcript is one click away, and Copy and Export include it. Meetings from earlier versions open as before.
- **Find your way in a transcript, and fix it.** Click the time beside a note or a match in Find to see it in the transcript. Select a word in a saved meeting to spell it right everywhere in it, or remove a line. Both can be undone.
- **Meetings notice more calls.** Current versions of Zoom, Phone, Telegram, Signal, Discord PTB and Canary, Chromium, Atlas and Orion. When a call starts right after another, Rasc asks whether to start a new transcript.
- **Your side of a meeting is heard better.** It listens from the moment you start, also while the speech model is loading. With headphones, a quiet voice is written down. On speakers, a short interruption is kept far more often.
- **Stop keeps the end of your sentence.** Rasc used to close the microphone a moment after Stop, sometimes before the last word had arrived from it, most often with a Bluetooth headset or on a busy Mac. It now waits for everything you said before Stop and lets a word you are still saying finish.
- **Longer dictations keep their last word.** Just past 15 seconds, a word said after a pause could be misheard or dropped.
- **Dictate holds up on a slower Mac.** A headset that falls silent for a moment no longer ends the recording, and a shortcut tap counts even if the Mac was busy. A speech model that is slow to load gets more time, and your recording waits longer for Retry.
- **Dictate loses fewer words.** Quiet speech is transcribed instead of being turned away as silence. If the microphone changes while you speak, the recording goes on with the new one, and Rasc says so. A microphone that sends no sound is named after two seconds, and one that stops responding no longer blocks Rasc.
- **"Inserted" means the app took the text.** Your previous clipboard comes back only after the app has read the dictation, so a slow app no longer pastes the old contents. If nothing reads it, the text stays on the clipboard, or waits behind Copy.
- **Password prompts and locked screens.** A dictation that ends there waits as "Text ready", unsaved and with its words hidden, until you copy or dismiss it. Quit asks before dropping it.
- **Dictation drops a false start.** "Did you did you feed the dog" keeps one "did you", in English, Portuguese and Spanish. Repeats you mean, and numbers, stay.
- **Dictated emails and web addresses are written as addresses.** "ana ponto silva arroba empresa ponto com" becomes ana.silva@empresa.com, and "fieldbook.app slash new" becomes fieldbook.app/new. "Look at github.com" stays a sentence.
- **Custom Words leave real names alone.** Tailândia no longer becomes Tailwind, nor Justin Austin. Where Rasc was unsure of a word, your list now helps more. Paste a list from another app, with a misspelling and its correction on each line, and it is understood.
- **Voice starts at the first yes.** Welcome asks whether to start with Voice (one 652 MB download) or just notes. The download shows the time left, continues by itself after a dropped connection, needs about 0.9 GB free instead of 1.5 GB on most Macs, and one capsule tells you when Dictate is ready. When something goes wrong, Rasc says what, with Retry.
- **The Command Palette understands everyday words**, in English and Portuguese: "delete", "backup", "dark mode", "excluir". When nothing matches, it offers to search or to start a scratch with what you typed.
- **Home from the keyboard.** ⌘C copies the selected thought, ⌘⌫ discards it with Undo, and Keep works there too.
- **Hold-to-talk starts sooner.** Holding a single-key Voice shortcut begins recording after a quarter of a second when you are not typing. While you type, Option still waits longer, so accents do not start a recording in the middle of a sentence.
- **Faster everywhere.** Scratchpad and Home open as you press the shortcut, not when you let go. Search answers from the first key and never holds up saving; a single letter lists the newest matches first. Rasc opens faster with many notes, which are still checked before anything is written.
- **No long wait after a macOS update.** The first dictation used to wait while macOS prepared the speech model again. Rasc now does it once in the background, with the Mac idle and on power.
- **Update from the menu bar.** When a new version is ready, the menu under the dotted icon offers it first.
- **Smaller fixes.** Pasting works on Dvorak and other keyboard layouts, Esc goes back to your app as soon as the text is in, short entries in one-line fields have no closing period, and live words use less energy when they are hidden, in Low Power Mode, or while you are not speaking. The app itself is about 4 MB smaller.
- **Your thoughts are safer.** Undo right after a discard brings everything back, however many there were, Retry never replaces text that could not be saved, and the thought you were writing is still in the Scratchpad after a restart, even if you had not opened it.
- **Sturdier meetings.** Notes typed while the speech model loads survive a shutdown, a quiet reply over headphones just before Stop is written down, a discarded call no longer ends a later meeting, and times stay right after a microphone was away for more than ten minutes.
- **Questions no longer hide behind the Scratchpad.** Rasc's own alerts, the Welcome Guide and the update window open in front of it, and **Quit Rasc** works when your notes could not be opened.
- **Home no longer quits when you switch tabs.** Moving between Thoughts, Dictation History and Meetings could close Rasc if one list had fewer sections than the other. No notes were affected.

## [0.3.2] (build 45) — 2026-12-23

- Developer ID signed and Apple-notarized (`Rasc-0.3.2.dmg`, `7.20 MiB`, `19.83 MiB` app bundle), with Sparkle deltas and `sparkle:minimumSystemVersion` `15.0`.
- Release notes: [v0.3.2](docs/releases/v0.3.2.md)

- **A proper install window.** Opening the DMG shows where to drag Rasc: one line of ink, the one Rasc draws while you talk, from the app to Applications, over a painting by Sisley. The disk has Rasc's icon.

## [0.3.1] (build 44) — 2026-12-22

- Developer ID signed and Apple-notarized (`Rasc-0.3.1.dmg`, `6.59 MiB`, `19.83 MiB` app bundle), with Sparkle deltas and `sparkle:minimumSystemVersion` `15.0`.
- Release notes: [v0.3.1](docs/releases/v0.3.1.md)

- **Calmer capsules for Dictate, Voice to Scratchpad and Meeting.** They grow from their center instead of jumping to one side, one label leaves before the next arrives, and the words you are reading stay where they are when the pointer brings out the controls. Under the menu bar, Finish, Cancel and Open now join the same row. "Inserted" closes around its label, a paused meeting shows a pause mark and a still clock, every button answers the pointer, and Reduce Motion and Increase Contrast are followed in every state.

## [0.3.0] (build 43) — 2026-12-22

- Developer ID signed and Apple-notarized (`Rasc-0.3.0.dmg`, `6.58 MiB`, `19.81 MiB` app bundle), with Sparkle deltas and `sparkle:minimumSystemVersion` `15.0`.
- Release notes: [v0.3.0](docs/releases/v0.3.0.md)

- **Teach a word where you see the mistake.** Select it in Scratchpad and choose Add to Custom Words… (right-click or Command Palette), type the right spelling and press Return; the note is corrected, and Undo restores it. In Settings → Voice, Custom Words takes a pasted list, edits entries in place, filters long lists, undoes a removal, and keeps C, C++ and C# apart.
- **Voice gets out of the way and loses nothing.** Errors with nothing to retry leave by themselves and Esc goes back to other apps a few seconds after a capture settles. A transcript that only the capsule holds is no longer dropped by the next shortcut or Esc. A missing or downloading speech model is reported in the capsule instead of opening Settings, and Settings → Voice shows what is missing first. ⌘↩ in Quick Search copies the result; the menu bar has Copy Last Dictation and, when a single-key shortcut cannot work yet, Allow Accessibility. Allow Accessibility now shows only the macOS prompt; asking again opens System Settings.
- **Choose how the recorder looks.** Settings → Voice → Recorder has a live preview and three choices for Voice to Scratchpad and Dictate: Position (Bottom, as before, or Notch, where it grows out of the camera housing; Top on a Mac without one), Style (Full, or Minimal with only the ink line and the time until you point at it), and whether words appear as you speak. The recorder now draws your voice as an ink line, with drawn stop, cancel and check marks.
- **Meetings.** Rasc writes down both sides of a call while you are in it. No bot joins, audio is never saved or sent, and there is no summary: a meeting is a transcript with your own notes beside it.
  - **Starting.** When a call app or browser starts using the microphone, Rasc asks "Transcribe this call?" and hears nothing before you say yes. Home → Meetings, the menu bar and the Command Palette start one too. Settings → Voice → Meetings turns the question off.
  - **During.** What You and Others say appears as it is said, about 1.7 s after a sentence starts while the transcript is on screen. A small mark and an ink line sit beside the notch, or in a small capsule on other displays. Pause closes the microphone and this Mac's audio until you resume. Notes for yourself sit in the margin. Dictation is left out of the transcript.
  - **After.** Name the meeting, click a name to say who it was, then find, copy or export it as Markdown. Home has a Meetings tab, and search covers the words and your notes. Rasc does not recognize people by their voice.
  - **Nothing said is lost quietly.** Lines that cannot be saved stay on screen and are tried again. Rasc says so when a source is lost, when it cannot transcribe, and when the microphone sends no sound at the start. A crash keeps what was already saved. A forgotten meeting is saved after its call has let go of the microphone and ten minutes have passed in silence. A meeting lasts up to 4 hours.
  - **Accuracy.** Over sixteen simulated conversations of recorded speech, the word error is 6.6–6.7%, against 6.7% for Dictate. Real calls, with people talking at once, have not been measured.
- **Better punctuation in longer dictations.** Recordings over 15 s are read in windows, and a window could end with a period in the middle of a sentence. Those wrong periods fell from 33 to 3 over 56 joins of continuous speech, without losing a real sentence end.
- **Transcripts keep more of what you meant.** A "sounds like" that is an ordinary word now works ("cloud" → Claude), Custom Words keep possessives and plurals, "Rafaela" is no longer turned into "Rafael", more repeated words and hesitations are dropped while "uh uh" stays, English month and language names keep their capital in Dictate, and a search field gets no closing period.
- **Voice to Scratchpad and Dictate deliver text sooner after a pause.** About 450 ms into a pause, the recording is decoded with the same final path (retries included) in place of the next live preview. If nothing is said after it, Stop commits that text without the 120 ms end buffer and without decoding again. If speech resumed and paused again, the recording is decoded while the end buffer records. A detector that follows the noise floor while recording decides what a pause is, and errs towards speech. With a quiet voice, a noisy room, an interruption or the model not ready, Stop works as before. Nothing is inserted before Stop, so text never changes on screen. On the test corpus, accuracy matched the current path (WER 7.04% vs 7.06%) and, with a pause of half a second or more before Stop, text arrived in about 1–50 ms instead of about 200 ms.

- **Dictate keeps names capitalized on every Mac.** Lowering the first word mid-sentence relied on the macOS name tagger, whose models differ between Macs; where it missed "Maria" or "Paris", the name lost its capital. Closed-class words (que, eu, the, we, entonces…) are still lowered everywhere; any other word only where the tagger first proves it finds names.
- **Developer vocabulary leaves names and rare words alone.** A word of the macOS word list ("Jason", "Ural") is never replaced by a built-in term, and terms of three letters or fewer (Git, API, PR) only fix case and spacing ("jit" stays). Over all 235,976 entries of that list, the built-in terms now change none; recorded Portuguese speech keeps its 85% term recall, and the last synthetic false insertion is gone.
- Release pipeline: `build-signed-release.sh` checks the signing identity, notary profile, Sparkle key and Apple's services before building, retries network steps, resumes after a failure with `--resume`, rebuilds the update feed from the live appcast and published DMGs, refuses to change a published appcast item, and applies every delta to prove it rebuilds the new app byte-for-byte. `publish.sh` checks every public delta.
- **Voice to Scratchpad and Dictate no longer wait on a slow model reload.** After a minute unused, the speech model reloads while you speak; it now does so at the priority of work you are waiting on. On battery, a few reloads took 1.4–4 s and were still running at Stop, which delayed the text by up to 1.2 s; at the higher priority none of 124 reloads delayed Stop.
- CI: test waits poll with a 60-second ceiling instead of 1–10 seconds, and Swift packages resolve with retries.

- **Home can no longer be shrunk below its smallest usable size.**
- **The ink line costs far less.** The recorder, the notch and Meeting now draw it natively, only while there is a voice and it can be seen. An open meeting window went from 271 mW to 58 mW, live words included.

## [0.2.10] (build 42) — 2026-12-13

- Developer ID signed and Apple-notarized (`Rasc-0.2.10.dmg`, `5.93 MiB`, `17.83 MiB` app bundle), with Sparkle deltas from `0.2.5`–`0.2.9` and `sparkle:minimumSystemVersion` `15.0`.
- Release notes: [v0.2.10](docs/releases/v0.2.10.md)

- **Developer vocabulary** for Voice to Scratchpad and Dictate, on by default. A built-in list of 115 programming terms (PR, pull request, merge, branch, commit, deploy, rebase, Git, API, PostgreSQL, ESLint, Pydantic, and the rest) runs in the same on-device Custom Words pass, after filler removal. On recorded Portuguese speech, terms came out right 85% of the time instead of 64%, and ordinary sentences were not changed. Built-in terms need close spelling, so a sound-alike word stays, and Portuguese or Spanish verb forms ("deploya", "commitar") stay as spoken. Ordinary English words were removed. Nothing is sent off the Mac, and the list is not stored. A term you save yourself wins when it is the same word. A dictionary word that already spells a term keeps its spoken case ("Merge" stays Merge), including for Custom Words.
- **Dictate fits the text to the cursor.** In the middle of a sentence, the first word is no longer capitalized ("Eu acho que devemos ir"), unless it is a name, an acronym, "I", or a product. Inserted before more text, it drops the closing period and adds the missing space. Fields that do not expose their text are unchanged.
- Voice transcripts keep one copy of a stuttered function word ("o o problema" → "o problema", "the the bug" → "the bug") and drop the Portuguese hesitations "ã" and "ãh". Deliberate repeats such as "o que que é", "no no" and "that that" stay.
- Voice transcripts drop a pause written as "..." or "…". It becomes one space before a lowercase word, a capital, a name, an acronym, or "I", and at the start or end of a line it is removed. The recognizer already punctuates the end of a sentence, so a pause never becomes a period. A pause after a period, question mark, or exclamation mark stays a space and does not add another mark. Voice to Scratchpad, Dictate, and the live preview all use this pass, after filler removal. Ellipses in quotes, code, and paths stay.
- **iPhone (RascMobile), not in Mac releases.** The RascMobile target in the repository is in development and is not distributed for iOS. There is no App Store, TestFlight, or downloadable iPhone build. The source currently implements a local capture loop (blank scratch, autosave, Keep, Discard with Undo, Thoughts, search, and Markdown export of one thought) in a SQLite file on the phone. Sync and voice are not implemented yet.
- Home shows **Older than a week** for up to five Thoughts that were never Kept and are older than seven days, oldest first. Keep, Refine, and Discard use the existing Home actions: Refine opens the preview and leaves the note unchanged until it is accepted, and Discard registers the same Undo. Not now stores only that note's id, in dismissal order, and keeps at most 100, dropping the oldest when another is added. The next oldest fills the list. The row shows when the note was created. Hide on the section removes it, with no Settings row. While it is hidden, the Command Palette includes Show Older than a week, which clears the hide, opens Home, and lets the section appear again. Dictate copies stay in Dictation History and are not listed; the section is absent while searching and in Dictation History, its buttons are reachable by keyboard, and a failure loading it only omits the section.

## [0.2.9] (build 41) — 2026-12-10

- Developer ID signed and Apple-notarized (`Rasc-0.2.9.dmg`, `5.84 MiB`, `17.62 MiB` app bundle), with Sparkle deltas from `0.2.5`–`0.2.8` and `sparkle:minimumSystemVersion` `15.0`.
- **Requires macOS 15 or later** for the whole app, Voice and Dictate included (Refine still needs macOS 26 with Apple Intelligence). The deployment target is now macOS 15.0; Macs on macOS 14 stay on 0.2.8.
- **Voice to Scratchpad** and **Dictate** remove standalone hesitation fillers ("um", "uh", "hmm", "éé", "hã", "euh", "ähm") and the commas around them, keeping real words such as Portuguese "um carro" and German "um 5 Uhr".
- Very short recordings that the speech model first returned empty are retried with leading silence; the text is used only when two retries agree. On short-crop fixtures this recovered 82 of 327 blank first passes at first-pass word precision.
- **Push-to-talk for Voice shortcuts.** Tap a Voice to Scratchpad or Dictate shortcut to start and tap again to finish, as before, or hold it for longer than 400 ms to record while held and finish on release. Works for key chords and single-modifier triggers; a modifier used for another shortcut or click never starts a hold, a release before the microphone is listening keeps recording as a tap, and a hold that captured nothing is dismissed quietly.
- **Custom Words in Settings → Voice.** Add names and terms Rasc should spell your way, with an optional "sounds like" spelling (for example Okafor, sounds like "O'Caffer"). Voice to Scratchpad and Dictate fix close mishearings on-device ("Pyndanic" → Pydantic, "data dog" → Datadog) and leave ordinary words alone; with no words saved nothing changes. The list stays in the local notes database and is included in Back Up Database.
- **Live text while recording.** The Voice HUD shows the last words heard as you speak, in place of "Listening"/"Dictating" (one or two neutral lines, updated at most twice a second). It is a preview only: Dictate never inserts it, nothing is shown while a secure text field is active, and the text committed on Stop is exactly what Rasc transcribed before this change. Long recordings now finish faster because most of the audio is already transcribed when you stop.
- **Microphone choice in Settings → Voice.** Pick a specific input device or keep **System default**. Rasc remembers the device and quietly uses the system default while it is disconnected.
- **Integrations:** Shortcuts and Spotlight actions (New Thought, Open Scratchpad, Search Thoughts, Start Voice to Scratchpad), `rasc://new`, `rasc://open` and `rasc://search` links, and a **New Rasc Thought from Selection** Services item. New Thought with text saves an unfinished thought without opening a window. All inbound and local only; nothing Keeps, discards or edits an existing thought.
- **Refine one-off instructions:** type `refine` and a short instruction in the Command Palette (`refine shorter`, `refine more formal`, `refine in English`, `refine as a bullet list`). Only an explicit target (`translate…`, `in English`, `para inglês`, `al español`) in a language other than the note's translates. It applies to that request only, is previewed and reversible like plain Refine, and keeps names, numbers and identifiers.
- **Refine reliability:** suggestions that drop a hedge ("talvez", "maybe"), strip accents, or complete a note ending in an ellipsis are now set aside instead of previewed, including for selections; a transient on-device model error is retried once.
- Release notes: [v0.2.9](docs/releases/v0.2.9.md)

## [0.2.8] (build 40) — 2026-12-09

- Developer ID signed and Apple-notarized (`Rasc-0.2.8.dmg`, `5.73 MiB`, `17.32 MiB` app bundle); the DMG container is now code-signed too.
- **Voice to Scratchpad** and **Dictate** now run on macOS 15 or later on Apple silicon (previously macOS 26+). The Fluid Speech Pro Core ML model needs only macOS 15.0; Refine still requires macOS 26 with Apple Intelligence, and the core app still supports macOS 14.
- **Refine** now explains why it is unavailable: older macOS, Apple Intelligence turned off, on-device model not ready yet, Mac not eligible, or unsupported language.
- Release notes: [v0.2.8](docs/releases/v0.2.8.md)

## [0.2.7] (build 39) — 2026-12-08

- Developer ID signed and Apple-notarized (`Rasc-0.2.7.dmg`, `5.72 MiB`, `17.32 MiB` app bundle).
- Compiled Release targets (including Swift packages) with `-Osize`, thinned embedded `Sparkle.framework` and loose `.dylib`s to `arm64`, dropped build-time Sparkle headers/module maps, and switched DMG compression to LZMA (`ULMO`), cutting the download by 40.3% (`9.58 MiB → 5.72 MiB`) and the installed app bundle by 19.0% (`21.39 MiB → 17.32 MiB`).

## [0.2.6] (build 38) — 2026-12-07

- Developer ID signed and Apple-notarized (`Rasc-0.2.6.dmg`, `9.58 MiB`).
- Added a dedicated **Dictate playground** onboarding step (`"Speak naturally. In any language."`) with a multiline paper editor, live insertion/clear feedback, and 25-language auto-detection messaging, while keeping Voice setup focused on activation and permissions.
- Aligned the `"Start Rasc at login"` switch sizing in onboarding completion with Settings.

## [0.2.5] (build 37) — 2026-12-07

- First **Developer ID signed and Apple-notarized** release (`Rasc-0.2.5.dmg`, `9.56 MiB`).
- Added curated Light/Dark `RascSwatchPicker` with fluid selection ring and `NSColorPanel` integration, custom `RascSegmentedControl`, theme-aware Settings titlebar, and unified live Appearance preview.
- Refined first-launch window sizing and placement (`620×370` default Scratchpad, `visibleFrame` clamping, Settings first-open centering, and frame persistence only after manual move/resize).

## [0.2.4] (build 36) — 2026-12-05

- Reduced resting memory footprint to `18 MB` and released Neural Engine idle retention (`0 B`) after voice transcription (`Rasc-0.2.4-updater.dmg`, `9.42 MiB`).

## [0.2.3] (build 35) — 2026-12-05

- Hardened current-focus **Dictate** text insertion and delivery across macOS apps.

## [0.2.2] (build 34) — 2026-12-05

- Hardened Dictate focused-field insertion (`VoiceTextInsertion`), automatic AXObserver recovery when granting Accessibility mid-flow, non-destructive clipboard fallback, and 5-minute capture limit with quiet-clause recovery and AirPods/Bluetooth HFP startup stability.
- Completed accessibility and keyboard polish across Home, Scratchpad, Settings, Command Palette, Quick Search, Onboarding, and Voice HUD (`RascMotion`, `RascSurfaceShell`, `ModifierShortcut`, `UnifiedShortcuts`), along with Graphite Paper refinements and drawn Ink Trace / vignettes.
- Cut 5-minute voice capture memory overhead by 82% and significantly reduced idle memory retention and Release bundle footprint (`21.21 MiB` app bundle, `9.42 MiB` DMG).
- Enabled passive background Sparkle update checks (`SUEnableAutomaticChecks = true`) with non-intrusive status indicators in Home, Settings, and the menu bar icon.
- Added signed/notarized Sparkle release automation (`Scripts/release/build-signed-release.sh`) and adopted Apache-2.0 with `NOTICE` and trademark policy.
- Release notes: [v0.2.2](docs/releases/v0.2.2.md)

## [0.2.1] (build 33) — 2026-12-01

- Separated **Thoughts** from automatic **Dictation History** in Home (`Thoughts | Dictation History`, `⌘1` / `⌘2`), keeping **Thoughts** as the initial and primary view.
- Preserved `origin = .dictation` across **Keep** and **Unkeep** without duplication, moving kept dictations into **Thoughts** (`Kept`) and unkept ones back to **Dictation History**.
- Scoped Home Search to the active view and updated Quick Search (`⌘P`) so `Recent` shows only **Thoughts** while typed queries search globally across **Thoughts** and **Dictation History**.
- Fixed vertical alignment of the dictation icon and timestamp with the row actions button (`...`) in Home.
- Consolidated active product, privacy, installation, release, and `rasc-web` handoff documentation.
- Release notes: [v0.2.1](docs/releases/v0.2.1.md)

## [0.2.0] (build 32) — 2026-12-01

- Direct-distribution **Dictate** consolidation (unsandboxed main app with Hardened Runtime, in-process Accessibility insertion, sandboxed `VoiceModelDownloader.xpc`).
- Long-form **Voice Capture** reliability (pause-seeking independent windows, bounded retry, streaming `15 s` chunked `16 kHz` resampling, `120 s` cap).
- **Refine** intent-preservation guards and SQLite `v10 → v11` durability.
- Release notes: [v0.2.0](docs/releases/v0.2.0.md)

## Earlier releases

- [v0.1.16](https://github.com/rafaeltorresng/rasc/releases/tag/v0.1.16) (build 22, 2026-11-25) — see [GitHub Releases](https://github.com/rafaeltorresng/rasc/releases)
- [v0.1.15](docs/releases/v0.1.15.md) (build 21, 2026-11-24)
- [v0.1.14](docs/releases/v0.1.14.md) · [v0.1.13](docs/releases/v0.1.13.md) · [v0.1.12](docs/releases/v0.1.12.md) · [v0.1.11](docs/releases/v0.1.11.md) · [v0.1.10](docs/releases/v0.1.10.md) · [v0.1.9](docs/releases/v0.1.9.md) · [v0.1.8](docs/releases/v0.1.8.md) · [v0.1.7](docs/releases/v0.1.7.md) · [v0.1.6](docs/releases/v0.1.6.md) · [v0.1.5](docs/releases/v0.1.5.md) · [v0.1.4](docs/releases/v0.1.4.md) · [v0.1.3](docs/releases/v0.1.3.md) · [v0.1.2](docs/releases/v0.1.2.md) · [v0.1.1](docs/releases/v0.1.1.md) · [v0.1](docs/releases/v0.1.md)

[0.4.0]: https://github.com/rafaeltorresng/rasc/releases/tag/v0.4.0
[0.3.2]: https://github.com/rafaeltorresng/rasc/releases/tag/v0.3.2
[0.3.1]: https://github.com/rafaeltorresng/rasc/releases/tag/v0.3.1
[0.3.0]: https://github.com/rafaeltorresng/rasc/releases/tag/v0.3.0
[0.2.10]: https://github.com/rafaeltorresng/rasc/releases/tag/v0.2.10
[0.2.9]: https://github.com/rafaeltorresng/rasc/releases/tag/v0.2.9
[0.2.8]: https://github.com/rafaeltorresng/rasc/releases/tag/v0.2.8
[0.2.7]: https://github.com/rafaeltorresng/rasc/releases/tag/v0.2.7
[0.2.6]: https://github.com/rafaeltorresng/rasc/releases/tag/v0.2.6
[0.2.5]: https://github.com/rafaeltorresng/rasc/releases/tag/v0.2.5
[0.2.4]: https://github.com/rafaeltorresng/rasc/releases/tag/v0.2.4
[0.2.3]: https://github.com/rafaeltorresng/rasc/releases/tag/v0.2.3
[0.2.2]: https://github.com/rafaeltorresng/rasc/releases/tag/v0.2.2
[0.2.1]: https://github.com/rafaeltorresng/rasc/releases/tag/v0.2.1
[0.2.0]: https://github.com/rafaeltorresng/rasc/releases/tag/v0.2.0
