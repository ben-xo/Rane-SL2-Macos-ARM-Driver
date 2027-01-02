# Rane SL 2 firmware tools

Everything for getting firmware onto a Rane SL 2. The SL 2's USB controller (a Cypress
EZ-USB FX2LP) has no internal flash — its firmware lives in an on-board I2C EEPROM. If that
EEPROM is marked not bootable the box comes up in the FX2 USB bootloader ("Unnamed Device",
`bcdDevice 0x0000`), and if it is blank, as the Cypress default device, `04b4:8613`. Either way
it passes no audio until firmware is written again; a healthy box runs as "Rane SL 2",
`bcdDevice 0x0100`.

Every firmware Rane released for the SL 2, where each came from, and how owners were offered it:
[`docs/FIRMWARE-HISTORY.md`](../../docs/FIRMWARE-HISTORY.md).

The firmware is Rane's and is **not** included here. You extract it with
`extract-sl2-firmware.py` from **your own** copy of one of Rane's drivers; `.gitignore` keeps the
extracted images out of the repo:

- **Firmware 2.00** (the newest): Rane's last SL 2 driver for Mac, `SL2-2.0.1f2.zip`
  (SHA-256 `00e7ebe5a8d22617725ab52a8ee4922b6b88df16823cbaf12dfcd86398c328de`). inMusic, Rane's owner,
  serves it at <https://cdn.inmusicbrands.com/rane/legacy-product-downloads/SL2-2.0.1f2.zip>, and the
  Internet Archive keeps a copy of Rane's own,
  <https://web.archive.org/web/20170722091911/http://dj.rane.com/files/product-downloads/SL2-2.0.1f2.zip>:
  the same bytes. Serato DJ Pro 2.5.5 bundles the same package.
- **Firmware 1.10**: the free Serato Scratch Live download for Mac,
  <https://serato.com/scratchlive/downloads/mac> (needs a free Serato account). Older than 2.00, so
  `sl2flash` writes it only with `--force`, and `Update-Firmware.command` never: a box should run
  Rane's last firmware.

## The easy way: `Installer/Update-Firmware.command`

`Installer/Update-Firmware.command` (in Spanish, `Español/Actualizar-Firmware.command`) wraps the
over-USB flow (download → extract → install → check → flash, asking before it writes). It
downloads Rane's 2.0.1f2 zip from inMusic's servers, or failing that from the Internet Archive, checks
its SHA-256 whichever it came from, or says where to get it when it can't, and
writes only firmware 2.00. The SL 2 Control Panel app carries it and runs it in Terminal from
its "Update Firmware…" button and "Restore Firmware…" (a box in bootloader mode). A box on firmware
older than 2.00 opens the panel on the update, in a view the size of its notices; audio keeps
working, and "Not Now" shows the full panel, whose firmware row, in red, keeps the button. It also runs from the download, with the `sl2flash` the
driver package installs, or from a checkout, with `./sl2flash` if built.

## Writing it over USB, with `sl2flash`

`sl2flash` programs the EEPROM through the box's own USB command
interface, the way Rane's driver did: directly on a running box (a firmware update), or, for
a box in its bootloader, after first loading Rane's bootstrap (a small EEPROM programmer) into
its RAM. The commands go through this project's HAL driver, so the driver must be installed.
A box that doesn't enumerate at all needs the direct reflash instead. Spec:
**`UPLOAD-PROTOCOL.md`**, **`BOOTSTRAP-ANALYSIS.md`**.

Tested on hardware: rewriting a running box, and recovering a box from bootloader mode both
by re-marking an intact EEPROM bootable and by a full rewrite. A box with a blank EEPROM shows
up as the Cypress default device, `04b4:8613`, which `sl2flash` accepts only with
`--blank-fx2` (any other device built on a blank FX2 shows up the same); that case can't be
produced over USB, so `docs/TO-TEST.md` lists it.

**A box USB can't reach: the direct EEPROM reflash.** Reflash the 24LC512 chip directly from a
Raspberry Pi + SOIC-8 clip. It writes the chip itself, whatever state the box is in: it recovered a
hard-bricked SL 2, which USB couldn't reach. Guide:
**`RECOVERY.md`**; tools: `extract-sl2-firmware.py`, `pi/pi-eeprom.py`.

## Usage

```bash
make flash dump
./sl2flash --check                  # check the images and the box; change nothing
./sl2flash --backup-only            # save the EEPROM to sl2-eeprom-backup-<date>.bin; never writes it
./sl2flash --update                 # write the firmware if the EEPROM doesn't already hold it (asks first)
./sl2dump --verify eeprom-image-24lc512.bin   # independent check of a running box's EEPROM
```

