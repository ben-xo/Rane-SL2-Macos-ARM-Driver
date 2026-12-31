<!-- per-device { -->
# Testing the SL 2 driver: how you can help

If you have an SL 2, the test kit in the download checks the driver on yours and asks you a few short
questions. You send back one zip file. Every answer settles a question in `docs/OPEN-QUESTIONS.md`;
`docs/TO-TEST.md` lists what is still to be tested on a box.
<!-- } -->

**Never test before a gig.** Keep the mixer's master, booth and headphone levels low. The kit plays quiet
tones.

## 1. What we want to find out, and why

<!-- per-device { -->
| We want to know | Why it matters | Who can answer |
|---|---|---|
| Does it work on your Mac, your macOS and your USB ports and hubs? | Every setup adds one the driver is known to work on | everyone |
| Does audio come out of the SL 2? | The basics, on a box other than ours | everyone |
| What does your SL 2 report for its input PC7 (note `0x60`)? | It decides whether the decks power up on thru, and on one SL 2 it's on only with the power supply plugged in | everyone (automatic) |
| Does every box send its audio in the same format? | The driver reads capture early, relying on it | everyone (automatic) |
| Which firmware does your SL 2 run? | The driver is built for 2.00, Rane's last; on an older one the SL 2 Control Panel offers the update | everyone (automatic) |
| What do Serato DJ Pro 2.5.5's decks show when it opens: REL or THRU? | They should open as you left them (bug catalogue entry 94): this confirms it on more Macs | Serato DJ Pro 2.5.5 users |
| Does it work on your Intel Mac? | Every Intel Mac and macOS version tested shortens `docs/TO-TEST.md`'s list | Intel Mac owners |

What we don't ask of testers, and why:
- **A USB 1.1 hub.** Few people have one; the driver should say the SL 2 has no audio on it.
- **Firmware updates, or a box in its bootloader.** The kit never writes to the SL 2, never runs a
  firmware tool and never updates firmware. To update yours, use the SL 2 Control Panel.
- **Two SL 2s at once.** If you use two, say so in your issue.
<!-- } -->

## 2. Before you start

You need:
<!-- per-device { -->
- the SL 2, connected to the Mac by USB, with its decks cabled to your DJ mixer as you use them;
- the driver installed from the download (`Install.command`, or `Español/Instalar.command`), version 1.4.6 or later;
- headphones or speakers on the mixer, turned down;
- Serato DJ Pro 2.5.5, only if you use it. The kit opens it for that step, and never closes it.
<!-- } -->

## 3. Running the test kit

<!-- per-device { -->
1. Open the download's `Rane-SL2-Installer` folder and double-click **`Test-Kit.command`** (in Spanish,
   **`Español/Pruebas.command`**). If macOS blocks it, step 3 of `README.md`'s "Install" (in
   Spanish, "Instalar") says what to do.
2. A Terminal window opens. The kit speaks English, or Spanish when run from `Español/Pruebas.command`.
3. First it checks things by itself. You don't need to do anything yet.
4. Then it asks you short questions, one at a time. Each starts with `>>>`, and the line under it says how
   long it waits. Type your answer and press Return. **Press Return without typing anything to skip a question.**
   A question you skip, or don't answer in time, is marked SKIP: that's fine.
5. At the end it writes **one zip on your Desktop**, named `rane-sl2-results-<date>.zip`, and opens a Finder
   window with the zip selected.

If you close the window or press Control-C, the kit stops and still writes the zip with what it has.
<!-- } -->

## 4. What each step asks, and what to expect

<!-- per-device { -->
- **The microphone** (only if macOS hasn't asked before). macOS treats the SL 2's inputs as a microphone, so it asks
  whether Terminal may use it. Click **Allow** (or **OK**). If you refuse, the kit still plays its tone, but can't check
  what the SL 2 records, and says how to allow it.
  - What's normal: macOS asks once, or not at all if you've allowed it before.
- **Automatic checks.** Lines starting `DONE`: your Mac, the driver, the SL 2's firmware and USB link, its state,
  then 10 seconds of silence played through the driver.
  - What's normal: all `DONE`. A `FAIL` line says what went wrong.
- **The tone.** The kit plays a quiet tone on the SL 2's **Left Deck output**. Turn that mixer channel all the way
  down, then up a little. Type **y** if you hear it, **n** if not.
  - What's normal: you hear a steady tone.
- **Serato** (only if Serato DJ Pro 2.5.5 is installed). Quit Serato if it's open; the kit then opens version 2.5.5.
  When its decks appear, type what each shows, left then right: **REL**, **ABS**, **INT** or **THRU**. Then play any
  track for about a minute, and type **y** if it played cleanly, **n** if not.
  - What's normal: for the decks, either: we're collecting what happens. For the track, yes.
- **Did you unplug the SL 2?** Only if it was disconnected during the test. Type **y** if you unplugged it, **n** if not.
  - What's normal: you aren't asked.
- **Where did you hear about this project?** The last question, and it's optional. Type your answer, or press Return to
  skip it.
<!-- } -->

## 5. Sending the results

<!-- per-device { -->
1. Open a new issue on GitHub: <https://github.com/pepeleedj/Rane-SL2-Macos-ARM-Driver/issues/new/choose>
   and choose **SL 2 test report**. (You need a free GitHub account.)
<!-- } -->
2. Fill in the short form: your setup, and anything you noticed.
3. Drag the zip from your Desktop into the form's box for it, and submit.

<!-- per-device { -->
Double-click **`Diagnostic-Capture.command`** (English only) for when something's wrong: no questions, one text
file on your Desktop to attach to a Bug report. It writes `rane-sl2-diagnostic-<date>.txt` and opens a Finder
window with it selected. Open a **Bug report** issue, say what happened, and attach that file.
<!-- } -->

## 6. What the zip holds, and what it never holds

<!-- per-device { -->
The zip holds:
- `results.txt`: one line per step (its result, the step's name, the questions it answers, and what was
  seen), then a summary and your setup: the SL 2's firmware and USB link, the driver's version, macOS, and the
  Mac's model;
- `steps.txt` and `timings.txt`: how long each step took, and the whole run and the steps for you;
- where you heard about the project, if you said;
- the diagnostic: which of the driver's and Rane's files are installed, the SL 2's USB details, `sl2panel`'s
  status, the USB hubs between it and the Mac (by their IDs), how often macOS says each of those ports has connected or
  failed, the process that runs the driver, Serato DJ Pro's
  version, the driver's log and that process's errors during the run, and how long the diagnostic took.

It never holds your name, your Mac's name, its serial number, anything from your home folder (a path there
becomes `~`), the SL 2's serial number (only "SL2.01.00", which every SL 2 has, or "other"), other devices'
names, or network details. Read the files before you attach them: they are plain text.
<!-- } -->

