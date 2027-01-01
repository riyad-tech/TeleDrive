#!/usr/bin/env bash
set -euo pipefail

VERSION="${1:-1.0.0-rc1}"
BUILD_NUMBER="${2:-100}"
ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
DIST_DIR="$ROOT_DIR/dist"
APP_DIR="$DIST_DIR/TeleDrive.app"
DMG_STAGE="$DIST_DIR/dmg-stage"
DMG_PATH="$DIST_DIR/TeleDrive-${VERSION}.dmg"
DMG_SYMLINK="$DIST_DIR/TeleDrive.dmg"

BINARY_PATH="${BINARY_PATH:-$ROOT_DIR/.build/apple/Products/Release/TeleDrive}"
if [ ! -f "$BINARY_PATH" ]; then
    BINARY_PATH="$ROOT_DIR/.build/arm64-apple-macosx/release/TeleDrive"
fi
if [ ! -f "$BINARY_PATH" ]; then
    echo "Error: Release binary not found. Run 'swift build -c release' first." >&2
    exit 1
fi

TDLIB_FW="$ROOT_DIR/.build/artifacts/tdlibframework/TDLibFramework/TDLibFramework.xcframework/macos-arm64_x86_64/TDLibFramework.framework"
if [ ! -d "$TDLIB_FW" ]; then
    echo "Error: TDLibFramework.framework not found at $TDLIB_FW" >&2
    exit 1
fi

echo "==> Packaging TeleDrive ${VERSION} (build ${BUILD_NUMBER})"
rm -rf "$APP_DIR" "$DMG_STAGE" "$DMG_PATH" "$DMG_SYMLINK"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Frameworks" "$APP_DIR/Contents/Resources"

cp "$BINARY_PATH" "$APP_DIR/Contents/MacOS/TeleDrive"
chmod 755 "$APP_DIR/Contents/MacOS/TeleDrive"

# Embed TDLibFramework.framework and configure rpath
cp -R "$TDLIB_FW" "$APP_DIR/Contents/Frameworks/TDLibFramework.framework"
install_name_tool -add_rpath "@executable_path/../Frameworks" "$APP_DIR/Contents/MacOS/TeleDrive" 2>/dev/null || true

# Copy AppIcon.icns
cp "$ROOT_DIR/Sources/TeleDrive/Resources/AppIcon.icns" "$APP_DIR/Contents/Resources/AppIcon.icns"

# Generate Info.plist
cat > "$APP_DIR/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleDisplayName</key>
    <string>TeleDrive</string>
    <key>CFBundleExecutable</key>
    <string>TeleDrive</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>com.riyad.TeleDrive</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>TeleDrive</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${VERSION}</string>
    <key>CFBundleVersion</key>
    <string>${BUILD_NUMBER}</string>
    <key>LSApplicationCategoryType</key>
    <string>public.app-category.productivity</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
</dict>
</plist>
EOF

# Ad-hoc sign locally for Apple Silicon execution (use scripts/sign-and-notarize.sh for Developer ID distribution)
codesign --force --sign - "$APP_DIR/Contents/Frameworks/TDLibFramework.framework"
codesign --force --sign - --entitlements "$ROOT_DIR/Sources/TeleDrive/Resources/TeleDrive.entitlements" "$APP_DIR"

echo "==> Verifying binary architectures and linked frameworks"
lipo -info "$APP_DIR/Contents/MacOS/TeleDrive"
otool -L "$APP_DIR/Contents/MacOS/TeleDrive" | head -n 12

echo "==> Creating TeleDrive.dmg"
mkdir -p "$DMG_STAGE"
cp -R "$APP_DIR" "$DMG_STAGE/TeleDrive.app"
ln -s /Applications "$DMG_STAGE/Applications"
cat > "$DMG_STAGE/Install TeleDrive.txt" <<EOF
TeleDrive ${VERSION} for macOS
==============================

Installation:
1. Drag TeleDrive.app into the Applications folder.
2. Launch TeleDrive from Applications.
   (For unsigned development builds: right-click TeleDrive.app -> Open -> Open.)
3. Create your Telegram API ID and API Hash at https://my.telegram.org and sign in.

Uninstallation:
1. In TeleDrive Settings, click "Reset Account" to clear local session data and Keychain entries.
2. Quit TeleDrive and drag TeleDrive.app to the Trash.
3. Optionally remove ~/Library/Application Support/TeleDrive.
EOF

hdiutil create -volname "TeleDrive ${VERSION}" -srcfolder "$DMG_STAGE" -ov -format UDZO "$DMG_PATH"
cp "$DMG_PATH" "$DMG_SYMLINK"
rm -rf "$DMG_STAGE"

echo "==> Release artifacts ready:"
ls -lh "$APP_DIR" "$DMG_PATH" "$DMG_SYMLINK"
