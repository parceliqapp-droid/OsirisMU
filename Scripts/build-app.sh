#!/bin/bash
# Builds OsirisMU.app into ./build. Needs Xcode or the Xcode Command Line Tools (Swift 5.10+).
set -euo pipefail
cd "$(dirname "$0")/.."

CONFIG="${1:-release}"
swift build -c "$CONFIG" --product OsirisMU
BIN="$(swift build -c "$CONFIG" --show-bin-path)/OsirisMU"

APP="build/OsirisMU.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/OsirisMU"
cp Resources/Info.plist "$APP/Contents/Info.plist"
if [ -f Resources/AppIcon.icns ]; then cp Resources/AppIcon.icns "$APP/Contents/Resources/"; fi

# Ad-hoc signature so macOS will run it locally and allow notifications.
codesign --force --deep --sign - "$APP"

echo "Built $APP"
echo "Run it with: open \"$APP\"  (or drag it into /Applications)"
