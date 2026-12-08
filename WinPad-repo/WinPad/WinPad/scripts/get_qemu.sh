#!/bin/bash
# Builds QEMU + dependencies for iOS (arm64, JIT build) using UTM's proven build scripts.
# Run on macOS with Xcode + Homebrew. Takes 1-2 hours the first time.
#   brew install bison pkg-config gettext glib libgpg-error nasm meson
#   pip3 install six pyparsing
# Faster alternative: download the prebuilt "Sysroot-ios-arm64" artifact from
# https://github.com/utmapp/UTM/actions (workflow "Build", latest release run) and
# extract it into this folder so that ./sysroot-iOS-arm64 exists.
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$PWD"
export PATH="/opt/homebrew/opt/bison/bin:/usr/local/opt/bison/bin:$PATH"

if [ ! -d third_party/UTM ]; then
    mkdir -p third_party
    git clone --recursive --depth 1 https://github.com/utmapp/UTM.git third_party/UTM
fi
cd third_party/UTM
./scripts/build_dependencies.sh -p ios -a arm64
rm -rf "$ROOT/sysroot-iOS-arm64"
cp -a sysroot-iOS-arm64 "$ROOT/sysroot-iOS-arm64"
echo "Done: $ROOT/sysroot-iOS-arm64"
