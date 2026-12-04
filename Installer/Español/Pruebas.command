#!/bin/bash
# Pruebas.command en español: solo fija el idioma y ejecuta Test-Kit.command, en la carpeta de arriba.
UI_LANG=es exec /bin/bash "$(cd "$(dirname "$0")/.." && pwd)/Test-Kit.command"
