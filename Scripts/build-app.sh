#!/bin/bash
# Builds OsirisMU.app into ./build. Needs Xcode or the Xcode Command Line Tools (Swift 5.10+).
set -euo pipefail
cd "$(dirname "$0")/.."

CONFIG="${1:-release}"
SDK_ARGS=()

# From the macOS 27 SDK on, SwiftUI's @State is a macro whose plugin ships only with Xcode.
# With just the Command Line Tools, build against the newest older SDK that's installed.
DEV_DIR="$(xcode-select -p)"
if [ -z "${OSIRIS_SDK:-}" ] && ! find "$DEV_DIR" -name 'libSwiftUIMacros*' -print -quit 2>/dev/null | grep -q .; then
    SDK_VERSION="$(xcrun --show-sdk-version 2>/dev/null || echo 0)"
    if [ "${SDK_VERSION%%.*}" -ge 27 ] 2>/dev/null; then
        for sdk in $(ls -d "$DEV_DIR"/SDKs/MacOSX2[0-6]*.sdk "$DEV_DIR"/SDKs/MacOSX1[4-9]*.sdk 2>/dev/null | sort -r); do
            OSIRIS_SDK="$sdk"
            break
        done
        if [ -z "${OSIRIS_SDK:-}" ]; then
            echo "This Mac has the macOS $SDK_VERSION SDK without Xcode's SwiftUI macros, and no older SDK."
            echo "Install Xcode, or set OSIRIS_SDK to an older MacOSX SDK path."
            exit 1
        fi
        echo "Building with $OSIRIS_SDK (the SwiftUI macro plugin needs Xcode for newer SDKs)."
    fi
fi
if [ -n "${OSIRIS_SDK:-}" ]; then SDK_ARGS=(--sdk "$OSIRIS_SDK"); fi

swift build -c "$CONFIG" ${SDK_ARGS[@]+"${SDK_ARGS[@]}"} --product OsirisMU
BIN="$(swift build -c "$CONFIG" ${SDK_ARGS[@]+"${SDK_ARGS[@]}"} --show-bin-path)/OsirisMU"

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
