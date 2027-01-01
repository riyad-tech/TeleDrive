# TeleDrive for macOS

A native Swift 6 + SwiftUI macOS application for personal Telegram-powered cloud storage, backed by Telegram's official TDLib client library.

**Current status: Phase 1 Complete (v0.2.0 — Telegram Authentication).**

## Architecture

TeleDrive is structured as a modular Swift 6 workspace with strict concurrency safety:

- **`TeleDriveCore`** (`Sources/TeleDriveCore/`):
  - **Security (`KeychainStore`, `CredentialsStore`)**: Stores Telegram `api_id`, `api_hash`, and a cryptographically random 32-byte TDLib database encryption key (`SecRandomCopyBytes`) in macOS Keychain (`kSecAttrAccessibleWhenUnlockedThisDeviceOnly`). Includes automatic one-time migration of legacy `UserDefaults` API IDs into Keychain.
  - **Auth Domain (`TelegramAuthState`, `TelegramConnectionState`, `TelegramUserProfile`, `PhoneNumberValidator`, `TeleDriveError`)**: Strongly-typed authentication and connection state machines, E.164 phone number normalization, and human-readable TDLib error mapping (including `FLOOD_WAIT`, invalid codes/passwords, and encryption key mismatch).
  - **Telegram Engine (`TelegramService`, `TelegramServiceProtocol`)**: Owns `TDLibClientManager` and `TDLibClient` (`TDLibKit` / `TDLibFramework` `1.8.71-96f502d3`), decodes typed `Update` messages, configures encrypted local TDLib storage (`0700` permissions in `~/Library/Application Support/TeleDrive/TDLib`), auto-restores existing sessions on launch, fetches real user profiles via `getMe()`, and handles clean `logOut()`, `resetAccount()`, and `NSApplication.willTerminateNotification` shutdown.
  - **Models (`DriveFile`, `DriveSection`)**: `Sendable` file and navigation domain models.
- **`TeleDrive`** (`Sources/TeleDrive/`):
  - **App Shell & MVVM (`TeleDriveApp`, `AppModel`, `RootView`)**: SwiftUI `NavigationSplitView` sidebar with live connection indicator, Light/Dark/System appearance switching, and reactive bindings to `TelegramService`.
  - **Authentication UI (`LoginView`)**: State-driven multi-step authentication sheet (API credentials, phone number, OTP with delivery info and resend, 2FA password with real Telegram hint, and connected account management with Sign Out and Reset Account).
  - **Settings (`SettingsView`)**: Displays real Telegram account details, network state, Keychain credential & database encryption status, theme selection, Sign Out, and Reset Account controls.
- **Tests (`Tests/TeleDriveTests/` & `Sources/TeleDriveVerification/`)**:
  - Swift Testing unit test suites for Xcode (`Tests/TeleDriveTests/`) and a standalone SwiftPM verification runner (`TeleDriveVerification`) for macOS Command Line Tools environments.

## Development Roadmap & Status

- [x] **Phase 1 — Telegram Authentication** (`v0.2.0`)
  - [x] Real TDLib integration (`TDLibKit` / `TDLibFramework 1.8.71`)
  - [x] API ID & API Hash configuration and Keychain storage
  - [x] Phone number validation and submission (`setAuthenticationPhoneNumber`)
  - [x] OTP verification and resend (`checkAuthenticationCode`, `resendAuthenticationCode`)
  - [x] Two-Step Verification password with hint (`checkAuthenticationPassword`)
  - [x] Strongly-typed authentication & connection state management + real profile fetch (`getMe`)
  - [x] Secure session persistence via Keychain + 32-byte TDLib database encryption key + auto-restore on launch
  - [x] Graceful logout (`logOut`), full account reset (local DB + Keychain cleanup), and app-termination shutdown
- [ ] **Phase 2 — Telegram Storage Engine**
  - [ ] Saved Messages chat resolution and real document uploads (`sendMessage` + `inputMessageDocument`)
  - [ ] Real downloads (`downloadFile`) and save-to-disk flow
  - [ ] Live upload/download progress via `updateFile`, cancellation, retry, rate-limit & network-drop handling
- [ ] **Phase 3 — File Management**
  - [ ] File browser enhancements, local folder organization, rename, delete (with Telegram message deletion), search, sorting, type filters, duplicate detection, metadata indexing, and multiple storage channels
- [ ] **Phase 4 — Native macOS Experience**
  - [ ] Grid/list views, drag-and-drop upload, Quick Look preview, thumbnails, keyboard shortcuts, native context menus, menu bar integration, and notifications
- [ ] **Phase 5 — Database and Reliability**
  - [ ] SQLite metadata persistence, schema migrations, background sync, persistent upload/download queues, crash/restart recovery, file integrity checks, and structured error logging
- [ ] **Phase 6 — Security Hardening**
  - [ ] Secure temporary file handling, accidental deletion safeguards, and full security audit
- [ ] **Phase 7 — Quality Assurance**
  - [ ] Expanded unit, integration, and UI tests, memory leak checks, performance profiling, and Apple Silicon + Intel build verification

## Requirements

- macOS 14.0 or later (Apple Silicon or Intel)
- Swift 6.0+ (Xcode 16+ or macOS Command Line Tools)
- Internet connection
- Your own Telegram `api_id` and `api_hash` from [my.telegram.org](https://my.telegram.org)

## Build & Verify

### Swift Package Manager (Command Line Tools or Xcode)

```bash
swift build
swift run TeleDriveVerification
```

> **Note:** `TDLibFramework` `1.8.71-96f502d3` is prebuilt against macOS 15.0, so linking with deployment target macOS 14.0 emits benign linker version warnings from `TDLibFramework.framework`. On machines with only Command Line Tools (without full Xcode installed), use `swift run TeleDriveVerification` to execute the unit test suite.

### XcodeGen (Full macOS App Bundle)

```bash
brew install xcodegen
xcodegen generate
open TeleDrive.xcodeproj
```

## Security & Constraints

- **No hardcoded secrets:** API ID, API Hash, and the 32-byte TDLib database encryption key are stored in macOS Keychain (`kSecAttrAccessibleWhenUnlockedThisDeviceOnly`).
- **Local encrypted database:** TDLib's database lives in `~/Library/Application Support/TeleDrive/TDLib` with `0700` directory permissions and Keychain-managed encryption.
- **Telegram platform limits:** Telegram account limits, file size limits, API rate limits, and Terms of Service apply.
- **Phase 2 pending:** File upload, Saved Messages history indexing, and file downloads are not implemented yet and return `TeleDriveError.transferLayerNotConfigured` until Phase 2.
