#!/bin/zsh
# Prints the Homebrew cask for a published release: ./scripts/make-cask.sh <version> <path to Niphetos.dmg>
set -euo pipefail
version=${1:?usage: make-cask.sh <version> <dmg>}
sha=$(shasum -a 256 "${2:?usage: make-cask.sh <version> <dmg>}" | cut -d' ' -f1)
cat <<CASK
cask "niphetos" do
  version "$version"
  sha256 "$sha"

  url "https://github.com/mbezruchko/Niphetos/releases/download/v#{version}/Niphetos.dmg"
  name "Niphetos"
  desc "Soft snow that falls, drifts and settles on the desktop"
  homepage "https://niphetos.app/"

  livecheck do
    url :url
    strategy :github_latest
  end

  auto_updates true
  depends_on macos: :sonoma

  app "Niphetos.app"

  uninstall quit: "com.mbezruchko.Niphetos"

  zap trash: [
    "~/Library/Caches/com.mbezruchko.Niphetos",
    "~/Library/HTTPStorages/com.mbezruchko.Niphetos",
    "~/Library/HTTPStorages/com.mbezruchko.Niphetos.binarycookies",
    "~/Library/Preferences/com.mbezruchko.Niphetos.plist",
  ]
end
CASK
