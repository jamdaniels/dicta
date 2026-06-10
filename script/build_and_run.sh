#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-run}"
APP_NAME="Dicta"
BUNDLE_ID="com.jamdaniels.dicta"
MIN_SYSTEM_VERSION="14.0"

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DIST_DIR="$ROOT_DIR/dist"
APP_BUNDLE="$DIST_DIR/$APP_NAME.app"
APP_CONTENTS="$APP_BUNDLE/Contents"
APP_MACOS="$APP_CONTENTS/MacOS"
APP_RESOURCES="$APP_CONTENTS/Resources"
APP_BINARY="$APP_MACOS/$APP_NAME"
INFO_PLIST="$APP_CONTENTS/Info.plist"

cd "$ROOT_DIR"
pkill -x "$APP_NAME" >/dev/null 2>&1 || true

swift build
BUILD_BINARY="$(swift build --show-bin-path)/$APP_NAME"

rm -rf "$APP_BUNDLE"
mkdir -p "$APP_MACOS" "$APP_RESOURCES"
cp "$BUILD_BINARY" "$APP_BINARY"
chmod +x "$APP_BINARY"
cp "$ROOT_DIR/Resources/Info.plist" "$INFO_PLIST"
if [ -f "$ROOT_DIR/Resources/blip.aiff" ]; then
  cp "$ROOT_DIR/Resources/blip.aiff" "$APP_RESOURCES/blip.aiff"
fi
if [ -f "$ROOT_DIR/Resources/blip.wav" ]; then
  cp "$ROOT_DIR/Resources/blip.wav" "$APP_RESOURCES/blip.wav"
fi

RESOURCE_BUNDLE_DIR="$(dirname "$BUILD_BINARY")"
find "$RESOURCE_BUNDLE_DIR" -maxdepth 1 -name '*.bundle' -exec cp -R {} "$APP_RESOURCES/" \;

# Sign with a stable identity when available so TCC permissions (microphone,
# accessibility, input monitoring) survive rebuilds. Ad-hoc signatures get a
# new identity on every build, which resets the permission grants.
CODESIGN_IDENTITY="${CODESIGN_IDENTITY:-$(security find-identity -v -p codesigning 2>/dev/null | awk -F'"' 'NR==1 {print $2}')}"
if [ -z "$CODESIGN_IDENTITY" ]; then
  CODESIGN_IDENTITY="-"
  echo "warning: no signing identity found, ad-hoc signing (permissions reset on each rebuild)" >&2
fi
/usr/bin/codesign --force --sign "$CODESIGN_IDENTITY" --identifier "$BUNDLE_ID" "$APP_BUNDLE" >/dev/null

open_app() {
  /usr/bin/open -n "$APP_BUNDLE"
}

case "$MODE" in
  run)
    open_app
    ;;
  --debug|debug)
    lldb -- "$APP_BINARY"
    ;;
  --logs|logs)
    open_app
    /usr/bin/log stream --info --style compact --predicate "process == \"$APP_NAME\""
    ;;
  --telemetry|telemetry)
    open_app
    /usr/bin/log stream --info --style compact --predicate "subsystem == \"$BUNDLE_ID\""
    ;;
  --verify|verify)
    open_app
    sleep 2
    pgrep -x "$APP_NAME" >/dev/null
    ;;
  *)
    echo "usage: $0 [run|--debug|--logs|--telemetry|--verify]" >&2
    exit 2
    ;;
esac
