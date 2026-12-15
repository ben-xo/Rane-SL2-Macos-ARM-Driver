#!/bin/bash
# build-pkg.sh [version] — build the installer package and the download zip from this checkout:
#   build/RaneSL2-macOS-Universal.pkg            what Install.command installs
#   build/Rane-SL2-Installer-Mac-M1-M2-M3-M4.zip  one folder, Rane-SL2-Installer: the commands, the
#                                                 instructions, the package, Español/, tools/firmware and
#                                                 tools/kit, as published
# Nothing committed is touched: copy the results over Installer/RaneSL2-macOS-Universal.pkg and
# Rane-SL2-Installer-Mac-M1-M2-M3-M4.zip to publish them. Run by `make package` (VERSION=x.y.z).
#
# The package installs, all ad-hoc signed:
#   /Library/Audio/Plug-Ins/HAL/SL2Device.driver   the CoreAudio driver (plugin/)
#   /Library/Frameworks/SL2Api.framework           the SL2Api replacement for Serato DJ Pro 2.5.5
#   /Library/Extensions/SL2.10.9.kext              Info.plist only: no code, nothing loads (Serato DJ Pro
#                                                  2.5.5 looks for Rane's kext at this path)
#   /Applications/SL 2 Control Panel.app           tools/controlpanel/
#   /usr/local/bin/sl2panel, sl2dump, sl2flash
# with Installer/package/scripts as its pre- and post-install scripts (the preinstall script removes
# Rane's own SL 2 driver: its kext, System Settings pane and settings daemon).
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
# The version: the argument, else VERSION (the one place it is kept).
DEFAULT_VER=$(tr -d '[:space:]' 2>/dev/null < "$ROOT/VERSION" || true)
VERSION=${1:-$DEFAULT_VER}
[ -n "$VERSION" ] || { echo "build-pkg.sh: no version: $ROOT/VERSION is missing or empty" >&2; exit 1; }
PKGSRC="$ROOT/Installer/package"
OUT="$ROOT/build"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
STAGE="$WORK/root"

# Build everything from source (release driver, no debug code).
cd "$ROOT"
VERSION="$VERSION" make plugin api panel dump flash
VERSION="$VERSION" tools/controlpanel/build-app.sh "$WORK"

# The driver bundle.
DRV="$STAGE/Library/Audio/Plug-Ins/HAL/SL2Device.driver"
mkdir -p "$DRV/Contents/MacOS"
cp -X plugin/Device-Info.plist "$DRV/Contents/Info.plist"
plutil -replace CFBundleShortVersionString -string "$VERSION" "$DRV/Contents/Info.plist"
plutil -replace CFBundleVersion -string "$VERSION" "$DRV/Contents/Info.plist"
cp -X SL2Device "$DRV/Contents/MacOS/SL2Device"
codesign --force --sign - "$DRV"

# SL2Api.framework, laid out as Rane's (Serato loads .../SL2Api.framework/SL2Api).
FW="$STAGE/Library/Frameworks/SL2Api.framework"
mkdir -p "$FW/Versions/A/Resources"
cp -X SL2Api "$FW/Versions/A/SL2Api"
cp -X "$PKGSRC/metadata/SL2Api-Info.plist" "$FW/Versions/A/Resources/Info.plist"
ln -s A "$FW/Versions/Current"
ln -s Versions/Current/SL2Api "$FW/SL2Api"
ln -s Versions/Current/Resources "$FW/Resources"
codesign --force --sign - "$FW"

# The kext's Info.plist (Serato DJ Pro 2.5.5 looks for an installed SL 2 kext; there is no code in it).
mkdir -p "$STAGE/Library/Extensions/SL2.10.9.kext/Contents"
cp -X "$PKGSRC/metadata/SL2-kext-Info.plist" "$STAGE/Library/Extensions/SL2.10.9.kext/Contents/Info.plist"

