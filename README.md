<div align="center">
  <a href="https://rasc.app">
    <picture>
      <source media="(prefers-color-scheme: dark)" srcset="docs/images/hero-dark.gif">
      <img src="docs/images/hero-light.gif" width="100%" alt="A voice runs in as a line of ink, turns once around the Rasc mark and is written out as a sentence. Put it into words.">
    </picture>
  </a>

  <h1>Rasc</h1>

  <p>
    A small, native Mac app that types what you say, writes down your calls,<br>
    and holds what isn’t finished yet. All on your Mac, free and open source.
  </p>

  <p>
    <a href="https://github.com/rafaeltorresng/rasc/releases/latest"><strong>Download for Mac</strong></a> ·
    <a href="https://rasc.app">Website</a> ·
    <a href="https://rasc.app/guide/">Guide</a> ·
    <a href="CHANGELOG.md">Changelog</a> ·
    <a href="CONTRIBUTING.md">Contributing</a>
  </p>

  <p>
    <a href="https://github.com/rafaeltorresng/rasc/releases/latest"><img src="https://img.shields.io/github/v/release/rafaeltorresng/rasc?label=release&labelColor=292824&color=6b675e" alt="Latest release"></a>
    <img src="https://img.shields.io/badge/macOS-15%2B%20%C2%B7%20Apple%20silicon-6b675e?labelColor=292824" alt="macOS 15 or later on Apple silicon">
    <a href="https://github.com/rafaeltorresng/rasc/actions/workflows/ci.yml"><img src="https://img.shields.io/github/actions/workflow/status/rafaeltorresng/rasc/ci.yml?branch=main&label=tests&labelColor=292824" alt="Tests on main"></a>
    <a href="LICENSE"><img src="https://img.shields.io/github/license/rafaeltorresng/rasc?labelColor=292824&color=6b675e" alt="Apache License 2.0"></a>
  </p>
</div>

## Dictate

Tap `⌥`, speak, tap again. Your words are typed where your cursor is, in any app.

<img src="docs/images/dictate.jpg" width="100%" alt="The Dictate capsule showing the words as they are heard: “Yes, Thursday works. Tell Anaïs I’ll bring the prints”.">

