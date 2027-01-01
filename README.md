# TeleDrive for macOS

A native Swift 6 + SwiftUI macOS application for personal Telegram-powered cloud storage, backed by Telegram's official TDLib client library and SQLite.

**Current status: Phase 5 Complete (v0.6.0 — Database Reliability & Recovery).**

## Architecture

TeleDrive is structured as a modular Swift 6 workspace with strict concurrency safety:

- **`TeleDriveCore`** (`Sources/TeleDriveCore/`):
  - **Security (`KeychainStore`, `CredentialsStore`)**: Stores Telegram `api_id`, `api_hash`, and a cryptographically random 32-byte TDLib database encryption key (`SecRandomCopyBytes`) in macOS Keychain (`kSecAttrAccessibleWhenUnlockedThisDeviceOnly`). Never stores session credentials in SQLite.
  - **Auth Domain (`TelegramAuthState`, `TelegramConnectionState`, `TelegramUserProfile`, `PhoneNumberValidator`, `TeleDriveError`)**: Strongly-typed authentication/connection state machines, E.164 phone normalization, and human-readable TDLib error & `FLOOD_WAIT` mapping.
  - **Telegram Engine (`TelegramService`, `TelegramStorageTransport`)**: Owns `TDLibClientManager` / `TDLibClient` (`TDLibKit` / `TDLibFramework 1.8.71-96f502d3`), decodes typed `Update` streams, resolves Saved Messages, discovers/creates private storage channels, sends raw uncompressed documents (`InputDocument(disableContentTypeDetection: true)`), downloads files, cancels transfers, and deletes confirmed remote messages.
  - **SQLite Persistence (`SQLiteDatabase`, `StorageDatabase`)**: Native macOS `SQLite3` wrapper in WAL mode with foreign keys, `busy_timeout`, transient `SQLITE_BUSY`/`SQLITE_LOCKED` retries, `BEGIN IMMEDIATE` transactions, `PRAGMA integrity_check` / `foreign_key_check`, `PRAGMA wal_checkpoint`, `PRAGMA optimize`, native C `sqlite3_backup` online backups, versioned migrations (v1 & v2), and orphan metadata recovery.
  - **Reliability & Recovery (`DatabaseBackupManager`, `BackgroundSyncScheduler`, `StorageMaintenanceService`, `RetryPolicy`, `TransferErrorClassifier`, `DiskSpaceValidator`, `StructuredLogger`)**:
    - Online SQLite backups with integrity validation, schema version compatibility checks, backup rotation, confirmation-guarded restore (with pre-restore safety snapshot), and corruption quarantine (never silently discarding user data).
    - Connection-aware and macOS sleep/wake-aware background incremental synchronization with exponential backoff + jitter.
    - Disk space validation before staging uploads or exporting downloads, recoverable vs. permanent error classification, and orphaned staging cleanup.
    - Structured `OSLog` + rotating `0600` JSONL diagnostic logging with automatic secret redaction (`LogSanitizer` scrubs API hashes, passwords, OTP codes, and tokens).
  - **Storage, File Management & UX (`TelegramStorageIndex`, `UploadEngine`, `DownloadEngine`, `FileManagerService`, `FileQueryEngine`, `PreviewCacheManager`, `AppPreferencesStore`, `DashboardSummary`, `TransferMetricsTracker`, `MacNotificationService`)**.
- **`TeleDrive`** (`Sources/TeleDrive/`):
  - **Native macOS UI (`TeleDriveApp`, `RootView`, `DashboardView`, `FileBrowserView`, `TransferCenterView`, `FileInspectorView`, `DestinationSheetView`, `MenuBarExtraView`, `SettingsView`, `QuickLookPresenter`)**: Adaptive Light/Dark/System design system, customizable toolbar, Overview Dashboard, unified Transfer Center, Quick Look (`Space`) + `NSCache` thumbnails, `MenuBarExtra`, macOS sleep/wake & termination lifecycle hooks, and Settings Reliability & Backup controls.

## Migration & Recovery Behavior

- **Schema Migrations:** Applied transactionally via `schema_migrations` (`v1`: core storage & transfer tables; `v2`: virtual folders, local display names, indexes). Existing Phase 1–2 rows are preserved in place, and restoring a `v1` backup automatically migrates it forward to `v2`.
- **Crash & Restart Recovery:** Any upload or download left in `.inProgress` from a crash or unexpected shutdown is transitioned to `.failed` on launch with an explicit retry prompt — TeleDrive never assumes a pending transfer succeeded without Telegram confirmation.
- **Corruption Quarantine & Safe Restore:** Corrupted databases are moved to `*.corrupted-<timestamp>.sqlite` (with `-wal`/`-shm` sidecars) rather than deleted. Restoring from a backup requires explicit confirmation and first saves a `*.pre-restore-<timestamp>.sqlite` safety snapshot.
- **Graceful Shutdown:** On `NSApplication.willTerminateNotification`, TeleDrive stops background sync tasks, runs `PRAGMA wal_checkpoint(TRUNCATE)`, and cleanly closes TDLib clients.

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

## Development Roadmap & Status

- [x] **Phase 1 — Telegram Authentication** (`v0.2.0`)
- [x] **Phase 2 — Telegram Storage Engine** (`v0.3.0`)
- [x] **Phase 3 — Advanced File Management** (`v0.4.0`)
- [x] **Phase 4 — Premium Native macOS Experience** (`v0.5.0`)
- [x] **Phase 5 — Database Reliability & Recovery** (`v0.6.0`)
  - [x] SQLite `PRAGMA integrity_check`, `foreign_key_check`, WAL checkpointing, `PRAGMA optimize`, busy retry handling, and corruption quarantine
  - [x] Online SQLite backup (`sqlite3_backup`), validation, rotation, schema compatibility checks, and confirmation-guarded restore with pre-restore safety snapshot
  - [x] Interrupted upload/download crash recovery and sync checkpoint recovery
  - [x] Connection-aware & sleep/wake-aware `BackgroundSyncScheduler` with exponential backoff + jitter
  - [x] `RetryPolicy`, `TransferErrorClassifier`, `DiskSpaceValidator`, and `StorageMaintenanceService` (disk usage monitoring & orphaned staging cleanup)
  - [x] `StructuredLogger` (`OSLog` + rotating `0600` JSONL) with automatic `LogSanitizer` secret redaction
- [ ] **Phase 6 — Security Hardening**
  - [ ] Comprehensive security audit, hardened temp-file handling, and deletion/session safeguards
- [ ] **Phase 7 — Quality Assurance**
  - [ ] Expanded integration/UI tests, memory leak checks, performance benchmarks, and Apple Silicon + Intel verification

## Build & Verify

```bash
swift build
swift run TeleDriveVerification
```

## Known Limitations (Post-Phase 5)

- **Database restore reload:** Restoring a backup replaces the on-disk SQLite file safely with a pre-restore snapshot; restarting TeleDrive is recommended after a restore so all in-memory SQLite handles reopen the restored file cleanly.
- **Notifications require a `.app` bundle:** `UNUserNotificationCenter` delivers banners only when TeleDrive is launched as a bundled macOS `.app` (via XcodeGen/Xcode); `MacNotificationService` safely no-ops when run via `swift run`.
- **Live Telegram verification:** End-to-end live Telegram auth, sync, uploads, and downloads require launching with your personal `api_id`, `api_hash`, and Telegram account.
