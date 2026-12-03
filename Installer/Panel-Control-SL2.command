#!/bin/bash
# >>> ui-lang: copied verbatim into every end-user script; tools/check-package.sh compares each copy with
# tools/ui-lang.sh. UI_LANG is es when the first of the user's preferred languages (System Settings >
# General > Language & Region) is Spanish (es, es-ES, es-419...), and en for any other language or none.
# msg EN ES prints the message in that language, with a newline.
ui_lang() {
    local first
    # defaults prints the list as "(", then one entry a line ('    "es-419",'): take the second line, bare.
    first=$(defaults read -g AppleLanguages 2>/dev/null | sed -n '2{s/[[:space:]",]//g;p;}') || first=
    case "$first" in
        es | es-* | es_*) echo es ;;
        *) echo en ;;
    esac
}
UI_LANG=$(ui_lang)
msg() {
    if [ "$UI_LANG" = es ]; then printf '%s\n' "$2"; else printf '%s\n' "$1"; fi
}
# <<< ui-lang

clear
echo "=========================================================="
msg "   RANE SL2 CONTROL PANEL — by pepelee (@pepeleedj)       " \
    "   PANEL DE CONTROL RANE SL2 — by pepelee (@pepeleedj)    "
msg "   Instagram: https://www.instagram.com/pepeleedj/        " \
    "   Instagram: https://www.instagram.com/pepeleedj/        "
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
        "La herramienta sl2panel aun no esta instalada en /usr/local/bin/sl2panel."
    msg "Run Instalar-Rane-SL2.command (install) or RaneSL2-macOS-Universal.pkg first." \
        "Ejecuta primero Instalar-Rane-SL2.command o RaneSL2-macOS-Universal.pkg"
fi
echo ""
read -p "$(msg "Press ENTER to close this window..." "Pulsa ENTER para cerrar esta ventana...")"
