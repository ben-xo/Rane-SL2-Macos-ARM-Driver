#!/bin/bash
# build-pkg.sh [option]... [version] — build the installer package and the download zip from this checkout, under
# the names tools/device.sh gives them:
#   build/<PKG_FILE>   what Install.command installs
#   build/<ZIP_FILE>   one folder, <ZIP_TOP>: the commands, the instructions, the package, Español/,
#                      tools/device.sh, tools/facts.sh and what the device block's zip_more adds, as published
# Nothing committed is touched: copy the results over Installer/<PKG_FILE> and <ZIP_FILE> to publish them.
# Run by `make package` (VERSION=x.y.z). An option is the device block's (dev_option); it may build another package
# into another folder.
#
# The package installs, all ad-hoc signed, under tools/device.sh's names:
#   DRIVER_PATH                                    the CoreAudio driver (plugin/)
#   /Library/Frameworks/<API_FRAMEWORKS>.framework the replacements for Rane's, for Serato DJ Pro 2.5.5
#   /Library/Extensions/<STUB_KEXTS>.10.9.kext     Info.plist only: no code, nothing loads (Serato DJ Pro
#                                                  2.5.5 looks for Rane's kext at this path)
#   APP_PATH                                       the Control Panel (tools/controlpanel/)
#   /usr/local/bin/<BIN_TOOLS>                     staged by the device block's stage_tools
# and what the device block's stage_more adds, with Installer/package/scripts and tools/device.sh as its pre- and
# post-install scripts (the preinstall script removes Rane's own driver).
# The same in every Rane driver but for its device block (tools/shared.txt).
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
# The device's facts: the package's receipt and file, the zip's file and folder, the slug, what it installs.
. "$ROOT/tools/device.sh"

# ============================================================================================================
# The device: what only the SL 2's package builds.
# TITLE, TITLE_ES: the installer's title, in English and Spanish (Localizable.strings' @TITLE@).
# dev_option <arg>: takes an option of its own (status 0) or refuses it (1); it may set OUT, ZIPNAME and NOTE.
# make_parts: builds the parts, at VERSION. stage_tools <dir>: puts BIN_TOOLS into dir, signed.
# stage_more <stage>: stages anything else the package installs. resources_more <resources>: changes the
# installer's pages and strings after the shared substitutions. zip_more <folder>: adds the device's own files to
# the download's folder.
TITLE="Rane $PRODUCT — Driver for macOS (Apple Silicon & Intel)"
TITLE_ES="Rane $PRODUCT_ES — Driver para macOS (Apple Silicon e Intel)"
dev_option() { return 1; }
# Release builds: DEBUG= even if the environment sets it.
make_parts() { make VERSION="$VERSION" DEBUG= plugin api panel dump flash; }
# Signed like the driver: the linker signs only their arm64 slices, which leaves the x86_64 ones unsigned.
stage_tools() {
    local t
    for t in $BIN_TOOLS; do cp -X "$t" "$1/$t"; codesign --force --sign - "$1/$t"; done
}
stage_more() { :; }
resources_more() { :; }
# tools/firmware as committed (the extractor, its README and the install script; never an image, which git
# ignores); tools/kit, the community test kit and the diagnostic (docs/COMMUNITY-TESTING.md), with their version
# stamped in, which Test-Kit.command and Diagnostic-Capture.command run from the download, so the diagnostic
# works before the driver is installed.
zip_more() {
    local f
    git ls-files -z tools/firmware | (cd "$ROOT" && xargs -0 tar cf -) | (cd "$1" && tar xf -)
    mkdir -p "$1/tools/kit"
    for f in "tools/kit/${SLUG}diag.sh" "tools/kit/${SLUG}kit.sh"; do
        sed "s/@VERSION@/$VERSION/g" "$f" > "$1/$f"
        chmod 755 "$1/$f"
    done
}
# ============================================================================================================

# Where the package and the zip go, the zip's name, and a note for the last line; an option may change them.
OUT="$ROOT/build"
ZIPNAME=$ZIP_FILE
NOTE=""
while [[ ${1:-} == --* ]]; do
    dev_option "$1" || { echo "build-pkg.sh: no option $1" >&2; exit 2; }
    shift
done
# The version: the argument, else VERSION (the one place it is kept).
DEFAULT_VER=$(tr -d '[:space:]' 2>/dev/null < "$ROOT/VERSION" || true)
VERSION=${1:-$DEFAULT_VER}
[ -n "$VERSION" ] || { echo "build-pkg.sh: no version: $ROOT/VERSION is missing or empty" >&2; exit 1; }
PKGSRC="$ROOT/Installer/package"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
STAGE="$WORK/root"

