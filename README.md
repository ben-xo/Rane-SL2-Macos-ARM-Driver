# Rane SL 2 macOS Driver (Apple Silicon and Intel)

**Looking for the Rane SL 3, SL 4, Sixty-One, Sixty-Two (and Sixty-Two Z), Sixty-Four or
Sixty-Eight?** →
[SL 3 driver][sl3] · [SL 4 driver][sl4] · [Sixty-series driver][sixty]

**¿Buscas el Rane SL 3, SL 4, Sixty-One, Sixty-Two (y Sixty-Two Z), Sixty-Four o Sixty-Eight?** →
[driver del SL 3][sl3] · [driver del SL 4][sl4] · [driver de la serie Sixty][sixty]

**Native User-Space CoreAudio Driver + Serato DJ Pro 2.5.5 Bridge (`SL2Api.framework`) for Rane SL 2
on Modern Macs**

*Original idea & project by **pepelee (PPLEE)** — [@pepeleedj][pepelee] | Co-authored & maintained
with **Ben XO** ([@ben-xo][benxo-github], Instagram [@benxo][benxo])*

* [**⬇️ DOWNLOAD INSTALLER (.ZIP)**][zip]
* [**📋 ALL RELEASES & CHANGES**][releases]
* [**🇪🇸 LEER EN ESPAÑOL**][es] (más abajo)

---

## 🇬🇧 English

### Why does this exist?

When Apple transitioned to **Apple Silicon (M1 / M2 / M3 / M4)** and modern macOS versions, Rane and
Serato discontinued support for the **Rane SL 2** DVS audio interface because the official Rane
driver relied on a legacy Intel Kernel Extension (`SL2.10.9.kext`).

**This project ports the proven Rane SL 3 user-space architecture to the Rane SL 2 on Apple Silicon
(M1 or later) and Intel Macs with modern macOS (Monterey, Ventura, Sonoma, Sequoia, and newer):**

* ✅ **Ultra-Low-Latency DVS Engine (~9.3 ms round trip at 64 frames / 44.1 kHz, 8.9 ms at 48 kHz):**
  Deep-scheduled late-write playback + early-read DMA capture ([docs/SL2-AUDIO-ENGINE.md][engine]).
* ✅ **Designed for Serato DJ Pro 2.5.5.** Serato DJ Pro 2.5.5 is the last official version to
  support the SL 2. It unlocks DVS `ABS` / `REL` / `INT` modes and `THRU` control via
  `SL2Api.framework`.
* ✅ **NO SIP Disable Required:** Runs 100% in user space via Apple's modern `AudioServerPlugIn`
  (CoreAudio HAL) and `IOUSBHost` frameworks, plus a custom Universal `SL2Api.framework` user-space
  bridge. It does NOT need the Mac's security lowered (SIP / Reduced Security).
