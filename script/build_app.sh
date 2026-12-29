#!/usr/bin/env bash
# Builds and signs dist/Dicta Dev.app (debug) or dist/Dicta.app (release).
# Usage: build_app.sh [debug|release]
# Only release.sh sets ENABLE_UPDATER=1. Other builds have no updater, because
# it would replace them with the published Dicta.
set -euo pipefail

CONFIG="${1:-debug}"
PRODUCT="Dicta"
APP_NAME="Dicta"
BUNDLE_ID="com.jamdaniels.dicta"
# Debug builds are a separate app, so they never touch the installed one's
# permissions or data. Keep in step with AppIdentity.swift.
if [ "$CONFIG" = "debug" ]; then
  APP_NAME="Dicta Dev"
  BUNDLE_ID="com.jamdaniels.dicta.dev"
fi

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_BUNDLE="$ROOT_DIR/dist/$APP_NAME.app"
APP_CONTENTS="$APP_BUNDLE/Contents"
APP_MACOS="$APP_CONTENTS/MacOS"
APP_RESOURCES="$APP_CONTENTS/Resources"
APP_BINARY="$APP_MACOS/$APP_NAME"
INFO_PLIST="$APP_CONTENTS/Info.plist"

cd "$ROOT_DIR"

# SwiftPM's Swift Build engine links with --sysroot only, so clang stamps the
# binary with the deployment target (26.0) as its SDK version. AppKit then runs
# the app in compatibility mode with old window chrome. Pass the SDK explicitly.
SDK_PATH="$(xcrun --sdk macosx --show-sdk-path)"
# The packages are public. Without --disable-keychain, SwiftPM asks for the GitHub login in the keychain
# before it downloads FluidAudio's binaries.
SWIFT_FLAGS=(--disable-keychain -Xswiftc -Xclang-linker -Xswiftc -isysroot -Xswiftc -Xclang-linker -Xswiftc "$SDK_PATH")

swift build -c "$CONFIG" "${SWIFT_FLAGS[@]}"
BUILD_BINARY="$(swift build -c "$CONFIG" "${SWIFT_FLAGS[@]}" --show-bin-path)/$PRODUCT"

rm -rf "$APP_BUNDLE"
mkdir -p "$APP_MACOS" "$APP_RESOURCES"
cp "$BUILD_BINARY" "$APP_BINARY"
chmod +x "$APP_BINARY"
cp "$ROOT_DIR/Resources/Info.plist" "$INFO_PLIST"
plutil -replace CFBundleName -string "$APP_NAME" "$INFO_PLIST"
plutil -replace CFBundleExecutable -string "$APP_NAME" "$INFO_PLIST"
plutil -replace CFBundleIdentifier -string "$BUNDLE_ID" "$INFO_PLIST"
# One version number to raise per release. Sparkle compares this one.
VERSION="$(plutil -extract CFBundleShortVersionString raw "$INFO_PLIST")"
plutil -replace CFBundleVersion -string "$VERSION" "$INFO_PLIST"
if [ "${ENABLE_UPDATER:-}" != 1 ]; then
  plutil -remove SUFeedURL "$INFO_PLIST"
  plutil -remove SUPublicEDKey "$INFO_PLIST"
fi
cp "$ROOT_DIR/Resources/Dicta.icns" "$APP_RESOURCES/"
cp "$ROOT_DIR"/Resources/cue-*.wav "$APP_RESOURCES/"
cp "$ROOT_DIR/Resources/ThirdPartyNotices.txt" "$APP_RESOURCES/"

# Compile the asset catalog (app accent color, referenced by NSAccentColorName)
# into Contents/Resources/Assets.car. actool ships with Xcode, not the Command
# Line Tools, so fall back to Xcode.app when the CLT is the active toolchain.
ACTOOL_DEVELOPER_DIR="$(/usr/bin/xcode-select -p)"
if ! DEVELOPER_DIR="$ACTOOL_DEVELOPER_DIR" xcrun --find actool >/dev/null 2>&1; then
  ACTOOL_DEVELOPER_DIR="/Applications/Xcode.app/Contents/Developer"
fi
if ! DEVELOPER_DIR="$ACTOOL_DEVELOPER_DIR" xcrun actool "$ROOT_DIR/Resources/Assets.xcassets" \
  --compile "$APP_RESOURCES" \
  --platform macosx \
  --minimum-deployment-target "$(plutil -extract LSMinimumSystemVersion raw "$INFO_PLIST")" \
  >/dev/null 2>&1 || [ ! -f "$APP_RESOURCES/Assets.car" ]; then
  if [ "$CONFIG" = "release" ]; then
    echo "error: actool failed to produce Assets.car" >&2
    exit 1
  fi
  echo "warning: actool failed; app accent color will fall back to the system default" >&2
fi

# By name, because .build can still hold bundles of packages no longer used.
cp -R "$(dirname "$BUILD_BINARY")/GRDB_GRDB.bundle" "$APP_RESOURCES/"

# Only sandboxed apps need Sparkle's XPC services.
SPARKLE="$APP_CONTENTS/Frameworks/Sparkle.framework"
mkdir -p "$APP_CONTENTS/Frameworks"
ditto "$(dirname "$BUILD_BINARY")/Sparkle.framework" "$SPARKLE"
rm -rf "$SPARKLE/XPCServices" "$SPARKLE/Versions/B/XPCServices"

# Sign with a stable identity when available so TCC permissions (microphone,
# accessibility, input monitoring) survive rebuilds. Ad-hoc signatures get a
# new identity on every build, which resets the permission grants.
CODESIGN_IDENTITY="${CODESIGN_IDENTITY:-$(security find-identity -v -p codesigning 2>/dev/null | awk -F'"' 'NR==1 {print $2}')}"
if [ -z "$CODESIGN_IDENTITY" ]; then
  CODESIGN_IDENTITY="-"
  echo "warning: no signing identity found, ad-hoc signing (permissions reset on each rebuild)" >&2
fi
SIGN_FLAGS=(--force --sign "$CODESIGN_IDENTITY")
APP_SIGN_FLAGS=(--identifier "$BUNDLE_ID")
# With an ad-hoc signature the hardened runtime would refuse to load Sparkle.
if [ "$CONFIG" = "release" ] && [ "$CODESIGN_IDENTITY" != "-" ]; then
  # Notarization requires the hardened runtime, which blocks the microphone
  # unless the audio-input entitlement is present.
  SIGN_FLAGS+=(--options runtime --timestamp)
  APP_SIGN_FLAGS+=(--entitlements "$ROOT_DIR/Resources/Dicta.entitlements")
fi
# From the inside out, as Sparkle documents, instead of with --deep.
for item in "$SPARKLE/Versions/B/Autoupdate" "$SPARKLE/Versions/B/Updater.app" "$SPARKLE"; do
  /usr/bin/codesign "${SIGN_FLAGS[@]}" "$item" >/dev/null
done
/usr/bin/codesign "${SIGN_FLAGS[@]}" "${APP_SIGN_FLAGS[@]}" "$APP_BUNDLE" >/dev/null
