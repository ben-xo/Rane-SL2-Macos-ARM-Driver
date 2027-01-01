#!/bin/bash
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
msg "   RANE SL 2 TEST KIT                                     " \
    "   KIT DE PRUEBAS RANE SL 2                               "
echo "=========================================================="
echo ""
msg "Never test before a gig. The kit checks the driver, then asks you a few short questions and steps: listen for a quiet tone, and (if you use it) say what the decks of Serato DJ Pro 2.5.5 show as it opens, and play a track for about a minute." \
    "Nunca pruebes antes de una actuación. El kit comprueba el driver y después te hace unas preguntas y pasos cortos: escuchar un tono suave y (si lo usas) decir lo que muestran los decks de Serato DJ Pro 2.5.5 al abrirse, y poner una pista durante un minuto."
msg "Press Return without typing anything to skip a question." \
    "Pulsa Retorno sin escribir nada para saltar una pregunta."
msg "Keep the mixer's master, booth and headphone levels low. Nothing is written to the SL 2." \
    "Mantén bajos el master, la cabina y los auriculares del mezclador. No se escribe nada en la SL 2."
msg "At the end, one zip of results appears on your Desktop, with the diagnostic in it: attach it to the SL 2 test report on GitHub." \
    "Al final aparece en tu Escritorio un zip con los resultados y el diagnóstico: adjúntalo al test report de la SL 2 en GitHub."
msg "To report a problem only, run Diagnostic-Capture.command instead, for when something's wrong: no questions, one text file on your Desktop to attach to a Bug report." \
    "Para solo informar de un problema, ejecuta en su lugar Diagnostic-Capture.command, en la carpeta de arriba (en inglés), para cuando algo falla: sin preguntas, un archivo de texto en el Escritorio para adjuntar a un \"Bug report\"."
msg "Run one of the two, not both: this kit's zip has the diagnostic in it." \
    "Ejecuta uno de los dos, no ambos: el zip de este kit ya incluye el diagnóstico."
echo ""
# The kit in this download, beside this command.
DIR=$(cd "$(dirname "$0")" && pwd)
if [ -f "$DIR/tools/kit/sl2kit.sh" ]; then
    /bin/bash "$DIR/tools/kit/sl2kit.sh"
else
    msg "The test kit isn't here: keep this command in the download's folder, beside its tools folder." \
        "El kit de pruebas no está aquí: deja este comando en la carpeta de la descarga, junto a su carpeta tools."
fi
echo ""
read -r -p "$(msg "Press Return to close this window..." "Pulsa Retorno para cerrar esta ventana...")" || true
