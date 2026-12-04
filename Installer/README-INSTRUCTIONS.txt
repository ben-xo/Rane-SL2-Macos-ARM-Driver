========================================================================
        RANE SL2 DRIVER FOR MAC (APPLE SILICON M1 / M2 / M3 / M4)
              Original idea and project by: pepelee (PPLEE)
            Instagram: @pepeleedj (instagram.com/pepeleedj/)
========================================================================

The files in this folder have Spanish names. In English:

  Instalar-Rane-SL2.command     -> Install
  Desinstalar-Rane-SL2.command  -> Uninstall
  Panel-Control-SL2.command     -> Control panel
  Firmware-SL2.command          -> Firmware (update or restore)
  Diagnostico-Rane-SL2.command  -> Diagnostic
  Pruebas-Rane-SL2.command      -> Tests (the test kit)
  LEEME-INSTRUCCIONES.txt       -> these instructions, in Spanish

The commands and the installer speak English or Spanish, following your
Mac's language (System Settings -> General -> Language & Region).


1. COMPATIBILITY
----------------
- Processors: any Mac with an Apple Silicon M-series processor (M1, M2, M3,
  M4 and their Pro, Max and Ultra variants), and Intel Macs. Every binary
  is built Universal (arm64 + x86_64).
- Operating system: macOS 12 Monterey, macOS 13 Ventura, macOS 14 Sonoma,
  macOS 15 Sequoia and later.
- Serato DJ Pro and DAWs:
  * Works natively with Serato DJ Pro 2.5.5 (the last Serato version that
    supports the Rane SL2; later versions dropped support for the SL2).
  * Includes the "SL 2 Control Panel" app (in Applications; it needs macOS
    12 Monterey or later, as the driver does) and the Terminal tools
    sl2panel, sl2dump and sl2flash.
  * Works as a 4-input, 4-output sound card (24-bit, 44.1 / 48 kHz) in
    Ableton Live, Traktor, Mixxx, Logic Pro, Rekordbox and macOS's system
    audio.
- Architecture: a user-space CoreAudio driver (a HAL plug-in on IOUSBHost)
  plus a native SL2Api.framework bridge. It uses NO active kernel
  extensions (.kext), so it does NOT need the Mac's security lowered (SIP /
  Reduced Security) and does not need a restart.
- If Rane's original SL2 driver was installed (its kext, the "SL 2 Audio
  Control Panel" pane and the SL2SettingsService service), the installer
  removes it: this driver replaces it.


2. WHAT'S IN THIS FOLDER
------------------------
- RaneSL2-macOS-Universal.pkg  -> The macOS graphical installer, with
                                  pepelee's (@pepeleedj) logo and credits.
                                  It installs the CoreAudio driver, the
                                  SL2Api.framework library for Serato DJ
                                  Pro 2.5.5, the SL 2 Control Panel app and
                                  the sl2panel, sl2dump and sl2flash tools.
- Instalar-Rane-SL2.command    -> One-click installer (install): removes the
                                  Gatekeeper quarantine and installs
                                  everything.
