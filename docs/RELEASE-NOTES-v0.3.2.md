# Rasc 0.3.2 (build 45)

A new install window. The app itself works exactly as in [0.3.1](https://github.com/rafaeltorresng/rasc/releases/tag/v0.3.1): if you already have it, nothing changes for you.

**Requirements:** Apple silicon · macOS 15 or later (Voice, Dictate and Meetings included; optional `~650 MB` local speech model) · Refine requires macOS 26+ with Apple Intelligence. Macs on macOS 14 stay on 0.2.8.

## A proper install window

- **It shows where to drag Rasc.** One line of ink, the one Rasc draws while you talk, goes from the app to Applications, over *The Banks of the Oise* by Alfred Sisley (National Gallery of Art, CC0).
- **The disk has Rasc's icon** on the desktop, in the sidebar and in the title bar.

## Good to know

- Checked in Finder on macOS 26.5, on a Retina and a standard display. Not checked on macOS 15.
- The download is a little larger (7.20 MiB, from 6.59 MiB): that is the painting.

## Platform & signing

- **Signing & notarization:** Developer ID signed, Apple-notarized and stapled (app and DMG). Hardened Runtime without App Sandbox in the main app; the speech-model downloader is sandboxed. See the [install guide](https://github.com/rafaeltorresng/rasc/blob/main/docs/INSTALL-UNSIGNED.md).
- **Updates:** Sparkle checks `https://rasc.app/appcast.xml` in the background and installs only after you confirm. Your notes are kept: this release does not change the database.
- **Artifacts & checksums (`v0.3.2`, build `45`):**
  - `Rasc.app`: `20,793,472 B` (`19.83 MiB`)
  - `Rasc-0.3.2.dmg`: `7,554,569 B` (`7.20 MiB`)
  - SHA-256 (`Rasc-0.3.2.dmg.sha256`): `cfd12ca1115a0aec0391e6c7740682e1a0049d4a7df755d91675efa46e537c0a`
  - Binary deltas: `Rasc45-44.delta` (342,038 B), `Rasc45-43.delta` (1,522,014 B), `Rasc45-42.delta` (3,032,682 B), `Rasc45-41.delta` (3,280,986 B), `Rasc45-40.delta` (3,470,922 B), `Rasc45-39.delta` (3,470,226 B)

  Verify with `shasum -a 256 -c Rasc-0.3.2.dmg.sha256`.
- **Verification (this build):** the full `xcodebuild test` suite passed in CI on the same app code; `Scripts/test-domain.py`: 1,001 tests in 76 suites and `AppReliabilityScaleTests` passed; notarization accepted for the app and the DMG; `verify-release.sh` passed for both; appcast signatures verified and a tampered payload rejected; every delta rebuilds the 0.3.2 app byte for byte.
