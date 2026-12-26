# The testing status issue

The text of the first post of "SL 2 testing: status", a pinned, locked GitHub issue that testers subscribe to <!-- per-device: the box -->
for one short comment per release.
It opens with the release after 1.5.0, which brings the SL 2 Control Panel's offer of firmware 2.00. <!-- per-device: when it opens -->
That release writes its number here (`docs/RELEASING.md`, section 5). A change to the post is shown to the maintainers
first, then made here and there. Each release adds one comment, from the template at the end. Testers read the post,
so it stays plain: no file paths but the download's, no question IDs. The post is the text between the two rules,
without its Title line.

---

**Title:** SL 2 testing: status <!-- per-device: the box -->

**Subscribe to this issue** (the Subscribe button on the right) for one short comment per release: what changed,
and what to test. Only the maintainers post here. Your own issue is where we talk about your box: we answer there, <!-- per-device: the box -->
and say there when a release fixes what you found.

The newest release is always at the top of https://github.com/pepeleedj/Rane-SL2-Macos-ARM-Driver/releases <!-- per-device: the repository -->

<!-- per-device { -->
**What this is.** A Mac driver for the Rane SL 2, for macOS 12 (Monterey) or later, Apple silicon or Intel. It
replaces Rane's driver, which no longer runs on current Macs, and works with Serato DJ Pro 2.5.5 and any audio
app.

**What has been tested:**

| Setup | Result |
|---|---|
| An SL 2 on firmware 2.00, an Apple silicon Mac on macOS 27 | **Works**: 1.5.0 passed every automatic and hands-on test on it before release, with Serato DJ Pro 2.5.5 |
| The same SL 2 on an Intel Mac with USB 2 only (a 2010 MacBook Air), macOS 12 | **Works** in 1.5.0, with the longer input safety offset the driver picks there |

The driver is made for firmware 2.00, Rane's last for the SL 2. If your SL 2 runs an older one, the SL 2 Control
Panel offers the update to 2.00.
<!-- } -->

**What to test.**
1. Download `Rane-SL2-Installer-macOS-Universal.zip` from the release, unzip it, and read `README.md` <!-- per-device: the zip -->
   (its second half is in Spanish).
2. Run `Install.command`. The first time, macOS blocks it: `README.md` says what to do.
3. Plug in your box, keep the mixer's master, booth and headphone levels down, and run `Test-Kit.command`. It is <!-- per-device: the box -->
   guided, plays only quiet tones, asks you to do a few things at the box and a few questions, and never touches <!-- per-device: the box -->
   the box's firmware. <!-- per-device: the box -->
4. Open a new issue with the box's test report form, and attach the file the kit's last lines name: the zip it <!-- per-device: the box -->
   left on your Desktop.

`Diagnostic-Capture.command` is for when something's wrong: no questions, one text file on your Desktop to attach
to a Bug report. Never test before a gig. `Uninstall.command` removes the driver.

<!-- per-device { -->
**Tell us how it works on your Mac:** your Mac, your macOS, your USB ports and hubs, and Serato DJ Pro 2.5.5 if you
play with it. The test kit records the rest, the SL 2's firmware included.

**You need:** a Mac on macOS 12 (Monterey) or later, Apple silicon or Intel; the SL 2 and its USB cable; and
Serato DJ Pro 2.5.5 if you want to test DVS (later versions don't support the SL 2).

**Known problems:**
- on an older Mac with USB 2 only (no USB 3 ports), heavy background work can cause brief input dropouts:
  close other apps while you play. The driver already gives the input more time there; a longer delay doesn't
  help;
- on a USB 1.1 port or hub the SL 2 has no audio: at that speed it offers only its control interface. Use a USB 2
  or USB 3 port;
- the installer removes Rane's own SL 2 driver and its control panel pane: this driver replaces them. It
  removes its kext, the "SL 2 Audio Control Panel" pane and the SL2SettingsService service. Uninstalling
  removes this one.
<!-- } -->

Other ways to hear about new releases: Watch → Custom → Releases on the project's page, or the feed,
https://github.com/pepeleedj/Rane-SL2-Macos-ARM-Driver/releases.atom <!-- per-device: the repository -->

---

**Each later release's comment** (one per release, `docs/RELEASING.md`):

> **X.Y.Z is out** (link to the release). Fixed: one line each, with the issue it fixes (#N). What to test: the
> one or two things this release most needs a box for. Still known: what is still open from the list above, or <!-- per-device: the box, and the known problems -->
> "as before". If you tested an earlier release, please run Test-Kit.command again and attach the new zip to
> your own issue.
