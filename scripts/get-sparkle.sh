#!/bin/bash
# Fetch a pinned, checksum-verified official Sparkle distribution for builds.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
version=2.10.1
sha256=1a856d2a9edb8e628de88121d7be04cf0e2167f8641650b78fca00b14244cf27
destination="$root/target/sparkle-$version"
if [[ ! -f "$destination/Sparkle.framework/Sparkle" || ! -x "$destination/bin/sign_update" ]]; then
  mkdir -p "$root/target"
  work="$(mktemp -d "$root/target/sparkle-download.XXXXXX")"
  trap 'rm -rf "$work"' EXIT
  curl --fail --silent --show-error --location --proto '=https' --proto-redir '=https' \
    --max-time 180 "https://github.com/sparkle-project/Sparkle/releases/download/$version/Sparkle-$version.tar.xz" -o "$work/sparkle.tar.xz"
  [[ "$(shasum -a 256 "$work/sparkle.tar.xz" | awk '{print $1}')" == "$sha256" ]] || { echo 'Sparkle checksum mismatch.' >&2; exit 1; }
  mkdir "$work/distribution"
  tar -xf "$work/sparkle.tar.xz" -C "$work/distribution" ./Sparkle.framework ./bin ./LICENSE
  rm -rf "$destination"
  mv "$work/distribution" "$destination"
fi
printf '%s\n' "$destination"
