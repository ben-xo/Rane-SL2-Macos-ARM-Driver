# Firmware history

Every firmware Rane released for the box, where it came from, which one is best, and how owners were offered
it. It is the background to "Work toward the best available firmware" in `AGENTS.md`: the drivers and panels
build toward the best firmware Rane released, and offer the update to a box that runs older. The structure and the method are the same in the four Rane
drivers; each driver's block below is its own box's.

Facts only: versions, packages, dates and where they were found. The firmware itself, Rane's code and its keys
are not in this repository and never go in it (`CONTRIBUTING.md`, section 11).

## How it was found

- **The packages.** Every Rane driver package for the box that can still be found was downloaded and unpacked,
  Mac and Windows, without running or installing anything. Most come from inMusic's CDN
  (`https://cdn.inmusicbrands.com/rane/legacy-product-downloads/<file>`), which still serves Rane's legacy
  downloads; the file names come from Rane's download pages as the Wayback Machine kept them. Serato's
  installers that bundle Rane's drivers were read the same way.
- **The images.** Each package was searched for Rane's firmware images. An image was identified by its header:
  the product ID and the version it names, with its body's CRC checked. Images found more than once were
  compared by SHA-256, so the same build in two packages is known to be one build.
- **The dates.** The date on Rane's download page where the package was listed there; otherwise the newest file
  date inside it, marked "built". Rane's release notes inside the packages, Serato's release notes and Rane's
  knowledge base give the rest.
- **How owners were offered it.** Read from Rane's control panels (their strings and layouts) and from Serato's
  applications (which Rane functions they load), with Serato's and Rane's support pages.

## How to read the tables

- **Firmware:** the version the box reports (HID `0x01`) once it runs it. **Bold** is the best: the newest Rane
  released, and the one the driver builds toward.
- **Package:** Rane's name for the driver package that carries it, or the application that does.
- **Platform:** the system the package installs on.
- **Date, Source:** when it was released, and where that is known from.
- **Loader:** what runs in the box when it has no firmware to run, and the bootstrap Rane's software loads into
  it to write firmware. Neither is firmware an owner chooses; both are listed so a version seen in the driver's
  log can be placed.

<!-- per-device { -->
## The SL 2

### Every firmware Rane released

| Firmware | Package | Platform | Date | Source |
|---|---|---|---|---|
| before 1.10 | the box's launch | – | early 2011 | Rane's SL 2 driver notes (1.0.0a1, "Initial implementation", 13 Jan 2011). No package with it was found, and no version number |
| 1.10 | SL 2 driver 1.0.0f1 | Mac, Windows | 18 Feb 2011 | Rane's notes: "Upgrade to latest firmware (1.10)" |
| 1.10 | SL2 ASIO 1.0.1f4 (x86, x64), and its API kits | Windows | built 30 May 2011 | `SL2_Asio_x86_1.0.1f4.zip`, `SL2_Asio_x64_1.0.1f4.zip`, `RaneAsioSl2x86Ver1.0.1f4.zip`, `RaneAsioSl2x64Ver1.0.1f4.zip` |
| 1.10 | SL2 CoreAudio 1.0.1f4 | Mac | built 12 Sep 2012 | `SL2_CoreAudio_1.0.1f4.zip`, `SL2-1.0.1f4.zip` |
| 1.10 | SL2 1.0.1f4 inside Serato Scratch Live 2.5 | Mac | 15 Jul 2013 | Scratch Live 2.5's installer (the same package) |
| 1.10 | SL2 CoreAudio 1.0.2f1 | Mac | 5 Sep 2014 | `SL2-1.0.2f1.zip` |
| 1.10 | SL2 ASIO 1.0.3f2, Rane's last for Windows | Windows 7 SP1 to 10 | 5 Sep 2014 | `RaneAsioSl2Ver1.0.3f2.zip` |
| 1.10 | SL2 CoreAudio 1.0.3f1 | Mac OS X 10.7.5 to 10.10.5 | 12 Dec 2014 | `SL2-1.0.3f1.zip` |
| **2.00** | SL 2 CoreAudio 2.0.1f2, Rane's last; Serato DJ Pro 2.5.5 bundles the same package | Mac OS X 10.11.4 and later | 19 Jul 2016 (built 18 Jun 2016) | `SL2-2.0.1f2.zip` |

Every 1.10 above is one build, byte for byte. Scratch Live 2.3.0's notes (11 Aug 2011) also name SL2 ASIO 1.0.1f4
"(from 1.0.0a6)" and SL2 Core Audio 1.0.1f3 "(from 1.0.0f2)", which shipped inside Scratch Live and weren't found;
by Rane's notes they carry 1.10 or older.

### The best: 2.00

Firmware 2.00 is Rane's last for the SL 2, in its last driver, 2.0.1f2. No package carries anything newer, and no
Rane package for the SL 2 is newer than 2.0.1f2. **No Windows package carries 2.00**: Rane's last Windows driver,
ASIO 1.0.3f2, carries 1.10, so an SL 2 that has only met Windows and Rane's own software is likely on 1.10.

### The loader

- **Bootloader mode:** a box with no firmware to run enumerates with bcdDevice `0x0000` and waits for firmware.
- **Rane's bootstrap: 1.02.** One build, 6,247 bytes, the same in every SL 2 package, Mac and Windows, 2011 to
  2016. Rane's software loads it into a box in bootloader mode to write the firmware; it answers HID `0x01` with
  1.02, as the firmware's version is asked.

### What owners were offered, and how

- **Scratch Live (to 2.5, 2013):** its own updater, a button in Setup > Hardware, shown when a Scratch Live
  release carried newer firmware for the box. Scratch Live 2.5 carries 1.10. It is a 32-bit Intel application, so
  it runs on no Mac this driver supports.
- **Rane's control panel (the System Preferences pane, 2011 to 2016):** the only route from Rane after Scratch
  Live. It is passive: an owner had to open it. Its "Update Firmware" button turned active when the panel's
  embedded firmware was newer than the box's (never for an older one), and one click started the update. A box
  found in its bootloader was updated without a click. Driver 1.0.x's panel offered 1.10; 2.0.1f2's offered 2.00.
- **Serato DJ and Serato DJ Pro (to 2.5.5):** never offered firmware: they load none of Rane's firmware
  functions. They showed driver notices, and a button that opened Rane's control panel.
- **This driver:** the SL 2 Control Panel opens on the update for a box on firmware older than 2.00, and opens at
  the end of a double-click install; `sl2panel status` flags such a box too. The update writes 2.00 from Rane's
  2.0.1f2 package (`tools/firmware/README.md`).
<!-- } -->
