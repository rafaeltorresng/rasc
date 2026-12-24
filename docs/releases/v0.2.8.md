# Rasc 0.2.8 (build 40)

Rasc is a tiny, local-first Mac scratchpad for unfinished thoughts: press `⌥\`, write or just say it, `Esc`, back to work. Free and open source.

**Requirements:** Core macOS 14+ · Voice/Dictate macOS 15+ (optional `~650 MB` local model, 5-minute cap) · Refine macOS 26+ (compatible Mac, Apple Intelligence enabled). Apple silicon only.

https://rasc.app

## What's new in 0.2.8

- **Voice to Scratchpad and Dictate on macOS 15:** Local voice capture and Dictate now run on macOS 15 or later on Apple silicon (previously macOS 26 or later). The Fluid Speech Pro Core ML model needs only macOS 15.0, and nothing else in the voice path requires macOS 26. Transcription stays fully on-device.
- **Clearer Refine availability:** When Refine (`⌘J`) cannot run, Rasc now says why: macOS older than 26, Apple Intelligence turned off, the on-device model not ready yet, a Mac that is not eligible, or an unsupported language. Refine still requires macOS 26 with Apple Intelligence; capture, Keep, Home and Search never depend on it.

## Platform & signing

- **Platform:** Apple silicon (`arm64`). macOS 14.0 or later for the core app; macOS 15.0 or later for Voice Capture/Dictate (opt-in `622.09 MiB` speech model); macOS 26 or later with Apple Intelligence for Refine.
- **Signing & notarization:** Developer ID signed, Apple-notarized and stapled (app and DMG). The DMG container is code-signed too, so Gatekeeper accepts the disk image itself. Hardened Runtime without App Sandbox in the main app; the speech-model downloader (`VoiceModelDownloader.xpc`) is sandboxed. Built with `Scripts/release/build-signed-release.sh`. Opens normally after the standard "downloaded from the internet" confirmation; see the [install guide](https://github.com/rafaeltorresng/rasc/blob/main/docs/INSTALL-UNSIGNED.md).
- **Updates:** Sparkle checks `https://rasc.app/appcast.xml` passively in the background and installs only after you confirm.
- **Artifacts & checksums (`v0.2.8`, build `40`):**
  - `Rasc.app`: `18,163,069 B (17.32 MiB)`
  - `Rasc-0.2.8.dmg`: `6,012,929 B` (`5.73 MiB`)
  - SHA-256 (`Rasc-0.2.8.dmg.sha256`): `47f803b1b6fec9cab28bdbb069a885fcd0ed80be082ca6dcf04ca6b46d16bb84`
  - Binary deltas: `Rasc40-39.delta` (459,202 B), `Rasc40-38.delta` (4,438,522 B), `Rasc40-37.delta` (4,462,330 B)

  Verify with `shasum -a 256 -c Rasc-0.2.8.dmg.sha256`.
- **Verification (this build):** `xcodebuild test` — 713 tests in 56 suites passed; `Scripts/test-domain.py` — 659 tests passed; clean Release build; notarization `Accepted` for the app and the DMG; `verify-release.sh` passed for both; `spctl` accepts the app (execute) and the DMG (install/open) as *Notarized Developer ID*; appcast Ed25519 signatures verified and tampered payload rejected; each delta applied to the published 0.2.7, 0.2.6 and 0.2.5 apps reproduces this 0.2.8 bundle byte for byte; the main binary targets macOS 14.0 with `FoundationModels` weak-linked.
- **Manual test:** clean install from this DMG on a Mac with no previous Rasc data; capture, Keep, Voice to Scratchpad, Dictate and updates checked by the maintainer.
