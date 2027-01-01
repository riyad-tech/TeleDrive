# Security Policy

## Supported Versions

| Version | Supported |
| :--- | :--- |
| 1.0.x | Yes |

## Security Architecture

TeleDrive is designed with local-first privacy and zero third-party telemetry:

- **Credential Storage:** Telegram `api_id`, `api_hash`, and the 32-byte TDLib local database encryption key are stored in **macOS Keychain** (`kSecAttrAccessibleWhenUnlockedThisDeviceOnly`) and never written to SQLite, `UserDefaults`, backups, or logs.
- **Local Filesystem Hardening:** SQLite database files (including WAL/SHM sidecars), backups, preview cache, upload staging, and diagnostic logs are restricted to owner-only permissions (`0600` files / `0700` directories), with `lstat` symlink checks and path-traversal guards (`FileSecurityGuard`).
- **Update Verification:** Remote update feeds require `https://`, validate downloaded byte length, and enforce mandatory SHA-256 verification before exposing a `.dmg` for manual user installation.
- **Code Signing Disclosure:** Local `v1.0.0` releases are currently **ad-hoc signed and not notarized** by Apple. Public Sparkle automatic bundle replacement is intentionally disabled until Developer ID signing, Apple notarization, and EdDSA update signatures are configured.

## Reporting a Vulnerability

Please **do not** open a public GitHub issue for security vulnerabilities.

Instead, report security issues privately via GitHub Security Advisories for this repository, or contact the maintainer (**Riyad Hasan**) directly through GitHub with:

1. A clear description of the vulnerability and affected files/versions.
2. Minimal reproduction steps (never include your real Telegram `api_hash`, OTP, 2FA password, or session files).
3. Potential impact and any suggested remediation.

We aim to acknowledge reports within 72 hours and coordinate a fix before public disclosure.
