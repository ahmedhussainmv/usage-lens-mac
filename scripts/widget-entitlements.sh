#!/bin/bash
set -euo pipefail
out="${1:?usage: widget-entitlements.sh <output directory> <app group>}"
group="${2:?usage: widget-entitlements.sh <output directory> <app group>}"
[[ "$group" =~ ^[A-Z0-9]{10}\.[A-Za-z0-9.-]+$ ]] || { echo "Invalid macOS app-group identifier" >&2; exit 1; }
mkdir -p "$out"
cat > "$out/app.entitlements" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>com.apple.security.application-groups</key><array><string>$group</string></array>
</dict></plist>
EOF
cat > "$out/widget.entitlements" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>com.apple.security.app-sandbox</key><true/>
<key>com.apple.security.application-groups</key><array><string>$group</string></array>
</dict></plist>
EOF
