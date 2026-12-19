#!/bin/sh
# sparkle.sh fetch <folder> | embed <folder> <app> [identity] | plist [owner/repo] | appcast <folder> <app> <dmg> <owner/repo>
# [notes.md] [url]: Sparkle (github.com/sparkle-project/Sparkle, MIT), the
# updater of the public builds, from its pinned release.
#   fetch   the release's archive downloaded once into <folder> and refused unless its SHA-256 is the one GitHub publishes
#           for the asset; then <folder>/Sparkle.framework for Apple silicon alone, with no XPC services, its LICENSE,
#           and bin/ (generate_keys, sign_update, generate_appcast) for a release
#   embed   the framework copied into <app>/Contents/Frameworks without its headers and signed inside out, with the
#           hardened runtime, by <identity> (ad hoc when none); a Developer ID's signature gets a secure timestamp; its
#           licence in its Resources
#   plist   the Info.plist keys of an app updated from <owner/repo>'s releases (none without it): the feed, the latest
#           release's appcast.xml; the key it is signed with, public-key beside this script; checks on, with no question
#           at the second launch; the archive's signature checked before it is opened, the feed signed and naming the
#           app's bundle id
#   appcast <dmg>'s folder's appcast.xml, the feed the app reads: one item, the release of <app> (its version, build,
#           bundle id and oldest macOS read from its Info.plist), its notes from notes.md, the image at <url> (by default
#           <owner/repo>'s release v<version>, as GitHub serves it), signed with the key in the login keychain
#           (generate_keys made it), the image and then the feed
# The XPC services serve a sandboxed app only (Sparkle's documentation, Sandboxing: "If you do not sandbox your
# application and thus do not enable Sparkle's XPC Services, you may choose to remove these services").
set -e
USAGE='sparkle.sh fetch <folder> | embed <folder> <app> [identity] | plist [owner/repo] | appcast <folder> <app> <dmg> <owner/repo> [notes.md] [url]'
VERSION=2.11.0
SHA256=34940e60a4f8a0b1c3bcbb8a6ecc15a0708b55d0b667e9a3bfc732df354bb89e
URL="https://github.com/sparkle-project/Sparkle/releases/download/$VERSION/Sparkle-$VERSION.tar.xz"
VERB=$1; DIR=$2
if [ "$VERB" = plist ]; then
  [ -n "$DIR" ] || exit 0
  KEY=$(cat "$(dirname "$0")/public-key" 2>/dev/null || true)
  printf '\n  <key>SUFeedURL</key><string>https://github.com/%s/releases/latest/download/appcast.xml</string>' "$DIR"
  [ -z "$KEY" ] || printf '\n  <key>SUPublicEDKey</key><string>%s</string>' "$KEY"
  for k in SUEnableAutomaticChecks SUVerifyUpdateBeforeExtraction SURequireSignedFeed SURequireFeedBundleIdentifier; do printf '\n  <key>%s</key><true/>' "$k"; done
  exit 0
fi
[ -n "$DIR" ] || { echo "$USAGE" >&2; exit 2; }
F="$DIR/Sparkle.framework"
case "$VERB" in
fetch)
  [ "$(cat "$DIR/VERSION" 2>/dev/null)" = "$VERSION" ] && [ -d "$F" ] && exit 0
  rm -rf "$DIR"; mkdir -p "$DIR"; T="$DIR/Sparkle-$VERSION.tar.xz"
  echo "fetching Sparkle $VERSION" >&2
  curl -sSLf -o "$T" "$URL" || { echo "Sparkle $VERSION could not be downloaded from $URL" >&2; exit 1; }
  GOT=$(shasum -a 256 "$T" | awk '{print $1}')
  [ "$GOT" = "$SHA256" ] || { echo "Sparkle-$VERSION.tar.xz has SHA-256 $GOT, not the published $SHA256: refused" >&2; rm -f "$T"; exit 1; }
  X="$DIR/x"; mkdir -p "$X"; tar -xJf "$T" -C "$X"
  mv "$X/Sparkle.framework" "$F"; mv "$X/LICENSE" "$DIR/LICENSE"; mkdir -p "$DIR/bin"
  mv "$X/bin/generate_keys" "$X/bin/sign_update" "$X/bin/generate_appcast" "$DIR/bin/"
  rm -rf "$X" "$T" "$F/Versions/B/XPCServices" "$F/XPCServices" "$F/Versions/B/_CodeSignature"
  for b in Sparkle Autoupdate Updater.app/Contents/MacOS/Updater; do lipo -thin arm64 "$F/Versions/B/$b" -output "$F/Versions/B/$b.arm64"; mv "$F/Versions/B/$b.arm64" "$F/Versions/B/$b"; done
  echo "$VERSION" > "$DIR/VERSION"
  ;;
