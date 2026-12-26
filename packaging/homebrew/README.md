# Homebrew cask

`rasc.rb` is a Homebrew cask for Rasc. It installs the published, notarized DMG
from the GitHub Release; Sparkle keeps the app updated afterwards
(`auto_updates true`), so `brew upgrade` skips it.

**Where it can live.** `brew audit --new` currently rejects it for
[Homebrew/homebrew-cask](https://github.com/Homebrew/homebrew-cask) only because
the repository is below Homebrew's notability bar (30 forks, 30 watchers or 75
stars). Every other check passes (download, checksum, livecheck, style). Until
then it ships from our own tap,
[rafaeltorresng/homebrew-tap](https://github.com/rafaeltorresng/homebrew-tap):

```sh
brew tap rafaeltorresng/tap
brew trust rafaeltorresng/tap
brew install --cask rasc
```

Homebrew 7 loads a cask from another tap only after `brew trust`.

## Check locally

`brew style`, `brew audit` and `brew livecheck` need the cask in a tap. Use a
throwaway local tap and remove it afterwards:

```sh
brew tap-new --no-git local/rasc-test
cp packaging/homebrew/rasc.rb "$(brew --repository)/Library/Taps/local/homebrew-rasc-test/Casks/"
brew trust local/rasc-test
brew style --cask local/rasc-test/rasc
brew audit --online --cask local/rasc-test/rasc
brew livecheck --cask local/rasc-test/rasc
brew untap local/rasc-test
```

Do not `brew install` it on a Mac that already runs Rasc: it would replace the
installed app.

## On each release

Update `version` and `sha256` (from `Rasc-<version>.dmg.sha256`) after the
GitHub Release exists, here and in `Casks/rasc.rb` of the tap. Once the cask is in homebrew-cask, its autobump bot
follows the Sparkle appcast and this file becomes a reference only.

`zap` leaves `~/Library/Application Support/Rasc` alone on purpose: it holds
the notes database.
