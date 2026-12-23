#!/bin/bash
# build-pkg.sh [version] — build the installer package and the download zip from this checkout, under the
# names tools/device.sh gives them:
#   build/<PKG_FILE>   what Install.command installs
#   build/<ZIP_FILE>   one folder, <ZIP_TOP>: the commands, the instructions, the package, Español/,
#                      tools/firmware, tools/kit and tools/device.sh, as published
# Nothing committed is touched: copy the results over Installer/<PKG_FILE> and <ZIP_FILE> to publish them.
# Run by `make package` (VERSION=x.y.z).
#
# The package installs, all ad-hoc signed, under tools/device.sh's names:
#   DRIVER_PATH                                    the CoreAudio driver (plugin/)
#   /Library/Frameworks/<API_FRAMEWORKS>.framework the replacements for Rane's, for Serato DJ Pro 2.5.5
#   /Library/Extensions/<STUB_KEXTS>.10.9.kext     Info.plist only: no code, nothing loads (Serato DJ Pro
#                                                  2.5.5 looks for Rane's kext at this path)
#   APP_PATH                                       the Control Panel (tools/controlpanel/)
#   /usr/local/bin/<BIN_TOOLS>
# and what the device block's stage_more adds, with Installer/package/scripts and tools/device.sh as its pre- and
# post-install scripts (the preinstall script removes Rane's own driver).
# The same in every Rane driver but for its device block (tools/shared.txt).
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
# The device's facts: the package's receipt and file, the zip's file and folder, the slug, what it installs.
. "$ROOT/tools/device.sh"

# ============================================================================================================
# The device: what only the SL 2's package builds. MAKE_TARGETS: the make targets that build its parts, release
# builds. stage_more <stage>: stages anything else the package installs.
MAKE_TARGETS="plugin api panel dump flash"
stage_more() { :; }
# ============================================================================================================

# The version: the argument, else VERSION (the one place it is kept).
DEFAULT_VER=$(tr -d '[:space:]' 2>/dev/null < "$ROOT/VERSION" || true)
VERSION=${1:-$DEFAULT_VER}
[ -n "$VERSION" ] || { echo "build-pkg.sh: no version: $ROOT/VERSION is missing or empty" >&2; exit 1; }
PKGSRC="$ROOT/Installer/package"
OUT="$ROOT/build"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
STAGE="$WORK/root"

# Build everything from source (release driver, no debug code), each part at this version.
cd "$ROOT"
VERSION="$VERSION" make $MAKE_TARGETS
VERSION="$VERSION" tools/controlpanel/build-app.sh "$WORK"

# The driver bundle.
DRV="$STAGE$DRIVER_PATH"
mkdir -p "$DRV/Contents/MacOS"
cp -X plugin/Device-Info.plist "$DRV/Contents/Info.plist"
plutil -replace CFBundleShortVersionString -string "$VERSION" "$DRV/Contents/Info.plist"
plutil -replace CFBundleVersion -string "$VERSION" "$DRV/Contents/Info.plist"
cp -X "$DRIVER" "$DRV/Contents/MacOS/$DRIVER"
codesign --force --sign - "$DRV"

# Each framework, laid out as Rane's (Serato loads .../<name>.framework/<name>), its Info.plist from metadata/.
for fw in $API_FRAMEWORKS; do
    FW="$STAGE/Library/Frameworks/$fw.framework"
    mkdir -p "$FW/Versions/A/Resources"
    cp -X "$fw" "$FW/Versions/A/$fw"
    cp -X "$PKGSRC/metadata/$fw-Info.plist" "$FW/Versions/A/Resources/Info.plist"
    ln -s A "$FW/Versions/Current"
    ln -s "Versions/Current/$fw" "$FW/$fw"
    ln -s Versions/Current/Resources "$FW/Resources"
    codesign --force --sign - "$FW"
done

# Each kext's Info.plist, from metadata/ (Serato DJ Pro 2.5.5 looks for an installed kext; there is no code in it).
for k in $STUB_KEXTS; do
    mkdir -p "$STAGE/Library/Extensions/$k.10.9.kext/Contents"
    cp -X "$PKGSRC/metadata/$k-kext-Info.plist" "$STAGE/Library/Extensions/$k.10.9.kext/Contents/Info.plist"
done

# The control panel app and the Terminal tools.
mkdir -p "$STAGE/Applications" "$STAGE/usr/local/bin"
ditto --noextattr --noqtn "$WORK/$APP_NAME.app" "$STAGE$APP_PATH"
cp -X $BIN_TOOLS "$STAGE/usr/local/bin/"
# Signed like the driver: the linker signs only their arm64 slices, which leaves the x86_64 ones unsigned.
for t in $BIN_TOOLS; do codesign --force --sign - "$STAGE/usr/local/bin/$t"; done

