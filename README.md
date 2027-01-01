# TeleDrive for macOS

A native Swift 6 + SwiftUI macOS application for personal Telegram-powered cloud storage, backed by Telegram's official TDLib client library and SQLite.

**Current status: Phase 4 Complete (v0.5.0 — Premium Native macOS Experience).**

## Architecture

TeleDrive is structured as a modular Swift 6 workspace with strict concurrency safety:

- **`TeleDriveCore`** (`Sources/TeleDriveCore/`):
  - **Security (`KeychainStore`, `CredentialsStore`)**: Stores Telegram `api_id`, `api_hash`, and a cryptographically random 32-byte TDLib database encryption key (`SecRandomCopyBytes`) in macOS Keychain (`kSecAttrAccessibleWhenUnlockedThisDeviceOnly`). Never stores session credentials in SQLite.
  - **Auth Domain (`TelegramAuthState`, `TelegramConnectionState`, `TelegramUserProfile`, `PhoneNumberValidator`, `TeleDriveError`)**: Strongly-typed authentication/connection state machines, E.164 phone normalization, and human-readable TDLib error & `FLOOD_WAIT` mapping.
  - **Telegram Engine (`TelegramService`, `TelegramStorageTransport`)**: Owns `TDLibClientManager` / `TDLibClient` (`TDLibKit` / `TDLibFramework 1.8.71-96f502d3`), decodes typed `Update` streams, resolves Saved Messages, discovers/creates private storage channels, sends raw uncompressed documents (`InputDocument(disableContentTypeDetection: true)`), downloads files, cancels transfers, and deletes confirmed remote messages.
  - **SQLite Persistence (`SQLiteDatabase`, `StorageDatabase`)**: Native macOS `SQLite3` wrapper in WAL mode with foreign keys, parameterized queries, `BEGIN IMMEDIATE` transactions, versioned migrations (v1 & v2), and orphan metadata recovery.
  - **Storage & File Management (`TelegramStorageIndex`, `UploadEngine`, `DownloadEngine`, `FileManagerService`, `FileQueryEngine`, `PreviewCacheManager`)**: Paginated & incremental sync, multi-channel isolation, virtual folders, local display rename, SQLite-indexed search/sort/filter, and managed 50 MB / 250 MB LRU Quick Look preview cache.
  - **UX & Desktop Services (`AppPreferencesStore`, `DashboardSummary`, `TransferMetricsTracker`, `MacNotificationService`)**: Local preference persistence (theme, view mode, sort order, favorites, pinned folders, recently opened MRU, notifications, menu bar extra), real measurable bytes/sec transfer speeds (never fabricated), indexed storage dashboard aggregation (never inventing Telegram quotas), and permission-aware macOS `UNUserNotificationCenter` alerts.
- **`TeleDrive`** (`Sources/TeleDrive/`):
  - **Design System (`TeleDriveDesignSystem`)**: Native adaptive Light/Dark/System tokens, `TeleDriveMetricCard`, `TeleDriveSectionHeader`, `TeleDriveStatusPill`, VoiceOver labels, and reduced-motion support.
  - **Main Window & Navigation (`TeleDriveApp`, `RootView`, `DashboardView`, `FileBrowserView`, `TransferCenterView`, `FileInspectorView`, `DestinationSheetView`, `MenuBarExtraView`)**: Customizable toolbar, collapsible `NavigationSplitView`, Overview Dashboard, unified Transfer Center, Quick Access (Favorites, Pinned Folders, Recently Opened), Quick Look (`Space`) + `NSCache`-cached `QLThumbnailGenerator` thumbnails, memoized SQLite queries, and a native macOS `MenuBarExtra`.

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
  - [x] Native macOS design system (Light/Dark/System, adaptive AppKit colors, VoiceOver labels, reduced motion)
  - [x] Overview Dashboard (indexed files & size clearly distinguished from Telegram quota, active/failed transfers, destinations, quick access, recent activity)
  - [x] Native `MenuBarExtra` (connection status, active transfers, recent files, upload, open window, quit)
  - [x] Native macOS `UNUserNotificationCenter` alerts (upload/download completed/failed, connection lost/restored) respecting permissions
  - [x] Dedicated Transfer Center with filter tabs and real measurable transfer speeds (`TransferMetricsTracker`)
  - [x] Quick Access (Favorites, Pinned Folders, Recently Opened MRU) persisted locally
  - [x] Native keyboard shortcuts (`⌘U`, `⌘F`, `⌘N`, `⌘I`, `Space`, `⌘1`, `⌘2`, `⌘R`), customizable toolbar, memoized SQLite queries, and `NSCache` thumbnails
- [ ] **Phase 5 — Database and Reliability**
  - [ ] Background sync scheduler, structured file logging, deeper transfer recovery, and integrity audits
- [ ] **Phase 6 — Security Hardening**
  - [ ] Comprehensive security review and hardened safeguards
- [ ] **Phase 7 — Quality Assurance**
  - [ ] Expanded integration/UI tests, memory leak checks, performance benchmarks, and Apple Silicon + Intel verification

## Build & Verify

```bash
swift build
swift run TeleDriveVerification
```

## Known Limitations (Post-Phase 4)

- **Notifications require a `.app` bundle:** `UNUserNotificationCenter` delivers banners only when TeleDrive is launched as a bundled macOS `.app` (e.g. via XcodeGen/Xcode); `MacNotificationService` safely no-ops when running the raw SwiftPM binary via `swift run`.
- **Live Telegram verification:** End-to-end live Telegram auth, uploads, downloads, and private channel creation require running TeleDrive with your personal `api_id`, `api_hash`, and Telegram account.
- **No fabricated quota or speeds:** Dashboard displays indexed file totals (not Telegram's server-side account quota), and Transfer Center displays transfer speed only after ≥0.5s of measured byte progress.
