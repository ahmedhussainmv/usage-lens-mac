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
  arm64) rust_target=aarch64-apple-darwin; swift_target=arm64-apple-macosx12.0 ;;
  x86_64) rust_target=x86_64-apple-darwin; swift_target=x86_64-apple-macosx12.0 ;;
  *) echo "Unsupported architecture: $arch" >&2; exit 1 ;;
esac
sparkle="${USAGE_LENS_SPARKLE_DIR:-}"
if [[ -z "$sparkle" ]]; then sparkle="$(bash "$project_dir/scripts/get-sparkle.sh")"; fi
[[ -f "$sparkle/Sparkle.framework/Sparkle" ]] || { echo "Sparkle framework missing." >&2; exit 1; }
entitlements="$(mktemp -d)"
trap 'rm -rf "$entitlements"' EXIT
"$project_dir/scripts/widget-entitlements.sh" "$entitlements" "$group"
# Keep local folder names (home directory, toolchain locations) out of the binary.
# When several prefixes match, the last one wins, so the most specific goes last.
export RUSTFLAGS="${RUSTFLAGS:-} --remap-path-prefix=${HOME}=~ --remap-path-prefix=${CARGO_HOME:-$HOME/.cargo}=/cargo --remap-path-prefix=${RUSTUP_HOME:-$HOME/.rustup}=/rustup --remap-path-prefix=${project_dir}=."
MACOSX_DEPLOYMENT_TARGET=12.0 cargo build --locked --release --target "$rust_target"
widget_build="$project_dir/target/widget-$arch"
# A WidgetKit extension must use Xcode's app-extension entry point. Compiling
# the Swift source as an executable makes its service exit before registration.
xcodebuild -project widget/UsageLensWidget.xcodeproj -target UsageLensWidget \
  -configuration Release -quiet ARCHS="$arch" ONLY_ACTIVE_ARCH=YES \
  CONFIGURATION_BUILD_DIR="$widget_build" SYMROOT="$widget_build/products" \
  OBJROOT="$widget_build/objects" CODE_SIGNING_ALLOWED=NO build
if ! /usr/bin/nm -u "$widget_build/UsageLensWidget.appex/Contents/MacOS/UsageLensWidget" | grep -x '_NSExtensionMain' >/dev/null; then
  echo "Widget is missing the macOS app-extension entry point." >&2
  exit 1
fi
widget="$app_path/Contents/PlugIns/UsageLensWidget.appex"
mkdir -p "$app_path/Contents/MacOS" "$app_path/Contents/Resources" "$app_path/Contents/PlugIns" "$app_path/Contents/Frameworks"
cp Info.plist "$app_path/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Add :UsageLensAppGroup string $group" "$app_path/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :SUFeedURL https://github.com/ahmedhussainmv/usage-lens-mac/releases/latest/download/appcast-$arch.xml" "$app_path/Contents/Info.plist"
ditto "$sparkle/Sparkle.framework" "$app_path/Contents/Frameworks/Sparkle.framework"
mkdir -p "$project_dir/target/swift-app-module-cache-$arch"
xcrun swiftc -swift-version 5 -O -parse-as-library -target "$swift_target" \
  -module-cache-path "$project_dir/target/swift-app-module-cache-$arch" \
  -F "$sparkle" -framework Sparkle -Xlinker -rpath -Xlinker '@executable_path/../Frameworks' \
  -import-objc-header app/UsageLensBridge.h app/*.swift \
  "target/$rust_target/release/libusage_lens_mac.a" \
  -framework SwiftUI -framework WidgetKit -framework AppKit -framework Foundation -framework CoreFoundation \
  -lobjc -lc -lm -o "$app_path/Contents/MacOS/usage-lens-mac"
cp assets/AppIcon.icns "$app_path/Contents/Resources/AppIcon.icns"
ditto "$widget_build/UsageLensWidget.appex" "$widget"
/usr/libexec/PlistBuddy -c "Set :UsageLensAppGroup $group" "$widget/Contents/Info.plist"
codesign --force --sign - --entitlements "$entitlements/widget.entitlements" "$widget"
codesign --force --sign - --entitlements "$entitlements/app.entitlements" "$app_path"
echo "Built $app_path"
