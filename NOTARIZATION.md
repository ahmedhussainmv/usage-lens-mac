# Signing and notarizing releases

GitHub's **Release** workflow builds the app and widget for Apple Silicon and Intel, signs each app and DMG with a Developer ID Application identity, asks Apple to notarize them, staples the tickets, and publishes only after both builds pass. Apple receives the app and installer, not local Codex or Claude history.

## GitHub-hosted automatic releases

The `release-signing` GitHub environment needs five Actions secrets: `MACOS_CERT_P12`, `MACOS_CERT_PASSWORD`, `NOTARY_APPLE_ID`, `NOTARY_PASSWORD`, and `NOTARY_TEAM_ID`. The first is an encrypted `.p12` containing the Developer ID certificate **and its private key**; the fourth is an Apple app-specific password. GitHub stores these as encrypted secrets and provides them to the signing step on the runner. Anyone who can change the allowed release workflow or environment policy can potentially use the signing identity, so restrict repository access and rotate credentials if access is compromised. The default environment policy permits only `main` and `v*` tags; it has no per-release approval requirement.

The environment also needs `SPARKLE_ED_PRIVATE_KEY`, a separate Ed25519 private seed for signing update archives and feeds. Keep a recoverable copy in macOS Keychain and back it up securely. The public half belongs in the app's `SUPublicEDKey`; the release script refuses a nonmatching private key. Losing the private key prevents future releases from updating installed apps with this key, unless a properly signed key-rotation update is issued. Never commit or publish the private key.

To configure or rotate credentials, run `scripts/configure-github-signing.sh` interactively on the Mac that holds the intended Developer ID identity. It selects only the certificate with the configured fingerprint, creates a temporary password-protected export, prompts privately for the Apple Account email and app-specific password, and passes the credentials to GitHub's `release-signing` environment. macOS may request permission to export the private key. The temporary export is removed when the script exits. Never paste passwords, exported keys, or secret values into chat, issues, or source control.

The defaults target AFIRINGE (`3DU8NHP73Z`). To use another team or identity, set `USAGE_LENS_GITHUB_REPO`, `USAGE_LENS_TEAM_ID`, and `USAGE_LENS_SIGN_FINGERPRINT` before running the script, and build and sign with a matching `USAGE_LENS_APP_GROUP`. The certificate fingerprint can be obtained from `security find-identity -v -p codesigning`.

Run **Release → Run workflow** on `main` with *preflight only* selected to check the source and versions without accessing signing credentials. After configuring secrets, run it again with *preflight only* cleared: it performs tests, signs and notarizes both apps and DMGs, and uploads short-lived workflow artifacts, but does **not** create a public release. A version tag on a commit reachable from `main` runs the same checks and publishes the release. `latest.json` is included in each release for automatic update discovery. See [RELEASING.md](RELEASING.md).

## Signing on your Mac

To keep keys local and release manually, use the existing Developer ID identity and notarytool Keychain profile:

```sh
USAGE_LENS_SIGN_IDENTITY='Developer ID Application: Your Name (TEAMID)' \
USAGE_LENS_NOTARY_PROFILE='UsageLens-Notary' \
./scripts/sign-and-notarize.sh 'dist/Usage Lens.app' 'Usage-Lens-macOS-arm64.dmg'
```

The script signs the nested widget and app, submits the app and DMG to Apple, and staples their tickets. It changes the app in place, so use a fresh copy. No private key export is needed for this local route. The Apple app-specific password is different from the Mac login-Keychain password.