## 7. For maintainers: reading results

<!-- per-device { -->
- Each line of `results.txt` is `RESULT<tab>step<tab>question IDs<tab>what was seen`, RESULT being DONE,
  FAIL or SKIP. The IDs are `docs/OPEN-QUESTIONS.md`'s; its "Kit step" column maps each question to its steps.
- `steps.txt` has each step's `key`, `section`, `status` (done, failed or not-run) and `seconds`, the
  Sixty-series kit's field names, then its start and end; `timings.txt` has the whole run (`run_seconds`), the
  time at the box from the first change the tester made to the last step (`at_box_seconds`), when the first
  prompt came (`at_box_prompt_seconds`) and the wait from it to that change (`at_box_wait_seconds`), the names
  the Sixty-series kit's `results.json` uses. `tools/timings.sh <zip>` gives them as the texts write a time
  (`docs/PHRASES.md`, section 2), for the timings below.
- An answer becomes a [measured] fact where the question's "Used in" column says, with the configuration from
  the summary, and the question moves to "Answered" there. One tester's answer settles a question about their
  box; "every box" questions (USB-02, FMT-01, FW-01) need several.
- The stream, the tone and note `0x60` need the driver and `sl2panel` of 1.4.6 or later (`sl2panel stream`
  and `watch`): with an older one installed, the kit skips them and says so.
- SERATO-01 (issue #56): the tester's deck modes at launch sit beside the driver's log lines from that moment.
  SL2Api's own trace isn't in the zip; to confirm the race, follow the issue's steps.
- **macOS blocks the first command a tester opens**, because the download isn't notarized. Unzipping a
  downloaded zip passes its quarantine to every file in it, and Gatekeeper rejects each command and the pkg
  [measured: a quarantined copy of the zip, `ditto -x -k`, `spctl -a`, macOS 27.0.1, 2026-12-04]. On macOS 15
  and later the right-click → Open override is gone [read: Apple's Mac User Guide for macOS 15, "Open a Mac
  app from an unknown developer"]. What the tester sees [measured, on the Sixty-series driver's download, the
  same kind of unsigned command: a quarantined copy of its `Diagnostic-Capture.command`, macOS 27, British
  English, 2026-12-04]: a dialog, "“…command” Not Opened", with "Done" and "Move to Bin" ("Move to Trash" in US
  English); then, in System Settings → Privacy & Security, "Open Anyway"; then a second dialog, "Open
  “…command”?", with "Move to Bin", "Open Anyway" and "Done"; "Open Anyway" runs it in Terminal. No approval was
  asked for that time, so the steps say "may ask" or "if asked". Only the first command needs it: `Install.command` clears the
  quarantine from the whole folder (`xattr -cr`), leaving none [measured: the same copy of this zip], and a
  Spanish twin runs its English command through `/bin/bash`, which Gatekeeper doesn't check [inferred]. The
  Spanish names ("Ajustes del Sistema", "Privacidad y seguridad", "Abrir igualmente") are [inferred] until a
  person has seen them, so the Spanish names no dialog button but "Abrir igualmente". `README.md` ("Install", step 3, and
  "Instalar") and the release notes give the steps.
- Timings, from real runs only. The diagnostic took 9.7 s with
  an SL 2 attached and a day of test runs in the log (16 Dec 2026, `tools/kit/sl2diag.sh --stdout`). The
  kit's own fixed parts: the silent stream is 10 s, as `sl2panel stream` is told.
- The kit's design is `docs/TEST-DESIGN.md`'s: automatic checks first, prompts that lead with the instruction,
  generous waits, SKIP for a step nobody did, results printed as they come, and one zip.
- The kit's shared parts are the same in every SL driver's (`tools/kit/sl2kit.sh` and `sl2diag.sh`): the SL
  2's own steps, names and question IDs are in each script's device block.
<!-- } -->
