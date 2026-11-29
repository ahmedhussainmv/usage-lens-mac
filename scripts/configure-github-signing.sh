#!/bin/bash
# Run interactively on the Mac holding the Developer ID private key.
# Secrets are read locally and passed to gh on stdin; never put them in chat or shell arguments.
set -euo pipefail
umask 077
repo="${USAGE_LENS_GITHUB_REPO:-ahmedhussainmv/usage-lens-mac}"
environment="release-signing"
team="${USAGE_LENS_TEAM_ID:-3DU8NHP73Z}"
fingerprint="${USAGE_LENS_SIGN_FINGERPRINT:-92861EAED0868669E75C5E31601C7544B6809124}"
script_dir="$(cd "$(dirname "$0")" && pwd)"
tmp_root="${TMPDIR:-/tmp}"
tmp_root="${tmp_root%/}"
work="$(mktemp -d "$tmp_root/usage-lens-signing.XXXXXXXX")"
cleanup() {
  unset p12_password apple_password apple_id || true
  [[ "$work" == "$tmp_root"/usage-lens-signing.* && -d "$work" ]] && rm -rf -- "$work"
}
trap cleanup EXIT HUP INT TERM
printf '%s\n' 'Usage Lens automatic release setup' \
  'GitHub will store an encrypted copy of the selected Developer ID identity and Apple notarization credential.' \
  'Only the release-signing environment in this repository can use them. No usage history is read.' \
  'The app-specific password is different from your Mac login password.' ''
gh api "repos/$repo/environments/$environment" --silent
xcrun swiftc -module-cache-path "$work/swift-cache" "$script_dir/export-developer-id.swift" -framework Security -o "$work/export-identity"
"$work/export-identity" "$fingerprint" --check
read -r -p 'Apple Account email used for notarization: ' apple_id
[[ "$apple_id" == *@* ]] || { echo 'An Apple Account email is required.' >&2; exit 1; }
read -r -s -p 'Apple app-specific password (input is hidden): ' apple_password
printf '\n'
[[ -n "$apple_password" ]] || { echo 'An app-specific password is required.' >&2; exit 1; }
p12_password="$(openssl rand -hex 32)"
printf '%s\n' 'macOS may ask you to allow export of the Developer ID key. Use the login Keychain password if prompted.'
printf '%s\n' "$p12_password" | "$work/export-identity" "$fingerprint" > "$work/identity.b64"
[[ -s "$work/identity.b64" ]] || { echo 'The selected identity could not be exported.' >&2; exit 1; }
printf '%s' "$p12_password" | gh secret set MACOS_CERT_PASSWORD --env "$environment" --repo "$repo"
gh secret set MACOS_CERT_P12 --env "$environment" --repo "$repo" < "$work/identity.b64"
printf '%s' "$apple_id" | gh secret set NOTARY_APPLE_ID --env "$environment" --repo "$repo"
printf '%s' "$apple_password" | gh secret set NOTARY_PASSWORD --env "$environment" --repo "$repo"
printf '%s' "$team" | gh secret set NOTARY_TEAM_ID --env "$environment" --repo "$repo"
printf '\n%s\n' 'Credentials saved as encrypted GitHub Actions environment secrets. The temporary export will be removed.'
printf '%s\n' 'Return to Codex; it will run a private signing verification without publishing a release.'
