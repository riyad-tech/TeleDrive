# TeleDrive for macOS

A native Swift 6 + SwiftUI macOS application for personal Telegram-powered cloud storage, backed by Telegram's official TDLib client library and SQLite.

**Current status: Phase 3 Complete (v0.4.0 — Advanced File Management).**

## Architecture

TeleDrive is structured as a modular Swift 6 workspace with strict concurrency safety:

- **`TeleDriveCore`** (`Sources/TeleDriveCore/`):
  - **Security (`KeychainStore`, `CredentialsStore`)**: Stores Telegram `api_id`, `api_hash`, and a cryptographically random 32-byte TDLib database encryption key (`SecRandomCopyBytes`) in macOS Keychain (`kSecAttrAccessibleWhenUnlockedThisDeviceOnly`). Never stores session credentials in SQLite.
  - **Auth Domain (`TelegramAuthState`, `TelegramConnectionState`, `TelegramUserProfile`, `PhoneNumberValidator`, `TeleDriveError`)**: Strongly-typed authentication/connection state machines, E.164 phone normalization, and human-readable TDLib error & `FLOOD_WAIT` mapping.
  - **Telegram Engine (`TelegramService`, `TelegramStorageTransport`)**: Owns `TDLibClientManager` / `TDLibClient` (`TDLibKit` / `TDLibFramework 1.8.71-96f502d3`), decodes typed `Update` streams, resolves Saved Messages, discovers/creates private storage channels (`getChats`/`getSupergroup`/`createNewSupergroupChat`), sends raw uncompressed documents (`InputDocument(disableContentTypeDetection: true)`), downloads files (`downloadFile`), cancels transfers, and deletes confirmed remote messages (`deleteMessages(..., revoke: true)`).
  - **SQLite Persistence (`SQLiteDatabase`, `StorageDatabase`)**: Native macOS `SQLite3` wrapper in WAL mode with foreign keys, parameterized queries, `BEGIN IMMEDIATE` transactions, and versioned `schema_migrations`:
    - **v1:** `storage_destinations`, `files`, `upload_queue`, `download_queue`, `sync_checkpoints`, `operation_history`.
    - **v2:** `folders` (nested virtual folder hierarchy), `files.display_name` (local display name override distinct from Telegram's remote filename), `files.folder_id`, performance indexes, and transactional orphan metadata recovery (`recoverOrphanedMetadata`).
  - **Storage & File Management (`TelegramStorageIndex`, `UploadEngine`, `DownloadEngine`, `FileManagerService`, `FileQueryEngine`, `PreviewCacheManager`)**:
    - Paginated initial backfill, incremental sync, full deletion-reconcile sync (preserving local folder assignments & display names), and independent per-channel sync checkpoints.
    - Virtual folder hierarchy (nested folders, breadcrumbs, rename, safe delete reparenting), local display rename, bulk move, and confirmation-guarded remote Telegram deletion.
    - SQLite-indexed search (filename, display name, extension, MIME/type, size, date, current folder / current channel / all channels), sorting, and quick filters (Recent, Large Files, Duplicates).
    - Managed Quick Look preview cache (`0700`, 50 MB auto-preview limit, 250 MB LRU cap) so large files are never silently downloaded just to preview.
- **`TeleDrive`** (`Sources/TeleDrive/`):
  - **Finder-Style Interface (`RootView`, `FileBrowserView`, `FileInspectorView`, `DestinationSheetView`, `QuickLookPresenter`, `TransfersAndActivityView`)**: Sidebar with Library smart views & Multi-Channel Destinations, breadcrumb navigation with drag-and-drop onto folders/ancestors, Grid & List view toggle, Quick Look (`Space`) + native `QLThumbnailGenerator` thumbnails, File Details Inspector (`⌘I`), New Folder (`⇧⌘N`), multi-selection with bulk move/delete, native context menus, `NSOpenPanel` uploads (`⌘U`), `NSSavePanel` Save As, and drag-and-drop uploads.
- **Tests (`Tests/TeleDriveTests/` & `Sources/TeleDriveVerification/`)**:
  - Swift Testing suites for Xcode and a standalone SwiftPM verification runner (`TeleDriveVerification`) for macOS Command Line Tools environments.

## Development Roadmap & Status

- [x] **Phase 1 — Telegram Authentication** (`v0.2.0`)
  - [x] Real TDLib integration, API ID/Hash Keychain storage, phone/OTP/2FA flow, real `getMe()` profile, 32-byte Keychain DB encryption key, auto-restore on launch, logout & full account reset.
- [x] **Phase 2 — Telegram Storage Engine** (`v0.3.0`)
  - [x] Saved Messages storage destination, real TDLib uploads/downloads with progress/cancellation/retry/network pause-resume/`FLOOD_WAIT` handling, SQLite persistence, streaming SHA-256, and atomic verified downloads.
- [x] **Phase 3 — Advanced File Management** (`v0.4.0`)
  - [x] Nested virtual folders, breadcrumbs, rename, safe delete reparenting, and drag-and-drop between folders
  - [x] Local display rename (distinct from remote Telegram document filename), multi-select, bulk move, and confirmation-guarded remote Telegram deletion
  - [x] SQLite-indexed search engine (filename, extension, type, size, date, folder/channel/all scopes), sorting, and smart filters (Recent, Large Files, Duplicates)
  - [x] Native macOS Quick Look (`QLPreviewPanel` + `Space` shortcut), `QLThumbnailGenerator` thumbnails, and managed 50 MB / 250 MB LRU preview cache
  - [x] Multi-channel private Telegram storage destinations with independent sync checkpoints and safe local-only removal
  - [x] SQLite Migration v1 → v2 preserving existing data + orphan metadata recovery
  - [x] Finder-style sidebar, Grid & List views, File Details Inspector (`⌘I`), and native context menus
- [ ] **Phase 4 — Native macOS Experience**
  - [ ] Menu bar integration, macOS notifications, refined animations, and expanded keyboard navigation
- [ ] **Phase 5 — Database and Reliability**
  - [ ] Background sync scheduling, structured error logging, and deeper crash/transfer recovery
- [ ] **Phase 6 — Security Hardening**
  - [ ] Full security audit and enhanced safeguards
- [ ] **Phase 7 — Quality Assurance**
  - [ ] Expanded integration/UI tests, memory leak checks, performance benchmarks, and Apple Silicon + Intel verification

## Requirements

- macOS 14.0 or later (Apple Silicon or Intel)
- Swift 6.0+ (Xcode 16+ or macOS Command Line Tools)
- Internet connection
- Your own Telegram `api_id` and `api_hash` from [my.telegram.org](https://my.telegram.org)

## Build & Verify

```bash
swift build
swift run TeleDriveVerification
```

> **Note:** `TDLibFramework` `1.8.71-96f502d3` is prebuilt against macOS 15.0, so linking with deployment target macOS 14.0 emits benign linker version warnings from `TDLibFramework.framework`. On machines with only Command Line Tools (without full Xcode), use `swift run TeleDriveVerification` to run the full unit and integration test suite.

## Known Limitations (Post-Phase 3)

- **Virtual folders are local to this Mac:** Telegram Saved Messages and private channels do not natively support per-document folder trees; virtual folders and local display names are stored in TeleDrive's local SQLite database and preserved across Telegram syncs.
- **Live Telegram verification:** End-to-end live channel creation, uploads, downloads, and remote message deletion against Telegram servers require launching the app with your personal `api_id`, `api_hash`, and Telegram account credentials.
- **Large file Quick Look:** Files larger than 50 MB are intentionally not auto-downloaded into the Quick Look cache; download them first to preview locally.
- **Phase 4+ features:** Menu bar extra, native macOS user notifications, background sync scheduler, and Intel cross-compilation verification are scheduled for Phases 4–7.
