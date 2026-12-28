#!/usr/bin/env bash
# Builds the release app, installs it in /Applications and opens it.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILT_APP="$ROOT_DIR/dist/Dicta.app"
INSTALLED_APP="/Applications/Dicta.app"

"$ROOT_DIR/script/build_app.sh" release

# Quit Dicta Dev too, or both would react to the hotkey.
pkill -x "Dicta Dev" >/dev/null 2>&1 || true
pkill -x Dicta >/dev/null 2>&1 || true
while pgrep -x Dicta >/dev/null; do sleep 0.2; done

rm -rf "$INSTALLED_APP"
# Move instead of copy, so launchers only find the installed app.
mv "$BUILT_APP" "$INSTALLED_APP"
/usr/bin/open "$INSTALLED_APP"
echo "Installed $INSTALLED_APP"
