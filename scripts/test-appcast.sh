#!/bin/bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
sparkle="${USAGE_LENS_SPARKLE_DIR:-}"
if [[ -z "$sparkle" ]]; then sparkle="$(bash "$root/scripts/get-sparkle.sh")"; fi
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
node - "$work/key" "$work/public" <<'JS'
const { generateKeyPairSync } = require('crypto');
const fs = require('fs');
const { privateKey, publicKey } = generateKeyPairSync('ed25519');
const seed = privateKey.export({ type: 'pkcs8', format: 'der' }).subarray(-32).toString('base64');
fs.writeFileSync(process.argv[2], seed + '\n', { mode: 0o600 });
fs.writeFileSync(process.argv[3], publicKey.export({ type: 'spki', format: 'der' }).subarray(-32).toString('base64'));
JS
python3 - "$root/Info.plist" "$work/Info.plist" "$work/public" <<'PY'
import pathlib, plistlib, sys
with open(sys.argv[1], 'rb') as f:
    info = plistlib.load(f)
info['SUPublicEDKey'] = pathlib.Path(sys.argv[3]).read_text().strip()
with open(sys.argv[2], 'wb') as f:
    plistlib.dump(info, f)
PY
printf 'A test archive' > "$work/Usage-Lens-macOS-arm64.zip"
SPARKLE_ED_PRIVATE_KEY="$(cat "$work/key")" python3 "$root/scripts/create-appcast.py" \
  --arch arm64 --archive "$work/Usage-Lens-macOS-arm64.zip" \
  --sign-tool "$sparkle/bin/sign_update" --output "$work/appcast.xml" --app-info "$work/Info.plist"
"$sparkle/bin/sign_update" --verify --ed-key-file "$work/key" "$work/appcast.xml"
signature="$(python3 - "$work/appcast.xml" <<'PY'
import sys, xml.etree.ElementTree as ET
root = ET.parse(sys.argv[1]).getroot()
item = root.find('./channel/item')
ns = '{http://www.andymatuschak.org/xml-namespaces/sparkle}'
enclosure = item.find('enclosure')
assert enclosure.attrib['url'].endswith('/Usage-Lens-macOS-arm64.zip')
assert item.find(ns + 'version').text.isdigit()
print(enclosure.attrib[ns + 'edSignature'])
PY
)"
"$sparkle/bin/sign_update" --verify --ed-key-file "$work/key" "$work/Usage-Lens-macOS-arm64.zip" "$signature"
printf x >> "$work/Usage-Lens-macOS-arm64.zip"
if "$sparkle/bin/sign_update" --verify --ed-key-file "$work/key" "$work/Usage-Lens-macOS-arm64.zip" "$signature" >/dev/null 2>&1; then
  echo 'Tampered archive unexpectedly verified.' >&2; exit 1
fi
python3 - "$work/appcast.xml" <<'PY'
import pathlib, sys
path = pathlib.Path(sys.argv[1])
path.write_bytes(path.read_bytes().replace(b'Usage Lens updates', b'Changed Lens updates'))
PY
if "$sparkle/bin/sign_update" --verify --ed-key-file "$work/key" "$work/appcast.xml" >/dev/null 2>&1; then
  echo 'Tampered appcast unexpectedly verified.' >&2; exit 1
fi
if env -u SPARKLE_ED_PRIVATE_KEY python3 "$root/scripts/create-appcast.py" \
  --arch arm64 --archive "$work/Usage-Lens-macOS-arm64.zip" \
  --sign-tool "$sparkle/bin/sign_update" --output "$work/unsigned.xml" --app-info "$work/Info.plist" >/dev/null 2>&1; then
  echo 'Appcast was created without a signing key.' >&2; exit 1
fi
if SPARKLE_ED_PRIVATE_KEY="$(cat "$work/key")" python3 "$root/scripts/create-appcast.py" \
  --arch arm64 --archive "$work/Usage-Lens-macOS-arm64.zip" \
  --sign-tool "$sparkle/bin/sign_update" --output "$work/wrong-key.xml" >/dev/null 2>&1; then
  echo 'Appcast was created with a key the app does not trust.' >&2; exit 1
fi
echo 'Signed appcast and archive verified; tampering and missing keys rejected.'
