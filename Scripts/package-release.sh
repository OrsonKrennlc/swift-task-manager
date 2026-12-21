#!/bin/bash
# Packages build/TaskManager.app into a DMG and a PKG under build/dist.
# Usage: Scripts/package-release.sh
set -euo pipefail

cd "$(dirname "$0")/.."
ROOT="$PWD"
APP="$ROOT/build/TaskManager.app"
DIST="$ROOT/build/dist"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")"
NAME="TaskManager-${VERSION}"
DMG="$DIST/${NAME}.dmg"
PKG="$DIST/${NAME}.pkg"

if [ ! -d "$APP" ]; then
    echo "error: $APP not found; run Scripts/build-app.sh first" >&2
    exit 1
fi

rm -rf "$DIST"
mkdir -p "$DIST"

echo "▸ Building DMG…"
STAGE="$(mktemp -d "${TMPDIR:-/private/tmp}/tm-dmg.XXXXXX")"
trap 'rm -rf "$STAGE"' EXIT
ditto "$APP" "$STAGE/TaskManager.app"
ln -s /Applications "$STAGE/Applications"
hdiutil create -quiet -volname "TaskManager ${VERSION}" -srcfolder "$STAGE" \
    -fs HFS+ -format UDZO -ov "$DMG" >/dev/null

echo "▸ Building PKG…"
pkgbuild --quiet \
    --component "$APP" \
    --install-location /Applications \
    --identifier com.m1.TaskManager.pkg \
    --version "$VERSION" \
    "$PKG"

echo "▸ Verifying…"
hdiutil verify -quiet "$DMG"
mkdir -p "$STAGE/mnt"
diskutil image attach --nobrowse --readOnly --mountPoint "$STAGE/mnt" "$DMG" >/dev/null
codesign --verify --deep --strict "$STAGE/mnt/TaskManager.app"
diskutil eject "$STAGE/mnt" >/dev/null
EXPAND="$STAGE/pkg"
pkgutil --expand-full "$PKG" "$EXPAND" >/dev/null
codesign --verify --deep --strict "$EXPAND/Payload/TaskManager.app"

echo "✓ $DMG"
echo "✓ $PKG"
(cd "$DIST" && shasum -a 256 "${NAME}.dmg" "${NAME}.pkg")
