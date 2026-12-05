# Rasc 0.2.2 (build 34)

Rasc **0.2.2** is a comprehensive pre-notarization release focused on accessibility, Dictate text insertion reliability, frictionless day-to-day capture, smaller footprint, gentle background Sparkle update checks, and Apache-2.0 open-source licensing.

## What changed in 0.2.2

- **Dictate & focused-field insertion hardening:** Added automatic post-grant AXObserver focus acquisition after Accessibility is approved during active Dictate or Home/Settings prompts, refined non-destructive clipboard fallback without corrupting user clipboard contents on failure, improved first-time microphone authorization capture stability, and surfaced clearer Voice HUD states (`Accessibility needed`, `Focus changed — copied`, 5-minute capture limit with quiet-clause recovery, and AirPods/Bluetooth HFP startup reconfiguration).
- **Accessibility & keyboard parity across every surface:** Hardened VoiceOver labels, values, hints, Reduced Motion compliance (`RascMotion`, `RascSurfaceShell`), custom right-⌥ modifier shortcut clarity (`ModifierShortcut`), unified shortcut recording and conflict feedback (`UnifiedShortcuts`, `SettingsView`), and Escape/Return keyboard flows across Home, Scratchpad, Command Palette, Quick Search, and Onboarding.
- **Frictionless UX & gentle background updates:** Refined Home, Onboarding, Settings, Scratchpad, and Voice HUD with Graphite Paper layout alignment, hand-drawn vignettes and Ink Trace (`RascDrawnVignette`), 82% lower 5-minute capture peak RAM and idle retention, smaller Release binary size (`21.21 MiB` app bundle, `9.42 MiB` DMG), and passive Sparkle background checks (`SUEnableAutomaticChecks = true`) surfacing in Home, Settings, and the menu bar icon without interrupting typing or recording.
- **Release pipeline & Developer ID readiness:** Added `Scripts/release/build-signed-release.sh` and updated `Scripts/release/*.sh` (`common.sh`, `archive.sh`, `export-app.sh`, `build-updater-rc.sh`, `verify-release.sh`) plus [RELEASE.md](RELEASE.md) and [SPARKLE-RELEASE.md](SPARKLE-RELEASE.md) so the same release flow supports both today's ad-hoc Library Load Constraint builds and future Developer ID + notarized Sparkle distributions.
- **Licensing & notices:** Adopted **Apache License 2.0** alongside `NOTICE`, [TRADEMARKS.md](../TRADEMARKS.md), and [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

## Platform & signing

- **Platform:** Apple silicon (`arm64`), macOS 14.0 or later for text capture/Home; macOS 26+ Apple silicon for Voice Capture/Dictate and Refine.
- **Signing & notarization:** Ad-hoc signed with Hardened Runtime and Sparkle `Ed25519` + cdhash-pinned Library Load Constraints (`Sparkle.framework` + `libswiftCompatibilitySpan.dylib`), **not notarized** in this build. First launch requires `xattr -dr com.apple.quarantine /Applications/Rasc.app` or System Settings > Privacy & Security > **Open Anyway**; see [INSTALL-UNSIGNED.md](INSTALL-UNSIGNED.md).
- **Artifacts & checksums (`v0.2.2`, build `34`):**
  - `Rasc.app`: `22,243,294 B` (`21.21 MiB`), `CDHash=48aba79b43fa2033578df16ef2ee759d075b40e0`, `flags=0x10002(adhoc,runtime)`, `Has Library Load Constraints`
  - `Rasc-0.2.2-updater.dmg`: `9,873,656 B` (`9.42 MiB`)
  - SHA-256 (`Rasc-0.2.2-updater.dmg.sha256`): `8b85387e1b2a384ffa346158c2d8c01abb994ea43a670b8e616e9d27f782161a`
  - Binary deltas: `Rasc34-33.delta`, `Rasc34-32.delta`, `Rasc34-22.delta`, `Rasc34-21.delta`, `Rasc34-20.delta`, `Rasc34-19.delta`
- **Verification:** Passed `Scripts/test-domain.py` (649 domain tests in 49 suites + `AppReliabilityScaleTests`), full native suite (703 tests in 56 suites with isolated test-host identifier), Debug & Release builds, `verify-rc-bundle.sh`, `hdiutil verify`, and `generate-release-appcast.sh` (`RESULT: PASS`, preserving `v0.1.7`–`v0.2.1` enclosures byte-identically and rejecting tampered payloads).
