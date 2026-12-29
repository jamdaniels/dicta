#!/usr/bin/env bash
# Builds, signs, notarizes and packages dist/Dicta.dmg, and writes the update
# feed for it, dist/appcast.xml. Publishes nothing.
# Usage: release.sh [release-notes.md]
#
# Needs a Developer ID Application certificate, and notarization credentials in
# the keychain. They belong to the Apple account, not to one app, so Bean's are
# used unless NOTARY_PROFILE names others. To store them:
#   xcrun notarytool store-credentials bean-notary --apple-id <apple-id> --team-id <team-id>
# Updates are signed with a key in the keychain, created once with
#   .build/artifacts/sparkle/Sparkle/bin/generate_keys --account dicta
# Its public half is SUPublicEDKey in Info.plist. Keep a backup of the key.
set -euo pipefail
NOTES="${1:+$(realpath "$1")}"
cd "$(dirname "${BASH_SOURCE[0]}")/.."

VERSION="$(plutil -extract CFBundleShortVersionString raw Resources/Info.plist)"
TAG="v$VERSION"
SPARKLE_BIN=".build/artifacts/sparkle/Sparkle/bin"
REMOTE_TAG="$(git ls-remote --tags origin "$TAG")"
if [ -n "$REMOTE_TAG" ]; then
  echo "$TAG is already published. Raise CFBundleShortVersionString in Resources/Info.plist." >&2
  exit 1
fi
swift package --disable-keychain resolve
if [ "$(plutil -extract SUPublicEDKey raw Resources/Info.plist 2>/dev/null)" != "$("$SPARKLE_BIN/generate_keys" --account dicta -p)" ]; then
  echo "SUPublicEDKey in Resources/Info.plist doesn't match the update key in the keychain." >&2
  exit 1
fi

PROFILE="${NOTARY_PROFILE:-bean-notary}"
IDENTITY="${CODESIGN_IDENTITY:-$(security find-identity -v -p codesigning \
  | grep -o '"Developer ID Application: [^"]*"' | head -1 | tr -d '"' || true)}"
if [ -z "$IDENTITY" ]; then
  echo "No Developer ID Application certificate found in the keychain." >&2
  exit 1
fi

ENABLE_UPDATER=1 CODESIGN_IDENTITY="$IDENTITY" ./script/build_app.sh release

DMG="dist/Dicta.dmg"
STAGE="dist/dmg"
rm -rf "$STAGE" "$DMG"
mkdir -p "$STAGE"
# Move instead of copy, so launchers only find the installed app.
mv dist/Dicta.app "$STAGE/Dicta.app"
ln -s /Applications "$STAGE/Applications"
# The window's size and icon positions, as Finder saves them. To change them, lay
# out the window of a writable image and copy its .DS_Store.
cp Resources/dmg-window.DS_Store "$STAGE/.DS_Store"
# Not diskutil, which leaves out .DS_Store.
hdiutil create -volname Dicta -srcfolder "$STAGE" -fs APFS -format UDZO "$DMG" >/dev/null
rm -rf "$STAGE"
codesign --sign "$IDENTITY" --timestamp "$DMG"

xcrun notarytool submit "$DMG" --keychain-profile "$PROFILE" --wait
xcrun stapler staple "$DMG"

# Every release carries its own feed. Installed copies read the latest one.
FEED="$(mktemp -d)"
trap 'rm -rf "$FEED"' EXIT
cp "$DMG" "$FEED/"
if [ -n "$NOTES" ]; then cp "$NOTES" "$FEED/Dicta.md"; fi
"$SPARKLE_BIN/generate_appcast" --account dicta --embed-release-notes \
  --download-url-prefix "https://github.com/jamdaniels/dicta/releases/download/$TAG/" \
  --link "https://github.com/jamdaniels/dicta" "$FEED"
mv "$FEED/appcast.xml" dist/appcast.xml

RELEASE=(gh release create "$TAG" "$DMG" dist/appcast.xml --target "$(git rev-parse HEAD)" --title "Dicta $VERSION")
if [ -n "$NOTES" ]; then RELEASE+=(--notes-file "$NOTES"); else RELEASE+=(--generate-notes); fi
echo "Ready: $DMG and dist/appcast.xml. Push the commit, then publish both files together:"
printf '%q ' "${RELEASE[@]}"
echo
