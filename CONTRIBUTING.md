# Contributing to TeleDrive

Thank you for your interest in contributing to **TeleDrive**!

## Development Requirements

- macOS 14.0+ (macOS 15+ recommended for Universal builds)
- Swift 6.0+ (Xcode 16+ or Swift 6 Command Line Tools)
- Git

## Getting Started

1. Fork the repository and create a feature or fix branch from `main`:
   ```bash
   git checkout -b feat/your-feature-name
   ```
2. Build the project in Debug mode:
   ```bash
   swift build
   ```
3. Run the automated verification suite (64+ tests):
   ```bash
   swift run TeleDriveVerification
   ```
4. Build and verify the Universal Binary (`arm64` + `x86_64`) when touching platform or packaging code:
   ```bash
   ./scripts/build-release.sh
   ```

## Engineering Standards

- **Swift 6 strict concurrency:** Zero compiler warnings in both Debug and Release configurations.
- **No mock-only production features:** Telegram storage, authentication, and preview features must use real TDLib and native macOS APIs.
- **Security & privacy:** Never commit real Telegram `api_id` / `api_hash`, phone numbers, OTP codes, session databases, Keychain exports, or signing certificates. Always use `LogSanitizer` / redacted descriptions for error logging.
- **Database safety:** Schema changes in `StorageDatabase.migrations` must be additive, transactional, and preserve existing user data.
- **Tests:** Add regression tests in `Sources/TeleDriveVerification/main.swift` for every bug fix or new feature.

## Submitting a Pull Request

- Keep PRs focused and well-scoped.
- Fill out the pull request template completely, including exact build and test results.
- Update `README.md` and `CHANGELOG.md` when behavior changes.
