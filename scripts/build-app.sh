#!/bin/bash
# Builds OpenWhisper.app (release) into ./dist and optionally installs it to /Applications.
# Usage: scripts/build-app.sh [--install]
set -euo pipefail
cd "$(dirname "$0")/.."

swift build -c release
BIN=$(swift build -c release --show-bin-path)
APP=dist/OpenWhisper.app

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN/OpenWhisper" "$APP/Contents/MacOS/OpenWhisper"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
# SwiftPM resource bundles (e.g. from dependencies)
find "$BIN" -maxdepth 1 -name "*.bundle" -exec cp -R {} "$APP/Contents/Resources/" \;
# Dynamic frameworks from binary targets
if ls "$BIN"/*.framework >/dev/null 2>&1; then
  mkdir -p "$APP/Contents/Frameworks"
  cp -R "$BIN"/*.framework "$APP/Contents/Frameworks/"
  install_name_tool -add_rpath "@executable_path/../Frameworks" "$APP/Contents/MacOS/OpenWhisper" 2>/dev/null || true
fi

# A real signing identity keeps the code requirement stable across rebuilds, so macOS privacy
# permissions (microphone, accessibility, screen & system audio) survive them. Ad-hoc signing
# ties them to the binary's hash instead, and every rebuild silently invalidates them.
IDENTITY="${CODESIGN_IDENTITY:-$(security find-identity -v -p codesigning 2>/dev/null | grep -m1 -E '"(Apple Development|Developer ID Application)' | awk '{print $2}')}"
if [ -z "$IDENTITY" ]; then
  IDENTITY="-"
  echo "warning: no signing certificate found, signing ad hoc (permissions reset on every rebuild)"
fi
codesign --force --deep --sign "$IDENTITY" --entitlements Resources/OpenWhisper.entitlements "$APP"
echo "Built $APP"

if [[ "${1:-}" == "--install" ]]; then
  pkill -x OpenWhisper || true
  rm -rf /Applications/OpenWhisper.app
  cp -R "$APP" /Applications/
  echo "Installed to /Applications/OpenWhisper.app"
fi
