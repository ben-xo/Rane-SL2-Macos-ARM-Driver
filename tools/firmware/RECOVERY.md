<!-- per-device { -->
# Rane SL 2 — EEPROM recovery / un-brick guide

How to bring a box back when it won't enumerate — including the worst case, a
**bricked boot EEPROM** (the box never finishes enumerating: no vendor/product ID, and it
never recovers on its own).
Proven on an SL 2: a box with a bricked EEPROM was recovered exactly this way.
<!-- } -->

> The firmware itself is proprietary Rane/Serato code and is **not** included here. You
> extract it from **your own** copy of the official driver (see Step 1). The tools in
> this folder are our own.

## Background (30 seconds)
<!-- per-device { -->
The SL 2's USB controller is a **Cypress EZ-USB FX2LP (CY7C68013A, U14)**. It has no
internal flash — its firmware lives in an external **I²C EEPROM (24LC512, U11)** at bus
address **0x51**.
<!-- } -->
At power-up the FX2 ROM reads EEPROM byte 0:
- `0xC2` → load firmware from EEPROM and run it → the box enumerates running its firmware
  (the healthy state)
- `0xC0` → identity only, wait for a host firmware download (bootloader mode)
- no/invalid EEPROM → the FX2 shows up as **a blank FX2, `04b4:8613`**, from its mask ROM

A brick = byte 0 is `0xC2` but the firmware body is garbage, so the FX2 boots nonsense
and never comes up. The fix is to rewrite the EEPROM with a correct image. A *corrupt
EEPROM* should be recoverable this way — the FX2's boot ROM is mask ROM and a bad image
can't damage it.

**Physical damage is another matter entirely:** the reflash procedure below is electrically
hazardous, and a wiring or voltage slip can destroy the FX2 or the board permanently. Read
the warning before you start.

<!-- per-device { -->
(An over-USB flasher, `sl2flash`, can program the EEPROM of a box that still enumerates — see
`README.md` in this folder. This guide is the direct EEPROM reflash, which doesn't
need the box to enumerate: it recovered a hard-bricked SL 2.)
<!-- } -->

---

## Which situation are you in?
Look for the box by its USB IDs, not by its name: a box with no firmware may have none.

```bash
ioreg -p IOUSB -l -w0 | grep -E '\+-o|"(idVendor|idProduct|bcdDevice)"'   # macOS
lsusb | grep -E '1cc5|04b4:8613'                                          # Linux
```

macOS prints each USB device with these numbers in decimal: vendor 7365 is `1cc5` (Rane), and vendor 1204 with
product 34323 is `04b4:8613` (a blank FX2).

<!-- per-device { -->
- **"Rane SL 2", `bcdDevice 0x0100` (256 in decimal), ~4 interfaces; both LEDs on: healthy.** Nothing to do.
- **"Unnamed Device", VID `1cc5`/PID `0013` (19 in decimal), `bcdDevice 0x0000`; all LEDs off: bootloader mode**
  (`C0`: identity only, no firmware). Run `Update-Firmware.command`, from the download, or use the SL 2 Control
  Panel's "Restore Firmware…". `sl2flash --update` can write the firmware over USB too — **or** reflash the EEPROM
  (below).
- **A blank FX2, `04b4:8613`: no or blank EEPROM.** `sl2flash --update --blank-fx2` can take it as the SL 2 over
  USB — **or** reflash the EEPROM (below). Any other device built on a blank FX2 shows up the same: use it only if
  you're sure it's the SL 2.
- **A device with no VID/PID that never finishes enumerating: bricked** (`C2` + garbage). **Reflash the EEPROM
  directly** (below): USB recovery can't reach it.

The direct-EEPROM reflash below writes the chip itself, whatever state the box is in. It comes at your own risk, as
there is a non-zero risk of damaging your hardware if you do not follow the procedure with care.
<!-- } -->

---

## Direct EEPROM reflash (Raspberry Pi + SOIC-8 clip)

> ⚠️ **Physically risky — read before you start.** Reflashing can fix a *corrupt
> EEPROM*, but you are clipping onto a live, fine-pitch chip and powering it yourself. An
> **electrical** mistake — 5 V instead of 3.3 V, a reversed or misaligned clip, a slipped
> probe shorting two pins, or leaving the box on USB while the Pi also powers it — can
> **permanently destroy the FX2 or the board, and no reflash can undo that.** Unlike a bad
> firmware image, hardware damage is not recoverable. Work unhurried on an unpowered board,
> and **double-check voltage, clip orientation, and that USB is unplugged before applying
> power** (full checklist under "Safety" below). If you're not comfortable doing this, don't.

### You need
- A Raspberry Pi (any with a 40-pin header; the GPIO I²C is **3.3 V**, which matches)
- A **SOIC-8 test clip** + jumper wires
<!-- per-device { -->
- Your own copy of one of Rane's SL 2 drivers for the firmware (`README.md` says where to get
  them): `SL2-2.0.1f2.zip` (firmware 2.00) or the **Serato Scratch Live** installer (1.10)
<!-- } -->

