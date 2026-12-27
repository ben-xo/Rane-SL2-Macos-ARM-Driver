# Open questions: what an SL 2 still has to answer

This document lists every fact about the SL 2 that is still open, one row per question, with how a run
answers it; `docs/TO-TEST.md` is the list of what is still to be tested on a box. It is the specification of the community test kit (`docs/COMMUNITY-TESTING.md`):
the kit is built from this table.

- **IDs** are `AREA-NN`. An ID is stable: a new question takes the next free number in its area, and an
  answered question keeps its ID, moves to "Answered" below, and its answer goes where "Used in" says.
- **Current belief** keeps the docs' evidence tags: [read] (from Rane's binaries or the firmware),
  [inferred], [measured] (on a box), [reported] (by a user, with the issue or pull request), [unknown], and
  [untested] where a doc says a path has never run.
- **Used in** gives each place where the answer would change the code or a doc: the file, then a marker in it
  that a search finds (a heading, a bug catalogue entry, a function, a name or a quoted phrase), never a line
  number, which goes stale. Places are separated by semicolons.
- **Kit step** names the steps of the community test kit (`tools/kit/sl2kit.sh`) that answer it. Its
  results file has one line per step, with the step, the question IDs and what was seen, and its
  configuration line has the driver's version.
- **How a run answers it** starts with one of:
  - `auto:` a run measures it with no help;
  - `guided:` the tester does one simple thing, or answers one question, and the run records the evidence;
  - `special (…):` it needs a setup most testers don't have: a USB 1.1 hub, an Intel Mac, a second SL 2, a
    box in its bootloader. A box in its bootloader is never made for a test: only one that is already there
    is used, by the maintainers, as an approved step (`docs/TEST-DESIGN.md`, goal 4);
  - `unsafe:` it needs a firmware write, or a box made to fail. It is never asked of a tester, and stays
    open;
  - `none:` no tester's run can answer it: static analysis, or a maintainer's own build or tools.

## USB: the link and the box's identity

