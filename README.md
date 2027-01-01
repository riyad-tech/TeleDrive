# TeleDrive for macOS

A native **Swift 6 + SwiftUI** macOS personal cloud storage application backed by **Telegram's official TDLib (1.8.71)** and **SQLite**.

**Current release: `v1.0.0` (Universal Binary: Apple Silicon `arm64` + Intel `x86_64`).**

> **Distribution Notice:** TeleDrive `v1.0.0` is **ad-hoc signed** and **NOT notarized by Apple**. On first launch, right-click `TeleDrive.app` → **Open** → **Open**.

---

## Overview

TeleDrive turns your Telegram Saved Messages and private Telegram channels into a fast, native macOS file library — with nested virtual folders, instant SQLite-indexed search, native Quick Look previews, a unified Transfer Center, Menu Bar Extra, Keychain-backed credential security, and online SQLite backup/restore.

## Architecture

- **`TeleDriveCore`** (`Sources/TeleDriveCore/`):
  - **Authentication & Telegram Transport (`TelegramService`, `TelegramStorageTransport`, `TelegramAuthState`, `TeleDriveError`)**: Real TDLib 1.8.71 (`TDLibKit` / `TDLibFramework`) client lifecycle, phone/OTP/2FA flow, real `getMe()` profile resolution, Saved Messages + private channel discovery/creation, raw uncompressed document uploads (`InputDocument(disableContentTypeDetection: true)`), downloads, cancellation, and destination-authorized remote deletion.
  - **Security (`KeychainStore`, `CredentialsStore`, `FileSecurityGuard`)**: macOS Keychain storage (`kSecAttrAccessibleWhenUnlockedThisDeviceOnly`) for `api_id`, `api_hash`, and a random 32-byte TDLib database encryption key; path traversal sanitization, POSIX `lstat` symlink rejection, `0600`/`0700` local file permissions, and secret-redacting logs/errors.
  - **Storage & File Management (`TelegramStorageIndex`, `UploadEngine`, `DownloadEngine`, `FileManagerService`, `FileQueryEngine`, `PreviewCacheManager`)**: Paginated & incremental sync, multi-channel isolation with independent checkpoints, nested virtual folders, local display rename, SQLite-indexed search/sort/filter/pagination, streaming 1 MiB chunked SHA-256 verification, and 50 MB / 250 MB LRU Quick Look cache.
  - **Database & Reliability (`SQLiteDatabase`, `StorageDatabase`, `DatabaseBackupManager`, `BackgroundSyncScheduler`, `StorageMaintenanceService`, `RetryPolicy`, `StructuredLogger`)**: WAL-mode `SQLite3` with `PRAGMA integrity_check` / `foreign_key_check`, `wal_checkpoint`, `sqlite3_backup` online backups, versioned migrations (v1 & v2), orphan recovery, corruption quarantine, macOS sleep/wake-aware background sync, and `0600` rotating JSONL logs.
  - **macOS UX & Auto-Update Services (`AppPreferencesStore`, `DashboardSummary`, `TransferMetricsTracker`, `MacNotificationService`, `UpdateService`, `AppcastParser`, `SemanticVersion`)**: Local preferences (Light/Dark/System, favorites, pinned folders, recently opened MRU), real measurable transfer speeds, indexed dashboard totals, permission-aware `UNUserNotificationCenter` notifications, and Sparkle 2–compatible appcast update checks with mandatory SHA-256 verification.
- **`TeleDrive`** (`Sources/TeleDrive/`):
  - Native SwiftUI app with Finder-style `NavigationSplitView`, Overview Dashboard, Grid & List views, Breadcrumbs, drag-and-drop uploads & folder moves, Quick Look (`Space`) + `NSCache` thumbnails, File Details Inspector (`⌘I`), Transfer Center, `MenuBarExtra`, and Settings.

## Requirements

