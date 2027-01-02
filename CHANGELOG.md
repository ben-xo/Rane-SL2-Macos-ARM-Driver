# Changelog

All notable changes to the Rane SL 2 macOS driver are documented in this file.

## [Unreleased]

### Added
- The test kit ends with an optional question: where you heard about the project.
- The test kit, `make hwtest` and `make validate` say when macOS is about to ask about the microphone, which it takes the SL 2's inputs for, and wait for the answer; if it's refused, they say how to allow it, and record no silence as a result.
- `CREDITS.md` names the project's contributors and testers, the projects we learned from, and related projects. The README links to it, the installer's last page thanks them by name, and the test report form says that whoever sends one is added unless they'd rather not be.
- The SL 2 Control Panel's About box shows the app's version and links to the project's page on GitHub.
- The driver's thru property (`sl2t`): a deck set through it as by hand, and each change of a deck's thru announced, so a client listening to it sees a change at once.
- `sl2flash` and `sl2dump` answer `--help` (what they do, each option and the exit statuses) and `--version`, without looking for a box; `sl2dump` refuses an option it doesn't know instead of taking it for the file name.
- For developers: `make format` lays out the Swift, to the settings in `.swift-format`; the C and Objective-C are still laid out by hand.
- The diagnostic gives the counts macOS keeps for each USB port between the Mac and the SL 2 (connections, failed enumerations, failed addresses and overcurrents), where macOS has them, and the test kit compares them at its start and end: a poor cable, plug or port shows there.
- If the SL 2 was disconnected during the test kit when no step asked for it, the kit asks once, at the end, whether you unplugged it.

