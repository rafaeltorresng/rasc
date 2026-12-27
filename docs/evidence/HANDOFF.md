# Rasc evidence handoff for rasc-web

Rasc is a native macOS app (`LSUIElement` menu-bar utility, Apple silicon, macOS 15+) built around a local-first SQLite store (`~/Library/Application Support/Rasc/Direct/Rasc.sqlite`). Capture, Keep, Home (`Thoughts` and `Dictation History`), Quick Search (`⌘P`), Markdown export, and inbound local integrations (Shortcuts/Spotlight, `rasc://` links, Services) work without an account, backend, or AI. **Voice Capture** (Voice to Scratchpad) and **Dictate** (in-place insertion into the focused external app via Accessibility or non-destructive `⌘V` paste / clipboard fallback) use an opt-in `622.09 MiB` offline speech pack on macOS 15+ Apple silicon, with tap-or-hold push-to-talk, live HUD preview text, microphone selection, hesitation filler cleanup, and local **Custom Words**. **Refine** uses on-device Apple Foundation Models on macOS 26+ (Apple Intelligence required), supports one-off Command Palette instructions (`refine shorter`, `refine in English`), and lets the author review `Suggested`, `Changes`, and `Original` before explicitly accepting.

## Current product capabilities (v0.4.3, build 49)

