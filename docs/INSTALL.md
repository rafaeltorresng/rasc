# Installing Rasc

Rasc needs macOS 15 or later on a Mac with Apple silicon. Every release since 0.2.5 is signed
with a Developer ID and notarized by Apple.

## Install

1. Download the DMG from the [latest release](https://github.com/rafaeltorresng/rasc/releases/latest).
2. Open it and drag **Rasc** to Applications.
3. Open Rasc. The first time, macOS asks to confirm an app downloaded from the internet; choose **Open**.

Rasc lives in the menu bar. Press `⌥\` to open the Scratchpad.

Voice is optional. If you choose it, Rasc downloads a speech model of about 650 MB once and then
works offline. A light one of about 40 MB, which makes more mistakes, can be used in its place or
while that download runs. Refine needs macOS 26 or later with Apple Intelligence turned on.

## Verify the download

Optional. Download the `.sha256` file from the same release into the same folder, then run:

```sh
shasum -a 256 -c Rasc-*.dmg.sha256
```

It should report `OK`. If it does not, download both files again.

## Permissions

macOS asks for each one when you first use what needs it.

| Permission | Used for |
| --- | --- |
| Microphone | Dictate, Voice to Scratchpad and your side of a meeting |
| Accessibility | Typing a dictation into another app, and single-key shortcuts such as `⌥` |
| System Audio Recording | The other side of a meeting |

[Data and privacy](DATA-AND-PRIVACY.md) explains what Rasc does with each.

## Update

Rasc checks for updates in the background and installs one only after you confirm. You can also
choose **Check for Updates…** in the menu.

To update by hand, quit Rasc and drag the new version over the old one in Applications. Notes,
settings and shortcuts stay.

## Remove

Quit Rasc and move it to the Trash. Your notes stay in
`~/Library/Application Support/Rasc/Direct/`. Deleting that folder deletes them for good, so
export or back up first if you may want them.

## Older builds

- **macOS 14:** [0.2.8](https://github.com/rafaeltorresng/rasc/releases/tag/v0.2.8) is the last version that opens on it.
- **From 0.1.x:** versions from 0.2.0 on keep notes in a different place and do not import the old
  ones. In the old version, choose **Settings → General → Back Up Database…**, or copy the data folder, before you
  switch. The old notes are left where they are.
- **0.2.4 and earlier** were not notarized, and macOS may refuse to open them. Install the latest
  release instead. If you need an old one, check its `.sha256` and follow
  [Apple's guidance](https://support.apple.com/guide/mac-help/open-a-mac-app-from-an-unidentified-developer-mh40616/mac).
  Do not turn Gatekeeper off.

To build Rasc yourself, see [Contributing](../CONTRIBUTING.md#build).