### Changed
- `sl2panel stream` gives CoreAudio's error when a stream can't start.
- The hardware tests ask for the loopback cable, or a switch in the wrong position, before each group of loopback tests and wait until it's right, instead of failing the tests: `make hwtest ARGS="--loopback"`, and `make validate` before the round trip.
- The test kit no longer asks Intel Mac owners about Rane's own SL 2 control panel: the installer removes it, and the SL 2 Control Panel replaces it.
- The SL 2 Control Panel gives each warning in one short line, with a button that opens what it means and what to do about it over the window, which no longer grows with it.
- Input that goes wrong is counted by its cause, at most once a second each: late (it came after it was needed), missed (the Mac didn't collect it) or damaged on the way (a poor cable, plug, port or hub). The SL 2 Control Panel's "Input dropped out" is now "Input late", `sl2panel status` says "Input Late" and "Input Missed" (they were "Input Dropouts" and "Input Lost"), and missed or damaged input no longer adds to it, so no warning hides another. The driver logs any damaged packets when a stream stops.
- The SL 2 Control Panel says when input from the SL 2 was damaged on the way, how often since it was connected and when last, with what to try. `sl2panel status` shows it ("Input Damaged"), and the status carries it (`in_damaged`, `in_damaged_at`).
- The test tools and the download's test kit take the SL 2's facts that its model table holds (its name, USB IDs, rates, channels, decks and switches) from `tools/facts.sh`, which `make facts` writes from the table, instead of keeping copies; the kit and the diagnostic now also recognise an SL 2 at its alternate USB ID (`0x0014`).
- The SL 2 Control Panel switches a deck's thru through the driver (`sl2t`) instead of sending the SL 2 a command of its own, and its switches follow a change Serato or `sl2panel` makes at once, not up to half a second later.
- The SL 2 Control Panel shows the box's channels in its Audio section: "4 in, 4 out".
- The SL 2 Control Panel names each pair of channels as the driver names them in Audio MIDI Setup: "Left Deck (1/2)" and "Right Deck (3/4)", in its meters and thru switches alike.
- The EEPROM recovery's Raspberry Pi script is now `tools/firmware/pi/pi-eeprom.py` (was `pi-eeprom-24lc512.py`), shared with the SL 3 driver: its device block gives the box's chip size, image length and write page, and it writes and verifies only the image's bytes; `make pitest` checks it against a simulated chip.
- `Update-Firmware.command` downloads Rane's SL 2 driver zip from inMusic's servers (Rane's owner) first and the Internet Archive after, and uses the file from either only if its SHA-256 is Rane's original's.
- The SL 2 Control Panel shows a box on firmware older than 2.00 the update first, in a view the size of its "No SL 2 connected" notice: the box's firmware, the one recommended, and "Update Firmware…"; "Not Now" shows the full panel. Audio keeps working meanwhile.
- A double-click install ends with the SL 2 Control Panel open (`Install.command`, or the package opened in Installer); an install from the command line, or a managed one, opens nothing.
- `sl2panel status` flags firmware older than 2.00, in red on a terminal, and names what updates it, as `sl4panel` and `sixtypanel` flag theirs.
- `sl2flash` writes firmware older than 2.00, Rane's last, only with `--force`, and `Update-Firmware.command` writes only 2.00: it no longer falls back to Scratch Live's 1.10, and says where to get Rane's 2.0.1f2 zip when it can't download it.
- SL2Api reports firmware 2.00 as the one it carries, as the SL 3's, SL 4's and Sixty's Apis report their best, so a client comparing it with an SL 2 on 1.10 sees that box as one to update.
- The SL 2's firmware is 2.00, Rane's last: the testing docs and the test kit no longer ask whether the driver works the same on 1.10, which the SL 2 Control Panel offers to update.
- The settle check after a connect or a wake turns the SL 2's reports on again even while streaming, as the SL 4's does, so a lost try at connect no longer leaves the driver without the box's reports until it is replugged.
- The download's instructions are the project's own README.md, English and then Spanish, in place of README.txt and Español/LEEME.txt: one text to read and to keep right. Its lines are wrapped and its links' addresses are at the end, so it reads well as plain text too.
- The driver reads the SL 2's replies and reports by the rules the four Rane drivers share: any refusal (0xFD to 0xFF) with the command's tag answers it at once, and a report of the box's own is told from a late reply by Rane's vendor ID or a zero tag.
- sl2panel and the SL 2 Control Panel read the power supply from the driver's status; neither asks the SL 2 for its state any more, and the Control Panel no longer reads the box's report queue.
- The driver's status says whether the SL 2's power supply is plugged in (`ext_power`, from the box's note 0x60), as the SL 3's and SL 4's do; it had dropped that note, so each panel asked the box itself.
- What the driver reads from an SL 2 it has just opened (version, USB link, serial, USB ports, reports, state) is one shared code path with the SL 3, SL 4 and Sixty-series drivers; the status's USB port now says port A (1), as the SL 4's and Sixty's do, not 0.
- Install.command, Uninstall.command and Control-Panel.command are one template shared by the four Rane drivers: each reads the driver's names from tools/device.sh, beside it in the download, and keeps only what is the SL 2's own in its device block.
- The package's build (Installer/build-pkg.sh), its install scripts, Distribution.xml and title strings are one template shared by the four Rane drivers, with the names from tools/device.sh; the package installs the same files as before.
- The installer's texts, the test kit and the hardware tests no longer remark on what is not timed or tested yet: `docs/TO-TEST.md` is the list of what is still to test on a box.
- The SL 2 Control Panel says when the SL 2 is connected but the driver isn't loaded, and when the driver is loaded but has no device for a connected SL 2 ("The SL 2 isn't ready": unplug it and plug it in again), as the Sixty-series panel does.
- Diagnostic-Capture.command opens a Finder window with its file selected, as the test kit does with its zip, and no longer asks you to read the file first; it, Test-Kit.command and the README say to run one of the two, not both, as the kit's zip has the diagnostic in it.
- The test kit's "Connect the SL 2" prompt says that typing n skips it, and a skip is recorded as one, not as the SL 2 not being seen.
- The README advises users of older USB 2 Macs: heavy background work can cause brief input dropouts, so close other apps while playing.
- `make flashstandintest` keeps what it prints, a refusal included, in `build/flashstandintest-<date>-<time>.txt`, so its result can be read after the window is closed.
- The credits in the download, the installer's pages and the commands name both authors: "by pepelee and Ben XO" at INSTALLATION COMPLETE and on the Control Panel command, with Instagram @benxo under @pepeleedj, in English and Spanish.
- As it starts, the driver logs each SL 2 it can see on USB, with its product ID and bcdDevice, or that it sees none, as the Sixty-series driver does: a diagnostic then tells a driver that can't see the box from one that saw it and failed to open it.
- When a USB device is removed, the driver tells whether it was the SL 2 it has open by the device's registry entry ID, as the SL 3 driver does, rather than by asking for the open device under the driver's lock: a removal is no longer held up while the HAL is using the box.
- SL2Api no longer polls the driver: it learns of the SL 2 arriving and going from macOS's USB notifications, as Rane's did, and of its reports and connection from the driver, which now says when they change. Serato and other clients hear "unplugged" only when the SL 2 is, not when the driver reopens it, coreaudiod restarts or one read fails, and a command at connect that gets no reply is asked again.
- The SL 2 Control Panel's level meters follow the volume slider's curve, from -64 dB (the bottom of the volume's range) to 0 dB: a full-scale signal with the slider at a quarter reaches a quarter of the meter. They were linear in dB from -60 dB, so a slider near the bottom still showed the meters half full.
- `Install.command` says which version it replaces and with which, and the installed version at the end, and says the installation failed if the driver on the Mac isn't the package's; the installer's log (`/var/log/install.log`) has the versions too.
- The Control Panel is more compact, has the same layout on every version of macOS, and fits on a 13-inch MacBook Air's screen.

### Fixed
- The glitch test (`make hwtest`, `make validate`) fails when its tone doesn't come back at all; it passed on silence.
- The test kit counts a step as answered only if the driver had the SL 2 and something played through it: Serato with no stream on the SL 2 is a FAIL, and what a stream that didn't run would have shown is a SKIP.
- The test kit still writes its zip, and stops what it was playing, when its window is closed before the end; it ended with nothing.
- The test kit and the diagnostic say so when the driver is installed but macOS isn't running it (the kit's `auto.host` is a FAIL); they, and the hardware tests' check that the driver survived, could take coreaudiod for the driver's process and find nothing wrong.
- When a stream can't start because the playback or the capture interface's streaming setting is refused, the driver's log says which one and why; it said only "Failed to open Isoch pipes". Found by DJTTN (bug catalogue entry 139).
- A USB call refused while the driver opens the SL 2 now ends that try, with a line in the log, and the next try starts from scratch: the driver had carried on, and could take a box for connected that would never answer. Found by DJTTN, in a patch for the SL 4 driver (bug catalogue entry 138).
- A deck switched by hand (from Serato or `sl2panel`) is no longer switched back by the driver after a replug, a setting the SL 2 refused, or the check after it connects or wakes (bug catalogue entry 137).
- `sl2flash --backup-only` on an SL 2 in its bootloader, with only Rane's bootstrap in the firmware folder, refused the bootstrap as unknown without `--force`: its hash was checked only when a final image was there too.
- SL2Api tells a client the box's port (`0x45`) when the box connects, at open too, as Rane's does, and gives each client in a process its own handle and callbacks.
- A device with the SL 2's USB IDs that is neither its firmware nor its bootloader (another bcdDevice, or none readable) is now logged and left alone; it had been listed as an SL 2 that then failed to open ten times (bug catalogue entry 118).
- With one SL 2 in its bootloader and another running its firmware attached, the status keeps saying boot mode after the second arrives, until the first is unplugged; it had said no (bug catalogue entry 117).
- After a replug, the driver no longer compares the input safety offset the Mac read for the previous connection with its choice for the new one, which could set the device up again for nothing when the SL 2 moved between a USB 2 and a USB 3 port (bug catalogue entry 116).
- An SL 2 that restarts while streaming (a power glitch, a firmware reset) no longer leaves its apps on a silent stream: the driver sets the device up again, so they start again on it; and the old device, still open as the new one arrives, is sent nothing meant for the new one (bug catalogue entry 115).
- The SL 2's device appears in the Mac's device list once the driver has opened the box (or tried for a second and failed), not before: the Mac no longer sets it up with the last connection's input safety offset when the first open is refused, and no longer sees the device before the box answers (bug catalogue entry 114).
- A stream can no longer start on an SL 2 that is being unplugged, or when none is attached: StartIO is refused, and the unplug marks the box gone under the driver's lock (bug catalogue entry 113).
- After a quick unplug and replug, the first connection's retries and settle check no longer run against the second, and a settle check no longer opens an SL 2 that isn't open, which sent it no routing (bug catalogue entry 112).
- An open of the SL 2 that failed part way (a buffer not allocated, after the pipes were open) is finished by the next one; it had been taken for open, and the box then answered no command until it was unplugged (bug catalogue entry 111).
- Connecting the SL 2, or the driver setting its device up again, no longer leaves a "the object is not valid" line in coreaudiod's log: the driver no longer tells the HAL about a device it hasn't set up yet (as the Sixty-series driver does).
- The installer's pages and the README call the input switch "CD / Phono", as it is printed on the SL 2 and as the Control Panel says, not "Phono / Line".
- The SL 2 Control Panel on macOS 12: the input and output meters line up in one column, as on macOS 13 and later; each started where its deck's name ended.
- On a Mac with a USB 2 controller, the SL 2 Control Panel warns when the input safety offset is under the driver's own (a setting kept from 1.4.x, say), and `sl2panel status` marks an offset that is a setting and no longer says it allows for the missing early read when it doesn't (bug catalogue entry 107).
- On a Mac with a USB 2 controller, the driver keeps 256 ms of capture and playback queued, as on USB 3, so a busy moment up to about 250 ms no longer breaks the SL 2's output there either (bug catalogue entry 102).
- On a Mac with a USB 2 controller, the driver no longer logs "Capture enqueue refused" as a stream stops: it was the stop's own abort, not a limit of the controller, and hwtest's restarts failed on it (bug catalogue entry 101).
- hwtest's "fault hook: errored capture packets" accepts sent − captured within ±2 frames of the 2 the driver keeps in reserve, not of 0, so a good stream that ends at 3 no longer fails it.
- On a Mac with a USB 3 controller, a busy moment up to about 250 ms no longer breaks the SL 2's output either: the driver keeps 256 ms of playback queued, not 128. A longer one had left Serato in REL playing late for the rest of the set (bug catalogue entry 100).
- On a Mac with a USB 3 controller, a busy moment no longer loses the SL 2's input ("N ms not captured"): the driver keeps 256 ms of capture requests queued, not 64, so a stall in the Mac's USB completions up to about 250 ms loses nothing (#59, bug catalogue entry 99).
- The SL 2 Control Panel's level meters are green up to -12 dB, yellow up to -3 dB and red above, each part in its own colour, as in 1.4.6; in 1.5.0 the whole bar took the colour of its level.
- On a Mac with a USB 2 controller, a stream's start no longer counts as late input: every start of an app's audio could add one, and the SL 2 Control Panel then advised a longer input safety offset, which doesn't help (bug catalogue entry 141).
- On a Mac with a USB 2 controller, the SL 2's input no longer has gaps about every 5.5 s while the SL 2 Control Panel is open: input is read as soon as macOS has each packet, not when it tells the driver (bug catalogue entry 142).
- Installing an older version over a newer one installs it: the installer used to report success and leave no driver on the Mac. 1.5.0 and earlier still do that, so to go back to one, run `Uninstall.command` first.
- What the download's commands print fits a Terminal window of 80 columns, in English and Spanish: longer lines were cut in the middle of a word. `sl2flash` keeps to 80 columns too, but for its last line.
- On a Mac with USB 2, a fault that could make playback go silent for a moment, just after it starts, is fixed (bug catalogue entry 143).
- On macOS Monterey (12), Ventura (13) and Sonoma (14), the driver could crash if the SL 2 was unplugged or lost its connection while in use, and the sound stopped until macOS started the driver again. It no longer does (bug catalogue entry 144).
- On macOS 12 to 15, an app's audio could fail to start if the Mac was very busy at that moment. The driver now keeps trying for up to half a second (bug catalogue entry 145).
- On macOS 12 to 14, `sl2flash` no longer crashes if an SL 2 in its bootloader is unplugged while `sl2flash` loads Rane's bootstrap into it. It ends with an error that says what failed.

## [1.5.0] — 2026-12-18

### Added
- `make hwtest`'s audio section checks both channels of the looped deck ("loopback channels"): a different tone on L and R at the same time, each of which must come back on its own input, at the loop's gain, and on no other. It catches a silent, swapped or misplaced channel, which no other test shows. The setup check names the lead at fault, and every text asks for a stereo cable from the deck's output to its input. `tools/latency/bin/chancheck` does the measuring.
- The SL 2 Control Panel shows whether the box's power supply is plugged in ("On External Power", Yes or No), and follows it as it changes. `make controlpaneltest` tests it on a stand-in driver.
- `sl2panel status` shows the output and input latency the driver reports.
- The driver logs any message from the SL 2 that it doesn't know, once each time the box connects, and `make hwtest` fails on one. Firmware 2.00 can send one that nobody has explained.
- `make faulttest`: the driver against a stand-in box whose USB calls throw, and its USB clock on macOS 12 to 15.
- The builds fail on a system call that isn't known to be on macOS 12 (`tools/check-macos-calls.sh`, `tools/macos12-calls.txt`; `make macos-calls` builds the program that looks them up on such a Mac).
- `make hwtest`'s tools (the latency tools and `sl2apitest`) are built for Intel and Apple silicon from macOS 12, as the driver is, so hwtest runs on an Intel Mac and on macOS 12 to 15; `make latency` and `make apitest` check their system calls against `tools/macos12-calls.txt`.
- The SL 2 Control Panel says when the Mac missed input from the SL 2, how often since it was connected and when last, with what to try. It says it instead of the input dropouts each loss also causes, as a longer input safety offset doesn't help. `sl2panel status` shows it ("Input Lost"), and the status carries it (`in_lost`, `in_lost_at`).
- `sl2dbg hold <n>` (debug build) sends the next n playback packets empty, to find out what the SL 2's note `0x00` means.
- `sl2dbg reserve <n>` (debug build) keeps n more (or fewer) samples in the box's playback reserve, to find out why the audio can slip by one sample (bug catalogue entry 87).
- `make validate` and `make validate-together` say at the start if something, such as Internet Sharing, keeps the Mac from sleeping, and hwtest names it.
- `make hwtest`'s "IO buffer sizes" also shows how many samples the driver had too late to send at each size (debug build).
- On an older Mac whose USB controller is USB 2 only, the driver chooses a 6 ms input safety offset by itself, as the early input read doesn't work there. The round trip is then about 13.5 ms at a 64-frame buffer. Every other Mac keeps 1.5 ms.

### Changed
- `make package` first runs `make hosttests`: every test that needs no box (`mixtest`, `flashargstest`, `kittest`, `reporttest`, `faulttest`, `paneltest`, `controlpaneltest`), so no package is built from a tree that fails one. They took about a minute.
- `make hwtest` records its results under the names the four Rane drivers share, listed in `tools/hwtest-tests.txt`; `check-package.sh` (check 11) fails if hwtest records a name the list doesn't have. Results from before this change used these names:
  - "SL2Api, arm64" → "Api framework, arm64" (SL2Api in the detail)
  - "SL2Api, x86_64 (Rosetta)" → "Api framework, x86_64 (Rosetta)" (SL2Api in the detail)
  - "sample rate 44100 -> 48000 -> 44100" (or from 48000) → "sample rate" (the rates in the detail)
  - "glitch test, 30 s" → "glitch test, 30 s, no heartbeat"
  - "LINE/PHONO switch reported" → "input switches reported" (the CD/PHONO switch in the detail)
  - "thru and rate after the Mac sleeps" → "after the Mac sleeps"
  - "volume and mute survive a replug" → "settings survive a replug"
  - "check with the box unplugged" → "check while unplugged"
- `tools/hwtest.sh` has a device block, between two `# ====` rules at its top, as `tools/validate.sh` has: the SL 2's names, USB IDs, channel and deck counts, its CD/PHONO switch and the times its header gives, with hooks for a device's own tests. The tests and their results are unchanged.
- `tools/hwtest.sh`'s progress labels take their times from the device block (`T_RESTARTS` and the rest, with where each was measured), and say "(not yet timed)" where a key is empty.
- `make hwtest` tests every rate by itself: it sets each of the box's rates in turn and runs the tests that depend on the rate at each (restarts, stale audio at stream start, the glitch tests, IO buffer sizes, and in a debug build the capture packet sizes, the early capture read and the fault hooks), each result's detail starting with its rate, then puts back the rate it found. Its "the other sample rate" test is gone, and `make validate` no longer runs a second debug hwtest at the other rate.
- `make hwtest` streams the driver's log to a file for its whole run, synced to disk every second, and its checks read the driver's lines from there, so a crash can't take the last lines; under `make validate` it reads validate's stream instead of starting a second. The driver's log lines the checks look for are declared once, as `LOG_*` keys in hwtest's device block, which validate reads; one a driver doesn't log is reported "not checked".
- `make package` (check-package, check 5) fails on a script with a single quote in the word of a `${NAME:-word}` expansion (any of `-`, `=`, `?` and `+`, with or without the colon) outside a double-quoted part of it and outside a `$(...)` in it: macOS's bash 3.2 reads it as an opening quote, and the script can still parse, as something else.
- `make package` (check-package, check 17) fails on a tracked text file that cites a source or doc file by line number (`file.m:<n>`, `#L<n>`, "line <n>" with a file name, "(:<n>)"), which goes stale; `docs/OPEN-QUESTIONS.md` cites each place by a heading, catalogue entry, function, name or quoted phrase.
- `tools/hwtest.sh --help` prints what it tests and how, from its header.
- `make hwtest` checks the channels CoreAudio publishes for the box, 4 in and 4 out, and that a capture stream delivers 4 ("channels", with `devprobe` and `chrec`, as the SL 4's).
- `make hwtest` runs `tools/latency/stopstress.sh` itself, in a debug build, with or without the loopback cable ("stops under stress"); `make validate` no longer runs it as an extra check.
- A script that runs `sl2flash` or `sl2dump` for test first checks that no Rane device is attached (`tools/firmware/rane-attached.sh`, from the SL 3), and stops if it can't tell; `make flashargstest` tests the check against a stand-in `ioreg`.
- `make hwtest`, while the box is unplugged in the idle replug, checks that `sl2flash --check` finds no SL 2 ("check while unplugged"; SKIP with no firmware images installed), only when no Rane device is on USB, by `tools/firmware/rane-attached.sh`; `make hwtest` builds `sl2flash` for it.
- `make hwtest`, on a device without analogue thru (NDECKS_THRU=0), skips "thru held across a stream restart" and leaves thru out of the sleep and replug checks, so the Sixty-series can share it.
- `make hwtest` switches both decks to USB audio and back to analogue thru with `sl2panel usb` and `sl2panel thru`, the status following each way ("thru switching", from the SL 4).
- `make hwtest --loopback` streams with `sl2panel stream` as the test kit does, the looped-back deck's input carrying its quiet tone every second, and no input NaN ("input peaks", from the SL 4).
- The debug build's `DBG capture packet sizes` line also gives how many captured samples had a pad byte that wasn't 0, as the SL 4's does.
- `make hwtest --loopback` with a debug build checks that the box writes every capture sample's pad byte as 0, at each rate ("capture pad byte is 0", from the SL 4).
- `tools/hwtest.sh`'s body (all but its device block) is the same in the four Rane drivers: `tools/shared.txt` lists it, with the names its device block sets, and `tools/hwtest-tests.txt`, so `check-package.sh` (check 16) fails on a mismatch. Its header names when the steps at the box come in one line, "not yet timed on this model" where the device block has no times, and check 11 asks for that one line.
- `tools/latency/bin/startcheck` takes the output and input channels apart (`startcheck <device> <out-ch> <in-ch> [runs]`, the Sixty-series' form), and `make hwtest` gives it the loop's output and input; on the SL 2 they are the same channel.
- `make hwtest`, in step 1, checks that the box runs the firmware `sl2flash` would write ("firmware is the one the flasher would write": `sl2flash --check`, which only reads the box, has nothing to do; SKIP with no firmware images installed).
- `make hwtest` runs `tools/latency/ratechange-thru.sh` itself where the host sets the rate and the box has thru ("thru held across a rate change"); `make validate` no longer runs it as an extra check.
- `make hwtest`, where the box sets the rate (the SL 4's SAMPLE RATE switch) and has thru, holds a stream open across the rate change it asks for at the box, and the decks must stay on USB audio through it, with one thru restore after it ("thru held across a rate change", in the steps at the box; it adds no step). Where the host sets the rate it is as before; a fixed rate SKIPs it.
- `tools/latency/bin/chrec <device> <seconds> -` only holds a stream open: it counts the frames and keeps none, so its memory stays the same however long it runs.
- `make kittest` (`tools/kit/kittest.sh`, shared with the SL 3 and SL 4): the test kit's Serato step, the diagnostic's Serato list, and validate's Serato step and driver-log check, with stand-ins; it needs no box and opens no app.
- `docs/MAINTAINING.md`, for the maintainers of the four Rane drivers: how a change to a shared file gets into all four, box runs, and reviewing a pull request. A pull request template asks what changed, what it was tested on, and for `make validate`'s summary.
- `make package` (check-package, check 16) prints a NOTE, and passes, when a file the four drivers share was changed; it fails in the maintainers' strict mode (`git config rane.maintainer true`, or `make package STRICT=1`).
- `make validate`'s summary gives the home folder as `~`, so it can be pasted without the Mac's user name, and marks its lines about times as for the maintainers; the test report form takes the summary too.
- `CONTRIBUTING.md` starts with how to test the driver, asks a contributor to change this repository only, and no longer asks for signed commits. The flasher's read-only `sl2flash --check` may run with a box attached (`AGENTS.md`, "Safety first").
- The download has `tools/device.sh`, the SL 2's details (its names, USB IDs and the driver's files), which the test kit and the diagnostic read; `make validate` and `make hwtest` read the same file.
- `make package` also checks the package's list of files (`Installer/package/payload.txt`), its receipt, its pages and the version of the kext `Info.plist` Serato DJ Pro 2.5.5 looks for; its checks are now the same script in all four drivers.
- The driver's `Info.plist` names the two USB user clients it opens (`AudioServerPlugIn_IOKitUserClients`), as Apple's `AudioServerPlugIn.h` asks of a driver that opens one, because the process that hosts it is sandboxed. macOS 27.2.1 doesn't enforce this (measured), nor does macOS 26.3 (two other USB audio drivers work there without it); whether macOS 12 to 15 does isn't known, and nobody has reported a failure.
- `make validate-together WITH="<checkout> <checkout>"`, for the maintainers: the validation passes of several drivers at the same time, each on its own box, in one window with one administrator approval and one set of steps at the boxes (`docs/TEST-DESIGN.md`, "Several boxes at once"). It also opens each driver's test kit and reads what each box reports for its power supply. A `make validate` by itself is unchanged.
- `sl2flash` looks for the box before it reads the firmware images, so with no SL 2 attached it says "no SL 2 found" whether or not the images are installed; and the last line it prints is its whole verdict. `make flashstandintest` runs it against a stand-in box.
- The latency tools stop, saying so (exit status 3), if the device goes away or its sample rate changes while they measure; Ctrl-C ends a run early and keeps its results so far; `meters` can print a line per interval; and `chrec` is the same file in all four drivers.
- The debug build counts the playback packets that USB reports as failed: the result line at stream stop gives the count, and the first 8 in a stream are logged with their status and time. The release build is unchanged.
- `make hwtest`'s "stops under stress" fails if any of its 50 streams doesn't record, and its "thru held across a rate change" if the stream doesn't record to its end, or the driver's log doesn't show the stream restarted, both rate changes and one thru restore (from the SL 3). `tools/latency/stopstress.sh` and `tools/latency/ratechange-thru.sh` take the device's facts from `tools/device.sh`, and `tools/shared.txt` lists them, so a change to one reaches every driver.
- `make hwtest` keeps the whole output of a test that fails, beside its timings, and the reason it gives names the file. For a glitch it also gives the time, which half of `dptest.sh` it was in (idle or under load) and how many playback packets USB reported as failed, and keeps the samples around it. `tools/latency/bin/sinetest` gives each glitch with the Mac's time, and takes a file for those samples.
- `make hwtest` and `make validate` word the same result and the same prompt the same way on every driver: which side set a rate ("set on the Mac", "set on the box"), what the firmware check compared, the looped-back deck by its printed name, which other switch moved and to where, and each cable and switch by name in every prompt ("Plug the SL 2's USB cable back in."). The round trip is set beside the one measured before at the rate in use.
- `make validate` shows hwtest's counts as that step's result while the run goes, not the name of its timings file.
- `make validate-together` opens with when you're needed and for how long, with each box's cable in a table, and during the run says only what it is doing and when you're needed next. Where you're needed at the boxes, the Mac says so out loud, twice in a full run, through its own speakers if its sound goes to a Rane box; it no longer beeps at each prompt.
- `make validate-together`'s power supply step counts as tested only if the box's reading changes or you type y; Return leaves it out, and n at the start leaves it out on every box.
- `make validate`'s Serato step asks you only to open Serato DJ Pro 2.5.5 and quit it once its decks appear: nothing has to be played. In a joint run the test kit leaves out its quiet tone, as the loopback cable is in.
- `make hwtest`, `make validate` and `make validate-together` take the same options for running a part of a test: `--only-<section>` or `--no-<section>`, for debug, basics, audio, switches, sleep, replug, serato, kit, power and flash (`--help` lists them, from `tools/sections.sh`). Such a run says so in its verdict ("PASS, only serato and power (not a full validation)"), lists what wasn't asked for, asks only for the cables and the approval it needs, and doesn't install a package that is already installed. `make validate`'s Serato step is part of every run where the device has one, and `--serato` is gone.
- A plain PASS from `make hwtest`, `make validate` or `make validate-together` means everything ran. Otherwise the last line names each section that nobody did, or that somebody skipped ("PASS, but power wasn't done (not a full validation)"), still with exit status 0. Once a wait shows that nobody is at the box, the steps after it don't wait again.
- `make validate-together`'s power supply step asks for a 7.5 V power supply, as one fits all three SL boxes. It reads the box again after a stream, so a supply that the box reports late isn't taken for one being unplugged, and it says so if the reading comes and goes.
- `sl2panel` has the same commands as the other SL drivers' panels. `rate` shows or sets the sample rate (`sr` still works); `usb` and `thru` take one deck; `--help` lists everything; and `status` says whether the box's power supply is plugged in ("Ext. Power"). `rate`, `usb` and `thru` check that the box did it. Wrong usage exits with 2, no box or a refusal with 1, and a box that goes away with 3.
- The installer, README.txt and LEEME.txt say that an Intel Mac that had Rane's original driver loaded needs a restart. The last page reminds you to connect the SL 2's outputs to LINE inputs, and both text files say how to uninstall.
- The diagnostic covers the last 24 hours, not 30 minutes, and adds the USB hubs between the SL 2 and the Mac, the process that runs the driver, and that process's errors. It still keeps no names.
- The SL 2 Control Panel says so when a deck doesn't switch, instead of only moving the switch back; has one plain message for an SL 2 whose firmware isn't running; and no longer asks for no more than one USB hub.
- `make validate-together` says "That's everything from you, thank you. The rest runs by itself." when nobody is needed any more.
- The SL 2 Control Panel's level meters update 20 times a second, each one colour for its level, and are drawn without the rest of the window: with the panel open, it and its window took about three quarters of a core on an old Mac. The window is also drawn again only when something in it changes.
- The SL 2 Control Panel's note under the decks says when they switch: to USB as the first app starts playing, or for Serato as you left them, and back to thru when the last one stops.
- `make validate`'s Serato step and the test kit open Serato DJ Pro 2.5.5 themselves, and ask you to only if macOS doesn't. When both run together it opens once.
- The test kits of all three SL boxes ask the same about Serato DJ Pro 2.5.5: what the decks show when it opens, then whether any track plays cleanly for about a minute. A box can add its own question (`serato_more`).

### Fixed
- `make hwtest` with `SL_LOOP_CH` set to 2, 3 or 4 names that channel's sockets when it asks for the loopback cable (it always said Left Deck Out L to Left Deck In L). hwtest passes the loop to `restartcheck.sh` and `dptest.sh` as `SL_LOOP_OUT` and `SL_LOOP_IN`, which they also take alone; `SL_LOOP_CH` still sets both.
- `make hwtest`'s "thru switching" waits for the previous test's thru restore, and for every deck on thru, before it switches them to USB audio; that restore could land inside the test, which then passed even if `sl2panel usb` did nothing, or failed though it worked (found by the SL 4 and SL 3).
- `make package VERSION=x.y.z`, and `Installer/build-pkg.sh x.y.z` run by itself, give every part that version: the control panel app, and run by itself the driver, `sl2panel` and SL2Api too, kept the `VERSION` file's. `make package` (check-package, check 2) fails on a package whose parts disagree (reported by pepeleedj on the SL 3).
- `Uninstall.command` says it removes "the firmware image on this Mac" ("la imagen de firmware de este Mac"), not "the installed firmware", which could be read as the firmware in the SL 2. What it removes is the same.
- `make validate` fails when a step that had to run didn't, with the reason: the box missing or in its bootloader as hwtest starts, or a pre-check that stopped the run. Each was "not run" before, and the run could end in PASS without its tests. Only Serato, the test kit and the power supply can be "not run", and only while the box is there. `make validate-together` fails if a box it was given isn't tested.
- The check that the driver's transaction lists can't cross a memory page (`make check-txlists`, run by `make plugin` and `make hwtest`) fails if it can't read the driver, or if either of its two slices is missing; it passed with nothing checked. `make validate` fails if the installed driver fails it, and no longer counts that hwtest as "not run", which could end in PASS.
- `make hwtest`'s "sample rate" fails when the driver's rate can't be read; on a device with one fixed rate it passed, and with more it gave another reason (found by the Sixty-series).
- `make validate` reports a build or an install that fails as a FAIL with make's last line, not as a step "not run". With an older package still in `build/`, a failed package build could end in PASS, that older package tested; now nothing is installed. A failed debug install is no longer said to be the box not coming back.
- `sl2panel stream` shows a NaN at an input wherever it is in a buffer; an ordinary sample after it, in the buffer or on the pair's other channel, hid it, so `make hwtest`'s "input peaks" could pass with a NaN at an input. `make paneltest` checks it with no box (found by the SL 3).
- `make package` (check-package, check 2) names an Api framework that is missing from the package, instead of stopping there with no message (found by the SL 3).
- The installer's pages link to the right Instagram account, @pepeleedj.
- Uninstall.command also removes macOS's record that the package is installed.
- `tools/latency/bin/sinetest` stops if it can't read the device's sample rate. It assumed 44100 Hz, and would have reported glitches that weren't there.
- The driver streams on macOS 12 to 15 again: those don't have the USB call its timing came from, so every release since 1.3.0 gave no sound there. On those it finds the start of each USB frame from the older call (bug catalogue entry 89). Nothing changes on macOS 26 and later.
- An unexpected failure in a USB call no longer leaves the driver stuck until the audio system restarts: it is logged, the box is closed, and the next use opens it again (bug catalogue entry 90).
- The driver opens the SL 2 on Intel Macs, where it looked for the box's older USB entry; `sl2flash`, `sl2panel` and SL2Api look for the same entry as the driver (bug catalogue entry 91).
- The SL 2 Control Panel's "Sound Settings" link asks macOS 12 for its own Sound pane, which has another name there.
- `make hwtest`'s "no unknown reports from the box" passed without reading the system log: it gave `log show` arguments that it refuses. A log that can't be read is now a FAIL there, and the test kit, the diagnostic and `restartcheck.sh` say so instead of showing nothing.
- `make hwtest` on a device with no switches and no steps of its own no longer ends "but switches weren't done".
- `make validate-together` leaves the power supply step out on a device whose driver doesn't report one, instead of ending "but power wasn't done".
- On macOS 12 the audio no longer drops an IO cycle about every 46 ms: the driver gives macOS one time for each point of its timeline, and keeps to it (bug catalogue entry 92).
- Playback no longer stays silent after a long USB stall, for example as Serato DJ Pro opens (seen in use on an old Mac with macOS 12, and forced on macOS 27): the driver sent extra audio to make up for input missed before playback had restarted, and then everything apps played came too late (bug catalogue entry 93).
- On a Mac with a USB 2 controller, the input safety offset the driver chooses (6 ms) is the one macOS uses, also when the audio system starts with the SL 2 already plugged in, after an install or a restart; it could keep 1.5 ms then (bug catalogue entry 98).
- The check the driver makes 2 s after the SL 2 is plugged in, and 4 s after the Mac wakes, no longer puts back the decks it noted if the driver has set them itself meanwhile: Serato opening then would have had every deck on thru (bug catalogue entry 97).
- On a Mac with a USB 2 controller, the driver's count of input dropouts no longer grows by one with every stream's start, which isn't late input (bug catalogue entry 96).
- The audio no longer slips by one sample in the first seconds of a stream when another Rane box streams on the same USB bus: the SL 2 gets two samples more in reserve, which adds 0.04 ms of output latency (bug catalogue entry 87).
- Serato DJ Pro 2.5.5 opens each deck as it was left. Each came up as the opposite, THRU for INT or REL and the other way round, because the driver took the decks off thru while Serato was opening. How Serato left them is kept when the Mac restarts, too (issue #56, bug catalogue entry 94).
- A deck put on thru while an app plays stays on thru when the app's audio stops for less than a second, when another app starts, and when the sample rate changes. The driver sets the decks only when the first app starts to play and after the last has stopped (bug catalogue entry 95).
- Serato DJ Pro 2.5.5 gets its decks as it left them also when the SL 2 is plugged in with Serato already open.
- After a sample rate change, CoreAudio is told of the driver's new timeline once the audio has restarted on it, not just before.
- `make hwtest` passes "early capture read working" on an older Mac's USB 2 controller, where the driver says that it isn't possible and uses a longer input safety offset.
- The driver knows the SL 2's note `0x00` (firmware 2.00): the box's input wasn't collected for a moment. That is expected as audio starts and stops; in between, the driver logs it. `make hwtest`'s "no unknown reports from the box" no longer fails on it, and `sl2panel watch` names it.
- The SL 2 Control Panel looks as it does on later macOS on macOS 12, where its sections had no boxes, their headings crowded the rows and the thru switches were checkboxes.
- The SL 2 Control Panel marks the input safety offset that the driver chose for this Mac as the default: 6 ms on an older Mac's USB controller, where it marked 1.5 ms.

## [1.4.6] — 2026-12-09

### Added
- `tools/shared.txt` lists the files the four Rane drivers share (the shared texts and scripts, the Spanish wrappers, the language snippet, and validate's, the test kit's and the diagnostic's bodies outside their device blocks) with their md5s, and the names each device block must set; `make package` fails when one doesn't match (check-package's check 16).
- The community test kit, in the download: `Test-Kit.command` (in Spanish, `Español/Pruebas.command`) checks the driver on a tester's SL 2 (automatic checks, then a few short questions; how long it takes is not yet timed on this model) and writes one results zip to attach to an "SL 2 test report" issue, with the diagnostic in it; `Diagnostic-Capture.command` (English only) writes one plain-text diagnostic for a Bug report, also before installing. Neither keeps names, serial numbers or personal files, or writes to the box (`docs/COMMUNITY-TESTING.md`, `docs/OPEN-QUESTIONS.md`).
- `sl2panel watch [seconds]` shows the box's reports after a state dump, and `sl2panel stream [seconds] [left|right]` plays silence or a quiet tone through the driver, showing each input's level every second.
- `make validate` (`tools/validate.sh`): a whole validation pass in one terminal window, which asks for administrator approval once. It opens with the setup (the loopback cable and the CD/PHONO switch) and when you're needed, from a measured run's times, and waits for ENTER; then it checks the setup, from the switch the box reports and the level of a tone through the loopback, and says what to change until it's right. Its steps are lettered phases (`--- Phase M.`), each line with the time it started, and hwtest's are numbered steps on indented dividers (`  == Step N.`), so neither is taken for the other. It captures the driver's log itself, installs the debug build and then the release package, runs hwtest at both rates and the extra checks (`stopstress.sh`, `ratechange-thru.sh`), checks the installed package against its payload, ends with the steps at the box, and prints one summary to paste. hwtest also checks 1000 status reads after its two replugs, once the steps at the box are over (">>> That's all the steps at the box."), can run a device's own check while the box is unplugged, and says at its start when its steps at the box come (from measured times), with the time on each section's header.
- Every test run records how long it took, for the times the texts give (`docs/PHRASES.md`, section 2): `make validate` writes `timings.txt` in its run folder (each phase, the steps at the box, the Serato step, the whole run) and ends its summary with them against its device block, with the lines to paste where a time is not yet timed or off by more than a quarter (the steps at the box timed from the first change made there, not from the first prompt, and the whole run without the wait for someone to reach the box, which is shown apart); hwtest writes `hwtest-timings.txt` (each step, test and progress label, and the steps at the box), and its summary lists any test whose label says "(not yet timed)" with the seconds it took; the test kit's results hold `steps.txt` (each step's key, section, status and seconds, the Sixty-series kit's field names) and `timings.txt` (the whole run, the time at the box from the tester's first change to the last step, the first prompt's time and the wait between them, with the Sixty-series kit's names), and its summary a Time line; the diagnostic's report ends with its run time. `tools/timings.sh` reads a run folder, the Sixty-series kit's `results.json`, a tester's results or hwtest's timings and gives each time as the texts would, with its source, and what to change where a text's time is missing or off by more than a quarter.
- `make hwtest ARGS="--loopback"` checks the loopback's gain first (a tone through the cable, on the driver's meters: no cable, or the CD/PHONO switch on PHONO, fails it), and `tools/hwtest.sh --check-setup` checks only the setup, which `make validate` runs before it installs anything.
- `CONTRIBUTING.md`: how to set up, build, install a development build, read the log, test with and without a box, and send a pull request, shared with the other Rane drivers but for its per-device lines. `AGENTS.md` keeps the rules and what's known about the box, and `docs/PHRASES.md` the wording every text shares (`check-package.sh` check 15 fails on a retired phrase). The README points to it.
- `check-package.sh` parses every script in macOS's own `/bin/bash` 3.2 (check 5), whatever bash is first on the build Mac's PATH: a newer bash parses scripts a stock Mac can't run.

### Changed
- The download is one folder, `Rane-SL2-Installer`, English first: `README.txt` and the commands `Install`, `Uninstall`, `Control-Panel`, `Update-Firmware`, `Test-Kit` and `Diagnostic-Capture.command` at the top, and in `Español/` the Spanish instructions (`LEEME.txt`) and the Spanish commands (`Instalar`, `Desinstalar`, `Panel-de-Control`, `Actualizar-Firmware`, `Pruebas`), each of which runs its English twin in Spanish. Each set of instructions opens with which one to run. The commands speak the language of their folder, not the Mac's; the installer still follows the Mac's language. `check-package.sh` checks the layout exactly (check 14).
- `README.txt` and `Español/LEEME.txt` give the steps for when macOS blocks a command or the package ("IF MACOS BLOCKS IT", "SI MACOS LO BLOQUEA"): on macOS 15 and later, where right-click → Open no longer overrides it, "Open Anyway" in System Settings → Privacy & Security. The release notes give them too.

### Fixed
- The test kit's waits for a change (connecting the SL 2, Serato opening or quitting) took up to twice the time their prompts gave, because bash 3.2's `read` returns the same status when its second runs out as at the end of its input; they now count the seconds gone.
- `sl2panel` with no SL 2 on USB says "No SL 2 connected." without calling CoreAudio, so it never waits on a slow coreaudiod or adds to its load; the output and exit code are as before (from the SL 4's 46bb8fa).
- Playback: a channel whose data from a client isn't audio (not a number, or beyond +24 dBFS) is silenced for that IO buffer, before the volume and the meters, not clipped to a full-scale buzz; the driver logs one line at stream stop if it muted any. Serato DJ Pro 2.5.5, left running across a rate change, has sent such data (seen on the SL 4). `make mixtest` checks it on the host (from the SL 4's 625c48e).
- The install, uninstall and firmware commands, `README.txt`, `LEEME.txt` and the README say to approve it when macOS asks (with your Mac's password or Touch ID), not to type a password: with Touch ID set up for `sudo`, there is no password to type.
- The Terminal tools in `/usr/local/bin` (`sl2panel`, `sl2dump`, `sl2flash`) are signed in both slices: the x86_64 slice was unsigned (the linker signs only arm64), as in 1.4.5's package. `check-package.sh` now checks every binary's slices, macOS and signature (check 3).
- `Install.command` and `Uninstall.command` no longer stop at once, having done nothing, when run with no terminal type (`TERM` unset or `dumb`, as from `sudo` in a script or over `ssh`): their screen clear failed, and they stop on any error. Every command now carries on if the clear fails.
- Installing and uninstalling restart the Mac's audio with AirPlay's helper (`AirPlayXPCHelper`), which can otherwise keep it busy and the Mac slow, the keyboard and mouse included, until both are restarted.
- The Spanish instructions (`Español/LEEME.txt`) and the Spanish messages of the install, uninstall, control-panel and firmware commands are written with their accents, ñ, ¿ and ¡ ("contraseña", "versión", "¿Escribir ahora el firmware…?"), as the installer's Spanish pages already were.
- The download's commands run the test kit and the diagnostic with macOS's own `/bin/bash`, not the first bash on the Mac's PATH (Homebrew's bash 5 on some Macs, which runs what the checks never did), and their closing "Press ENTER" exits cleanly when there is no input (run from a script, or with input closed). `check-package.sh` checks both (check 13).

## [1.4.5] — 2026-12-04

### Changed
- The version is kept only in `VERSION`: `make install` stamps it into the installed driver's Info.plist, as the package and the control panel build already do, so a release changes only `VERSION` and the CHANGELOG.
- The installer's last page, `sl2panel thru` / `usb` and the driver's log name the decks by the box's labels, the Left Deck and the Right Deck, not "deck 1" and "deck 2", and say "analogue thru".
- The SL 2 Control Panel app runs on macOS 12 Monterey, as the driver does (it needed macOS 13). On macOS 12 its rows and window are laid out without the macOS 13 form style.
- The installer, its title, the Terminal commands (`Instalar-`, `Desinstalar-`, `Panel-Control-` and `Firmware-SL2.command`) and the instructions follow the Mac's language, in English or Spanish. `README-INSTRUCTIONS.txt` is the English instructions, beside `LEEME-INSTRUCCIONES.txt`; the file names stay as they are.
- `sl2flash` asks for a typed "yes" before it changes the box (`--yes` skips the question; Firmware-SL2.command asks its own), writes only Rane's known images and loads only Rane's bootstrap unless given `--force`, checks the SL 2's IDs in the image's header, says whether it is the box, the driver or the box's answer that is missing, and takes `--check` (`--dry-run` still works).
- `sl2flash` writes the box only when told to by name: `--update` writes the firmware, and with no action it prints its usage and does nothing. It takes exactly one action (`--update`, `--check` or `--backup-only`), and `--force` and `--yes` go only with an action that can change the box.
- Every buffer the driver and `sl2flash` hand to USB comes from IOUSBHost's `ioDataWithCapacity:`, as Apple recommends, instead of the heap: capture's per stream, the HID interface's for the connection. `make check-kernel-buffers` (run by `make plugin`) checks for heap IO buffers, as well as the transaction lists' alignment.
- At stream stop the driver logs one error line if any captured sample's pad byte wasn't 0, the property the early capture read relies on; none is expected.
- The hardware tests (`make hwtest`) start the rate tests from the box's own rate and stop for a box in its bootloader. They watch the driver's own host process for a crash, not only coreaudiod (`restartcheck.sh` too, which says "not run" with no box). The steps at the box come last, with no separate gate or list: the first step's own wait is the gate, the loopback cable can stay in, each prompt leads with its instruction, and a step nobody does is reported as skipped, not failed. The summary gives each failure's reason, what wasn't tested and why, and the test configuration.

### Fixed
- `sl2flash` doesn't write older firmware over a newer build of Rane's still in the EEPROM of a box in its bootloader (it wrote 1.10 over 2.00 without `--force`); a backup or dump that fails is removed, and the message says why (`sl2dump` too).
- The driver reads the decks' routing under the status lock in the settle check and when a box is unplugged (it could read it while a report was updating it).
- A second SL 2 attached in its bootloader no longer stops the working one from streaming, or its thru and rate being set when it connects.
- SL2Api no longer reports a firmware update or an alternate product ID as done when it does neither: the updates return 12 (not connected) and the alternate product ID 4 (not done). `sl2flash` updates the firmware.
- When a stream stops, the driver aborts its USB transfers a second time once its own work has finished, so a transfer queued in the moment the stream stopped is never left behind when the audio interfaces are released.
- The decks no longer pass thru for a few hundred ms when a client stops and restarts its stream (Serato DJ Pro 2.5.5 does at launch and after a replug): thru at a stop waits 1 s, and a stream starting in that time cancels it. After a replug, the decks' routing goes to the box as soon as it is open and its version is read, before its other status.

## [1.4.4] — 2026-12-03

**A stream could crash macOS.** A few seconds into a stream, the Mac could restart with a kernel panic in Apple's USB driver. The cause was where one of the driver's USB transfer lists happened to sit in memory: across a page boundary. Each build places the lists differently. In 1.4.0–1.4.3, the Apple silicon part of the driver was on the safe side, but the Intel part had a list on the side that crashes. 1.4.4 places every list so that none can cross a page, and the build checks it. Nothing in the setup needs to change: install 1.4.4 over the earlier version.

### Fixed
- No isochronous transaction list crosses a memory page: one that did could panic macOS in Apple's XHCI driver. Each list is a 256-byte block aligned to 256 bytes, which `make plugin` and `make hwtest` check (`tools/check-txlists.sh`).

## [1.4.3] — 2026-12-02

**On macOS 26 Tahoe or older?** The driver in 1.4.0, 1.4.1 and 1.4.2 only loaded on macOS 27 Golden Gate (and 1.3.0's only on macOS 26), so on an older macOS the SL 2 didn't appear at all. 1.4.3 works on macOS 12 Monterey and later.

### Changed
- `make hwtest` checks for stale audio at stream start at both rates (`startcheck`) and fails on a capture packet that isn't live audio; its load test now loads memory as well as the cores (`memload`, which reports the bandwidth it applied).

### Fixed
- The driver, SL2Api and the Terminal tools load on macOS 12 and later: in 1.4.0-1.4.2 they were built for the macOS they were built on and loaded only on macOS 27 (1.3.0: macOS 26). The installer refuses an older macOS, and its Welcome page names every supported version, Monterey (12) to Golden Gate (27).
- The installer removes Rane's own SL 2 driver if it is installed (its kext, System Settings pane, settings daemon and preferences), which kept its daemon running against this driver's SL2Api; and it sets the owner and mode of all three Terminal tools.
- `sl2flash --wait` finds a box plugged in during the wait, and doesn't load the bootstrap into a box in its bootloader when the driver isn't there; a box left on Rane's bootstrap is restarted instead of left without audio; a backup that didn't reach the disk is reported as failed, and nothing is written to the box (`sl2dump` too).
- No stale audio at stream start: the box sends the end of the previous stream's audio again when capture restarts; the driver discards a stream's first millisecond of capture, and ignores packets that aren't whole frames of a size the box uses, as Rane's driver does.

## [1.4.2] — 2026-11-17

### Added
- The SL 2 Control Panel offers "Update Firmware…" beside firmware older than 2.00, and "Restore Firmware…" for a box in bootloader mode. Both run `Firmware-SL2.command`, which the app now carries, in Terminal; it no longer needs a checkout or `make flash`.

### Changed
- `Firmware-SL2.command` installs firmware 2.00, the newest: it downloads Rane's SL 2 driver 2.0.1f2 from the Internet Archive (Rane no longer hosts it) and checks it against the original's SHA-256. The Scratch Live download (firmware 1.10) is the fallback when that fails, as before.

## [1.4.1] — 2026-11-17

### Changed
- The installer's pages are in English and Spanish (it shows the Mac's language), and the Welcome page shows the installer's own version (it said 1.0.0).

### Fixed
- After a replug mid-stream, a second unplug and replug before the app restarted its stream could put the decks back on thru (and Serato's decks in THRU) a second after the replug.
- The driver resets the box's USB configuration only when another driver really holds its HID interface, and logs why an open failed.
- A box that restarts (a firmware update) is reopened even if its new device is seen before the old one goes, instead of the driver staying on the old device and refusing to stream.
- The check after connecting and after a Mac wake no longer puts a deck back on thru that was put on USB on purpose (`sl2panel usb`, Rane's control panel) with nothing streaming.
- `sl2flash` refuses `--dry-run` with `--backup-only`, which loaded the bootstrap into a box in its bootloader.
- `make hwtest` takes the loopback channel from `SL_LOOP_CH` in every step.
- Hardening from the SL 3 driver's code review (none seen on an SL 2): playback can no longer be let back in after a stop and its buffers freed under it; a refused or failing HID read is retried instead of stopping commands or spinning; a reply arriving as its command times out can no longer reach the next command; the status is never read half-updated; a late StopIO from before an unplug no longer stops the stream started after the replug; a rate change while streaming sends the rate once.
- SL2Api no longer waits 2 s on each call while a box in its bootloader is attached.

## [1.4.0] — 2026-11-17

### Added
- `sl2panel` shows the USB link speed and the box's own sample rate (`Box Rate`); the control panel warns about a full-speed connection, shows firmware older than 2.00 in red, and greys out the input meters (with a link to Sound Settings) while nothing streams.
- `sl2flash` saves the whole EEPROM to `sl2-eeprom-backup-<date>.bin` before writing it, takes a blank Cypress FX2 for an SL 2 only with `--blank-fx2`, and `--backup-only` saves the EEPROM without writing anything.
- The firmware extractor reads Rane's 1.0.3f1 and 2.0.1f2 drivers (firmware 2.00) as well as 1.0.1f4, and checks every image against the known build's SHA-256.
- `make hwtest`: IO buffer sizes from 32 to 512 frames, the capture packet sizes (debug build), and a sleep/wake step.

### Fixed
- The chosen sample rate is kept across a coreaudiod restart.
- Thru and the sample rate are checked again 2 s after connecting and after the Mac wakes.
- After a replug while an app is streaming, the decks keep the routing they had (Serato no longer comes back with every deck in THRU); they go back on thru if no stream restarts within 5 s.
- Rane's firmware loader (bootstrap) is reported as boot mode, and the driver no longer streams from it or sends it thru and rate commands.
- A box that doesn't answer the version command no longer shows the previous box's version.
- After a macOS userspace reboot with the SL 2 attached, the box no longer stays unusable until it is replugged: macOS's HID driver can no longer take its command interface, and the driver recovers the box if it has.
- `sl2flash` no longer writes older firmware over newer (the Scratch Live driver's 1.10 over 2.00) unless given `--force`, and no longer reports a successful flash as failed ("does not answer through the driver").
- `tools/install-sl2.sh` installs the driver's `Info.plist` with the binary, so the control panel shows the installed driver's version.
- The driver's start-up log line shows its version instead of `<private>`.

## [1.3.0] — 2026-11-10

### Added
- **Ultra-low-latency audio engine (9.3 ms DVS round trip at 64 frames / 48 kHz):**
  - Deep-scheduled playback (`dp_write`): keeps 128 ms of USB isochronous OUT transfers queued ahead of time while CoreAudio's `WriteMix` writes audio directly into the already-queued transfer buffer shortly before hardware playback, immune to macOS USB completion delays (`docs/SL2-AUDIO-ENGINE.md`).
  - Early capture read (`cap_read_early`): CoreAudio's `ReadInput` reads captured 24-bit audio frames directly out of queued USB IN DMA buffers before the 8-microframe completion callback arrives, lowering the default input safety offset from 8 ms to **1.5 ms**.
  - Automatic early-read health check, input dropout counter, USB hub depth detection, and runtime `sl2i` (`sl2panel safety [ms]`) input safety offset adjustment.
- **SL 2 Control Panel (`SL 2 Control Panel.app`):** Native Universal (arm64 + x86_64) SwiftUI macOS application replacing Rane's legacy Intel-only System Settings preference pane, featuring live input/output peak level meters (`'sl2m'`), Deck 1/2 CD/Phono and Analog Thru controls, master output volume/mute, input safety offset selector, and connection/health diagnostics.
- **Native macOS Output Volume & Mute:** Master and per-channel output volume (`-64 dB` to `0 dB` following CoreAudio's standard curve with 5 ms click-free ramping) and mute controls in `SL2Device.driver`, controllable from the macOS menu bar, keyboard volume keys, and Audio MIDI Setup.
- **Hardware Test Suite (`make hwtest`):** Automated hardware verification script (`tools/hwtest.sh`) and latency/glitch measurement utilities (`tools/latency/`).
- **Repository Package Builder (`make package`):** Builds `RaneSL2-macOS-Universal.pkg` and `Rane-SL2-Installer-Mac-M1-M2-M3-M4.zip` 100% from source (`Installer/build-pkg.sh`) with zero proprietary Rane binaries.
- **Contributor & Architecture Documentation:** Added `AGENTS.md`, `CLAUDE.md`, and `docs/SL2-AUDIO-ENGINE.md`.

### Removed
- Removed Rane's proprietary `SL 2 Audio Control Panel.prefPane` from the installer package; the `postinstall` script removes any copy left by earlier installs.

### Fixed
- **Serato DJ Pro 2.5.5 compatibility with open-source `SL2Api.framework`:** Fixed `SL2_driver_timer`, `SL2_send_hidimsg`, `RH_get_firmware_version`, `RH_get_firmware_embedded_version`, `RH_get_all_controls`, and hot-plug startup wait so Serato DJ Pro 2.5.5 unlocks DVS (`ABS`/`REL`) and controls Thru reliably using the open-source `SL2Api`.
- **USB Hot-plug & Device Listing:** The CoreAudio HAL device is now published only while an SL 2 is physically connected on USB, and automatically switches decks to Analog Thru on connect/disconnect.
- **Sample-Rate Switching:** Routed sample-rate changes (44.1 kHz / 48 kHz) through CoreAudio's `RequestDeviceConfigurationChange` handshake.
- **Line / Phono Status:** Fixed reading of the hardware `LINE/PHONO` switch (`0x61`) so `sl2panel` and `SL 2 Control Panel.app` report the true switch state.

## [1.2.0] — 2026-11-05

### Added
- Over-USB EEPROM firmware reader (`sl2dump`) and firmware flasher (`sl2flash`), plus direct-EEPROM recovery toolkit (`tools/firmware/`) and complete command protocol documentation (`docs/SL2-COMMANDS.md`).
- USB bootloader mode detection (`bcdDevice 0x0000`) in `SL2Device.driver` and `sl2panel`.

### Fixed
- Fixed firmware version and serial number reporting in `SL2Device` and `sl2panel` using HID command `0x01`.

## [1.1.0] — 2026-11-02

### Fixed
- Fixed 24-bit 4-channel USB packet sizing (`PKT_MAX = 112`), removed SL3-only `0x37` periodic heartbeat on SL2, and fixed CoreAudio HAL stream format and zero-timestamp anchoring so audio passes cleanly in both directions.

## [1.0.0] — 2026-10-31

### Added
- Initial release of the Rane SL 2 macOS ARM User-Space CoreAudio Driver (`SL2Device.driver`), `SL2Api.framework` bridge for Serato DJ Pro 2.5.5, and `sl2panel` CLI.
