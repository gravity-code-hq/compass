# Homebrew cask template, filled at release: the Release workflow sets `version`
# and `sha256` (the SHA-256 of Compass-macOS.dmg as listed in SHA256SUMS) and
# attaches the filled compass.rb to the release. The zero placeholder below
# never matches a real download, so an unfilled cask fails closed.
cask "compass" do
  version "0.0.0"
  sha256 "0000000000000000000000000000000000000000000000000000000000000000"

  url "https://github.com/gravity-code-hq/compass/releases/download/v#{version}/Compass-macOS.dmg",
      verified: "github.com/gravity-code-hq/compass/"
  name "Compass"
  desc "Open-source voice and screen agent that clicks and types in your apps"
  homepage "https://compass.gravitycodehq.com/"

  livecheck do
    url :url
    strategy :github_latest
  end

  depends_on arch: :arm64
  depends_on macos: ">= :sonoma"

  app "Compass.app"

  zap trash: [
    "~/.config/compass",
    "~/.compass",
    "~/Library/Application Support/Compass",
    "~/Library/Logs/Compass",
    "~/Library/Preferences/ai.compass.app.plist",
  ]

  caveats <<~EOS
    Compass is not notarized yet. The first time you open it, macOS blocks it:
    open System Settings > Privacy & Security and click Open Anyway.
  EOS
end
