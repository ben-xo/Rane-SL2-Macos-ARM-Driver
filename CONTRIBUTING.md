# Contributing to the Rane SL 2 macOS driver <!-- per-device: driver name -->

How to test this driver, report a bug in it, or fix something in it. It is for anyone, human or AI agent.
Everything here is about this repository alone: you never need to open, know or change another one.

<!-- per-device { -->
| You want to | Do this | What you change |
|---|---|---|
| Test the driver | "Just testing", below | nothing |
| Report a bug | [Open an issue](https://github.com/pepeleedj/Rane-SL2-Macos-ARM-Driver/issues/new/choose) and attach what `Diagnostic-Capture.command`, in the download, writes | nothing |
| Fix or improve something | sections 1 to 11, then a pull request | this repository only |
<!-- } -->

**AI agents:** do what the person asked, and no more. Being asked to test or validate isn't being asked to edit,
commit or propose changes: run it and report the result.

The other documents:

- `README.md` is for users: what the driver does and how to install it.
- `AGENTS.md` holds the rules for the code and what we know about the box: safety, the box's facts, the
  platform lessons, the coding standards, and which tests each kind of change needs. Read it, and
  `docs/SL2-AUDIO-ENGINE.md`, before changing the driver. <!-- per-device: engine doc -->
- `docs/early-read.html` shows how the drivers use input before macOS reports it, in an interactive diagram.
  GitHub shows it as code, so download it and open it in a browser.
- `docs/TEST-DESIGN.md` is the design goals for every test that needs a box or a person at one.
- `docs/COMMUNITY-TESTING.md` is how owners test the driver with the test kit.
- `docs/TO-TEST.md` is what is still to be tested on a box, a plain list.
- `docs/MAINTAINING.md` and `docs/RELEASING.md` are for the maintainers. You don't need them to contribute.

**Before you run anything on a Mac with a box attached**, read `AGENTS.md`, "Safety first". In short:

- Never send the box's flash or enumeration commands, and never run `sl2flash` with a box attached, except <!-- per-device: flasher and dump tool names -->
  `sl2flash --check`, which only reads, unless a maintainer has asked for that step. <!-- per-device: flasher and dump tool names -->
- Installing a build, and `tools/restart-audio.sh`, restart `coreaudiod`: every audio device on the Mac stops
  for a moment.
- The hardware tests play clicks and a loud tone into the looped-back output, load every CPU core for about
  30 s, and ask you to sleep the Mac.

## Just testing

**The quick way** needs no tools: the test kit in the download (`docs/COMMUNITY-TESTING.md`).

**The full pass**, from a clone of this repository, needs Xcode's Command Line Tools (`xcode-select --install`),
the box connected, and the loopback that section 6 describes. Don't run it before a gig, and keep the levels low: <!-- per-device: box or mixer -->
it plays a loud tone, restarts the Mac's audio and asks you to sleep the Mac. <!-- per-device: box or mixer -->

1. If the driver isn't installed yet, run `Installer/Install.command`.
2. In your own Terminal window, run `make validate` and follow its prompts.
3. Send the summary: everything from `== validate summary` to the end. Put it in
   [an issue](https://github.com/pepeleedj/Rane-SL2-Macos-ARM-Driver/issues/new/choose) (SL 2 test report), or in the pull request <!-- per-device: the link and the form -->
   you're testing. <!-- per-device: the link and the form -->
4. The run leaves this checkout's driver installed. To go back to the release, see section 3.

That's all. SKIP is normal, and a time different from the expected one, or one the texts don't give yet, is for
the maintainers. Nothing in the result asks you to change a file here or anywhere else.

## 1. Set up

You need a Mac, Xcode's Command Line Tools, and shellcheck, which `make package` runs (with
[Homebrew](https://brew.sh)):

```bash
xcode-select --install
brew install shellcheck
```

Fork the repository and clone your fork. `gh` names your fork `origin` and this repository `upstream`:

<!-- per-device { -->
```bash
gh repo fork pepeleedj/Rane-SL2-Macos-ARM-Driver --clone
cd Rane-SL2-Macos-ARM-Driver
```
<!-- } -->

For anything that touches the box you also need an SL 2 and a released driver installed once (section 3). <!-- per-device: box -->

## 2. Build and test without a box

<!-- per-device { -->
```bash
make plugin DEBUG=1   # the debug driver (diagnostics and debug commands); also checks its kernel buffers
make                  # everything, release build: driver, SL2Api, sl2panel, sl2dump, sl2flash, the control panel app
make hosttests        # every test that needs no box, safe with one attached: the driver's code on stand-ins, the panels, the kit, sl2flash's arguments
make analyze          # the Clang static analyzer over the driver, SL2Api and the tools; any finding fails it
make package          # make hosttests, then the installer package and zip, into build/, then tools/check-package.sh
```
<!-- } -->

`make package` must end with `check-package: PASS`. With a Rane device attached the flasher's stand-in test doesn't run,
and the line says `PASS (not run: ...)`: unplug the box and run it again before you push. If what it names is check 23,
the Swift's layout, this Mac has another version of swift-format: leave that to the maintainers.
It checks the package, the download zip, the end-user scripts, hwtest's prompts and the CHANGELOG, and runs the
static analyzer (`make analyze`), shellcheck on every shell script, and the Swift's layout. Read that
line yourself: never pipe `make package` through `grep`, `tee` or `head` (`docs/TEST-DESIGN.md`, goal 13).

For a change to docs or comments only, the package check alone is enough, on a package already built: `AGENTS.md`,
"Fit the check to the change", has the command.

After a change to `tools/validate.sh`, `tools/validate-together.sh`, `tools/together.sh` or `tools/hwtest.sh`, the
maintainers also run `make togethertest WITH="<checkout>..."`, given another Rane driver's checkout or more:
`make validate-together`'s whole run on stand-ins, case by case, about 20 minutes. It ends with `test-together: PASS`.
You don't need to.

What `make package` builds stays in `build/`. Don't commit it, and don't copy it over the committed
installers: only a release does that.

## 3. Install a development build, and go back

`make install` replaces the binary inside the installed driver, so install a released driver first, once.
From a checkout of `main`, where the committed package is the latest release:

```bash
Installer/Install.command
```

Then, from your branch:

<!-- per-device { -->
```bash
make install DEBUG=1   # this checkout's debug driver; asks for administrator approval
make install           # this checkout's release driver
./sl2panel status      # "Driver Build" says release or DEBUG; "USB Connected" says YES with the box attached
```
<!-- } -->

Each install restarts `coreaudiod` and the processes that go stale with it (`AirPlayXPCHelper`, Control
Center, QuickLookUIService). Reopen Audio MIDI Setup if it was open. To try a built SL2Api with Serato DJ Pro <!-- per-device: the Api framework and the install script -->
2.5.5, `make api` and then `sudo tools/install-sl2.sh --api`; `sudo tools/install-sl2.sh --restore-api` puts <!-- per-device: the Api framework and the install script -->
the previous one back. <!-- per-device: the Api framework and the install script -->

To go back to the released driver, run `Installer/Uninstall.command`, then `Installer/Install.command` from `main`
again. Uninstall first: a release's installer can leave no driver on the Mac if a newer version is there. To remove
the driver completely, run `Installer/Uninstall.command` alone.

## 4. Read the driver's log

<!-- per-device { -->
```bash
tools/latency/logq.sh 10   # the last 10 minutes: the driver, coreaudiod's lines about the box, Audio MIDI Setup
log stream --level debug --predicate 'subsystem == "com.rane.sl2"'   # live
```
<!-- } -->

A release build logs only connects, disconnects, stream starts and stops,
rate changes, <!-- per-device: the rates -->
retries, refusals and errors. A debug build logs much more.

During a hardware run, stream the log to a file with a periodic sync, so a kernel panic can't take the last
seconds with it. `make validate` and `make hwtest` do this themselves (hwtest names its file when it starts and
again at the end). For anything else, in one terminal:

<!-- per-device { -->
```bash
script -q -F sl2.log /usr/bin/log stream --level debug --predicate 'subsystem == "com.rane.sl2"'
```
<!-- } -->

and in another:

```bash
while true; do sync; sleep 1; done
```

After a panic, read the panic report's process list (`processByPid`) as well as the backtrace.

## 5. If the Mac's audio gets stuck

If `coreaudiod` stays busy, audio apps hang, or the whole Mac turns slow after an install, restart
`coreaudiod` and `AirPlayXPCHelper` together. Restarting either alone may not clear it.

```bash
sudo tools/restart-audio.sh
```

## 6. Test with a box

Run every hardware test in your own Terminal window, so its prompts show as they come up.

**The loopback cable:** a stereo cable from Left Deck Out to Left Deck In, with the CD/PHONO switch on CD. Leave <!-- per-device: the loopback -->
it in: a loop through it is harmless. Most tests use one channel of it: for another, set `SL_LOOP_CH` (1 to 4). <!-- per-device: the loopback -->

**After each change**, install it and run the hardware tests:

```bash
make install DEBUG=1
make hwtest ARGS="--loopback"
```

The automatic tests come first. The steps at the box come last: the CD/PHONO switch, sleeping the Mac, and <!-- per-device: the steps at the box -->
unplugging and replugging the box twice, idle and mid-stream. The first step waits up to 900 s for you to <!-- per-device: the steps at the box -->
reach the box; a step nobody does is SKIP, not FAIL. `ARGS="--loopback --no-physical"` leaves the steps at the <!-- per-device: the steps at the box -->
box out. A release build skips the tests that need the debug build. <!-- per-device: the steps at the box -->
`tools/latency/README.md` has the details and the expected results.

**Once per batch of changes**, before a pull request is marked ready, run a whole validation pass:

```bash
make validate
```

Before it: the box attached and a released driver installed once (section 3). It starts by listing the setup
(the loopback, and the CD/PHONO switch on CD), <!-- per-device: the loopback and the switch -->
says when the steps at the box come and how long the run
takes, and waits for Return. It then asks for administrator approval once, checks the setup
(the CD/PHONO switch, then a tone through each side of the loopback), and: <!-- per-device: the loopback and the switch -->

- streams the driver's log to disk, with a periodic sync;
- builds and installs the debug build, and runs hwtest
  (which runs its rate-dependent tests at 44.1 and 48 kHz itself); <!-- per-device: the rates, and any extra checks -->
- builds this checkout's release package, installs it, measures the round trip, and runs hwtest with the steps
  at the box last;
- checks the driver's log, and prints one summary to paste into the pull request.

It leaves this checkout's release package installed. Everything goes to `build/validate-<date>-<time>/`.
It ends with `PASS` (exit 0), `FAIL` (1), or "not run" (2) when the box or the installed driver is missing.
If anything fails, it prints a command that puts the released driver back.

The Serato step comes last: Serato DJ Pro 2.5.5 opens by itself, and you quit it once its decks appear. <!-- per-device: the Serato step -->
`ARGS="--package <file>"` tests a given package instead of building one.

To run a part of it, use `--only-<section>` or `--no-<section>`, as often as needed but not both kinds together:
`ARGS="--only-audio"`, `ARGS="--no-sleep"`. `--no-physical` leaves out everything that needs you at the box. `make hwtest`
takes the same options for the sections it has, and `docs/TEST-DESIGN.md`, "Sections", lists them. A plain `PASS` means
everything ran; otherwise the last line names what didn't.

Its summary ends with a Timings block, for the maintainers: they update the times the texts give. Leave those
times alone, even where the summary shows a different one.

`AGENTS.md`, "Testing", says which further checks each kind of change needs: audio, connect and status,
clients, the flasher.

## 7. The test kit, and tests that need a person

Owners test with the download's `Test-Kit.command` (`docs/COMMUNITY-TESTING.md`). It is for testers, not a
gate. It only asks what `docs/OPEN-QUESTIONS.md` lists: a new question gets a row there first, then a kit step
if a tester can answer it safely.

`tools/kit/sl2kit.sh` and `tools/kit/sl2diag.sh` keep what is particular to this box in a device block <!-- per-device: the kit's files -->
between the `# ====` lines. The rest is shared (section 10). <!-- per-device: the kit's files -->

A test step that needs a person follows `docs/TEST-DESIGN.md`: automatic parts first, no separate gate, and
each prompt two lines, the instruction first:

<!-- per-device { -->
```text
>>> Flip the CD/PHONO switch to PHONO.
    (waits up to 900 s for the change; phys.switch.flip)
```
<!-- } -->

Name every control and socket by the text printed on the box. `make package` (check 11) checks hwtest's
prompts.

## 8. Commits

- **One bug per commit.** The message gives the symptom, the cause, how it was found and how to test for it
  again. The history is used to hunt regressions.
- Finish a branch locally (code, comments, build, a read of the whole diff) before pushing it.
- AI-assisted commits keep a `Co-Authored-By:` line, and no session links.
- Stage explicit paths, never `git add -A`.
- **CHANGELOG:** add a line under `## [Unreleased]`, in `### Added`, `### Changed` or `### Fixed`. Each entry is
  one line, never wrapped; `grep -n '^  [^ -]' CHANGELOG.md` must print nothing.
- A fix to the audio engine, connect and status handling or the client interfaces adds an entry to the bug
  catalogue in `docs/SL2-AUDIO-ENGINE.md`. <!-- per-device: engine doc -->
- Comments, code and docs follow `AGENTS.md`, "Coding standards".
- After changing a Swift file, run `make format`. If it says this Mac has another swift-format, leave it: the
  maintainers format it.
- Every .md file must read well as plain text, as people open them in a text editor too: lines wrapped, links as
  `[text][name]` with the addresses at the end of the file, no raw HTML in the text, and a table only where its
  cells are short, except the question tables in `docs/OPEN-QUESTIONS.md`, and `docs/UPSTREAM.md` in the
  Sixty-series driver. The per-device comments and the CHANGELOG's one-line entries stay as they are. It applies to
  the text you write or change: don't reformat a doc only for this.
- A reference from one file to another, in docs, comments and any other text in the repository, names the file
  and a marker in it that a search finds: a heading, a bug catalogue entry, a function or key name, or a quoted
  string. Never a line number (`file.m:<n>`, "line <n>", `#L<n>`): it goes stale when the file above it changes.
  Commit messages and pull request descriptions are history, and keep what they have. `make package` checks
  it (check-package, check 17).

## 9. Pull requests

Start each branch from an up-to-date `main`:

```bash
git fetch upstream
git switch -c fix/short-name upstream/main
```

Anyone can contribute: fork the repository on GitHub, push your branch to your fork, and open a pull request
in the usual way. The maintainer reviews and merges it.

<!-- per-device { -->
```bash
git push -u origin HEAD
gh pr create -R pepeleedj/Rane-SL2-Macos-ARM-Driver
```
<!-- } -->

- **Keep it focused.** A README restructure goes in a pull request of its own. Several small changes can
  share one branch and one validation run.
- **Leave `VERSION` and the committed installers alone.** The maintainer changes them in a release
  (`docs/RELEASING.md`).
- **The description says what was tested on hardware, on what, and what was not.** The pull request template asks
  for it. Paste `make validate`'s summary: it gives the test configuration (box, firmware, rate, USB port, hub <!-- per-device: box or mixer -->
  depth, build, macOS) and what wasn't tested. <!-- per-device: box or mixer -->
- **No box, or no time for a whole pass?** Open the pull request anyway and say so. A maintainer tests it before <!-- per-device: box or mixer -->
  it's merged. <!-- per-device: box or mixer -->
- **Once pushed, don't force-push.** Add follow-up commits. To take a newer `main`, merge it:
  `git fetch upstream && git merge upstream/main`.
- A pull request that depends on another is opened after it, so it has the higher number.
- To edit a description, start from the live one: a maintainer may have added to it on GitHub.

## 10. Shared files

Some files here are also used by the drivers for other Rane devices; `tools/shared.txt` lists them. If your fix
needs a change in one:

- change it here, like any other file, and leave `tools/shared.txt` as it is;
- mention it in the pull request. `make package` prints a `NOTE` naming the file, and still passes.

The maintainers carry it to the other drivers. Don't copy it there yourself, or check whether they have the same
problem: that's our job, for shared files and for the driver's own code alike.

## 11. What never goes in the repository

- Rane's firmware, binaries or disassembly, extracted images, and the flasher's backups. They stay in
  git-ignored or local folders.
- Anything from `build/`, and installers rebuilt outside a release.
- Local debug material.
- Personal details in test results. Results name the test configuration, not the person or the history of
  their box.

## 12. Maintaining and releases

Maintainers only: `docs/MAINTAINING.md` and `docs/RELEASING.md`.
