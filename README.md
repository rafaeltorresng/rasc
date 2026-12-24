<div align="center">
  <img src="Rasc/Resources/Assets.xcassets/AppIcon.appiconset/icon_128x128@2x.png" width="88" alt="Rasc app icon">
  <h1>Rasc</h1>
  <p><strong>A scratchpad for unfinished thoughts.</strong></p>
  <p>
    A native macOS app for the place before the note. Invoke it over your work, capture a thought by keyboard or local voice, optionally refine it on device, then keep it and move on.
  </p>
  <p>
    <a href="https://rasc.app">Website</a> ·
    <a href="https://github.com/rafaeltorresng/rasc/releases/tag/v0.4.0">Download v0.4.0</a> ·
    <a href="docs/DATA-AND-PRIVACY.md">Privacy</a> ·
    <a href="CHANGELOG.md">Changelog</a> ·
    <a href="CONTRIBUTING.md">Contributing</a>
  </p>
</div>

<p align="center">
  <img src="docs/images/rasc-demo.gif" width="720" alt="Rasc demo: typing thoughts into the Scratchpad over another app, then dictating a sentence straight into a message field">
</p>

---

## Why Rasc

Most notes apps ask you to organize before you even know what you think. Most voice tools run in the cloud or keep heavy models pinned in memory. Rasc stays small, local, and out of the way.

