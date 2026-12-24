# Rasc 0.4.0 (build 46)

Dictate that keeps your last word, Moments for your meetings, and an easier first run.

**Requirements:** Apple silicon · macOS 15 or later (Voice, Dictate and Meetings included; optional `~650 MB` local speech model) · Refine requires macOS 26+ with Apple Intelligence. Macs on macOS 14 stay on 0.2.8.

## Dictate

- **Stop keeps the end of your sentence.** Rasc used to close the microphone a moment after Stop, sometimes before the last word had arrived from it, most often with a Bluetooth headset or on a busy Mac. It now waits for everything you said before Stop.
- **Fewer lost words.** Quiet speech is transcribed, a word after a pause in a longer dictation is kept, and changing microphones while you speak no longer ends the recording.
- **"Inserted" means the app took the text.** A slow app no longer pastes your old clipboard. At a password prompt or a locked screen, the text waits as "Text ready".
- **Cleaner text.** "Did you did you feed the dog" keeps one "did you", and dictated emails and web addresses are written as addresses, in English, Portuguese and Spanish.
- **Custom Words leave real names alone**, and help more where Rasc was unsure.
- **Hold-to-talk starts sooner**, and there is no long wait on the first dictation after a macOS update.

## Meetings

- **Moments.** Each note you write during a call remembers when you wrote it. Afterwards, Moments shows your notes with the exact words said around each one, who said them and when. No summary: only your notes and the transcript.
- **Find your way in a transcript, and fix it.** Click a time to see it in the transcript. Correct a word everywhere, or remove a line. Both can be undone.
- **More calls noticed**, a question when a second call follows the first, and quiet voices and short interruptions kept more often.

## Everything else

- **Updates from the menu bar.** When a new version is ready, it is the first item under the icon.
- **An easier first run.** Start with Voice, or just notes. The download shows the time left and continues after a dropped connection.
- **Faster.** Scratchpad and Home open as you press the shortcut, and search answers from the first key.
- **Home from the keyboard** (⌘C, ⌘⌫, Keep), and a Command Palette that understands everyday words.
- **Your thoughts are safer.** Undo right after a discard brings everything back, however many there were, Retry never replaces text that could not be saved, and the thought you were writing is still there after a restart.
- **Fixed:** Rasc could quit when you switched tabs in Home.

## Good to know

- **No way back with the same notes.** The database gains one table. Your notes are kept, but earlier versions of Rasc cannot open them afterwards.
- The figures for lost last words come from a simulation with the real speech model: 14.7% of recordings before, 0.4% now. The usual wait after Stop is about a quarter of a second.
- Not checked by hand for this build: each call app, Bluetooth headsets, switching microphones in a real call, full screen, external displays, VoiceOver, and macOS 15.

## Platform & signing

- **Signing & notarization:** Developer ID signed, Apple-notarized and stapled (app and DMG). Hardened Runtime without App Sandbox in the main app; the speech-model downloader is sandboxed. See the [install guide](https://github.com/rafaeltorresng/rasc/blob/main/docs/INSTALL-UNSIGNED.md).
- **Updates:** Sparkle checks `https://rasc.app/appcast.xml` in the background and installs only after you confirm.
- **Artifacts & checksums (`v0.4.0`, build `46`):**
  - `Rasc.app`: `16,625,776 B` (`15.86 MiB`, from `19.83 MiB`)
  - `Rasc-0.4.0.dmg`: `6,126,588 B` (`5.84 MiB`, from `7.20 MiB`)
  - SHA-256 (`Rasc-0.4.0.dmg.sha256`): `46df6a1f9ec0686840e525918f95eea1c2333f78e07bd98d8aacfbda062c8cd0`
  - Binary deltas: `Rasc46-45.delta` (3,452,230 B), `Rasc46-44.delta` (3,452,914 B), `Rasc46-43.delta` (3,505,498 B), `Rasc46-42.delta` (3,797,250 B), `Rasc46-41.delta` (3,908,302 B), `Rasc46-40.delta` (3,967,190 B)

  Verify with `shasum -a 256 -c Rasc-0.4.0.dmg.sha256`.
- **Verification (this build):** the full `xcodebuild test` suite passed in CI on the same app code; `Scripts/test-domain.py`: 1,199 tests in 95 suites and `AppReliabilityScaleTests` passed; notarization accepted for the app and the DMG; `verify-release.sh` passed for both; appcast signatures verified and a tampered payload rejected; every delta rebuilds the 0.4.0 app byte for byte.
