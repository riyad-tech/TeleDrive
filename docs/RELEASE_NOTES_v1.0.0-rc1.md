# TeleDrive v1.0.0-rc1 Release Notes

**Release Candidate 1** for macOS 14.0+ (Swift 6 + SwiftUI + TDLib 1.8.71 + SQLite).

## Highlights

- **Real Telegram Integration (TDLib 1.8.71):** Personal account authentication (API ID/Hash, phone, OTP, 2FA), Saved Messages + private storage channels, uncompressed document uploads, verified downloads, and live progress updates.
- **Native macOS File Management:** Nested virtual folders, breadcrumbs, Grid & List views, instant SQLite-indexed search/sort/filter, native Quick Look (`Space`) with cached thumbnails, File Details Inspector (`⌘I`), multi-select bulk actions, Overview Dashboard, Transfer Center, and Menu Bar Extra.
- **Reliability & Security:** Keychain-backed credentials and 32-byte TDLib DB encryption key, SQLite WAL with integrity checks, online backups/restore with pre-restore safety snapshots, path-traversal and symlink guards, `0600`/`0700` local file permissions, and secret-redacting structured logs.

## Verification Status

- **Automated Verification Suite:** 50 passed, 0 failed (Phases 1–7 including 10,000-file SQLite benchmarks, 25 MiB streaming SHA-256 benchmark, memory-leak checks, and security tests).
- **Live Telegram E2E:** Pending interactive verification with your personal Telegram `api_id`, `api_hash`, and account credentials.
- **Code Signing & Notarization:** Packaged as an ad-hoc signed development build (`dist/TeleDrive.app` & `dist/TeleDrive.dmg`). Use `scripts/sign-and-notarize.sh` with your Apple Developer ID certificate and notarytool profile for Gatekeeper-notarized public distribution.
