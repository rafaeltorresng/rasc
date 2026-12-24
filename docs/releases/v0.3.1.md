# Rasc 0.3.1 (build 44)

A small release for the capsules you see while you dictate, record a thought or transcribe a call. Everything else is as in [0.3.0](https://github.com/rafaeltorresng/rasc/releases/tag/v0.3.0), which added [Meetings](https://rasc.app/meetings/).

**Requirements:** Apple silicon · macOS 15 or later (Voice, Dictate and Meetings included; optional `~650 MB` local speech model) · Refine requires macOS 26+ with Apple Intelligence. Macs on macOS 14 stay on 0.2.8.

## Calmer capsules

- **They grow from their center.** Before, they jumped to one side first, and the notch came loose from the camera while moving.
- **One label at a time.** What leaves is gone before what arrives shows. "Inserted" no longer turns into "Getting ready…" while it fades.
- **Your words stay put.** Resting the pointer only makes room for the controls; the ink line, the clock and the words do not move or wrap again. Under the menu bar, Finish, Cancel and Open join the same row.
- **Every button answers the pointer**, with the same shape and spacing in the notch, under the menu bar and above the Dock.
- **Clearer states.** "Inserted" closes around its label. A paused meeting shows a pause mark and a still clock.
- **Reduce Motion and Increase Contrast** are followed in every state.

## Good to know

- Reviewed frame by frame in dark, light with Increase Contrast, and Reduce Motion, on the built-in display of a MacBook with a notch. The capsule under the menu bar was checked on that same display, not on an external one.
- Not checked by hand for this build: Stage Manager, full screen, VoiceOver, and macOS 15.

## Platform & signing

- **Signing & notarization:** Developer ID signed, Apple-notarized and stapled (app and DMG). Hardened Runtime without App Sandbox in the main app; the speech-model downloader is sandboxed. See the [install guide](https://github.com/rafaeltorresng/rasc/blob/main/docs/INSTALL-UNSIGNED.md).
- **Updates:** Sparkle checks `https://rasc.app/appcast.xml` in the background and installs only after you confirm. Your notes are kept: this release does not change the database.
- **Artifacts & checksums (`v0.3.1`, build `44`):**
  - `Rasc.app`: `20,793,471 B` (`19.83 MiB`)
  - `Rasc-0.3.1.dmg`: `6,913,068 B` (`6.59 MiB`)
  - SHA-256 (`Rasc-0.3.1.dmg.sha256`): `2dfe40358f65fdc998ee01faf3579d52addd108355908829ad5247f27c5c88cd`
  - Binary deltas: `Rasc44-43.delta` (1,515,150 B), `Rasc44-42.delta` (3,029,974 B), `Rasc44-41.delta` (3,280,182 B), `Rasc44-40.delta` (3,470,514 B), `Rasc44-39.delta` (3,470,938 B), `Rasc44-38.delta` (5,958,726 B)

  Verify with `shasum -a 256 -c Rasc-0.3.1.dmg.sha256`.
- **Verification (this build):** `xcodebuild test`: 1,041 tests in 82 suites passed in CI; `Scripts/test-domain.py`: 1,001 tests in 76 suites and `AppReliabilityScaleTests` passed; notarization accepted for the app and the DMG; `verify-release.sh` passed for both; appcast signatures verified and a tampered payload rejected; every delta rebuilds the 0.3.1 app byte for byte.
