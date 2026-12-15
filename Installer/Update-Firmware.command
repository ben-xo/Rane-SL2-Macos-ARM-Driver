#!/bin/bash
# Update-Firmware.command — restore (or update) the firmware of a Rane SL 2 over USB. Its Spanish twin,
# Español/Actualizar-Firmware.command, runs it in Spanish.
#
# The SL 2 keeps its firmware in an EEPROM on the box. If that firmware is lost, the box comes
# up in bootloader mode — all its LEDs stay off, and System Information shows "Unnamed Device"
# (vendor 0x1cc5, product 0x0013, bcdDevice 0x0000) — and passes no audio until the firmware is
# written again. (A box that does not enumerate at all needs tools/firmware/RECOVERY.md instead.)
# The firmware is Rane's and is not part of this driver. The newest, 2.00, is in Rane's last SL 2
# driver for Mac, SL2-2.0.1f2.zip; Rane no longer hosts it, but the Internet Archive keeps a copy.
# Firmware 1.10 is in the free "Serato Scratch Live" download for Mac. This script:
#   1. finds SL2-2.0.1f2.zip in ~/Downloads, or downloads it from the Internet Archive; the zip is
#      checked against its SHA-256, so only Rane's original file is used;
#   2. failing that, finds the Scratch Live download (.dmg, or the .zip it comes in) in
#      ~/Downloads, or says where to download either and opens the 2.00 download;
#   3. extracts the firmware from Rane's SL2 package (tools/firmware/extract-sl2-firmware.py),
#   4. installs it where sl2flash looks for it (/Library/Audio/Plug-Ins/HAL/SL2Device.firmware),
#   5. checks the attached box with sl2flash and, if its EEPROM does not already hold this
#      firmware, asks before writing it. sl2flash never writes older firmware than the box runs.
# Nothing else from either download is installed or kept, and a download found in ~/Downloads is
# left untouched. Uninstall.command removes the firmware image on this Mac with the driver.
#
# It needs the SL 2 audio driver installed (Install.command). It runs from the download (tools from
# its tools/firmware), from the control panel app, which carries it with those tools ("Update
# Firmware…"), or from Installer/ in a checkout of this repository (tools from tools/firmware). It
# uses the checkout's own sl2flash (`make flash`) when run from a checkout, else the one the driver
# package installs.
set -e

# >>> ui-lang: the same in every end-user script that speaks Spanish; tools/check-package.sh (check 8) checks the
# copies are identical. UI_LANG comes from the environment: es when one of the download's Español/ commands runs
# this one, en otherwise, whatever the Mac's language (docs/LOCALISATION.md). msg EN ES prints the message in
# that language, with a newline.
[ "${UI_LANG:-}" = es ] || UI_LANG=en
export UI_LANG
msg() {
    if [ "$UI_LANG" = es ]; then printf '%s\n' "$2"; else printf '%s\n' "$1"; fi
}
# <<< ui-lang

# Rane's zip as the Internet Archive captured it in 2017 ("id_": the file exactly as served).
RANE_URL="https://web.archive.org/web/20170722091911id_/http://dj.rane.com/files/product-downloads/SL2-2.0.1f2.zip"
RANE_SHA="00e7ebe5a8d22617725ab52a8ee4922b6b88df16823cbaf12dfcd86398c328de"
SL_URL="https://serato.com/scratchlive/downloads/mac"
DL="$HOME/Downloads"
HERE="$(cd "$(dirname "$0")" && pwd)"
# The tools: beside this script in the control panel app, in tools/firmware beside it in the download, else in
# the checkout whose Installer/ holds it.
CHECKOUT=""
if [ -f "$HERE/extract-sl2-firmware.py" ]; then
    FW="$HERE"
elif [ -f "$HERE/tools/firmware/extract-sl2-firmware.py" ]; then
    FW="$HERE/tools/firmware"
else
    CHECKOUT="$(cd "$HERE/.." && pwd)"
    FW="$CHECKOUT/tools/firmware"
