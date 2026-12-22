#!/usr/bin/env bash
# Builds, signs, notarizes and packages dist/Dicta.dmg. Publishes nothing.
#
# Uses the notarization credentials stored in the keychain for Bean. They belong
# to the Apple account, not to one app. To store them again:
#   xcrun notarytool store-credentials bean-notary --apple-id <apple-id> --team-id <team-id>
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

PROFILE="${NOTARY_PROFILE:-bean-notary}"
IDENTITY="${CODESIGN_IDENTITY:-$(security find-identity -v -p codesigning \
  | grep -o '"Developer ID Application: [^"]*"' | head -1 | tr -d '"' || true)}"
if [ -z "$IDENTITY" ]; then
  echo "No Developer ID Application certificate found in the keychain." >&2
  exit 1
fi

CODESIGN_IDENTITY="$IDENTITY" ./script/build_app.sh release

DMG="dist/Dicta.dmg"
STAGE="dist/dmg"
rm -rf "$STAGE" "$DMG"
mkdir -p "$STAGE"
ditto dist/Dicta.app "$STAGE/Dicta.app"
ln -s /Applications "$STAGE/Applications"
diskutil image create from --format UDZO --volumeName Dicta "$STAGE" "$DMG" >/dev/null
rm -rf "$STAGE"
codesign --sign "$IDENTITY" --timestamp "$DMG"

xcrun notarytool submit "$DMG" --keychain-profile "$PROFILE" --wait
xcrun stapler staple "$DMG"
echo "Ready: $DMG"
