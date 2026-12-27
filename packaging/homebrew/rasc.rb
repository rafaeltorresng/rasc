cask "rasc" do
  version "0.4.3"
  sha256 "5f877f6c81d27b11268267d92b5f6ace55562dddf80742d2275056b327852457"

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
