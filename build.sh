#!/bin/sh
# Capsule Papers' build: the app from this folder's sources with swiftc and clang (the Command Line Tools), no Xcode
# project.
#   ./build.sh            .build/Capsule Papers.app, signed with this Mac's Apple Development certificate if it has one
#                         (PAPERS_DEV_SIGN names another), with the Safari button; with none, signed ad hoc and built
#                         without the button, since Safari keeps an extension signed ad hoc only while its Develop menu
#                         allows unsigned extensions
#   ./build.sh install    the same, copied into /Applications
#   ./build.sh release    the app and its Safari extension signed with a Developer ID and the hardened runtime, notarized
#                         and stapled, put in a disk image beside a link to /Applications as .build/Capsule-Papers.dmg (the
#                         name the Homebrew cask downloads), the image signed, notarized and stapled too; its SHA-256
#                         printed for the cask. The Developer ID is this Mac's "Developer ID Application" certificate
#                         unless PAPERS_SIGN names one; the notary profile is "proof" unless PAPERS_NOTARY_PROFILE names
#                         another: one profile serves every app of the account, stored once with
#                         `xcrun notarytool store-credentials proof`. PAPERS_SKIP_NOTARY=1
#                         makes the image without notarizing (a try of it; Gatekeeper refuses that image elsewhere).
#                         Beside the image .build/appcast.xml, the feed Capsule Papers' updates read from the latest
#                         release, signed with the Sparkle key in this Mac's login keychain (made once with
#                         .build/sparkle/bin/generate_keys; Sources/Sparkle/public-key is its public half), the release's
#                         notes taken from the file RELEASE_NOTES names
# The languages need xcstringstool and the icon actool (both the full Xcode's); without them Capsule Papers is built in
# English alone and with the system's plain icon, and a release refuses to be built.
#   Sources/Papers     the app: the library's window, the Safari button's inbox, the browser retrieval uses
#   Sources/PapersCore the library with no view, platform-neutral: papers, BibTeX, metadata lookup, merging, search,
#                      a Swift package
#   Sources/Proof      the reader a paper opens in, on Proof's core (Sources/ProofCore, a Swift package with TeX Live's
#                      SyncTeX parser in C)
#   Sources/Frame, Sources/Editor, Sources/Vim   the window's frame, the note's text view and its vim
#   Sources/CommonRules  the rules the core and the frame share (tags, a failed write's words), a Swift package
#   Sources/CommonPDF  a PDF handed to PDFKit so that it reads the words apart, a Swift package under the cores and the chat
#   Sources/Agents     capsule-agents, the chat's service, run by the app as its child
#   Sources/Command    papers, the library from the terminal, in the app as Contents/MacOS/papers-cli (the file system
#                      takes papers for the app's Papers); Homebrew links it as papers, and Settings can
#                      link it in /usr/local/bin
#   Sources/Extension  the Safari button
#   Sources/SwaTex     a note's math (SwaTex, MIT, its README), built as two static libraries
#   Sources/Sparkle    the updater, Sparkle (github.com/sparkle-project/Sparkle, MIT): its framework downloaded at the
#                      build by sparkle.sh from the release it names, checked against its published SHA-256
#   Resources          the icon, the strings, what the app reads at run time (vim's engine, a note's live rules and Prism
#                      in live/, the sites' rules, SwaTex's KaTeX fonts) and the app's entitlements
set -e
cd "$(dirname "$0")"
command -v swiftc >/dev/null || { echo "swiftc is missing: xcode-select --install" >&2; exit 1; }
case "$1" in ""|install|release) ;; *) echo "./build.sh [install | release]" >&2; exit 2 ;; esac
VERSION=$(cat VERSION); BUILD=$(git rev-list --count HEAD 2>/dev/null || echo 1)
APP=".build/Capsule Papers.app"; ID=io.github.kano5266.capsule-papers; TARGET=arm64-apple-macosx15.0
rm -rf "$APP"; mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/en.lproj"
O=$(mktemp -d); trap 'rm -rf "$O"' EXIT
# SwaTex's two modules, static libraries; SwaTexBundle.swift stands in for the resource bundle Swift Package Manager
# would give SwaTexRender, and points it at the app's Resources/Fonts
swiftc -O -parse-as-library -swift-version 6 -target $TARGET -module-name SwaTex -emit-module -emit-module-path "$O/SwaTex.swiftmodule" \
  -emit-library -static -o "$O/libSwaTex.a" $(find Sources/SwaTex/SwaTex -name '*.swift')
swiftc -O -parse-as-library -swift-version 6 -target $TARGET -module-name SwaTexRender -I "$O" -emit-module -emit-module-path "$O/SwaTexRender.swiftmodule" \
  -emit-library -static -o "$O/libSwaTexRender.a" $(find Sources/SwaTex/SwaTexRender -name '*.swift') Sources/SwaTex/SwaTexBundle.swift
