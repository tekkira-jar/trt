#!/bin/bash
set -euo pipefail
mkdir Payload
app=Payload/Luma.app
ext="$app/PlugIns/Tunnel.appex"
ditto build/Build/Products/Release-iphoneos/Luma.app "$app"
test -d "$ext"
plutil -lint VPN.entitlements
for bundle in "$ext" "$app"; do
  codesign --force --sign - --timestamp=none --entitlements VPN.entitlements "$bundle"
  codesign --verify --strict "$bundle"
  codesign -d --entitlements - "$bundle" > "$RUNNER_TEMP/$(basename "$bundle").plist"
done
python3 Scripts/verify.py
ditto -c -k --keepParent Payload Luma.ipa
unzip -tq Luma.ipa
shasum -a 256 Luma.ipa > Luma.ipa.sha256
