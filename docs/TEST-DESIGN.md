# Design goals for the hardware tests

These hold for every test that needs a box or a person at one, in the Rane SL 2, SL 3 and SL 4 drivers and the
Sixty-series driver alike: `hwtest`, the latency and glitch tools, a validation run, and the Sixty-series test
kit. "The box" is the SL box or the Sixty-series mixer under test. The person running a test may be the
maintainer or a tester who has never seen the code; the goals are the same for both. This file is the same,
word for word, in all four drivers.

## Running it

1. **Easy to run, with as few manual steps as possible.** One test pass per batch of changes, not one per pull
   request. The person runs it in their own terminal from one message of commands, in order, and pastes the
   output back.

1a. **One command, one window.** A validation run is one script (such as `tools/validate.sh`) in one terminal.
    It starts and stops the driver's log capture and its periodic sync itself, switches builds and installs
    them itself with one `sudo` prompt, runs every automatic check in order (restarts, the glitch test under
    load, stress, a HID replug, the log check), ends with `hwtest`'s physical steps, and prints one summary to
    paste for the whole run. Its helpers need no arguments.
2. **Automatic parts first.** Nothing asks for the person until the physical part begins, and the first
   physical step's own wait is the gate: no separate "ready?" Return beyond `validate`'s one setup prologue
   (goal 7e), and no up-front list for them to read and then act on.
3. **Physical steps are minimised.** Every step must test something the change needs. Never add one for a
   condition that doesn't matter: the loopback cable stays in (a loop through it is harmless), and the wiring
   and hub depth stay as they are.
4. **Safe with whatever is attached.** Nothing writes to a box's firmware or EEPROM in a test run. A
   flasher's read-only check (`--check`) may run with a box attached or not; anything that can write runs only
   as a step in an approved run plan. A script that exercises the flasher's other paths refuses while a box is
   attached (`rane-attached.sh`).

4a. **macOS's question about the microphone comes first.** macOS takes a box's inputs for a microphone, and until it has
    an answer no stream starts; once refused, everything recorded is silence. So a run reads the answer before its first
    stream (`tools/mic.sh`, which changes no setting and raises no question itself), says the question is coming
    where it hasn't been answered, and waits up to 900 s. Refused, or never answered: `hwtest` and `validate` are "not
    run", with how to allow it, and the test kit records no silence as a result. The answer, and how long the first
    stream took to start, are in the run's output. A test whose tone doesn't come back fails: silence has no glitches.

## Prompts

5. **Each physical prompt is clear and stands alone.** It leads with the instruction, names the control by the
   text printed on the box, disambiguated (the SL 3's LEFT (3-4) switch, the SL 4's SAMPLE RATE switch on the
   back, a Sixty-Four's leftmost fader, printed DECK 3), and makes sense without reading anything else. It asks
   only for checks the box can show: the SL 2 has no THRU lamps, so its thru is checked by ear at the mixer,
   in Serato's deck display or with the panel; only the SL 4 has THRU lamps. Machine detail (the wait, the step
   id) goes on the next line, after it (which of it is translated: `docs/LOCALISATION.md`, section 4):
   ```text
   >>> Flip the LEFT (3-4) switch to PHONO.
       (waits up to 300 s for the change; phys.switch.left.flip)
   ```
   A typed answer, where a tool asks for one, ends its instruction with the keys to press, and its second line
   is `    (waits up to <n> s for your answer; <id>)`, or `    (waits for your answer; <id>)` where it has no limit.
6. **Easy for a session to detect.** Sessions read the output line by line, so a prompt must be a complete
   line, newline-terminated and flushed at once, starting with the fixed marker `>>>`. A prompt left at the
   end of a line without a newline isn't seen until after the step, which defeats the point.
7. **Generous waits, and lateness isn't failure.** A wait allows for walking to the box: 300 s or more, and
   longer for the first physical step, which is also the gate. A physical step nobody does is reported as
   SKIP with the reason, not as a failure of the driver. Once a wait shows that nobody is there, the steps after it
   don't wait again. A test that needed nobody and didn't run (the box went missing,
   say) is a FAIL with the reason, so a run can't pass without its tests.

## Several boxes at once

7a. **One sitting for several boxes.** `tools/validate-together.sh` runs each driver's own `tools/validate.sh` at the same
    time, and decides when each goes on. The runs stop for each other only through `tools/together.sh`, whose calls do
    nothing in a run by itself, so one box's run is the same with or without it.
