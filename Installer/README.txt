========================================================================
            RANE SL 2 MACOS DRIVER (APPLE SILICON AND INTEL)
              Original idea and project by: pepelee (PPLEE)
                Co-authored and maintained with: Ben XO
            Instagram: @pepeleedj (instagram.com/pepeleedj/)
                Instagram: @benxo (instagram.com/benxo/)
========================================================================

En español: la carpeta Español tiene estas instrucciones (LEEME.txt) y
los comandos en español.


IF MACOS BLOCKS IT
------------------
macOS 15 (Sequoia) and later, the first time you open a command (or
the .pkg):
1. macOS says the command was not opened. Click "Done".
2. Open System Settings -> Privacy & Security, and scroll down to
   Security. Beside the message that "Install.command" was blocked,
   click "Open Anyway". If macOS asks for your password or Touch ID,
   give it.
3. macOS asks once more whether to open it, with three buttons: click
   "Open Anyway". The command opens in Terminal.
macOS 12 to 14: right-click the command -> Open, then Open.


WHICH ONE DO I RUN?
-------------------
- Install.command installs the driver; Uninstall.command removes it.
- Test-Kit.command: to help test the driver with your SL2. Guided:
  automatic checks, a quiet tone and a few short questions. It writes a
  zip on your Desktop that already holds the diagnostic: attach the zip
  to the "SL 2 test report" form on GitHub.
- Diagnostic-Capture.command. For when something's wrong: no questions,
  one text file on your Desktop to attach to a Bug report. It works
  before installing too.
- Run one of those two, not both: the test kit's zip has the diagnostic
  in it.
- Control-Panel.command opens the SL 2 Control Panel app.
- Update-Firmware.command updates the SL2's firmware to 2.00, or
  restores an SL2 left in bootloader mode (section 2).
GitHub issues:
https://github.com/pepeleedj/Rane-SL2-Macos-ARM-Driver/issues


1. COMPATIBILITY
----------------
- Processors: any Mac with an Apple Silicon M-series processor (M1, M2,
  M3, M4 and their Pro, Max and Ultra variants), and Intel Macs. Every
  binary is built Universal (arm64 + x86_64).
- Operating system: macOS 12 Monterey, macOS 13 Ventura, macOS 14
  Sonoma, macOS 15 Sequoia and later.
- Serato DJ Pro and DAWs:
  * Works natively with Serato DJ Pro 2.5.5. Serato DJ Pro 2.5.5 is the
    last official version to support the SL 2.
  * Includes the "SL 2 Control Panel" app (in Applications; it needs
    macOS 12 Monterey or later, as the driver does) and the Terminal
    tools sl2panel, sl2dump and sl2flash.
  * Works as a 4-input, 4-output sound card (24-bit, 44.1 / 48 kHz) in
    Ableton Live, Traktor, Mixxx, Logic Pro, Rekordbox and macOS's
    system audio.
- Architecture: a user-space CoreAudio driver (a HAL plug-in on
  IOUSBHost) plus a native SL2Api.framework bridge. It uses NO active
  kernel extensions (.kext), so it does NOT need the Mac's security
  lowered (SIP / Reduced Security). No restart needed, except on an
  Intel Mac that had Rane's original driver loaded.
- If Rane's original driver is installed, the installer removes it: this
  driver replaces it. It removes its kext, the "SL 2 Audio Control
  Panel" pane and the SL2SettingsService service.


2. WHAT'S IN THIS FOLDER
------------------------
- RaneSL2-macOS-Universal.pkg  -> The macOS graphical installer, with
                                  pepelee's (@pepeleedj) logo and the
                                  credits. It installs the CoreAudio
                                  driver, the SL2Api.framework library
                                  for Serato DJ Pro 2.5.5, the SL 2
                                  Control Panel app and the sl2panel,
                                  sl2dump and sl2flash tools.
- Install.command              -> One-click installer: removes the
                                  Gatekeeper quarantine and installs
                                  everything.
- Uninstall.command            -> Removes the driver and its parts, if
                                  you want to uninstall it.
