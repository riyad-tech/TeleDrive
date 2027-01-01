# TeleDrive for macOS

A native Swift 6 + SwiftUI macOS application for personal Telegram-powered cloud storage, backed by Telegram's official TDLib client library and SQLite.

**Current status: Phase 6 Complete (v0.7.0 — Security Hardening & Privacy Audit).**

## Architecture

TeleDrive is structured as a modular Swift 6 workspace with strict concurrency safety:

- **`TeleDriveCore`** (`Sources/TeleDriveCore/`):
  - **Security (`KeychainStore`, `CredentialsStore`, `FileSecurityGuard`)**:
    - Keychain storage (`kSecAttrAccessibleWhenUnlockedThisDeviceOnly`) for `api_id`, `api_hash`, and a random 32-byte TDLib database encryption key (`SecRandomCopyBytes`).
    - Redacted `CustomStringConvertible`/`CustomDebugStringConvertible` on `TelegramAPICredentials` and `LogSanitizer` scrubbing on both logs and raw TDLib errors.
    - `FileSecurityGuard` enforcing filename sanitization (blocking `..`, NUL bytes, control characters, hidden dotfiles, path separators), strict base-directory containment, POSIX `lstat` symlink rejection, owner-only permissions (`0700` directories / `0600` files), and system-directory / self-restore blocking.
  - **Auth & Telegram Engine (`TelegramService`, `TelegramStorageTransport`)**: Real TDLib 1.8.71 (`TDLibKit` / `TDLibFramework`), encrypted local TDLib database, phone/OTP/2FA flow, private-channel-only discovery/creation, raw uncompressed document uploads, downloads, and destination-authorized remote deletion.
  - **SQLite Persistence & Reliability (`SQLiteDatabase`, `StorageDatabase`, `DatabaseBackupManager`, `BackgroundSyncScheduler`, `StorageMaintenanceService`, `RetryPolicy`, `StructuredLogger`)**: Native `SQLite3` in WAL mode with `0600` permissions on DB/WAL/SHM/backups, `PRAGMA integrity_check` / `foreign_key_check`, online `sqlite3_backup`, corruption quarantine, sleep/wake-aware background sync, and `0600` rotating JSONL logs.
  - **Storage, File Management & UX (`TelegramStorageIndex`, `UploadEngine`, `DownloadEngine`, `FileManagerService`, `FileQueryEngine`, `PreviewCacheManager`, `AppPreferencesStore`, `DashboardSummary`, `TransferMetricsTracker`, `MacNotificationService`)**.
- **`TeleDrive`** (`Sources/TeleDrive/`):
  - Native SwiftUI app with Light/Dark/System design system, Overview Dashboard, Finder-style File Browser (virtual folders, breadcrumbs, Grid/List, Quick Look `Space` + `NSCache` thumbnails, File Inspector `⌘I`), unified Transfer Center, `MenuBarExtra`, macOS notifications, privacy controls, and Settings Reliability & Backup UI.

## Security & Privacy Model

- **Keychain & TDLib Encryption:** Telegram `api_id`, `api_hash`, and the 32-byte TDLib database encryption key are stored in macOS Keychain (`kSecAttrAccessibleWhenUnlockedThisDeviceOnly`). TDLib encrypts its own local session/message database using that key.
- **SQLite Metadata & FileVault:** TeleDrive's local SQLite metadata database (`teledrive.sqlite`), WAL/SHM sidecars, backups, preview cache, staged uploads, and logs are protected with owner-only `0600` file / `0700` directory POSIX permissions and **never store Telegram credentials or session secrets**. Because `teledrive.sqlite` uses system `libsqlite3` (not SQLCipher), **enabling macOS FileVault full-disk encryption is strongly recommended** for encryption at rest of local metadata, cached previews, and exported backups.
- **File & Destination Safeguards:**
  - All untrusted filenames from Telegram are sanitized against path traversal and dotfiles before staging, caching, or downloading.
  - Symbolic links are rejected via POSIX `lstat` on uploads, downloads, preview cache, SQLite database open, and backup/restore paths.
  - Remote Telegram deletion requires both explicit user confirmation (`confirmed: true`) and verification that the target `chatID` is a registered TeleDrive destination.
  - Local destination removal deletes only local SQLite cache/checkpoints and never touches remote Telegram messages.
- **Zero Third-Party Telemetry:** TeleDrive sends no analytics or telemetry to any third-party servers. Recently opened file tracking can be disabled and all local caches/logs can be cleared in Settings.

## Dependency & Supply Chain Audit

| Dependency | Pinned Revision / Version | License | Notes |
| --- | --- | --- | --- |
| `Swiftgram/TDLibKit` | `73744738e652b68b00a74bf0e74b97beffc85115` (`Package.resolved`) | MIT | Swift wrapper over TDLib JSON interface |
| `Swiftgram/TDLibFramework` | `1.8.71-96f502d3` (`4f99fd1ead1681a36ab03bab7cac4423d3dee9d7`) | Boost Software License 1.0 (TDLib) | Prebuilt XCFramework binary from Swiftgram GitHub Releases; verify checksums or build TDLib from source for high-assurance releases |
| System `SQLite3`, `Security`, `CryptoKit`, `QuickLookUI`, `QuickLookThumbnailing`, `UserNotifications` | Apple macOS SDK | Apple SDK | Zero third-party Swift/C dependencies beyond TDLibKit/TDLibFramework |

## Development Roadmap & Status

- [x] **Phase 1 — Telegram Authentication** (`v0.2.0`)
- [x] **Phase 2 — Telegram Storage Engine** (`v0.3.0`)
- [x] **Phase 3 — Advanced File Management** (`v0.4.0`)
- [x] **Phase 4 — Premium Native macOS Experience** (`v0.5.0`)
- [x] **Phase 5 — Database Reliability & Recovery** (`v0.6.0`)
- [x] **Phase 6 — Security Hardening & Privacy Audit** (`v0.7.0`)
  - [x] `FileSecurityGuard` (path traversal sanitization, `lstat` symlink blocking, `0600`/`0700` permissions, unsafe download & restore path validation)
  - [x] `0600` enforcement on SQLite DB, WAL/SHM, backups, staged uploads, preview cache, and logs
  - [x] Redacted `TelegramAPICredentials` descriptions and sanitized TDLib error messages
  - [x] Registered-destination authorization check before remote Telegram deletion
  - [x] Configurable recent-file history toggle & one-click Clear Local Caches in Settings
  - [x] Dependency & supply chain audit documented
- [ ] **Phase 7 — Quality Assurance**
  - [ ] Expanded integration/UI tests, memory leak checks, performance benchmarks, and Apple Silicon + Intel build verification

## Build & Verify

```bash
swift build
swift run TeleDriveVerification
```