# Anything else this device's package installs.
stage_more "$STAGE"

# The component package. Bundles install where listed: not relocated to a copy found elsewhere.
pkgbuild --analyze --root "$STAGE" "$WORK/components.plist" >/dev/null
i=0
while plutil -replace "$i.BundleIsRelocatable" -bool NO "$WORK/components.plist" 2>/dev/null; do
    i=$((i + 1))
done
# The install scripts, with tools/device.sh beside them: they read the names from it.
mkdir -p "$WORK/pkgs" "$WORK/scripts"
cp -X "$PKGSRC"/scripts/* tools/device.sh "$WORK/scripts/"
CORE_PKG=${PKG_FILE%-macOS-Universal.pkg}-Core.pkg
pkgbuild --root "$STAGE" --component-plist "$WORK/components.plist" --scripts "$WORK/scripts" \
    --identifier "$PKG_ID" --version "$VERSION" --install-location / \
    "$WORK/pkgs/$CORE_PKG"

# The product package, with the installer's pages (in English and Spanish, en.lproj and es.lproj: the
# Installer shows the Mac's language) and its background drawn from the control panel's icon.
# Distribution.xml and the title strings take the version, the receipt, the component package, the organization
# and the product.
sed -e "s/@VERSION@/$VERSION/g" -e "s/@PKG_ID@/$PKG_ID/g" -e "s/@CORE_PKG@/$CORE_PKG/g" -e "s/@ORG@/io.github.${REPO%%/*}/g" \
    "$PKGSRC/Distribution.xml" > "$WORK/Distribution.xml"
cp -R "$PKGSRC/resources" "$WORK/resources"
# sed_text <text>: the text with the characters a sed replacement treats as its own (& / \) escaped.
sed_text() { sed 's/[&/\]/\\&/g' <<< "$1"; }
for f in "$WORK"/resources/*.lproj/*.html "$WORK"/resources/*.lproj/Localizable.strings; do
    sed -i '' -e "s/@VERSION@/$VERSION/g" -e "s/@PRODUCT@/$(sed_text "$PRODUCT")/g" -e "s/@PRODUCT_ES@/$(sed_text "$PRODUCT_ES")/g" "$f"
done
swiftc -O tools/controlpanel/make-icon.swift -o "$WORK/make-icon"
"$WORK/make-icon" --installer-background "$WORK/resources/background.png"
mkdir -p "$OUT"
productbuild --distribution "$WORK/Distribution.xml" --resources "$WORK/resources" \
    --package-path "$WORK/pkgs" "$OUT/$PKG_FILE"

# The download zip, one folder, ZIP_TOP (tools/check-package.sh, check 14, checks its layout): at
# its top the English commands (install, uninstall, control panel, firmware update, test kit, diagnostic
# capture), README.txt and the new package; Español/, the Spanish instructions (LEEME.txt) and the Spanish
# commands, each of which runs its English twin in Spanish; tools/firmware as committed (the extractor, its
# README and the install script; never an image, which git ignores); tools/kit, the community test kit and
# the diagnostic (docs/COMMUNITY-TESTING.md), with their version stamped in, which Test-Kit.command and
# Diagnostic-Capture.command run from the download, so the diagnostic works before the driver is installed; and
# tools/device.sh, the device's facts, which both read, as it is in the repository.
T="$WORK/zip/$ZIP_TOP"
mkdir -p "$T/Español" "$T/tools/kit"
cp Installer/*.command Installer/README.txt "$OUT/$PKG_FILE" "$T/"
cp Installer/Español/*.command Installer/Español/LEEME.txt "$T/Español/"
cp tools/device.sh "$T/tools/"
git ls-files -z tools/firmware | (cd "$ROOT" && xargs -0 tar cf -) | (cd "$T" && tar xf -)
for f in "tools/kit/${SLUG}diag.sh" "tools/kit/${SLUG}kit.sh"; do
    sed "s/@VERSION@/$VERSION/g" "$f" > "$T/$f"
    chmod 755 "$T/$f"
done
rm -f "$OUT/$ZIP_FILE"
(cd "$WORK/zip" && zip -qry "$OUT/$ZIP_FILE" "$ZIP_TOP")

echo "built $OUT/$PKG_FILE ($VERSION) and $OUT/$ZIP_FILE"
