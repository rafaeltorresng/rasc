# Rasc Release Workflow

> Latest release: [0.4.3, build 49](https://github.com/rafaeltorresng/rasc/releases/tag/v0.4.3) (2026-12-27), Developer ID signed and Apple-notarized. Releases since `0.2.5` are notarized; `0.2.4` and earlier were ad-hoc signed and unnotarized and remain untouched. Preserve published artifacts and verify each candidate independently.

Published releases use the Developer ID + notarized Sparkle path, `Scripts/release/build-signed-release.sh` (see [Release artifact flow](#release-artifact-flow)). The older ad-hoc Library Load Constraint updater path in [SPARKLE-RELEASE.md](archive/SPARKLE-RELEASE.md) is historical. Background update checks (`SUEnableAutomaticChecks = true`) surface passively in Home, Settings, and the menu bar icon without interrupting typing or recording. See [installation](INSTALL.md) and the [changelog](../CHANGELOG.md).

## Current release configuration

| Setting | Value |
| --- | --- |
| Product name | Rasc |
| Bundle identifier | `com.rafaeltorres.rasc` |
| Marketing version | `0.4.3` |
| Build number | `CURRENT_PROJECT_VERSION = 49` |
| Deployment target | macOS 15.0 (since 0.2.9; 0.2.8 was the last build that launched on macOS 14) |
| First public artifact | Apple silicon (`arm64`); `archive.sh` fixes the architecture |
| Hardened Runtime | Enabled for Debug and Release |
| App Sandbox | Disabled for direct-distribution and Debug builds |
| LSUIElement | `true` (menu bar utility, no Dock icon) |
| Release signing identity | `Developer ID Application`; published builds are notarized and stapled (app and DMG) by `build-signed-release.sh` |
| Debug signing | Ad hoc (`-`) for convenient local Xcode runs |
| Swift package dependencies | GRDB 7.11.1, KeyboardShortcuts 3.0.1, FluidAudio (plus its transitive packages) |
| Sparkle | 2.9.4 vendored; default Release weak-links and does not embed it. `build-signed-release.sh` embeds and signs it under Apple Library Validation |

### Entitlements

Release builds scope `RASC_APP_ENTITLEMENTS` to the main `Rasc` app target (`Rasc/Rasc.entitlements`), with:

- `com.apple.security.device.audio-input` (requested at OS level only when the user opts into Voice Capture / Dictate)

Accessibility is managed dynamically by macOS TCC. The unsandboxed app's privacy
properties depend on its implementation; absence of a network entitlement does
not prevent network access outside App Sandbox.

The embedded XPC helper (`Contents/XPCServices/com.rafaeltorres.rasc.VoiceModelDownloader.xpc`) keeps its own `VoiceModelDownloader/VoiceModelDownloader.entitlements` (`com.apple.security.app-sandbox` and `com.apple.security.network.client` only). Both `build-private-beta.sh` and `build-rc.sh` sign inside-out (`sign_app_inside_out`) without `--deep` so `VoiceModelDownloader.xpc` preserves its own entitlements.

An updater-enabled build that embeds Sparkle sets `RASC_APP_ENTITLEMENTS` to
`Rasc/Rasc.sparkle.entitlements` instead. It adds
`com.apple.security.cs.disable-library-validation`, paired with a
Library Load Constraint that pins the `cdhash` of every shipped Mach-O framework
and dylib slice in `Contents/Frameworks/` (including `Sparkle.framework` and
`libswiftCompatibilitySpan.dylib`). The default Release does not need or use them.

## Published release

The latest release is **v0.4.3 / build 49** (2026-12-27, tag `v0.4.3`):
Developer ID signed, Apple-notarized and stapled (app and DMG; the DMG container is
code-signed too), Hardened Runtime without App Sandbox, Apple silicon, macOS 15+
(Voice/Dictate included, Refine macOS 26+), Sparkle updates from
`https://rasc.app/appcast.xml` (`sparkle:minimumSystemVersion` `15.0`). Built with
`Scripts/release/build-signed-release.sh`. The GitHub Release
([v0.4.3](https://github.com/rafaeltorresng/rasc/releases/tag/v0.4.3)) contains:

| Asset | Value |
| --- | --- |
| DMG | `Rasc-0.4.3.dmg` (`6,362,750 B` / `6.07 MiB`) |
| SHA-256 | `5f877f6c81d27b11268267d92b5f6ace55562dddf80742d2275056b327852457` |
| App bundle | `17,772,788 B` (`16.95 MiB`) |
| Checksum sidecar | `Rasc-0.4.3.dmg.sha256` |
| Deltas | `Rasc49-48.delta`, `Rasc49-47.delta`, `Rasc49-46.delta`, `Rasc49-45.delta`, `Rasc49-44.delta`, `Rasc49-43.delta` |

Previous: **v0.4.2 / build 48** (2026-12-25), `Rasc-0.4.2.dmg` (`6,198,745 B` / `5.91 MiB`),
SHA-256 `aa5f4a82505bf0c928cda85b4963415766b14db2160757a84502d919fa2a773b`, app bundle `16,743,211 B` (`15.97 MiB`), deltas `Rasc48-47`, `48-46`, `48-45`, `48-44`, `48-43`, `48-42`.

Previous: **v0.4.1 / build 47** (2026-12-25), `Rasc-0.4.1.dmg` (`6,186,753 B` / `5.90 MiB`),
SHA-256 `52ca64f558ec8a4d52f51a2c689b7a9efa7e62e625a7e3ce2902bd872e5fb080`, app bundle `16,742,815 B` (`15.97 MiB`), deltas `Rasc47-46`, `47-45`, `47-44`, `47-43`, `47-42`, `47-41`.

Previous: **v0.4.0 / build 46** (2026-12-24), `Rasc-0.4.0.dmg` (`6,126,588 B` / `5.84 MiB`),
SHA-256 `46df6a1f9ec0686840e525918f95eea1c2333f78e07bd98d8aacfbda062c8cd0`, app bundle `16,625,776 B` (`15.86 MiB`), deltas `Rasc46-45`, `46-44`, `46-43`, `46-42`, `46-41`, `46-40`.

Previous: **v0.3.2 / build 45** (2026-12-23), `Rasc-0.3.2.dmg` (`7,554,569 B` / `7.20 MiB`),
SHA-256 `cfd12ca1115a0aec0391e6c7740682e1a0049d4a7df755d91675efa46e537c0a`, app bundle `20,793,472 B` (`19.83 MiB`), deltas `Rasc45-44`, `45-43`, `45-42`, `45-41`, `45-40`, `45-39`.

Previous: **v0.3.1 / build 44** (2026-12-22), `Rasc-0.3.1.dmg` (`6,913,068 B` / `6.59 MiB`),
SHA-256 `2dfe40358f65fdc998ee01faf3579d52addd108355908829ad5247f27c5c88cd`, app bundle `20,793,471 B` (`19.83 MiB`), deltas `Rasc44-43`, `44-42`, `44-41`, `44-40`, `44-39`, `44-38`.

Previous: **v0.3.0 / build 43** (2026-12-22), `Rasc-0.3.0.dmg` (`6,904,176 B` / `6.58 MiB`),
SHA-256 `67f93f30e0ba20daff3e45a0f2c3db945c777d624ae9a8b274b2c0ad532ac6e9`, app bundle `20,776,030 B` (`19.81 MiB`), deltas `Rasc43-42`, `43-41`, `43-40`, `43-39`, `43-38`, `43-37`.

Previous: **v0.2.10 / build 42** (2026-12-13), `Rasc-0.2.10.dmg` (`6,214,913 B` / `5.93 MiB`),
SHA-256 `af8ebed3814c9216b287b968edaef079df75cb8c5eb9dc16dce19964c0bbb3a3`, app bundle `18,693,942 B` (`17.83 MiB`), deltas `Rasc42-41`, `42-40`, `42-39`, `42-38`, `42-37`.

Previous: **v0.2.9 / build 41** (2026-12-10, first build targeting macOS 15), `Rasc-0.2.9.dmg` (`6,119,837 B` / `5.84 MiB`),
SHA-256 `de38ade51945071e353adb94454a41f6dc1c7dacf85c947fc9ff2c2e45714a92`, app bundle `18,476,144 B` (`17.62 MiB`), deltas `Rasc41-40`, `41-39`, `41-38`, `41-37`.

Previous: **v0.2.8 / build 40** (2026-12-09, last build targeting macOS 14), `Rasc-0.2.8.dmg` (`6,012,929 B` / `5.73 MiB`),
SHA-256 `47f803b1b6fec9cab28bdbb069a885fcd0ed80be082ca6dcf04ca6b46d16bb84`, app bundle `18,163,069 B` (`17.32 MiB`), deltas `Rasc40-39`, `40-38`, `40-37`.

Previous: **v0.2.7 / build 39** (2026-12-08), `Rasc-0.2.7.dmg` (`6,001,746 B` / `5.72 MiB`),
SHA-256 `a1e9cd1e79def65753d5712d8d43397517a01f69be04ce25d623686c3d815a16`.

`0.2.5` (build 37, `Rasc-0.2.5.dmg`) was the first Developer ID signed and notarized
release; `0.2.6` (build 38) followed. See [CHANGELOG.md](../CHANGELOG.md).

### Historical published v0.2.2 / build 34 (ad-hoc)

**v0.2.2 / build 34** (2026-12-05, tag `v0.2.2`):
ad-hoc signed, Hardened Runtime, unnotarized, Apple silicon, macOS 14+, with passive
background Sparkle update checks (`SUEnableAutomaticChecks = true`) and user-initiated
installation. The GitHub Release ([v0.2.2](https://github.com/rafaeltorresng/rasc/releases/tag/v0.2.2))
contains:

| Asset | Value |
| --- | --- |
| DMG | `Rasc-0.2.2-updater.dmg` (`9,873,656 B` / `9.42 MiB`) |
| SHA-256 | `8b85387e1b2a384ffa346158c2d8c01abb994ea43a670b8e616e9d27f782161a` |
| App bundle | `22,243,294 B` (`21.21 MiB`), `CDHash=48aba79b43fa2033578df16ef2ee759d075b40e0` |
| Checksum sidecar | `Rasc-0.2.2-updater.dmg.sha256` |
| Deltas | `Rasc34-33.delta`, `Rasc34-32.delta`, `Rasc34-22.delta`, `Rasc34-21.delta`, `Rasc34-20.delta`, `Rasc34-19.delta` |

Staging appcast (`build/updater-rc/feed-v0.2.2-prep/appcast.xml`) preserves all
entries `0.1.7`–`0.2.1` byte-identically and passed `verify-appcast.py --tamper` (`RESULT: PASS`).
Earlier published artifacts (`v0.2.1`, `v0.2.0`, `v0.1.16`, `v0.1.15`, `v0.1.14`, `v0.1.13`) remain
untouched; see [v0.2.2 notes](releases/v0.2.2.md),
[v0.2.1 notes](releases/v0.2.1.md), and
[v0.2.0 notes](releases/v0.2.0.md).

### Historical published v0.2.1 / build 33 (ad-hoc)

**v0.2.1 / build 33** (2026-12-01, commit `029d813`,
[PR #122](https://github.com/rafaeltorresng/rasc/pull/122)): ad-hoc signed,
Hardened Runtime, unnotarized, Apple silicon, macOS 14+, with manual Sparkle
updates. The GitHub Release ([v0.2.1](https://github.com/rafaeltorresng/rasc/releases/tag/v0.2.1))
contains:

| Asset | Value |
| --- | --- |
| DMG | `Rasc-0.2.1-updater.dmg` (`13,883,114 B` / `13.24 MiB`) |
| SHA-256 | `10abe49e5d9ff2615a3977c8085265267ad532f07c68da98c0fd12e55ca83743` |
| App bundle | `48,849,559 B` (`46.59 MiB`), `CDHash=507daa9ef15d7a28073f5f41d60eb52ae6ec3cc4` |
| Checksum sidecar | `Rasc-0.2.1-updater.dmg.sha256` |
| Deltas | `Rasc33-32.delta`, `Rasc33-22.delta`, `Rasc33-21.delta`, `Rasc33-20.delta`, `Rasc33-19.delta`, `Rasc33-18.delta` |

### Historical published v0.2.0 / build 32 (2026-12-01)

The previous release was **v0.2.0 / build 32** (commit `570cb64`,
[PR #119](https://github.com/rafaeltorresng/rasc/pull/119)), preserved at
[GitHub Release v0.2.0](https://github.com/rafaeltorresng/rasc/releases/tag/v0.2.0):

| Asset | Value |
| --- | --- |
| DMG | `Rasc-0.2.0-updater.dmg` (`13,849,493 B` / `13.21 MiB`) |
| SHA-256 | `2c94156c51f809e175f451461e825763965170b3dfc7e4ac3b5be78b13dc98ac` |
| App bundle | `46,953,671 B` (`44.78 MiB`), `CDHash=bd105ef5af414c04931b4e8dc3cce160aa89f7c7` |
| Checksum sidecar | `Rasc-0.2.0-updater.dmg.sha256` |
| Deltas | `Rasc32-22.delta`, `Rasc32-21.delta`, `Rasc32-20.delta`, `Rasc32-19.delta`, `Rasc32-18.delta`, `Rasc32-17.delta` |

Staging appcast (`build/updater-rc/feed-v0.2.0-prep/appcast.xml`) preserves all
entries `0.1.7`–`0.1.16` byte-identically and passed `verify-appcast.py --tamper`.
Earlier published artifacts (`v0.1.16`, `v0.1.15`, `v0.1.14`, `v0.1.13`) remain
untouched; see [v0.2.0 notes](releases/v0.2.0.md) and
[v0.1.15 notes](releases/v0.1.15.md).

### Historical published v0.1.15 / build 21 (2026-11-24)

| Asset | Value |
| --- | --- |
| DMG | `Rasc-0.1.15-updater.dmg` |
| SHA-256 | `145d4a94759233f91e50bd1200b07749a4759a440efd33a86558623edac2e443` |
| Checksum sidecar | `Rasc-0.1.15-updater.dmg.sha256` |
| Deltas | `Rasc21-20.delta`, `Rasc21-19.delta`, `Rasc21-18.delta`, `Rasc21-17.delta`, `Rasc21-16.delta`, `Rasc21-15.delta` |

The release was built from merge commit `9a9b471` on `main` ([PR #96](https://github.com/rafaeltorresng/rasc/pull/96));
tag `v0.1.15` pointed at the version-bump commit on top of that source (historically
extending the `v0.1.14` feed; superseded by `v0.1.16` and `v0.2.0`). See
[v0.1.15 notes](releases/v0.1.15.md).
Earlier published artifacts remain unchanged; see the archived
[v0.1.14 notes](releases/v0.1.14.md) and
[v0.1.13 notes](releases/v0.1.13.md).

### Retained local RC (`0.1.16`, build `22`, commit `30c5c14`)

An updated local release candidate was built and verified in `build/updater-rc/0.1.16-final-rc`
(retaining `0.1.15` and prior `0.1.16` artifacts untouched; ad-hoc signed with `cdhash`-pinned
Library Load Constraints, unnotarized — Developer ID & Apple notarization remain deferred):

| Asset / Check | Verified Value |
|---|---|
| `Rasc.app` | `46,660,045 B` (`44.50 MiB`), `arm64`, zero `network.client` on main app |
| `Rasc-0.1.16-updater.dmg` | `13,782,657 B` (`13.14 MiB`), SHA-256 `208d426e4448c6de918b712e7947a84a6631cb7954a1b9055ac76c188a8c839f` |
| LLC pins (`Contents/Frameworks/`) | `Sparkle` (`0e66f4ed0b19cb8b52fd8063740ba80e1481366a`), `libswiftCompatibilitySpan.dylib` (`c3228a12b0782b9b402391c99f9627f4c9e2456b`) |
| Delta & Ed25519 appcast | `Rasc22-21.delta` (`3,378,602 B`); `verify-appcast.py --tamper` passed (`Signature Verified Successfully` / tamper rejected) |
| Isolated `0.1.15 → 0.1.16` upgrade | Launched `com.rafaeltorres.rasc.rcverify` across clean container: `PRAGMA integrity_check = ok`, `v11_scale_indexes_and_origin` applied, seeded notes/revisions/`FTS5` preserved, 15s standby `31 MB` / `0.0%` CPU, personal DBs untouched |

### Isolated reliability candidate (`0.1.16`, build `25`)

Use `build/updater-rc/0.1.16-reliability-25/export/Rasc.app` for the independent
feature-freeze pass. The DMG, checksum and `candidate-manifest.json` are in
`build/updater-rc/0.1.16-reliability-25`. Verify the DMG with
`shasum -a 256 -c Rasc-0.1.16-updater.dmg.sha256` from that directory.

| Field | Value |
|---|---|
| Base commit | `5c4e5ad411b16738262451f930eb39074628ade6` |
| Build inputs | `candidate-source.patch`, SHA-256 `3fac0e536de267a4f102686936fd0edcdbd96db8ace0834b244a00b0e7b8eb9d`, relative to the base commit |
| Bundle | `com.rafaeltorres.rasc.reliabilityrc`, arm64, deployment target macOS 14.0 |
| DMG | `13,791,653 B`, SHA-256 `0114f1d1dc656999c0d538bb8ac7547af9d554336b14082224472a07fb0469b2` |
| App bundle | `46,738,030 B` logical regular-file bytes, optional model stored separately |
| Signing | Ad-hoc, Hardened Runtime, App Sandbox and cdhash-pinned LLC, unnotarized |
| Update isolation | Automatic checks off and `https://127.0.0.1:9/appcast.xml` as the feed |

This local build has a separate bundle and container for independent testing.
The feature-freeze commit consolidates the exact build inputs recorded in the
patch. Its commit message records the patch and DMG checksums, and the retained
manifest records the consolidating commit. Build 25 is a packaging override.
The checksum, read-only mount, embedded signatures and entitlements were verified
on macOS 26.5.1. The preceding DMGs have been retained.
Use the documented Open Anyway flow after verifying the checksum.
[Install guide](INSTALL.md), [Independent checklist](NATIVE-UI-VALIDATION.md#independent-reliability-candidate-pass)

### Direct-distribution candidate (`0.1.16`, build `31`)

This is the direct-distribution candidate: App Sandbox is removed from the main
app, Hardened Runtime is retained, Dictate inserts in the main process, and the
Direct/Development stores are separate. It is retained at
`build/updater-rc/0.1.16-direct-31` and is not published; the production appcast
at `https://rasc.app/appcast.xml` is unchanged. Verify with
`shasum -a 256 -c Rasc-0.1.16-updater.dmg.sha256` from that directory.

| Field | Value |
|---|---|
| Build source | `521a740f1933d669df7faf814ec7b845a256a9bc`; docs recording this artifact follow in a docs-only commit |
| Build override | `RASC_RC_BUILD=31`; project version remains `0.1.16` build `22` |
| Bundle | `com.rafaeltorres.rasc`, arm64, deployment target macOS 14.0 |
| DMG | `13,850,125 B` (`13.21 MiB`), SHA-256 `5a51f6e64e76a1d61a6b929d295ece82639d3ebb75432c3b408f2ebf119cce74` |
| App bundle | `46,961,277 B` (`44.79 MiB`), optional speech model stored separately |
| Signing | Ad-hoc, Hardened Runtime (`flags=0x10002(adhoc,runtime)`), unnotarized |
| Main-app entitlements | `audio-input` and `cs.disable-library-validation`; no App Sandbox, no network entitlement |
| XPC helper | `VoiceModelDownloader.xpc` retains App Sandbox and `network.client` only |
| LLC pins | `Sparkle` (`0e66f4ed0b19cb8b52fd8063740ba80e1481366a`), `libswiftCompatibilitySpan.dylib` (`c3228a12b0782b9b402391c99f9627f4c9e2456b`) |
| Feed | `https://rasc.app/appcast.xml`; Ed25519 public key stamped from keychain account `rasc-sparkle` |

Verification on macOS 26.5.1: `codesign --verify --deep --strict` passed for the
built and mounted app; the checksum and read-only mount matched; no `.xctest`,
SQLite database, eval corpus or debug harness string was present; `spctl` rejects
the ad-hoc, unnotarized app as expected. The Dictate validation used the DEBUG
build 30 harness described in
[NATIVE-UI-VALIDATION.md](NATIVE-UI-VALIDATION.md#direct-distribution-dictate-pass-0116-build-30);
capture, focus guards, insertion and clipboard fallback were production code.
Developer ID signing and notarization were not performed.

## Prerequisites

Published releases require these prerequisites (Developer ID signing and
notarization). The ad-hoc updater path in [SPARKLE-RELEASE.md](archive/SPARKLE-RELEASE.md)
is historical (0.2.4 and earlier).

1. Xcode with the Rasc project opened at least once so Swift packages resolve.
2. An Apple Developer account with a **Developer ID Application** certificate installed in your login keychain.
3. A 10-character Team ID.
4. A notarytool keychain profile stored locally (never commit credentials).

### One-time local credential setup

Set your Team ID for release builds:

```bash
export RASC_DEVELOPMENT_TEAM="YOURTEAMID"
```

Create a notarytool keychain profile (recommended: app-specific password in Keychain):

```bash
xcrun notarytool store-credentials "RASC_NOTARY"
```

Optional override for the profile name:

```bash
export RASC_NOTARY_KEYCHAIN_PROFILE="RASC_NOTARY"
```

Enter the Apple ID, Team ID and app-specific password at the interactive prompts.
Do not put passwords on command lines, in shell history or in source control.
The profile is stored in Keychain. Team IDs identify the signing team, not a password.

## Release artifact flow

For a **Developer ID-signed, Apple-notarized, Sparkle-enabled production DMG**, run the unified pipeline:

```bash
export RASC_SIGNING_IDENTITY="Developer ID Application: Your Name (YOURTEAMID)"
export RASC_NOTARY_PROFILE="RASC_NOTARY"
./Scripts/release/build-signed-release.sh
```

This builds `Release` (`arm64`, `SWIFT_OPTIMIZATION_LEVEL=-Osize` and no test coverage data for the app and every Swift package via `RELEASE_BUILD_SETTINGS` in `common.sh`), injects the Sparkle Ed25519 public key from login keychain account `rasc-sparkle`, embeds `Sparkle.framework` without headers/module maps and thinned to the shipped architectures (as are loose `.dylib`s), signs inside-out (`VoiceModelDownloader.xpc`, Sparkle helpers, embedded `.dylib`s, signed resource `.bundle`s, and outer `Rasc.app` with `Rasc/Rasc.entitlements` and Apple Library Validation), notarizes and staples both `Rasc.app` and `Rasc-<version>.dmg` (LZMA-compressed `ULMO`), and runs `./Scripts/release/verify-release.sh` against both artifacts under `build/release/<version>/`.

The lower-level step scripts (`archive.sh` → `export-app.sh` → `package-dmg.sh` / `build-distributable.sh`, and `build-updater-rc.sh` for ad-hoc LLC updater builds in [SPARKLE-RELEASE.md](archive/SPARKLE-RELEASE.md)) also live in `Scripts/release/` and write artifacts to `build/`.

### 1. Run tests

```bash
xcodebuild test \
  -project Rasc.xcodeproj \
  -scheme Rasc \
  -destination 'platform=macOS'
```

### 2. Archive Release build

```bash
export RASC_DEVELOPMENT_TEAM="YOURTEAMID"
./Scripts/release/archive.sh
```

Output: `build/Rasc.xcarchive`

### 3. Export signed app

```bash
./Scripts/release/export-app.sh
```

Output: `build/export/Rasc.app`

GRDB and KeyboardShortcuts are statically linked; their resource bundles are
included under `Contents/Resources/`, together with third-party notices.

### 4. Package DMG

```bash
./Scripts/release/package-dmg.sh
```

Output: `build/Rasc.dmg`

The DMG contains:

- `Rasc.app`
- `Applications` alias
- the install window (`.background`, `.DS_Store`) and the disk's icon (`.VolumeIcon.icns`)

The window is drawn ahead of time and committed in `Scripts/release/dmg/`; packaging only
copies it. To change it, edit `window.html` or `window.py` there and run `make-window.sh`.

### Convenience wrapper

Steps 2–4 in one command:

```bash
export RASC_DEVELOPMENT_TEAM="YOURTEAMID"
./Scripts/release/build-distributable.sh
```

## Notarization flow

Submit the final DMG, wait for approval, then staple. The script intentionally
accepts only DMG: ZIP cannot receive a stapled ticket.

```bash
./Scripts/release/notarize.sh build/Rasc.dmg
```

Underlying commands:

```bash
xcrun notarytool submit build/Rasc.dmg --keychain-profile RASC_NOTARY --wait
xcrun stapler staple build/Rasc.dmg
xcrun stapler validate build/Rasc.dmg
```

If submission fails:

```bash
xcrun notarytool history --keychain-profile RASC_NOTARY
xcrun notarytool log <submission-id> --keychain-profile RASC_NOTARY
```

## Verification commands

For a notarized build, verify the actual distributed artifact (prefer the stapled
DMG):

```bash
./Scripts/release/verify-release.sh build/Rasc.dmg
```

Manual equivalents:

```bash
codesign --verify --deep --strict --verbose=2 /path/to/Rasc.app
codesign --display --entitlements :- /path/to/Rasc.app | plutil -p -
spctl --assess --type execute --verbose=4 /path/to/Rasc.app
xcrun stapler validate build/Rasc.dmg
```

The verification script covers the Developer ID/notarization path: it requires
Developer ID, a Team ID, hardened runtime, an unsandboxed main app,
matching bundle/version/build, Gatekeeper acceptance and a stapled ticket. It
rejects debug/test/database artifacts and `get-task-allow`. For an `.app` argument,
staple the app ticket first; the normal workflow verifies the distributed DMG and
its ticket. `verify-release.sh` is not an ad-hoc release gate; verify those with the
checksum and signing/runtime status instead.

## Bundle audit checklist

Before distributing, confirm the exported app does **not** include:

- `Contents/Frameworks/Sparkle.framework` unless this is a deliberately signed Sparkle-enabled build
- debug entitlements (`get-task-allow`)
- development API credentials
- signing private keys or notarization credentials
- note contents or local development databases
- test fixtures such as `RefinementEvals.v1.json`

Expected embedded dependencies (statically linked into the main executable):

- `Contents/Resources/GRDB_GRDB.bundle`
- `Contents/Resources/KeyboardShortcuts_KeyboardShortcuts.bundle`

The exported app should not contain `Contents/PlugIns/RascTests.xctest` or other test bundles.

### Bundle identifier

`Rasc/Info.plist` is source-controlled with `CFBundleIdentifier` set to `$(PRODUCT_BUNDLE_IDENTIFIER)`. The identifier is defined once per target in `project.pbxproj`:

| Target | Debug | Release |
| --- | --- | --- |
| Rasc | `com.rafaeltorres.rasc` | `com.rafaeltorres.rasc` |
| VoiceModelDownloader | `com.rafaeltorres.rasc.VoiceModelDownloader` | `com.rafaeltorres.rasc.VoiceModelDownloader` |
| RascTests | `com.rafaeltorres.rasc.tests` | `com.rafaeltorres.rasc.tests` |

`Scripts/test-native.sh` overrides only `RASC_APP_BUNDLE_IDENTIFIER=com.rafaeltorres.rasc.testhost` so `VoiceModelDownloader.xpc` retains its own identifier and copy path during AppKit tests.

Debug and direct-distribution Release are unsandboxed and use separate stores.
Ad-hoc Xcode builds may include `get-task-allow` and Xcode can disable hardened
runtime with ad-hoc signing. They are build evidence, not public artifacts.
Developer ID exports must satisfy `verify-release.sh`.

## Clean-machine release verification

Do not treat “Run from Xcode” as proof of distribution behavior.

1. Copy `build/Rasc.dmg` to another Mac as if downloaded externally (AirDrop, browser download, or shared drive).
2. Open the DMG in Finder and drag `Rasc.app` to `/Applications`.
3. Launch Rasc from Finder (not Xcode).
4. Confirm the documented first-launch path for the artifact's signing model: **Open Anyway** for ad-hoc builds, or Gatekeeper acceptance for a notarized build.
5. Verify the global shortcut opens the scratchpad.
6. Create a note, quit Rasc, relaunch, and confirm persistence.
7. Open Home or Quick Search and recover the note.
8. On supported hardware, run Refine and accept or cancel a preview.
9. Confirm the menu bar icon is available.
10. Enable Launch at Login in Settings and confirm registration (approve in System Settings if required).
11. With another app in native fullscreen, trigger the global shortcut and confirm the scratchpad appears above fullscreen.

Record any failures with macOS version, display layout, and reproduction steps.

## Steps requiring Apple Developer credentials

These steps cannot be completed without your Apple Developer account:

- Installing/importing a **Developer ID Application** certificate
- Setting `RASC_DEVELOPMENT_TEAM`
- Archiving/exporting with Developer ID signing
- Creating the notarytool keychain profile
- Submitting to Apple notary service
- Stapling the notarization ticket

Local Debug builds from Xcode continue to work with ad hoc signing and do not require notarization.

## Artifact retention (M14 policy)

Starting with **0.1.0-beta.2**, retain every shipped or private-release artifact needed for future upgrade testing:

| Retain | Location (example) |
|---|---|
| Versioned DMG | `build/rc/Rasc-<version>.dmg` |
| SHA256 sidecar | `build/rc/Rasc-<version>.dmg.sha256` |
| Release manifest | `build/rc/release-manifest.json` |
| Freeze record | `build/rc/FROZEN-RC.json` |
| Maintainer acceptance | `Evals/AppReliability/M14/` |

**Rules:**

1. Do not delete the immediately previous release artifact when shipping a new RC.
2. Future RC gates must include an **upgrade test** from the previous retained build + representative user database when available.
3. beta.1 → beta.2 upgrade was **not testable** (beta.1 artifact not retained). Not a blocker for beta.2 acceptance.
4. Store artifacts outside git if needed; record paths and SHA256 in the release manifest.

Scripts now refuse to overwrite an existing DMG or erase an existing `build/rc/`
or `build/private-beta/` directory. Move prior artifacts to a versioned retained
directory before building again. Retain the checksum, manifest and matching backup.
These checks do not certify an ad-hoc RC as a public release.

### RC build commands (private beta, ad-hoc)

```bash
./Scripts/release/build-rc.sh
./Scripts/release/verify-private-beta.sh build/rc/Rasc-<version>.dmg
./Scripts/release/verify-rc-bundle.sh build/rc/export/Rasc.app
./Scripts/release/generate-rc-manifest.sh build/rc/Rasc-<version>.dmg
```

Output directory: `build/rc/`.

`verify-rc-bundle.sh` also fails unless the main executable weak-links
`/System/Library/Frameworks/FoundationModels.framework` (`LC_LOAD_WEAK_DYLIB`, never
`LC_LOAD_DYLIB`) and has `minos` 15.0 (`vtool -show-build`). The FoundationModels code
lives in the statically linked `Packages/RascCore`; a strong link would stop the app
launching on macOS 15. To check by hand:
`otool -l Rasc.app/Contents/MacOS/Rasc | grep -B2 -A3 FoundationModels`.

## Incrementing versions

- User-visible version: update `MARKETING_VERSION` (for example `0.1.0`, `0.1.1`).
- Build number: increment `CURRENT_PROJECT_VERSION` for each distributable build.

For each release, build from the intended source, run the applicable acceptance checks and retain the exact artifact, checksum and provenance. For a notarized build, calculate the final checksum after stapling, which changes the artifact. Do not rename historical binaries. A version/build pair in the project does not by itself prove a published artifact; confirm the GitHub Release, its assets and the checksum.

[SPARKLE-RELEASE.md](archive/SPARKLE-RELEASE.md) records the historical ad-hoc updater path (0.2.4 and earlier); [PUBLISH-0.1.md](archive/PUBLISH-0.1.md) records the original v0.1.0 publication checklist. Verify any claimed signing or notarization on the machine that produces the DMG.

## Publishing a release (through a pull request)

Release work never goes straight to `main`. Run the build from Terminal (a sandboxed shell
cannot read the login keychain, where the notary profile and the Sparkle key live):

```bash
RASC_SIGNING_IDENTITY="Developer ID Application: Rafael Gomes (A939R58QDJ)" \
  Scripts/release/build-signed-release.sh
```

It leaves everything the next steps need, in order:

- **Preflight** (seconds): the signing identity, the `RASC_NOTARY` notarytool profile, the
  Sparkle key and Apple's timestamp, notary and GitHub endpoints. Any failure stops here,
  before the build.
- **Build, sign, notarize, staple** the app and the DMG, then `verify-release.sh` on both.
  Package resolution, `codesign --timestamp`, `notarytool` and `stapler` retry with backoff.
- **Feed** (`prepare-feed.sh`): `build/updater-rc/feed` is rebuilt from the live
  `https://rasc.app/appcast.xml` and the previous six DMGs downloaded from their GitHub
  Release URLs (length and `.sha256` sidecar checked), so any clone can cut a release.
- **Appcast** (`generate-release-appcast.sh`): adds the new item and its deltas, fails if a
  published item changed or disappeared, verifies the Ed25519 signatures and rejects a
  tampered payload, and `verify-deltas.sh` applies every delta to its old app and compares
  the result with the new app byte-for-byte. The new item must carry
  `sparkle:minimumSystemVersion` `15.0`.

If anything fails after signing (a network error, an Apple outage), fix the cause and run
`Scripts/release/build-signed-release.sh --resume`: it reuses the signed app (same version,
build and Developer ID authority) and skips the steps already finished. Without `--resume`
the script refuses to touch an existing `build/release/<version>`.

Then:

1. Commit the version bump, `CHANGELOG.md` and `docs/releases/v<version>.md` on
   `release/v<version>` (no placeholders or HTML comments left in the notes).
2. `Scripts/release/publish.sh pr <version> <build>` re-verifies the artifacts, pushes the
   branch and opens the PR, using the release notes as its body.
3. Review and merge the PR on GitHub (the maintainer merges; the script never does).
4. `Scripts/release/publish.sh release <version> <build>` tags the merged `main`, creates
   the GitHub Release with the DMG, `.sha256` and deltas, and checks the public DMG and every
   public delta byte-for-byte.
5. In `rasc-web`, open a PR that copies the appcast to `public/appcast.xml` and updates
   `src/content/facts.ts`, `index.html`, `infra/download-tracker/wrangler.toml` and the
   Releases page; after it is merged, run `scripts/deploy-site.sh --worker` there to publish
   `dist/` to `gh-pages` and deploy the download Worker. Use a Node from nvm, not one bundled
   inside another app (its native modules fail to load).

**0.2.9 minimum system version.** 0.2.9 is the first release built with
`MACOSX_DEPLOYMENT_TARGET = 15.0`. Before publishing, confirm its appcast item carries
`<sparkle:minimumSystemVersion>15.0</sparkle:minimumSystemVersion>` (`generate_appcast`
derives it from the app's `LSMinimumSystemVersion`), so Sparkle never offers it to Macs on
macOS 14, which stay on 0.2.8. Do not edit the existing 0.2.8 and earlier entries.

## CI note

This milestone is intentionally local and scriptable. The artifact layout (`build/export/Rasc.app`, `build/Rasc.dmg`) is stable for a future CI job to call the same scripts without redesign.
