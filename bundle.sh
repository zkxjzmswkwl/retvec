#!/usr/bin/env bash
set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$SCRIPT_DIR"

APP_NAME="RetVec"
BUNDLE_ID="com.retvec.app"
VERSION="1.0.0"
OUTPUT_DIR="${SCRIPT_DIR}/dist"
APP_PATH="${OUTPUT_DIR}/${APP_NAME}.app"

echo "Building release..."
swift build -c release

BINARY_PATH=".build/arm64-apple-macosx/release/retvec"
if [[ ! -f "$BINARY_PATH" ]]; then
  BINARY_PATH=".build/release/retvec"
fi
if [[ ! -f "$BINARY_PATH" ]]; then
  echo "Release binary not found. Tried arm64 and generic paths."
  exit 1
fi

echo "Creating app bundle at ${APP_PATH}"
rm -rf "$APP_PATH"
mkdir -p "${APP_PATH}/Contents/MacOS"
cp "$BINARY_PATH" "${APP_PATH}/Contents/MacOS/retvec"
chmod +x "${APP_PATH}/Contents/MacOS/retvec"

cat > "${APP_PATH}/Contents/Info.plist" << EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key>
  <string>${APP_NAME}</string>
  <key>CFBundleDisplayName</key>
  <string>${APP_NAME}</string>
  <key>CFBundleExecutable</key>
  <string>retvec</string>
  <key>CFBundleIdentifier</key>
  <string>${BUNDLE_ID}</string>
  <key>CFBundleVersion</key>
  <string>${VERSION}</string>
  <key>CFBundleShortVersionString</key>
  <string>${VERSION}</string>
  <key>NSHighResolutionCapable</key>
  <true/>
  <key>LSMinimumSystemVersion</key>
  <string>13.0</string>
</dict>
</plist>
EOF

echo "Created ${APP_PATH}"
echo ""
echo "To create a zip for sharing:"
echo "  cd dist && zip -r RetVec.zip RetVec.app && cd .."
echo "  → dist/RetVec.zip"
echo ""

ZIP_PATH="${OUTPUT_DIR}/RetVec.zip"
rm -f "$ZIP_PATH"
(cd "$OUTPUT_DIR" && zip -r -y RetVec.zip "${APP_NAME}.app")
echo "Created ${ZIP_PATH}"
