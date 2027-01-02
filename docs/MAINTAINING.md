# Maintaining the Rane drivers

For the maintainers of the four Rane drivers: how a change to something they share gets into all of them, how
box runs are done, and what to do with a contributor's pull request. **Contributors don't need any of this**:
`CONTRIBUTING.md` is complete without it. An AI agent follows this file only when the person it works for says
they're a maintainer of these drivers.

This file is the same, word for word, in all four repositories:
[SL 2](https://github.com/pepeleedj/Rane-SL2-Macos-ARM-Driver),
[SL 3](https://github.com/pepeleedj/Rane-SL3-Macos-ARM-Driver),
[SL 4](https://github.com/pepeleedj/Rane-SL4-macOS-ARM-Driver) and
[Sixty-series](https://github.com/ben-xo/Rane-SL2-SL3-SL4-Sixty-macOS-ARM-Driver).

Releases are in `docs/RELEASING.md`.

**Maintainers sign**: their own commits, the merges and the tags. Contributors don't have to.

## 1. Set up a maintainer's Mac

Once on each Mac:

```bash
git config --global rane.maintainer true
```

It turns on the strict mode of `make package`'s shared-file check (check-package, check 16), in every clone and
worktree on that Mac. The check's line then says `the shared files (strict)`.

| Mode | A shared file that isn't as `tools/shared.txt` lists it |
|---|---|
| contributor (the default) | a `NOTE`; `make package` passes |
| strict | `make package` fails |

`make package STRICT=1` asks for the strict mode whatever the setting, as a release does. `STRICT=0` shows what
a contributor sees.

## 2. What the drivers share

- **Listed files.** `tools/shared.txt` gives each one's md5, and is itself the same in all four. A file is shared
  whole, or all but its device block (the lines between its two `# ====` rules), or only for its language
  snippet, or, for a doc or a plist, all but its marked per-device lines (a line ending in `<!-- per-device: <what> -->`, a
  block between `<!-- per-device { -->` and `<!-- } -->`). The list also names what each device block must set.
- **`CONTRIBUTING.md`, `AGENTS.md` and `docs/RELEASING.md`** are listed files too, but for the lines marked
  per-device.
- **The engine**: its sections in `plugin/engine/` are listed files. The rest of the driver's source differs where the
  hardware does, and no check covers it.

**The SL 2's repository is the reference.** A change to anything shared lands there first, wherever the problem
was found.

## 3. Change a shared file

1. Make the change in the SL 2. In the same commit, put the file's new md5 in `tools/shared.txt`: the strict check's
   failure prints it.
2. Copy the file and `tools/shared.txt` to the SL 3, the SL 4 and the Sixty-series driver, in any order. Keep each one's own
   device block. Use the same commit message, and name the SL 2's commit.
3. If the list asks for a new name in the device block, set it in each driver, in the same commit.
4. The round is finished when `tools/shared.txt` is the same file in all four and `make package STRICT=1` passes in each.

Finish a round before starting the next. Several changes can share one.

**Keep the wording.** When a text moves, or two are merged, and it still says the same thing, keep the existing
wording. Reword only what is wrong, contradicts another text or no longer fits its place.

### Format the Swift

`make format` lays out every Swift file with swift-format. The settings are in `.swift-format`, each with its reason.
The C and Objective-C are laid out by hand, like the code around them.

- **A shared Swift file is formatted in the SL 2,** before its md5 goes in `tools/shared.txt`, and copied as it is.
- **Every Mac uses one version,** `WANT` in `tools/format.sh`: another can lay out the same code differently. On a Mac
  with another, `make format` changes nothing. To move to a new one, change `WANT` in the SL 2, run `make format`, and commit
  what it changes in the same commit, with nothing else in it; then finish the round.
- **A commit that only formats goes in `.git-blame-ignore-revs`,** each repository's own list, so that `git blame`
  looks past it. GitHub reads the list by itself; a clone does after
  `git config blame.ignoreRevsFile .git-blame-ignore-revs`.

## 4. When a contributor changed a shared file

Their pull request changes the file in one repository only, and their `make package` printed a `NOTE`. That's
how it should be: don't ask them for more.

1. Review and test it as usual. In the strict mode `make package` fails on it: expected, and the reminder for step 3.
   `STRICT=0` checks the rest.
2. Check that it leaves `tools/shared.txt` alone. If that changed too, both modes pass and nothing shows the
   difference. Restore it before merging.
3. Merge it, then run section 3 at once, starting from the merged file. Credit the contributor and link the pull
   request in the SL 2's commit. Until the round is finished, strict runs fail on that repository's `main`, and it can't be
   released.

If the change shouldn't go to the others as it is, say so in the review, and agree on a form that can.

## 5. Port a fix in the engine

A fix to engine code goes into every driver that has the same code:

- Port it as it is: the same names, structure, comments and commit split. Adapt only what the hardware needs.
- Name the commit it came from in the message.
- Add it to each driver's bug catalogue, saying what was measured on that driver's own box and what wasn't.
- Update the records of what's been ported: the SL 2's porting table (below) and the Sixty-series driver's
  `docs/UPSTREAM.md`.

Don't restructure one driver on its own. A refactor that isn't needed for a fix waits until it can be done in all four.

### Porting the SL 2's fixes to the SL 3 / SL 4

Entries refer to the bug catalogue in the SL 2's `docs/SL2-AUDIO-ENGINE.md`. The list covers the entries up to 108,
and 137 to 145, but not every one of them: check an entry that isn't here against the other drivers' code. A later entry that
concerns only some of the drivers says so.

- **Directly**: shared code or a shared HAL/USB pattern: 1 sample-rate handshake; 2 fixed timeline anchor; 4 clock
  tracking; 5, 31 reporting real latency (measure with `rtlat`); 15 bus time; 19, 20 capture gaps filled with
  silence; 21 ReadInput's write head; 22, 23 teardown on the USB queue and stream generations; 24, 25 failed opens
  and unplug while streaming; 26 opening at connect; 27 property buffer sizes; 28 the `sl2h` passthrough; 30 the
  zero-timestamp period; 35 device listed only while attached; 38 retry a refused first open; 39 the status frame
  count; 45 a stale version; 47 `%{public}s` in the log; 49 the rate kept across restarts; 50 the settle check after
  connect and wake; 53 the routing kept across a replug mid-stream; 57 interfaces not offered to other drivers, and
  the EP1 toggles reset (check whether the command interface is HID-class); 59 one fallback per replug; 60 reset
  only for a held interface; 61 close the device that went; 62 the settle check keeps a client's routing; 64
  `dp_stop` before `dp_release`; 66 HID read retries; 67 the reply hand-off under a lock; 68 the status under a
  lock; 69 clients counted by ID; 71 one status header; 72 a stream's first capture transfer discarded (check the
  FX2's SET_INTERFACE handler for the stale packets, and the kext's input copy for the packet sizes); 84 thru at a
  stop waits 1 s, and the routing goes first at connect (after the version, where a RAM-loaded bootstrap enumerates
  like the firmware); 85 playback data that isn't audio silenced in ProcessMix (the conversion follows each box's
  sample format: the SL 3 packs 24 bits); 87 two samples more in the box's playback reserve (check how much room
  each box's playback has); 88 unknown messages logged (each box's own notes and IDs); 89 the USB clock without
  `currentMicroframeWithTime:`; 90 no exception leaves a lock held; 91 `IOUSBHostDevice`, not `IOUSBDevice`; 92 one
  host time for each period boundary; 93 a gap in capture counted from the schedule's restart; 94 Serato's own decks
  (each box's thru notes, and its Api framework); 95 thru set by the first stream and the last only; 96 a stream's
  start not counted as a dropout; 97 the settle check leaves decks the driver set during it; 98 the device set up
  again after every open if the HAL read another input offset; 99 capture queued 256 deep on a USB 3 controller; 100
  playback queued 256 deep on a USB 3 controller; 101 a refusal during a stream's stop not logged; 102 256 deep on
  USB 2 too; 103 the time read inside `clk_zero`'s checked section; 104 the early read "not possible" from the open
  on USB 2; 105 the HID read's pipe checked before its buffer is read; 106 a failed store of Serato's decks logged
  and tried again; 107 an offset under the driver's own on USB 2 warned of; 108 an overdue frame start looked for
  again only after 2 ms; 137 a deck set by hand kept by every automatic path (`deck_manual`); 138 a call refused as
  the box is opened ends the open and undoes it (check the box's firmware accepts a halt clear on both HID endpoints);
  139 a refused streaming setting named in the log; 140 input that goes wrong counted by its cause (each box's capture
  loop calls `cap_fault_packet`, `cap_fault_filled` and `cap_fault_late`, and its ReadInput `cap_fault_short`); 141 a
  stream's start not counted as late input until playback has started; 142 on USB 2, input read from the packets the kernel has
  finished, by its count (each box's own check that a counted frame has arrived: its marks), and turned off if it's wrong
  there (`g_er_off`); 143 a stream starts from the first whole capture transfer after the one always discarded (each box's
  own `cap_packet_written`, and its `box_slot` in `tools/test-usb-faults.m`); 144 every USB buffer read and written through the
  driver's own mapping (`iobuf_map`; the size is a constant, the largest model's); 145 the first USB frame looked for while the number changes.

- **With the deep schedule** (late writes into queued transfers): 7, 9, 10, 11, 12, 13, 14, 16, 17, 18.

- **Check the device first** (the early capture read relies on the low byte of each sample being 0): 44.

- **SL 2 only, or check on the SL 3/SL 4 first**: 8 input safety value (measure); 29 the heartbeat (check the SL
  3/SL 4 firmware); 36 LINE/PHONO report (note `0x61`); 37 thru at connect (board input PC7); 46 Rane's bootstrap
  (each box's bootstrap answers its own version); 54, 55, 63, 78, 79 `sl2flash` (downgrades, `--backup-only`, the
  wait after `0x16`, the downgrade check for a box on the bootstrap with each box's own EEPROM hashes, a failed
  backup removed); 48 the link speed (`0x0a`); 32–34, 40–43, 81 SL2Api, `sl2panel` and the test tools (each device's
  API has its own signatures).

### Debug command numbers

A debug build's hooks, which the driver handles itself and never sends to the box (`tools/latency/`, each driver's `dbg`
tool). One list for the four drivers, so a number means the same on every box. A hook that only one box's driver has goes
under `0xF7`, with the next free number there, whichever driver has it. Arguments start at byte 5; two bytes are
big-endian. None above `0xFC`: `0xFD` to `0xFF` are a box's refusals in a reply.

| Number | Hook | Arguments |
|---|---|---|
| `0xF0` | `capdepth`: capture requests in flight | [5..6] n, 0 the driver's own |
| `0xF1` | `caplead`: how far ahead a stream's first capture request is | [5] frames, 0 the driver's own |
| `0xF2` | `cfgsafety`: a new input safety offset by a configuration change (not the Sixty-series) | [5] 1 or 0 |
| `0xF3` | `stall`: hold the USB queue, once | [5..6] ms |
| `0xF4` | `errpkts`: the next capture packets treated as damaged | [5] n |
| `0xF5` | `noearly`: the early capture read places nothing | [5] 1 or 0 |
| `0xF6` | `oldclock`: the USB clock from frame numbers | [5] 1 or 0 |
| `0xF7`, [5] = 1 | `hold` (SL 2): the next playback packets sent empty | [6] n |
| `0xF7`, [5] = 2 | `other` (SL 4): a pretend computer on the other USB port | [6] 1 or 0 |
| `0xF7`, [5] = 3 | `packet` (SL 4): a bridge packet from that computer | [6..63] the packet's first 58 bytes |
| `0xF8` | `reserve`: samples more or fewer in the box's playback reserve | [5] n, signed |
| `0xF9` | `lose`: the next capture request skips USB frames, once | [5..6] ms |
| `0xFA` | `fault`: close the box as after an exception in a USB call | none |
| `0xFB` | `relist`: set the device up again | none |
| `0xFC` | `playdepth`: playback transfers queued | [5..6] n, 0 the driver's own |

## 6. Box runs

- **One validation run per batch**, not one per change. `CONTRIBUTING.md`, section 6, says how to run it.
- **One run at a time on a Mac.** Every run installs a driver and restarts `coreaudiod`, so it disturbs a run on
  any other box connected to that Mac. To test several boxes in one sitting, run them together, with the one command
  that keeps them apart where they must be (`docs/TEST-DESIGN.md`, "Several boxes at once"):

  ```
  make validate-together WITH="<another driver's checkout> <another>"
  ```
  It tests this checkout's box and each of those, in that order; without `WITH`, this one alone, with the parts
  `make validate` doesn't have (the test kit, the power supply, the flashers' stand-in tests). First copy the shared
  files to each (section 3): it stops if their `tools/together.sh` or `tools/sections.sh` differs.

  It opens with when you're needed and for how long, and asks once for the cables and, if anything has to be
  installed, once for administrator approval. When you're needed at the boxes, the Mac says so out loud. At the end it
  opens each driver's test kit, which leaves out what needs the box on a mixer, reads what each box reports for a 7.5 V
  power supply (type n at the start if you don't have one), and runs the flashers' stand-in tests with every box
  unplugged.

  To run some sections only, give them in `ARGS`, such as `ARGS="--only-serato --only-power"`, or leave some out, such as
  `ARGS="--no-physical"` (`docs/TEST-DESIGN.md`, "Sections"). A plain PASS means everything ran; otherwise the verdict
  names what didn't, and whether that matters for a merge or a release is yours to judge.

  The results are in `build/together-<date>-<time>/`, and each run's own folder in its checkout.
- **The person at the box runs it**, in their own Terminal, from one message with every command in order. Nobody
  follows the output while it runs: read the results once, when they say it's finished.
- **Keep the run folder.** `build/` goes with the worktree and with `make clean`, so copy
  `build/validate-<date>-<time>/` somewhere lasting first.
- **Nothing writes to a box's firmware** unless it's a step in a run plan the maintainers have approved.
- **On another test Mac, test the package as distributed.** Install the package built here, copy the tools built
  here, and compare the installed files with the package by hash. Never rebuild there.

After a run:

- **Times.** The summary's Timings block ends with lines for `tools/validate.sh`'s device block when a time is off by more
  than a quarter or there is none. Paste them in, naming the run folder, and take the timing off `docs/TO-TEST.md`.
  hwtest's "For the maintainers, times measured in this run" does the same for its labels. A tester's kit results
  count too: `tools/timings.sh <results zip>` gives each time as the texts write it.
- **Facts.** Move what the run answered to "Answered" in `docs/OPEN-QUESTIONS.md`, and correct every text that
  still calls it open. Give the test configuration, never the person or the history of their box.

## 7. Review a pull request

- A contributor's commits needn't be signed: review them, and sign the merge.
- `VERSION` and the committed installers are unchanged: only a release changes them.
- If the contributor had no box, a maintainer runs the tests and adds the summary.
- A report or a test result from outside gets a reply, and its evidence goes into the docs.

## 8. AI agents working for a maintainer

- **Changes that copy another driver go ahead.** Bringing one driver into line with what another of the four
  already ships needs no yes: list it in the CHANGELOG and the release notes.
- **New behaviour needs a yes first:** driver behaviour none of the four has, and structural decisions (new shared
  files, new tools, a new layout). Put it before it's built: the problem, who has seen it, the evidence, what's
  lost without it, and how sure you are. A mention in an update isn't a question.
- **A yes covers the next steps to the same goal.** Ask again only when the next step is different in kind.
- **Copying the SL 2's shared text into `AGENTS.md` or `CONTRIBUTING.md` needs no new yes; new wording does.**
- **Copy, don't re-solve.** For anything meant for all four, one driver builds it (the SL 2 for shared files) and
  the others copy it, changing only device values; then compare the four. Device blocks hold only what really
  differs. PR descriptions and release notes take the same shape in all four.
- **The maintainer decides everything here, READMEs included.** Don't frame a change as someone else's to decide.
- **For now, one batch branch per driver** and one draft pull request to `main` per release. No pull request per
  change, and no split by topic.

## 9. Credit contributors and testers

`CREDITS.md` is one list, the same in all four drivers, and it is opt-out: the forms say so.

- **Add everyone when their pull request or test report comes in**, by GitHub name, with the driver and what they did, unless
  they asked not to be listed. A report sent through a form with a "Credit me" box goes by whether it was ticked.
- **Take a name out when its owner asks.**
- It's a shared file: change it as in section 3. The installer's last page takes the names from it when the package is
  built, and `make package` (check-package, check 24) fails if one is missing there.
- **In commit messages and pull requests, write the name without the @**: there, an @ notifies them.
