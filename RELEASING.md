# Releasing

1. For the automated GitHub release, configure the `release-signing` environment and secrets described in [NOTARIZATION.md](NOTARIZATION.md). Run the **Release** workflow manually on `main` to test both architectures and signing without publishing a release.
2. Update `version` in `Cargo.toml` and `CFBundleShortVersionString` in both `Info.plist` files, increment `CFBundleVersion` in both plists, review `assets/rates.json` against the linked provider prices, add notes to `CHANGELOG.md`, and run `cargo test --locked` and `bash scripts/test-appcast.sh`.
3. Commit, then tag and push: `git tag v0.x.y && git push origin v0.x.y`.
4. The *Release* workflow builds Apple Silicon and Intel apps, signs and notarizes each app and drag-to-Applications DMG, makes ZIPs, writes separate SHA-256 files, and publishes the GitHub release.
5. The workflow signs one Sparkle appcast and ZIP per architecture with the `SPARKLE_ED_PRIVATE_KEY` secret. It checks that the key matches the public key embedded in the app before publishing. The signed appcasts, ZIPs, DMGs and `latest.json` are included in the release. Older app versions use `latest.json` to find the download page and must install the first updater-enabled release manually.

For a manual release on the signing Mac, the feed can be signed without exporting the Keychain key: `python3 scripts/create-appcast.py --arch arm64 --archive Usage-Lens-macOS-arm64.zip --sign-tool target/sparkle-2.10.1/bin/sign_update --output appcast-arm64.xml --keychain-account usage-lens` (repeat with `x86_64`).
