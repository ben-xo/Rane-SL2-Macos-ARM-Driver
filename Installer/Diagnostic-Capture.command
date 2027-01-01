#!/bin/bash
# The diagnostic, for when something's wrong: no questions, one text file on the Desktop for a Bug
# report. English only: it has no Español/ twin, and the diagnostic it runs speaks English (UI_LANG=en).
export UI_LANG=en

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
echo "=========================================================="
echo "   RANE SL 2 DIAGNOSTIC CAPTURE                           "
echo "=========================================================="
echo ""
wrap80 <<'EOF'
Run this when something's wrong. It asks nothing: it writes one text file on your Desktop with what this Mac, the driver and the SL 2 report. Attach the file to a Bug report on GitHub.
To help test the driver instead, run Test-Kit.command. Run one of the two, not both: the test kit's zip has the diagnostic in it.
It keeps no names, serial numbers or personal files.
EOF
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
    echo "The diagnostic isn't here: keep this command in the download's folder, beside its tools folder." | wrap80
fi
echo ""
read -r -p "Press Return to close this window..." || true
