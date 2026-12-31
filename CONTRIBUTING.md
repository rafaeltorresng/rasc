# Contributing to Rasc

Thank you for helping. Rasc is small on purpose: say it, hear it, hold it, find it, and get back to work.

**Welcome:** bug fixes, reliability, accessibility, native Mac craft, performance, clearer words.

**Out of scope:** folders, tags, chat, agents, sync, accounts, summaries, and anything that sends
notes or audio off the Mac. Please [open an issue](https://github.com/rafaeltorresng/rasc/issues/new/choose)
before you build a feature.

## Build

You need Xcode 26.2 or later on Apple silicon. Open `Rasc.xcodeproj` and run the **Rasc** scheme, or:

```sh
xcodebuild -project Rasc.xcodeproj -scheme Rasc -configuration Debug \
  -derivedDataPath .derivedData/Rasc CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= build
```

Packages are pinned in `Package.resolved`; Sparkle is in `Vendor`. Debug builds
keep their notes in `~/Library/Application Support/Rasc/Development/`, apart from the installed app's.

The **RascMobile** scheme is an iPhone app in development. It is not released.

## Test

Run the build above once first: the tests use the packages it downloads.

```sh
# Seconds: privacy, dependencies, migrations, links, translations
python3 Scripts/check-rules.py && python3 Scripts/l10n/check.py
```

```sh
# Those, and everything without a window: persistence, search, voice, meetings, Refine
python3 Scripts/test-domain.py
```

```sh
# Finding and offering an update, with the real Sparkle and a local feed
python3 Scripts/test-updates/run.py
```

```sh
# The full suite. Quit any running Rasc first
xcodebuild -project Rasc.xcodeproj -scheme Rasc -configuration Debug \
  -derivedDataPath .derivedData/Rasc -destination 'platform=macOS' \
  CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= test
```

Focus, VoiceOver, full-screen Spaces, Stage Manager and several displays need a person at a Mac:
see [what a person has to check](docs/NATIVE-UI-VALIDATION.md).

## Where things are

| | |
| --- | --- |
| `Rasc` | The app: `Features`, `Platform` (panels, shortcuts, insertion), `UI` |
| `Packages/RascCore` | Notes, search and persistence, shared with the iPhone app |
| `VoiceModelDownloader` | The sandboxed helper that downloads the speech models |
| `VoiceLanguageReader` | The sandboxed helper, without network, that runs the light speech model |
| `RascTests` | App tests |
| `docs` | [Install, privacy, translations, releases](docs/README.md) |
| `Evals`, `Experiments` | Research and measurements, kept for the record |

[AGENTS.md](AGENTS.md) has the product and engineering rules, for people and coding agents alike.

## Send a change

1. Branch from `main` and keep the change to one thing.
2. Add a test when notes, search, voice, meetings or Refine behave differently.
3. If people will notice the change, add a line to the [changelog](CHANGELOG.md).
4. Use [Conventional Commits](https://www.conventionalcommits.org), such as `fix(voice): …`.
5. In the pull request, say what was wrong, what happens now and how you checked it. Include
   before and after images for visual changes, and say what you could not check.

Two rules have no exceptions:

- **Never lose a note.** Do not reset the database to recover from an error, and do not replace
  text before the person accepts it.
- **Never record what people write or say.** No notes, transcripts, clipboard contents or
  credentials in logs, tests, images or issues. Invent the examples.

There is no CLA. Contributions are under the [Apache License 2.0](LICENSE), and everyone follows the
[code of conduct](CODE_OF_CONDUCT.md). Report security problems [in private](SECURITY.md).
