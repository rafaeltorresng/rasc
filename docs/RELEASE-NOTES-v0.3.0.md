# Rasc 0.3.0 (build 43)

Rasc is a tiny, local-first Mac scratchpad for unfinished thoughts: press `⌥\`, write or just say it, `Esc`, back to work. Now it also writes down your calls. Free and open source.

**Requirements:** Apple silicon · macOS 15 or later (Voice, Dictate and Meetings included; optional `~650 MB` local speech model) · Refine requires macOS 26+ with Apple Intelligence. Macs on macOS 14 stay on 0.2.8.

https://rasc.app/meetings/

## New: Meetings

Rasc writes down both sides of a call while you are in it, on your Mac. No bot joins, audio is never saved or sent, and there is no summary: a meeting is a transcript with your own notes beside it.

- **It asks first.** When a call app or browser starts using the microphone, Rasc asks "Transcribe this call?" and hears nothing before you say yes. You can also start from Home → Meetings, the menu bar or the Command Palette. Settings → Voice → Meetings turns the question off.
- **Words as they are said.** You and Others appear live, with times. Pause closes the microphone and this Mac's audio until you resume.
- **Notes for yourself** sit in the margin.
- **Yours afterwards.** Name the meeting, click a name to say who it was, find, copy, Keep or export it as Markdown. Home has a Meetings tab, and search covers the words and your notes. Rasc does not guess who is speaking.
- **Nothing is lost quietly.** Lines that cannot be saved stay on screen and are tried again, and Rasc says so when it cannot hear someone. A meeting lasts up to 4 hours.

macOS asks for Microphone and System Audio Recording the first time. Tell the others you are transcribing.

## Voice to Scratchpad and Dictate

- **Better punctuation in longer dictations.** Wrong periods in the middle of a sentence fell from 33 to 3 over 56 joins of continuous test speech.
- **Text sooner after a pause.** If you stop after half a second of silence, text arrived in about 1–50 ms instead of about 200 ms in our tests, with the same accuracy.
- **Custom Words are easier to teach.** Select a misheard word in Scratchpad and choose Add to Custom Words…, paste a list, edit in place, filter, and undo. A "sounds like" can now be an ordinary word ("cloud" → Claude), and possessives and plurals are kept.
- **Choose how the recorder looks.** Bottom or in the notch, full or minimal, with or without live words. It now draws your voice as an ink line.
- **Nothing dropped.** A transcript that only the capsule holds survives the next shortcut or Esc.
- **Names keep their capital** in Dictate on every Mac, and the developer vocabulary leaves names and rare words alone.

## Good to know

- Meetings accuracy was measured on sixteen simulated conversations of recorded speech: 6.6–6.7% word error, level with Dictate at 6.7%. Real calls, with people talking at once, have not been measured.
- Not checked by hand for this build: each call app, switching devices or sleeping during a meeting, full screen, external displays, VoiceOver, and macOS 15.
- Quitting Rasc drops a dictation that only the capsule holds when Save a copy in Rasc is off.

## Platform & signing

- **Signing & notarization:** Developer ID signed, Apple-notarized and stapled (app and DMG). Hardened Runtime without App Sandbox in the main app; the speech-model downloader is sandboxed. See the [install guide](https://github.com/rafaeltorresng/rasc/blob/main/docs/INSTALL-UNSIGNED.md).
- **Updates:** Sparkle checks `https://rasc.app/appcast.xml` in the background and installs only after you confirm. Your notes are kept: the database update only adds tables and columns.
- **Artifacts & checksums (`v0.3.0`, build `43`):**
  - `Rasc.app`: `20,776,030 B` (`19.81 MiB`)
  - `Rasc-0.3.0.dmg`: `6,904,176 B` (`6.58 MiB`)
  - SHA-256 (`Rasc-0.3.0.dmg.sha256`): `67f93f30e0ba20daff3e45a0f2c3db945c777d624ae9a8b274b2c0ad532ac6e9`
  - Binary deltas: `Rasc43-42.delta` (3,013,994 B), `Rasc43-41.delta` (3,253,122 B), `Rasc43-40.delta` (3,463,838 B), `Rasc43-39.delta` (3,467,026 B), `Rasc43-38.delta` (5,943,526 B), `Rasc43-37.delta` (5,952,374 B)

  Verify with `shasum -a 256 -c Rasc-0.3.0.dmg.sha256`.
- **Verification (this build):** `xcodebuild test`: 1,038 tests in 82 suites passed in CI; `Scripts/test-domain.py`: 998 tests in 76 suites and `AppReliabilityScaleTests` passed; notarization accepted for the app and the DMG; `verify-release.sh` passed for both; appcast signatures verified and a tampered payload rejected; every delta rebuilds the 0.3.0 app byte for byte.
