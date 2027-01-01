#!/bin/bash
# Update-Firmware.command — update (or restore) the box's firmware over USB, to the best Rane released. Its Spanish
# twin, Español/Actualizar-Firmware.command, runs it in Spanish. The same in every Rane driver that has a firmware
# update, but for its device block (tools/shared.txt).
#
# The firmware is Rane's and is not part of this driver: it is extracted from Rane's own last driver for the box, a
# zip Rane no longer hosts. This script:
#   1. finds that zip in ~/Downloads, or downloads it: from inMusic's servers (Rane's owner), and failing that from
#      the Internet Archive's copy. Whichever it comes from, the zip is checked against its SHA-256, so only Rane's
#      original file is used (both sources serve the same bytes; their headers have changed over time, so only the
#      hash is trusted). Failing both, it says where to download it and opens the link;
#   2. extracts the firmware from Rane's package (tools/firmware/extract-<SLUG>-firmware.py);
#   3. installs it where the flasher looks for it, beside the driver (tools/firmware/<SLUG>-firmware-install.sh);
#   4. checks the attached box with the flasher and, if it doesn't already hold this firmware, asks before writing
#      it. The flasher never writes older firmware than the box runs.
# Nothing else from the download is installed or kept, and a zip found in ~/Downloads is left untouched.
# Uninstall.command removes the firmware image on this Mac with the driver.
#
# It needs the box's audio driver installed (Install.command). It runs from the download (tools from its
# tools/firmware), from the control panel app, which carries it with those tools ("Update Firmware…"), or from
# Installer/ in a checkout of this repository (tools from tools/firmware). It uses the checkout's own flasher
# (`make flash`) when run from a checkout, else the one the driver package installs. The box's names come from
# tools/device.sh, which the app and the download carry beside the tools.
set -e

# ============================================================================================================
# The device. The SL 2 keeps its firmware in an EEPROM on the box. If that firmware is lost, the box comes up in
# bootloader mode — all its LEDs stay off, and System Information shows "Unnamed Device" (vendor 0x1cc5, product
# 0x0013, bcdDevice 0x0000) — and passes no audio until the firmware is written again. (A box that does not
# enumerate at all needs tools/firmware/RECOVERY.md instead.) Its best firmware, 2.00, Rane's last, is in Rane's
# last SL 2 driver for Mac, SL2-2.0.1f2.zip (docs/FIRMWARE-HISTORY.md). Only 2.00 is written: an older firmware is
# no place to leave a box.
# FW_VERSION: the firmware written. FW_ZIP: Rane's zip; FW_SHA its SHA-256; FW_URLS where it is downloaded from, in
# order (inMusic's servers, then the Internet Archive's capture of dj.rane.com, "id_": the file exactly as served).
# FW_PKG: the package in the zip. FW_BOOT, FW_FINAL: the images the extractor makes, which the installer takes.
FW_VERSION=2.00
FW_ZIP=SL2-2.0.1f2.zip
FW_SHA=00e7ebe5a8d22617725ab52a8ee4922b6b88df16823cbaf12dfcd86398c328de
FW_URLS="https://cdn.inmusicbrands.com/rane/legacy-product-downloads/SL2-2.0.1f2.zip
https://web.archive.org/web/20170722091911id_/http://dj.rane.com/files/product-downloads/SL2-2.0.1f2.zip"
FW_PKG=SL2.pkg
FW_BOOT=sl2_bootstrap_firmware.deobfuscated.bin
FW_FINAL=sl2_final_firmware.deobfuscated.bin
# ============================================================================================================

