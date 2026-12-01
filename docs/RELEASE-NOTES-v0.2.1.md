# Rasc 0.2.1 (build 33)

Rasc **0.2.1** refines everyday retrieval by separating intentionally captured **Thoughts**
from automatic **Dictation History** in Home, while consolidating product, privacy,
installation, and `rasc-web` handoff documentation.

## What changed since v0.2.0

- **Thoughts vs. Dictation History in Home:** Home now offers two discrete views—**Thoughts**
  (initial and primary: written notes, Voice to Scratchpad, and intentionally kept dictations)
  and **Dictation History** (chronological local copies saved automatically by Dictate).
  Switch with the neutral capsule control or `⌘1` / `⌘2`.
- **Keep & Unkeep without duplication:** Choosing **Keep** on a dictation preserves
  `origin = .dictation` without duplicating the note and moves it into **Thoughts** (`Kept`).
  Choosing **Unkeep** returns a kept dictation to **Dictation History**. Opening or editing
  a dictation without Keeping leaves it in **Dictation History**.
- **Consistent search & Quick Search (`⌘P`):** Home Search scopes to the active view
  (**Thoughts** or **Dictation History**). Quick Search (`⌘P`) shows only **Thoughts** in
  `Recent` when empty and searches globally across **Thoughts** and **Dictation History**
  when you type, prioritizing Kept and scratch thoughts.
- **Home row alignment polish:** Vertically centered the dictation icon and timestamp with
  the row actions menu (`...`) in Home's list view.
- **Documentation consolidation:** Synchronized active documentation (`README.md`,
  `CURRENT-PRODUCT.md`, `VOICE-CAPTURE.md`, `DATA-AND-PRIVACY.md`, `INSTALL-UNSIGNED.md`,
  `RELEASE.md`, `SPARKLE-RELEASE.md`, `DESIGN-SYSTEM.md`, `NATIVE-UI-VALIDATION.md`, and
  `docs/evidence/HANDOFF.md`) with the current codebase and published artifacts.

## Install and update

- **Manual Sparkle updates:** Existing updater-enabled installations (`0.1.7`–`0.2.0`) can
  choose **Check for Updates…** from the Rasc menu.
- **Storage note for older sandboxed installs:** Direct-distribution builds (`0.2.0`+) store
  notes in `~/Library/Application Support/Rasc/Direct/Rasc.sqlite` without App Sandbox.
  Older sandboxed container stores are left untouched and are not imported automatically;
  see [INSTALL-UNSIGNED.md](INSTALL-UNSIGNED.md) and [DATA-AND-PRIVACY.md](DATA-AND-PRIVACY.md).
- **Ad-hoc signing (unnotarized):** This Apple silicon (`arm64`, macOS 14+) DMG is ad-hoc
  signed with `Has Library Load Constraints` pinning `Sparkle.framework` and
  `libswiftCompatibilitySpan.dylib`. Developer ID signing and Apple notarization remain out
  of scope for this release. On first launch, macOS may require **Right-click → Open** or
  **System Settings → Privacy & Security → Open Anyway**. See
  [INSTALL-UNSIGNED.md](INSTALL-UNSIGNED.md).
- **Checksums & artifacts (`029d813`, `Rasc.app` `48,849,559 B` / `46.59 MiB`):**
  - `Rasc-0.2.1-updater.dmg` (`13,883,114 B` / `13.24 MiB`): SHA-256 `10abe49e5d9ff2615a3977c8085265267ad532f07c68da98c0fd12e55ca83743`
  - Deltas: `Rasc33-32.delta`, `Rasc33-22.delta`, `Rasc33-21.delta`, `Rasc33-20.delta`, `Rasc33-19.delta`, `Rasc33-18.delta`
  - `CDHash`: `507daa9ef15d7a28073f5f41d60eb52ae6ec3cc4` (`flags=0x10002(adhoc,runtime)`, `Has Library Load Constraints`)
