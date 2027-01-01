#!/usr/bin/env bash
set -euo pipefail

VERSION="${1:-1.0.0}"
ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
DIST_DIR="$ROOT_DIR/dist"
APP_DIR="$DIST_DIR/TeleDrive.app"
DMG_PATH="$DIST_DIR/TeleDrive-${VERSION}.dmg"

echo "==> 1. Verifying Info.plist & bundle metadata"
plutil -lint "$APP_DIR/Contents/Info.plist"
BUNDLE_ID="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$APP_DIR/Contents/Info.plist")"
SHORT_VER="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP_DIR/Contents/Info.plist")"
[ "$BUNDLE_ID" = "com.riyad.TeleDrive" ] || { echo "Unexpected bundle ID: $BUNDLE_ID" >&2; exit 1; }
[ "$SHORT_VER" = "$VERSION" ] || { echo "Unexpected version: $SHORT_VER (expected $VERSION)" >&2; exit 1; }
echo "  Bundle ID: $BUNDLE_ID | Version: $SHORT_VER"

echo "==> 2. Verifying binary architectures & embedded TDLibFramework linkage"
lipo -info "$APP_DIR/Contents/MacOS/TeleDrive"
lipo -info "$APP_DIR/Contents/Frameworks/TDLibFramework.framework/TDLibFramework"
otool -L "$APP_DIR/Contents/MacOS/TeleDrive" | grep -q "TDLibFramework" && echo "  TDLibFramework linkage confirmed"

echo "==> 3. Verifying codesign integrity"
codesign --verify --deep --strict --verbose=1 "$APP_DIR"

echo "==> 4. Verifying DMG mount & contents"
MOUNT_POINT="$(mktemp -d /tmp/teledrive-dmg-verify.XXXXXX)"
hdiutil attach "$DMG_PATH" -mountpoint "$MOUNT_POINT" -nobrowse -readonly >/dev/null
trap 'hdiutil detach "$MOUNT_POINT" -quiet 2>/dev/null || true; rmdir "$MOUNT_POINT" 2>/dev/null || true' EXIT
[ -d "$MOUNT_POINT/TeleDrive.app" ] || { echo "Missing TeleDrive.app inside DMG" >&2; exit 1; }
[ -L "$MOUNT_POINT/Applications" ] || { echo "Missing Applications symlink inside DMG" >&2; exit 1; }
echo "  DMG mounted cleanly and contains TeleDrive.app + Applications symlink"
hdiutil detach "$MOUNT_POINT" -quiet
trap - EXIT
rmdir "$MOUNT_POINT"

echo "==> 5. Verifying native arm64 launch (and x86_64 via Rosetta if present)"
python3 - "$APP_DIR/Contents/MacOS/TeleDrive" <<'PY'
import subprocess, sys, time
binary = sys.argv[1]
for label, cmd in [("arm64", [binary]), ("x86_64 (Rosetta)", ["arch", "-x86_64", binary])]:
    p = subprocess.Popen(cmd, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    time.sleep(2.0)
    alive = p.poll() is None
    if alive:
        p.terminate()
        try: p.wait(timeout=3)
        except subprocess.TimeoutExpired: p.kill()
    err = p.stderr.read().decode(errors="replace").strip()
    print(f"  Launch [{label}]: running={alive} exit={p.returncode}")
    if not alive:
        if err: print(f"    stderr: {err[:300]}")
        sys.exit(1)
PY

echo "==> Release verification PASSED for TeleDrive ${VERSION}"
