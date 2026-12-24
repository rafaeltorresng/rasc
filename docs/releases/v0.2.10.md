# Rasc 0.2.10 (build 42)

Rasc is a tiny, local-first Mac scratchpad for unfinished thoughts: press `⌥\`, write or just say it, `Esc`, back to work. Free and open source.

**Requirements:** Apple silicon · macOS 15 or later (Voice and Dictate included; optional `~650 MB` local model, 5-minute cap) · Refine requires macOS 26+ with Apple Intelligence. Macs on macOS 14 stay on 0.2.8.

https://rasc.app

## What's new in 0.2.10

- **Developer vocabulary, on by default:** Voice to Scratchpad and Dictate now spell 115 programming terms the way you write them: PR, pull request, merge, branch, commit, deploy, rebase, ESLint, Prettier, Pydantic, regex, semver, FastAPI, monorepo, and the rest. On recorded Portuguese speech, terms came out right 85% of the time instead of 64%, and ordinary sentences were not changed ("o comitê aprovou" stays). Built-in terms need close spelling, so a sound-alike word stays, and verb forms and plurals ("deploya", "commitar", "pull requests") stay as spoken. A word you save in Custom Words wins. Runs on the Mac in under a millisecond.
- **Dictate fits the text to the cursor:** In the middle of a sentence, the first word is no longer capitalized ("Eu acho que devemos ir"), unless it is a name, an acronym, "I", or a product. Inserted before more text, it drops the closing period and adds the missing space. Fields that do not expose their text are unchanged, and the clipboard copy and Dictation History keep the transcript as heard.
- **Pauses no longer become "…":** A pause the recognizer wrote as "..." becomes a space, never a period. Ellipses in quotes, code, and paths stay.
- **Cleaner transcripts:** A stuttered function word keeps one copy ("o o problema" → "o problema", "the the bug" → "the bug"), and the Portuguese hesitations "ã" and "ãh" are removed. Deliberate repeats such as "o que que é", "no no" and "that that" stay.
- **Older than a week (Home):** Up to five Thoughts you never kept and that are older than seven days, oldest first, with Keep, Refine, and Discard. Hidden while searching and in Dictation History.

## Platform & signing

- **Platform:** Apple silicon (`arm64`), macOS 15.0 or later for Rasc, Voice to Scratchpad, and Dictate (opt-in `622.09 MiB` speech model); macOS 26 or later with Apple Intelligence for Refine.
- **Signing & notarization:** Developer ID signed, Apple-notarized and stapled (app and DMG container). Hardened Runtime without App Sandbox in the main app; the speech-model downloader (`VoiceModelDownloader.xpc`) is sandboxed. Built with `Scripts/release/build-signed-release.sh`. See the [install guide](https://github.com/rafaeltorresng/rasc/blob/main/docs/INSTALL-UNSIGNED.md).
- **Updates:** Sparkle checks `https://rasc.app/appcast.xml` passively in the background and installs only after you confirm.
- **Artifacts & checksums (`v0.2.10`, build `42`):**
  - `Rasc.app`: `18,693,942 B` (`17.83 MiB`)
  - `Rasc-0.2.10.dmg`: `6,214,913 B` (`5.93 MiB`)
  - SHA-256 (`Rasc-0.2.10.dmg.sha256`): `af8ebed3814c9216b287b968edaef079df75cb8c5eb9dc16dce19964c0bbb3a3`
  - Binary deltas: `Rasc42-41.delta` (2,167,938 B), `Rasc42-40.delta` (2,497,770 B), `Rasc42-39.delta` (2,500,594 B), `Rasc42-38.delta` (5,081,986 B), `Rasc42-37.delta` (5,100,282 B)

  Verify with `shasum -a 256 -c Rasc-0.2.10.dmg.sha256`.
- **Verification (this build):** `xcodebuild test` — 840 tests in 71 suites passed; `Scripts/test-domain.py` — 785 tests in 64 suites + `AppReliabilityScaleTests` passed; clean Release build; notarization `Accepted` for both the app and the DMG; `verify-release.sh` passed for both; `spctl` accepts the app (execute) and the DMG (open/install) as *Notarized Developer ID*; appcast Ed25519 signatures verified and tampered payload rejected; `sparkle:minimumSystemVersion` is `15.0`; all five binary deltas (`Rasc42-41`, `42-40`, `42-39`, `42-38`, `42-37`) apply cleanly and reproduce the 0.2.10 bundle byte-for-byte; the main binary targets macOS 15.0 with `FoundationModels` weak-linked.
- **Manual check status:** The developer vocabulary was measured on the maintainer's recorded Portuguese speech (Round 7); English and Spanish rest on synthetic voices. Dictate at the cursor is covered by unit tests; per-app behavior in Slack, Notes and browsers remains a manual post-release check.
