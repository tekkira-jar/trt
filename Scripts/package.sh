#!/bin/bash
set -euo pipefail
app=Payload/MoggVPN.app
ext="$app/PlugIns/Tunnel.appex"
for bundle in "$ext" "$app"; do
  echo "Signing $bundle"
  codesign --force --sign - --timestamp=none --entitlements VPN.entitlements "$bundle"
  codesign --verify --verbose=2 "$bundle"
  plist="$RUNNER_TEMP/$(basename "$bundle").plist"
  codesign --display --entitlements - --xml "$bundle" > "$plist"
  plutil -lint "$plist"
done
