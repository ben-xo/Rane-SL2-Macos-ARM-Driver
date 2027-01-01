#!/bin/bash
# Control-Panel.command: opens the Control Panel app, or shows the status in Terminal if only the status tool is
# installed. The same in every Rane driver but for its device block; the names come from tools/device.sh
# (tools/shared.txt).
DIR="$(cd "$(dirname "$0")" && pwd)"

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
    "$PANEL_INSTALLED" status | wrap80
else
    msg "The $PANEL_NAME tool isn't installed yet at $PANEL_INSTALLED." \
        "La herramienta $PANEL_NAME aún no está instalada en $PANEL_INSTALLED."
    msg "Run Install.command or $PKG_FILE first." \
        "Ejecuta primero Instalar.command o $PKG_FILE."
fi
echo ""
read -r -p "$(msg "Press Return to close this window..." "Pulsa Retorno para cerrar esta ventana...")" || true
