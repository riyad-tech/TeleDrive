## Summary

<!-- Describe what this pull request changes and why. -->

## Type of Change

- [ ] Bug fix
- [ ] New feature
- [ ] Performance or reliability improvement
- [ ] Documentation or repository maintenance

## Verification Checklist

- [ ] `swift build` succeeds with zero Swift 6 compiler warnings
- [ ] `swift run TeleDriveVerification` passes all tests (`64+ passed, 0 failed`)
- [ ] Universal Binary (`./scripts/build-release.sh`) builds cleanly (if touching app/platform code)
- [ ] No real Telegram API credentials, tokens, phone numbers, session files, or `.dmg` binaries are included
- [ ] Existing SQLite user data and migrations are preserved
- [ ] `README.md` and `CHANGELOG.md` updated where applicable