# Build everything from source, each part at this version.
cd "$ROOT"
make_parts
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
stage_tools "$STAGE/usr/local/bin"

# Anything else this device's package installs.
stage_more "$STAGE"

# The component package. Bundles install where listed, not relocated to a copy found elsewhere, and over any version:
# with its version check, the installer leaves out each bundle that is older than the one on the Mac, and the
# preinstall script has removed the driver by then, so an older package would leave no driver.
pkgbuild --analyze --root "$STAGE" "$WORK/components.plist" >/dev/null
i=0
while plutil -replace "$i.BundleIsRelocatable" -bool NO "$WORK/components.plist" 2>/dev/null; do
    plutil -replace "$i.BundleIsVersionChecked" -bool NO "$WORK/components.plist"
    i=$((i + 1))
done
# The install scripts, with tools/device.sh beside them, which they read the names from, and the package's version.
mkdir -p "$WORK/pkgs" "$WORK/scripts"
cp -X "$PKGSRC"/scripts/* tools/device.sh "$WORK/scripts/"
echo "$VERSION" > "$WORK/scripts/version"
CORE_PKG=${PKG_FILE%-macOS-Universal.pkg}-Core.pkg
pkgbuild --root "$STAGE" --component-plist "$WORK/components.plist" --scripts "$WORK/scripts" \
    --identifier "$PKG_ID" --version "$VERSION" --install-location / \
    "$WORK/pkgs/$CORE_PKG"

# The product package, with the installer's pages (in English and Spanish, en.lproj and es.lproj: the
# Installer shows the Mac's language) and its background drawn from the control panel's icon.
# Distribution.xml and the title strings take the version, the receipt, the component package, the organization
# and the title.
sed -e "s/@VERSION@/$VERSION/g" -e "s/@PKG_ID@/$PKG_ID/g" -e "s/@CORE_PKG@/$CORE_PKG/g" -e "s/@ORG@/io.github.${REPO%%/*}/g" \
    "$PKGSRC/Distribution.xml" > "$WORK/Distribution.xml"
cp -R "$PKGSRC/resources" "$WORK/resources"
# sed_text <text>: the text with the characters a sed replacement treats as its own (& / \) escaped.
sed_text() { sed 's/[&/\]/\\&/g' <<< "$1"; }
# The contributors' and testers' names, from CREDITS.md's list ("- [@name](address): ..."), for the last page.
CREDITS=$(sed -nE 's/^- \[(@[^]]+)\].*/\1/p' CREDITS.md | paste -sd, - | sed 's/,/, /g')
[ -n "$CREDITS" ] || { echo "build-pkg.sh: no names in CREDITS.md's list" >&2; exit 1; }
for f in "$WORK"/resources/*.lproj/*.html "$WORK"/resources/*.lproj/Localizable.strings; do
    sed -i '' -e "s/@VERSION@/$VERSION/g" -e "s/@CREDITS@/$(sed_text "$CREDITS")/g" "$f"
done
sed -i '' "s/@TITLE@/$(sed_text "$TITLE")/" "$WORK/resources/en.lproj/Localizable.strings"
sed -i '' "s/@TITLE@/$(sed_text "$TITLE_ES")/" "$WORK/resources/es.lproj/Localizable.strings"
resources_more "$WORK/resources"
swiftc -O -warnings-as-errors tools/controlpanel/make-icon.swift -o "$WORK/make-icon"
"$WORK/make-icon" --installer-background "$WORK/resources/background.png"
mkdir -p "$OUT"
productbuild --distribution "$WORK/Distribution.xml" --resources "$WORK/resources" \
    --package-path "$WORK/pkgs" "$OUT/$PKG_FILE"

# The download zip, one folder, ZIP_TOP (tools/check-package.sh, check 14, checks its layout): at its top the English
# commands, the repository's README.md (English, then Spanish) and the new package; Español/, the Spanish commands,
# each of which runs its English twin in Spanish; tools/device.sh and tools/facts.sh, the device's names and facts,
# and tools/mic.sh, which the commands read, as they are in the repository; and the device's own files (zip_more).
T="$WORK/zip/$ZIP_TOP"
mkdir -p "$T/Español" "$T/tools"
cp Installer/*.command README.md "$OUT/$PKG_FILE" "$T/"
cp Installer/Español/*.command "$T/Español/"
cp tools/device.sh tools/facts.sh tools/mic.sh "$T/tools/"
zip_more "$T"
rm -f "$OUT/$ZIPNAME"
(cd "$WORK/zip" && zip -qry "$OUT/$ZIPNAME" "$ZIP_TOP")

echo "built $OUT/$PKG_FILE ($VERSION${NOTE:+, $NOTE}) and $OUT/$ZIPNAME"
