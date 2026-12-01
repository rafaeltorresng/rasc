# Changelog

All notable releases of Rasc are documented here and in `docs/RELEASE-NOTES-*.md`.

## [0.2.1] (build 33) — 2026-12-01

- Separated **Thoughts** from automatic **Dictation History** in Home (`Thoughts | Dictation History`, `⌘1` / `⌘2`), keeping **Thoughts** as the initial and primary view.
- Preserved `origin = .dictation` across **Keep** and **Unkeep** without duplication, moving kept dictations into **Thoughts** (`Kept`) and unkept ones back to **Dictation History**.
- Scoped Home Search to the active view and updated Quick Search (`⌘P`) so `Recent` shows only **Thoughts** while typed queries search globally across **Thoughts** and **Dictation History**.
- Fixed vertical alignment of the dictation icon and timestamp with the row actions button (`...`) in Home.
- Consolidated active product, privacy, installation, release, and `rasc-web` handoff documentation.
- Release notes: [docs/RELEASE-NOTES-v0.2.1.md](docs/RELEASE-NOTES-v0.2.1.md)

## [0.2.0] (build 32) — 2026-12-01

- Direct-distribution **Dictate** consolidation (unsandboxed main app with Hardened Runtime, in-process Accessibility insertion, sandboxed `VoiceModelDownloader.xpc`).
- Long-form **Voice Capture** reliability (pause-seeking independent windows, bounded retry, streaming `15 s` chunked `16 kHz` resampling, `120 s` cap).
- **Refine** intent-preservation guards and SQLite `v10 → v11` durability.
- Release notes: [docs/RELEASE-NOTES-v0.2.0.md](docs/RELEASE-NOTES-v0.2.0.md)

## Earlier releases

- [v0.1.16](docs/RELEASE-NOTES-v0.1.15.md) (build 22, 2026-11-25) — see [GitHub Releases](https://github.com/rafaeltorresng/rasc/releases)
- [v0.1.15](docs/RELEASE-NOTES-v0.1.15.md) (build 21, 2026-11-24)
- [v0.1.14](docs/RELEASE-NOTES-v0.1.14.md) · [v0.1.13](docs/RELEASE-NOTES-v0.1.13.md) · [v0.1.12](docs/RELEASE-NOTES-v0.1.12.md) · [v0.1.11](docs/RELEASE-NOTES-v0.1.11.md) · [v0.1.10](docs/RELEASE-NOTES-v0.1.10.md) · [v0.1.9](docs/RELEASE-NOTES-v0.1.9.md) · [v0.1.8](docs/RELEASE-NOTES-v0.1.8.md) · [v0.1.7](docs/RELEASE-NOTES-v0.1.7.md) · [v0.1.6](docs/RELEASE-NOTES-v0.1.6.md) · [v0.1.5](docs/RELEASE-NOTES-v0.1.5.md) · [v0.1.4](docs/RELEASE-NOTES-v0.1.4.md) · [v0.1.3](docs/RELEASE-NOTES-v0.1.3.md) · [v0.1.2](docs/RELEASE-NOTES-v0.1.2.md) · [v0.1.1](docs/RELEASE-NOTES-v0.1.1.md) · [v0.1](docs/RELEASE-NOTES-v0.1.md)
