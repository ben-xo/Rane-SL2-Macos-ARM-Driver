#!/bin/bash
# Control-Panel.command: opens the Control Panel app, or shows the status in Terminal if only the status tool is
# installed. The same in every Rane driver but for its device block; the names come from tools/device.sh
# (tools/shared.txt).
DIR="$(cd "$(dirname "$0")" && pwd)"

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

# The device's names, from tools/device.sh: beside this command in the download, one folder up in the repository.
for d in "$DIR/tools" "$DIR/../tools"; do
    if [ -f "$d/device.sh" ]; then . "$d/device.sh"; break; fi
done
if [ -z "${PKG_FILE:-}" ]; then
    msg "Error: tools/device.sh isn't here. Run this from the download's folder, as it came." \
        "Error: No se encuentra tools/device.sh. Ejecútalo desde la carpeta de la descarga, tal como venía."
    read -r -p "$(msg "Press Return to quit..." "Pulsa Retorno para salir...")" || true
    exit 1
fi
# The names in capitals, for the title lines.
PRODUCT_UP=$(tr '[:lower:]' '[:upper:]' <<< "$PRODUCT")
PRODUCT_ES_UP=$(tr '[:lower:]' '[:upper:]' <<< "$PRODUCT_ES")

# ============================================================================================================
# The device: banner, the lines under the title.
banner() {
    msg "   Original idea and project by: pepelee (PPLEE)" \
        "   Idea original y proyecto por: pepelee (PPLEE)"
    msg "   Co-authored and maintained with: Ben XO" \
        "   Coautor y mantenedor: Ben XO"
    msg "   Instagram: https://www.instagram.com/pepeleedj/" \
        "   Instagram: https://www.instagram.com/pepeleedj/"
    msg "   Instagram: https://www.instagram.com/benxo/" \
        "   Instagram: https://www.instagram.com/benxo/"
}
# ============================================================================================================

echo "=========================================================="
msg "   RANE $PRODUCT_UP CONTROL PANEL" \
    "   PANEL DE CONTROL RANE $PRODUCT_ES_UP"
banner
echo "=========================================================="
echo ""
# The Control Panel app if it is installed; if not, the status in Terminal.
if [ -d "$APP_PATH" ]; then
    open "$APP_PATH"
    exit 0
elif [ -x "$PANEL_INSTALLED" ]; then
    "$PANEL_INSTALLED" status
else
    msg "The $PANEL_NAME tool isn't installed yet at $PANEL_INSTALLED." \
        "La herramienta $PANEL_NAME aún no está instalada en $PANEL_INSTALLED."
    msg "Run Install.command or $PKG_FILE first." \
        "Ejecuta primero Instalar.command o $PKG_FILE."
fi
echo ""
read -r -p "$(msg "Press Return to close this window..." "Pulsa Retorno para cerrar esta ventana...")" || true
