#!/bin/bash
# Panel-de-Control.command en español: solo fija el idioma y ejecuta Control-Panel.command, en la carpeta de arriba.
UI_LANG=es exec /bin/bash "$(cd "$(dirname "$0")/.." && pwd)/Control-Panel.command"