fi
EXTRACT="$FW/extract-sl2-firmware.py"
INSTALL="$FW/sl2-firmware-install.sh"
# sl2flash: the checkout's own build (`make flash`) when run from a checkout, else the installed one; never one
# beside the download, whose parent folder is the user's (Downloads, say).
FLASH=/usr/local/bin/sl2flash
if [ -n "$CHECKOUT" ] && [ -x "$CHECKOUT/sl2flash" ]; then FLASH="$CHECKOUT/sl2flash"; fi
DRIVER="/Library/Audio/Plug-Ins/HAL/SL2Device.driver"

command -v python3 >/dev/null || { msg "python3 is required (install the Xcode Command Line Tools)." \
    "Hace falta python3 (instala las Xcode Command Line Tools)."; exit 1; }
[ -d "$DRIVER" ] || { msg "The SL 2 audio driver is not installed; run Install.command first." \
    "El driver de audio de la SL 2 no está instalado; ejecuta primero Instalar.command."; exit 1; }

# Everything unpacked or extracted goes in WORK, which is deleted on exit; only the download
# itself is left in ~/Downloads.
WORK=$(mktemp -d "${TMPDIR:-/tmp}/sl2fw.XXXXXX")
cleanup() { hdiutil detach "$WORK/dmg" -quiet 2>/dev/null || true; rm -rf "$WORK"; }
trap cleanup EXIT

# Rane's 2.0.1f2 zip (firmware 2.00): a copy in ~/Downloads (a browser may have added "(1)" to
# its name), else a fresh download. Only a zip with the original's SHA-256 is used.
rane_ok() { [ "$(shasum -a 256 "$1" | cut -d' ' -f1)" = "$RANE_SHA" ]; }
ZIP=""
while IFS= read -r z; do
    if rane_ok "$z"; then ZIP="$z"; break; fi
    name=$(basename "$z")
    msg "Ignoring $name: it is not Rane's original file." \
        "Se ignora $name: no es el archivo original de Rane."
done < <(find "$DL" -maxdepth 1 -iname "SL2-2.0.1f2*.zip" 2>/dev/null)
if [ -z "$ZIP" ]; then
    msg "Downloading Rane's SL 2 driver 2.0.1f2 (firmware 2.00) from the Internet Archive ..." \
        "Descargando el driver SL 2 2.0.1f2 de Rane (firmware 2.00) desde Internet Archive ..."
    if curl -fsSL --max-time 120 -o "$WORK/SL2-2.0.1f2.zip" "$RANE_URL" && rane_ok "$WORK/SL2-2.0.1f2.zip"; then
        ZIP="$WORK/SL2-2.0.1f2.zip"
    else
        msg "The download failed or was not Rane's original file." \
            "La descarga ha fallado o no era el archivo original de Rane."
    fi
fi

PKG=""
if [ -n "$ZIP" ]; then
    name=$(basename "$ZIP")
    msg "Using $name" \
        "Usando $name"
    unzip -q -o "$ZIP" -d "$WORK/rane"
    PKG="$WORK/rane/SL2.pkg"
