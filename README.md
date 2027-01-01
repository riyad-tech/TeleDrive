# TeleDrive for macOS

A native SwiftUI macOS app foundation for a personal Telegram-backed file library.

**Current status: Development scaffold (0.1.0).** The macOS interface, settings, Keychain storage for the API hash, TDLib client bootstrap, and the phone/code/2FA authorization state flow are included. File upload, Saved Messages indexing, and downloads are intentionally not marked complete yet; their integration points are explicit in `TelegramService.swift`.

## Architecture

- **UI:** SwiftUI / NavigationSplitView; native macOS controls, Light/Dark/System appearance.
- **Telegram transport:** TDLib through the Swiftgram `TDLibKit` Swift package. TDLib is Telegram's official cross-platform client library and owns MTProto networking, authorization, update ordering, and its local cache.
- **Authentication:** personal account login, phone number, login code, and optional 2-Step Verification password.
- **Storage target (planned):** Saved Messages by default; later allow a dedicated private channel. Do not use a public channel for private files.
- **Local secrets:** API hash in macOS Keychain. TDLib's database in `~/Library/Application Support/TeleDrive/TDLib`.
- **Local index (next milestone):** SQLite rows containing Telegram chat ID, message ID, file ID, original filename, MIME type, byte size, and timestamps. Telegram remains the remote file store.

## Requirements

- macOS 14 or later
- Xcode 16 or later (Swift 6)
- Internet connection
- Your own Telegram `api_id` and `api_hash`

## Telegram API credentials

1. Open https://my.telegram.org and sign in with the Telegram account you intend to use.
2. Open **API development tools** and create an application.
3. Copy the numeric `api_id` and `api_hash`.
4. In TeleDrive, enter them in the Connect Telegram window. The API hash is stored in Keychain, not in source code.

Never paste your Telegram login code or 2FA password into a chat or commit them to source control. Only enter them into the local app.

## Open and run

### Option A — XcodeGen

```bash
brew install xcodegen
cd TeleDrive
xcodegen generate
open TeleDrive.xcodeproj
```

Select the **TeleDrive** scheme and run it on **My Mac**. Xcode will resolve TDLibKit; its prebuilt TDLib framework download is large (roughly 300 MB).

### Option B — Swift Package

Open this folder in Xcode and select the `TeleDrive` executable product. Swift Package Manager will resolve TDLibKit.

## Implementation milestones

1. **Foundation (included):** app shell, sidebar, settings, theme selection, login UI, TDLib client bootstrap and auth state flow.
2. **Storage channel:** create/select a private storage channel or use Saved Messages; persist selected chat ID.
3. **Upload:** `sendMessage` with `inputMessageDocument` and `inputFileLocal`; observe `updateFile` and expose progress.
4. **Index:** read storage chat history with `getChatHistory`, parse document metadata and persist message/file IDs in SQLite.
5. **Download:** `downloadFile`, observe `updateFile`, then save via NSSavePanel.
6. **Polish:** previews, folders/tags, favorites, duplicate detection, resumable transfers, tests, signing and notarization.

## Important constraints

- This is not unlimited storage. Telegram account limits, file size limits, API rate limits, and platform policies apply.
- TDLib's local database/cache consumes local disk space too.
- A third-party Telegram client must comply with Telegram's API Terms of Service. Telegram notes that unofficial API clients may be monitored; use your own API credentials and avoid bulk/spam behavior.
- TDLib's local database should be protected and not copied while the app is running.
- The app currently does not upload/download files. Those functions throw a clear development error until the transfer milestone is implemented and tested.

## Source references

- Telegram TDLib: https://core.telegram.org/tdlib/
- TDLib getting started: https://core.telegram.org/tdlib/getting-started
- Telegram API credentials: https://my.telegram.org
- TDLibKit: https://github.com/Swiftgram/TDLibKit
