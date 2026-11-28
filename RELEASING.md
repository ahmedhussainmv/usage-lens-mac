# Releasing

1. For the automated GitHub release, configure the signing secrets described in [NOTARIZATION.md](NOTARIZATION.md). To keep the signing key in a local Keychain instead, sign and notarize locally and upload the artifacts manually; do not rely on the automated tag workflow without its secrets.
2. Update `version` in `Cargo.toml` and `CFBundleShortVersionString` in `Info.plist`, add notes to `CHANGELOG.md`, and run `cargo test --locked`.
3. Commit, then tag and push: `git tag v0.x.y && git push origin v0.x.y`.
4. The *Release* workflow builds Apple Silicon and Intel apps, signs and notarizes each app and drag-to-Applications DMG, makes ZIPs, writes separate SHA-256 files, and publishes the GitHub release.
5. In the download-site repository, update `latest.json` (and the changelog on the page) so the in-app update check sees the new version.
