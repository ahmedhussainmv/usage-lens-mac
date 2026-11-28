# Signing and notarizing releases

Local builds are signed ad hoc by default, which makes macOS show a "can't be verified" warning. The *Release* workflow requires the five secrets below, signs with a Developer ID Application certificate, notarizes both the app and the disk image with Apple, staples the tickets, and publishes that build. It stops if signing is not configured rather than silently publishing an unnotarized release. Apple receives the app for security scanning, not local usage history.

Note that a Developer ID signature publicly shows the name and Team ID of the Apple developer account it belongs to.

## Signing on your Mac

Create a **Developer ID Application** certificate in Xcode for the desired team, with its private key in your Keychain. Create an app-specific password for your Apple Account and save a notarytool profile (the prompts are private):

```sh
xcrun notarytool store-credentials UsageLens-Notary
security find-identity -v -p codesigning
```

Use the exact Developer ID Application identity from the second command. The script signs and notarizes both the app and DMG; it modifies the app in place, so use a fresh copy:

```sh
USAGE_LENS_SIGN_IDENTITY='Developer ID Application: Your Name (TEAMID)' \
USAGE_LENS_NOTARY_PROFILE='UsageLens-Notary' \
./scripts/sign-and-notarize.sh 'dist/Usage Lens.app' 'Usage-Lens-macOS-arm64.dmg'
```

macOS may ask you to allow code signing to use the private key. No private key needs to be exported for this local route. Repeat for the Intel app bundle.

## One-time setup for GitHub releases

1. **Create the certificate.** Join the Apple Developer Program if needed. In Xcode: Settings → Accounts → select the team you want shown as publisher → Manage Certificates → **+** → *Developer ID Application*. (Or create it at developer.apple.com → Certificates.)
2. **Export it.** In Keychain Access, find *Developer ID Application: …* under My Certificates, right-click → Export, save as a `.p12` and choose a password.
3. **Make an app-specific password** at appleid.apple.com → Sign-In and Security → App-Specific Passwords.
4. **Find your Team ID** at developer.apple.com → Membership details.
5. **Add the secrets** from your own terminal (each command prompts for or reads the value; do not paste secrets into issues or chats):

```sh
base64 -i DeveloperID.p12 | gh secret set MACOS_CERT_P12 --repo OWNER/usage-lens-mac
gh secret set MACOS_CERT_PASSWORD --repo OWNER/usage-lens-mac
gh secret set NOTARY_APPLE_ID     --repo OWNER/usage-lens-mac
gh secret set NOTARY_PASSWORD     --repo OWNER/usage-lens-mac
gh secret set NOTARY_TEAM_ID      --repo OWNER/usage-lens-mac
```

Store or delete the exported `.p12` securely once the secrets are configured. It contains your private signing key.

## Releasing

Follow [RELEASING.md](RELEASING.md) and tag a **new** version; re-running an old tag uses that tag's workflow. Afterwards check the build logs for "Signed, notarized and stapled", and on a Mac confirm with:

```sh
spctl --assess --type execute --verbose=2 "/Applications/Usage Lens.app"
xcrun stapler validate "/Applications/Usage Lens.app"
```
