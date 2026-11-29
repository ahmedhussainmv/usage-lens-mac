# Releasing

1. For the automated GitHub release, configure the `release-signing` environment and secrets described in [NOTARIZATION.md](NOTARIZATION.md). Run the **Release** workflow manually on `main` to test both architectures and signing without publishing a release.
2. Update `version` in `Cargo.toml` and `CFBundleShortVersionString` in both `Info.plist` files, review `assets/rates.json` against the linked provider prices, add notes to `CHANGELOG.md`, and run `cargo test --locked`.
3. Commit, then tag and push: `git tag v0.x.y && git push origin v0.x.y`.
4. The *Release* workflow builds Apple Silicon and Intel apps, signs and notarizes each app and drag-to-Applications DMG, makes ZIPs, writes separate SHA-256 files, and publishes the GitHub release.
5. The workflow includes `latest.json` in the release. Current app versions discover it automatically; the separate site feed remains only for users of version 0.3.0 and earlier.