sh Sources/ProofCore/build.sh "$O" $TARGET
sh Sources/Sparkle/sparkle.sh fetch .build/sparkle
sh Sources/PapersCore/build.sh "$O" $TARGET
echo "building Capsule Papers"
swiftc -O -parse-as-library -package-name Papers -target $TARGET -I "$O" -L "$O" -lSwaTex -lSwaTexRender -lz \
  -I Sources/ProofCore/Sources/SyncTeXParser/include -lProofCore -lPapersCore -lCommonRules -lCommonPDF \
  -F .build/sparkle -framework Sparkle -Xlinker -rpath -Xlinker @executable_path/../Frameworks \
  -o "$APP/Contents/MacOS/Papers" $(find Sources/Papers Sources/Proof Sources/Frame Sources/Editor Sources/Vim -name '*.swift')
swiftc -O -package-name Papers -target $TARGET -o "$APP/Contents/MacOS/capsule-agents" Sources/Agents/*.swift Sources/Frame/AgentsSocket.swift
swiftc -O -parse-as-library -target $TARGET -I "$O" -L "$O" -lPapersCore -lCommonRules -lCommonPDF -o "$APP/Contents/MacOS/papers-cli" \
  Sources/Papers/LibraryPlaces.swift Sources/Papers/PaperMarks.swift Sources/Command/*.swift
R="$APP/Contents/Resources"
cp Resources/sites.json Resources/vim.js Resources/adapter.js Resources/vim.LICENSE "$R/"
cp -R Resources/live Resources/Fonts "$R/"
if xcrun --find actool >/dev/null 2>&1; then
  # whole paths: actool may answer from a service started in another folder, which reads a relative path against its own
  xcrun actool "$PWD/Resources/Papers.icon" --compile "$PWD/$R" --platform macosx --minimum-deployment-target 15.0 \
    --app-icon Papers --output-partial-info-plist "$O/icon.plist" >/dev/null
else
  [ "$1" = release ] && { echo "actool is missing (the full Xcode's): a release needs the icon" >&2; exit 1; }
  echo "actool is missing (the full Xcode's): Capsule Papers is built with the system's plain icon" >&2
fi
if xcrun --find xcstringstool >/dev/null 2>&1; then
  xcrun xcstringstool compile Resources/Localizable.xcstrings --output-directory "$R"
else
  [ "$1" = release ] && { echo "xcstringstool is missing (the full Xcode's): a release needs the languages" >&2; exit 1; }
  echo "xcstringstool is missing (the full Xcode's): Capsule Papers is built in English alone" >&2
fi
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>Papers</string>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>CFBundleLocalizations</key><array><string>en</string><string>ja</string><string>zh-Hans</string></array>
  <key>CFBundleDisplayName</key><string>Papers</string>
  <key>CFBundleIdentifier</key><string>$ID</string>
  <key>CFBundleExecutable</key><string>Papers</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleIconFile</key><string>Papers</string>
  <key>CFBundleIconName</key><string>Papers</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$BUILD</string>
  <key>LSMinimumSystemVersion</key><string>15.0</string>
  <key>NSHighResolutionCapable</key><true/>$(sh Sources/Sparkle/sparkle.sh plist kano5266/capsule-papers)
  <key>CFBundleURLTypes</key><array><dict><key>CFBundleURLName</key><string>$ID</string><key>CFBundleURLSchemes</key><array><string>capsule-papers</string></array></dict></array>
</dict></plist>
PLIST

# the Safari button, an app extension in the app's PlugIns
extension() {
  EXT="$APP/Contents/PlugIns/PapersExtension.appex"; X=Sources/Extension
  mkdir -p "$EXT/Contents/MacOS" "$EXT/Contents/Resources"
  swiftc -O -parse-as-library -application-extension -target $TARGET -module-name PapersExtension -framework SafariServices \
    -Xlinker -e -Xlinker _NSExtensionMain -o "$EXT/Contents/MacOS/PapersExtension" "$X/Handler.swift"
  cp "$X/popup.html" "$X/popup.js" "$X/page.js" "$EXT/Contents/Resources/"
  cp -R "$X/_locales" "$EXT/Contents/Resources/"
  sed "s/@VERSION@/$VERSION/" "$X/manifest.json" > "$EXT/Contents/Resources/manifest.json"
  cat > "$EXT/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>Papers</string>
  <key>CFBundleDisplayName</key><string>Capsule Papers</string>
  <key>CFBundleIdentifier</key><string>$ID.extension</string>
  <key>CFBundleExecutable</key><string>PapersExtension</string>
  <key>CFBundlePackageType</key><string>XPC!</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$BUILD</string>
  <key>LSMinimumSystemVersion</key><string>15.0</string>
  <key>NSExtension</key><dict>
    <key>NSExtensionPointIdentifier</key><string>com.apple.Safari.web-extension</string>
    <key>NSExtensionPrincipalClass</key><string>PapersExtension.Handler</string>
  </dict>
</dict></plist>
PLIST
}

if [ "$1" = release ]; then
  SIGN=${PAPERS_SIGN:-$(security find-identity -v -p codesigning | awk -F'"' '/Developer ID Application/ {print $2; exit}')}
  PROFILE=${PAPERS_NOTARY_PROFILE:-proof}
  [ -n "$SIGN" ] || { echo "release needs a Developer ID Application certificate in the keychain, or PAPERS_SIGN" >&2; exit 1; }
  extension
  # inside out, each with the hardened runtime and a secure timestamp: the extension in its sandbox, the chat's
  # service and the command, then the app with JavaScriptCore's JIT
  [ -s Sources/Sparkle/public-key ] || { echo "a release needs Sparkle's public key in Sources/Sparkle/public-key (.build/sparkle/bin/generate_keys -p)" >&2; exit 1; }
  sh Sources/Sparkle/sparkle.sh embed .build/sparkle "$APP" "$SIGN"
  codesign --force --options runtime --timestamp --sign "$SIGN" --entitlements Sources/Extension/extension.entitlements "$EXT"
  codesign --force --options runtime --timestamp --sign "$SIGN" "$APP/Contents/MacOS/capsule-agents"
  codesign --force --options runtime --timestamp --sign "$SIGN" "$APP/Contents/MacOS/papers-cli"
  codesign --force --options runtime --timestamp --sign "$SIGN" --entitlements Resources/Papers.entitlements "$APP"
  codesign --verify --strict --deep "$APP"
  # notarized: a submission must come back Accepted (notarytool's --wait ends well whatever Apple says), else its log
  notarize() {
    NOTE=$(xcrun notarytool submit "$1" --keychain-profile "$PROFILE" --wait 2>&1) || { echo "$NOTE" >&2; exit 1; }
    echo "$NOTE"
    if ! echo "$NOTE" | grep -q "status: Accepted"; then
      SUB=$(echo "$NOTE" | awk '$1 == "id:" {print $2; exit}')
      [ -n "$SUB" ] && xcrun notarytool log "$SUB" --keychain-profile "$PROFILE" >&2
      echo "notarization of $1 was not accepted" >&2; exit 1
    fi
  }
  # the app is notarized and stapled before it goes in the image, so that the copy dragged out carries its own ticket
  if [ "$PAPERS_SKIP_NOTARY" != 1 ]; then
    ZIP=.build/Capsule-Papers.zip; rm -f "$ZIP"; ditto -c -k --keepParent "$APP" "$ZIP"
    notarize "$ZIP"; rm -f "$ZIP"
    xcrun stapler staple "$APP"; xcrun stapler validate "$APP"
    spctl --assess --type execute --verbose "$APP"   # Gatekeeper's own word on it, as a download will meet it
  fi
  # made writable and filled, then compressed: an image made from a folder leaves out its .DS_Store, the window's layout
  DMG=.build/Capsule-Papers.dmg; RW=.build/Capsule-Papers-rw.dmg; MNT=$(mktemp -d); rm -f "$DMG" "$RW"
  diskutil image create blank --format UDRW --fs APFS --volumeName "Capsule Papers" --size "$(( $(du -sm "$APP" | cut -f1) + 20 ))m" "$RW" >/dev/null
  diskutil image attach --mountOptions nobrowse --mountPoint "$MNT" "$RW" >/dev/null
  ditto "$APP" "$MNT/Capsule Papers.app"; ln -s /Applications "$MNT/Applications"
  cp dmg.DS_Store "$MNT/.DS_Store"
  diskutil eject "$MNT" >/dev/null; rmdir "$MNT"
  diskutil image create from --format ULFO "$RW" "$DMG" >/dev/null 2>&1; rm -f "$RW"
  codesign --force --timestamp --sign "$SIGN" "$DMG"
  # the feed signed over the image as it is published, so after its ticket is stapled
  feed() { sh Sources/Sparkle/sparkle.sh appcast .build/sparkle "$APP" "$DMG" kano5266/capsule-papers ${RELEASE_NOTES:+"$RELEASE_NOTES"}; }
  [ "$PAPERS_SKIP_NOTARY" = 1 ] && { feed; echo "signed $APP and $DMG with $SIGN: not notarized, not for release"; exit 0; }
  notarize "$DMG"
  xcrun stapler staple "$DMG"; xcrun stapler validate "$DMG"
  spctl --assess --type open --context context:primary-signature --verbose "$DMG"
  feed
  echo "built and notarized $DMG, Capsule Papers $VERSION ($BUILD)"
  echo "sha256 $(shasum -a 256 "$DMG" | awk '{print $1}')"
  exit 0
fi
DEV=${PAPERS_DEV_SIGN:-$(security find-identity -v -p codesigning 2>/dev/null | awk '/"Apple Development/ {print $2; exit}')}
sh Sources/Sparkle/sparkle.sh embed .build/sparkle "$APP" "${DEV:--}"
if [ -n "$DEV" ]; then
  extension
  codesign --force --sign "$DEV" --entitlements Sources/Extension/extension.entitlements "$EXT"
  codesign --force --sign "$DEV" --entitlements Resources/Papers.entitlements "$APP"
else
  codesign --force --sign - --entitlements Resources/Papers.entitlements "$APP"
fi
[ "$1" = install ] && { rm -rf "/Applications/Capsule Papers.app"; cp -R "$APP" "/Applications/Capsule Papers.app"; echo "installed /Applications/Capsule Papers.app"; exit 0; }
echo "built $APP, Capsule Papers $VERSION ($BUILD)"
