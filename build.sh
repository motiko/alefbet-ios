#!/bin/sh
# Build alefbet and install it on the connected iPhone (unlocked, cable or same network).
# Signing is automatic (team RWNFPY7RQK); the SwiftTerm build plugin must be trusted once in Xcode.
set -e
cd "$(dirname "$0")"
xcodegen generate --quiet
xcodebuild -quiet -project Alefbet.xcodeproj -scheme Alefbet -configuration Release -sdk iphoneos \
  -destination generic/platform=iOS -derivedDataPath build -allowProvisioningUpdates build
APP=build/Build/Products/Release-iphoneos/Alefbet.app
DEVICE=$(xcrun devicectl list devices 2>/dev/null | awk '/iPhone/ && $0 !~ /simulated/ && $0 !~ /unavailable/ {for(i=1;i<=NF;i++) if ($i ~ /^[0-9A-F]{8}-[0-9A-F]{16}$/) print $i}' | head -1)
[ -n "$DEVICE" ] || { echo "built $APP; no iPhone available"; exit 1; }
xcrun devicectl device install app --device "$DEVICE" "$APP"
xcrun devicectl device process launch --device "$DEVICE" dev.moti.alefbet || true
