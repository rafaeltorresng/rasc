# Rasc 0.2.9 (build 41)

Rasc is a tiny, local-first Mac scratchpad for unfinished thoughts: press `⌥\`, write or just say it, `Esc`, back to work. Free and open source.

**Requirements:** Apple silicon · macOS 15 or later (Voice and Dictate included; optional `~650 MB` local model, 5-minute cap) · Refine requires macOS 26+ with Apple Intelligence. Macs on macOS 14 stay on 0.2.8.

https://rasc.app

## What's new in 0.2.9

- **Live text while recording:** The Voice HUD shows the last words heard as you speak (one or two neutral lines, updated at most twice a second) in place of "Listening" / "Dictating". It is display-only—Dictate never inserts it, nothing is shown while Secure Input is active, and Stop commits the exact full-recording transcript, finishing long recordings much faster.
- **Custom Words (Settings → Voice):** Add names and technical terms Rasc should spell your way (up to 200 entries), with an optional "sounds like" spelling (for example Okafor, sounds like "O'Caffer"). Applied deterministically on-device after filler cleanup; stored in the local SQLite database (`v12_voice_custom_words`) and included in **Back Up Database…**.
- **Push-to-talk for Voice shortcuts:** Tap a Voice to Scratchpad or Dictate shortcut to start and tap again to finish, or hold it longer than 400 ms to record while held and finish on release. Works for both key chords and single-modifier triggers; a silent hold dismisses quietly.
- **Microphone picker (Settings → Voice):** Choose a specific input device or stay on **System default**, falling back quietly to the system default if the saved microphone is disconnected.
- **Cleaner local transcripts:** Both Voice to Scratchpad and Dictate remove standalone hesitation fillers ("um", "uh", "hmm", "éé", "hã", "euh", "ähm") and their pause commas while keeping real words ("um carro", "um 5 Uhr"). Very short clips that initially decode blank are retried with leading silence and recovered only when two retries agree.
- **macOS integrations (local, inbound only):** Shortcuts and Spotlight actions (**New Thought**, **Open Scratchpad**, **Search Thoughts**, **Start Voice to Scratchpad**), `rasc://new`, `rasc://open` and `rasc://search` links, and **Services → New Rasc Thought from Selection**. Saving text creates a new unfinished thought without opening a window.
- **Refine v3 & one-off instructions (macOS 26+):** Type `refine <instruction>` in the Command Palette (`refine shorter`, `refine more formal`, `refine in English`, `refine as a bullet list`) for a stateless, previewed, reversible one-request edit. New output guards reject suggestions that drop uncertainty hedges, strip accents, or complete an unfinished trailing ellipsis; transient on-device model errors retry once.
- **macOS 15.0 deployment target:** The app now targets macOS 15.0 across all targets. The Sparkle appcast item carries `sparkle:minimumSystemVersion` `15.0`, so Macs on macOS 14 remain on 0.2.8.

## Platform & signing

- **Platform:** Apple silicon (`arm64`), macOS 15.0 or later for Rasc, Voice to Scratchpad, and Dictate (opt-in `622.09 MiB` speech model); macOS 26 or later with Apple Intelligence for Refine.
- **Signing & notarization:** Developer ID signed, Apple-notarized and stapled (app and DMG container). Hardened Runtime without App Sandbox in the main app; the speech-model downloader (`VoiceModelDownloader.xpc`) is sandboxed. Built with `Scripts/release/build-signed-release.sh`. See the [install guide](https://github.com/rafaeltorresng/rasc/blob/main/docs/INSTALL-UNSIGNED.md).
- **Updates:** Sparkle checks `https://rasc.app/appcast.xml` passively in the background and installs only after you confirm.
- **Artifacts & checksums (`v0.2.9`, build `41`):**
  - `Rasc.app`: `18,476,144 B` (`17.62 MiB`)
  - `Rasc-0.2.9.dmg`: `6,119,837 B` (`5.84 MiB`)
  - SHA-256 (`Rasc-0.2.9.dmg.sha256`): `de38ade51945071e353adb94454a41f6dc1c7dacf85c947fc9ff2c2e45714a92`
  - Binary deltas: `Rasc41-40.delta` (1,544,518 B), `Rasc41-39.delta` (1,541,454 B), `Rasc41-38.delta` (4,634,382 B), `Rasc41-37.delta` (4,659,098 B)

  Verify with `shasum -a 256 -c Rasc-0.2.9.dmg.sha256`.
- **Verification (this build):** `xcodebuild test` — 793 tests in 64 suites passed; `Scripts/test-domain.py` — 738 tests in 57 suites + `AppReliabilityScaleTests` passed; clean Release build; notarization `Accepted` for both the app and the DMG; `verify-release.sh` passed for both; `spctl` accepts the app (execute) and the DMG (open/install) as *Notarized Developer ID*; appcast Ed25519 signatures verified and tampered payload rejected; `sparkle:minimumSystemVersion` is `15.0`; all four binary deltas (`Rasc41-40`, `41-39`, `41-38`, `41-37`) apply cleanly and reproduce the 0.2.9 bundle byte-for-byte; the main binary targets macOS 15.0 with `FoundationModels` weak-linked.
- **Manual check status:** Debug build exercised manually by the maintainer on macOS 26 (Apple silicon). Clean install of the signed 0.2.9 DMG and macOS 15 hardware verification remain manual post-build checks.
