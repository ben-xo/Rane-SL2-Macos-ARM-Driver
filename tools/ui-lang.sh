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