### Step 1 — build the firmware image (on a Mac, from your own driver copy)
<!-- per-device { -->
Unzip `SL2-2.0.1f2.zip` and give the extractor its `SL2.pkg`, or mount the Scratch Live
installer DMG and give it the volume:
```bash
python3 extract-sl2-firmware.py SL2-2.0.1f2/SL2.pkg .
python3 extract-sl2-firmware.py "/Volumes/ScratchLive Installer" .
```
This expands Rane's package, pulls the two firmware images out
of `SL2Api.framework`, XOR-deobfuscates them, and writes **`eeprom-image-24lc512.bin`**
(65 536 bytes) — the exact contents a healthy EEPROM holds (C2 boot header + firmware).
It self-checks the Rane header and CRC, so a wrong/garbled extract fails loudly.
<!-- } -->

### Step 2 — prepare the Pi (once)
```bash
sudo raspi-config nonint do_i2c 0      # enable the GPIO I2C bus
sudo reboot                            # /dev/i2c-1 appears after reboot
sudo apt install -y i2c-tools ; pip3 install smbus2   # (--break-system-packages if needed)
```

<!-- per-device { -->
Copy `pi/pi-eeprom.py` and `eeprom-image-24lc512.bin` to the Pi.
<!-- } -->

### Step 3 — wire the clip (the box UNPOWERED — not plugged into USB)
The Pi powers the chip through the clip; never have USB and the Pi powering it at once.

<!-- per-device { -->
On the SL 2 the chip is U11, a 24LC512.
<!-- } -->

| EEPROM pin | → | Pi header |
|---|---|---|
| 8 VCC | → | pin 1 (3V3) — **3.3 V, never 5 V** |
| 4 VSS | → | pin 6 (GND) |
| 5 SDA | → | pin 3 (GPIO2 / SDA1) |
| 6 SCL | → | pin 5 (GPIO3 / SCL1) |

<!-- per-device { -->
Leave clip pins 1/2/3/7 (A0/A1/A2/WP) unconnected — the board
already straps them (that's what makes it `0x51` with writes enabled). To confirm the
orientation with a continuity probe: **1 A0=VCC, 2 A1=GND, 3 A2=GND, 4 VSS=GND, 5 SDA,
6 SCL, 7 WP=GND, 8 VCC** (pins 1↔8 beep together; 2-3-4-7 all to GND).
<!-- } -->

### Step 4 — flash it (on the Pi)
```bash
python3 pi-eeprom.py scan                    # expect 0x51
python3 pi-eeprom.py check                   # want "bus looks quiet"
python3 pi-eeprom.py read bricked-dump.bin   # keep a dump of the whole chip (confirms the brick)
```
<!-- per-device { -->
```bash
python3 pi-eeprom.py write eeprom-image-24lc512.bin   # backup → quiet-gate → confirm → fast-fail → write → verify
```
<!-- } -->
`write` won't proceed unless the bus is provably quiet, makes a timestamped backup first,
aborts after the first page if the chip is write-protected or contended, and
full-verifies after writing. Worst case is a clean refusal, never a half-written chip.

<!-- per-device { -->
The image fills the whole chip, so the write replaces everything in it.
<!-- } -->

### Step 5 — test
Shut down / disconnect the Pi, **remove the clip**, then plug the box into USB. Confirm:
```bash
ioreg -p IOUSB -l -w0 | grep -iA6 rane      # macOS (system_profiler may be sandboxed/empty)
```

<!-- per-device { -->
You want **"Rane SL 2", `bcdDevice 0x0100`** — a fully running, recovered box.
<!-- } -->

---

## Safety / gotchas
- **3.3 V only.** Never put 5 V on the chip or the box's supply rail.
- **One power source.** The box off USB whenever the Pi is clipped on.
- **In-circuit contention:** powering the chip via the clip back-feeds the board rail and
  can wake the FX2 onto the bus. The `check`/quiet-gate catches this; if `write` keeps
  failing verify, **desolder the EEPROM** and program it on a breadboard (`--addr 0x50` if you
  strap A0 low there), then resolder.

## Don't re-brick it
A healthy reflash depends on a complete, verified write. `pi-eeprom.py` guards this:
it refuses to write unless the bus is provably quiet, backs up the current contents first,
fast-fails if the first page doesn't take, and full-verifies after writing — so the worst case
is a clean refusal, never a half-written chip. If verify ever fails, re-run `write` (it's
idempotent); if it keeps failing, desolder the EEPROM and program it on a breadboard.
`pi/test-pi-eeprom.py` (`make pitest`) checks these guards on the host, against a simulated chip.

## Files here
- `pi/pi-eeprom.py` — read / write / verify the boot EEPROM from a Pi (safety-gated); its device block gives the
  box's chip size, image length and write page
<!-- per-device { -->
- `extract-sl2-firmware.py` — build `eeprom-image-24lc512.bin` from your own driver copy
- `sl2flash.m` — the over-USB flasher (see `README.md` in this folder)
<!-- } -->

This guide is the same in the SL drivers that have one, but for its lines marked per-device (`tools/shared.txt`).
