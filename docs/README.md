# Documentation

Start with the [repository README](../README.md) and [current product](CURRENT-PRODUCT.md).
The current guides below describe the source on `main` or an explicitly named release; installation and release notes describe
the published **v0.2.7, build 39** artifact; earlier releases remain in the archive.
Historical snapshots below are reference only; they are not proof of current
behavior.

## Current guides

| Guide | Purpose |
| --- | --- |
| [Current product](CURRENT-PRODUCT.md) | Implemented behavior, known limitations, and scope boundaries |
| [Voice Capture and Dictate](VOICE-CAPTURE.md) | Opt-in speech model, Dictate insertion, permissions, and validation |
| [Design system](DESIGN-SYSTEM.md) and [Brand](BRAND.md) | Current visual roles, symbol and asset exports |
| [Native validation](NATIVE-UI-VALIDATION.md) | Manual platform and accessibility checks |
| [Install release](INSTALL-UNSIGNED.md) | Notarized DMG install, optional checksum, updates, storage transition, and historical unnotarized builds |
| [Changelog](../CHANGELOG.md) | Release index from v0.1 through v0.2.7 |
| [Release notes (v0.2.8)](RELEASE-NOTES-v0.2.8.md) | Latest release notes and GitHub Release body |
| [Release notes (v0.2.2)](RELEASE-NOTES-v0.2.2.md) | Published v0.2.2 changes, provenance, and updates |
| [Previous release notes (v0.2.1)](RELEASE-NOTES-v0.2.1.md) | Archived v0.2.1 changes and provenance |
| [Previous release notes (v0.2.0)](RELEASE-NOTES-v0.2.0.md) | Archived v0.2.0 changes and provenance |
| [Previous release notes (v0.1.15)](RELEASE-NOTES-v0.1.15.md) | Archived v0.1.15 changes and provenance |
| [Release](RELEASE.md) | Versioning, packaging, Developer ID signing and notarization |
| [Sparkle release](SPARKLE-RELEASE.md) | Ad-hoc updater build and publication runbook |
| [Data and privacy](DATA-AND-PRIVACY.md) | Storage, export, retention and safe manual backups |
| [Evidence handoff](evidence/HANDOFF.md) | Factual product and evidence handoff for `rasc-web` |
| [Local assistant feasibility](LOCAL-MCP-FEASIBILITY.md) | Results of the isolated Swift stdio and local IPC spike |
| [Third-party notices](THIRD_PARTY_NOTICES.md) | Dependency licenses/provenance |
| [Contributing](../CONTRIBUTING.md) | Development and review |

## Historical material

[Release readiness](../RELEASE_READINESS.md) records an earlier beta, not current distribution requirements.

[Product.md](Product.md) preserves the original product thesis. PRD, UX-Spec,
ARCHITECTURE, HOME-SPEC, ONBOARDING-SPEC, PRODUCT-STATE and RASC-CONTEXT contain
specification or milestone snapshots. They are reference material, not proof that
all described behavior is current or shipped. Earlier private-beta access/pricing,
old shortcut choices and Breathing Orb recommendations do not govern this revision.

THOUGHT-COMPLETION and its test checklist explain the lifecycle's original design.
APP-RELIABILITY and the Refine milestone documents record past validation; see [#48](https://github.com/rafaeltorresng/rasc/issues/48) for the active reliability track. PRIVATE-BETA,
BETA-1-RELEASE-NOTES and RC-MANUAL-TEST describe earlier distribution work; do not
reuse their acceptance records for a new artifact.

[PUBLISH-0.1.md](PUBLISH-0.1.md) documents the original v0.1.0 first-publication
checklist; current publication follows [SPARKLE-RELEASE.md](SPARKLE-RELEASE.md) and
[RELEASE.md](RELEASE.md). Release notes before v0.1.11, [SPARKLE-UPDATES.md](SPARKLE-UPDATES.md)
and [SPARKLE-LLC.md](SPARKLE-LLC.md) record past milestones, proofs and acceptance.

[Evals](../Evals/README.md) and Scripts include historical research and engineering
experiments. Generated output is not a current performance claim. Preserve the
history, but distinguish it from current acceptance evidence.
