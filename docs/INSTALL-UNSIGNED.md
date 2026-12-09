# Installing Rasc

Rasc is distributed as a **Developer ID signed, Apple-notarized DMG** for Apple
silicon Macs. Releases since **v0.2.5** are notarized and stapled, so macOS opens
them like any other app downloaded from the internet. The app is built from this
open-source project.

> This file keeps its historical name (`INSTALL-UNSIGNED.md`) because older release
> notes and external pages link to it. It now describes the current notarized install.

## Before you start

- **App:** the latest release is **v0.2.8, build 40** (`Rasc-0.2.8.dmg`), Apple silicon,
  Developer ID signed and notarized, Hardened Runtime without App Sandbox.
- **Requirements:** Core macOS 14+ · Voice to Scratchpad and Dictate macOS 15+
  (optional `~650 MB` / `622.09 MiB` local speech model, 5-minute cap per recording) ·
  Refine macOS 26+ (compatible Mac with Apple Intelligence enabled). Apple silicon only.
  Capture, Keep, Home and Search work without Voice or Refine.
- **Building from source:** requires Xcode 26.2 or later, Swift 6 and the macOS 26
  SDK. See [Build and test](../README.md#build--test).

## Install the published DMG

1. Download `Rasc-0.2.8.dmg` from the
   [official v0.2.8 release](https://github.com/rafaeltorresng/rasc/releases/tag/v0.2.8).
2. *(Optional)* Verify the checksum. Download `Rasc-0.2.8.dmg.sha256` into the same
   folder, then run:

   ```sh
   shasum -a 256 -c Rasc-0.2.8.dmg.sha256
   ```

   The command should report `Rasc-0.2.8.dmg: OK`. Download both files again if it
   does not match.

3. Open the DMG and drag **Rasc** to Applications.
4. Open **Rasc** from Applications. On first launch macOS shows its standard
   confirmation that Rasc was downloaded from the internet; choose **Open**.
5. Rasc lives in the menu bar. Press `⌥\` to open the Scratchpad.

## Updates

Rasc checks for updates passively in the background through Sparkle
(`https://rasc.app/appcast.xml`) and installs an update only after you confirm it.
Nothing downloads or installs silently. You can also choose **Check for Updates…**.

To replace a build by hand, quit Rasc, drag the new **Rasc** to Applications when
Finder offers to replace it, and reopen. Preferences and shortcuts are preserved, and
direct-distribution builds (`0.2.0`+) keep notes in
`~/Library/Application Support/Rasc/Direct/Rasc.sqlite`.

> **Upgrading from an older App Sandboxed build (`0.1.x`):** Direct-distribution
> builds (`0.2.0` and later) run without App Sandbox and use
> `~/Library/Application Support/Rasc/Direct/Rasc.sqlite`. Existing sandboxed
> container stores (`~/Library/Containers/com.rafaeltorres.rasc/...`) are left
> untouched and are **not** imported automatically; use **Settings → General →
> Back Up Database…** or copy your data folder before switching. See
> [Data and privacy](DATA-AND-PRIVACY.md).

## Build from source

If you prefer to build the app yourself, use Xcode 26.2 or later:

```sh
git clone https://github.com/rafaeltorresng/rasc.git
cd rasc
open Rasc.xcodeproj
```

Run the **Rasc** scheme (Debug is fine for personal use). See
[Build and test](../README.md#build--test) for command-line builds and tests.
Debug builds and the packaged app use separate note stores; see
[Data and privacy](DATA-AND-PRIVACY.md) before switching between them.

## Privacy

Rasc does not require an account. Notes stay on your Mac. See [Data and privacy](DATA-AND-PRIVACY.md).

## Historical: unnotarized builds before 0.2.5

Releases up to and including **v0.2.4** were **ad-hoc signed** (Hardened Runtime,
and for updater builds `cdhash`-pinned Library Load Constraints) and **not
notarized**. They remain on the
[GitHub Releases](https://github.com/rafaeltorresng/rasc/releases) page for
provenance, but install the latest notarized release instead.

If you do open one of those older builds, Finder may say the developer cannot be
verified. Verify its published `.sha256` first, then either right-click (or
Control-click) **Rasc** in Applications → **Open**, or use **System Settings →
Privacy & Security → Open Anyway** (shown only after macOS has blocked an attempt
to open it). The v0.1.5 release and the v0.1.6 pre-release have no updater. See
[Apple's guidance on opening an app from an unidentified developer](https://support.apple.com/guide/mac-help/open-a-mac-app-from-an-unidentified-developer-mh40616/mac).

Do not disable Gatekeeper globally or use third-party tools to open unknown binaries.
