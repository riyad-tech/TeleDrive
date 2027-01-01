#!/usr/bin/env bash
set -euo pipefail

# Developer ID Code Signing & Notarization Script for TeleDrive
# Requires:
#   DEVELOPER_ID_APPLICATION="Developer ID Application: Your Name (TEAMID)"
#   NOTARY_KEYCHAIN_PROFILE="TeleDrive-Notary" (configured via `xcrun notarytool store-credentials`)

APP_PATH="${1:-dist/TeleDrive.app}"
DMG_PATH="${2:-dist/TeleDrive.dmg}"
ENTITLEMENTS="Sources/TeleDrive/Resources/TeleDrive.entitlements"

if [ -z "${DEVELOPER_ID_APPLICATION:-}" ]; then
    echo "Error: Set DEVELOPER_ID_APPLICATION environment variable." >&2
    exit 1
fi

echo "==> Signing embedded TDLibFramework.framework with Hardened Runtime"
codesign --force --options runtime --timestamp \
    --sign "$DEVELOPER_ID_APPLICATION" \
    "$APP_PATH/Contents/Frameworks/TDLibFramework.framework"

echo "==> Signing TeleDrive.app with Hardened Runtime and entitlements"
codesign --force --options runtime --timestamp \
    --entitlements "$ENTITLEMENTS" \
    --sign "$DEVELOPER_ID_APPLICATION" \
    "$APP_PATH"

echo "==> Verifying codesign signature"
codesign --verify --deep --strict --verbose=2 "$APP_PATH"

if [ -n "${NOTARY_KEYCHAIN_PROFILE:-}" ] && [ -f "$DMG_PATH" ]; then
    echo "==> Signing DMG"
    codesign --force --timestamp --sign "$DEVELOPER_ID_APPLICATION" "$DMG_PATH"

    echo "==> Submitting to Apple Notary Service"
    xcrun notarytool submit "$DMG_PATH" \
        --keychain-profile "$NOTARY_KEYCHAIN_PROFILE" \
        --wait

    echo "==> Stapling notarization ticket"
    xcrun stapler staple "$DMG_PATH"
    xcrun stapler validate "$DMG_PATH"

    echo "==> Gatekeeper assessment"
    spctl --assess --type open --context context:primary-signature -vv "$DMG_PATH"
else
    echo "Skipping notarization: set NOTARY_KEYCHAIN_PROFILE and ensure $DMG_PATH exists."
fi
