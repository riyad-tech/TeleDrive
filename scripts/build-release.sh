#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

SWIFT_FLAGS="${SWIFT_BUILD_FLAGS:-}"
UNIVERSAL_DIR="$ROOT_DIR/.build/universal"
mkdir -p "$UNIVERSAL_DIR"

echo "==> Building Apple Silicon (arm64) Release binary..."
swift build -c release $SWIFT_FLAGS --arch arm64 --product TeleDrive

echo "==> Building Intel (x86_64) Release binary..."
swift build -c release $SWIFT_FLAGS --arch x86_64 --product TeleDrive

ARM_BIN="$ROOT_DIR/.build/arm64-apple-macosx/release/TeleDrive"
X86_BIN="$ROOT_DIR/.build/x86_64-apple-macosx/release/TeleDrive"
OUT_BIN="$UNIVERSAL_DIR/TeleDrive"

echo "==> Combining into Universal Binary with lipo..."
lipo -create -output "$OUT_BIN" "$ARM_BIN" "$X86_BIN"
lipo -info "$OUT_BIN"
echo "==> Universal Binary ready at $OUT_BIN"
