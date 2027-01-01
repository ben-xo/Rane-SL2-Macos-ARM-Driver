#!/bin/bash
# Install.command: installs the driver's package, which sits beside it, and says what went where. The same in
# every Rane driver but for its device block; the names come from tools/device.sh (tools/shared.txt).
set -e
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
PKG="$DIR/$PKG_FILE"

# ============================================================================================================
# The device: what only the SL 2's installer says.
# banner: the lines under the title. notice: anything to read before installing. closing: the lines under
# "INSTALLATION COMPLETE".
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
notice() { :; }
closing() {
    msg "   by pepelee and Ben XO" \
        "   by pepelee and Ben XO"
    msg "   Instagram: @pepeleedj (instagram.com/pepeleedj/)" \
        "   Instagram: @pepeleedj (instagram.com/pepeleedj/)"
    msg "   Instagram: @benxo (instagram.com/benxo/)" \
        "   Instagram: @benxo (instagram.com/benxo/)"
}
# ============================================================================================================

echo "=========================================================="
msg "   RANE $PRODUCT_UP DRIVER INSTALLER (Apple Silicon and Intel)" \
    "   INSTALADOR DEL DRIVER RANE $PRODUCT_ES_UP (Apple Silicon e Intel)"
banner
echo "=========================================================="
echo ""
notice

if [ ! -f "$PKG" ]; then
    AT=$(keep "$PKG")
    msg "Error: $AT isn't in this folder." \
        "Error: No se encuentra $AT en esta carpeta."
    read -r -p "$(msg "Press Return to quit..." "Pulsa Retorno para salir...")"
    exit 1
fi

msg "Removing macOS's quarantine block (Gatekeeper)..." \
    "Eliminando bloqueo de cuarentena de macOS (Gatekeeper)..."
xattr -cr "$DIR" 2>/dev/null || true

# The package's version, and the installed driver's (empty: there is none).
NEW=$(tar -xOf "$PKG" Distribution | sed -nE '/<pkg-ref .*version=/s/.* version="([^"]*)".*/\1/p')
# macOS 12's plutil prints why it failed where the version would be, so only what it prints on success counts.
installed_version() {
    local v
    if v=$(plutil -extract CFBundleShortVersionString raw -o - "$DRIVER_PLIST" 2>/dev/null); then echo "$v"; fi
}
OLD=$(installed_version)

APIS=${API_FRAMEWORKS// /, }
msg "Installing the Rane $PRODUCT CoreAudio driver, $APIS (Serato DJ) and the Control Panel..." \
    "Instalando el driver CoreAudio de Rane $PRODUCT_ES, $APIS (Serato DJ) y el Panel de Control..."
if [ -z "$OLD" ]; then
    msg "Installing version $NEW. No earlier version was found." \
        "Instalando la versión $NEW. No se ha encontrado ninguna versión anterior."
elif [ "$OLD" = "$NEW" ]; then
    msg "Replacing version $OLD with another copy of $NEW." \
        "Reemplazando la versión $OLD por otra copia de la $NEW."
else
    msg "Replacing version $OLD with $NEW." \
        "Reemplazando la versión $OLD por la $NEW."
fi
msg "(Approve it when macOS asks: with your Mac's password or Touch ID.)" \
    "(Apruébalo cuando macOS lo pida: con la contraseña de tu Mac o con Touch ID.)"
echo ""
# It worked if the installer says so and the driver on the disk is the package's.
failed=""
sudo installer -pkg "$PKG" -target / || failed=yes
NOW=$(installed_version)
[ "$NOW" = "$NEW" ] || failed=yes

echo ""
if [ -n "$failed" ]; then
    echo "=========================================================="
    msg "   THE INSTALLATION FAILED" \
        "   LA INSTALACIÓN HA FALLADO"
    echo "=========================================================="
    if [ -z "$NOW" ]; then
        msg " - No driver is installed." \
            " - No hay ningún driver instalado."
    else
        msg " - Installed version: $NOW. This package is $NEW." \
            " - Versión instalada: $NOW. Este paquete es la $NEW."
    fi
    msg " - Open Install.command again." \
        " - Abre Instalar.command otra vez."
    echo ""
    read -r -p "$(msg "Press Return to close this window..." "Pulsa Retorno para cerrar esta ventana...")" || true
    exit 1
fi
echo "=========================================================="
msg "   INSTALLATION COMPLETE" \
    "   INSTALACIÓN COMPLETADA"
closing
echo "=========================================================="
if [ -z "$OLD" ]; then
    msg " - Installed version: $NOW" \
        " - Versión instalada: $NOW"
else
    msg " - Installed version: $NOW (it was $OLD)" \
        " - Versión instalada: $NOW (antes: $OLD)"
fi
msg " - CoreAudio driver: $DRIVER_PATH" \
    " - Driver CoreAudio: $DRIVER_PATH"
if [ -n "$MIDI_DRIVER" ]; then
    MIDI_AT=$(keep "/Library/Audio/MIDI Drivers/$MIDI_DRIVER.plugin")
    msg " - MIDI driver: $MIDI_AT" \
        " - Driver MIDI: $MIDI_AT"
fi
for fw in $API_FRAMEWORKS; do
    msg " - Serato DJ (2.5.5) library: /Library/Frameworks/$fw.framework" \
        " - Librería Serato DJ (2.5.5): /Library/Frameworks/$fw.framework"
done
APP_AT=$(keep "$APP_PATH")
msg " - Control app: $APP_AT" \
    " - App de control: $APP_AT"
msg " - Terminal tools: /usr/local/bin/${BIN_TOOLS// /, }" \
    " - Utilidades de Terminal: /usr/local/bin/${BIN_TOOLS// /, }"
msg " - The audio engine (coreaudiod) has been restarted." \
    " - Se ha reiniciado el motor de audio (coreaudiod)."
if [ -n "$MIDI_DRIVER" ]; then
    msg " - So has the MIDI server (MIDIServer)." \
        " - También el servidor MIDI (MIDIServer)."
fi
msg " - If Rane's original driver was installed, it has been removed." \
    " - Si estaba instalado el driver original de Rane, se ha eliminado."
# Rane's own kext, on an Intel Mac: the installer unloads it where it can, and only a restart takes out one still
# loaded. Checked here, so the notice is definite.
rane_kext=""
for id in $RANE_KEXTS; do
    kmutil showloaded --list-only -b "$id" 2>/dev/null | grep -q "$id" && rane_kext=$id
done
if [ -n "$rane_kext" ]; then
    msg " - Restart the Mac now: Rane's original driver is still loaded." \
        " - Reinicia el Mac ahora: el driver original de Rane sigue cargado."
else
    msg " - No restart needed." \
        " - No hace falta reiniciar el Mac."
fi
# The last step: the control panel, where the box's firmware and settings are.
msg " - Opening the Control Panel." \
    " - Abriendo el Panel de Control."
open "$APP_PATH" 2>/dev/null || true
echo ""
read -r -p "$(msg "Press Return to close this window..." "Pulsa Retorno para cerrar esta ventana...")" || true
