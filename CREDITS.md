# Credits

These people made the Mac drivers for the Rane SL 2, SL 3, SL 4 and Sixty-series mixers. The list is the same in all four projects.

**Original idea and project:** pepelee (PPLEE), [@pepeleedj](https://github.com/pepeleedj)

**Co-author and maintainer:** Ben XO, [@ben-xo](https://github.com/ben-xo)

**Contributors and testers:**

- [@cllewelyn25](https://github.com/cllewelyn25): Sixty-Two, testing
- [@DJTTN](https://github.com/DJTTN): SL 4, USB fixes and testing
- [@IceEFresh](https://github.com/IceEFresh): SL 3, hardware findings
- [@leonhy-creator](https://github.com/leonhy-creator): SL 4, testing on two Macs
- [@mdobias500-cmd](https://github.com/mdobias500-cmd): SL 2, fault-finding and testing on an Intel Mac
- [@oncenuevestudio-star](https://github.com/oncenuevestudio-star): SL 2, testing on an Intel Mac
- [@peterjlay](https://github.com/peterjlay): Sixty-Two, testing
- [@rimbeyjoseph-rgb](https://github.com/rimbeyjoseph-rgb): Sixty-Eight, testing
- [@roughpressure5449](https://github.com/roughpressure5449): Sixty-Four, testing

If you contribute or send a test report on GitHub, we add your GitHub name here. If you'd rather not be listed, say so in your issue or pull request, or open a new issue, and we'll take it out.

## Projects we learned from

Our low-latency playback queues USB transfers well ahead, then writes the audio into each one just before it's sent. That idea came from:

- [E-MU Tracker Pre and 0404 USB drivers](https://github.com/bbatarelo/emu-apple-silicon) for Apple Silicon Macs, by bbatarelo
- [A reply from Apple's support engineers](https://developer.apple.com/forums/thread/853369) on the Apple Developer Forums

These also shaped the design:

- [EigenD](https://github.com/Eigenlabs/EigenD), the Eigenharp software: another working example of writing audio late
- [GhostBox Revenant](https://github.com/isaacmateosv/ghostbox-revenant), for the Avid Mbox 3: measurements of how late macOS can report finished USB transfers
- [CuteMotu](https://github.com/rm2kdev/CuteMotu), for the MOTU 828x: audio through the same Apple USB framework that we use
- [soundplanelib](https://github.com/madrona-labs/soundplanelib) and [libusb](https://github.com/libusb/libusb): how far ahead to schedule transfers

[Rane SL 2 on Linux](https://github.com/Reinharderino/rane-sl2-linux), by Reinharderino, and [IceEFresh's SL 3 work](https://github.com/Reinharderino/rane-sl2-linux/pull/2) for it helped us to understand the SL boxes' USB IDs and sample rate requests.

## Related projects

Other drivers for Rane hardware:

- [rane-sl2-linux](https://github.com/Reinharderino/rane-sl2-linux): SL 2 on Linux, with SL 3 support proposed
- [snd-rane-sl3](https://github.com/nvgeele/snd-rane-sl3): SL 3 on Linux
- [Serato-SL3-Driver](https://github.com/FreshPete/Serato-SL3-Driver), by FreshPete: SL 3 on Windows 11, in beta
- [rane-sixty-eight-driver](https://github.com/cmdl77/rane-sixty-eight-driver): Sixty-Eight on the Mac. It also offers modified mixer firmware, which our Sixty-series driver doesn't work with
- Sixty-Four versions of that driver, by [fongcj](https://github.com/fongcj/rane-sixty-eight-driver) and [wigsgiw](https://github.com/wigsgiw/rane-sixty-four-driver)

For other DJ gear:

- [Ozzy](https://github.com/mischa85/Ozzy): Allen & Heath Xone, Tascam, Numark, Akai and more
- [xone](https://github.com/MCDShema/xone): Allen & Heath Xone:4D on the Mac
- [Mixxx](https://github.com/mixxxdj/mixxx): free DJ software
