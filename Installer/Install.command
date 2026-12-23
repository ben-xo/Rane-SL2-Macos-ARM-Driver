#!/bin/bash
set -e
DIR="$(cd "$(dirname "$0")" && pwd)"
PKG="$DIR/RaneSL2-macOS-Universal.pkg"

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

clear 2>/dev/null || true   # no screen to clear (TERM=dumb or none: sudo from a script, ssh) is no reason to stop
echo "=========================================================="
msg "   RANE SL 2 DRIVER INSTALLER (Apple Silicon and Intel)   " \
    "   INSTALADOR DEL DRIVER RANE SL 2 (Apple Silicon e Intel)"
msg "   Original idea and project by: pepelee (PPLEE)          " \
    "   Idea original y proyecto por: pepelee (PPLEE)          "
msg "   Co-authored and maintained with: Ben XO                " \
    "   Coautor y mantenedor: Ben XO                           "
msg "   Instagram: https://www.instagram.com/pepeleedj/        " \
    "   Instagram: https://www.instagram.com/pepeleedj/        "
msg "   Instagram: https://www.instagram.com/benxo/            " \
    "   Instagram: https://www.instagram.com/benxo/            "
echo "=========================================================="
echo ""

if [ ! -f "$PKG" ]; then
    msg "Error: $PKG isn't in this folder." \
        "Error: No se encuentra $PKG en esta carpeta."
    read -p "$(msg "Press Return to quit..." "Pulsa Retorno para salir...")"
    exit 1
fi

msg "Removing macOS's quarantine block (Gatekeeper)..." \
    "Eliminando bloqueo de cuarentena de macOS (Gatekeeper)..."
xattr -cr "$DIR" 2>/dev/null || true

msg "Installing the Rane SL2 CoreAudio driver, SL2Api (Serato DJ) and the Control Panel..." \
    "Instalando Rane SL2 CoreAudio Driver, SL2Api (Serato DJ) y Panel de Control..."
msg "(Approve it when macOS asks: with your Mac's password or Touch ID.)" \
    "(Apruébalo cuando macOS lo pida: con la contraseña de tu Mac o con Touch ID.)"
echo ""
sudo installer -pkg "$PKG" -target /

echo ""
echo "=========================================================="
msg "   INSTALLATION COMPLETE — by pepelee and Ben XO          " \
    "   INSTALACIÓN COMPLETADA — by pepelee and Ben XO         "
msg "   Instagram: @pepeleedj (instagram.com/pepeleedj/)       " \
    "   Instagram: @pepeleedj (instagram.com/pepeleedj/)       "
msg "   Instagram: @benxo (instagram.com/benxo/)               " \
    "   Instagram: @benxo (instagram.com/benxo/)               "
echo "=========================================================="
msg " - CoreAudio driver: /Library/Audio/Plug-Ins/HAL/SL2Device.driver" \
    " - Driver CoreAudio: /Library/Audio/Plug-Ins/HAL/SL2Device.driver"
msg " - Serato DJ (2.5.5) library: /Library/Frameworks/SL2Api.framework" \
    " - Librería Serato DJ (2.5.5): /Library/Frameworks/SL2Api.framework"
msg " - Control app: /Applications/SL 2 Control Panel.app" \
    " - App de control: /Applications/SL 2 Control Panel.app"
msg " - Terminal tools: /usr/local/bin/sl2panel, sl2dump, sl2flash" \
    " - Utilidades de Terminal: /usr/local/bin/sl2panel, sl2dump, sl2flash"
msg " - The audio engine (coreaudiod) has been restarted." \
    " - Se ha reiniciado el motor de audio (coreaudiod)."
# Rane's own kext (com.rane.driver.sl2, or .sl2.10.6 in its 1.0.x), on an Intel Mac: the installer unloads it where it can, and
# only a restart takes out one still loaded. Checked here, so the notice is definite.
rane_kext=""
for id in com.rane.driver.sl2 com.rane.driver.sl2.10.6; do
    kmutil showloaded --list-only -b "$id" 2>/dev/null | grep -q "$id" && rane_kext=$id
done
if [ -n "$rane_kext" ]; then
    msg " - Restart the Mac now: Rane's original driver is still loaded." \
        " - Reinicia el Mac ahora: el driver original de Rane sigue cargado."
else
    msg " - No restart needed." \
        " - No hace falta reiniciar el Mac."
fi
echo ""
read -p "$(msg "Press Return to close this window..." "Pulsa Retorno para cerrar esta ventana...")" || true
