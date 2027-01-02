# Rules and lessons for the Rane SL 2 macOS driver <!-- per-device: driver name -->

Guidance for anyone changing this repository, human or AI agent. It records the coding standards the
code follows and the lessons that cost real time to learn, so that later work stays consistent with it.
How to set up, build, install, test and send a pull request is in `CONTRIBUTING.md`. The design and the bug
history are in `docs/SL2-AUDIO-ENGINE.md`; the box's command protocol is in `docs/SL2-COMMANDS.md`. Read <!-- per-device: engine and commands docs -->
both before changing the driver. `docs/FIRMWARE-HISTORY.md` is every firmware Rane released for this driver's
devices, which is best, the firmware updater, and how owners were offered it. `docs/MAINTAINING.md` applies only when the person
you're working for says they're a maintainer of these drivers. Otherwise work in this repository alone, and don't
copy changes to another one or suggest it.

**The rules in this file must be followed. If one is wrong or can't be followed, say so to the person you work for;
don't quietly ignore it.**

## What is here

<!-- per-device { -->
| Path | What it is |
|---|---|
| `CONTRIBUTING.md` | How to set up, build, install, test and send a pull request; shared with the other Rane drivers but for its per-device lines |
| `plugin/SL2Device.m` | The driver: a CoreAudio HAL plug-in (runs inside `coreaudiod`) that drives the box over IOUSBHost |
| `plugin/engine/` | The engine's sections that are the same in the four Rane drivers, each included by the driver at its place (`tools/shared.txt`) |
| `tools/SL2Api.m` | A replacement for Rane's `SL2Api.framework`, used by Serato DJ Pro 2.5.x and Rane's control panel |
| `tools/sl2panel.m` | Command-line status and control |
| `tools/controlpanel/` | The SL 2 Control Panel app (SwiftUI) |
| `tools/SL2Passthrough.{h,m}` | Shared client for the driver's HID passthrough (`sl2h`) |
| `tools/sl2dump.m`, `tools/firmware/` | EEPROM read-back, the firmware flasher, and the SOIC-clip recovery toolkit |
| `tools/latency/` | Loopback latency and glitch tests (`make latency`), with a README |
| `tools/kit/` | The community test kit and diagnostic, in the download for SL 2 owners (`docs/COMMUNITY-TESTING.md`, built from `docs/OPEN-QUESTIONS.md`) |
| `tools/hwtest.sh` | The hardware tests in one run (`make hwtest`) |
| `tools/validate.sh` | A whole validation pass in one run (`make validate`): builds, installs, hwtest at each rate, one summary |
| `tools/device.sh` | The device's facts, one name each (its log subsystem, tools, package), for the scripts that source it |
| `tools/facts.sh` | The facts the model table (`plugin/SL2Models.h`) holds, for the same scripts: the device's name, USB IDs, rates, channels, decks and switches. `make facts` writes it from the table; commit it with the table, as `make factstest` fails until it matches |
| `tools/mic.sh` | macOS's permission for the microphone, which it takes the box's inputs for: read, and asked for before a run's first stream, for hwtest, validate and the test kit |
| `tools/sl2apitest.c` | SL2Api checked as Serato DJ Pro 2.5.5 calls it (`make apitest`) |
| `tools/install-sl2.sh` | Installs a local build over an installed package and restarts what goes stale |
| `tools/shared.txt` | The files other Rane drivers use too. Change one like any other file and leave this list alone (`CONTRIBUTING.md`, section 10) |
| `docs/TO-TEST.md` | What is still to be tested on a box: the one place for it |
| `Installer/` | The package builder, its scripts and pages, and the end-user commands and instructions: English at the top, Spanish in `Installer/Español/`, each Spanish command a wrapper that runs its English twin with `UI_LANG=es` (`docs/LOCALISATION.md`; `check-package.sh` checks the copies of the language snippet and the download's layout) |

`make` builds everything; `make plugin` is the release driver and `make plugin DEBUG=1` adds the
diagnostics and debug commands.
<!-- } -->

## Safety first

<!-- per-device { -->
- **Some HID commands write the box's EEPROM or change how it enumerates** (marked ⚠ in
  `docs/SL2-COMMANDS.md`): `0x17` marks the firmware non-bootable, `0x02` writes EEPROM blocks, `0x16`
  marks it bootable and restarts the box, `0x1a` reconnects it under another product ID. Never send them
  to a working box to "see what happens". A box left after `0x17` without a `0x16` comes up in bootloader
  mode at its next power-up.
- **A wrong flash can brick the box beyond USB recovery.** The only proven recovery is reflashing the
  EEPROM directly with a SOIC-8 clip (`tools/firmware/RECOVERY.md`). Shorting the EEPROM's SDA line at
  power-on does not work; don't suggest it. `sl2flash` writes only when told to by name (`--update`;
  with no action it prints its usage and does nothing) and verifies the whole image before it sends
  `0x16`; keep those guarantees in any change to it.
