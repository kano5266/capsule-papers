#!/bin/sh
# cask.sh <tag> [folder]: the Homebrew cask for a published release, Casks/capsule-papers.rb, written into the tap's
# clone (kano5266/homebrew-tap, shared by Proof, proof-term and Capsule Papers) or printed. Its checksum is the published Capsule-Papers.dmg's; PAPERS_ASSETS=<folder> reads the image from that
# folder instead.
set -e
TAG="${1:?usage: ./cask.sh <tag> [tap folder]}"; V="${TAG#v}"; TAP="$2"
REPO=kano5266/capsule-papers; ID=io.github.kano5266.capsule-papers; DMG=Capsule-Papers.dmg
if [ -n "$PAPERS_ASSETS" ]; then D="$PAPERS_ASSETS"; URL="file://$D/$DMG"
else D=$(mktemp -d); gh release download "$TAG" -R "$REPO" -p "$DMG" -D "$D"
  URL="https://github.com/$REPO/releases/download/v#{version}/$DMG"; fi
SUM=$(shasum -a 256 "$D/$DMG" | awk '{print $1}')
CASK=$(cat <<RUBY
cask "capsule-papers" do
  version "$V"
  sha256 "$SUM"

  url "$URL"
  name "Capsule Papers"
  desc "Paper library for LaTeX writers, its papers kept as plain files"
  homepage "https://github.com/$REPO"

  auto_updates true
  depends_on arch: :arm64
  depends_on macos: :sequoia

  app "Capsule Papers.app"
  binary "#{appdir}/Capsule Papers.app/Contents/MacOS/papers-cli", target: "papers"

  zap trash: [
    "~/Library/Application Support/$ID",
    "~/Library/Caches/$ID",
    "~/Library/Preferences/$ID.plist",
  ]
end
RUBY
)
if [ -n "$TAP" ]; then mkdir -p "$TAP/Casks"; printf '%s\n' "$CASK" > "$TAP/Casks/capsule-papers.rb"; echo "wrote $TAP/Casks/capsule-papers.rb"
else printf '%s\n' "$CASK"; fi
