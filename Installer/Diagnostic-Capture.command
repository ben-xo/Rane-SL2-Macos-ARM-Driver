#!/bin/bash
# The diagnostic, for when something's wrong: a few seconds, no questions, one text file on the Desktop for a Bug
# report. English only: it has no Español/ twin, and the diagnostic it runs speaks English (UI_LANG=en).
export UI_LANG=en

clear 2>/dev/null || true   # no screen to clear (TERM=dumb or none: sudo from a script, ssh) is no reason to stop
echo "=========================================================="
echo "   RANE SL 2 DIAGNOSTIC CAPTURE                           "
echo "=========================================================="
echo ""
echo "This takes a few seconds and asks nothing: it writes one text file on your Desktop with what this Mac,"
echo "the driver and the SL 2 report. Use it when something's wrong, and attach the file to a Bug report on GitHub."
echo "To help test the driver instead, run Test-Kit.command (guided, about 10 minutes; its zip includes this)."
echo "It keeps no names, serial numbers or personal files. Read it before you attach it."
echo ""
# The diagnostic in this download, beside this command; it works before the driver is installed. The file it
# writes opens in TextEdit, to read.
DIR=$(cd "$(dirname "$0")" && pwd)
if [ -f "$DIR/tools/kit/sl2diag.sh" ]; then
    if /bin/bash "$DIR/tools/kit/sl2diag.sh"; then
        open -t "$(ls -t "$HOME/Desktop"/rane-sl2-diagnostic-*.txt | head -1)" 2>/dev/null
    fi
else
    echo "The diagnostic isn't here: keep this command in the download's folder, beside its tools folder."
fi
echo ""
read -r -p "Press ENTER to close this window..." || true