# >>> ui-lang: the same in every end-user script; tools/check-package.sh (check 8) checks the
# copies are identical. UI_LANG comes from the environment: es when one of the download's Español/ commands runs
# this one, en otherwise, whatever the Mac's language (docs/LOCALISATION.md). msg EN ES prints the message in
# that language, with a newline, through wrap80.
# wrap80 prints what it reads in lines of 80 columns at most, the width of a new Terminal window: a longer line is
# broken at its spaces, and carries on under its own text, past a list's dash, a prompt's >>> or a result's DONE. A
# word is never cut: one longer than a line, as an address can be, has a line to itself. A "..." stays with the word
# before it. An accented letter counts as one column in any locale (awk in the C locale sees bytes: a letter's second
# and later ones aren't counted).
# keep TEXT, in a message: TEXT isn't broken at its own spaces, for a path or a command someone may copy.
[ "${UI_LANG:-}" = es ] || UI_LANG=en
export UI_LANG
wrap80() {
    LC_ALL=C awk '
        function cols(s) { gsub(/[\200-\277]/, "", s); return length(s) }
        function out(s) { gsub(/\037/, " ", s); print s }
        {
            match($0, /^ *((-|>>>|==|DONE|FAIL|SKIP) +)?/)
            lead = RLENGTH; line = substr($0, 1, lead); rest = substr($0, lead + 1); words = 0
            while (match(rest, /^ *[^ ]+( \.\.\.)?/)) {
                word = substr(rest, 1, RLENGTH); rest = substr(rest, RLENGTH + 1)
                if (words++ && cols(line word) > 80) {
                    out(line); sub(/^ +/, "", word)
                    line = lead + cols(word) > 80 ? "" : sprintf("%*s", lead, "")
                }
                line = line word
            }
            out(line rest)
        }'
}
# shellcheck disable=SC2329  # not every script calls each of these two
keep() { printf '%s' "$1" | tr ' ' '\037'; }
# shellcheck disable=SC2329
msg() {
    if [ "$UI_LANG" = es ]; then printf '%s\n' "$2"; else printf '%s\n' "$1"; fi | wrap80
}
# <<< ui-lang

DL="$HOME/Downloads"
HERE="$(cd "$(dirname "$0")" && pwd)"
# The box's names, from tools/device.sh: beside this script in the control panel app, in tools/ beside it in the
# download, one folder up in the repository.
for d in "$HERE" "$HERE/tools" "$HERE/../tools"; do
    if [ -f "$d/device.sh" ]; then . "$d/device.sh"; break; fi
done
[ -n "${FLASHER:-}" ] || { msg "Error: tools/device.sh isn't here. Run this from the download's folder, as it came."     "Error: No se encuentra tools/device.sh. Ejecútalo desde la carpeta de la descarga, tal como venía."; exit 1; }
EXTRACT_PY=extract-$SLUG-firmware.py
INSTALL_SH=$SLUG-firmware-install.sh
# The tools: beside this script in the control panel app, in tools/firmware beside it in the download, else in
# the checkout whose Installer/ holds it.
CHECKOUT=""
if [ -f "$HERE/$EXTRACT_PY" ]; then
    FW="$HERE"
elif [ -f "$HERE/tools/firmware/$EXTRACT_PY" ]; then
    FW="$HERE/tools/firmware"
else
    CHECKOUT="$(cd "$HERE/.." && pwd)"
    FW="$CHECKOUT/tools/firmware"
fi
EXTRACT="$FW/$EXTRACT_PY"
INSTALL="$FW/$INSTALL_SH"
# The flasher: the checkout's own build (`make flash`) when run from a checkout, else the installed one; never one
# beside the download, whose parent folder is the user's (Downloads, say).
FLASH=/usr/local/bin/$FLASHER
if [ -n "$CHECKOUT" ] && [ -x "$CHECKOUT/$FLASHER" ]; then FLASH="$CHECKOUT/$FLASHER"; fi

command -v python3 >/dev/null || { msg "python3 is required (install the Xcode Command Line Tools)." \
    "Hace falta python3 (instala las Xcode Command Line Tools)."; exit 1; }
[ -d "$DRIVER_PATH" ] || { msg "The $PRODUCT audio driver is not installed; run Install.command first." \
    "El driver de audio de la $PRODUCT_ES no está instalado; ejecuta primero Instalar.command."; exit 1; }

# Everything unpacked or extracted goes in WORK, which is deleted on exit; only a download the user made is left in
# ~/Downloads.
WORK=$(mktemp -d "${TMPDIR:-/tmp}/ranefw.XXXXXX")
trap 'rm -rf "$WORK"' EXIT

# Rane's zip: a copy in ~/Downloads (a browser may have added "(1)" to its name), else a download from each source in
# turn. Only a zip with the original's SHA-256 is used.
rane_ok() { [ "$(shasum -a 256 "$1" | cut -d' ' -f1)" = "$FW_SHA" ]; }
ZIP=""
while IFS= read -r z; do
    if rane_ok "$z"; then ZIP="$z"; break; fi
    name=$(basename "$z")
    msg "Ignoring $name: it is not Rane's original file." \
        "Se ignora $name: no es el archivo original de Rane."
