#!/bin/bash
# Actualizar-Firmware.command en español: solo fija el idioma y ejecuta Update-Firmware.command, en la carpeta de arriba.
UI_LANG=es exec /bin/bash "$(cd "$(dirname "$0")/.." && pwd)/Update-Firmware.command"
