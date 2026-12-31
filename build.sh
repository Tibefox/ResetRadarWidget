#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p .build
if [ ! -s .build/LocalBridge.bin ]; then
    (umask 077; /usr/bin/openssl rand 32 > .build/LocalBridge.bin)
fi
xcodebuild -project ResetRadar.xcodeproj -scheme ResetRadar -configuration Release \
    -derivedDataPath "$PWD/.build/Xcode" -destination 'platform=macOS,arch=arm64' \
    CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM= build
products=".build/Xcode/Build/Products/Release"
app="$products/Reset Radar.app"
chmod 600 "$app/Contents/Resources/LocalBridge.bin" \
    "$app/Contents/PlugIns/ResetRadarWidget.appex/Contents/Resources/LocalBridge.bin" \
    "$products/ResetRadarWidget.appex/Contents/Resources/LocalBridge.bin"
codesign --verify --deep --strict --verbose=2 "$app"
