#!/bin/bash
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
msg "   RANE SL 2 TEST KIT                                     " \
    "   KIT DE PRUEBAS RANE SL 2                               "
echo "=========================================================="
echo ""
msg "Never test before a gig. The kit checks the driver, then asks you a few short questions and steps:" \
    "Nunca pruebes antes de una actuación. El kit comprueba el driver y después te hace unas preguntas y pasos cortos:"
msg "listen for a quiet tone, and (if you use it) say what the decks of Serato DJ Pro 2.5.5 show as it opens, and play a track for about a minute." \
    "escuchar un tono suave y (si lo usas) decir lo que muestran los decks de Serato DJ Pro 2.5.5 al abrirse, y poner una pista durante un minuto."
msg "How long it takes is not yet timed on this model. Press Return without typing anything to skip a question." \
    "Cuánto tarda: aún sin cronometrar en este modelo. Pulsa Retorno sin escribir nada para saltar una pregunta."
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
read -p "$(msg "Press Return to close this window..." "Pulsa Retorno para cerrar esta ventana...")" || true