done < <(find "$DL" -maxdepth 1 -iname "${FW_ZIP%.zip}*.zip" 2>/dev/null)
if [ -z "$ZIP" ]; then
    while IFS= read -r url; do
        host=${url#https://}; host=${host%%/*}
        msg "Downloading Rane's $FW_ZIP (firmware $FW_VERSION) from $host ..." \
            "Descargando $FW_ZIP de Rane (firmware $FW_VERSION) desde $host ..."
        if curl -fsSL --max-time 120 -o "$WORK/$FW_ZIP" "$url" && rane_ok "$WORK/$FW_ZIP"; then
            ZIP="$WORK/$FW_ZIP"
            break
        fi
        rm -f "$WORK/$FW_ZIP"
        msg "The download failed or was not Rane's original file." \
            "La descarga ha fallado o no era el archivo original de Rane."
    done <<< "$FW_URLS"
fi
if [ -z "$ZIP" ]; then
    # A source can refuse some addresses (VPNs, rate limits): a browser usually gets the file.
    url=$(printf '%s\n' "$FW_URLS" | head -1)
    echo
    msg "Download Rane's $FW_ZIP (firmware $FW_VERSION) into your Downloads folder, then run this again:" \
        "Descarga $FW_ZIP de Rane (firmware $FW_VERSION) en tu carpeta Descargas y vuelve a ejecutar esto:"
    msg "    $url" \
        "    $url"
    open "$url" 2>/dev/null || true
    exit 1
fi

name=$(basename "$ZIP")
msg "Using $name" \
    "Usando $name"
unzip -q -o "$ZIP" -d "$WORK/rane"
PKG="$WORK/rane/$FW_PKG"
[ -f "$PKG" ] || { msg "The zip has no $FW_PKG." "El zip no contiene $FW_PKG."; exit 1; }
msg "Extracting firmware from $FW_PKG ..." \
    "Extrayendo el firmware de $FW_PKG ..."
# The tools' own text goes through wrap80 too; what stops this script is the tool's status, not wrap80's.
python3 "$EXTRACT" "$PKG" "$WORK/out" | wrap80; [ "${PIPESTATUS[0]}" = 0 ] || exit 1
BOOT="$WORK/out/$FW_BOOT"
FINAL="$WORK/out/$FW_FINAL"
[ -f "$BOOT" ] && [ -f "$FINAL" ] || { msg "Extraction did not produce the expected firmware images." \
    "La extracción no ha producido las imágenes de firmware esperadas."; exit 1; }

echo
msg "Installing the firmware next to the driver..." \
    "Instalando el firmware junto al driver..."
msg "(Approve it when macOS asks: with your Mac's password or Touch ID.)" \
    "(Apruébalo cuando macOS lo pida: con la contraseña de tu Mac o con Touch ID.)"
sudo "$INSTALL" "$BOOT" "$FINAL" | wrap80; [ "${PIPESTATUS[0]}" = 0 ] || exit 1

echo
if [ ! -x "$FLASH" ]; then
    BUILD=$(keep "make flash")
    msg "$FLASHER, which writes the firmware over USB, is missing: install the driver package, or build it with '$BUILD', and run this again." \
        "Falta $FLASHER, que escribe el firmware por USB: instala el paquete del driver, o compílalo con '$BUILD', y vuelve a ejecutar esto."
    exit 0
fi
msg "Checking the $PRODUCT ..." \
    "Comprobando la $PRODUCT_ES ..."
"$FLASH" --check | wrap80; rc=${PIPESTATUS[0]}
case $rc in
    0)  ;;   # already holds this firmware, or runs newer
    3)  echo
        msg "Stop any audio on the $PRODUCT and quit Serato and $PANEL_NAME before continuing. The $PRODUCT Control Panel can stay open; change nothing in it until this has finished." \
            "Para el audio de la $PRODUCT_ES y cierra Serato y $PANEL_NAME antes de continuar. El $PRODUCT_ES Control Panel puede seguir abierto; no cambies nada en él hasta que esto termine."
        # Yes is y in English and s (sí) in Spanish: either is accepted in both.
        read -r -p "$(msg "Write the firmware to the $PRODUCT now? [y/N] " "¿Escribir ahora el firmware en la $PRODUCT_ES? [s/N] ")" answer
        if [[ "$answer" =~ ^[YySs] ]]; then "$FLASH" --update --yes; else msg "Nothing written." "No se ha escrito nada."; fi ;;
    *)  msg "$FLASHER could not check the box (see above); connect it and run this again." \
            "$FLASHER no ha podido comprobar el equipo (ver arriba); conéctalo y vuelve a ejecutar esto."; exit 1 ;;
esac
msg "Done." "Hecho."