- **Instant scratchpad (`⌥\`):** Opens above any app (including fullscreen Spaces) and saves locally as you type. `Esc` hides it without discarding; `⇧⌘K` moves it into **Thoughts** and clears the slate.
- **100% local speech (`25 languages`):** Optional on-device voice capture (`Fluid Speech Pro` via Core ML) powers both **Voice to Scratchpad** and **Dictate** (inserts directly into the focused text field of any app, with non-destructive clipboard fallback). Tap to toggle or hold for push-to-talk, see live preview text in the HUD, pick your microphone, and add **Custom Words** in Settings. Up to 5 minutes per recording; the model is released on sleep and under memory pressure.
- **Meetings:** Rasc asks when a call starts, then writes down what you and the others say, on your Mac, with your own notes in the margin. No bot joins, no audio is saved, and there is no summary: a meeting is a transcript you can search, correct, copy and export, and **Moments** shows each note you wrote with the exact words said around it. See [Meetings](docs/meetings/MEETING.md).
- **Conservative on-device Refine (`⌘J`):** Optional editing powered by Apple's on-device Foundation Models, including one-off instructions in the Command Palette (`refine shorter`, `refine in English`). Proposals open in a word-level diff (**Suggested**, **Changes**, **Original**) and never overwrite your words without explicit approval.
- **Built to stay invisible:** `19 MB` in memory at rest, `15.86 MiB` app bundle (`6 MB` / `5.84 MiB` DMG), local SQLite storage. No account, no cloud sync, no telemetry.
- **Works with the rest of macOS:** Shortcuts and Spotlight actions (**New Thought**, **Open Scratchpad**, **Search Thoughts**, **Start Voice to Scratchpad**), `rasc://` links, and a **New Rasc Thought from Selection** Services item. Inbound and local only.
- **Deliberately scoped:** No folders, tags, chat UI, background agents, or workspace sprawl.

<p align="center">
  <img src="docs/images/scratchpad.png" width="480" alt="Rasc scratchpad in light mode">
</p>
<p align="center">
  <sub>Scratchpad in light mode (<code>620×370</code> default) with New, Refine, Keep, Search, Command Palette, and Home actions.</sub>
</p>

<p align="center">
  <img src="docs/images/refine-preview.png" width="480" alt="Rasc Refine preview showing word-level diff">
</p>
<p align="center">
  <sub>Optional on-device <strong>Refine</strong> preview with word-level diff (<code>Suggested</code>, <code>Changes</code>, <code>Original</code>).</sub>
</p>

<p align="center">
  <img src="docs/images/voice-hud.png" width="320" alt="Rasc local Voice Capture floating HUD in light mode">
</p>
<p align="center">
  <sub>Local <strong>Voice Capture</strong> HUD in light mode.</sub>
</p>

---

## Install

The latest published build is **[Rasc 0.4.0 (build 46)](https://github.com/rafaeltorresng/rasc/releases/tag/v0.4.0)** — Developer ID signed and Apple-notarized (`6 MB` / `5.84 MiB` Apple silicon DMG, Hardened Runtime without App Sandbox).

1. Download [`Rasc-0.4.0.dmg`](https://github.com/rafaeltorresng/rasc/releases/download/v0.4.0/Rasc-0.4.0.dmg) ([`.sha256`](https://github.com/rafaeltorresng/rasc/releases/download/v0.4.0/Rasc-0.4.0.dmg.sha256)).
2. Optionally verify it with `shasum -a 256 -c Rasc-0.4.0.dmg.sha256`, open the DMG, drag **Rasc** to Applications, and launch normally. macOS shows its standard first-launch confirmation for apps downloaded from the internet; choose **Open**. See the [install guide](docs/INSTALL-UNSIGNED.md).
3. Passive update checks run in the background via Sparkle and install only when you explicitly confirm.

### Requirements

macOS 15+ on Apple silicon · Refine needs macOS 26+ with Apple Intelligence.

| Capability | Requirement |
| --- | --- |
| **Core app** (Scratchpad, Keep, Home, Search, Export) | macOS 15 or later · Apple silicon |
| **Voice to Scratchpad & Dictate** (optional) | Same as the app · opt-in `~650 MB` (`622.09 MiB`) offline speech model · 5-minute cap per recording |
| **Meetings** (optional) | Same as Voice, plus macOS System Audio Recording permission · up to 4 hours |
| **Refine** (optional) | macOS 26 or later · compatible Mac with Apple Intelligence enabled |
| **Build from source** | Xcode 26.2 or later · Swift 6 · macOS 26 SDK |

---

## Workflow & Shortcuts

On first launch, choose **Start with Voice** or **Just notes** to run the short guided setup (or skip from a later step):

1. Press `⌥\` anywhere to open the Scratchpad and type a thought.
2. Press `Esc` to hide it; press `⌥\` again to pick up the same draft.
3. Press `⇧⌘K` to **Keep** the thought into Home and return straight to your previous app.
4. Press `⌘⌥\` to open **Home** (`Thoughts` and `Dictation History`) or `⌘P` for Quick Search.

| Action | Default shortcut |
| --- | --- |
| Invoke or hide Scratchpad | `⌥\` |
| New Scratch | `⌘N` |
| Refine thought or selected passage | `⌘J` |
| Cycle Refine diff (`Suggested` / `Changes` / `Original`) | `←` / `→` |
| Keep and return to work | `⇧⌘K` |
| Quick Search | `⌘P` |
| Command Palette | `⌘K` |
| Open Home | `⌘⌥\` |
| Hide Scratchpad | `Esc` |
| Voice to Scratchpad | `⌘\` *(customizable in Settings)* |
| Dictate into focused app | `⌥` *(single modifier tap, customizable in Settings)* |

Capture, autosave, Keep, Home, Search, and Voice work independently of Refine. Discard supports Undo while Rasc is running and intentionally has no Trash system.

---

## Privacy & Boundaries

- **Local storage:** Thoughts and dictation history are stored in a local SQLite database under Application Support (`Direct/` for Release builds, `Development/` for Debug). Rasc does not encrypt the database at rest; Discard hides a thought without securely erasing prior content. See [docs/DATA-AND-PRIVACY.md](docs/DATA-AND-PRIVACY.md) for storage paths and backup guidance.
- **Permissions & sandbox boundaries:** Direct-distribution and Debug builds use Hardened Runtime without App Sandbox so **Dictate** can insert text into the active app via macOS Accessibility. The optional `622.09 MiB` speech model is downloaded by a separate sandboxed helper (`VoiceModelDownloader.xpc`).
- **Network access:** Only Sparkle update checks and opt-in speech model downloads touch the network. No analytics, crash reporting, cloud inference, or account endpoints exist.
- **Explicit handoffs:** Copy, Share, and Markdown export (single thought, Kept, All, or Selected, preserving embedded images) only happen on your explicit action. Feedback opens a local email draft with app and OS version info.
- **Refine safety:** Refine sends a fresh on-device Foundation Models request per operation and checks revisions, language, and protected literals—but automated checks cannot guarantee preserved meaning, so always review the diff before accepting.

---

## Build & Test

Open `Rasc.xcodeproj`, select the shared **Rasc** scheme, and run. Swift packages are pinned in `Package.resolved`; `ThinkingOrbsKit` and `Sparkle` are vendored locally.

**RascMobile** is a separate iOS scheme in the same project. It is in development and is not released: there is no App Store, TestFlight, or downloadable iPhone build. Sync and voice are not implemented yet.

```sh
# Build
xcodebuild -project Rasc.xcodeproj -scheme Rasc -configuration Debug \
  -derivedDataPath .derivedData/Rasc CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= build

# Full test suite (close any running Rasc instance first so LaunchServices can launch RascTests)
xcodebuild -project Rasc.xcodeproj -scheme Rasc -configuration Debug \
  -derivedDataPath .derivedData/Rasc -destination 'platform=macOS' \
  CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= test
```

If LaunchServices cannot launch the UI test host (for example in headless environments), run the non-window domain suites directly:

```sh
python3 Scripts/test-domain.py
```

`test-domain.py` runs both `RascCoreTests` and the non-window `RascTests` suites. You can also run `RascCoreTests` standalone with `cd Packages/RascCore && swift test`.

`test-domain.py` excludes five native window suites and does not cover keyboard focus, VoiceOver, fullscreen Spaces, Stage Manager, or multi-display placement—use [docs/NATIVE-UI-VALIDATION.md](docs/NATIVE-UI-VALIDATION.md) for manual verification.

---

## Contributing & License

Start with [CONTRIBUTING.md](CONTRIBUTING.md) and the [documentation index](docs/README.md). Bug fixes, native macOS craft, accessibility, reliability, and conservative Refine improvements are welcome; features that turn Rasc into a foldered notes manager, chat client, or cloud sync service are out of scope.

- **Security & Conduct:** [SECURITY.md](SECURITY.md) · [CODE_OF_CONDUCT.md](CODE_OF_CONDUCT.md)
- **License:** [Apache License 2.0](LICENSE) (see [NOTICE](NOTICE) and [docs/THIRD_PARTY_NOTICES.md](docs/THIRD_PARTY_NOTICES.md)).
- **Trademarks:** The **Rasc** name, **Twin Fish** app icon, and brand assets are reserved under [TRADEMARKS.md](TRADEMARKS.md).
