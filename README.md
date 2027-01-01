# TeleDrive for macOS

A native Swift 6 + SwiftUI macOS application for personal Telegram-powered cloud storage, backed by Telegram's official TDLib client library and SQLite.

**Current status: Phase 2 Complete (v0.3.0 — Telegram Storage Engine).**

## Architecture

TeleDrive is structured as a modular Swift 6 workspace with strict concurrency safety:

- **`TeleDriveCore`** (`Sources/TeleDriveCore/`):
  - **Security (`KeychainStore`, `CredentialsStore`)**: Stores Telegram `api_id`, `api_hash`, and a cryptographically random 32-byte TDLib database encryption key (`SecRandomCopyBytes`) in macOS Keychain (`kSecAttrAccessibleWhenUnlockedThisDeviceOnly`). Never stores session credentials in SQLite.
  - **Auth Domain (`TelegramAuthState`, `TelegramConnectionState`, `TelegramUserProfile`, `PhoneNumberValidator`, `TeleDriveError`)**: Strongly-typed authentication/connection state machines, E.164 phone normalization, and human-readable TDLib error & `FLOOD_WAIT` mapping.
  - **Telegram Engine (`TelegramService`, `TelegramStorageTransport`)**: Owns `TDLibClientManager` / `TDLibClient` (`TDLibKit` / `TDLibFramework 1.8.71-96f502d3`), decodes typed `Update` streams (`updateAuthorizationState`, `updateConnectionState`, `updateFile`, `updateMessageSendSucceeded`, `updateMessageSendFailed`, `updateDeleteMessages`, `updateNewMessage`), resolves Saved Messages via `createPrivateChat`, sends raw uncompressed documents via `sendMessage` (`InputMessageDocument` + `InputDocument(disableContentTypeDetection: true)`), downloads via `downloadFile`, and cancels via `deleteMessages` / `cancelDownloadFile`.
  - **SQLite Persistence (`SQLiteDatabase`, `StorageDatabase`)**: Native macOS `SQLite3` wrapper in WAL mode with foreign keys, parameterized queries, `BEGIN IMMEDIATE` transactions, and versioned `schema_migrations` (`storage_destinations`, `files`, `upload_queue`, `download_queue`, `sync_checkpoints`, `operation_history`).
  - **Storage Engine (`TelegramStorageIndex`, `UploadEngine`, `DownloadEngine`, `FileMetadataExtractor`)**:
    - Paginated initial backfill, incremental sync, and full reconciliation against Telegram chat history as the source of truth.
    - Duplicate detection by `remoteUniqueID` and `(name, size)`.
    - Streaming 1 MiB chunked SHA-256 checksums and owner-only (`0700`) file staging so multi-GB files (within Telegram's 2 GiB standard / 4 GiB Premium limits) never load into RAM.
    - Strict Telegram confirmation semantics (`updateMessageSendSucceeded` for uploads; atomic export + size/SHA-256 verification for downloads).
    - Cancellation, retry, network pause/resume, `FLOOD_WAIT` backoff, and app-restart recovery.
- **`TeleDrive`** (`Sources/TeleDrive/`):
  - **Storage Dashboard (`RootView`, `FileBrowserView`, `UploadsQueueView`, `DownloadsQueueView`, `StorageActivityView`)**: Finder-inspired sidebar with live transfer badges & storage overview, `NSOpenPanel` multi-file upload, drag-and-drop drop zone, `NSSavePanel` Save As & `~/Downloads` export, active/failed transfer strips, duplicate badges, and SQLite operation history.
  - **Authentication & Settings (`LoginView`, `SettingsView`)**: State-driven Telegram login flow, real account details, Keychain/encryption status, Light/Dark/System appearance, Sign Out, and Reset Account.
- **Tests (`Tests/TeleDriveTests/` & `Sources/TeleDriveVerification/`)**:
  - Swift Testing suites for Xcode (`Tests/TeleDriveTests/`) and a standalone SwiftPM verification runner (`TeleDriveVerification`) for macOS Command Line Tools environments.

## Development Roadmap & Status

- [x] **Phase 1 — Telegram Authentication** (`v0.2.0`)
  - [x] Real TDLib integration, API ID/Hash Keychain storage, phone/OTP/2FA flow, real `getMe()` profile, 32-byte Keychain DB encryption key, auto-restore on launch, logout & full account reset.
- [x] **Phase 2 — Telegram Storage Engine** (`v0.3.0`)
  - [x] Saved Messages storage destination with multi-channel-ready `StorageDestination` abstraction
  - [x] Real TDLib document uploads (`sendMessage` + `InputMessageDocument`) with `NSOpenPanel`, drag-and-drop, staging, progress via `updateFile`, confirmation via `updateMessageSendSucceeded`, cancellation, retry, network pause/resume, and `FLOOD_WAIT` handling
  - [x] Real TDLib downloads (`downloadFile`) with progress, cancellation, retry, `NSSavePanel`, native `~/Downloads` export, atomic writes, and size/SHA-256 integrity verification
  - [x] `TelegramStorageIndex` with paginated initial sync, incremental sync, full reconciliation, duplicate detection, and restart recovery
  - [x] SQLite persistence with versioned migrations and transactions
  - [x] Native SwiftUI Storage Dashboard (All Files, Recent, Uploads, Downloads, Activity)
- [ ] **Phase 3 — File Management**
  - [ ] Folder organization using local metadata, file rename, file deletion with Telegram message deletion, advanced sorting, file type filters, and multiple private storage channels
- [ ] **Phase 4 — Native macOS Experience**
  - [ ] Grid/list toggle, Quick Look preview, thumbnails, expanded keyboard shortcuts, native context menus, menu bar integration, and macOS notifications
- [ ] **Phase 5 — Database and Reliability**
  - [ ] Background sync scheduling, expanded migrations, structured error logging, and deeper transfer resilience
- [ ] **Phase 6 — Security Hardening**
  - [ ] Accidental deletion protection and full security audit
- [ ] **Phase 7 — Quality Assurance**
  - [ ] Expanded integration/UI tests, memory leak profiling, performance benchmarks, and Apple Silicon + Intel verification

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

### XcodeGen (Full macOS App Bundle)

```bash
brew install xcodegen
xcodegen generate
open TeleDrive.xcodeproj
```

## Remaining Limitations (Post-Phase 2)

- **Live Telegram verification:** End-to-end upload/download against live Telegram servers requires launching the app with your personal `api_id`, `api_hash`, and Telegram account credentials.
- **Large files:** Streaming SHA-256 and disk-to-disk staging prevent loading multi-GB files into memory and enforce Telegram's 2 GiB (standard) / 4 GiB (Premium) limits; live multi-GB transfer throughput depends on Telegram DC speed and local disk space for TDLib's cache.
- **Phase 3+ features:** Local folder hierarchy, remote file deletion from UI, renaming, Quick Look previews, and multi-channel switching are scheduled for Phases 3–4.