else
    # Scratch Live's driver (firmware 1.10): enough to restore a box in bootloader mode.
    DMG=$(find "$DL" -maxdepth 2 -iname "Serato Scratch Live*.dmg" 2>/dev/null | head -1)
    if [ -z "$DMG" ]; then
        SLZIP=$(find "$DL" -maxdepth 1 -iname "Serato Scratch Live*Mac*.zip" 2>/dev/null | head -1)
        if [ -n "$SLZIP" ]; then
            name=$(basename "$SLZIP")
            msg "Unpacking $name ..." \
                "Descomprimiendo $name ..."
            unzip -q -o "$SLZIP" -d "$WORK/zip"
            DMG=$(find "$WORK/zip" -maxdepth 2 -iname "Serato Scratch Live*.dmg" 2>/dev/null | head -1)
        fi
    fi
    if [ -z "$DMG" ]; then
        echo
        msg "Download one of these into your Downloads folder, then run this again:" \
            "Descarga uno de estos en tu carpeta Descargas y vuelve a ejecutar esto:"
        msg "  - firmware 2.00 (recommended): Rane's SL2-2.0.1f2.zip, from" \
            "  - firmware 2.00 (recomendado): SL2-2.0.1f2.zip de Rane, desde"
        msg "        $RANE_URL" \
            "        $RANE_URL"
        msg "  - firmware 1.10: 'Scratch Live 2.5.0 for Mac OS X', from" \
            "  - firmware 1.10: 'Scratch Live 2.5.0 for Mac OS X', desde"
        msg "        $SL_URL" \
            "        $SL_URL"
        msg "    (the page asks you to sign in; a free Serato account is enough)" \
            "    (la página pide iniciar sesión; basta una cuenta gratuita de Serato)"
        open "$RANE_URL" 2>/dev/null || true
        exit 1
    fi
    name=$(basename "$DMG")
    msg "Using $name (firmware 1.10)" \
        "Usando $name (firmware 1.10)"
    mkdir -p "$WORK/dmg"
    hdiutil attach -readonly -nobrowse -quiet -mountpoint "$WORK/dmg" "$DMG"
    PKG=$(find "$WORK/dmg" -iname "SL2*.pkg" 2>/dev/null | head -1)
    [ -n "$PKG" ] || { msg "The disk image has no Rane SL2 driver package." \
        "La imagen de disco no contiene el paquete del driver SL2 de Rane."; exit 1; }
fi

name=$(basename "$PKG")
msg "Extracting firmware from $name ..." \
    "Extrayendo el firmware de $name ..."
python3 "$EXTRACT" "$PKG" "$WORK/out"
BOOT="$WORK/out/sl2_bootstrap_firmware.deobfuscated.bin"
FINAL="$WORK/out/sl2_final_firmware.deobfuscated.bin"
[ -f "$BOOT" ] && [ -f "$FINAL" ] || { msg "Extraction did not produce the expected firmware images." \
    "La extracción no ha producido las imágenes de firmware esperadas."; exit 1; }

echo
msg "Installing the firmware next to the driver..." \
    "Instalando el firmware junto al driver..."
msg "(Approve it when macOS asks: with your Mac's password or Touch ID.)" \
    "(Apruébalo cuando macOS lo pida: con la contraseña de tu Mac o con Touch ID.)"
sudo "$INSTALL" "$BOOT" "$FINAL"

echo
if [ ! -x "$FLASH" ]; then
    msg "sl2flash, which writes the firmware over USB, is missing: install the driver package, or" \
        "Falta sl2flash, que escribe el firmware por USB: instala el paquete del driver, o"
    msg "build it with 'make flash', and run this again." \
        "compílalo con 'make flash', y vuelve a ejecutar esto."
    exit 0
fi
msg "Checking the SL 2 ..." \
    "Comprobando la SL 2 ..."
rc=0; "$FLASH" --check || rc=$?
case $rc in
    0)  ;;   # already holds this firmware
    3)  echo
        msg "Stop any audio on the SL 2 and quit Serato and sl2panel before continuing. The SL 2" \
            "Para el audio de la SL 2 y cierra Serato y sl2panel antes de continuar. El SL 2"
        msg "Control Panel can stay open; change nothing in it until this has finished." \
            "Control Panel puede seguir abierto; no cambies nada en él hasta que esto termine."
        read -r -p "$(msg "Write the firmware to the SL 2 now? [y/N] " "¿Escribir ahora el firmware en la SL 2? [s/N] ")" answer
        if [[ "$answer" =~ ^[YySs] ]]; then "$FLASH" --update --yes; else msg "Nothing written." "No se ha escrito nada."; fi ;;
    *)  msg "sl2flash could not check the box (see above); connect it and run this again." \
            "sl2flash no ha podido comprobar el equipo (ver arriba); conéctalo y vuelve a ejecutar esto."; exit 1 ;;
esac
msg "Done." "Hecho."
