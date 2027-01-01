# Release Plan — TeleDrive v1.0.1 (Draft)

> **Status:** Planned (tag `v1.0.1` has **not** been created or published yet; awaiting maintainer approval).
> Existing tags `v1.0.0` (`c9e8100`) and `v1.0.0-rc1` (`443af14`) remain untouched.

## Included Improvements Since `v1.0.0` (`c9e8100`)

1. **Startup Freeze Fix (`952219b`):** Eliminated `MenuBarExtra` KVO infinite invalidation loop (`99.7%` CPU) and moved startup DB health & disk scans off the main thread.
2. **TDLib & Keychain Startup Hardening (`32d8def`):** Fixed Swift 6 `@MainActor` runtime trap (`SIGTRAP`) on TDLib background update callbacks, moved startup Keychain I/O off `@MainActor`, guarded existing encrypted `td.binlog` databases against silent key rotation, and made app termination non-blocking.
3. **Brand Identity Redesign (`99aab0c`):** Minimal geometric symbol-only `AppIcon.icns` (`TeleDrive-AppIcon-1024.png`) and separate Light/Dark adaptive `TeleDrive` wordmark lockup and SVG brand assets.
4. **Direct Recursive Folder Upload & Universal Preview (`6f073d9`):** Added recursive folder upload (`⌘⇧U` + drag-and-drop) with SQLite schema migration v3, upgraded `PreviewCacheManager` and `QuickLookPresenter`, and added `FilePreviewSheet`.
5. **Double-Click Preview, Update Engine Audit & Developer Branding (`cf9dfd0`):** Fixed Grid & List `Table` double-click preview, added Update Engine download cancellation, disk-space & size validation, strict `<channel>` appcast validation, and restored **About TeleDrive** with **Developed by Riyad Hasan** and **Buy Me a Coffee** (*Link Coming Soon*).

## Release Artifact Ready (Build 108)

- **DMG:** `dist/TeleDrive-1.0.0.dmg` (124 MB, Universal `arm64` + `x86_64`, ad-hoc signed, not notarized)
- **SHA-256:** `0c4b47d7ad729bfea980fd11b2543750efa4119ab83b7f403a11920593b4ef4d`

## Steps to Publish `v1.0.1` When Approved

1. Bump version string to `1.0.1` (build `109`) in `UpdateService` default version, `SettingsView`, `CHANGELOG.md`, and packaging scripts.
2. Rebuild Universal Binary and package `TeleDrive-1.0.1.dmg` + `SHA256SUMS.txt` + `docs/appcast.xml`.
3. Create annotated tag `git tag -a v1.0.1 -m "TeleDrive v1.0.1"` and push tag.
4. Publish GitHub Release `v1.0.1` with DMG and `SHA256SUMS.txt`.
