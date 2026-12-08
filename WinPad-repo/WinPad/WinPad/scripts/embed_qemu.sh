#!/bin/bash
# Xcode build phase: copies QEMU frameworks + firmware from the UTM sysroot into the app bundle.
set -euo pipefail

SYSROOT="${WINPAD_SYSROOT:-${PROJECT_DIR}/sysroot-iOS-arm64}"
if [ ! -d "$SYSROOT/Frameworks" ]; then
    echo "error: QEMU sysroot not found at $SYSROOT. See README (step 2)."
    exit 1
fi

APP="${TARGET_BUILD_DIR}/${WRAPPER_NAME}"
FW_DST="${TARGET_BUILD_DIR}/${FRAMEWORKS_FOLDER_PATH}"
mkdir -p "$FW_DST"

# All frameworks except QEMU targets we don't need (we only run aarch64 / Windows on ARM)
for fw in "$SYSROOT"/Frameworks/*.framework; do
    name="$(basename "$fw" .framework)"
    case "$name" in
        qemu-*-softmmu) [ "$name" = "qemu-aarch64-softmmu" ] || continue ;;
    esac
    rsync -a --delete "$fw" "$FW_DST/"
done

# Firmware / keymaps / option ROMs
mkdir -p "$APP/qemu"
rsync -a --delete "$SYSROOT/share/qemu/" "$APP/qemu/"
if [ ! -f "$APP/qemu/edk2-aarch64-code.fd" ]; then
    echo "error: edk2-aarch64-code.fd missing in $SYSROOT/share/qemu"
    exit 1
fi

# Sign embedded frameworks (Xcode only signs what it copies itself)
if [ -n "${EXPANDED_CODE_SIGN_IDENTITY:-}" ] && [ "${CODE_SIGNING_ALLOWED:-YES}" = "YES" ]; then
    for fw in "$FW_DST"/*.framework; do
        codesign --force --sign "$EXPANDED_CODE_SIGN_IDENTITY" --timestamp=none "$fw"
    done
fi