- **macOS 14.0 (Sonoma) or later** (Apple Silicon; Intel `x86_64` supported by `TDLibFramework`)
- **Swift 6.0+** (Xcode 16+ or macOS Command Line Tools for building from source)
- Internet connection and your own Telegram `api_id` & `api_hash` from [my.telegram.org](https://my.telegram.org)

## Installation & Uninstallation

### Install from DMG
1. Open `dist/TeleDrive.dmg` (or `dist/TeleDrive-1.0.0.dmg`).
2. Drag **TeleDrive.app** to **Applications**.
3. Launch **TeleDrive** from Applications. *(Because this build is ad-hoc signed and not notarized by Apple, right-click `TeleDrive.app` → **Open** → **Open** on first launch.)*

### Uninstall
1. Open **TeleDrive → Settings → Telegram Account** and click **Reset Account → Reset Everything** to sign out and clear Keychain secrets and local session files.
2. Quit TeleDrive and move `TeleDrive.app` to the Trash.
3. Optionally remove `~/Library/Application Support/TeleDrive`.

## Telegram API Configuration & Authentication

1. Sign in at [my.telegram.org](https://my.telegram.org) and open **API development tools** to create an application.
2. Copy your numeric **API ID** and **API Hash**.
3. Launch TeleDrive, click **Connect Telegram**, and enter your API ID and API Hash (stored securely in macOS Keychain).
4. Enter your international phone number (e.g. `+14155550100`), enter the Telegram login code, and enter your Two-Step Verification password if enabled.
5. On subsequent launches, TeleDrive automatically restores your encrypted TDLib session.

## Storage & File Management Guide

- **Upload:** Click **Upload (`⌘U`)** or drag and drop files onto the file browser. Files are validated (up to Telegram's 2 GiB standard / 4 GiB Premium limit), staged with `0600` permissions, and confirmed only upon Telegram's `updateMessageSendSucceeded`.
- **Download:** Click the download button for `~/Downloads` export or **Save As…** (`NSSavePanel`). Downloads export atomically via `.part` files with size and SHA-256 verification.
- **Virtual Folders & Local Rename:** Press `⌘N` to create nested virtual folders, drag files onto folders or breadcrumbs, or rename local display names (stored in SQLite; remote Telegram document filenames are preserved).
- **Quick Look (`Space`):** Press `Space` on any selected file to preview in macOS Quick Look (auto-caches files ≤50 MB; larger files prompt explicit download).
- **Multi-Channel Storage:** Click **+** next to **Destinations** in the sidebar to add an existing private Telegram channel or create a new private storage channel. Removing a channel from TeleDrive deletes local cache only — never remote Telegram messages.

## Keyboard Shortcuts

| Shortcut | Action |
| --- | --- |
| `⌘U` | Upload files (`NSOpenPanel`) |
| `⌘F` | Focus search field |
| `⌘N` | New virtual folder |
| `⌘I` | Toggle File Inspector |
| `Space` | Quick Look preview |
| `⌘1` | Grid view |
| `⌘2` | List view |
| `⌘R` | Sync with Telegram |

## Security & Backup Model

- **Keychain:** `api_id`, `api_hash`, and the 32-byte TDLib database encryption key are stored in macOS Keychain (`kSecAttrAccessibleWhenUnlockedThisDeviceOnly`).
- **Local Metadata & FileVault:** `teledrive.sqlite`, `-wal`/`-shm`, backups, preview cache, staging files, and logs enforce `0600`/`0700` owner-only permissions and never contain credentials. Enable **macOS FileVault** for full-disk encryption at rest of local metadata and caches.
- **Backup & Restore:** Export validated SQLite online backups or restore with confirmation (and automatic pre-restore safety snapshot) in **Settings → Reliability & Backup**.
- **Zero Third-Party Telemetry:** No analytics or telemetry are transmitted anywhere.

## Build, Verify & Package from Source

```bash
# Debug build & full 53-test verification + benchmark suite
swift build
swift run TeleDriveVerification

# Universal Binary Release build (arm64 + x86_64), packaging, checksums & full verification
./scripts/build-release.sh
./scripts/package-release.sh 1.0.0 101
./scripts/generate-checksums.sh 1.0.0 101
./scripts/verify-release.sh 1.0.0
```

## Auto-Update System & Limitations

- TeleDrive includes a native Sparkle 2–compatible Appcast XML updater (**TeleDrive → Check for Updates…** or **Settings → About → Check for Updates…**).
- Remote feeds must use **HTTPS** (`http://` is blocked), downloads are verified via **SHA-256**, and updates are **never installed silently**.
- **Public Production Requirement:** Before serving automatic updates publicly to end users, sign `TeleDrive.app` and `TeleDrive.dmg` with an Apple **Developer ID Application** certificate, notarize with `xcrun notarytool`, and sign the Sparkle appcast enclosures with an EdDSA key.

## Known Limitations (`v1.0.0`)

- **Not Notarized / Ad-Hoc Signed:** Apple Developer ID signing and notarization are excluded from this release.
- **Live Telegram E2E verification:** Automated tests verify all 53 unit, integration, reliability, security, auto-update, benchmark, and leak checks; interactive end-to-end verification against live Telegram servers requires launching `TeleDrive.app` with your personal Telegram credentials.
- **Notifications require `.app` bundle:** `UNUserNotificationCenter` banners only deliver when running the packaged `TeleDrive.app` bundle.
- **Virtual folders are Mac-local:** Stored in local SQLite and preserved across Telegram syncs.

See [CHANGELOG.md](CHANGELOG.md), [docs/RELEASE_NOTES_v1.0.0.md](docs/RELEASE_NOTES_v1.0.0.md), and [docs/GITHUB_RELEASE_v1.0.0.md](docs/GITHUB_RELEASE_v1.0.0.md) for release details.

## Direct Folder Upload & Universal Preview

- **Direct Folder Upload (`⌘⇧U` / `Upload Folder…` / Drag-and-Drop):** Recursively uploads nested directories while preserving the folder hierarchy in TeleDrive's local SQLite virtual folder tree (schema v3), including empty directories, filename collision disambiguation, batch progress, Cancel Folder Upload, and Retry Failed. *(Telegram itself stores each document flat in the destination chat; TeleDrive binds each Telegram message ID to its virtual folder locally.)*
- **Universal File Preview & Quick Look (`Space` / Double-Click / Inspector):** Supports images (PNG, JPG, HEIC, GIF, TIFF, WebP), documents (PDF, TXT, RTF, Office formats), and media (MP4, MOV, M4V, MP3, WAV, AAC) with cached instant preview, remote download progress, explicit confirmation for files over 50 MB, corrupt-file rejection, LRU cache eviction, and metadata fallback for unsupported formats.

## Developer & Support

- **Developed by Riyad Hasan** (shown in **About TeleDrive** and **Settings → About**).
- **Buy Me a Coffee** (*Link Coming Soon*): Visually present in **About TeleDrive** and **Settings → About** and strictly non-navigating until a verified `https://` donation URL is configured via `TeleDriveDonationURL` in `Info.plist`.

## Update Engine Notes

- TeleDrive includes a native Swift 6 Sparkle-appcast-compatible **Download-and-Verify** update engine (`AppcastParser` + `UpdateService`) enforcing HTTPS remote feeds, disk-space validation, byte-length validation, download cancellation, and mandatory SHA-256 verification before opening the verified `.dmg` for manual installation.
- **Limitation:** Because this release is ad-hoc signed and not notarized (and does not bundle Sparkle's `SPUUpdater` privileged installer), automatic silent in-place bundle replacement is intentionally not enabled; public automatic updates require Developer ID signing, notarization, and EdDSA feed signatures.
