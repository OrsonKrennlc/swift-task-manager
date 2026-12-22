#!/bin/bash
# Builds TaskManager.app (app + privileged helper + LaunchDaemon plist) into ./build.
# Usage: Scripts/build-app.sh [--open]
set -euo pipefail

cd "$(dirname "$0")/.."
ROOT="$PWD"
APP="$ROOT/build/TaskManager.app"
CONFIG="${CONFIG:-release}"

echo "▸ Compiling (${CONFIG})…"
# SwiftPM stamps the binaries with the deployment target as the load-command sdk version (e.g. sdk 14.0
# when the package targets macOS 14). macOS 26/27 keys the Liquid Glass appearance off that SDK field:
# binaries linked against an older SDK get the legacy look. Keep minos at the deployment target but stamp
# the real SDK version so the app adopts the current system appearance while still running on macOS 14.
SDK_VERSION="$(xcrun --sdk macosx --show-sdk-version 2>/dev/null || sw_vers -productVersion)"
swift build -c "$CONFIG" -Xlinker -platform_version -Xlinker macos -Xlinker 14.0 -Xlinker "$SDK_VERSION"

BIN="$(swift build -c "$CONFIG" --show-bin-path)"

echo "▸ Assembling bundle…"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Library/LaunchDaemons"

cp "$BIN/TaskManager" "$APP/Contents/MacOS/TaskManager"
cp "$BIN/TaskManagerHelper" "$APP/Contents/MacOS/TaskManagerHelper"
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
cp "$ROOT/Resources/LaunchDaemons/com.m1.TaskManager.helper.plist" \
   "$APP/Contents/Library/LaunchDaemons/com.m1.TaskManager.helper.plist"
printf 'APPL????' > "$APP/Contents/PkgInfo"

echo "▸ Rendering icon…"
ICONSET="$ROOT/build/AppIcon.iconset"
rm -rf "$ICONSET"
swift "$ROOT/Scripts/make-icon.swift" "$ICONSET"
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"

if [ -f "$ROOT/Resources/Localizable.xcstrings" ]; then
    echo "▸ Compiling string catalog…"
    xcrun xcstringstool compile "$ROOT/Resources/Localizable.xcstrings" \
        --output-directory "$APP/Contents/Resources" >/dev/null
fi

echo "▸ Signing (ad-hoc)…"
codesign --force --sign - --identifier com.m1.TaskManager.helper "$APP/Contents/MacOS/TaskManagerHelper"
codesign --force --sign - --identifier com.m1.TaskManager "$APP"

codesign --verify --verbose=2 "$APP" 2>&1 | sed 's/^/  /'

echo "✓ Built $APP"
if [ "${1:-}" = "--open" ]; then
    open "$APP"
fi
