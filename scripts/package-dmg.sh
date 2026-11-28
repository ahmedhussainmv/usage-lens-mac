#!/bin/bash
# Package an existing app bundle without including local usage data.
set -euo pipefail

app="${1:?usage: package-dmg.sh <path to .app> <output.dmg>}"
output="${2:?usage: package-dmg.sh <path to .app> <output.dmg>}"
[[ -d "$app/Contents" ]] || { echo "App bundle not found: $app" >&2; exit 1; }
[[ "$output" == *.dmg ]] || { echo "Output must end in .dmg" >&2; exit 1; }
[[ ! -e "$output" ]] || { echo "Refusing to replace $output" >&2; exit 1; }
codesign --verify --deep --strict "$app"

stage="$(mktemp -d "${TMPDIR:-/tmp}/usage-lens-dmg.XXXXXX")"
trap 'rm -rf "$stage"' EXIT
chmod 755 "$stage"
ditto "$app" "$stage/Usage Lens.app"
ln -s /Applications "$stage/Applications"
hdiutil create -volname 'Usage Lens' -srcfolder "$stage" -format UDZO -fs HFS+ "$output"
