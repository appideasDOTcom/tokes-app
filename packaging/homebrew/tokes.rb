# Homebrew cask for Tokes — the template. The published copy lives at
# Casks/tokes.rb in the tap (github.com/appideasDOTcom/homebrew-tap) and is
# written by scripts/cask.sh, which stamps `version` and `sha256` from the
# notarized zip attached to the GitHub release. Edit the cask here, never in
# the tap: the next stamp overwrites the tap's copy with this file.
cask "tokes" do
  version "0.0.0"
  sha256 "0000000000000000000000000000000000000000000000000000000000000000"

  url "https://github.com/appideasDOTcom/tokes-app/releases/download/v#{version}/Tokes-#{version}.zip"
  name "Tokes"
  desc "Menu bar monitor for Claude account plan and GitHub Copilot usage limits"
  homepage "https://github.com/appideasDOTcom/tokes-app"

  livecheck do
    url :url
    strategy :github_latest
  end

  # Tokes updates itself from Settings (1.6.1 on). This tells Homebrew so:
  # `brew upgrade` leaves it alone unless asked with --greedy, instead of
  # replacing a copy the app has already moved past.
  auto_updates true
  depends_on macos: :sonoma

  app "Tokes.app"

  uninstall quit: "com.appideas.tokes"

  zap trash: [
    "~/Library/Application Support/Tokes",
    "~/Library/Preferences/com.appideas.tokes.plist",
  ]
end
