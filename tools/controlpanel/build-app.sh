#!/bin/bash
# build-app.sh [output-dir] — build the Control Panel app, "<APP_NAME>.app" from tools/device.sh (universal: arm64 +
# x86_64, macOS 12+), into output-dir (default: the repository root), ad-hoc signed. Run by `make controlpanel` and
# by Installer/build-pkg.sh. The same in every Rane driver but for its device block (tools/shared.txt).
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../.." && pwd)
. "$ROOT/tools/device.sh"

# ============================================================================================================
# The device, each path from the repository's top. STATUS_HEADER: the C the app imports (the driver's status layout and
# the box's model row).
# SOURCES: the app's Swift sources. EXEC: its binary, Info.plist's CFBundleExecutable. FIRMWARE_FILES: what the app's
# firmware update runs, copied into its Resources/Firmware; "": none.
STATUS_HEADER=tools/controlpanel/SL2Panel-Bridging.h
SOURCES="tools/controlpanel/RanePanel.swift tools/controlpanel/SL2Panel.swift"
EXEC=SL2ControlPanel
FIRMWARE_FILES="Installer/Update-Firmware.command tools/firmware/extract-sl2-firmware.py tools/firmware/sl2-firmware-install.sh tools/device.sh"
# ============================================================================================================

OUT=${1:-$ROOT}
mkdir -p "$OUT" && OUT=$(cd "$OUT" && pwd)   # absolute: the build runs from the repository's top
VERSION=${VERSION:-$(tr -d '[:space:]' 2>/dev/null < "$ROOT/VERSION" || true)}   # default: the one place it is kept
[ -n "$VERSION" ] || { echo "build-app.sh: no version: $ROOT/VERSION is missing or empty" >&2; exit 1; }
APP="$OUT/$APP_NAME.app"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

# Compile each architecture, then join them.
for arch in arm64 x86_64; do
    # shellcheck disable=SC2086  # SOURCES: the files, one argument each
    (cd "$ROOT" && swiftc -O -warnings-as-errors -parse-as-library -target "$arch-apple-macos12.0" \
        -import-objc-header "$STATUS_HEADER" $SOURCES -o "$TMP/$EXEC-$arch")
done

# Draw the icon (make-icon.swift) and pack it into an .icns.
swiftc -O -warnings-as-errors "$HERE/make-icon.swift" -o "$TMP/make-icon"
"$TMP/make-icon" "$TMP/AppIcon.iconset"
iconutil -c icns "$TMP/AppIcon.iconset" -o "$TMP/AppIcon.icns"

# Lay out the bundle and sign it.
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
lipo -create "$TMP/$EXEC-arm64" "$TMP/$EXEC-x86_64" -output "$APP/Contents/MacOS/$EXEC"
cp "$HERE/Info.plist" "$APP/Contents/Info.plist"
plutil -replace CFBundleShortVersionString -string "$VERSION" "$APP/Contents/Info.plist"
plutil -replace CFBundleVersion -string "$VERSION" "$APP/Contents/Info.plist"
cp "$TMP/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
# The firmware update the app offers: the installer's script and the tools it runs.
if [ -n "$FIRMWARE_FILES" ]; then
    mkdir -p "$APP/Contents/Resources/Firmware"
    # shellcheck disable=SC2086  # FIRMWARE_FILES: the files, one argument each
    (cd "$ROOT" && cp $FIRMWARE_FILES "$APP/Contents/Resources/Firmware/")
fi
codesign --force --sign - "$APP"
echo "built $APP"