- Panel-Control-SL2.command    -> Control panel: opens the SL 2 Control
                                  Panel app (or, if it isn't there, shows
                                  the Rane SL2's status in Terminal).
- Desinstalar-Rane-SL2.command -> Uninstall: removes the driver and its
                                  parts, if you want to uninstall it.
- Firmware-SL2.command         -> Updates the Rane SL2's firmware to version
                                  2.00 (Rane's last), or restores an SL2 left
                                  in bootloader mode (with no firmware). It
                                  downloads Rane's 2.0.1f2 driver from the
                                  Internet Archive. The SL 2 Control Panel
                                  app offers it with its "Update Firmware..."
                                  button when the firmware isn't the latest.
- Diagnostico-Rane-SL2.command -> Diagnostic: writes one text file on your
                                  Desktop, to attach to a bug report.
- Pruebas-Rane-SL2.command     -> Tests: the test kit (section 6).
- README-INSTRUCTIONS.txt      -> These instructions.
- LEEME-INSTRUCCIONES.txt      -> These instructions, in Spanish.


3. HOW TO INSTALL IT ON ANY MAC
-------------------------------
There are two ways to install it (both install exactly the same, and
neither needs a restart):

OPTION A (recommended, and quicker):
1. Double-click "Instalar-Rane-SL2.command" (install).
   (If macOS asks whether to open it, right-click it -> Open.)
2. Type your Mac's password when the window asks for it, and press ENTER.
3. Done! The audio engine restarts by itself, and the Rane SL2 works at
   once in Serato DJ Pro 2.5.5, in the SL 2 Control Panel app, and in any
   audio software (Ableton Live, Traktor, Logic Pro, etc.).

OPTION B (with the graphical installer, RaneSL2-macOS-Universal.pkg):
1. Right-click "RaneSL2-macOS-Universal.pkg" and choose "Open" to see the
   installer with PPLEE's (@pepeleedj) logo.
2. If macOS warns that the package isn't signed by Apple:
   - Go to "System Settings" -> "Privacy & Security".
   - Scroll to the bottom and click "Open Anyway" beside the warning about
     RaneSL2-macOS-Universal.pkg.
3. Follow the installer's steps and enter your password.

* IF ANOTHER MAC BLOCKS THE FILES COPIED BY USB STICK OR DOWNLOAD:
  If Apple's security warning appears when you copy the folder to another
  Mac, open the Terminal app, type:
    xattr -cr
  (with a space at the end), drag this folder into the Terminal window and
  press ENTER. Then open "Instalar-Rane-SL2.command" or the ".pkg".


4. USE WITH SERATO DJ PRO 2.5.5
-------------------------------
- Download and install Serato DJ Pro 2.5.5 (the last version with official
  support for the Rane SL2).
- On Macs with an M1/M2/M3/M4 processor, the first time you open an Intel
  app such as Serato DJ Pro 2.5.5, macOS installs Rosetta 2 in one click
  if it isn't installed yet.
- Connect your Rane SL2 by USB and open Serato DJ Pro 2.5.5: it finds the
  sound card at once and turns on the ABS / REL / INT and THRU modes.


5. HOW THE DRIVER WORKS DAY TO DAY
---------------------------------
- Hot plugging: you can plug and unplug the Rane SL2's USB at any time. The
  SL2 is in the list of audio devices only while it's connected.
- Audio channels (4 inputs / 4 outputs at 24-bit / 44.1 or 48 kHz):
    * Channels 1 and 2: Left Deck (left turntable / CDJ)
    * Channels 3 and 4: Right Deck (right turntable / CDJ)
- The SL 2 Control Panel app (in Applications):
    * Shows the SL2's status, its firmware, the driver and the latency;
      shows the Phono / Line selector (a physical switch on the SL2, the
      same one for both decks: the app shows it but can't change it);
      turns Thru on or off for each deck and changes the sample rate
      (44100 Hz / 48000 Hz), with input and output level meters and the
      output volume.
    * Replaces Rane's "SL 2" pane in System Settings: the installer removes
      it if it was installed.
- Output volume: the SL2 has no volume control of its own, so the driver
  provides one (menu bar, volume keys and Audio MIDI Setup). It affects
  everything that plays through the SL2, Serato's decks included: if they
  sound quiet, check the SL2's volume.

6. HELPING TO TEST THE DRIVER
-----------------------------
The driver has been tested on one SL2. You can help by running the test
kit on yours (never before a gig):
1. Install the driver (section 3), connect the SL2, and keep your mixer's
   levels low.
2. Double-click "Pruebas-Rane-SL2.command" (tests). It checks the driver
   by itself, then asks a few short questions (press ENTER alone to skip
   one). It takes about 10 minutes.
3. At the end, a zip of results appears on your Desktop, and a Finder
   window opens with it selected. Open a new issue with the "SL 2 test
   results" form, attach the zip, and send it:
   https://github.com/pepeleedj/Rane-SL2-Macos-ARM-Driver/issues/new/choose
For a problem, "Diagnostico-Rane-SL2.command" (diagnostic) writes one text
file on your Desktop: attach it to a "Bug report" issue. Neither keeps
names, serial numbers or personal files.

========================================================================
  Credits: original idea and project by pepelee (PPLEE)
  Instagram: https://www.instagram.com/pepeleedj/ (@pepeleedj)
========================================================================
