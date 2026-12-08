#!/bin/bash
# Builds an unsigned .tipa for TrollStore with the dynamic-codesigning (JIT) entitlement.
# Requires: xcodegen, ldid (brew install ldid).
set -euo pipefail
cd "$(dirname "$0")/.."
xcodegen generate
xcodebuild -project WinPad.xcodeproj -scheme WinPad -configuration Release \
    -sdk iphoneos -archivePath build/WinPad.xcarchive archive \
    CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY=""
APP=build/WinPad.xcarchive/Products/Applications/WinPad.app
for fw in "$APP"/Frameworks/*.framework; do ldid -S "$fw"; done
ldid -SWinPad/TrollStore.entitlements "$APP/WinPad"
rm -rf build/Payload && mkdir -p build/Payload && cp -a "$APP" build/Payload/
(cd build && rm -f WinPad.tipa && zip -qr WinPad.tipa Payload)
echo "Done: build/WinPad.tipa"
