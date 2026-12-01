# Rasc 0.2.0 (build 32)

Rasc **0.2.0** marks a major stability, reliability, and distribution milestone after
[v0.1.16](https://github.com/rafaeltorresng/rasc/releases/tag/v0.1.16) (build 22). It preserves
the local-first core loop (**Capture → optional Refine → Keep → back to work**) while
consolidating direct-distribution **Dictate**, long-form **Voice Capture** reliability,
**Refine** intent preservation, and onboarding/UI polish.

## What changed since v0.1.16

- **Direct-distribution Dictate consolidation:** The main app now runs unsandboxed with
  Hardened Runtime and performs Accessibility (`AXSelectedText`) insertion directly in the
  main process—removing the sandboxed XPC insertion split—while keeping the Direct and
  Development data stores separate. Verified in real ad-hoc builds across TextEdit, Safari,
  Chrome, Zen, and Cursor, with Secure Input refusal (`Secure field active`), focus-change
  guards (`Focus changed — copied`), and single-line/multiline clipboard fallbacks intact.
  `VoiceModelDownloader.xpc` remains App Sandboxed with `com.apple.security.network.client`
  solely for opt-in speech model downloads.
- **Long-form Voice Capture reliability:** Replaced full-buffer multi-chunk decoding across
  long recordings with pause-seeking independent windows, a bounded retry path, and
  streaming `15 s` chunked `16 kHz` resampling (`VoiceAudio.mono16k()`) to eliminate silent
  multi-second omissions on `Fluid Speech Pro`. Enforces a documented temporary **`120 s`**
  capture limit (with a `15 s` countdown warning) backed by regression and reliability gates.
- **Refine intent preservation:** Added explicit intent-preservation guards to
  `RefinementPrompt` and `FoundationModelsRefinementProvider` so questions or AI-assistant
  prompts inside a thought are refined as text rather than answered or executed, preserving
  conservative diffs (`Suggested` / `Changes` / `Original`), protected literals, and instant
  `Esc` rollback.
- **Onboarding, shortcuts, and data durability:** Refined the interactive onboarding flow,
  unified global and single-modifier shortcuts, Light & Dark visual parity, and `v10 → v11`
  SQLite durability with fail-closed integrity checks and backup/restore verification.

## Install and update

- **Manual Sparkle updates:** Existing updater-enabled installations (`0.1.7`–`0.1.16`) can
  choose **Check for Updates…** from the Rasc menu.
- **Ad-hoc signing (unnotarized):** This Apple silicon (`arm64`, macOS 14+) DMG is ad-hoc
  signed with `Has Library Load Constraints` pinning `Sparkle.framework` and
  `libswiftCompatibilitySpan.dylib`. Developer ID signing and Apple notarization remain out
  of scope for this release. On first launch, macOS may require **Right-click → Open** or
  **System Settings → Privacy & Security → Open Anyway**. See
  [INSTALL-UNSIGNED.md](INSTALL-UNSIGNED.md).
- **Checksums & artifacts (`570cb64`, `Rasc.app` `46,953,671 B` / `44.78 MiB`):**
  - `Rasc-0.2.0-updater.dmg` (`13,849,493 B` / `13.21 MiB`): SHA-256 `2c94156c51f809e175f451461e825763965170b3dfc7e4ac3b5be78b13dc98ac`
  - Deltas: `Rasc32-22.delta`, `Rasc32-21.delta`, `Rasc32-20.delta`, `Rasc32-19.delta`, `Rasc32-18.delta`, `Rasc32-17.delta`
  - `CDHash`: `bd105ef5af414c04931b4e8dc3cce160aa89f7c7` (`flags=0x10002(adhoc,runtime)`, `Has Library Load Constraints`)
