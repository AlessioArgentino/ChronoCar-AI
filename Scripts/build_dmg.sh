#!/usr/bin/env bash
# Copyright 2026 Alessio Argentino
# SPDX-License-Identifier: Apache-2.0
#
# Packages dist/ChronoCar.dmg (UDZO) with the built .app and an Applications
# symlink, then mounts and verifies the bundle before detaching.

set -euo pipefail
cd "$(dirname "$0")/.."

APP_NAME="ChronoCar"
STAGING_DIR="dist/dmg-staging"
DMG_PATH="dist/${APP_NAME}.dmg"

Scripts/build_app.sh

echo "==> Staging DMG contents"
rm -rf "$STAGING_DIR"
mkdir -p "$STAGING_DIR"
cp -R "dist/${APP_NAME}.app" "$STAGING_DIR/"
ln -s /Applications "$STAGING_DIR/Applications"

echo "==> Creating DMG"
rm -f "$DMG_PATH"
hdiutil create -volname "$APP_NAME" -srcfolder "$STAGING_DIR" -ov -format UDZO "$DMG_PATH"

echo "==> Mounting and verifying"
MOUNT_POINT=$(hdiutil attach "$DMG_PATH" -nobrowse | grep -o '/Volumes/.*' | head -n 1)
trap 'hdiutil detach "$MOUNT_POINT" -quiet || true' EXIT

test -x "$MOUNT_POINT/${APP_NAME}.app/Contents/MacOS/ChronoCarApp"
codesign --verify "$MOUNT_POINT/${APP_NAME}.app"
echo "DMG verified: $DMG_PATH"

rm -rf "$STAGING_DIR"