7b. **What affects the whole Mac runs alone.** An install restarts `coreaudiod`, so every box waits with nothing streaming.
    A test under memory load, or with the other boxes unplugged, stops the others. Everything else may overlap. A new
    test that installs, loads the Mac, sleeps it or restarts a service needs `alone` or `turn`.
7c. **The person does a thing once.** What every box needs at the same moment, the Mac's sleep and the idle unplug and
    plug, is one prompt for all of them. Every other prompt starts with its box's name, and the steps at one box
    are done before the next box's.
7d. **One box's trouble stays its own.** A run that fails, ends or hangs doesn't hold up the others. An hwtest that failed
    beside other boxes runs again by itself, to tell the driver from the company; the first failure still counts, and
    the summary shows both.
7e. **Say when the person is needed.** The opening gives each time they are, with how long it takes, and each stage's
    line when the next one is. Where they're needed at the boxes, the Mac says so out loud, once at the start of each
    such part, not at each step. It never speaks through a box under test: it takes the Mac's own speakers then, or says
    on screen that it can't. What somebody may not have, such as a power supply, is asked at the start, so
    those steps can be left out at once.

## Sections

7f. **Any part can be run by itself, or left out.** `tools/hwtest.sh`, `tools/validate.sh` and
    `tools/validate-together.sh` take the same options, each for the sections it has: `--only-<section>` or
    `--no-<section>`, as often as needed, but not both kinds together. `--no-physical` leaves out every section that
    needs somebody. The list is in `tools/sections.sh`, which prints this table; `make package` (check 16) fails if they
    differ.

<!-- sections -->
| Section | What it runs | Needs somebody | In |
|---|---|---|---|
| `debug` | The debug build: installed, then its automatic tests, with its counters and faults | no | `validate`, `validate-together` |
| `basics` | The automatic tests that need no loopback | no | `hwtest`, `validate`, `validate-together` |
| `audio` | The automatic tests through the loopback | no | `hwtest`, `validate`, `validate-together` |
| `switches` | The switches, and the device's own steps | yes | `hwtest`, `validate`, `validate-together` |
| `sleep` | The Mac's sleep | yes | `hwtest`, `validate`, `validate-together` |
| `replug` | Unplugging and plugging back in, idle and with a stream running | yes | `hwtest`, `validate`, `validate-together` |
| `serato` | Serato DJ Pro 2.5.5, opened by the test, and quit | yes | `validate`, `validate-together` |
| `kit` | The test kit | yes | `validate-together` |
| `power` | A power supply, plugged into the device and out again | yes | `validate-together` |
| `flash` | The flashers' tests on stand-ins, with every Rane device unplugged | yes | `validate-together` |
<!-- /sections -->

7g. **A plain PASS means everything ran.** Otherwise the verdict names each section that was left out, or that nobody
    did or somebody skipped, and says "not a full validation": "PASS, only serato and power (…)", "PASS, but sleep wasn't
    done, and replug only in part (…)". It's still a pass, with exit status 0: whether what's missing matters for a merge
    or a release is for the maintainer to judge. What was left out is listed as "Not asked for", apart from "Not tested".
    A test that needed nobody and didn't run is still a FAIL.
7h. **Nothing is installed or asked for that the sections chosen don't need.** The package is installed only if what is
    installed differs, so there may be no administrator approval to give, and no cable is asked for without `audio` or
    `debug`. A run that installs the debug build always ends with the package installed.

## Output

8. **Results print as the run goes,** not only at the end, so an interrupted run still leaves its results.
9. **A short summary at the end** that's easy to paste: passed, failed and skipped counts, each failure's name
   and one-line reason, and the test configuration (box, firmware, rate, USB port, hub depth, build, macOS). No
   personal details.
10. **Say what wasn't tested,** and why, in the summary and in the pull request.
11. **Tools say what they assume.** A tool that doesn't follow a rate change or a replug says so, or refuses,
    rather than reporting nonsense.
11a. **The opening says what to expect and what to do:** when the person is needed, for how long, and what to
    have ready. Nothing about what the run doesn't do.
11b. **Every step ends with a result line**, including steps that print something else first.
11c. **Say what to watch before it happens**, not only ask afterwards whether it was seen.
11d. **Instructions for after the run come last**, after the summary. A repeated skip reason is given once.

## Evidence

12. **The driver's log streams to disk with a periodic sync** during every hardware run, so a crash can't take
    the last seconds with it: reading the log afterwards (`log show`) loses what a crash cut off.
13. **Every claim comes from a check that ran** and whose output was read, and a gate's result is never piped
    away before what depends on it runs (a push on a `check-package: PASS` is tested in the shell, never
    chained after a `grep` of the build's output).
