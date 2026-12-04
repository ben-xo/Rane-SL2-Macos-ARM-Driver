#!/bin/bash
# Desinstalar.command en español: solo fija el idioma y ejecuta Uninstall.command, en la carpeta de arriba.
UI_LANG=es exec /bin/bash "$(cd "$(dirname "$0")/.." && pwd)/Uninstall.command"