- **Scratchpad (`⌥\`):** Compact (`620×370`, min `480×260`), local-first editor with autosave, `Esc` to hide while preserving the current scratch, and `⇧⌘K` (**Keep**) to save and clear for the next thought.
- **Voice to Scratchpad & Dictate:** Opt-in offline transcription via `Fluid Speech Pro` (Core ML, `300 s` / 5-minute capture limit with `15 s` countdown, quiet-clause recovery, short-clip blank recovery, and standalone hesitation filler cleanup). Tap to toggle or hold ≥400 ms for push-to-talk; choose an input microphone in Settings; see live preview text in the Voice HUD while recording (display-only; Stop commits the batch-identical transcript); and customize spelling with on-device **Custom Words** (`v12_voice_custom_words`). Voice to Scratchpad saves a thought (`origin = .scratch`) and opens Scratchpad; Dictate inserts into the field focused when the transcript is ready via verified `AXSelectedText` / `AXValue` or non-destructive `⌘V` paste (including Electron/Chromium/Firefox and multiline text), refuses Secure Input, preserves prior clipboard contents, and optionally saves a local copy (`origin = .dictation`).
- **Integrations:** Shortcuts and Spotlight actions (**New Thought**, **Open Scratchpad**, **Search Thoughts**, **Start Voice to Scratchpad**), `rasc://new`, `rasc://open` and `rasc://search` links, and **Services → New Rasc Thought from Selection**. Inbound and local only.
- **Thoughts vs. Dictation History in Home (`⌘⌥\`):** Home separates intentionally captured **Thoughts** (`origin != .dictation || keptAt != nil`, initial and primary view, `⌘1`) from automatic **Dictation History** (`origin == .dictation && keptAt == nil`, chronological, `⌘2`). **Keep** on a dictation preserves `origin = .dictation` without duplication and moves it to **Thoughts** (`Kept`); **Unkeep** returns it to **Dictation History**. Home Search scopes to the active view; Quick Search (`⌘P`) shows only **Thoughts** in `Recent` when empty and searches globally when typing.
- **Refine (`⌘J`):** On-device, stateless per request, conservative editing with output guards (protected literals, uncertainty hedges, diacritics, unfinished trailing ellipses), one transient retry, one-off Command Palette instructions (`refine <instruction>`), and instant `Esc` / Undo rollback.

## Hardware, macOS & privacy guarantees

| Capability | Minimum requirements | Privacy & network boundary |
|---|---|---|
| Core Scratchpad, Keep, Home, Search, Export, Integrations | macOS 15+, Apple silicon | 100% local SQLite (`Direct/Rasc.sqlite`), no account, no backend, no telemetry |
| Voice Capture & Dictate | macOS 15+, Apple silicon, opt-in `622.09 MiB` speech model | Audio stays in memory; transcription and Custom Words run offline via Core ML / local SQLite; `VoiceModelDownloader.xpc` (App Sandboxed) downloads pinned SHA-256-verified files only on opt-in |
| Refine | macOS 26+, Apple Intelligence enabled | On-device Apple Foundation Models; stateless per note; no cloud fallback |

## Distribution, signing & artifact status

- **Current release line:** Direct-distribution builds (`0.2.0`+) run **without App Sandbox** in the main app with Hardened Runtime and passive background Sparkle update checks (`SUEnableAutomaticChecks = true`) with user-initiated installation (`Check for Updates…`). Since `0.2.5` releases are **Developer ID signed and Apple-notarized** (latest: `0.4.3`, build 49); `0.2.4` and earlier were ad-hoc signed with Library Load Constraints and unnotarized. Install steps are in [INSTALL.md](../INSTALL.md). Deployment target is macOS 15.0 from `0.2.9` (`sparkle:minimumSystemVersion` `15.0`); Macs on macOS 14 stay on `0.2.8`.
- **Latest artifact in this handoff:** **v0.4.3 build 49** ([GitHub Release v0.4.3](https://github.com/rafaeltorresng/rasc/releases/tag/v0.4.3), `Rasc-0.4.3.dmg` `6,362,750 B` / `6.07 MiB`, SHA-256 `5f877f6c81d27b11268267d92b5f6ace55562dddf80742d2275056b327852457`, `Rasc.app` `17,772,788 B` / `16.95 MiB`), Developer ID signed, notarized and stapled.
- **Previous published notarized artifact:** **v0.4.2 build 48** ([GitHub Release v0.4.2](https://github.com/rafaeltorresng/rasc/releases/tag/v0.4.2), `Rasc-0.4.2.dmg` `6,198,745 B` / `5.91 MiB`, SHA-256 `aa5f4a82505bf0c928cda85b4963415766b14db2160757a84502d919fa2a773b`, `Rasc.app` `16,743,211 B` / `15.97 MiB`), Developer ID signed, notarized and stapled.
- **Earlier published notarized artifact:** **v0.4.1 build 47** ([GitHub Release v0.4.1](https://github.com/rafaeltorresng/rasc/releases/tag/v0.4.1), `Rasc-0.4.1.dmg` `6,186,753 B` / `5.90 MiB`, SHA-256 `52ca64f558ec8a4d52f51a2c689b7a9efa7e62e625a7e3ce2902bd872e5fb080`, `Rasc.app` `16,742,815 B` / `15.97 MiB`), Developer ID signed, notarized and stapled.
- **Earlier published notarized artifact:** **v0.4.0 build 46** ([GitHub Release v0.4.0](https://github.com/rafaeltorresng/rasc/releases/tag/v0.4.0), `Rasc-0.4.0.dmg` `6,126,588 B` / `5.84 MiB`, SHA-256 `46df6a1f9ec0686840e525918f95eea1c2333f78e07bd98d8aacfbda062c8cd0`, `Rasc.app` `16,625,776 B` / `15.86 MiB`, Developer ID signed and notarized, feed `https://rasc.app/appcast.xml`).
- **Previous published notarized artifact:** **v0.3.2 build 45** ([GitHub Release v0.3.2](https://github.com/rafaeltorresng/rasc/releases/tag/v0.3.2), `Rasc-0.3.2.dmg` `7,554,569 B` / `7.20 MiB`, SHA-256 `cfd12ca1115a0aec0391e6c7740682e1a0049d4a7df755d91675efa46e537c0a`, `Rasc.app` `20,793,472 B` / `19.83 MiB`, Developer ID signed and notarized, feed `https://rasc.app/appcast.xml`).
- **Earlier published notarized artifact:** **v0.3.1 build 44** ([GitHub Release v0.3.1](https://github.com/rafaeltorresng/rasc/releases/tag/v0.3.1), `Rasc-0.3.1.dmg` `6,913,068 B` / `6.59 MiB`, SHA-256 `2dfe40358f65fdc998ee01faf3579d52addd108355908829ad5247f27c5c88cd`, `Rasc.app` `20,793,471 B` / `19.83 MiB`, Developer ID signed and notarized, feed `https://rasc.app/appcast.xml`).
- **Earlier published notarized artifact:** **v0.3.0 build 43** ([GitHub Release v0.3.0](https://github.com/rafaeltorresng/rasc/releases/tag/v0.3.0), `Rasc-0.3.0.dmg` `6,904,176 B` / `6.58 MiB`, SHA-256 `67f93f30e0ba20daff3e45a0f2c3db945c777d624ae9a8b274b2c0ad532ac6e9`, `Rasc.app` `20,776,030 B` / `19.81 MiB`, Developer ID signed and notarized, feed `https://rasc.app/appcast.xml`).
- **Earlier published notarized artifact:** **v0.2.10 build 42** ([GitHub Release v0.2.10](https://github.com/rafaeltorresng/rasc/releases/tag/v0.2.10), tag `v0.2.10`, `Rasc-0.2.10.dmg` `6,214,913 B` / `5.93 MiB`, SHA-256 `af8ebed3814c9216b287b968edaef079df75cb8c5eb9dc16dce19964c0bbb3a3`, `Rasc.app` `18,693,942 B` / `17.83 MiB`, Developer ID signed and notarized, deltas `Rasc42-41`, `42-40`, `42-39`, `42-38`, `42-37`, feed `https://rasc.app/appcast.xml`).
- **Earlier published notarized artifact:** **v0.2.9 build 41** ([GitHub Release v0.2.9](https://github.com/rafaeltorresng/rasc/releases/tag/v0.2.9), `Rasc-0.2.9.dmg` `6,119,837 B` / `5.84 MiB`, SHA-256 `de38ade51945071e353adb94454a41f6dc1c7dacf85c947fc9ff2c2e45714a92`, `Rasc.app` `18,476,144 B` / `17.62 MiB`, first macOS 15.0 build). Last macOS 14-compatible build: **v0.2.8 build 40**.
- **Retained prior provenance:** **v0.2.1 build 33** (`029d813`, `Rasc-0.2.1-updater.dmg` `13,883,114 B`, SHA-256 `10abe49e5d9ff2615a3977c8085265267ad532f07c68da98c0fd12e55ca83743`), **v0.2.0 build 32** (`570cb64`, `Rasc-0.2.0-updater.dmg` `13,849,493 B`, SHA-256 `2c94156c51f809e175f451461e825763965170b3dfc7e4ac3b5be78b13dc98ac`), **v0.1.16 build 22** (`30c5c14`), **v0.1.15 build 21**, **0.1.16 build 25**, and **0.1.16 build 31** (`521a740`, DMG `13,850,125 B`, SHA-256 `5a51f6e64e76a1d61a6b929d295ece82639d3ebb75432c3b408f2ebf119cce74`). Source, test harness, DMG and device results carry separate provenance. [Candidate identity](../RELEASE.md#published-release)

## Evidence sources

| Source | What it measures |
|---|---|
| [Efficiency data](efficiency-web-data.json) | Historical sandbox Release workloads, extended study, measured size and build 22 artifact checks |
| [Voice data](voice-competitive-web-data.json) | Historical paired **engine** runs, instrumented software endpoints and the final reliability follow-up |
| [Refine data](refine-web-data.json) | Historical and final runs on the frozen corpus, with separate intent regression results |
| [Screenshot manifest](screenshots/manifest.json) | 38 historical app-view PNGs seeded with synthetic notes and captured from `30c5c14` |
| [Example attribution](examples/ATTRIBUTION.md) | Publication eligibility and attribution for individual audio and text examples |
| [Editorial brief](EDITORIAL-BRIEF.md) | Suggested placement, chart labels and qualifications |

## Historical efficiency

- The active-work stage ran for **8.00 hours of wall time**, with **4.33 hours active** across **15 system sleeps**. The median process physical footprint was **73.70 MiB**. The run completed 32 soak cycles and sampled leaks at intervals.
- The voice-enabled standby captured **8.50 hours of a 24-hour plan** (35.43%, no detected sleep). Its last retained sample was 2026-11-27 at 11:46:05 BRT. Median physical footprint was **33.66 MiB**, ending at **30.94 MiB**. Seven package idle wakeups were counted, with a median of **0/s**. The retained summary measures XNU per-process CPU energy.
- Both stages used an isolated sandboxed Release build from the **PR #107 branch, before PRs #108–#114 and without Sparkle**. The original run manifest recorded the branch context and bundle ID. Treat later short-idle, launch, scale and Sparkle measurements as separate cohorts.
- Logical disk sizes from the earlier artifacts were **40.54 MiB** for the standard Release bundle, **44.50 MiB** for the Sparkle build 22 bundle, **13.14 MiB** for its compressed DMG, and **622.09 MiB** for the separate speech pack. Physical footprint, RSS and neural footprint are process accounting fields with different definitions. The JSON includes the original units and separate columns for these metrics. [Extended study](../../Experiments/Efficiency/results/long_running_20261126/REPORT.md)

## Voice and latency

Fluid Speech Pro, Apple's on-device SpeechTranscriber and MLX Whisper Large V3 Turbo were measured as speech engines on the same M3 Pro. Round 5 historical Fluid Speech Pro WER was **8.925%** on VoiceArena (151 rows), **14.151%** on Round 3 Held (168 rows) and **4.961%** on FLEURS (60 historical rows, 59 unique WAVs). Publish corpus, engine, sample count and hardware with any comparison. The raw-gain long-form comparison has a truncated tail reference and a mismatched stereo-channel comparator. The loudness-matched long set uses stitched read utterances, including related variations of the same source.

The historical **65.55 ms warm median** measures pre-delivered PCM to sanitized transcript. The nearest-rank p95 is **169.34 ms** (`n=15`). The “ready” endpoint checks permission, accessibility trust and session state. The Scratchpad endpoint adds SQLite create/fetch. The Dictate endpoint adds formatting and a write to a unique pasteboard. Real hotkey handling, mic startup, finish padding, window focus, external AX insertion, paste fallback and rendering remain separate physical observations. [Round 5 protocol](../../Experiments/VoiceCapture/Round5/REPORT.md)

The Round 5 trace locates the reported English omission around **20.56–25.76 s on the recording timeline**. It is about five seconds of audio, present in a standalone crop and absent in the corresponding multi-window decoder outputs before merging. Token order can also be corrupted at overlaps. The candidate uses pause-seeking independent windows and a bounded retry. It has a **temporary 120 s limit** after a residual six-word omission in one 300 s gain-stress source and its 48 kHz derivative. The long captures are laboratory stress tests. Spontaneous dictation, physical microphones and target-application delivery need their own validation. [Long-form reliability](../../Experiments/VoiceCapture/Round5/REPORT.md#reliability-follow-up-after-5c4e5ad)

## Dictate and direct distribution

The direct-distribution runtime runs unsandboxed in the main app with Hardened
Runtime and inserts in the main process; the former XPC insertion experiment is
not part of the delivery path. Capture, Keep, search and persistence remain
local. Network access is limited to the explicit Sparkle update check and the
sandboxed model downloader; there is no account, backend, telemetry or remote
inference. The speech model remains a separate `622.09 MiB` opt-in download.
(Historical provenance: earlier direct-distribution verification used `0.1.16`
build `31` from `521a740` before `v0.2.0` and `v0.2.1` were published.)

In a real ad-hoc build (0.1.16 build 30), Dictate inserted once and undid in one
step in TextEdit, Safari, Chrome, Zen and Cursor. TextEdit, Chrome and Cursor
preserved mid-text or selection insertion; TextEdit and Chrome handled a
280-UTF-16-unit accented/CJK/emoji sample exactly. Chrome multiline text fell
back to **Multiline text — copied** without posting Return. Switching from
TextEdit to Chrome during capture, or starting in Rasc and then focusing Chrome,
produced **Focus changed — copied** and inserted nothing into the new app. With
Secure Input enabled, the HUD reported **Secure field active** and neither
inserted nor copied. The DEBUG validation build replaced only the transcription
step with a fixed string; capture, focus guards, insertion and clipboard
fallback were production code. Slack, WhatsApp, VS Code, ChatGPT and the T3 Code
composer were not tested; Cursor covers the Electron path. The pass used an
ad-hoc signature, so a future Developer ID artifact needs its own Accessibility
and insertion check. [Insertion evidence](../archive/DICTATE-INSERTION-INVESTIGATION.md#direct-distribution-consolidation-2026-11-30)

## Refine

Refine runs on-device, on demand and per note. The review UI offers Suggested, Changes and Original. In the paired intent study, 17 of 84 baseline attempts answered or ran the prompt. The final guard and prompt surfaced none in 84 attempts, with one provider failure. Frozen-corpus objective passes were 82/135 before and 79/135 after, with separate denominators for language, literal and changed-output checks. Generated output can still change a detail or decline an edit. Example captions should identify whether the output comes from a historical provider probe or the final guarded path. [Refine study](../../Experiments/Refine/final-2026-11-27/REPORT.md)

## Publishing

Use only material on the example allowlist. Google FLEURS and CS-FLEURS have different terms. VoiceArena and CS-FLEURS belong in aggregate research reporting on the product site. Keep ZER, AMEND, WER, and latency in their respective methodologies. Carry the platform limitations with measurements and keep the user-test RC and the public download distinct.