| ID | Question | Current belief | Used in | How a run answers it | Kit step |
|---|---|---|---|---|---|
| USB-01 | On a full-speed link (a USB 1.1 port or hub), does the SL 2 offer only its HID interface, does `0x0a` answer 1, and do the driver, `sl2panel` and the control panel say there is no audio? | HID only, and the values [read: the firmware's full-speed configuration]; the warning [untested] | `docs/SL2-COMMANDS.md`, "Details", "`0x0a` port speed"; `docs/SL2-AUDIO-ENGINE.md`, "Background", "On a full-speed (USB 1.1) link"; `docs/SL2-AUDIO-ENGINE.md`, entry 48; `plugin/engine/hw-status.inc.m`, `refresh_hw_status()`, "full-speed (USB 1.1) link"; `tools/sl2panel.m`, `print_status()`, "USB Link" | special (USB 1.1 hub): `sl2panel`'s "USB Link" and the driver's log through such a hub | — (not in the kit) |
| USB-02 | Is the USB identity the same on every SL 2: vendor `1CC5`, product `0013`, bcdDevice `0x0100` running and `0x0000` in its bootloader, serial string `SL2.01.00`? | Yes [measured: one box; read: the firmware's descriptors] | `plugin/SL2Device.m`, `VID`, `PID`, `BCD_AUDIO`, `BCD_LOADER`; `plugin/engine/hw-status.inc.m`, `refresh_hw_status()`, "iSerialNumber"; `AGENTS.md`, "Facts about the hardware", "The firmware version comes from HID" | auto: the USB registry. The serial is recorded only as "`SL2.01.00`" or "other", never its value | `auto.usb` |
| USB-03 | What was the second identity, product `0x0014` (selected by `0x1a`), for? | [unknown]; Rane's kext matches only `0x0013` [read] | `docs/SL2-COMMANDS.md`, "Details", "`0x1a` / `0x1b` product ID" | none: no test sends `0x1a`, which takes the box off USB and back as another device | — |
| USB-04 | Does the SL 2's USB connection hold for as long as it's in use, on testers' own cables, ports and hubs? | Yes, with a good cable and port [inferred]; not measured on testers' setups | `tools/kit/sl2diag.sh`, `probe_usb_ports`; `docs/PLATFORM.md`, "What a failed input packet's status means" | auto: macOS's counts for the USB ports to the SL 2 at the kit's start and end; guided: if the driver's log shows a disconnect no step asked for, whether the tester unplugged it | `auto.ports`; `guided.unplugged` |

## BOX: what the box reports

| ID | Question | Current belief | Used in | How a run answers it | Kit step |
|---|---|---|---|---|---|
| BOX-01 | Does the board input PC7 (note `0x60`) read "external power present" on every box? It decides whether the decks power up on thru, and whether the audio side powers down on USB suspend. | On with a 7.5 V power supply in, off without it, and reported as soon as that changes [measured: one SL 2, 2026-12-16]; how it's wired, not traced; its effects [read] | `docs/SL2-COMMANDS.md`, "Unsolicited `0x40` reports", note `0x60`; `docs/SL2-COMMANDS.md`, "Unsolicited `0x40` reports", "PE0 is the LINE/PHONO switch"; `docs/SL2-COMMANDS.md`, "Hardware, as seen from the firmware", PC7; `docs/SL2-AUDIO-ENGINE.md`, "6. Connect, disconnect and status", "passes thru or not depending on a board input"; `docs/SL2-AUDIO-ENGINE.md`, entry 37; `plugin/SL2Device.m`, `SL2_NOTE_PC7`; `plugin/SL2Device.m`, `connect_box()`, its comment | auto: the state dump's note `0x60` (`sl2panel watch`), on every box, with the rest of its setup. With the supply in and out: `make validate-together`'s power step | `auto.status` (from the state dump, with the panel of 1.4.6 or later) |
| BOX-02 | Does the box send anything the driver doesn't know: a report that isn't `0x40`, or a note other than `0x00`, `0x5C`, `0x5D`, `0x60` and `0x61`? | Nothing so far. Note `0x00`, which only firmware 2.00 sends, is known: the box's input wasn't collected, as at a stream's start and stop or in a gap [measured] | `docs/SL2-COMMANDS.md`, "Unsolicited `0x40` reports"; `plugin/SL2Device.m`, `first_seen`; `docs/SL2-AUDIO-ENGINE.md`, entry 88 | auto: the driver logs each once a connection; hwtest's "no unknown reports from the box", and the driver's log in the diagnostic | the diagnostic |

## FX2: the firmware's hardware

| ID | Question | Current belief | Used in | How a run answers it | Kit step |
|---|---|---|---|---|---|
| FX2-01 | Is the 4-byte constant `0x01` reports beside the version a build timestamp (2011-01-29 for the running firmware)? | Most likely [inferred: it reads as a Unix time near each image's date] | `docs/SL2-COMMANDS.md`, "Details", "`0x01` version" | none: static analysis | — |
| FX2-02 | Is output PA1, toggled at every USB start-of-frame, a timing reference for the FPGA? | Presumably [inferred] | `docs/SL2-COMMANDS.md`, "Hardware, as seen from the firmware", PA1 | none: the FPGA's bitstream isn't decoded | — |
| FX2-03 | Does the pulse on PC5 in `0x16` reset the FX2, so it reboots from the EEPROM? | Most likely [inferred] | `docs/SL2-COMMANDS.md`, "Hardware, as seen from the firmware", PC5 | none: `0x16` restarts the box, and is sent only by `sl2flash` | — |

## FMT: the audio data

| ID | Question | Current belief | Used in | How a run answers it | Kit step |
|---|---|---|---|---|---|
| FMT-01 | Is the low (pad) byte of every captured 32-bit sample 0, on every box? The early capture read relies on it. | Yes [measured: one box, firmware 2.00, both rates: no "assumption broken" line in the 1.4.5 runs] | `docs/SL2-AUDIO-ENGINE.md`, "2. Capture", "A real sample's low byte is always 0"; `docs/SL2-AUDIO-ENGINE.md`, "2. Capture", "capture: assumption broken"; `plugin/SL2Device.m`, `g_cap_pad_nonzero` | auto: every build counts the capture samples whose pad byte isn't 0, and logs one line at a stream's stop if any; a run reads the driver's log | `auto.stream`; `auto.padbyte` |
| FMT-02 | Does the FPGA, as the endpoint's external master, decide the 5/6 (44.1 kHz) or 5/6/7 (48 kHz) frames-per-packet pattern? | Yes [inferred: the FX2 sets the FIFO to no auto-in] | `docs/SL2-COMMANDS.md`, "Audio streaming", "decides the 5/6 or 5/6/7-frame pattern" | none: the FPGA's bitstream isn't decoded | — |
| FMT-03 | Is the rare odd-length first capture packet (26 bytes, about one stream in 80) the FPGA's data backed up while the endpoint wasn't polled? | Presumably [inferred; the packet itself measured] | `docs/SL2-COMMANDS.md`, "Audio streaming", "Rarely (one stream in 80)" | none: the driver discards each stream's first millisecond either way (`docs/SL2-COMMANDS.md`, "Audio streaming", "it discards a stream's first millisecond of capture") | — |

## LAT: latency

| ID | Question | Current belief | Used in | How a run answers it | Kit step |
|---|---|---|---|---|---|
| LAT-01 | Does the driver's reported latency still match the measured one on other Macs and USB controllers? | Within about 0.15 ms at 44.1 and 48 kHz on one Mac [measured]; the same elsewhere [inferred: most of it is fixed by design or by the box]; a different USB controller might shift it slightly | `docs/SL2-AUDIO-ENGINE.md`, "4. Reported properties", "Both rates have been measured on one Mac" | guided (the loopback cable): `rtlat` at both rates, with the Mac and its USB controller recorded | — (not in the kit: it needs the loopback cable) |
| LAT-02 | Would shorter playback transfers or a smaller write guard save up to ~1 ms on the output side, safely? | Possibly [untested] | `docs/SL2-AUDIO-ENGINE.md`, "Still open", "The output side (2 ms safety offset" | none: a maintainer's experiment with a changed build | — |

## FW: firmware and the firmware tools

| ID | Question | Current belief | Used in | How a run answers it | Kit step |
|---|---|---|---|---|---|
| FW-01 | Do boxes in the field run firmware other than 1.10 (Scratch Live's) and 2.00 (Rane's last)? | Those are Rane's two builds for the SL 2 [read: the drivers that carry them] | `tools/firmware/README.md`, "Firmware 2.00"; `tools/firmware/README.md`, "Firmware 1.10" | auto: `sl2panel`'s firmware version | `auto.status` |
| FW-03 | Does `sl2flash` recover a box with a blank EEPROM (the Cypress default device, `04b4:8613`, with `--blank-fx2`)? | [untested]; it can't be produced over USB | `tools/firmware/README.md`, "Writing it over USB, with `sl2flash`", "A box with a blank EEPROM shows" | unsafe: it needs a blanked EEPROM | — (never in the kit) |
| FW-04 | On a box running the bootstrap whose EEPROM is already marked bootable (byte 0 `0xC2`), does `sl2flash` restart it with `0x16`, never reporting "nothing to do"? | Yes [read: the code; untested] | `docs/SL2-AUDIO-ENGINE.md`, entry 74 | special (a box in its bootloader): the maintainers only, with a box already there | — (never in the kit) |
| FW-05 | On a box in its bootloader: does `sl2flash`'s stage 1 load the bootstrap with its exact-size `ioDataWithCapacity:` buffers, and refuse to write 1.10 over a 2.00 still in the EEPROM? | Yes [read: the code; untested on the box since those changes] | `tools/firmware/fx2flash.inc.m`, `stage1()`, "ioDataWithCapacity"; `docs/SL2-AUDIO-ENGINE.md`, entry 78 | special (a box in its bootloader): the maintainers only, with a box already there | — (never in the kit) |
| FW-06 | While the bootstrap runs (during `sl2flash`), does the driver send it no routing and no rate at connect? | Yes [read: the code, `g_loader_open`] | `docs/SL2-AUDIO-ENGINE.md`, "6. Connect, disconnect and status", "the bootstrap gets no routing"; `docs/SL2-AUDIO-ENGINE.md`, entry 46; `plugin/SL2Device.m`, `usb_open_hid()`, `g_loader_open` | special (a box in its bootloader): the driver's log while `sl2flash` runs stage 1 | — (never in the kit) |
| FW-07 | With a second SL 2 in its bootloader attached, does the working one still stream, and get its thru and rate at connect? | Yes [read: the gates test the open box; untested] | `docs/SL2-AUDIO-ENGINE.md`, entry 77 | special (two SL 2s, one in its bootloader) | — (not in the kit) |

## SERATO: Serato DJ Pro 2.5.5

| ID | Question | Current belief | Used in | How a run answers it | Kit step |
|---|---|---|---|---|---|
| SERATO-01 | Why does Serato DJ Pro 2.5.5 start each deck in REL on some launches and THRU on others (issue #56)? | Answered on the SL 2, 2026-12-17: each deck opened as the opposite of how it was left, because the driver changed the decks' thru while Serato was opening [measured]. Fixed: the decks are put back as Serato left them first. To confirm on testers' Macs | `docs/SL2-AUDIO-ENGINE.md`, entry 53, issue #56 | guided: launch Serato a few times, saying REL or THRU each time, with SL2Api's debug trace and the driver's log captured | `guided.serato` |

## SYS: the Mac

| ID | Question | Current belief | Used in | How a run answers it | Kit step |
|---|---|---|---|---|---|
| SYS-01 | Does the driver work on every Mac, macOS version (12 and later), USB port and hub? | Yes [inferred]; [measured] on an Apple-silicon Mac with macOS 27, directly and through hubs, and on an Intel MacBookPro13,2 with macOS 12.7.6, directly (issue #59, 2026-12-18: driver 1.5.0, the test kit, 11 done, 0 failed, 0 skipped). When busy, that Mac missed input with 1.5.0 (`docs/SL2-AUDIO-ENGINE.md`, entry 99); the fix isn't confirmed on it yet | `README.md`, "Why does this exist?" | auto: every run records the Mac, macOS, the link and the hub depth with its results | `auto.mac`; `auto.stream`; `guided.tone`; every record has the configuration |
| SYS-02 | Does the driver, with Serato DJ Pro 2.5.5 and Rane's SL 2 control panel, work on an Intel Mac? | The driver with Serato DJ Pro 2.5.5: yes [measured: one Intel Mac, macOS 12.7.6, hwtest and Serato's decks, 2026-12-17; and a MacBookPro13,2, macOS 12.7.6, driver 1.5.0, a track that played cleanly for 10 s in the test kit, 2026-12-18, issue #59]. With Rane's control panel: yes [inferred: every binary has an x86_64 slice for macOS 12, checked by `check-package`; SL2Api's x86_64 slice runs under Rosetta]; issue #59's tester answered yes, but the kit's diagnostic found no Rane panel on that Mac, so it isn't counted. On macOS 13 to 15 [unknown] | `README.md`, "Why does this exist?"; `Makefile`, `ARCH`; `docs/SL2-AUDIO-ENGINE.md`, "8. SL2Api", "Tested with Rane's control panel" | special (an Intel Mac): the whole run | `special.intel_panel`; the whole run on an Intel Mac |
| SYS-03 | Does a macOS that runs no "Core Audio Driver" host processes load the driver into coreaudiod itself? | Yes [inferred: not seen on a Mac yet] | `tools/latency/driver-host.sh`, its header comment, "a host process of its own" | auto: whether the host process exists, with the macOS version | `auto.host` |
| SYS-05 | Is a playback transaction list fatal only when 192 bytes or more lie before a page boundary? | [inferred: every build checked]; moot, as no list crosses a page now | `docs/SL2-AUDIO-ENGINE.md`, entry 82, "a list is fatal when 192 bytes or more" | none | — |

## Answered

Kept for where the answer is recorded:

- PE0 is the LINE/PHONO switch, one for both decks, reported as note `0x61` (`docs/SL2-COMMANDS.md`, "Unsolicited `0x40` reports", "PE0 is the LINE/PHONO switch").
- The box doesn't enforce the `0x37` challenge: a 45 s loopback stream with none played cleanly
  (`docs/SL2-COMMANDS.md`, "Details", "`0x37` challenge/response").
- The SL 2 keeps the decks' thru and its rate across a Mac sleep, at both rates (`docs/SL2-AUDIO-ENGINE.md`, entry 50).
- A stream's first two capture packets hold the previous stream's audio (`docs/SL2-COMMANDS.md`, "Audio streaming", "the two committed packets hold the end of the"); the
  driver discards them (`docs/SL2-AUDIO-ENGINE.md`, entry 72).
- The capture pad byte is 0 on one box; FMT-01 asks it of every box.
- SL2Api works with Rane's control panel and Serato DJ Pro 2.5.5 on macOS 27 (`docs/SL2-AUDIO-ENGINE.md`, "8. SL2Api", "Tested with Rane's control panel");
  SYS-02 asks about an Intel Mac.
- FW-02 (does the driver work the same on firmware 1.10 as on 2.00?): closed; the driver is built for 2.00, Rane's last
  (`tools/firmware/README.md`, "Firmware 2.00").
- SYS-04: the installer follows the Mac's language: Spanish on a Spanish macOS 26.5.2 [reported: SL 3 #35], English on
  an English macOS 27.0.1 [measured: an SL 3 kit run, 2026-12-09]. How it picks is in `docs/LOCALISATION.md`, "How
  Installer picks".

## Counts

| Area | Rows | auto | guided | special | unsafe | none |
|---|---|---|---|---|---|---|
| USB | 4 | 2 | 0 | 1 | 0 | 1 |
| BOX | 2 | 2 | 0 | 0 | 0 | 0 |
| FX2 | 3 | 0 | 0 | 0 | 0 | 3 |
| FMT | 3 | 1 | 0 | 0 | 0 | 2 |
| LAT | 2 | 0 | 1 | 0 | 0 | 1 |
| FW | 6 | 1 | 0 | 4 | 1 | 0 |
| SERATO | 1 | 0 | 1 | 0 | 0 | 0 |
| SYS | 4 | 2 | 0 | 1 | 0 | 1 |
| **All** | **25** | **8** | **2** | **6** | **1** | **8** |

A row is counted by the first way its answer column gives.
