# TeleDrive v1.0.0 Release Notes

**TeleDrive 1.0.0** for macOS 14.0+ (Universal Binary: Apple Silicon `arm64` + Intel `x86_64`).

> **Important Distribution Notice:** This release is **ad-hoc signed** and **NOT notarized by Apple** (Apple Developer ID signing and notarization were explicitly excluded from this release). On first launch, right-click `TeleDrive.app` → **Open** → **Open**.

## What's New in 1.0.0

- **Universal Binary (`arm64` + `x86_64`):** Built for both Apple Silicon and Intel Macs, embedding the universal `TDLibFramework.framework` (`1.8.71-96f502d3`).
- **Sparkle 2–Compatible Auto-Update System:** Native Swift 6 `AppcastParser`, `SemanticVersion`, `UpdateService`, and `UpdateSheetView` supporting HTTPS (and local dev) Sparkle 2 appcast feeds, release notes display, streaming download progress, mandatory SHA-256 verification, and user-controlled installation (never silently installs unverified updates).
- **Reproducible Release Automation:** Full build, packaging, verification, and checksum pipeline (`scripts/build-release.sh`, `scripts/package-release.sh`, `scripts/verify-release.sh`, `scripts/generate-checksums.sh`).
- **Complete Feature Set (Phases 1–7):**
  - Real TDLib 1.8.71 Telegram authentication (API ID/Hash, phone, OTP, 2FA, Keychain + 32-byte DB encryption key, auto-restore, logout & reset).
  - Real Saved Messages & private channel storage engine with uncompressed uploads, verified atomic downloads, progress, cancel, retry, network pause/resume, and `FLOOD_WAIT` backoff.
  - Nested virtual folders, breadcrumbs, Grid/List views, SQLite-indexed search/sort/filter/pagination, Quick Look (`Space`) + cached thumbnails, File Details Inspector (`⌘I`), Overview Dashboard, Transfer Center, and Menu Bar Extra.
  - SQLite WAL health checks, online backups/restore with pre-restore safety snapshots, corruption quarantine, sleep/wake-aware background sync, and `FileSecurityGuard` hardening.

## Known Limitations

- **Not Notarized / Ad-Hoc Signed:** Public Gatekeeper-trusted distribution and trusted public Sparkle updates require Developer ID Application signing, Apple notarization, and EdDSA appcast signatures.
- **Live Telegram E2E Testing:** Automated verification covers 53 unit, integration, security, benchmark, and leak tests; live end-to-end verification against Telegram's production servers requires signing in interactively with your personal Telegram account and API credentials.
- **Virtual Folders:** Stored in local SQLite metadata and preserved across Telegram syncs.
