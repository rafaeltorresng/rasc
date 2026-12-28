cask "rasc" do
  version "0.4.4"
  sha256 "aaa1287a562f5ea285661a53cb62b9dfa25cffba55456ae7fee9ec941c424bf7"

  url "https://github.com/rafaeltorresng/rasc/releases/download/v#{version}/Rasc-#{version}.dmg"
  name "Rasc"
  desc "Dictation, call transcripts and unfinished thoughts"
  homepage "https://rasc.app/"

  livecheck do
    url "https://rasc.app/appcast.xml"
    strategy :sparkle, &:short_version
  end

  auto_updates true
  depends_on arch: :arm64
  depends_on macos: :sequoia

  app "Rasc.app"

  # Notes live in ~/Library/Application Support/Rasc. They are deliberately left
  # out of zap so an uninstall can never delete a user's thoughts.
  zap trash: [
    "~/Library/Caches/com.rafaeltorres.rasc",
    "~/Library/HTTPStorages/com.rafaeltorres.rasc",
    "~/Library/Preferences/com.rafaeltorres.rasc.plist",
    "~/Library/Saved Application State/com.rafaeltorres.rasc.savedState",
  ]
end
