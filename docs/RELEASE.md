# Releasing Rasc

The scripts know the order and check their own work; each one's header says what it does. This page has what they cannot know. Publishing needs the maintainer's explicit yes, every time.

## Once per Mac

- A **Developer ID Application** certificate in the login keychain.
- The notary profile, typed at its prompts: `xcrun notarytool store-credentials "RASC_NOTARY"`. Never put a password on a command line, in a file or in shell history.
- The Sparkle key in the login keychain, account `rasc-sparkle`.

## Each release

1. On `release/v<version>`: raise `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION`, date the changelog section, and write `docs/releases/v<version>.md`, which becomes the body of the GitHub Release.
2. Record new database migrations: `python3 Scripts/check-rules.py --record-migrations`. From then on they never change.
3. Build. Run it from Terminal: a sandboxed shell cannot read the login keychain.

   ```sh
   RASC_SIGNING_IDENTITY="Developer ID Application: <name> (<team>)" Scripts/release/build-signed-release.sh
   ```

   If it stops after signing, fix the cause and add `--resume`.
4. `Scripts/release/publish.sh pr <version> <build>` opens the pull request. The maintainer merges it.
5. Copy `build/release/<version>/Rasc-<version>.dmg` to a Mac without Rasc, drag the app to Applications and open it from Finder. Do not publish before it opens: what is published stays.
6. `Scripts/release/publish.sh release <version> <build>` tags, publishes and downloads everything again to compare.
7. In `rasc-web`, a pull request with the new appcast, `src/content/facts.ts`, `index.html`, `infra/download-tracker/wrangler.toml` and the Releases page. Once merged, `scripts/deploy-site.sh --worker`, with Node from nvm: the one bundled in other apps cannot load its native modules.
8. The new version and checksum in the Homebrew tap and in `packaging/homebrew/rasc.rb`.

## What no script proves

- "Run from Xcode" says nothing about the download. Once the site is up, download the DMG with a browser and open the app, and update an older copy with **Check for Updates…**.
- Published files, tags and appcast entries are never replaced or renamed. A mistake is fixed by a new version.
- Never delete a release's files on GitHub: the next release builds its updates from the last six.

Before 0.2.5 releases were signed ad hoc. That path and its proof are in [Scripts/sparkle-proof](../Scripts/sparkle-proof/README.md).
