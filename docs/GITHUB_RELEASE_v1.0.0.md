# TeleDrive v1.0.0 — GitHub Release Guide

## Release Assets

Upload the following verified artifacts from `dist/`:
1. `dist/TeleDrive-1.0.0.dmg`
2. `dist/TeleDrive.dmg`
3. `dist/SHA256SUMS.txt`
4. `dist/TeleDrive-1.0.0.dmg.sha256`
5. `docs/appcast.xml`

## Publish via GitHub CLI (`gh`)

Once your GitHub remote (`origin`) is configured and `gh auth login` is completed:

```bash
git remote add origin https://github.com/<your-username>/TeleDrive.git
git push -u origin main --tags

gh release create v1.0.0 \
  dist/TeleDrive-1.0.0.dmg \
  dist/TeleDrive.dmg \
  dist/SHA256SUMS.txt \
  dist/TeleDrive-1.0.0.dmg.sha256 \
  docs/appcast.xml \
  --title "TeleDrive v1.0.0 for macOS (Universal)" \
  --notes-file docs/RELEASE_NOTES_v1.0.0.md
```
