# Rasc

Native macOS scratchpad for unfinished thoughts. The core loop is **capture → refine if needed → back to work**. Optimize for speed, trust, simplicity, and low cognitive overhead.

Start with [current product](docs/CURRENT-PRODUCT.md), [Voice Capture and Dictate](docs/VOICE-CAPTURE.md), [design system](docs/DESIGN-SYSTEM.md), [brand](docs/BRAND.md), [data and privacy](docs/DATA-AND-PRIVACY.md), [native validation](docs/NATIVE-UI-VALIDATION.md), and the [release runbook](docs/RELEASE.md). Historical [product thesis](docs/archive/Product.md), [architecture](docs/archive/ARCHITECTURE.md), [Refine design](docs/archive/REFINE-V2.md) and [reliability evidence](docs/archive/REFINE-RELIABILITY.md) are indexed in [docs](docs/README.md); historical documents are context, not proof of current behavior.

## Product invariants

* Capture must feel instant and remain useful without AI.
* Notes are local-first and must never depend on a backend to open, edit, search, or persist.
* Never silently send note content or audio off-device. The app has no telemetry, analytics, or crash reporting; network access is limited to Sparkle update checks and the opt-in speech-model download. External AI requires explicit user opt-in.
* Refine is explicit, stateless, conservative, and reversible. Preserve meaning, uncertainty, names, numbers, dates, and technical identifiers.
* Never destroy the original note before the user accepts a refinement.
* Do not add folders, tags, agents, chat, sync, semantic search, task management, collaboration, or other product scope unless explicitly requested.
* Approved scope: Clipboard History, off by default, local, separate from notes.
* Prefer removing choices over adding configuration.

## Platform floors

* Apple silicon only. Supported: macOS 15 for the app, Voice to Scratchpad and Dictate; Refine: macOS 26 with Apple Intelligence. `MACOSX_DEPLOYMENT_TARGET` is `15.0` from 0.2.9 (0.2.8 was the last build that launched on macOS 14); the 0.2.9 appcast item must carry `sparkle:minimumSystemVersion` 15.0.
* Gate newer APIs with `#available` / `@available`; never raise the deployment target or a feature floor without explicit justification. `FoundationModels` must stay weak-linked and behind macOS 26 checks so the app launches on 15.
* When a feature is unavailable, say why in plain language (OS version, Apple Intelligence off or preparing, ineligible Mac, unsupported language) and keep Capture, Keep, Home, and Search working.

## Voice and Dictate

* Speech recognition runs on-device (FluidAudio / Core ML). The speech model is an explicit opt-in download handled by the sandboxed `VoiceModelDownloader.xpc`; the app ships without it.
* Open the microphone only while recording. Re-check microphone and Accessibility authorization on each explicit start.
* A meeting hears the microphone and this Mac's audio only between an explicit start and Pause or Stop. Call detection reads which app uses the microphone, never audio, window titles or addresses. A meeting is a transcript with the person's own notes: no summary and no guessed speaker names.
* Dictate inserts into the field focused when the transcript is ready (not a target captured when recording began), never activates another app, refuses Secure Input fields, and falls back to the clipboard so the transcript is never lost. That copy may replace what was there before recording; anything copied while recording is left alone and the capsule offers **Copy** instead.
* Release the model under memory pressure and on sleep; idle cost matters as much as latency.

## Engineering

* Use Swift 6 and modern Swift concurrency. Prefer `async/await`; never block the main thread with I/O or model work.
* Use SwiftUI for presentation and AppKit where native macOS behavior requires it, especially `NSPanel`, focus, Spaces, fullscreen, and menu-bar integration.
* Prefer Apple frameworks. Add third-party dependencies only when they remove meaningful complexity; do not add one without justification. Current dependencies: GRDB, KeyboardShortcuts, FluidAudio, Sparkle (vendored), and ThinkingOrbsKit (vendored).
* Keep architecture simple. Do not introduce speculative abstractions, broad refactors, or infrastructure for hypothetical future requirements.
* Follow existing patterns before creating new ones. Make the smallest maintainable change that solves the task.
* GRDB/SQLite is the source of truth for notes (`~/Library/Application Support/Rasc/Direct/` for Release, `Development/` for Debug). Migrations must preserve user data; never reset or delete the database as error recovery.
* Store secrets in Keychain. Never put credentials, note content, transcripts, or clipboard contents in logs, UserDefaults, diagnostics, fixtures, or source control.
* Refine uses Apple Foundation Models on-device when available. There is no current cloud fallback; any external AI requires explicit user opt-in. Capture, Keep, and retrieval must not depend on Refine.
* Keep each Refine isolated from previous notes; never share conversational model context across notes.

## UI

* Keep Rasc native, keyboard-first, low-chrome, and content-first.
* Follow the design system: keep the writing surface solid, use neutral focus and selection, and reserve copper for Keep and Kept. Materials such as Liquid Glass on macOS 26 are progressive enhancement; preserve readability and fall back on older macOS.
* Do not add UI, settings, or interactions merely because they are easy to implement.
* Respect standard macOS behavior unless a documented product requirement intentionally differs.
* Use the product's names consistently: Scratchpad, Keep/Kept, Thoughts, Home, Quick Search, Command Palette, Refine, Voice to Scratchpad, Dictate, Dictation History, Meetings, Settings.

## Workflow

* Inspect the relevant code and docs before changing architecture or behavior.
* Keep changes scoped to the requested task; do not opportunistically add features or rewrite unrelated code.
* Do not change product invariants, persistence strategy, privacy boundaries, platform floors, or dependencies without explicit justification.
* Do not commit, push, or modify unrelated files unless requested.
* Work on a branch and land changes on `main` through a pull request; never push directly to `main`. Use Conventional Commits (`feat(scope): …`, `fix`, `docs`, `test`, `chore(release)`, …) and do not add `Co-Authored-By` or other attribution trailers.
* When behavior visible to users changes, update the affected current docs (`README.md`, `docs/CURRENT-PRODUCT.md`, `CHANGELOG.md`) in the same change. Public website copy lives in the separate `rasc-web` repository (`src/content/facts.ts`) and must stay consistent.

## Validation

* Build and run the relevant tests with the shared Rasc scheme; commands are in [CONTRIBUTING](CONTRIBUTING.md). Quit any running Rasc before the full `xcodebuild … test` run; `python3 Scripts/test-domain.py` covers the non-window suites. Report failures instead of hiding them.
* Tests run against isolated storage and defaults; never point a test, fixture, or screenshot at personal Rasc data.
* Add or update tests for meaningful domain, persistence, search, Voice, or Refine behavior. Async tests should poll for a state with a generous deadline rather than rely on short fixed timings.
* Treat data loss, silent off-device transmission, stale Refine results, and broken autosave as release blockers.
* Window behavior involving focus, Spaces, fullscreen, Stage Manager, or multiple monitors requires manual macOS verification; never claim it was verified if it was not. The same applies to behavior on an OS version you did not run.

## Releases

* Follow [RELEASE.md](docs/RELEASE.md): `Scripts/release/build-signed-release.sh` builds the Developer ID signed, notarized, stapled DMG and Sparkle deltas; `Scripts/release/publish.sh` opens the release PR and, after the maintainer merges it, tags and creates the GitHub Release.
* Never publish (tag, GitHub Release, appcast, website, Worker) without the maintainer's explicit approval. Never modify or replace published artifacts or existing appcast entries.
