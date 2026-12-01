# Rasc evidence handoff for rasc-web

Rasc is a native macOS scratchpad for unfinished thoughts. Capture, Keep, Home search and Markdown export work with local SQLite. Voice Capture and Dictate use a separate, opt-in speech pack. Refine uses Apple Foundation Models when available and lets the author review a suggested edit before accepting it.

The published artifact in this evidence set is **v0.2.0 build 32** ([GitHub Release v0.2.0](https://github.com/rafaeltorresng/rasc/releases/tag/v0.2.0), commit `570cb64`, `Rasc-0.2.0-updater.dmg` `13,849,493 B`, SHA-256 `2c94156c51f809e175f451461e825763965170b3dfc7e4ac3b5be78b13dc98ac`, `Rasc.app` `46,953,671 B`, direct-distribution Hardened Runtime without App Sandbox, `Rasc32-17..22.delta` + verified staging `appcast.xml` in `build/updater-rc/feed-v0.2.0-prep/appcast.xml`). Prior artifacts remain retained for provenance: **v0.1.16 build 22** (`30c5c14`), **v0.1.15 build 21**, **0.1.16 build 25**, and **0.1.16 build 31** (`521a740`, DMG `13,850,125 B`, SHA-256 `5a51f6e64e76a1d61a6b929d295ece82639d3ebb75432c3b408f2ebf119cce74`). Source, test harness, DMG and device results carry separate provenance. [Candidate identity](../RELEASE.md#published-release)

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

The direct-distribution candidate runs unsandboxed in the main app with Hardened
Runtime and inserts in the main process; the former XPC insertion experiment is
not part of the delivery path. Capture, Keep, search and persistence remain
local. Network access is limited to the explicit Sparkle update check and the
sandboxed model downloader; there is no account, backend, telemetry or remote
inference. The retained candidate is **0.1.16 build 31** from `521a740`: ad-hoc
signed, unnotarized, arm64, no App Sandbox, no network entitlement on the main
app, and a `cdhash`-pinned Library Load Constraint for Sparkle. The DMG is
`13,850,125 B` (SHA-256 `5a51f6e64e76a1d61a6b929d295ece82639d3ebb75432c3b408f2ebf119cce74`)
and the app bundle is `46,961,277 B`; the speech model remains a separate
622 MiB download. The candidate has not been published and the production
appcast is unchanged.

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
and insertion check. [Insertion evidence](../DICTATE-INSERTION-INVESTIGATION.md#direct-distribution-consolidation-2026-11-30)

## Refine

Refine runs on-device, on demand and per note. The review UI offers Suggested, Changes and Original. In the paired intent study, 17 of 84 baseline attempts answered or ran the prompt. The final guard and prompt surfaced none in 84 attempts, with one provider failure. Frozen-corpus objective passes were 82/135 before and 79/135 after, with separate denominators for language, literal and changed-output checks. Generated output can still change a detail or decline an edit. Example captions should identify whether the output comes from a historical provider probe or the final guarded path. [Refine study](../../Experiments/Refine/final-2026-11-27/REPORT.md)

## Publishing

Use only material on the example allowlist. Google FLEURS and CS-FLEURS have different terms. VoiceArena and CS-FLEURS belong in aggregate research reporting on the product site. Keep ZER, AMEND, WER, and latency in their respective methodologies. Carry the platform limitations with measurements and keep the user-test RC and the public download distinct.
