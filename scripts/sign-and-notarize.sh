#!/bin/bash
# Signs and notarizes an app and, when an output path is provided, its disk image.
#
# Required environment variables (GitHub secrets in CI; never commit them):
#   MACOS_CERT_P12       base64 of the exported Developer ID Application certificate (.p12)
#   MACOS_CERT_PASSWORD  the password chosen when exporting the .p12
#   NOTARY_APPLE_ID      Apple ID used for notarization
#   NOTARY_PASSWORD      an app-specific password for that Apple ID
#   NOTARY_TEAM_ID       the 10-character Apple developer Team ID
# Alternatively, set USAGE_LENS_SIGN_IDENTITY and USAGE_LENS_NOTARY_PROFILE
# to use a Developer ID identity and notarytool profile already in the Keychain.
set -euo pipefail
app="${1:?usage: sign-and-notarize.sh <path to .app> [output.dmg]}"
dmg="${2:-}"
[[ -d "$app/Contents" ]] || { echo "App bundle not found: $app" >&2; exit 1; }
[[ -z "$dmg" || "$dmg" == *.dmg ]] || { echo "Output must end in .dmg" >&2; exit 1; }
[[ -z "$dmg" || ! -e "$dmg" ]] || { echo "Refusing to replace $dmg" >&2; exit 1; }

work="$(mktemp -d)"
keychain=""
cleanup() {
  if [[ -n "$keychain" ]]; then
    security delete-keychain "$keychain" >/dev/null 2>&1 || true
  fi
  rm -rf "$work"
}
trap cleanup EXIT

if [[ -n "${USAGE_LENS_SIGN_IDENTITY:-}" || -n "${USAGE_LENS_NOTARY_PROFILE:-}" ]]; then
  [[ -n "${USAGE_LENS_SIGN_IDENTITY:-}" && -n "${USAGE_LENS_NOTARY_PROFILE:-}" ]] || {
    echo "Set both USAGE_LENS_SIGN_IDENTITY and USAGE_LENS_NOTARY_PROFILE." >&2; exit 1;
  }
  identity="$USAGE_LENS_SIGN_IDENTITY"
  security find-identity -v -p codesigning | grep -F "$identity" | grep -q 'Developer ID Application' || {
    echo "No matching Developer ID Application signing identity." >&2; exit 1;
  }
  notary_auth=(--keychain-profile "$USAGE_LENS_NOTARY_PROFILE")
else
  for v in MACOS_CERT_P12 MACOS_CERT_PASSWORD NOTARY_APPLE_ID NOTARY_PASSWORD NOTARY_TEAM_ID; do
    [[ -n "${!v:-}" ]] || { echo "Missing $v" >&2; exit 1; }
  done
  keychain="$work/signing.keychain-db"
  keychain_password="$(uuidgen)"
  echo "$MACOS_CERT_P12" | base64 --decode > "$work/cert.p12"
  security create-keychain -p "$keychain_password" "$keychain"
  security set-keychain-settings -lut 3600 "$keychain"
  security unlock-keychain -p "$keychain_password" "$keychain"
  security import "$work/cert.p12" -P "$MACOS_CERT_PASSWORD" -A -t cert -f pkcs12 -k "$keychain"
  security set-key-partition-list -S apple-tool:,apple: -k "$keychain_password" "$keychain" >/dev/null
  security list-keychains -d user -s "$keychain" $(security list-keychains -d user | tr -d '"')
  identity="$(security find-identity -v -p codesigning "$keychain" | grep "Developer ID Application" | head -1 | sed -E 's/^ *[0-9]+\) ([0-9A-F]+) .*/\1/')"
  [[ -n "$identity" ]] || { echo "No Developer ID Application identity in the certificate." >&2; exit 1; }
  notary_auth=(--apple-id "$NOTARY_APPLE_ID" --password "$NOTARY_PASSWORD" --team-id "$NOTARY_TEAM_ID")
fi

# Sign Sparkle's helpers before its framework, then the widget and app.
sparkle="$app/Contents/Frameworks/Sparkle.framework"
[[ -d "$sparkle" ]] || { echo "Sparkle framework missing from app bundle." >&2; exit 1; }
codesign --force --options runtime --timestamp --sign "$identity" "$sparkle/Versions/B/XPCServices/Installer.xpc"
codesign --force --options runtime --timestamp --preserve-metadata=entitlements --sign "$identity" "$sparkle/Versions/B/XPCServices/Downloader.xpc"
codesign --force --options runtime --timestamp --sign "$identity" "$sparkle/Versions/B/Autoupdate"
codesign --force --options runtime --timestamp --sign "$identity" "$sparkle/Versions/B/Updater.app"
codesign --force --options runtime --timestamp --sign "$identity" "$sparkle"
group="${USAGE_LENS_APP_GROUP:-3DU8NHP73Z.io.github.ahmedhussainmv.usage-lens}"
"$(dirname "$0")/widget-entitlements.sh" "$work/entitlements" "$group"
widget="$app/Contents/PlugIns/UsageLensWidget.appex"
[[ -d "$widget" ]] || { echo "Widget extension missing from app bundle." >&2; exit 1; }
codesign --force --options runtime --timestamp --entitlements "$work/entitlements/widget.entitlements" --sign "$identity" "$widget"
codesign --force --options runtime --timestamp --entitlements "$work/entitlements/app.entitlements" --sign "$identity" "$app"
codesign --verify --deep --strict --verbose=2 "$app"

zip="$work/notarize.zip"
ditto -c -k --keepParent "$app" "$zip"
xcrun notarytool submit "$zip" \
  "${notary_auth[@]}" \
  --wait --output-format json | tee "$work/result.json"
grep -q '"status" *: *"Accepted"' "$work/result.json" || { echo "Notarization was not accepted." >&2; exit 1; }

xcrun stapler staple "$app"
xcrun stapler validate "$app"
spctl --assess --type execute --verbose=2 "$app"
echo "Signed, notarized and stapled: $app"

if [[ -n "$dmg" ]]; then
  "$(dirname "$0")/package-dmg.sh" "$app" "$dmg"
  codesign --force --timestamp --sign "$identity" "$dmg"
  codesign --verify --verbose=2 "$dmg"
  xcrun notarytool submit "$dmg" \
    "${notary_auth[@]}" \
    --wait --output-format json | tee "$work/dmg-result.json"
  grep -q '"status" *: *"Accepted"' "$work/dmg-result.json" || { echo "Disk image notarization was not accepted." >&2; exit 1; }
  xcrun stapler staple "$dmg"
  xcrun stapler validate "$dmg"
  echo "Signed, notarized and stapled: $dmg"
fi
