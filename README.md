<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="Sources/TeleDrive/Resources/Brand/TeleDrive-Logo-Dark.svg" />
    <source media="(prefers-color-scheme: light)" srcset="Sources/TeleDrive/Resources/Brand/TeleDrive-Logo-Light.svg" />
    <img alt="TeleDrive" src="Sources/TeleDrive/Resources/Brand/TeleDrive-Logo-Light.svg" width="256" />
  </picture>
</p>

<h3 align="center">Native macOS cloud storage powered by Telegram, built with Swift 6 and SwiftUI.</h3>

<p align="center">
  <strong>Developed by Riyad Hasan</strong> · macOS 14+ · Universal Binary (Apple Silicon <code>arm64</code> &amp; Intel <code>x86_64</code>)
</p>

---

## Overview

**TeleDrive** is a native macOS desktop application that turns your Telegram **Saved Messages** and private Telegram channels into an organized personal cloud drive. Built directly on **Swift 6**, **SwiftUI**, **TDLib (1.8.71)**, **SQLite**, and **macOS Keychain**, TeleDrive combines real Telegram storage with local virtual folders, universal Quick Look previews, and crash-resilient transfer queues—with zero third-party telemetry.

## Verified Features

- **Native macOS Interface:** Built with SwiftUI `NavigationSplitView`, adaptive Light/Dark/System appearance, Finder-inspired sidebar, Grid & List views, File Inspector, Menu Bar Extra, and keyboard shortcuts (`⌘U`, `⌘⇧U`, `⌘F`, `⌘N`, `⌘I`, `Space`, `⌘1`, `⌘2`, `⌘R`).
- **Real Telegram Storage Engine (TDLib):** Direct Telegram authentication (API ID/Hash, phone number, OTP, 2FA password), Saved Messages storage, and multi-channel private storage destinations with independent sync checkpoints.
- **Direct File & Recursive Folder Upload:** Upload individual files (`⌘U`), entire nested folders (`⌘⇧U`), or drag-and-drop files and folders directly into the browser. Preserves nested folder hierarchies locally in SQLite (schema v3), including empty directories, filename collision disambiguation, batch progress, cancellation, and retry.
- **Virtual Folder Organization & Instant Search:** Nested virtual folders, breadcrumbs, local display-name renaming, multi-select bulk move/delete with confirmation, duplicate detection, and indexed SQLite search/sorting/filtering (benchmarked at 10,000 indexed files).
- **Universal File Preview & Quick Look:** Double-click any file in Grid or List view or press `Space` to preview Images (PNG, JPG, HEIC, GIF, TIFF, WebP), Documents (PDF, TXT, RTF, Office formats), and Media (MP4, MOV, M4V, MP3, WAV, AAC), with live remote download progress, explicit confirmation for files over 50 MB, corrupt-file rejection, LRU cache eviction, and a metadata fallback panel for unsupported formats.
- **Transfer Center & Reliability:** Persistent SQLite upload/download queues, streaming SHA-256 verification, atomic file exports, crash recovery on restart, online SQLite backup/restore (`sqlite3_backup`), WAL checkpointing, and `PRAGMA integrity_check`.
- **Keychain Credential Security:** Stores Telegram `api_id`, `api_hash`, and the 32-byte TDLib database encryption key exclusively in macOS Keychain (`kSecAttrAccessibleWhenUnlockedThisDeviceOnly`), with `0600`/`0700` owner-only local file permissions and symlink/path-traversal guards.
- **Universal Binary (`arm64` + `x86_64`):** Packaged as a fat macOS binary embedding a Universal `TDLibFramework.framework`.
- **Sparkle-Compatible Update Download & Verification:** Native Swift 6 appcast parser (`AppcastParser`) and download engine (`UpdateService`) enforcing HTTPS remote feeds, disk-space checks, byte-length checks, cancellation, and mandatory SHA-256 verification before opening the verified `.dmg` for manual installation.

## Important Disclosures & Current Limitations

