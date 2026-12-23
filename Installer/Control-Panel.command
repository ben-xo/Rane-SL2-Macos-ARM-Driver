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
msg "   RANE SL2 CONTROL PANEL — by pepelee and Ben XO         " \
    "   PANEL DE CONTROL RANE SL2 — by pepelee and Ben XO      "
msg "   Instagram: https://www.instagram.com/pepeleedj/        " \
    "   Instagram: https://www.instagram.com/pepeleedj/        "
msg "   Instagram: https://www.instagram.com/benxo/            " \
    "   Instagram: https://www.instagram.com/benxo/            "
echo "=========================================================="
echo ""
# The SL 2 Control Panel app if it is installed; if not, the status in Terminal.
if [ -d "/Applications/SL 2 Control Panel.app" ]; then
    open "/Applications/SL 2 Control Panel.app"
    exit 0
elif [ -x "/usr/local/bin/sl2panel" ]; then
    /usr/local/bin/sl2panel status
else
    msg "The sl2panel tool isn't installed yet at /usr/local/bin/sl2panel." \
        "La herramienta sl2panel aún no está instalada en /usr/local/bin/sl2panel."
    msg "Run Install.command or RaneSL2-macOS-Universal.pkg first." \
        "Ejecuta primero Instalar.command o RaneSL2-macOS-Universal.pkg."
fi
echo ""
read -p "$(msg "Press Return to close this window..." "Pulsa Retorno para cerrar esta ventana...")" || true
