# To test

What is still to be tested on a box, as a plain list. When a run tests an item, take it off here, and put what
it found where the item points. Questions a tester's run answers have their own IDs in `docs/OPEN-QUESTIONS.md`;
the items here name them. This is the only place for "still to test": the READMEs, the installer, the kit, the
panels, the tests' output and the source state what the driver does (`docs/PHRASES.md`, "What is still to be
tested").

## SL 2 <!-- per-device: the devices -->

<!-- per-device { -->
### Setups

- More Macs, macOS versions, USB ports and hubs (SYS-01).
- An Intel Mac on macOS 13 to 15 (SYS-02).
- A USB 1.1 port or hub: the driver, `sl2panel` and the Control Panel say there is no audio (USB-01; bug catalogue
  entry 48).

### The driver

- The input safety offset by a configuration change, the device staying listed (`sl2dbg cfgsafety 1`;
  `docs/SL2-AUDIO-ENGINE.md`, "Still open").
- The clock read from frame numbers on a box (`sl2dbg oldclock 1`; bug catalogue entry 89).
- A replug with coreaudiod's log open: no "the object is not valid" line (bug catalogue entry 109).
- An unplug while streaming and while idle: the log says "disconnected", and the box opens again when plugged back in
  (bug catalogue entry 110), with no "was refused" line at either opening or at a stream's start (entries 138 and 139).
- On a Mac with a USB 2 controller: hwtest's audio part with the release build (bug catalogue entry 102); and
  `sl2panel status` right after a connect, and after `sl2panel safety 1.5` (bug catalogue entries 104 and 107).
- A box that restarts while streaming: its clients start again (bug catalogue entry 115).
- Serato DJ Pro 2.5.5 with this SL2Api, and `tools/lifecycle.sh`'s listen step (bug catalogue entries 119 and 136).
- The Control Panel while a box is plugged in: "The SL 2 isn't ready" shows for no more than a moment while the
  driver lists it.
- The Control Panel's About box, on macOS 12 and on a newer one: the app's version, and its link opens the project's page.
- The Control Panel's button beside a warning, on macOS 12 and on a newer one: it opens the warning's explanation with the
  mouse, from the keyboard (with Keyboard navigation on) and with VoiceOver, and the explanation stays open as a count
  climbs.
- Input counted by its cause (bug catalogue entry 140), with the debug build: with a good cable, over the longest run, and
  after a sleep, `sl2panel status` says "Input Damaged : none" and no stream's stop logs "packets that failed". With
  `sl2dbg errpkts 20` in a stream, damaged goes up by one, and the stop logs 20 packets; with `sl2dbg lose 50`, missed goes up
  by one; neither adds to late. After an unplug in mid-stream, the stop's line, if there is one, counts none of the
  packets the unplug failed.
- Shorter playback transfers or a smaller write guard, for up to ~1 ms less output latency (LAT-02).

### The flasher

- A box with a blank EEPROM, with `--blank-fx2` (FW-03); it can't be produced over USB.
- A box running the bootstrap whose EEPROM is already marked bootable: restarted with `0x16` (FW-04).
- A box in its bootloader: stage 1's exact-size buffers, and the refusal to write 1.10 over 2.00 (FW-05).
- While `sl2flash` has the bootstrap running in a box from its bootloader: `sl2panel` says so, and the driver sends the
  box no routing and no rate (FW-06; bug catalogue entry 46).
- A second SL 2 in its bootloader attached while the first streams (FW-07).

### The tests themselves

- macOS's question about the microphone, on a user account that hasn't been asked: `make hwtest` and the test kit announce
  it, wait, and carry on once it's allowed; whether it stays on screen after the first stream gives up (180 s on a
  tester's Mac); and its buttons' names, in English and Spanish.
- The same, refused: both say so, and how to allow it.
- `tools/mic.sh`'s `mic_status` on macOS 12: one of its four answers, not "not known".

### Timings

- The whole test kit, on an SL 2 (`docs/COMMUNITY-TESTING.md`; README.md gives none until then).
<!-- } -->
