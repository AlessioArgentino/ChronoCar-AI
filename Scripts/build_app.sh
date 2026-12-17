#!/usr/bin/env bash
# Copyright 2026 Alessio Argentino
# SPDX-License-Identifier: Apache-2.0
#
# Builds the release binary, assembles dist/ChronoCar.app (Info.plist, icon,
# ad-hoc codesign) for local distribution.

set -euo pipefail
cd "$(dirname "$0")/.."

APP_NAME="ChronoCar"
BUNDLE_ID="com.chronocar.app"
VERSION="1.0.0"

echo "==> Building release binary"
swift build -c release --product ChronoCarApp
BIN_PATH=$(swift build -c release --product ChronoCarApp --show-bin-path)

APP_DIR="dist/${APP_NAME}.app"
rm -rf "$APP_DIR"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"
cp "$BIN_PATH/ChronoCarApp" "$APP_DIR/Contents/MacOS/ChronoCarApp"

echo "==> Generating app icon"
ICONSET_DIR=".build/${APP_NAME}.iconset"
rm -rf "$ICONSET_DIR"
swift Scripts/generate_icon.swift "$ICONSET_DIR"
iconutil -c icns "$ICONSET_DIR" -o "$APP_DIR/Contents/Resources/${APP_NAME}.icns"

echo "==> Writing Info.plist"
cat > "$APP_DIR/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key>
    <string>ChronoCarApp</string>
    <key>CFBundleIdentifier</key>
    <string>${BUNDLE_ID}</string>
    <key>CFBundleName</key>
    <string>${APP_NAME}</string>
    <key>CFBundleDisplayName</key>
    <string>${APP_NAME}</string>
    <key>CFBundleShortVersionString</key>
    <string>${VERSION}</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleIconFile</key>
    <string>${APP_NAME}.icns</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSCameraUsageDescription</key>
    <string>ChronoCar uses the camera to detect race cars and count finish-line crossings.</string>
    <key>NSCameraUseContinuityCameraDeviceType</key>
    <true/>
    <key>NSHumanReadableCopyright</key>
    <string>Copyright 2026 Alessio Argentino</string>
</dict>
</plist>
PLIST

echo "==> Ad-hoc codesigning"
codesign --force --deep --sign - "$APP_DIR"
codesign --verify --verbose=2 "$APP_DIR"

echo "Built $APP_DIR"