#!/bin/bash
# Uninstall.command: removes everything the driver's package installs, and macOS's record of it. The same in every
# Rane driver but for its device block; the names come from tools/device.sh (tools/shared.txt).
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
# The device: what only the SL 2 removes besides what the package installs. leftovers: run with sudo's
# approval already given.
leftovers() {
    # The System Settings pane earlier versions of this package installed.
    sudo rm -rf "/Library/PreferencePanes/SL 2 Audio Control Panel.prefPane"
}
# ============================================================================================================

echo "=========================================================="
msg "   RANE $PRODUCT_UP DRIVER UNINSTALLER" \
    "   DESINSTALADOR DRIVER RANE $PRODUCT_ES_UP"
echo "=========================================================="
echo ""
APIS=${API_FRAMEWORKS// /, }
MIDI_EN=""; MIDI_ES=""
if [ -n "$MIDI_DRIVER" ]; then
    MIDI_EN=" the $MIDI_DRIVER.plugin MIDI driver,"
    MIDI_ES=" el driver MIDI $MIDI_DRIVER.plugin,"
fi
msg "This removes the $DRIVER_BUNDLE driver, the firmware image on this Mac, $APIS.framework,$MIDI_EN the $APP_NAME app and the Terminal tools (${BIN_TOOLS// /, })." \
    "Se eliminarán el driver $DRIVER_BUNDLE, la imagen de firmware de este Mac, $APIS.framework,$MIDI_ES la app $APP_NAME y las utilidades de Terminal (${BIN_TOOLS// /, })."
msg "(Approve it when macOS asks: with your Mac's password or Touch ID.)" \
    "(Apruébalo cuando macOS lo pida: con la contraseña de tu Mac o con Touch ID.)"
echo ""

# What the package installs, and the firmware image the flasher keeps beside the driver.
sudo rm -rf "$DRIVER_PATH"
sudo rm -rf "${DRIVER_PATH%.driver}.firmware"
for fw in $API_FRAMEWORKS; do sudo rm -rf "/Library/Frameworks/$fw.framework"; done
for k in $STUB_KEXTS; do sudo rm -rf "/Library/Extensions/$k.10.9.kext"; done
[ -z "$MIDI_DRIVER" ] || sudo rm -rf "/Library/Audio/MIDI Drivers/$MIDI_DRIVER.plugin"
sudo rm -rf "$APP_PATH"
for t in $BIN_TOOLS; do sudo rm -f "/usr/local/bin/$t"; done
leftovers
# macOS's record that the package is installed, so nothing that asks macOS still finds it there.
sudo pkgutil --forget "$PKG_ID" >/dev/null 2>&1 || true
sudo launchctl kickstart -kp system/com.apple.audio.coreaudiod >/dev/null 2>&1 || sudo killall coreaudiod >/dev/null 2>&1 || true
# AirPlayXPCHelper with it: one that was running before can loop re-registering with the new coreaudiod, keeping
# coreaudiod busy and every app that uses audio slow. launchd starts it again; it ignores SIGTERM.
sudo killall -9 AirPlayXPCHelper >/dev/null 2>&1 || true
# MIDIServer runs once for each logged-in user; as root, this stops every user's, so none keeps the MIDI driver
# loaded. launchd starts it again when an app next uses MIDI.
[ -z "$MIDI_DRIVER" ] || sudo killall MIDIServer >/dev/null 2>&1 || true

echo ""
msg "The Rane $PRODUCT driver has been uninstalled." \
    "Driver Rane $PRODUCT_ES desinstalado correctamente."
echo ""
read -r -p "$(msg "Press Return to close this window..." "Pulsa Retorno para cerrar esta ventana...")" || true
