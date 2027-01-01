#!/usr/bin/env bash
set -euo pipefail

VERSION="${1:-1.0.0}"
BUILD_NUMBER="${2:-101}"
ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
DIST_DIR="$ROOT_DIR/dist"
DMG_VERSIONED="$DIST_DIR/TeleDrive-${VERSION}.dmg"
DMG_LATEST="$DIST_DIR/TeleDrive.dmg"

if [ ! -f "$DMG_VERSIONED" ]; then
    echo "Error: $DMG_VERSIONED not found" >&2
    exit 1
fi

SHA_VERSIONED="$(shasum -a 256 "$DMG_VERSIONED" | awk '{print $1}')"
SHA_LATEST="$(shasum -a 256 "$DMG_LATEST" | awk '{print $1}')"
SIZE_BYTES="$(stat -f%z "$DMG_VERSIONED")"

cat > "$DIST_DIR/SHA256SUMS.txt" <<EOF
${SHA_VERSIONED}  TeleDrive-${VERSION}.dmg
${SHA_LATEST}  TeleDrive.dmg
EOF

echo "${SHA_VERSIONED}  TeleDrive-${VERSION}.dmg" > "$DIST_DIR/TeleDrive-${VERSION}.dmg.sha256"

# Generate Sparkle 2–compatible appcast.xml with real SHA-256 and file length
mkdir -p "$ROOT_DIR/docs"
PUB_DATE="$(LC_ALL=C date -u '+%a, %d %b %Y %H:%M:%S +0000')"
cat > "$ROOT_DIR/docs/appcast.xml" <<EOF
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle" xmlns:teledrive="https://teledrive.local/ns">
  <channel>
    <title>TeleDrive for macOS Updates</title>
    <language>en</language>
    <item>
      <title>TeleDrive ${VERSION}</title>
      <pubDate>${PUB_DATE}</pubDate>
      <sparkle:minimumSystemVersion>14.0</sparkle:minimumSystemVersion>
      <description>TeleDrive ${VERSION} Universal Binary (Apple Silicon + Intel) for macOS 14+. Includes real TDLib 1.8.71 Telegram authentication, Saved Messages &amp; private channel storage, virtual folders, Quick Look, Transfer Center, Menu Bar Extra, SQLite online backups, and Phase 6 security hardening. Note: Ad-hoc signed, not notarized.</description>
      <teledrive:sha256>${SHA_VERSIONED}</teledrive:sha256>
      <enclosure url="https://github.com/riyad-tech/TeleDrive/releases/download/v${VERSION}/TeleDrive-${VERSION}.dmg" sparkle:version="${BUILD_NUMBER}" sparkle:shortVersionString="${VERSION}" length="${SIZE_BYTES}" type="application/octet-stream" />
    </item>
  </channel>
</rss>
EOF

echo "==> Generated checksums and appcast.xml:"
cat "$DIST_DIR/SHA256SUMS.txt"
