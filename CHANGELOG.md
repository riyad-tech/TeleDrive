# Changelog

All notable changes to TeleDrive for macOS are documented in this file.

## [Unreleased]

### New Features & Enhancements
- **Direct Recursive Folder Upload (`Upload Folder…`, `⌘⇧U`, and Drag-and-Drop Folders):** Added `FolderUploadCoordinator` and SQLite schema migration v3 (`upload_queue_folder_batches`) to recursively enumerate nested directories, create matching local virtual folders (including empty directories), disambiguate filename collisions, preserve hierarchy across sync and restart, and provide batch progress, Cancel Folder Upload, and Retry Failed controls.
- **Universal File Preview & Advanced Quick Look:** Upgraded `PreviewCacheManager` (`PreviewFormatKind` classification, live download progress, disk-space validation, corrupt/0-byte file rejection, explicit large-file download confirmation, cancellation on file switch, and LRU eviction), `QuickLookPresenter` (Spacebar toggle/dismissal, multi-file navigation, `InlineQuickLookView`), and added `FilePreviewSheet` with double-click preview in both Grid and List views.
- **Double-Click Preview Fix (Grid & List):** Fixed macOS SwiftUI `Table` swallowing cell double-clicks by attaching `.contextMenu(forSelectionType:menu:primaryAction:)` on `Table`, upgraded Grid card double-click to `highPriorityGesture(TapGesture(count: 2))` with `.contentShape(Rectangle())`, and added duplicate-preview suppression in `AppModel.previewFile(_:)`.
- **Update Engine Hardening:** Added `UpdateService.cancelDownload()` with `.part` cleanup, disk-space validation, downloaded byte-length validation against `expectedLength`, strict `<channel>` appcast XML validation, and clear manual-DMG-installation messaging in `UpdateSheetView`.
- **Developer Branding Restoration:** Polished **About TeleDrive** window and **Settings → About** with `Developed by Riyad Hasan`, `Buy Me a Coffee` button, and non-navigating `Link Coming Soon` caption, plus quick-access info button in the sidebar footer.
- Expanded automated verification suite to 64 tests (`64 passed, 0 failed`), zero Swift 6 compiler warnings.

### Bug Fixes & Reliability
- **Fixed critical launch crash after Telegram API configuration (`SIGTRAP` / `_dispatch_assert_queue_fail`):** Bridged `TDLibClientManager.createClient` through a strictly `nonisolated` `@Sendable` update handler so TDLib background queue callbacks never trip Swift 6 `@MainActor` runtime isolation assertions.
- **Fixed startup freeze at 99.7% CPU:** Resolved `MenuBarExtra` KVO binding feedback loop in `TeleDriveApp` and moved SQLite health checks and disk usage scans off the main thread into staged async `AppModel.bootstrap()`.
- **Hardened TDLib startup & shutdown:** Moved all startup Keychain reads off `@MainActor` into detached background tasks (preventing `SecurityAgent` Keychain prompts from ever freezing the main thread on ad-hoc builds), consolidated database encryption key lookup into a single cached read, added an in-flight `isStarting` guard to prevent duplicate TDLib clients, guarded existing encrypted `td.binlog` databases against silent key rotation, added a bounded 15-second startup watchdog with a non-blocking Retry banner in `RootView`, and moved `closeClients()` off the main thread during app termination.
- **Brand identity redesign:** Replaced app icon with minimal geometric symbol-only `AppIcon.icns` (`TeleDrive-AppIcon-1024.png`) and separate Light/Dark adaptive `TeleDrive` wordmark lockup and SVG brand assets.
- Expanded automated verification suite to 58 tests (`58 passed, 0 failed`), zero Swift 6 compiler warnings.

## [1.0.0] — 2027-01-01

### Final Release Completion
- Added Universal Binary (`arm64` + `x86_64`) release build pipeline via `scripts/build-release.sh` (`lipo -create`).
- Implemented Sparkle 2–compatible native Swift 6 Auto-Update system (`SemanticVersion`, `AppcastParser`, `UpdateService`, `UpdateSheetView`) with HTTPS enforcement, mandatory SHA-256 verification, release notes display, download progress, and user-controlled installation.
- Added automated release verification (`scripts/verify-release.sh`: Info.plist, `lipo`, `otool`, `codesign`, DMG mount check, and dual-architecture launch verification) and checksum/appcast generation (`scripts/generate-checksums.sh`).
- Expanded verification suite to 53 automated tests (`53 passed, 0 failed`), zero Swift 6 compiler warnings.
- Prepared complete GitHub Release artifacts, checksums, `docs/appcast.xml`, and `docs/RELEASE_NOTES_v1.0.0.md`. *(Ad-hoc signed; Apple Developer ID signing and notarization excluded.)*

