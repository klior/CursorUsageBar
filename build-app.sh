#!/usr/bin/env bash
set -euo pipefail

APP_NAME="CursorUsageBar"
APP_BUNDLE="${APP_NAME}.app"
CONTENTS_DIR="${APP_BUNDLE}/Contents"
MACOS_DIR="${CONTENTS_DIR}/MacOS"

echo "Building ${APP_NAME} (release)..."
ARCH="$(uname -m)"
if [ -d "${APP_BUNDLE}" ]; then
    BACKUP_TIMESTAMP="$(date "+%Y%m%d-%H%M%S")"
    BACKUP_BUNDLE="${APP_NAME}-${BACKUP_TIMESTAMP}.app"
    echo "Backing up existing ${APP_BUNDLE} to ${BACKUP_BUNDLE}..."
    mv "${APP_BUNDLE}" "${BACKUP_BUNDLE}"
fi
mkdir -p "${MACOS_DIR}"

swiftc \
    -O \
    -parse-as-library \
    -target "${ARCH}-apple-macosx13.0" \
    -framework SwiftUI \
    -framework AppKit \
    -framework WebKit \
    -framework Security \
    -framework ServiceManagement \
    -lsqlite3 \
    Sources/CursorUsageBar/*.swift \
    -o "${MACOS_DIR}/${APP_NAME}"

BUILD_TIMESTAMP="$(date "+%Y-%m-%d %H:%M:%S %Z")"

cat > "${CONTENTS_DIR}/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleExecutable</key>
    <string>CursorUsageBar</string>
    <key>CFBundleIdentifier</key>
    <string>com.cursorusagebar.app</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>CursorUsageBar</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>BuildTimestamp</key>
    <string>${BUILD_TIMESTAMP}</string>
    <key>LSMinimumSystemVersion</key>
    <string>13.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSAppleEventsUsageDescription</key>
    <string>CursorUsageBar uses Automation to focus an existing Cursor Dashboard tab in your browser instead of opening duplicate tabs.</string>
</dict>
</plist>
PLIST

codesign --force --deep --sign - "${APP_BUNDLE}"

echo "Built ${PWD}/${APP_BUNDLE}"
echo "Launch with: open ${PWD}/${APP_BUNDLE}"
