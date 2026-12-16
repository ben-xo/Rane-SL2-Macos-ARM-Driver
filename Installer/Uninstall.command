#!/bin/bash
set -e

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
msg "   RANE SL2 DRIVER UNINSTALLER                            " \
    "   DESINSTALADOR DRIVER RANE SL2                          "
echo "=========================================================="
echo ""
msg "This removes the SL2Device.driver driver, the firmware image on this Mac, SL2Api.framework, the SL 2 Control Panel app and the Terminal tools." \
    "Se eliminarán el driver SL2Device.driver, la imagen de firmware de este Mac, SL2Api.framework, la app SL 2 Control Panel y las utilidades de Terminal."
msg "(Approve it when macOS asks: with your Mac's password or Touch ID.)" \
    "(Apruébalo cuando macOS lo pida: con la contraseña de tu Mac o con Touch ID.)"
echo ""

sudo rm -rf "/Library/Audio/Plug-Ins/HAL/SL2Device.driver"
sudo rm -rf "/Library/Audio/Plug-Ins/HAL/SL2Device.firmware"
sudo rm -rf "/Library/Frameworks/SL2Api.framework"
sudo rm -rf "/Applications/SL 2 Control Panel.app"
sudo rm -rf "/Library/PreferencePanes/SL 2 Audio Control Panel.prefPane"   # installed by earlier versions
sudo rm -rf "/Library/Extensions/SL2.10.9.kext"
sudo rm -f "/usr/local/bin/sl2panel" "/usr/local/bin/sl2dump" "/usr/local/bin/sl2flash"
# macOS's record that the package is installed, so nothing that asks macOS still finds it there.
sudo pkgutil --forget com.pepelee.ranesl2.driver >/dev/null 2>&1 || true
sudo launchctl kickstart -kp system/com.apple.audio.coreaudiod >/dev/null 2>&1 || sudo killall coreaudiod >/dev/null 2>&1 || true
# AirPlayXPCHelper with it: one that was running before can loop re-registering with the new coreaudiod, keeping
# coreaudiod busy and every app that uses audio slow. launchd starts it again; it ignores SIGTERM.
sudo killall -9 AirPlayXPCHelper >/dev/null 2>&1 || true

echo ""
msg "The Rane SL2 driver has been uninstalled." \
    "Driver Rane SL2 desinstalado correctamente."
echo ""
read -p "$(msg "Press Return to close this window..." "Pulsa Retorno para cerrar esta ventana...")" || true
