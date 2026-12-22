# Documentation

Start with the [repository README](../README.md) and [current product](CURRENT-PRODUCT.md).
The current guides below describe the source on `main` or an explicitly named release; installation and release notes describe
the published **v0.2.10, build 42** artifact; earlier releases remain in the archive.
Historical snapshots below are reference only; they are not proof of current
behavior.

## Current guides

| Guide | Purpose |
| --- | --- |
| [Current product](CURRENT-PRODUCT.md) | Implemented behavior, known limitations, and scope boundaries |
| [Voice Capture and Dictate](VOICE-CAPTURE.md) | Opt-in speech model, Dictate insertion, permissions, and validation |
| [Meeting](meetings/MEETING.md) | In development, Debug builds only: live transcript of a call, call detection, accuracy against Dictate |
| [Notch surface](meetings/NOTCH-SURFACE.md) | The recorder and meeting capsule beside the notch, or under the menu bar |
| [Design system](DESIGN-SYSTEM.md) and [Brand](BRAND.md) | Current visual roles, symbol and asset exports |
| [Native validation](NATIVE-UI-VALIDATION.md) | Manual platform and accessibility checks |
| [Install release](INSTALL-UNSIGNED.md) | Notarized DMG install, optional checksum, updates, storage transition, and historical unnotarized builds |
| [Changelog](../CHANGELOG.md) | Release index from v0.1 through v0.2.10 |
| [Release notes (v0.2.10)](RELEASE-NOTES-v0.2.10.md) | Latest release notes and GitHub Release body |
| [Release](RELEASE.md) | Versioning, packaging, Developer ID signing, notarization and publishing |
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
checklist; current publication follows [RELEASE.md](RELEASE.md)
(`build-signed-release.sh`). [SPARKLE-RELEASE.md](SPARKLE-RELEASE.md) is the historical
ad-hoc updater runbook (0.2.4 and earlier). Earlier release notes (v0.2.2, v0.2.1,
v0.2.0, v0.1.15 and before) are kept in `docs/RELEASE-NOTES-*.md`. Release notes before v0.1.11, [SPARKLE-UPDATES.md](SPARKLE-UPDATES.md)
and [SPARKLE-LLC.md](SPARKLE-LLC.md) record past milestones, proofs and acceptance.

[Evals](../Evals/README.md) and Scripts include historical research and engineering
experiments. Generated output is not a current performance claim. Preserve the
history, but distinguish it from current acceptance evidence.