- **A read-only flasher action (`--check`, with `--wait`) may run with a box attached or not.** Anything that
  can write (`--update`, `--force`), and `--backup-only`, which loads Rane's bootstrap into the RAM of a box in
  its bootloader, runs only as a step in an approved run plan, and never as a test on a working box. Scripts
  that exercise the flasher's other paths still source `tools/firmware/rane-attached.sh` and refuse while a box
  is attached.
<!-- } -->
- **Don't add gates the official software doesn't have.** The passthrough forwards these commands as
  Rane's driver does; protection belongs in documentation and in the tools, not in a driver-side filter.
- **Never commit Rane's firmware or binaries**: extracted images, disassembly, `SL2Api` binaries. They <!-- per-device: the Api framework -->
  stay in git-ignored or local directories.
- **A transaction list that crossed a memory page crashed macOS** inside Apple's XHCI driver (bug
  catalogue entry 82). The driver aligns its lists so none can cross one, and `make check-txlists` <!-- per-device: the catalogue entry -->
  enforces it. Keep that check passing. Hub depth isn't a known cause: test results record it, nothing
  more.
- **Identify a build without running it.** Use `strings`, `shasum`, `otool` or `git log`. A tool that talks to the
  box runs only as an intended step, with the arguments you mean, never to see its usage or which build it is.
  A flasher run that way once reached a box during a hardware freeze.
- **On a test Mac, start nothing that loads the Mac or streams audio unless the run plan says so,** and never run
  a tool with no arguments to see what it does. A load tool started like that kept running, unnoticed, through a
  test.

## Sources

What the docs rely on, besides Rane's binaries and firmware. A fact taken from one of these names it, with the
section or page.

<!-- per-device { -->
- Rane's last SL 2 driver, 2.0.1f2 (its `SL2Api.framework` and firmware 2.00):
  <https://web.archive.org/web/20170722091911/http://dj.rane.com/files/product-downloads/SL2-2.0.1f2.zip>
- Serato's Scratch Live downloads, which carry firmware 1.10: <https://serato.com/scratchlive/downloads/mac>
<!-- } -->
- Apple's IOUSBHost documentation: <https://developer.apple.com/documentation/iousbhost>, and the framework's
  headers in the macOS SDK.
- Apple's `CoreAudio/AudioServerPlugIn.h`, in the macOS SDK: the HAL plug-in interface and its rules.
- libASPL, a C++ library for AudioServerPlugIns, for how others read that header:
  <https://github.com/gavv/libASPL>

## Facts about the hardware