embed)
  APP=$3; ID=${4:--}
  [ -n "$APP" ] || { echo "$USAGE" >&2; exit 2; }
  E="$APP/Contents/Frameworks/Sparkle.framework"; rm -rf "$E"; mkdir -p "$APP/Contents/Frameworks"
  ditto "$F" "$E"
  rm -rf "$E/Headers" "$E/PrivateHeaders" "$E/Modules" "$E/Versions/B/Headers" "$E/Versions/B/PrivateHeaders" "$E/Versions/B/Modules"
  cp "$DIR/LICENSE" "$E/Versions/B/Resources/LICENSE"
  set -- --force --options runtime --sign "$ID"
  case "$ID" in *"Developer ID"*) set -- "$@" --timestamp ;; esac
  codesign "$@" "$E/Versions/B/Autoupdate"
  codesign "$@" "$E/Versions/B/Updater.app"
  codesign "$@" "$E"
  ;;
appcast)
  APP=$3; DMG=$4; REPO=$5; NOTES=$6; URL=$7
  [ -f "$DMG" ] && [ -n "$REPO" ] || { echo "$USAGE" >&2; exit 2; }
  P="$APP/Contents/Info.plist"; v() { /usr/libexec/PlistBuddy -c "Print :$1" "$P"; }
  V=$(v CFBundleShortVersionString); B=$(v CFBundleVersion); ID=$(v CFBundleIdentifier); MIN=$(v LSMinimumSystemVersion); NAME=$(v CFBundleName)
  [ -n "$URL" ] || URL="https://github.com/$REPO/releases/download/v$V/$(basename "$DMG")"
  SIG=$("$DIR/bin/sign_update" "$DMG") || { echo "sign_update could not sign $DMG: the key is made once with $DIR/bin/generate_keys" >&2; exit 1; }
  OUT="$(dirname "$DMG")/appcast.xml"
  {
    echo '<?xml version="1.0" encoding="utf-8"?>'
    echo '<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">'
    echo "<channel>"
    echo "  <title>$NAME</title>"
    echo "  <sparkle:bundleIdentifier>$ID</sparkle:bundleIdentifier>"
    echo "  <item>"
    echo "    <title>$V</title>"
    echo "    <pubDate>$(LC_ALL=C date -u '+%a, %d %b %Y %H:%M:%S +0000')</pubDate>"
    echo "    <sparkle:version>$B</sparkle:version>"
    echo "    <sparkle:shortVersionString>$V</sparkle:shortVersionString>"
    echo "    <sparkle:minimumSystemVersion>$MIN</sparkle:minimumSystemVersion>"
    echo "    <link>https://github.com/$REPO/releases/tag/v$V</link>"
    [ -z "$NOTES" ] || { printf '    <description sparkle:format="markdown"><![CDATA['; cat "$NOTES"; echo ']]></description>'; }
    echo "    <enclosure url=\"$URL\" $SIG type=\"application/octet-stream\"/>"
    echo "  </item>"
    echo "</channel>"
    echo "</rss>"
  } > "$OUT"
  "$DIR/bin/sign_update" "$OUT" >/dev/null
  "$DIR/bin/sign_update" --verify "$OUT" >/dev/null 2>&1 || { echo "$OUT: its signature does not verify" >&2; exit 1; }
  echo "wrote $OUT, $NAME $V ($B)"
  ;;
*) echo "$USAGE" >&2; exit 2 ;;
esac
