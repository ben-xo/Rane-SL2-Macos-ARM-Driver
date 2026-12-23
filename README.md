<h1>Rane SL 2 macOS Driver (Apple Silicon and Intel)</h1>

**Looking for the Rane SL 3, SL 4, Sixty-One, Sixty-Two, Sixty-Four or Sixty-Eight?** → [SL 3 driver](https://github.com/pepeleedj/Rane-SL3-Macos-ARM-Driver) · [SL 4 driver](https://github.com/pepeleedj/Rane-SL4-macOS-ARM-Driver) · [Sixty-series driver](https://github.com/ben-xo/Rane-SL2-SL3-SL4-Sixty-macOS-ARM-Driver)

**¿Buscas el Rane SL 3, SL 4, Sixty-One, Sixty-Two, Sixty-Four o Sixty-Eight?** → [driver del SL 3](https://github.com/pepeleedj/Rane-SL3-Macos-ARM-Driver) · [driver del SL 4](https://github.com/pepeleedj/Rane-SL4-macOS-ARM-Driver) · [driver de la serie Sixty](https://github.com/ben-xo/Rane-SL2-SL3-SL4-Sixty-macOS-ARM-Driver)

<p>
  <strong>Native User-Space CoreAudio Driver + Serato DJ Pro 2.5.5 Bridge (<code>SL2Api.framework</code>) for Rane SL 2 on Modern Macs</strong><br>
  <em>Original idea & project by <strong>pepelee (PPLEE)</strong> — <a href="https://www.instagram.com/pepeleedj/">@pepeleedj</a> &nbsp;|&nbsp; Co-authored & maintained with <strong>Ben XO</strong> (<a href="https://github.com/ben-xo">@ben-xo</a>, Instagram <a href="https://www.instagram.com/benxo/">@benxo</a>)</em>
</p>

<p>
  <a href="https://github.com/pepeleedj/Rane-SL2-Macos-ARM-Driver/releases/latest/download/Rane-SL2-Installer-macOS-Universal.zip"><strong>⬇️ DOWNLOAD INSTALLER (.ZIP)</strong></a>
  &nbsp;|&nbsp;
  <a href="https://github.com/pepeleedj/Rane-SL2-Macos-ARM-Driver/releases/latest/download/RaneSL2-macOS-Universal.pkg"><strong>📦 DOWNLOAD .PKG DIRECTLY</strong></a>
  &nbsp;|&nbsp;
  <a href="https://github.com/pepeleedj/Rane-SL2-Macos-ARM-Driver/releases"><strong>📋 ALL RELEASES &amp; CHANGES</strong></a>
  &nbsp;|&nbsp;
  <a href="#-español-instrucciones-en-español"><strong>🇪🇸 LEER EN ESPAÑOL</strong></a>
</p>

---

## 🇬🇧 English

### Why does this exist?
When Apple transitioned to **Apple Silicon (M1 / M2 / M3 / M4)** and modern macOS versions, Rane and Serato discontinued support for the **Rane SL 2** DVS audio interface because the official Rane driver relied on a legacy Intel Kernel Extension (`SL2.10.9.kext`).

**This project ports the proven Rane SL3 user-space architecture to the Rane SL 2 on Apple Silicon Macs (M1, M2, M3, M4 — Base, Pro, Max, Ultra) and modern macOS (Monterey, Ventura, Sonoma, Sequoia, and newer):**

* ✅ **Ultra-Low-Latency DVS Engine (~9.3 ms round trip at 64 frames / 44.1 kHz, 8.9 ms at 48 kHz):** Deep-scheduled late-write playback + early-read DMA capture (`docs/SL2-AUDIO-ENGINE.md`).
* ✅ **Designed for Serato DJ Pro 2.5.5.** Serato DJ Pro 2.5.5 is the last official version to support the SL 2. It unlocks DVS `ABS` / `REL` / `INT` modes and `THRU` control via `SL2Api.framework`.
* ✅ **NO SIP Disable Required. No restart needed, except on an Intel Mac that had Rane's original driver loaded.** Runs 100% in user space via Apple's modern `AudioServerPlugIn` (CoreAudio HAL) and `IOUSBHost` frameworks, plus a custom Universal `SL2Api.framework` user-space bridge.
* ✅ **Includes the SL 2 Control Panel app** (in Applications, macOS 12+) and a terminal control utility (`sl2panel`) to show the status (including the box's **Phono / Line** switch), toggle **Thru**, and change sample rates (**44.1 kHz / 48 kHz**).
* ✅ **Works as a 4-In / 4-Out (24-bit) CoreAudio Soundcard** in **Mixxx, Traktor, Ableton Live, Rekordbox, Logic Pro**, and system-wide macOS audio.
* ✅ **Output volume and mute** from the menu bar and the volume keys, and per channel in Audio MIDI Setup (the SL 2 has no volume control of its own, so the driver provides one). It applies to everything the SL 2 plays, **Serato's decks included**, and macOS remembers it: if your decks sound quiet in Serato, check the SL 2's volume.

---

### 🚀 Quick Installation (1-Click)

1. [**Download `Rane-SL2-Installer-macOS-Universal.zip`**](https://github.com/pepeleedj/Rane-SL2-Macos-ARM-Driver/releases/latest/download/Rane-SL2-Installer-macOS-Universal.zip) and unzip it on your Mac.
2. Open Terminal and clear macOS Gatekeeper quarantine on the downloaded folder (type `xattr -cr ` with a space at the end, drag the unzipped folder into Terminal, and press **Return**):
   ```bash
   xattr -cr ~/Downloads/Rane-SL2-Installer
   ```
3. Open the **`Rane-SL2-Installer`** folder: `README.txt` says which command to run. Double-click **`Install.command`** (or **`RaneSL2-macOS-Universal.pkg`**). If macOS blocks it, `README.txt`'s "IF MACOS BLOCKS IT" gives the steps.
4. Approve it when macOS asks (with your Mac's password or Touch ID).
5. **Done!** The audio engine (coreaudiod) restarts by itself. No restart needed, except on an Intel Mac that had Rane's original driver loaded. Plug in your Rane SL 2 via USB!

#### Audio Channels (4 In / 4 Out, 24-bit, 44.1 / 48 kHz)
* **Channels 1–2:** Left Deck (turntable / CDJ 1)
* **Channels 3–4:** Right Deck (turntable / CDJ 2)

On an older Mac with USB 2 only (no USB 3 ports, such as a 2010 MacBook Air), memory-heavy work in the background (a video export, a large copy, many browser tabs playing video) can cause brief input dropouts, which Serato in REL hears as a dropout and a small slip: close it while you play. The driver already gives the input more time there (6 ms); a longer offset doesn't help.

> ℹ️ **To help test it:** if you have an SL 2, run the test kit in the download (`Test-Kit.command`): see `docs/COMMUNITY-TESTING.md`.
> If something's wrong, run `Diagnostic-Capture.command`: no questions, one text file on your Desktop to attach to a Bug report.

Working on the code: [`CONTRIBUTING.md`](CONTRIBUTING.md).

---
---

## 🇪🇸 Español (Instrucciones en Español)

### ¿Qué es este proyecto?
Con la llegada de los procesadores **Apple Silicon (M1 / M2 / M3 / M4)** y los nuevos sistemas macOS, las tarjetas **Rane SL 2** quedaron sin soporte oficial porque el driver original de Rane dependía de una extensión de kernel antigua (`SL2.10.9.kext`) para procesadores Intel.

**Este driver traslada la arquitectura probada en la Rane SL 3 a la Rane SL 2 para cualquier Mac moderno (M1, M2, M3, M4 y variantes Pro, Max, Ultra):**

* ✅ **Compatible con Serato DJ Pro 2.5.5.** Serato DJ Pro 2.5.5 es la última versión oficial compatible con la SL 2. Activa los modos DVS `ABS` / `REL` / `INT` y `THRU`.
* ✅ **SIN desactivar la seguridad del Mac (SIP). No hace falta reiniciar el Mac, salvo en un Mac Intel que tuviera cargado el driver original de Rane.** Todo funciona en espacio de usuario mediante un plugin HAL de CoreAudio (`SL2Device.driver` sobre `IOUSBHost`) junto con un puente nativo Universal (`SL2Api.framework`).
* ✅ **Incluye la app SL 2 Control Panel** (en Aplicaciones, macOS 12+) y la utilidad de control (`Español/Panel-de-Control.command` / `sl2panel`) para ver el estado (incluido el selector **Phono / Line** del aparato), activar/desactivar **Thru** y elegir entre **44.1 kHz y 48 kHz**.
* ✅ **Funciona como tarjeta de sonido de 4 Entradas y 4 Salidas (24-bit)** en **Ableton Live, Traktor, Mixxx, Rekordbox, Logic Pro** y el audio general de macOS.
* ✅ **Volumen y silencio de salida** desde la barra de menús y las teclas de volumen, y por canal en Configuración de Audio MIDI (la SL 2 no tiene control de volumen propio, así que lo aporta el driver). Afecta a todo lo que suena por la SL 2, **incluidos los platos de Serato**, y macOS lo recuerda: si los platos suenan bajos en Serato, revisa el volumen de la SL 2.

---

### 🚀 Instalación Paso a Paso

1. [**Descarga `Rane-SL2-Installer-macOS-Universal.zip`**](https://github.com/pepeleedj/Rane-SL2-Macos-ARM-Driver/releases/latest/download/Rane-SL2-Installer-macOS-Universal.zip) y descomprímelo.
2. Si macOS bloquea los archivos descargados de Internet, abre la app Terminal y escribe: `xattr -cr ` (con un espacio al final), arrastra la carpeta descomprimida dentro de la Terminal y pulsa **Retorno**.
3. Abre la carpeta **`Español`**, dentro de **`Rane-SL2-Installer`**: `LEEME.txt` dice qué comando ejecutar. Haz doble clic en **`Instalar.command`** (o abre **`RaneSL2-macOS-Universal.pkg`**, en la carpeta de arriba) y apruébalo cuando macOS lo pida (con la contraseña de tu Mac o con Touch ID).

#### Canales de Audio (4 Entradas / 4 Salidas a 24-bit, 44.1 / 48 kHz)
* **Canales 1–2:** Left Deck (Plato / CDJ 1)
* **Canales 3–4:** Right Deck (Plato / CDJ 2)

En un Mac antiguo con USB 2 solamente (sin puertos USB 3, como un MacBook Air de 2010), el trabajo de fondo que mueve mucha memoria (exportar un vídeo, copiar un archivo grande, muchas pestañas del navegador con vídeo) puede causar cortes breves en la entrada, que Serato en REL oye como un corte y un pequeño desfase: ciérralo mientras pinchas. El driver ya da más tiempo a la entrada ahí (6 ms); un margen más largo no ayuda.

> ℹ️ **Para ayudar a probarlo:** si tienes una SL 2, ejecuta el kit de pruebas de la descarga (`Español/Pruebas.command`): mira
> `docs/COMMUNITY-TESTING.md`.
> Si algo falla, ejecuta `Diagnostic-Capture.command`: sin preguntas, un archivo de texto en el Escritorio para adjuntar a un "Bug report".

Para trabajar en el código: [`CONTRIBUTING.md`](CONTRIBUTING.md).

---

### 🙌 Créditos y Licencia / Credits & License
* **Original idea, CoreAudio HAL architecture, Serato (`SL2Api.framework`) bridge, `sl2panel` & Universal Installer:** **pepelee (PPLEE)** — Instagram: [@pepeleedj](https://www.instagram.com/pepeleedj/)
* **Ultra-low-latency audio engine (deep-schedule late-write + early-read capture), `SL 2 Control Panel.app`, macOS volume/mute controls, firmware recovery toolkit (`sl2dump` / `sl2flash`), hardware test suite & protocol documentation:** **Ben XO** — GitHub: [@ben-xo](https://github.com/ben-xo) · Instagram: [@benxo](https://www.instagram.com/benxo/)
* **Licencia:** [GPL-3.0-or-later](LICENSE).
* *Disclaimer:* Proyecto independiente no afiliado con Rane ni Serato.