<!-- per-device { -->
Verify a behaviour on the hardware, or in the firmware or Rane's binaries, before relying on it. Much of
the starting code was carried over from the SL 3 driver and was wrong for the SL 2. Each fact below says where
it comes from; `docs/SL2-COMMANDS.md` has the detail.

- Isochronous endpoints are `0x06` OUT and `0x82` IN, 112-byte packets (7 frames × 4 channels × 4 bytes),
  not the SL 3's geometry. (Descriptors.)
- The firmware version comes from HID `0x01`; `bcdDevice` only says running firmware (`0x0100`) or
  bootloader (`0x0000`). The serial is the USB serial-number string. (Firmware, Rane's `SL2Api`; descriptors.)
- There is one CD/PHONO switch for both decks (named as printed on the box), reported as note `0x61`
  (on = phono); reports need `0x36` enabled. It is a physical switch, so software can only read it.
  (Firmware; confirmed by flipping it.)
- The box doesn't check the `0x37` heartbeat. `0x42` is not implemented (`0xFF` reply); `0xFF` means a
  rejected command. (Firmware's command tables.)
- Rane's own `SL2Api.framework` and control panel are the reference for what clients expect: match their
  function signatures and behaviour (taken from their disassembly), not what seems reasonable.
- **Thru is set automatically at two moments only:** the first stream to start takes the decks off thru, and
  1 s after the last stream stops they go back. Everything in between is the DJ's, and it's kept across brief
  interruptions. Don't add other automatic changes, and don't ask about it again (`docs/SL2-AUDIO-ENGINE.md`,
  "The decks' thru is set at two moments only"). A deck switched by itself mid-set cuts the sound or plays
  timecode to the room.
<!-- } -->

## Platform lessons (CoreAudio HAL and IOUSBHost)

The full list is in `docs/PLATFORM.md`. The ones that shape the design:

- **Real-time completion handling is not available from user space**, and USB completion delivery stalls
  for 5–30 ms regardless of priority. Never design so that audio depends on a completion arriving on
  time: playback keeps a deep schedule of queued transfers and writes audio into them late.
- **Clean up on the USB queue.** Teardown runs on the driver's serial queue (`dispatch_sync`), and work
  from a stopped stream checks the stream generation before touching anything. Release
  `ioDataWithCapacity:` buffers before the next stream claims the interface.
- **Respect the HAL's contracts**: clamp every property write to the caller's `inDataSize`; declare custom
  properties in `kAudioObjectPropertyCustomPropertyInfoList`; keep the zero-timestamp period at or above
  the documented minimum;
  change the sample rate through the configuration-change handshake; <!-- per-device: the rates -->
  send `PropertiesChanged` when the device list or owned objects change.
- **Report latency you have measured** with `tools/latency/rtlat`, not latency you have calculated.
- **The HAL reads safety offsets only at device setup**, so test changes to them after restarting
  `coreaudiod`.
- After `killall coreaudiod`, Control Center, QuickLookUIService and AirPlayXPCHelper keep stale state;
  `tools/install-sl2.sh` restarts them. Judge a change only after that. <!-- per-device: the install script -->
- **Memory handed to the kernel must not cross a page boundary.** That covers isochronous transaction
  lists, and anything the kernel wires or maps for a user client.
  - A transaction list that crossed a page crashed macOS in Apple's XHCI driver: three kernel panics in
    `AppleUSBXHCIIsochronousRequest::update`, bug catalogue entry 82. <!-- per-device: the catalogue entry -->
  - Where a static array or a heap block lands changes with every build, so this can't be left to luck.
    The driver puts each list in a 256-byte block aligned to 256 (`TxList`), with `_Static_assert`s.
  - `make check-txlists` (run by `make plugin`, through `make check-kernel-buffers`, and by `make
    hwtest`) checks every architecture slice: the x86_64 slice has 4 KiB pages, the arm64 slice 16 KiB.
  - **Every IO buffer comes from IOUSBHost's `ioDataWithCapacity:`**, never the heap or the stack. That
    covers isochronous data, interrupt IN and OUT, and control requests. Apple recommends it: kernel
    memory the controller uses without bouncing.
    - Allocate each buffer on the interface it's used with, and release it with that interface's
      pipes: capture and playback per stream, HID for the connection.
    - A buffer the IO thread reads is released only once that thread is out of it (`cap_release`
      waits for the early reader).
    - `make check-kernel-buffers` fails if `plugin/` or `tools/firmware/` makes an `NSMutableData`
      itself.
    - Read and write it only through `iobuf_map`'s mapping (`plugin/engine/io-buffer.inc.m`), never
      its `bytes` or `mutableBytes`: on macOS 12 to 14 those point at nothing once the box has gone,
      and touching them crashes the driver. Undo it with `iobuf_unmap` once nobody can be using it.

## Coding standards

**Structure**
- Group code by subsystem with a prefix: `clk_` (timeline clock), `cap_` (capture), `dp_` (playback deep
  schedule), `usb_`, `hid_`, `dbg_`. Globals start with `g_`.
- Name protocol values: `SL2_CMD_*`, `SL2_NOTE_*`, `HID_REPORT_LEN` and friends, each with a comment <!-- per-device: the code prefix -->
  giving the request and reply layout. No bare command numbers in code.
- Debug-only code goes behind `ENGINE_DEBUG` (`DBG_LOG`, `DBG_DO`, the `dbg_` block). The release build must
  stay quiet: log connect, disconnect, stream start and stop,
  rate changes, <!-- per-device: the rates -->
  retries, refusals and errors, nothing per-cycle. The release build refuses debug commands (`0xF0` and above).
- Code that is replaced is removed from the tip in its own commit, so it stays findable in history. Don't
  leave dead paths or switches for old behaviour in the tip.
- Shared helpers live in one place (`SL2Passthrough`, `tools/latency/common.h`); don't copy them. <!-- per-device: the passthrough -->
- **When you see multiple variations on one idea:** assess whether the differences are essential or just drift, present
  the findings, ask for the common code path for the idea to be implemented, and hook in the essential differences.
- **Work toward the best available firmware:** "Build the drivers and control panels to work toward the best
  available firmware. The desired action is not to accommodate firmware bugs in older firmware, but rather to push
  the user to update the firmware to the best available. That's why the control panels highlight when you are not
  using the best available firmware, and present you with the upgrade option." (Ben)

**Comments**
- Describe what the code does now and why. No code archaeology: not "the original code used…", "used to",
  "an early version…". Where a contrast helps, use a neutral cross-reference
  ("c.f. the SL 3, whose samples are packed in 3 bytes"). <!-- per-device: another box's example -->
  Commit messages are where the history goes.
- Write for a first-time reader who wasn't part of the debugging: no "your box", no references to our own
  failed experiments, standard terms ("bootloader mode", "EP1 interrupt").
- In any function that reads as a procedure, put a one-line comment before each step saying what the next
  lines do. Lookup tables (the property switch statements) get one separator per section, not per case.
- Keep comments and docs true when the code changes; a stale comment is a bug.
- **Everything has a reason you can explain**: every setting, idiom, constant and configuration line. If you
  don't know why something is there, find out (Apple's headers and docs, a measurement, the bug catalogue, the
  git log) before adding, copying or keeping it, and write the reason down. "Another driver has it" explains a
  copy, not the thing.
- **Before you remove or change a guard, a delay or a correction, find out why it's there**: its bug catalogue
  entry and the commit that added it. It may be the fix for an older bug.

**Docs**
- `docs/SL2-AUDIO-ENGINE.md` is the design record. A fix to the audio engine, connect/status handling or <!-- per-device: engine doc -->
  the client interfaces adds an entry to its bug catalogue (symptom → cause → fix → test).
- When moving content between documents, move it verbatim and check nothing was lost.
- **Every .md file must read well as plain text,** as people open them in a text editor too: lines wrapped, links as
  `[text][name]` with the addresses at the end of the file, no raw HTML in the text, and a table only where its
  cells are short, except the question tables in `docs/OPEN-QUESTIONS.md`, and `docs/UPSTREAM.md` in the
  Sixty-series driver. The per-device comments and the CHANGELOG's one-line entries stay as they are. It applies to
  text as it's written or changed: don't reformat a doc only for this.
- A reference to another file, in a doc or a comment, names the file and a marker in it that a search finds (a
  heading, a bug catalogue entry, a function or key name, a quoted string), never a line number, which goes
  stale. Commit messages and pull request descriptions keep theirs. `make package` checks it (check 17).
- Each CHANGELOG entry is one line, never hard-wrapped, including one ported from another driver;
  sub-bullets are one line each too. `grep -n '^  [^ -]' CHANGELOG.md` must print nothing.
- **No testing status outside the to-test list.** Don't write how far something has been tested, or that it
  hasn't been, in READMEs, main docs, this file, source comments, installer texts, the test kit, test
  instructions, tools' output or the Control Panels. What still needs a test on hardware is one line in
  `docs/TO-TEST.md`, under its device. Such lines go stale fast, and read as low confidence in work we're
  confident in. `docs/PHRASES.md` retires the usual phrasings, and `make package` checks them (check 15).
- **Evidence tags are for developers.** `[read]`, `[measured]` and `[inferred]` stay in technical docs where no
  test has confirmed a fact. They never go in end-user text: README.md, installer
  pages, kit prompts, the Control Panels (check 18). State the advice plainly there.
- **Apps show the device, not the project.** The Control Panels and tools show the box's state and settings;
  what has been tested where belongs in the docs.
- **Change wording only where it matters to a reader:** it's wrong, misleading, missing, or tells owners
  different things. Not case, spacing or a synonym ("CD/PHONO" against "CD / Phono"). Immaterial edits cost
  review time and bring nothing.
- **Wording follows the box.** "Both decks" on the SL 2, "every deck" on the others; aligned texts may differ
  there.
- **Name a macOS version by name and number in anything owners read** (READMEs, the installer, the test kit, the
  Control Panels, testing guides, posts): "macOS Golden Gate (27)", never a bare "macOS 27". Developer docs and
  comments may use the number alone. For one newer than you know, ask.
- **Settings locations read the same on every macOS:** "System Settings → Sound" ("Ajustes del Sistema →
  Sonido"); the Control Panel's link is "Sound Settings". Never special-case older macOS: "Preferences" and
  "Settings" mean the same, and nobody is confused.
- **Delete a doc once its job is done**, such as a past release's notes or a finished plan, rather than keep it
  beside the CHANGELOG and `docs/RELEASING.md`. A stale doc misleads by being there.
- **Every code block names its type, and the right one** (`bash` for commands, `text` for output).
- **A fact a maintainer gives with its source goes in with that source.** Don't drop it as unverified.

**Tools**
- Test scripts print a clear PASS or FAIL. Match log lines on text that can't also appear in a counter
  line.
- Tools that only read the box go through the driver's passthrough, so they work while the driver runs.

## Rules shared by the four drivers

1. **No past values in docs either, not only in comments.** Don't write "was 8 ms" or "before X" in docs.
   State the current value and why. History belongs only where a document's purpose is history: the engine
   doc's results table and bug catalogue, commit messages, PR bodies.
2. **Mark every fact as read, measured or inferred.** Read means taken from code, firmware or Rane's
   binaries. Measured means tested on a box; name which box configuration and build.
3. **Results name the test configuration, not the box.** Give firmware, USB port, rate, Mac and build. Leave
   out the condition or history of a particular unit (damage, teardown, why a port wasn't used).
4. **Serato after 2.5.5 is not supported for DVS:** that's the official stance. Don't claim or list Serato 4.x/5.x
   support or testing. Client testing is "Serato DJ Pro 2.5.5, which loads `SL2Api`". <!-- per-device: the Api framework -->
5. **Don't cite related projects the repo doesn't link to,** such as another platform's driver, in docs,
   comments, commits or PRs. Never name a private project, or say what it does. A change one asked for is
   "reported by a client".
6. **Draft PRs, which the maintainer marks ready.** Stacked PRs are numbered higher than the PRs they depend on.
   Before the first push of each batch of work to a PR, check it's still a draft (`gh pr view <n> --json isDraft`):
   the maintainer may have marked it ready or be about to merge it, so say so before pushing to one that isn't.
7. **Before editing a PR description, fetch the live body and edit that.** Maintainers add screenshots on
   GitHub. Bodies edited on the web come back with CRLF line endings, so keep them, and diff to check that
   only your lines changed.
8. **A branch starts from an up-to-date main.**
9. **Prose spells the model with a space: "SL 2", "SL 3", "SL 4".** Identifiers keep `SL2`, `SL3`, `SL4`.
10. **Static analysis comes before asking for physical tests:** code, firmware, Rane's binaries. Ask for a
    tester's time only for what can't be settled that way.
11. **A driver behaviour change needs the analysis first:** recoverability, which stage causes the problem,
    what the official driver does, platform guidance, what the firmware intends.
12. **Tests with physical steps run in the person's own Terminal,** from one message with every command in
    order. The run asks for its own setup and for administrator approval once.
13. **Know what a command does to other audio devices before running it.**
    - `tools/install-sl2.sh`, `make install`, `restart-audio.sh` and the package restart `coreaudiod`, which <!-- per-device: the install script -->
      stops every audio device on the Mac.
    - `dptest.sh` (and so `make hwtest ARGS="--loopback"`) loads every CPU core for about 30 s.
    - hwtest's physical steps include sleeping the Mac.
    - `make lifecycle` asks for each attached box's USB cable to be unplugged and plugged in again while streams run, and
      its listen step restarts `coreaudiod` (`restart-audio.sh`, with administrator approval).

## Commits and pull requests

`CONTRIBUTING.md`, sections 8 and 9. Also:

- **A change does what it's for, and nothing else.** A performance fix doesn't change how something looks or
  behaves; a request to move a section doesn't restyle it. Ask before any visible change nobody asked for.
- **A change to a process updates `CONTRIBUTING.md` or `docs/RELEASING.md` in the same commit.** This file and
  private notes don't count: contributors read the human docs.

## Testing

How to install a build, read the driver's log and run a validation pass: `CONTRIBUTING.md`, sections 3, 4
and 6.

Write test results as N PASS, M FAIL (and SKIP if any), per build where there are two; never x/y unless it means x of
y passed.

Which tests each kind of change needs:

- Every hardware test (`hwtest`, the latency tools, a validation run) follows the design goals in
  `docs/TEST-DESIGN.md`, the same in all four drivers: one command in one window, automatic parts first,
  physical steps last with no separate gate, prompts that lead with the instruction, SKIP for a step nobody
  does, and one summary to paste.
- Build both `make plugin` and `make plugin DEBUG=1`; build every tool you touched.
<!-- per-device { -->
- Flasher changes: `make flashargstest` (sl2flash's argument rules, on a build that stops after parsing
  them: it reads no image and touches no device, so it's safe with a box attached), and `make flashstandintest`
  (every way out of sl2flash on a stand-in box; it runs the writing paths, so it refuses while a Rane device is
  attached).
- The community test kit (`tools/kit/`) is for testers, not a gate. It asks only the auto and guided rows of
  `docs/OPEN-QUESTIONS.md`, never writes firmware or names a firmware tool (check-package's check 6), and
  each step names its question IDs. A new question takes a row there first, then a kit step if a tester can
  answer it safely. Its shared parts are the same in every SL driver's kit; the SL 2's own steps are in each
  script's device block.
- Audio changes: a stereo loopback cable from Left Deck Out to Left Deck In, with the CD/PHONO switch on
  CD (PHONO's preamp clips the test tones). Then `tools/latency/dptest.sh` and
  `tools/latency/restartcheck.sh`, both PASS, and `rtlat` if latency could have changed. Use the debug
  hooks (`sl2dbg stall`, `sl2dbg errpkts`) to reproduce stalls and errors instead of waiting for them.
- Connect and status changes: unplug and replug while idle and while streaming; check Audio MIDI Setup
  and `sl2panel`.
- Client changes: `sl2apitest` (both slices: `arch -x86_64 ./sl2apitest` is the one Serato loads), and
  Serato DJ Pro 2.5.5, which loads `SL2Api`, where possible.
<!-- } -->
- **Ask for a box run only when it proves something, and say what:** what changed since the last passing run,
  and what this run shows. Don't test again what a change can't affect, and don't test a build nobody is
  shipping. Go as far as you can without a box first; the maintainer runs one sitting across the devices.
- **Fit the check to the change.** Docs and comments only: no box run and no `make package`, just the package
  check, whose text checks guard them, on a package already built:
  `tools/check-package.sh build/RaneSL2-macOS-Universal.pkg`. <!-- per-device: the package -->
  With no package in `build/`, or after a change to `README.md`, which the download has a copy of, build one first
  with `Installer/build-pkg.sh`, which runs no tests. Code, scripts, the Makefile, installer texts: the builds and
  `make package` too, and a box run once per batch. Before a batch is marked ready, and at a release: everything.
- **Don't watch a run.** Once the person has the command, don't follow its output or logs or relay what
  happens; read the results once, when they say it's finished. Only where watching is what's being tested.
  Live relays cost tokens and attention and add nothing.
- **The run asks for its own setup.** If it needs a cable or a switch set, its opening prompt asks for it, so
  the message to the person is the command alone.
<!-- per-device { -->
- **A loopback run has nothing else on the box's audio:** no mixer, speakers, listening or timecode in its steps.
  Anything that needs listening is a separate run at the DJ booth, with the loopback out. The loopback is a
  stereo pair, named by its decks ("Left Deck Out to Left Deck In").
<!-- } -->
- **Prompts don't explain what's obvious.** Name a labelled control as printed and stop: no location, no "the
  pair of sockets marked 1", nothing about what a step doesn't need. Say where only when the label is ambiguous.
  Don't add a line to guard against a one-off slip. Testers are DJs.
- **Detect a step rather than ask for Return** wherever the tool can see it happen: a switch report, a USB
  change, a MIDI message.
- **Testers never get Terminal commands.** What a report lacks is built into the kit, the diagnostic or the
  driver's log and released, and the tester runs the same steps again. Every path through the kit leaves one file
  to attach, and says so.
- **Checks of the box go in hwtest.** validate owns the builds, installs, Serato, the log check and the summary.
- **An unrecognised message from the box is a FAIL.** That's how we learn what we've missed.
- **Don't loosen a test to make it pass.** A known failure stays a FAIL, with its reason, until it's fixed.
- **Every automatic test has a time limit.** A hang is a FAIL with its reason, never a stalled run.
- **A stand-in run fakes every tool that reaches the system**, so nothing touches the real `coreaudiod` or a box:
  grep the scripts under test for absolute tool paths and point each at a stand-in.
- **Keep what's needed later out of temporary folders.** Run folders, test builds, restore packages and research
  (scripts, notes, listings, dead ends, how to reproduce) go in a lasting, git-ignored place, never `/tmp` or a
  session scratchpad: a kernel panic wipes them.
- **Report only what ran.** "Passes", "merges cleanly" and "tested" come from a check that completed and whose
  output you read. A refused, timed-out or unread check gives no result. A run whose output shows a FAIL hasn't
  passed.

## Working with the person you work for (AI agents)

- **Look before you ask.** Search the docs, the bug catalogues and the git log for an earlier answer; what
  another of the four drivers already does is an answer. Settled questions stay settled.
- **Ask questions that stand alone.** Say what it's about in plain words, the options, what each changes, what's
  lost without it, and what you recommend; never a bare label ("D5", "the plan's questions"). Keep one list of
  open questions, add to it, and don't ask again what's been answered.
- **Answer the question asked, first.** If you don't know, say so and find out. Reason it through before
  recommending, and don't press for a change you can't explain.
- **A yes covers the next steps to the same goal.** Ask again only when the next step is different in kind.
- **Bring only what the person must decide or do.** Otherwise one line; no running commentary, no re-summary.
- **Give links for review:** a draft PR, a comment or a file on GitHub, which reads on a phone.
- **Keep commands simple:** one plain command per call. Put multi-step work in a script file, so nobody is asked
  to approve a command they can't read.
- **Work in your own git worktree**, under `.claude/worktrees/`, never in the person's checkout. Remove it once
  its branch is merged and its results are kept.
- **Copying the SL 2's shared text into `AGENTS.md` or `CONTRIBUTING.md` needs no new yes; new wording does.**
