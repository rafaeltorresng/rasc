cask "rasc" do
  version "0.2.9"
  sha256 "de38ade51945071e353adb94454a41f6dc1c7dacf85c947fc9ff2c2e45714a92"

  url "https://github.com/rafaeltorresng/rasc/releases/download/v#{version}/Rasc-#{version}.dmg",
      verified: "github.com/rafaeltorresng/rasc/"
  name "Rasc"
  desc "Scratchpad for unfinished thoughts"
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