- Tap to start and stop, or hold to talk. The words appear as you say them.
- 25 European languages, recognized without choosing one. You can add Japanese, Chinese, Hindi, Arabic and seven others.
- **Custom Words** spells your names and terms the way you do.
- Fillers such as “um” are removed. What you said is not rewritten.
- The speech model is small and runs on your Mac. In English it gets fewer words wrong than Google’s Gemini Transcribe and OpenAI’s GPT-Transcribe, which run in the cloud. [The numbers and how it was chosen](https://rasc.app/notes/speech-without-the-cloud/).
- If the text cannot be inserted, it waits on the clipboard or behind **Copy**.

## Meetings

When a call starts, Rasc asks whether to write it down. No bot joins, and no audio is saved.

<img src="docs/images/meeting.jpg" width="100%" alt="A saved meeting in Moments: each note written during the call, with the exact words said around it, and the notes in the margin.">

- Both sides of the call, live, with **You** and **Others** apart and room for your own notes.
- **Moments** shows each note you wrote with the exact words said around it.
- Search, correct, copy or export the transcript. There is no summary, only what was said.
- **Transcribe File…**, or a file dropped on Home, does the same for a recording or a video you already have.

## Scratchpad and Home

`⌥\` opens a blank page over whatever you are doing. `Esc` puts it away, already saved.

<table>
  <tr>
    <td width="50%"><img src="docs/images/scratchpad.jpg" alt="The Scratchpad with an unfinished note about a room for Sunday."></td>
    <td width="50%"><img src="docs/images/home.jpg" alt="Home with two kept thoughts above two recent ones."></td>
  </tr>
  <tr>
    <td valign="top"><strong>Scratchpad.</strong> Type it, or say it with <code>⌘\</code>. <code>⇧⌘K</code> keeps the thought and takes you back to your app.</td>
    <td valign="top"><strong>Home.</strong> Thoughts, dictations and meetings in one place, found by typing a few letters. No folders, no tags.</td>
  </tr>
</table>

## Refine

`⌘J` suggests small corrections with Apple’s on-device model. You see every change, and nothing is replaced until you accept it.

<img src="docs/images/refine.jpg" width="100%" alt="A Refine preview with three changes marked word by word, and the choice to use the original or accept the suggestion.">

## Clipboard History

Off until you turn it on in Settings. It keeps what you copy on this Mac, in a file apart from your notes, so you can search it, pin it and paste it back. Items that password managers mark as private are skipped, but some secrets may still be saved.

## Private by construction

- Speech, search and Refine run on your Mac. Notes live in a SQLite file that you can open, back up and export.
- Audio stays in memory and is never saved.
- No account, telemetry, analytics or crash reporting.
- The app uses the network for two things: checking for updates, and downloading the speech model when you ask for it.

Rasc does not encrypt the database itself. With FileVault on, it is encrypted with the rest of your disk. [Data and privacy](docs/DATA-AND-PRIVACY.md) has the paths, the permissions and what each one is for.

## Install

1. Download the DMG from the [latest release](https://github.com/rafaeltorresng/rasc/releases/latest). It is about 6 MB, signed and notarized by Apple.
2. Open it and drag **Rasc** to Applications.
3. Open Rasc. It lives in the menu bar and starts with a short setup.

Or with [Homebrew](https://github.com/rafaeltorresng/homebrew-tap):

```sh
brew tap rafaeltorresng/tap
brew trust rafaeltorresng/tap
brew install --cask rasc
```

Updates are offered in the app and installed only when you confirm. The [install guide](docs/INSTALL.md) covers checksums, updates and older builds.

| | Needs |
| --- | --- |
| **Rasc** | macOS 15 or later on Apple silicon |
| **Dictate, Voice to Scratchpad, Meetings** | A speech model of about 650 MB, downloaded once if you want voice. Dictate and Voice to Scratchpad also work with a light one of about 40 MB, which makes more mistakes. Dictations run up to 30 minutes, meetings up to 4 hours |
| **Refine** | macOS 26 or later with Apple Intelligence turned on |

## Shortcuts

| Action | Default |
| --- | --- |
| Dictate into the app you are using | `⌥` |
| Open or hide the Scratchpad | `⌥\` |
| Voice to Scratchpad | `⌘\` |
| Keep, and return to work | `⇧⌘K` |
| Refine | `⌘J` |
| Open Home | `⌘⌥\` |
| Quick Search | `⌘P` |
| Command Palette | `⌘K` |

The global shortcuts can be changed in Settings. Rasc also works with Shortcuts, Spotlight, the Services menu and `rasc://` links; see [integrations](docs/INTEGRATIONS.md).

## Build from source

You need Xcode 26.2 or later.

```sh
git clone https://github.com/rafaeltorresng/rasc.git
cd rasc
open Rasc.xcodeproj
```

Run the **Rasc** scheme. A debug build keeps its notes apart from the installed app’s. [Contributing](CONTRIBUTING.md) has the command-line build and the tests.

Rasc is written in Swift 6 with SwiftUI and AppKit. It stores notes with [GRDB](https://github.com/groue/GRDB.swift), recognizes speech with [Fluid Speech Pro](https://huggingface.co/FluidVoice-Labs/fluid-speech-pro-coreml) through [FluidAudio](https://github.com/altic-dev/FluidAudio), and updates with [Sparkle](https://sparkle-project.org). See the [documentation](docs/README.md) for the rest.

## Contributing

Bug reports, fixes and native Mac craft are welcome. Rasc stays small on purpose, so please [open an issue](https://github.com/rafaeltorresng/rasc/issues/new/choose) before building a feature. Report security problems [in private](SECURITY.md).

## License

[Apache License 2.0](LICENSE), with [third-party notices](docs/THIRD_PARTY_NOTICES.md). The Rasc name, icon and Twin Fish mark are [reserved](TRADEMARKS.md). The paintings behind the screenshots are in the public domain: [credits](docs/images/README.md).
