#!/bin/bash
# Builds the native app and macOS widget extension.
# Usage: ./build-app.sh [output path]   (the output path must not exist yet)
set -euo pipefail
project_dir="$(cd "$(dirname "$0")" && pwd)"
app_path="${1:-$project_dir/dist/Usage Lens.app}"
if [[ "$(uname -s)" != Darwin ]]; then echo "Building the AppKit application requires macOS." >&2; exit 1; fi
if [[ -e "$app_path" ]]; then echo "The destination already exists: $app_path" >&2; exit 1; fi
cd "$project_dir"
group="${USAGE_LENS_APP_GROUP:-3DU8NHP73Z.io.github.ahmedhussainmv.usage-lens}"
export USAGE_LENS_APP_GROUP="$group"
arch="${USAGE_LENS_ARCH:-$(uname -m)}"
case "$arch" in
  arm64) rust_target=aarch64-apple-darwin; swift_target=arm64-apple-macosx14.0 ;;
  x86_64) rust_target=x86_64-apple-darwin; swift_target=x86_64-apple-macosx14.0 ;;
  *) echo "Unsupported architecture: $arch" >&2; exit 1 ;;
esac
entitlements="$(mktemp -d)"
trap 'rm -rf "$entitlements"' EXIT
"$project_dir/scripts/widget-entitlements.sh" "$entitlements" "$group"
# Keep local folder names (home directory, toolchain locations) out of the binary.
# When several prefixes match, the last one wins, so the most specific goes last.
export RUSTFLAGS="${RUSTFLAGS:-} --remap-path-prefix=${HOME}=~ --remap-path-prefix=${CARGO_HOME:-$HOME/.cargo}=/cargo --remap-path-prefix=${RUSTUP_HOME:-$HOME/.rustup}=/rustup --remap-path-prefix=${project_dir}=."
MACOSX_DEPLOYMENT_TARGET=12.0 cargo build --locked --release --target "$rust_target"
widget="$app_path/Contents/PlugIns/UsageLensWidget.appex"
mkdir -p "$app_path/Contents/MacOS" "$app_path/Contents/Resources" "$widget/Contents/MacOS" "$project_dir/target/swift-module-cache-$arch"
cp Info.plist "$app_path/Contents/Info.plist"
cp "target/$rust_target/release/usage-lens-mac" "$app_path/Contents/MacOS/usage-lens-mac"
cp assets/AppIcon.icns "$app_path/Contents/Resources/AppIcon.icns"
cp widget/Info.plist "$widget/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :UsageLensAppGroup $group" "$widget/Contents/Info.plist"
xcrun swiftc -module-cache-path "$project_dir/target/swift-module-cache-$arch" -O -parse-as-library \
  -target "$swift_target" -module-name UsageLensWidget widget/UsageLensWidget.swift \
  -framework WidgetKit -framework SwiftUI -o "$widget/Contents/MacOS/UsageLensWidget"
codesign --force --sign - --entitlements "$entitlements/widget.entitlements" "$widget"
codesign --force --sign - --entitlements "$entitlements/app.entitlements" "$app_path"
echo "Built $app_path"