## [1.0.0-rc1] — 2027-01-01

### Phase 7 — Final QA, Release Engineering & Distribution
- Added `com.apple.security.files.downloads.read-write` entitlement for sandboxed `~/Downloads` export.
- Added SQLite `LIMIT`/`OFFSET` pagination support to `FileQueryEngine` for low-memory browsing at 10,000+ indexed files.
- Added performance benchmarks (100, 1,000, and 10,000 indexed files + 25 MiB streaming SHA-256) and memory-leak deallocation checks (`50 passed, 0 failed`).
- Generated original macOS `AppIcon.icns` (16×16 through 1024×1024) via `scripts/generate-icon.swift` + `iconutil`.
- Added release packaging (`scripts/package-release.sh`) and Developer ID signing/notarization (`scripts/sign-and-notarize.sh`) scripts, producing `dist/TeleDrive.app` and `dist/TeleDrive.dmg`.

### Phase 6 — Security Hardening & Privacy Audit (`401f174`)
- Added `FileSecurityGuard` enforcing filename sanitization, path traversal containment, POSIX `lstat` symlink rejection, `0600`/`0700` owner-only permissions, and system-directory / self-restore blocking.
- Enforced `0600` permissions on SQLite DB, WAL/SHM sidecars, backups, staged uploads, preview cache, and diagnostic logs.
- Added redacted `CustomStringConvertible`/`CustomDebugStringConvertible` on `TelegramAPICredentials` and `LogSanitizer` redaction on TDLib errors.
- Added registered-destination authorization check before remote Telegram message deletion.
- Added configurable recent-file history toggle and one-click Clear Local Caches in Settings.

### Phase 5 — Database Reliability & Recovery (`db87b91`)
- Added `PRAGMA integrity_check`, `PRAGMA foreign_key_check`, `PRAGMA wal_checkpoint`, `PRAGMA optimize`, transient `SQLITE_BUSY`/`SQLITE_LOCKED` retries, and C `sqlite3_backup` online backups.
- Added `DatabaseBackupManager` (validation, schema compatibility checks, rotation, confirmation-guarded restore with pre-restore safety snapshot, corruption quarantine).
- Added `BackgroundSyncScheduler` (connection-aware, macOS sleep/wake-aware, exponential backoff + jitter), `RetryPolicy`, `TransferErrorClassifier`, `DiskSpaceValidator`, `StorageMaintenanceService`, and `StructuredLogger`.

### Phase 4 — Premium Native macOS Experience (`e2f83b3`)
- Created native macOS design system (`TeleDriveDesignSystem`) with Light/Dark/System themes, VoiceOver labels, and reduced-motion support.
- Built Overview Dashboard (`DashboardView`), unified Transfer Center (`TransferCenterView`) with real measurable transfer speeds (`TransferMetricsTracker`), and `MenuBarExtra` (`MenuBarExtraView`).
- Added `AppPreferencesStore` (favorites, pinned folders, recently opened MRU), `MacNotificationService` (`UNUserNotificationCenter`), keyboard shortcuts (`⌘U`, `⌘F`, `⌘N`, `⌘I`, `Space`, `⌘1`, `⌘2`, `⌘R`), memoized SQLite queries, and `NSCache` thumbnails.

### Phase 3 — Advanced File Management (`c71e136`)
- Added SQLite Migration v2 (`folders` table, `files.display_name`, `files.folder_id`, indexes) and `recoverOrphanedMetadata`.
- Implemented nested virtual folders, breadcrumbs, drag-and-drop between folders, local display rename, bulk move, and confirmation-guarded remote deletion.
- Built `FileQueryEngine`, `FileManagerService`, `PreviewCacheManager` (50 MB auto-preview limit, 250 MB LRU cap), `QuickLookPresenter`, `FileInspectorView`, and `DestinationSheetView` for multi-channel private Telegram storage.

### Phase 2 — Telegram Storage Engine (`db39471`)
- Implemented `TelegramStorageTransport`, real TDLib 1.8.71 document upload/download/cancel/history APIs, `SQLiteDatabase` + `StorageDatabase` (Migration v1), `TelegramStorageIndex`, `UploadEngine`, `DownloadEngine`, streaming SHA-256 verification, `NSOpenPanel`/`NSSavePanel`, and drag-and-drop uploads.

### Phase 1 — Telegram Authentication (`8b5e037`)
- Restructured workspace into `TeleDriveCore`, `TeleDrive`, `TeleDriveTests`, and `TeleDriveVerification`.
- Implemented real TDLib 1.8.71 authentication (API ID/Hash, phone, OTP + resend, 2FA + hint, `getMe()` profile), Keychain storage + 32-byte TDLib database encryption key, auto-restore on launch, logout, and full account reset.
