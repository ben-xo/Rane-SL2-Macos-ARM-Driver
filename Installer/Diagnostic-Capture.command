#!/bin/bash
# The diagnostic, for when something's wrong: no questions, one text file on the Desktop for a Bug
# report. English only: it has no Español/ twin, and the diagnostic it runs speaks English (UI_LANG=en).
export UI_LANG=en

clear 2>/dev/null || true   # no screen to clear (TERM=dumb or none: sudo from a script, ssh) is no reason to stop
echo "=========================================================="
echo "   RANE SL 2 DIAGNOSTIC CAPTURE                           "
echo "=========================================================="
echo ""
echo "Run this when something's wrong. It asks nothing: it writes one text file on your Desktop with what"
echo "this Mac, the driver and the SL 2 report. Attach the file to a Bug report on GitHub."
echo "To help test the driver instead, run Test-Kit.command. Run one of the two, not both: the test kit's zip has the diagnostic in it."
echo "It keeps no names, serial numbers or personal files."
echo ""
# The diagnostic in this download, beside this command; it works before the driver is installed. Then a Finder
# window on the Desktop with the file selected, as the test kit does with its zip, said before it opens.
DIR=$(cd "$(dirname "$0")" && pwd)
if [ -f "$DIR/tools/kit/sl2diag.sh" ]; then
    if /bin/bash "$DIR/tools/kit/sl2diag.sh"; then
        echo "A Finder window opens with the file selected."
        # shellcheck disable=SC2012  # ls -t gives the newest; the names are the diagnostic's own, with no odd characters
        open -R "$(ls -t "$HOME/Desktop"/rane-sl2-diagnostic-*.txt | head -1)" 2>/dev/null
    fi
else
    echo "The diagnostic isn't here: keep this command in the download's folder, beside its tools folder."
fi
echo ""
read -r -p "Press Return to close this window..." || true