# The control panel app and the command-line tools.
mkdir -p "$STAGE/Applications" "$STAGE/usr/local/bin"
ditto --noextattr --noqtn "$WORK/SL 2 Control Panel.app" "$STAGE/Applications/SL 2 Control Panel.app"
cp -X sl2panel sl2dump sl2flash "$STAGE/usr/local/bin/"
# Signed like the driver: the linker signs only their arm64 slices, which leaves the x86_64 ones unsigned.
for t in sl2panel sl2dump sl2flash; do codesign --force --sign - "$STAGE/usr/local/bin/$t"; done

# The component package. Bundles install where listed: not relocated to a copy found elsewhere.
pkgbuild --analyze --root "$STAGE" "$WORK/components.plist" >/dev/null
i=0
while plutil -replace "$i.BundleIsRelocatable" -bool NO "$WORK/components.plist" 2>/dev/null; do
    i=$((i + 1))
done
mkdir -p "$WORK/pkgs"
pkgbuild --root "$STAGE" --component-plist "$WORK/components.plist" --scripts "$PKGSRC/scripts" \
    --identifier com.pepelee.ranesl2.driver --version "$VERSION" --install-location / \
    "$WORK/pkgs/RaneSL2-Core.pkg"

# The product package, with the installer's pages (in English and Spanish, en.lproj and es.lproj: the
# Installer shows the Mac's language) and its background drawn from the control panel's icon.
sed "s/@VERSION@/$VERSION/" "$PKGSRC/Distribution.xml" > "$WORK/Distribution.xml"
cp -R "$PKGSRC/resources" "$WORK/resources"
for f in "$WORK"/resources/*.lproj/*.html; do sed -i '' "s/@VERSION@/$VERSION/g" "$f"; done
swiftc -O tools/controlpanel/make-icon.swift -o "$WORK/make-icon"
"$WORK/make-icon" --installer-background "$WORK/resources/background.png"
mkdir -p "$OUT"
productbuild --distribution "$WORK/Distribution.xml" --resources "$WORK/resources" \
    --package-path "$WORK/pkgs" "$OUT/RaneSL2-macOS-Universal.pkg"

# The download zip, one folder, Rane-SL2-Installer (tools/check-package.sh, check 14, checks its layout): at
# its top the English commands (install, uninstall, control panel, firmware update, test kit, diagnostic
# capture), README.txt and the new package; Español/, the Spanish instructions (LEEME.txt) and the Spanish
# commands, each of which runs its English twin in Spanish; tools/firmware as committed (the extractor, its
# README and the install script; never an image, which git ignores); and tools/kit, the community test kit and
# the diagnostic (docs/COMMUNITY-TESTING.md), with their version stamped in, which Test-Kit.command and
# Diagnostic-Capture.command run from the download, so the diagnostic works before the driver is installed.
T="$WORK/zip/Rane-SL2-Installer"
mkdir -p "$T/Español" "$T/tools/kit"
cp Installer/*.command Installer/README.txt "$OUT/RaneSL2-macOS-Universal.pkg" "$T/"
cp Installer/Español/*.command Installer/Español/LEEME.txt "$T/Español/"
git ls-files -z tools/firmware | (cd "$ROOT" && xargs -0 tar cf -) | (cd "$T" && tar xf -)
for f in tools/kit/sl2diag.sh tools/kit/sl2kit.sh; do
    sed "s/@VERSION@/$VERSION/g" "$f" > "$T/$f"
    chmod 755 "$T/$f"
done
rm -f "$OUT/Rane-SL2-Installer-Mac-M1-M2-M3-M4.zip"
(cd "$WORK/zip" && zip -qry "$OUT/Rane-SL2-Installer-Mac-M1-M2-M3-M4.zip" Rane-SL2-Installer)

echo "built $OUT/RaneSL2-macOS-Universal.pkg ($VERSION) and $OUT/Rane-SL2-Installer-Mac-M1-M2-M3-M4.zip"