`sl2flash` reads the images from `/Library/Audio/Plug-Ins/HAL/SL2Device.firmware` (where
`sl2-firmware-install.sh` puts them), or from `--firmware DIR`. It needs no root. Before it
writes anything it saves the whole EEPROM to `sl2-eeprom-backup-<date>.bin` in the current
directory (and stops if it can't); that file holds Rane's firmware, so keep it out of any
repository. It doesn't write firmware older than the box is running, or, for a box in
bootloader mode, older than the build of Rane's its EEPROM still holds (Rane's 2.0.1f2 driver
carries 2.00, the Scratch Live driver 1.10), unless given `--force`. Nor does it write an image
older than Rane's last firmware (2.00) unless given `--force`: an update is where a box should go,
not an older firmware. It writes only Rane's known images, and loads only Rane's bootstrap, unless given `--force`, and asks before it
changes anything unless given `--yes`. Stop any
audio on the SL 2 and quit sl2panel and Serato first: they talk to the box through the same
driver channel.

It does only what it's told to by name, one action per run: `--update` writes the firmware; `--check`
says what `--update` would do and changes nothing; `--backup-only` saves the EEPROM to a file and never
writes it. (On a box in its bootloader, `--backup-only` first loads Rane's bootstrap into the box's RAM
to read the EEPROM, asking first: that changes the box's state until it is power-cycled, but not its
EEPROM. So `--yes` and `--force` go with `--update` or `--backup-only`, never `--check`.) With no action,
`sl2flash` prints its usage and does nothing.

The box's LEDs show what it is doing: all off = bootloader mode (no firmware running); main
LED blinking = the firmware is loading the FPGA, which takes a moment after power-up or
after a flash; both on = running.

## Files
- `extract-sl2-firmware.py` — de-obfuscate the firmware out of your own copy of
  SL2Api.framework (Mac): Rane's SL2 driver package 1.0.1f4 or 1.0.3f1 (firmware 1.10) or
  2.0.1f2 (firmware 2.00, in `SL2-2.0.1f2.zip`), the SL2Api binary, or a folder
  holding either. It checks each image against the SHA-256 of the known build. Produces
  `eeprom-image-24lc512.bin` (for the Pi reflash and for `sl2dump --verify`) plus the
  bootstrap and final images (for `sl2flash`).
- `pi/pi-eeprom.py` — safety-gated read / write / verify of the EEPROM from a Pi; `pi/test-pi-eeprom.py` checks
  its guards against a simulated chip (`make pitest`).
- `sl2flash.m` — the over-USB flasher: the SL 2's table and device hooks, around `fx2flash.inc.m`, the flow,
  the same in the SL 3's `sl3flash`.
- `test-sl2flash-args.sh` — sl2flash's argument rules, on a build that stops after parsing them
  (`make flashargstest`).
- `test-sl2flash-standin.sh`, `test-sl2flash-standin.m` — every way out of sl2flash, on a build whose box
  is a stand-in (`make flashstandintest`); it refuses while a Rane device is attached, and keeps what it prints in
  `build/flashstandintest-<date>-<time>.txt`. `test-fx2flash-standin.h` and `test-fx2flash-standin.inc.m`, the same in
  the SL 3's, are its box in its bootloader, for loading the bootstrap.
- `rane-attached.sh` — the check that no Rane USB device is attached, failing closed (it also stops when
  the USB device tree can't be read), for any script that exercises more of the flasher than its
  read-only `--check`: such a script sources it first, and refuses while a box is attached. `Update-Firmware.command` doesn't: it's the tool for
  updating an attached box. `test-rane-attached.sh` tests the check against a stand-in `ioreg`
  (`make flashargstest`).
- `sl2-firmware-install.sh` — install firmware images next to the HAL driver for `sl2flash`.
- `RECOVERY.md`, `UPLOAD-PROTOCOL.md`, `BOOTSTRAP-ANALYSIS.md` — the guides and protocol spec.

Outside this folder: `tools/sl2dump.m` reads the EEPROM of a running box over USB (backup and
verify), and `tools/SL2Passthrough.{h,m}`, shared by both tools, sends commands to the box
through the HAL driver.

The SL 2's full USB command set (of both the running firmware and the bootstrap) is in
`docs/SL2-COMMANDS.md` at the repository root.

## Licensing
The firmware is proprietary Rane / Serato code, extracted only for interoperability with
hardware you own. Do not commit the extracted images or redistribute them — supply your own
copy of the official driver.