- **Ad-Hoc Signed & Not Notarized:** The distributed `v1.0.0` DMG is ad-hoc signed and **not** signed with an Apple Developer ID or notarized by Apple. On first launch, macOS Gatekeeper may require right-clicking **TeleDrive.app → Open** (or allowing it in **System Settings → Privacy & Security**). Rebuilt ad-hoc binaries may also trigger a one-time macOS Keychain permission prompt.
- **Manual DMG Updates Only:** TeleDrive uses a **download-and-verify** update flow rather than automatic in-place Sparkle bundle replacement. Public automatic updates require Developer ID signing, Apple notarization, and EdDSA feed signatures.
- **Telegram Authentication Required:** Live upload, download, sync, and remote preview operations require signing into your own Telegram account using an `api_id` and `api_hash` from [my.telegram.org](https://my.telegram.org).
- **Intel Compatibility Verification:** The `x86_64` slice is built, linked, and launch-verified via Rosetta 2 on Apple Silicon; runtime verification on physical Intel Mac hardware has not yet been performed.
- **Telegram Folder Architecture:** Telegram Saved Messages and private channels store documents flat; TeleDrive maintains the nested virtual folder tree locally in SQLite and binds confirmed Telegram message IDs to their virtual folders across sync and restart.

## System Requirements

- **Operating System:** macOS 14.0 (Sonoma) or later
- **Processor:** Apple Silicon (`arm64`) or Intel (`x86_64`)
- **Telegram Credentials:** Personal `api_id` and `api_hash` from [my.telegram.org](https://my.telegram.org)

## Installation

1. Download **`TeleDrive-1.0.0.dmg`** and **`SHA256SUMS.txt`** from the GitHub Releases page.
2. Verify the SHA-256 checksum before mounting:
   ```bash
   shasum -a 256 TeleDrive-1.0.0.dmg
   ```
   Expected checksum for Build 108:
   ```text
   0c4b47d7ad729bfea980fd11b2543750efa4119ab83b7f403a11920593b4ef4d
   ```
3. Open `TeleDrive-1.0.0.dmg` and drag **TeleDrive.app** into **Applications**.
4. Because the build is ad-hoc signed, right-click **TeleDrive.app → Open** on first launch.

## Telegram API Configuration

1. Visit [https://my.telegram.org](https://my.telegram.org) and sign in with your Telegram account.
2. Open **API development tools** and create a desktop application to obtain your **`api_id`** and **`api_hash`**.
3. Launch TeleDrive, click **Connect Telegram**, enter your `api_id` and `api_hash`, and sign in with your phone number, login code, and (if enabled) Two-Step Verification password.
4. Your API credentials and TDLib database encryption key are stored in **macOS Keychain** and never leave your Mac.

## Build from Source

### Prerequisites
- macOS 14+ with Swift 6.0+ (Xcode 16+ or Swift 6 Command Line Tools)

### Debug Build & Automated Tests
```bash
swift build
swift run TeleDriveVerification
```
Latest verified result: **64 passed, 0 failed** (zero Swift 6 compiler warnings).

### Universal Release Build & DMG Packaging
```bash
./scripts/build-release.sh
./scripts/package-release.sh 1.0.0 108
./scripts/generate-checksums.sh 1.0.0 108
./scripts/verify-release.sh 1.0.0
```

## Project Structure

```text
TeleDrive/
├── Package.swift                      # Swift 6 package manifest (TDLibKit dependency)
├── Sources/
│   ├── TeleDriveCore/                 # Platform-independent core engine
│   │   ├── Database/                  # SQLite3 wrapper, migrations (v1–v3), health & WAL
│   │   ├── Models/                    # Core file, folder, and destination models
│   │   ├── Reliability/               # Backups, retry policy, maintenance, structured logging
│   │   ├── Security/                  # KeychainStore, CredentialsStore, FileSecurityGuard
│   │   ├── Storage/                   # UploadEngine, FolderUploadCoordinator, DownloadEngine, PreviewCacheManager
│   │   ├── Telegram/                  # TDLib TelegramService, auth & connection state machine
│   │   ├── Updates/                   # AppcastParser, SemanticVersion, UpdateService
│   │   └── UX/                        # AppPreferencesStore, StartupState, TeleDriveBrandInfo
│   ├── TeleDrive/                     # Native macOS SwiftUI application
│   │   ├── App/                       # TeleDriveApp, RootView
│   │   ├── Core/                      # AppModel
│   │   ├── DesignSystem/              # TeleDriveDesignSystem, TeleDriveBrandView
│   │   ├── Features/                  # Auth, Dashboard, Files, Preview, Settings, Transfers, Updates
│   │   └── Resources/                 # AppIcon.icns, Brand SVGs, TeleDrive.entitlements
│   └── TeleDriveVerification/         # 64-test automated verification & benchmark suite
├── scripts/                           # Build, packaging, checksum, and verification scripts
├── docs/                              # Brand guidelines, release notes, appcast, release plan
└── .github/                           # CI workflow, issue templates, PR template
```

## Troubleshooting

- **Gatekeeper warning on first open:** Right-click `TeleDrive.app` in Applications and choose **Open**, then confirm.
- **Keychain prompt after updating:** Because ad-hoc builds change code-signature hash across releases, click **Always Allow** when macOS Keychain prompts for `com.riyad.TeleDrive`.
- **Database health or cache issues:** Open **Settings → Reliability & Backup** to run **Maintenance**, export a **Database Backup**, or **Clear Local Caches** (remote Telegram files are never deleted by maintenance or cache cleanup).

## Security & Privacy

See [SECURITY.md](SECURITY.md) for the full security model, Keychain encryption details, filesystem hardening, and vulnerability reporting instructions.

## Documentation & Release Notes

- [CHANGELOG.md](CHANGELOG.md)
- [docs/BRAND_GUIDELINES.md](docs/BRAND_GUIDELINES.md)
- [docs/RELEASE_NOTES_v1.0.0.md](docs/RELEASE_NOTES_v1.0.0.md)
- [docs/RELEASE_PLAN_v1.0.1.md](docs/RELEASE_PLAN_v1.0.1.md)

## License

Released under the [MIT License](LICENSE). Copyright © 2027 **Riyad Hasan**.