- Control-Panel.command        -> Opens the SL 2 Control Panel app (or,
                                  if it isn't there, shows the Rane
                                  SL2's status in Terminal).
- Update-Firmware.command      -> Updates the Rane SL2's firmware to
                                  version 2.00 (Rane's last), or
                                  restores an SL2 left in bootloader
                                  mode (with no firmware). It downloads
                                  Rane's 2.0.1f2 driver from the
                                  Internet Archive. The SL 2 Control
                                  Panel app offers it with its "Update
                                  Firmware..." button when the firmware
                                  isn't the latest.
- Test-Kit.command             -> The test kit (section 6).
- Diagnostic-Capture.command   -> Writes one text file on your Desktop
                                  with what the Mac, the driver and the
                                  SL2 report, for a Bug report. It works
                                  before installing too. English only.
- README.txt                   -> These instructions.
- Español                      -> These instructions in Spanish
                                  (Español/LEEME.txt), and the install,
                                  uninstall, control-panel, firmware and
                                  test-kit commands in Spanish.
- tools/firmware               -> The firmware tools
                                  Update-Firmware.command runs, and
                                  their README. Rane's firmware isn't
                                  included.
- tools/kit                    -> The test kit and the diagnostic that
                                  Test-Kit.command and
                                  Diagnostic-Capture.command run.
- tools/device.sh              -> The SL2's details, which they read.


3. HOW TO INSTALL IT ON ANY MAC
-------------------------------
There are two ways to install it, and both install exactly the same.
No restart needed, except on an Intel Mac that had Rane's original
driver loaded.

OPTION A (recommended, and quicker):
1. Double-click "Install.command".
   (If macOS blocks it, see "IF MACOS BLOCKS IT", at the top.
   Install.command then unblocks the rest of this folder.)
2. Approve it when macOS asks (with your Mac's password or Touch ID).
3. Done! The audio engine (coreaudiod) restarts by itself. The Rane SL2
   then works at once in Serato DJ Pro 2.5.5, in the SL 2 Control Panel
   app, and in any audio software (Ableton Live, Traktor, Logic Pro,
   etc.).

OPTION B (with the graphical installer, RaneSL2-macOS-Universal.pkg):
1. Double-click "RaneSL2-macOS-Universal.pkg" to see the installer with
   PPLEE's (@pepeleedj) logo.
2. If macOS blocks it, because the package isn't signed by Apple, see
   "IF MACOS BLOCKS IT", at the top: the same steps, for the .pkg.
3. Follow the installer's steps, and
   approve it when macOS asks (with your Mac's password or Touch ID).

* IF ANOTHER MAC BLOCKS THE FILES COPIED BY USB STICK OR DOWNLOAD:
  If Apple's security warning appears when you copy the folder to
  another Mac, open the Terminal app and type:
    xattr -cr
  (with a space at the end), drag the Rane-SL2-Installer folder into the
  Terminal window and press Return. Then open "Install.command" or the
  ".pkg".

To uninstall, double-click "Uninstall.command", in this folder. macOS
keeps the driver's settings (the sample rate, the volume, the input
safety offset and Serato's decks), so a later install starts with them.


4. USE WITH SERATO DJ PRO 2.5.5
-------------------------------
- Download and install Serato DJ Pro 2.5.5. Serato DJ Pro 2.5.5 is the
  last official version to support the SL 2.
- On a Mac with an M1, M2, M3 or M4 processor, the first time you open
  an Intel app such as Serato DJ Pro 2.5.5, macOS installs Rosetta 2 in
  one click if it isn't installed yet.
- Connect your Rane SL2 by USB and open Serato DJ Pro 2.5.5: it finds
  the sound card at once and turns on the ABS / REL / INT and THRU
  modes.


5. HOW THE DRIVER WORKS DAY TO DAY
---------------------------------
- Hot plugging: you can plug and unplug the Rane SL2's USB at any time.
  The SL2 is in the list of audio devices only while it's connected.
- Audio channels (4 inputs / 4 outputs at 24-bit / 44.1 or 48 kHz):
    * Channels 1 and 2: Left Deck (left turntable / CDJ)
    * Channels 3 and 4: Right Deck (right turntable / CDJ)
- The SL 2 Control Panel app (in Applications):
    * Shows the SL2's status, its firmware, the driver and the latency;
      shows the CD / Phono selector (a physical switch on the SL2, the
      same one for both decks: the app shows it but can't change it);
      turns Thru on or off for each deck and changes the sample rate
      (44100 Hz / 48000 Hz), with input and output level meters and the
      output volume.
    * Replaces Rane's "SL 2" pane in System Settings: the installer
      removes it if it was installed.
- Output volume: the SL2 has no volume control of its own, so the driver
  provides one (menu bar, volume keys and Audio MIDI Setup). It affects
  everything that plays through the SL2, Serato's decks included: if
  they sound quiet, check the SL2's volume.
- On an older Mac whose USB is USB 2 only (no USB 3 ports, such as a
  2010 MacBook Air), the driver gives the input more time by itself (an
  input safety offset of 6 ms). There, memory-heavy work in the
  background (a video export, a large file copy, many browser tabs
  playing video) can cause brief input dropouts, which Serato in REL
  hears as a dropout and a small slip that stays. Close such work while
  you play. A longer offset doesn't help; other apps keeping the
  processor busy are fine.

6. HELPING TO TEST THE DRIVER
-----------------------------
You can help by running the test kit on your SL2. Never test before a
gig.
1. Install the driver (section 3) and connect the SL2. Keep the mixer's
   master, booth and headphone levels low.
2. Double-click "Test-Kit.command". It checks the driver by itself, then
   asks a few short questions. Press Return without typing anything to
   skip a question.
3. At the end, a zip of results appears on your Desktop, and a Finder
   window opens with it selected. Open a new issue with the "SL 2 test
   report" form, attach the zip, and send it:
   https://github.com/pepeleedj/Rane-SL2-Macos-ARM-Driver/issues/new/choose
Run "Diagnostic-Capture.command" for when something's wrong: no
questions, one text file on your Desktop to attach to a Bug report.
Neither keeps names, serial numbers or personal files.

========================================================================
  Credits: original idea and project by pepelee (PPLEE); co-authored and
  maintained with Ben XO
  Instagram: https://www.instagram.com/pepeleedj/ (@pepeleedj)
  Instagram: https://www.instagram.com/benxo/ (@benxo)
========================================================================