* ✅ **Includes the SL 2 Control Panel app** (in Applications, macOS 12+) and a terminal control
  utility (`sl2panel`) to show the status (including the box's **CD / Phono** switch), toggle
  **Thru**, and change sample rates (**44.1 kHz / 48 kHz**).
* ✅ **Works as a 4-In / 4-Out (24-bit) CoreAudio Soundcard** in **Mixxx, Traktor, Ableton Live,
  Rekordbox, Logic Pro**, and system-wide macOS audio.
* ✅ **Output volume and mute** from the menu bar and the volume keys, and per channel in Audio MIDI
  Setup.

### Install

1. [**Download `Rane-SL2-Installer-macOS-Universal.zip`**][zip] and unzip it on your Mac.
2. Open the **`Rane-SL2-Installer`** folder and double-click **`Install.command`** (or
   **`RaneSL2-macOS-Universal.pkg`**: both install exactly the same).
3. The first time, macOS blocks it, as it does any download not signed by Apple. Click **Done**,
   then open System Settings → Privacy & Security, scroll down and click **Open Anyway**. macOS may
   ask for your password or Touch ID, then asks once more: click **Open Anyway** again. (On macOS 12
   to 14, right-click the file and choose **Open** instead, then **Open** again.)
4. Approve it when macOS asks (with your Mac's password or Touch ID).
5. **Done!** The audio engine (coreaudiod) restarts by itself. No restart needed, except on an Intel
   Mac that had Rane's original driver loaded. Plug in your Rane SL 2 via USB!

If Rane's original driver is installed, the installer removes it: this driver replaces it.

### How the driver works day to day

* Download and install **Serato DJ Pro 2.5.5**.
* Connect your Rane SL 2 by USB and open **Serato DJ Pro 2.5.5**: it finds the sound card at once
  and turns on the `ABS` / `REL` / `INT` and `THRU` modes. On a Mac with M1 or later, the first time
  you open an Intel app such as Serato DJ Pro 2.5.5, macOS offers to install Rosetta 2 if it isn't
  installed yet.
* **Audio channels (4 inputs / 4 outputs at 24-bit / 44.1 or 48 kHz):**
  * Channels 1 and 2: Left Deck (left turntable / CDJ)
  * Channels 3 and 4: Right Deck (right turntable / CDJ)
* **The SL 2 Control Panel app** (in Applications) shows the SL 2's status, its firmware, the driver
  and the latency; shows the **CD / Phono** selector (a physical switch on the SL 2, the same one
  for both decks: the app shows it but can't change it); turns **Thru** on or off for each deck and
  changes the sample rate (44100 Hz / 48000 Hz) and the output volume, with input and output level
  meters.
* **Output volume:** the SL 2 has no volume control of its own, so the driver provides one. It
  applies to everything the SL 2 plays, **Serato's decks included**, and macOS remembers it: if your
  decks sound quiet in Serato, check the SL 2's volume.
* **Hot plugging:** you can plug and unplug the Rane SL 2's USB at any time. The SL 2 is in the list
  of audio devices only while it's connected.
* **On an older Mac with USB 2 only** (such as a 2010 MacBook Air), heavy background work can cause
  brief input dropouts, which Serato in `REL` hears as a dropout and a small slip. Close other apps
  while you play.

### The commands in the folder

* **`Install.command`** installs the CoreAudio driver, the `SL2Api.framework` library for Serato
  DJ Pro 2.5.5, the SL 2 Control Panel app and the `sl2panel`, `sl2dump` and `sl2flash` tools;
  **`Uninstall.command`** removes them. macOS keeps the driver's settings (the sample rate, the
  volume, the input safety offset and Serato's decks), so a later install starts with them.
* **`Control-Panel.command`** opens the SL 2 Control Panel app.
* **`Update-Firmware.command`** updates the SL 2's firmware to 2.00 (Rane's last), or restores an
  SL 2 left in bootloader mode (with no firmware). It downloads Rane's 2.0.1f2 driver from inMusic
  (Rane's owner) or the Internet Archive. The SL 2 Control Panel app offers it when it's needed.
* **`Test-Kit.command`** and **`Diagnostic-Capture.command`** are for the next section.
* **`Español`** has the install, uninstall, control-panel, firmware and test-kit commands in
  Spanish, and **`tools`** has what the commands use.

### Help to test, or report a problem

You can help by running the test kit on your SL 2. Never test before a gig.
[How to test, and what each step finds out][testing].

1. Install the driver and connect the SL 2. Keep the mixer's master, booth and headphone levels low.
2. Double-click **`Test-Kit.command`**. It checks the driver by itself, then asks a few short
   questions.
3. At the end, a zip of results appears on your Desktop. Open a new issue with the
   ["SL 2 test report"][report] form, attach the zip, and send it.

**`Diagnostic-Capture.command`** is for when something's wrong: no questions, one text file on your
Desktop to attach to a [Bug report][report]. It works before installing too.

Run one of the two, not both: the test kit's zip has the diagnostic in it. Neither keeps names,
serial numbers or personal files.

Working on the code: [CONTRIBUTING.md][contributing].

---

## 🇪🇸 Español (Instrucciones en Español)

### ¿Qué es este proyecto?

Con la llegada de los procesadores **Apple Silicon (M1 / M2 / M3 / M4)** y los nuevos sistemas
macOS, las tarjetas **Rane SL 2** quedaron sin soporte oficial porque el driver original de Rane
dependía de una extensión de kernel antigua (`SL2.10.9.kext`) para procesadores Intel.

**Este driver traslada la arquitectura probada en la Rane SL 3 a la Rane SL 2 para cualquier Mac
moderno (M1 o posterior, así como Macs Intel) con macOS Monterey, Ventura, Sonoma, Sequoia o
posterior:**

* ✅ **Motor de Audio DVS de Ultra-Baja Latencia (~9.3 ms de ida y vuelta con 64 frames a 44.1 kHz,
  8.9 ms a 48 kHz):** Escritura tardía y lectura anticipada de la captura
  ([docs/SL2-AUDIO-ENGINE.md][engine], en inglés).
* ✅ **Compatible con Serato DJ Pro 2.5.5.** Serato DJ Pro 2.5.5 es la última versión oficial
  compatible con la SL 2. Activa los modos DVS `ABS` / `REL` / `INT` y `THRU`.
* ✅ **SIN desactivar la seguridad del Mac (SIP):** Todo funciona en espacio de usuario mediante un
  plugin HAL de CoreAudio (`SL2Device.driver` sobre `IOUSBHost`) junto con un puente nativo
  Universal (`SL2Api.framework`). NO requiere desactivar la seguridad del Mac (SIP / Reduced
  Security).
* ✅ **Incluye la app SL 2 Control Panel** (en Aplicaciones, macOS 12+) y la utilidad de control
  (`sl2panel`) para ver el estado (incluido el selector **CD / Phono** del aparato),
  activar/desactivar **Thru** y elegir entre **44.1 kHz y 48 kHz**.
* ✅ **Funciona como tarjeta de sonido de 4 Entradas y 4 Salidas (24-bit)** en **Ableton Live,
  Traktor, Mixxx, Rekordbox, Logic Pro** y el audio general de macOS.
* ✅ **Volumen y silencio de salida** desde la barra de menús y las teclas de volumen, y por canal en
  Configuración de Audio MIDI.

### Instalar

1. [**Descarga `Rane-SL2-Installer-macOS-Universal.zip`**][zip] y descomprímelo.
2. Abre la carpeta **`Español`**, dentro de **`Rane-SL2-Installer`**, y haz doble clic en
   **`Instalar.command`** (o abre **`RaneSL2-macOS-Universal.pkg`**, en la carpeta de arriba: ambos
   instalan exactamente lo mismo).
3. La primera vez, macOS lo bloquea, como cualquier descarga no firmada por Apple. Cierra el aviso
   sin trasladar el archivo a la Papelera, abre Ajustes del Sistema → Privacidad y seguridad, baja y
   pulsa **Abrir igualmente**. macOS puede pedirte la contraseña o Touch ID, y después pregunta otra
   vez: pulsa de nuevo **Abrir igualmente**. (En macOS 12 a 14, haz clic derecho en el archivo y
   elige **Abrir**, y otra vez **Abrir**.)
4. Apruébalo cuando macOS lo pida (con la contraseña de tu Mac o con Touch ID).
5. **¡Listo!** El motor de audio (coreaudiod) se reinicia solo. No hace falta reiniciar el Mac,
   salvo en un Mac Intel que tuviera cargado el driver original de Rane. Conecta tu Rane SL 2 por
   USB.

Si el driver original de Rane está instalado, el instalador lo quita: este driver lo sustituye.

### Cómo funciona el driver en el día a día

* Descarga e instala **Serato DJ Pro 2.5.5**.
* Conecta tu Rane SL 2 por USB y abre **Serato DJ Pro 2.5.5**: detectará la tarjeta al instante y
  activará los modos `ABS` / `REL` / `INT` y `THRU`. En un Mac con M1 o posterior, si es la primera
  vez que abres una app Intel como Serato DJ Pro 2.5.5, macOS te ofrecerá instalar Rosetta 2 si aún
  no lo tenías instalado.
* **Canales de Audio (4 Entradas / 4 Salidas a 24-bit / 44.1 o 48 kHz):**
  * Canales 1 y 2: Left Deck (Plato / CDJ Izquierdo)
  * Canales 3 y 4: Right Deck (Plato / CDJ Derecho)
* **La app SL 2 Control Panel** (en Aplicaciones) muestra el estado de la SL 2, su firmware, el
  driver y la latencia; consulta el selector **CD / Phono** (es un interruptor físico de la SL 2, el
  mismo para los dos platos: la app lo muestra pero no puede cambiarlo); activa o desactiva **Thru**
  en cada plato y cambia la frecuencia de muestreo (44100 Hz / 48000 Hz) y el volumen de salida, con
  medidores de nivel de entrada y salida.
* **Volumen de salida:** la SL 2 no tiene control de volumen propio, así que lo aporta el driver.
  Afecta a todo lo que suena por la SL 2, **incluidos los platos de Serato**, y macOS lo recuerda:
  si los platos suenan bajos en Serato, revisa el volumen de la SL 2.
* **Conexión en caliente:** puedes enchufar y desenchufar la Rane SL 2 por USB en cualquier momento.
  La SL 2 solo aparece en la lista de dispositivos de audio mientras está conectada.
* **En un Mac antiguo con USB 2 solamente** (como un MacBook Air de 2010), el trabajo pesado de
  fondo puede causar cortes breves en la entrada, que Serato en `REL` oye como un corte y un pequeño
  desfase. Cierra las demás apps mientras pinchas.

### Los comandos de la carpeta

En `Español`:

* **`Instalar.command`** instala el driver CoreAudio, la librería `SL2Api.framework` para Serato
  DJ Pro 2.5.5, la app SL 2 Control Panel y las utilidades `sl2panel`, `sl2dump` y `sl2flash`;
  **`Desinstalar.command`** los elimina. macOS guarda los ajustes del driver (la frecuencia de
  muestreo, el volumen, el margen de seguridad de entrada y los decks de Serato), así que una
  instalación posterior empieza con ellos.
* **`Panel-de-Control.command`** abre la app SL 2 Control Panel.
* **`Actualizar-Firmware.command`** actualiza el firmware de la SL 2 a la versión 2.00 (la última de
  Rane), o recupera una SL 2 que ha quedado en modo bootloader (sin firmware). Descarga el driver
  2.0.1f2 de Rane desde inMusic (la dueña de Rane) o el Internet Archive. La app SL 2 Control Panel
  lo ofrece cuando hace falta.
* **`Pruebas.command`** es para la sección siguiente.

En la carpeta de arriba están los mismos comandos en inglés, **`Diagnostic-Capture.command`** (solo
en inglés, también para la sección siguiente) y **`tools`**, con lo que usan los comandos.

### Ayudar a probarlo, o informar de un problema

Puedes ayudar ejecutando el kit de pruebas con tu SL 2. Nunca pruebes antes de una actuación.
[Cómo probarlo, y qué averigua cada paso][testing] (en inglés).

1. Instala el driver y conecta la SL 2. Mantén bajos el master, la cabina y los auriculares del
   mezclador.
2. Haz doble clic en **`Pruebas.command`**. Comprueba el driver por sí solo y después te hace unas
   preguntas cortas.
3. Al final aparece en tu Escritorio un zip con los resultados. Abre un issue nuevo con el
   formulario ["SL 2 test report"][report], adjunta el zip y envíalo.

**`Diagnostic-Capture.command`** es para cuando algo falla: sin preguntas, un archivo de texto en el
Escritorio para adjuntar a un ["Bug report"][report]. También funciona antes de instalar.

Ejecuta uno de los dos, no ambos: el zip del kit de pruebas ya incluye el diagnóstico. Ninguno de
los dos guarda nombres, números de serie ni archivos personales.

Para trabajar en el código: [CONTRIBUTING.md][contributing] (en inglés).

---

### 🙌 Créditos y Licencia / Credits & License

* **Original idea, CoreAudio HAL architecture, Serato (`SL2Api.framework`) bridge, `sl2panel` &
  Universal Installer:** **pepelee (PPLEE)** — Instagram: [@pepeleedj][pepelee]
* **Ultra-low-latency audio engine (deep-schedule late-write + early-read capture),
  `SL 2 Control Panel.app`, macOS volume/mute controls, firmware recovery toolkit (`sl2dump` /
  `sl2flash`), hardware test suite & protocol documentation:** **Ben XO** — GitHub:
  [@ben-xo][benxo-github] · Instagram: [@benxo][benxo]
* **Colaboradores y testers / Contributors and testers:** [CREDITS.md][credits]
* **Proyectos de los que aprendimos, y otros drivers / Projects we learned from, and other drivers:** [CREDITS.md][credits]
* **Licencia:** [GPL-3.0-or-later][license].
* *Disclaimer:* Proyecto independiente no afiliado con Rane ni Serato.

[sl3]: https://github.com/pepeleedj/Rane-SL3-Macos-ARM-Driver
[sl4]: https://github.com/pepeleedj/Rane-SL4-macOS-ARM-Driver
[sixty]: https://github.com/ben-xo/Rane-SL2-SL3-SL4-Sixty-macOS-ARM-Driver
[pepelee]: https://www.instagram.com/pepeleedj/
[benxo-github]: https://github.com/ben-xo
[benxo]: https://www.instagram.com/benxo/
[zip]: https://github.com/pepeleedj/Rane-SL2-Macos-ARM-Driver/releases/latest/download/Rane-SL2-Installer-macOS-Universal.zip
[releases]: https://github.com/pepeleedj/Rane-SL2-Macos-ARM-Driver/releases
[es]: #-español-instrucciones-en-español
[engine]: https://github.com/pepeleedj/Rane-SL2-Macos-ARM-Driver/blob/main/docs/SL2-AUDIO-ENGINE.md
[report]: https://github.com/pepeleedj/Rane-SL2-Macos-ARM-Driver/issues/new/choose
[testing]: https://github.com/pepeleedj/Rane-SL2-Macos-ARM-Driver/blob/main/docs/COMMUNITY-TESTING.md
[contributing]: https://github.com/pepeleedj/Rane-SL2-Macos-ARM-Driver/blob/main/CONTRIBUTING.md
[credits]: https://github.com/pepeleedj/Rane-SL2-Macos-ARM-Driver/blob/main/CREDITS.md
[license]: https://github.com/pepeleedj/Rane-SL2-Macos-ARM-Driver/blob/main/LICENSE
