#!/bin/bash
# hwtest.sh [--loopback] [--only-<section>... | --no-<section>... | --no-physical] | --check-setup | --help — the
# device's hardware tests in one run, with a PASS / FAIL / SKIP summary. Run by `make hwtest` (ARGS="--loopback ..."),
# which builds what it needs first. The sections (tools/sections.sh) are basics (step 1), audio (step 2), and
# switches, sleep and replug (step 3). Without --loopback, which says the loopback is in, audio is left out;
# --only-audio says it too. A section left out is named at the end, and its tests aren't listed.
# --check-setup checks only the loopback's setup and exits (validate runs it before it installs anything, and before it
# measures the round trip): what the box reports of it (setup_reported: its input switches), then the loop's gain while
# a tone plays, as before each group of loopback tests here (loop_open);
# anything wrong is said as an instruction and measured again until it's right. Exit 0 right, 1 still wrong
# after HWTEST_WAIT, 2 not run (it can't be measured, or no box).
# Before anything else, macOS has to let the app this runs in use the microphone, which it takes the box's inputs for
# (tools/mic.sh): its question is announced and waited for, and with no permission nothing runs (exit 2).
#
# The tests run in the order that needs the fewest physical steps:
#   1. with the box attached, nothing else: driver status, the firmware (the flasher's --check, which only
#      reads the box, has nothing to do), the Api framework as Serato calls it (both slices), the sample rate
#      (RATE_CONTROL: where the host sets it, switching to each of RATES and back; where the box sets it or it
#      is fixed, the rate the driver reports), the decks held on USB audio across a stream stopped and
#      restarted within the driver's wait, the input safety offset setting, and the early capture read
#      working;
#   2. with the audio section (LOOP_OUT to LOOP_IN, from the device's setting, described by loop_describe in the
#      device block; the tests play clicks and a loud tone into that output, so pass it only when the cable
#      is in): the setup they need, asked for if it isn't right (loop_open), and the loopback's gain (the
#      cable in, and no preamp in the loop); then the tests whose result depends on the rate: restarts, no
#      stale audio at stream start, a glitch test, IO buffer sizes, and in a debug build (installed with make
#      install DEBUG=1) the glitch test under load, the capture packet sizes, the early capture read and the
#      fault hooks. Where the host sets the rate they run at each of RATES, the rate found put back after;
#      where the box sets it, at the rate found, and again in step 3 at the rate set there. Then once: the
#      output volume and mute, the level meters, and in a debug build the early read reported not working.
#      So one run covers every rate. Then, in a debug build, with or without the cable: streams stopped
#      under stress (tools/latency/stopstress.sh);
#   3. the sections switches, sleep and replug: steps for a person at the box (where the box sets the rate, set it to its other
#      rate; flip each input switch the box reports and back; sleep and wake the Mac; unplug and replug while
#      idle and while a stream runs), all of them last. The loopback cable can stay in. There is no separate
#      gate: the first step that runs (the rate where the box sets it, else the first input switch, else the
#      sleep, else the idle unplug) waits up to HWTEST_GATE_WAIT (default 900 s) for someone to walk to the box,
#      and if nobody does it every step at the box is skipped. Where the box set the rate, the rate-dependent tests then run again at the new
#      rate, and the run ends at that rate. Each later step waits up to HWTEST_WAIT (default 300 s) until it sees the
#      change, so nothing needs typing. A step nobody does is recorded as SKIP with the reason, not FAIL.
#      While the box is unplugged in the idle replug, the device's firmware flasher (FLASHER, if it has one)
#      checks, changing nothing, that it finds no box; with no firmware images installed it is SKIP. It runs only
#      behind the attached-device guard (tools/firmware/rane-attached.sh): if another Rane device is on USB, it
#      is SKIP and nothing runs.
#
# The driver's log streams to a file beside the run's log for the whole run, synced to disk every second, so a
# crash, even of the Mac, can't take more than its last lines; the checks read the driver's lines from there.
# Under validate, which streams it for its whole run, hwtest reads validate's (HWTEST_DRIVER_LOG) instead.
#
# Every instruction for a person is two lines, in the format shared by the SL and Sixty test scripts: the
# instruction first, `>>> <text>`, then `    (waits up to <n> s for the change; <id>)`, where <id> is a
# stable step id (e.g. phys.replug.idle.unplug) for a watcher to grep. Both lines are printed at once.
# Instructions name each switch and socket by the text printed on the device (the device block's names).
#
# The summary at the end gives the counts, each failure with its reason, what wasn't tested and why (each
# SKIP), and the test configuration, ready to paste. A test that fails keeps its whole output beside the timings,
# and its reason names the file; a glitch's has its time and the samples around it.
#
# Exit status 0 = nothing failed. The full output goes to a log file, named at the end.
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
B="$ROOT/tools/latency/bin"
# The device's facts: its log subsystem, driver, panel and flasher (device.sh); its USB identity, rates, decks and switches,
# and for a driver with one model its name and channels (facts.sh, from its model table; for one with several, device.sh
# and the device block set those).
[ -r "$ROOT/tools/device.sh" ] && [ -r "$ROOT/tools/facts.sh" ] || { echo "not run: no tools/device.sh or tools/facts.sh (the device's facts); run it from a checkout"; exit 2; }
. "$ROOT/tools/device.sh"
. "$ROOT/tools/facts.sh"
. "$ROOT/tools/together.sh"          # where this run waits for other boxes' runs, if it isn't by itself
. "$ROOT/tools/sections.sh"          # the sections, and the options that choose them
. "$ROOT/tools/mic.sh"               # macOS's permission for the microphone, which recording from the box needs
PANEL="$ROOT/$PANEL_NAME"           # the status tool: "  <name> : <value>" lines (status, safety)

# ============================================================================================================
# The device: everything here is particular to the SL 2, with its facts in tools/device.sh and tools/facts.sh. The rest of this file
# is the same in the SL 2, SL 3, SL 4 and Sixty-series drivers.
MODEL=""                            # the model, in the configuration line, where the driver serves several; "": one
# The driver's log lines the checks look for that aren't the same in every driver, as extended regular
# expressions; "" where the driver doesn't log one, and its check then says "not checked", never PASS.
# shellcheck disable=SC2034  # validate reads it from this block
LOG_ASSUMPTION='capture: assumption broken'                    # a capture packet not laid out as the driver assumes
LOG_DISCONNECT_STOP='Streaming stopped \(box disconnected\)'   # a stream ended by an unplug
# shellcheck disable=SC2034  # validate reads it from this block
LOG_ROUTED='routed [0-9]+ ms after the box appeared'           # the decks routed again after a replug
LOG_WOKE='After the Mac woke'                                  # the driver's check of the box after a wake
# shellcheck disable=SC2016  # a command, expanded when it is run with eval
LIVE_READ='"$PANEL" status'         # one live read, a whole command (run with eval, so a path may have spaces):
                                    # its output has PANEL_LIVE when the box answers
BOX_RATE_FIELD='Box Rate'           # the panel's status field with the box's own rate; "" where it has none
APITEST="$ROOT/sl2apitest"          # the Api framework, called as Serato DJ Pro 2.5.5 calls it
API_NAMES=SL2Api                    # the Api framework it loads, named in the results' detail; "": none
API_ARGS=""                         # the arguments APITEST takes, if any
DBG="$B/sl2dbg"                     # the driver's debug commands: a debug build accepts them, a release refuses
FW_NOT_RUNNING="0.00 1.02"          # versions the status gives for no running firmware (1.02: Rane's loader)
FLASH_HINT="no firmware images installed (Installer/Update-Firmware.command)"   # why the flasher can't run without them
FLASH_NOBOX='no SL 2 found'         # what the flasher's --check prints, in a line, when no box is attached
FLASH_COMPARES=image                # what its --check compares: image (the box's whole firmware) or version
RATE_SWITCH=""                      # where the box sets it: the control, as printed (none here)
RATE_SWITCH_WHERE=""                # where that control is, for the prompt (e.g. "on the back of the SL 4"); "": none
THRU_RE='Mode: ANALOG THRU'         # a deck on analogue thru in the panel's status, one line a deck (grep -E)
USB_RE='Mode: USB AUDIO'            # a deck on USB audio there
VOLUME=yes                          # the driver has an output volume and mute (volctl)
PANEL_STREAM=yes                    # the panel has a stream command (the test kit's stream), yes or no
PAD_BYTE=yes                        # each capture sample has a pad byte the box writes as 0 (the debug build counts)
SWITCH_POSITIONS="LINE PHONO"       # their positions, as the panel reports them: the loopback's first
# The loopback is a stereo cable from a deck's output to its input. The tests that need one channel use this one,
# unless SL_LOOP_CH gives another: 1 = Left Deck L. The body makes it LOOP_OUT, the output
# the tests play into, and LOOP_IN, the input it comes back on, the same channel on the SL 2 (a block may set
# either itself).
LOOP_CH=1
# loop_describe: from LOOP_OUT, LOOPBACK (the setup, named as printed on the box), LOUD_FIX (what to do about a
# gain above the CD range; "" = nothing, accept it), LOOP_PAIR (the deck the panel's stream and thru commands
# take), LOOP_NAME (that deck as printed on the box, for results) and LOOP_SWITCH (the number of the input switch in the
# loop, 1 to SWITCHES_REPORTED; "" where the loop goes through no switch; the body takes 1 if it is unset). Channels 1-2 are the Left Deck's L and R, 3-4 the
# Right Deck's; one CD/PHONO switch serves both decks.
loop_describe() {
    local deck
    deck=$([ "$LOOP_OUT" -le 2 ] && echo Left || echo Right)
    LOOPBACK="a stereo cable from $deck Deck Out to $deck Deck In, with the CD/PHONO switch on CD"
    LOUD_FIX="Set the CD/PHONO switch to CD."
    LOOP_PAIR=$(echo "$deck" | tr '[:upper:]' '[:lower:]')
    LOOP_NAME="$deck Deck"
    LOOP_SWITCH=1
}
# The loop's gain (the "loopback gain" test, and --check-setup): sinetest's tone (-8 dB) on LOOP_OUT, read back
# through the driver's meters on LOOP_IN: the input's peak minus the output's (the output meter reads after the
# driver's volume, so the volume setting doesn't matter). Measured in build/validate-20261208-182033 (SL 2 on
# CD, 44.1 kHz, 2026-12-08), hwtest's "level meters": in -8.0, out -8.0 dB, a gain of 0.0 dB; an input with
# nothing in it read -84 dB or lower (the body's LOOP_GAIN_NONE). A gain above the range means a preamp is in
# the loop: the SL 2's PHONO.
LOOP_GAIN_RANGE="-3 3"              # the gain through the loopback on CD, in dB: lowest and highest
# When the person is needed, with --loopback ("" = no measured time): the minutes of automatic tests before the
# steps at the box, in a release and a debug build, since the rate-dependent tests run at each rate; and how long
# the steps at the box take, 1.2 min from the first change made there to the end of the last step
# (build/validate-20261209-112025, 2026-12-09; 1.4 min in build/validate-20261210-122418). The release build's
# 3.5 min and the debug build's 8.4 min: build/validate-20261210-122418 (SL 2, 44.1 kHz, 2026-12-10), from the
# start of its hwtest on the release package, and on the debug build, to the end of step 2.
AT_BOX_AFTER_MIN_RELEASE=3.5
AT_BOX_AFTER_MIN_DEBUG=8.4
AT_BOX_TAKES="72 s"
# The progress labels' times, each "<N> s" or "<N> min", "" = no measured time; those run at each rate are one
# rate's. Measured in the driver's log of build/validate-20261208-182033 (8 Dec 2026, an SL 2 on 1.4.6, at
# 44.1 kHz), the same within a second or two in its three hwtest passes; T_VOLUME and T_EARLY from
# build/validate-20261209-112025's hwtest timings (9 Dec 2026, 22 s and 17 s in each pass, as in
# build/validate-20261209-103356). T_STALE, T_IO_SIZES, T_PEAKS, T_PACKETS and T_EARLY from
# build/validate-20261210-122418's hwtest timings (10 Dec 2026, its debug and release passes, at each rate).
T_RESTARTS="13 s"                   # restarts, at one rate
T_STALE="9 s"                       # stale audio at stream start, at one rate
T_DPTEST="65 s"                     # glitch test idle and under memory load, at one rate
T_IO_SIZES="27 s"                   # IO buffer sizes, 7 sizes, at one rate
T_VOLUME="22 s"                     # output volume and mute
T_PEAKS="5 s"                       # input peaks: the panel's stream, 5 s
T_PACKETS="4 s"                     # capture packet sizes, at one rate
T_EARLY="12 s"                      # early capture read under a 20 ms stall, at one rate
T_FAULTS="25 s"                     # fault hooks: a USB stall, errored capture packets, at one rate
T_STOPS="70 s"                      # streams stopped under stress (build/validate-20261209-103356 and -112025:
                                    # 71 s and 70 s, as validate's extra check)
T_READS="40 s"                      # 1000 status reads
T_FWCHECK="6 s"                     # the flasher's check of the box's firmware (reads the whole EEPROM): 6, 5 and
                                    # 6 s in build/validate-20261216-092355's hwtest timings
T_RATETHRU="8 s"                    # thru across a rate change mid-stream (build/validate-20261210-122418, as
                                    # validate's extra check)

# The input switches, numbered 1 to SWITCHES_REPORTED, for the steps at the box:
#   switch_pos <n>          its position, as the panel reports it (one of SWITCH_POSITIONS);
#   switch_name <n>         the switch, as printed on the box: a bare name, with no article or possessive
#                           ("CD/PHONO switch", "Deck 1 PHONO / CD switch"), as the body puts "the" before it;
#   switch_label <position> the position, as printed on the box;
#   switch_flip <n> <position> [wait], switch_back <n> <position>: its prompts, each act's step id a literal
#                           (check-package check 11 reads them).
# The SL 2 has one, for both decks ("Deck 1 Input  : PHONO").
switch_pos() { field 'Deck 1 Input' | grep -oE '^(LINE|PHONO)'; }
switch_name() { echo "CD/PHONO switch"; }
switch_label() { [ "$1" = LINE ] && echo CD || echo PHONO; }
switch_flip() { act phys.switch.flip "Flip the CD/PHONO switch to $(switch_label "$2")." "${3:-}"; }
switch_back() { act phys.switch.back "Flip the CD/PHONO switch back to $(switch_label "$2")."; }
# No running firmware: the panel's status says so (NOT_TESTABLE_RE: the box in its bootloader, bcdDevice
# 0x0000, or running Rane's bootstrap, which answers 1.02), and FW_RESTORE_HINT is how to put it back.
NOT_TESTABLE_RE='NOT LOADED|NOT RUNNING'
FW_RESTORE_HINT="Installer/Update-Firmware.command, or tools/firmware"
# The USB socket the cable is in, as printed on the box, where it has more than one: the replug steps read it
# before each unplug, and name it when the cable goes back. Nothing for the SL 2, which has one.
usb_socket() { :; }
# The device's own tests: on the box alone (the basics section), with the loopback (audio), and at the box (switches).
# Each is called where its section is chosen; dev_phys_tests with a reason ("nobody at the box: ...") where nobody
# came: each test that needs somebody is recorded SKIP with it, and any that doesn't still runs. A test there that nobody
# does is left_undone <test> <reason>, not record SKIP. None for the SL 2.
dev_box_tests() { :; }
dev_loop_tests() { :; }
dev_phys_tests() { :; }
# dev_thru_skip: where the driver leaves the decks' thru alone for now (a box with a computer on each of its USB ports, say),
# say why and succeed, and "thru switching" is SKIP with it; fail where the driver switches them. The SL 2 always does.
dev_thru_skip() { return 1; }
# ============================================================================================================

# The loop: LOOP_OUT from SL_LOOP_CH, else the block's LOOP_CH, where the block didn't set it; LOOP_IN the same
# channel unless the block set its own; OTHER, for a channel number, the other side of the same deck, which
# nothing plays to. A gain through it at or below LOOP_GAIN_NONE (dB) is no signal: an empty input reads -84 dB
# or lower.
LOOP_OUT=${LOOP_OUT:-${SL_LOOP_CH:-$LOOP_CH}}
LOOP_IN=${LOOP_IN:-$LOOP_OUT}
case $LOOP_OUT in '' | *[!0-9]*) OTHER="" ;; *) OTHER=$(( LOOP_OUT % 2 ? LOOP_OUT + 1 : LOOP_OUT - 1 )) ;; esac
LOOP_GAIN_NONE=-40
# The looped deck's two channels, left then right, for "loopback channels": its outputs, and the inputs they come back on.
# The pair LOOP_OUT and LOOP_IN are in, unless the block set them; "" where only one channel is looped.
pair_of() { case $1 in '' | *[!0-9]*) ;; *) echo "$(( ($1 - 1) / 2 * 2 + 1 )) $(( ($1 - 1) / 2 * 2 + 2 ))" ;; esac; }
LOOP_OUTS=${LOOP_OUTS-$(pair_of "$LOOP_OUT")}
LOOP_INS=${LOOP_INS-$(pair_of "$LOOP_IN")}
# A tone on an input it doesn't belong on is a misplaced channel from this gain up (dB). One that is misplaced comes
# back at about the loop's own gain; what only leaks into an input is far lower, even where that input is on PHONO.
LOOP_STRAY=-20
# The installed driver's binary; the status line the panel prints only when the box answers
# a live HID command (the block may name another).
DRIVER_BIN=$DRIVER_PATH/Contents/MacOS/$DRIVER
PANEL_LIVE=${PANEL_LIVE:-Box Rate}
loop_describe
LOOP_SWITCH=${LOOP_SWITCH-1}        # the input switch in the loop, where loop_describe didn't set it ("": none)
LOOP_PAIR_IN=${LOOP_PAIR_IN:-$LOOP_PAIR}   # the input pair the loop comes back on, by its name's first word, where
                                           # loop_describe didn't set it: LOOP_PAIR's own, as on a deck looped to itself
# For the latency scripts hwtest runs, so none relies on its own default: the device, its driver's log
# subsystem and bundle, and the loop.
export SL_DEVICE="$DEV" SL_LOG_SUBSYSTEM="$SUBSYS" SL_DRIVER_BUNDLE="$DRIVER_BUNDLE" SL_LOOP_OUT=$LOOP_OUT SL_LOOP_IN=$LOOP_IN
WAIT_S=${HWTEST_WAIT:-300}          # how long a step at the box (and any other wait) waits for its change
GATE_S=${HWTEST_GATE_WAIT:-900}     # how long the first step at the box waits: someone has to walk there
FIRMWARE_DIR=${DRIVER_PATH%.driver}.firmware   # the images the flasher writes
# What every driver's flasher prints in a line of its --check: the box already runs the image's firmware; the box
# runs newer firmware than the image, which it won't write.
FLASH_NOTHING='nothing to do'
FLASH_NEWER="newer than the image's"

LOOP_SAID=0; SETUP_ONLY=0
sections_for hwtest
usage() { echo "usage: hwtest.sh [--loopback] [--only-<section>... | --no-<section>... | --no-physical] | --check-setup | --help"; }
for a in "$@"; do
    case "$a" in
        --loopback) LOOP_SAID=1 ;;
        --check-setup) SETUP_ONLY=1 ;;
        # --help: the header comment above, without its comment marks, then the sections.
        --help|-h) sed -n '2,/^set -u$/p' "$0" | sed '$d' | sed 's/^# \{0,1\}//'; echo; sections_help; exit 0 ;;
        *) section_option "$a" || { usage; exit 2; } ;;
    esac
done
[ $LOOP_SAID = 1 ] || [ -n "$SEC_ONLY" ] || section_option --no-audio
sections_set || exit 2
# Whether anything needs somebody at the box, and whether there are automatic tests before it.
if asked switches sleep replug; then PHYSICAL=1; else PHYSICAL=0; fi

LOG="${TMPDIR:-/tmp}"; LOG="${LOG%/}/$SLUG-hwtest-$(date +%Y%m%d-%H%M%S).log"
exec > >(tee "$LOG") 2>&1
# The timings, for tools/timings.sh: `key value` lines, a time as HH:MM:SS then seconds since 1970. Beside the
# log, or where validate says (HWTEST_TIMINGS, its run folder, which holds every hwtest run it makes).
TIMINGS=${HWTEST_TIMINGS:-${LOG%.log}-timings.txt}
# Raw tool output kept to diagnose a failure (the test's FAIL detail names its file): in the same folder as the
# timings, each file named after this run's log, so validate's several hwtest runs keep theirs apart.
# keep_in <test>: OUT, the file that test's whole output goes to. kept <passed: 0 or 1>: after it, the file
# removed if the test passed; else KEPT names it, for the end of the detail.
KEEP=$(dirname "$TIMINGS")/$(basename "${LOG%.log}")
keep_in() { OUT="$KEEP-$(printf '%s' "$1" | tr -cs 'A-Za-z0-9' '-').txt"; : > "$OUT"; }
kept() { if [ "$1" = 0 ]; then rm -f "$OUT"; KEPT=""; else KEPT="; its output: ${OUT#"$ROOT"/}"; fi; return 0; }
T_START=$(date +%s)
printf 'hwtest_start %s %s %s\n' "$(date -r "$T_START" +%H:%M:%S)" "$T_START" "${HWTEST_LABEL:-hwtest $*}" >> "$TIMINGS"

# ---------------------------------------------------------------------------- helpers

RESULTS=()
SECTION=""               # the section under way
record() {   # <PASS|FAIL|SKIP> <test> [detail]
    RESULTS+=("$1|$2|${3:-}")
    printf '%-4s  %s%s\n' "$1" "$2" "${3:+  ($3)}"
    # Its seconds, from the result before it (or its step's start); the open progress label ends here so far.
    local t; t=$(date +%s)
    tm "test $((t - T_MARK)) $1 $2"
    T_MARK=$t
    [ -z "$RUN_LABEL" ] || RUN_END=$t
    # Its section, where something of it was tested.
    [ "$1" = SKIP ] || [ -z "${SECTION:-}" ] || ran "$SECTION"
    # Always 0: callers write `cond && record PASS ... || record FAIL ...`, which would record both on a 1.
    return 0
}

# left_undone <test> <reason>: a test that nobody did at the box: a SKIP, and its section isn't done in full.
left_undone() { [ -z "$SECTION" ] || undone "$SECTION"; record SKIP "$1" "$2"; }

# The timings (TIMINGS, above): one line each.
tm() { echo "$*" >> "$TIMINGS"; }
clock() { date -r "$1" +%H:%M:%S; }   # <seconds since 1970>: HH:MM:SS
T_MARK=$T_START          # the last result's time, or the step's start
STEP_N=; STEP_NAME=; STEP_T0=
RUN_LABEL=; RUN_T0=; RUN_END=
UNTIMED=()               # "<seconds>|<label>": the progress labels that state no time, as measured
# The open progress label's seconds, from the label to its block's last result, and a label that states no
# time ("(about <time>)", or a fixed "(<N> s)") kept for the summary.
label_end() {
    [ -n "$RUN_LABEL" ] || return 0
    local secs=$(( ${RUN_END:-$RUN_T0} - RUN_T0 ))
    tm "running $secs $RUN_LABEL"
    case $RUN_LABEL in *"(about "*")" | *" s)") ;; *) UNTIMED+=("$secs|$RUN_LABEL") ;; esac
    RUN_LABEL=
}
# step_mark <n> <name>: after a step's divider, the step before it ends and this one starts.
step_mark() {
    label_end; step_end
    STEP_N=$1; STEP_NAME=$2; STEP_T0=$(date +%s); T_MARK=$STEP_T0
}
step_end() {
    [ -n "$STEP_N" ] || return 0
    local t; t=$(date +%s)
    tm "step $STEP_N $(clock "$STEP_T0") $(clock "$t") $((t - STEP_T0)) $STEP_NAME"
    STEP_N=
}
# at_box_mark <prompt|start|end>: the first prompt at the box; the first change made there (what that prompt
# waits for), where the steps at the box start, so the wait for someone to reach the box isn't counted in them;
# and the end of the last step at the box.
at_box_mark() { local t; t=$(date +%s); tm "at_box_$1 $(clock "$t") $t"; tell at_box "$1"; }

status() { "$PANEL" status 2>&1; }
connected() { status | grep -q 'USB Connected : YES'; }
field() {    # the value of a panel status line, e.g. field 'Sample Rate'
    status | sed -nE "s/^  $1 *: *//p" | head -1
}

wait_until() {   # <description> <command...>: check every half second, up to WAIT_S seconds
    local what=$1 t0=$SECONDS; shift
    # The wait is in seconds gone, not turns of the loop: the check itself takes time (a panel read), so
    # counting turns made each wait run long (900 s took 1015).
    while ! "$@" >/dev/null 2>&1; do
        if [ $((SECONDS - t0)) -ge "$WAIT_S" ]; then echo "      timed out after ${WAIT_S} s waiting for: $what"; return 1; fi
        sleep 0.5
    done
}
# shellcheck disable=SC2329  # called through wait_until or wait_for, by name
not() { ! "$@"; }
# running <label>: before a test that takes a while, so the script never looks stuck; its time is recorded.
# No test is under way here, so this is where a run pauses for another box's.
running() {
    label_end
    pause_point
    RUN_LABEL=${1% }; RUN_T0=$(date +%s); RUN_END=
    echo "      ... $RUN_LABEL"
}
# about <time>: a progress label's time, from the device block's T_* keys: "(about <time>)", or nothing for "" (no
# measured time: docs/PHRASES.md, section 2), which the summary lists with this run's time for the maintainers.
about() { [ -z "$1" ] || echo "(about $1)"; }
# <id> <instruction> [seconds]: one instruction for the person at the box, in the shared prompt format: the
# instruction first, then its wait and step id on the next line. One printf, so both lines go out whole and
# at once.
act() {
    printf '>>> %s\n    (waits up to %s s for the change; %s)\n' "$2" "${3:-$WAIT_S}" "$1"
}
# on_usb [0]: the box on USB with its firmware running, from the USB registry, without the driver: whether
# someone has unplugged or replugged it. Running as validate's on_usb tells it: by bcdDevice > 0, or
# (USB_FIRMWARE=name) by a USB Product Name, which only the firmware's descriptors carry; never with bcdDevice
# USB_BOOT_BCD (an updater). Any of USB_ID's vendor and product pairs. With 0: the box there without its
# firmware (bcdDevice 0 or USB_BOOT_BCD; with USB_FIRMWARE=name, no USB Product Name), judged on each whole entry.
on_usb() {
    ioreg -p IOUSB -l -w0 2>/dev/null | awk -v ids="$USB_ID" -v fw="$USB_FIRMWARE" -v boot="$USB_BOOT_BCD" -v mode="${1:-}" '
        function noflash() { if (((v " " p) in want) && (fw == "name" ? !n : b == 0 || (boot != "" && b == boot + 0))) g = 1 }
        BEGIN { k = split(ids, w, /[ \t]+/); for (i = 1; i < k; i += 2) want[w[i] " " w[i + 1]] = 1 }
        /\+-o /{ noflash(); v = 0; p = 0; b = -1; n = 0 }
        /"idVendor" = /{ v = $NF } /"idProduct" = /{ p = $NF } /"bcdDevice" = /{ b = $NF } /"USB Product Name" = /{ n = 1 }
        ((v " " p) in want) && (fw == "name" ? n : b > 0) && (boot == "" || b != boot + 0) { f = 1 } END { noflash(); exit !(mode == "0" ? g : f) }'
}

# syslog <predicate> <log show's time arguments>: the system log's lines. A log that can't be read isn't one with
# nothing in it: then it fails, and the reason goes to LOG_UNREAD, which the run's last check fails on.
LOG_UNREAD="${TMPDIR:-/tmp}/$SLUG-hwtest-log-unread.txt"
rm -f "$LOG_UNREAD"
syslog() {
    local pred=$1 err; shift
    { err=$(/usr/bin/log show "$@" --style compact --predicate "$pred" 2>&1 >&3); } 3>&1 ||
        { echo "${err:-log show failed}" | paste -sd' ' - > "$LOG_UNREAD"; return 1; }
}

# driver_log_since <start time> <grep pattern>: the driver's log lines since then, from the streamed file. Fails only if
# this call's read of the system log failed.
driver_log_since() {
    local lines
    sleep 1
    if [ -s "$DRVLOG" ]; then
        lines=$(awk -v t="$1" '/^[0-9][0-9][0-9][0-9]-/ && substr($0, 1, 19) >= t' "$DRVLOG")
    else   # the stream didn't start: the system log instead
        lines=$(syslog "subsystem == \"$SUBSYS\"" --start "$1") || return 1
    fi
    echo "$lines" | grep -E "$2" | sed -E "s/.*\\] \\[$LOG_TAG\\] //"
    return 0
}
now() { date '+%Y-%m-%d %H:%M:%S'; }

# The user's output volume (the main volume and each channel's) and mute, saved before a test
# changes them and put back afterwards (by a trap if the script is interrupted). save_volume fails if
# the driver has no volume controls (VOLUME=no, or volctl finds none).
save_volume() {
    local v
    [ "$VOLUME" = yes ] || return 1
    v=$("$B/volctl" "$DEV") || return 1
    SAVED_DB=$(echo "$v" | sed -nE 's/^volume (-?[0-9.e+-]+) dB.*/\1/p')
    SAVED_CH=$(echo "$v" | sed -nE 's/.*, channels (.*) dB, mute [01]$/\1/p')
    SAVED_MUTE=$(echo "$v" | sed -nE 's/.*mute ([01])$/\1/p')
    [ -n "$SAVED_DB" ] && [ -n "$SAVED_MUTE" ] || return 1
    trap 'EXITING=1; restore_volume' EXIT
    trap 'exit 130' INT TERM
}
neutral_volume() {   # the main volume and every channel at 0 dB, unmuted; fails if any setting does
    local ch ok=0
    "$B/volctl" "$DEV" unmute >/dev/null || ok=1
    "$B/volctl" "$DEV" 0 >/dev/null || ok=1
    for ch in $(seq "$NCH_OUT"); do "$B/volctl" "$DEV" 0 "$ch" >/dev/null || ok=1; done
    return $ok
}
# Output volume. With everything at 0 dB every click is found at full level; the looped-back channel at
# -20 dB brings them down 20 dB; the other channel of its deck at -20 dB leaves it alone; the virtual main volume (the
# volume keys) at the slider position for -20 dB (0.6875 squared, by CoreAudio's standard volume
# curve) sets the main volume to -20 dB, leaving the channels' own levels, and brings the clicks
# down 20 dB; mute silences them. (rtlat reads quieter clicks a
# frame or two later: it finds a click at a fixed threshold, which the converters' pre-ringing
# crosses sooner on a loud click. So only levels are checked here; the restart test above covers
# the round trip.)
# (rate_tests runs it, where the user's volume was saved.)
volume_check() {
    local full ref ch1 ch2 other keys main muted detail
    running "output volume and mute $(about "$T_VOLUME")"
    peak() { grep -oE 'peak [0-9.]+' | tail -1 | grep -oE '[0-9.]+$'; }
    db() { awk -v r="$1" -v a="$2" 'BEGIN { if (r > 0 && a > 0) printf "%.1f", 20 * log(a / r) / log(10); else print "none" }'; }
    full=$("$B/rtlat" "$DEV" "$LOOP_OUT" "$LOOP_IN" 3 128); ref=$(echo "$full" | peak)
    "$B/volctl" "$DEV" -20 "$LOOP_OUT" >/dev/null
    ch1=$(db "$ref" "$("$B/rtlat" "$DEV" "$LOOP_OUT" "$LOOP_IN" 3 128 | peak)")
    "$B/volctl" "$DEV" 0 "$LOOP_OUT" >/dev/null
    # The deck's other channel at -20 dB, where the loop's output is a channel number: from a channel's name the other
    # can't be told, and volctl given no channel sets the main volume.
    if [ -n "$OTHER" ]; then
        "$B/volctl" "$DEV" -20 "$OTHER" >/dev/null
        ch2=$(db "$ref" "$("$B/rtlat" "$DEV" "$LOOP_OUT" "$LOOP_IN" 3 128 | peak)")
        "$B/volctl" "$DEV" 0 "$OTHER" >/dev/null
        other="channel $OTHER at -20 dB: channel $LOOP_OUT $ch2 dB"
    else
        ch2=skip; other="the deck's other channel not checked (the loop's output is given by name: $LOOP_OUT)"
    fi
    keys=$("$B/volctl" "$DEV" main 0.47265625)
    main=$(db "$ref" "$("$B/rtlat" "$DEV" "$LOOP_OUT" "$LOOP_IN" 3 128 | peak)")
    "$B/volctl" "$DEV" 0 >/dev/null; "$B/volctl" "$DEV" mute >/dev/null
    muted=$("$B/rtlat" "$DEV" "$LOOP_OUT" "$LOOP_IN" 3 128 | grep -c 'not found')
    neutral_volume
    detail="channel $LOOP_OUT at -20 dB: $ch1 dB; $other; volume keys: $main dB ($keys); muted: $muted/3 clicks gone"
    if echo "$full" | grep -q '(3/3 clicks)' && [ "$muted" = 3 ] &&
       awk -v a="$ch1" -v b="$ch2" -v c="$main" 'BEGIN { exit !(a > -21 && a < -19 && (b == "skip" || (b > -0.5 && b < 0.5)) && c > -21 && c < -19) }' &&
       echo "$keys" | grep -qE "^volume -20(\\.[0-9]*)? dB, channels$(printf ' 0%.0s' $(seq "$NCH_OUT")) dB"; then
        record PASS "output volume and mute" "$detail"
    else
        record FAIL "output volume and mute" "$detail"
    fi
}
restore_volume() {
    trap - EXIT INT TERM
    [ -n "${SAVED_DB:-}" ] || return 0   # nothing was saved
    local m=unmute ch=0 db ok=1
    [ "$SAVED_MUTE" = 1 ] && m=mute
    "$B/volctl" "$DEV" "$SAVED_DB" >/dev/null || ok=0
    for db in $SAVED_CH; do
        ch=$((ch + 1))
        "$B/volctl" "$DEV" "$db" $ch >/dev/null || ok=0
    done
    "$B/volctl" "$DEV" $m >/dev/null || ok=0
    if [ $ok = 1 ]; then SAVED_DB=; return 0; fi
    # Failed (the box may be unplugged): try once more when the script ends, then give up.
    if [ -z "${RESTORE_RETRY:-}" ] && [ -z "${EXITING:-}" ]; then
        RESTORE_RETRY=1
        trap 'EXITING=1; restore_volume' EXIT
        echo "      could not put the output volume back yet: will try again when the tests end"
    else
        echo "      could not put the output volume back ($SAVED_DB dB, channels $SAVED_CH dB, mute $SAVED_MUTE): set it by hand"
        SAVED_DB=
    fi
    return 1
}

host_pid() { "$ROOT/tools/latency/driver-host.sh" "$DRIVER_BUNDLE" 2>/dev/null; }   # the driver host's pid, or nothing
thru_count() { status | grep -cE "$THRU_RE"; }
# both_thru: every deck with thru on it (none to check without thru). all_usb: every one on USB audio. Each leaves
# the count it judged in nthru or nusb, for a result's detail: a second read could differ.
both_thru() { nthru=$(thru_count); [ "$nthru" = "$NDECKS_THRU" ]; }
# shellcheck disable=SC2329  # called through wait_until or wait_for, by name
all_usb() { nusb=$(usb_count); [ "$nusb" = "$NDECKS_THRU" ]; }
# unknown_messages: each message the box sent that the driver didn't know, since the driver's host started: "note 0x00",
# "report type 0x44", a line each. The driver logs each once a connection, so one from before this run counts too, and
# the run's own log wouldn't have it. Fails if the log can't be read (syslog).
# unknown_since: when the driver's host started, as log show takes it, or nothing if that isn't known. Both ps and date
# in the C locale: date reads the day and month names in its own, so a Mac set to Spanish wouldn't parse ps's English.
unknown_since() {
    LC_ALL=C date -j -f '%a %b %d %T %Y' "$(LC_ALL=C ps -o lstart= -p "$(host_pid)" 2>/dev/null | xargs)" '+%Y-%m-%d %H:%M:%S' 2>/dev/null
}
unknown_messages() {
    local since lines; since=$(unknown_since)
    if [ -n "$since" ]; then set -- --start "$since"; else set -- --last 1h; fi
    lines=$(syslog "subsystem == \"$SUBSYS\" AND eventMessage CONTAINS \"the driver doesn't know: \"" "$@") || return 1
    echo "$lines" |
        sed -nE 's/.* sent a (note|report) .*the driver doesn.t know: (0x[0-9a-f]{2}).*/\1 \2/p' | sed 's/^report /report type /' | sort -u
}
# restore_done: no thru restore pending, by the driver's log. The driver restores thru STOP_WAIT_MS (1 s) after
# the last stream stops, and the status can't show one pending; so the last stream stop in the past 10 s, if
# any, must have "Analogue thru restored" after it. A log that can't be read doesn't show it's done.
# shellcheck disable=SC2329  # called through wait_until or wait_for, by name
restore_done() {
    local lines; lines=$(driver_log_since "$(date -v-10S '+%Y-%m-%d %H:%M:%S')" 'Streaming stopped|Analogue thru restored') || return 1
    case $(echo "$lines" | tail -1) in *"Streaming stopped"*) return 1 ;; esac
}
# shellcheck disable=SC2329  # called through wait_until or wait_for, by name
usb_count() { status | grep -cE "$USB_RE"; }
# The decks on thru, for a result's detail: "both decks on thru, " (or "all 4 ..."), or nothing without thru.
thru_said() { case $NDECKS_THRU in 0) ;; 2) echo "both decks on thru, " ;; *) echo "all $NDECKS_THRU decks on thru, " ;; esac; }
# rate_order: the rates the rate-dependent tests run at, the one the device was found at (orig) first, then the
# others in RATES. set_rate <rate>: the rate set, and the driver's status following within 10 s.
rate_order() { echo "$orig"; for r in $RATES; do [ "$r" = "$orig" ] || echo "$r"; done; }
rate_now() { field 'Sample Rate' | grep -oE '^[0-9]+'; }   # the driver's rate
box_rate() { [ -n "$BOX_RATE_FIELD" ] && field "$BOX_RATE_FIELD" | grep -oE '^[0-9]+'; }   # the box's own, as it reports it
# shellcheck disable=SC2329  # called through wait_until or wait_for, by name
box_at() { [ "$(box_rate)" = "$1" ]; }
rate_is() { [ "$(rate_now)" = "$1" ] && [ "$(box_rate)" = "$1" ]; }   # the driver and the box both at <Hz>
set_rate() {
    "$B/setrate" "$DEV" "$1" >/dev/null &&
        WAIT_S=10 wait_until "the driver to report $1 Hz" sh -c "'$PANEL' status | grep -qE '^  Sample Rate +: $1 Hz'" &&
        sleep 1
}
# not_testable: the box has no audio to test: the panel's status says why (NOT_TESTABLE_RE: no running firmware,
# say), or, for a box in its bootloader when the driver doesn't publish a device, the USB registry shows it
# (on_usb 0). It names what it found, and how to put it right (FW_RESTORE_HINT).
not_testable() {
    local why
    why=$(status | grep -oE "$NOT_TESTABLE_RE" | head -1)
    if [ -n "$why" ]; then why="its status says $why"
    elif on_usb 0; then why="it is in its bootloader"
    else return 1; fi
    echo "not run: the $DEV can't be tested: $why, so it has no audio. To put it right: $FW_RESTORE_HINT."
    return 0
}
# setup_reported: what the box reports of the loopback's setup, if it can: "<what is wrong>|<what to do>", or
# nothing when it's right; always status 0. One problem at a time, the first that matters, with no value in <what is
# wrong> that moves while it's being put right: check_setup prompts again when that text changes. A device block may
# define its own, for a mixer's faders say. This is the default, the input switches: where the box reports them
# (SWITCHES_REPORTED) and the loop goes through one (LOOP_SWITCH), that switch in its second position
# (SWITCH_POSITIONS) puts a preamp in the loop: LOUD_FIX says what to do.
type setup_reported >/dev/null 2>&1 || setup_reported() {
    local a b
    [ "$SWITCHES_REPORTED" -gt 0 ] && [ -n "$LOOP_SWITCH" ] || return 0
    read -r a b <<< "$SWITCH_POSITIONS"
    if [ "$(switch_pos "$LOOP_SWITCH")" = "$b" ]; then
        echo "the $(switch_name "$LOOP_SWITCH") is on $(switch_label "$b"), which clips the loopback's tones|$LOUD_FIX"
    fi
}
# flasher_ready: the flasher can run: its images are installed and it is built; if not, fails saying why.
flasher_ready() {
    [ -d "$FIRMWARE_DIR" ] || { echo "not run: $FLASH_HINT"; return 1; }
    [ -x "$ROOT/$FLASHER" ] || { echo "not run: no ./$FLASHER (make flash)"; return 1; }
}
# flasher_check <text> [option...]: the flasher's --check, run from the repository's top, which reads the box and
# the images and changes nothing. Prints the flasher's last line, or why it couldn't run. Exit 0 if a line of its
# output has <text>, 2 if it couldn't run (flasher_ready), 3 if not but a line has FLASH_NEWER (the box runs
# newer firmware than the image), else 1.
flasher_check() {
    local out
    flasher_ready || return 2
    out=$(cd "$ROOT" && "./$FLASHER" --check "${@:2}" 2>&1)
    printf '%s\n' "$out" | grep . | tail -1
    printf '%s\n' "$out" | grep -qF -- "$1" && return 0
    printf '%s\n' "$out" | grep -qF -- "$FLASH_NEWER" && return 3
    return 1
}
# The volume the settings test leaves before a replug: -20 dB, every channel at 0 dB, muted, as volctl prints it.
VOL_SET="volume -20 dB, channels$(printf ' 0%.0s' $(seq "$NCH_OUT")) dB, mute 1"
# "settings survive a replug", around the idle replug: settings_set before the unplug, settings_check after the
# replug, which prints "PASS|<detail>", "FAIL|<detail>" or "SKIP|<reason>", and settings_restore, which puts
# back what settings_set changed when the replug didn't happen and settings_check never ran. A device block may
# define its own (the Sixty's: its MIDI settings); these are the default, the output volume. settings_set saves
# the user's volume (have_volume=1) and sets VOL_SET; the step puts it back at its end, whatever happened, so the
# default settings_restore does nothing.
type settings_set >/dev/null 2>&1 || settings_set() {
    if save_volume; then
        have_volume=1
        neutral_volume; "$B/volctl" "$DEV" -20 >/dev/null; "$B/volctl" "$DEV" mute >/dev/null
    fi
}
type settings_check >/dev/null 2>&1 || settings_check() {
    local vol
    if [ $have_volume = 1 ]; then
        vol=$("$B/volctl" "$DEV")
        if [ "$vol" = "$VOL_SET" ]; then echo "PASS|volume and mute: $vol"; else echo "FAIL|volume and mute: $vol"; fi
    else
        echo "SKIP|the driver has no output volume controls"
    fi
}
type settings_restore >/dev/null 2>&1 || settings_restore() { :; }
# The loop's gain, in dB, while sinetest plays its tone on LOOP_OUT and listens on LOOP_IN: the input's peak minus
# the output's, from the driver's meters, whose line gives the inputs and then, after ", out", the outputs (as
# many each way as the device has). "noout" if the output's meter didn't see the tone (the box muted, no
# stream, or a driver without the meters).
loop_gain() {
    local m p
    "$B/sinetest" "$DEV" "$LOOP_OUT" "$LOOP_IN" 3 >/dev/null 2>&1 &
    p=$!
    sleep 1
    m=$("$B/meters" "$DEV" 1 2>/dev/null)
    wait "$p" 2>/dev/null
    echo "$m" | awk -v co="$LOOP_OUT" -v ci="$LOOP_IN" '{ sub(/ dB$/, "")
        if (split($0, h, ", out ") != 2) { print "noout"; exit }
        sub(/^in /, "", h[1]); split(h[1], in_, " "); split(h[2], out_, " ")
        i = in_[ci]; o = out_[co]
        if (o == "" || o == "-inf" || o + 0 < -40) { print "noout"; exit }
        if (i == "" || i == "-inf") i = -200
        printf "%.1f\n", i - o }'
}
# The loop's gain against the device's ranges, one line: "OK|<detail>", "ACCEPT|<detail>" (above the range with
# no switch to change, LOUD_FIX ""), "<what is wrong>|<what to do>", or "SKIP|<why>" if it can't be measured.
gain_now() {
    local g lo hi
    g=$(loop_gain)
    read -r lo hi <<< "$LOOP_GAIN_RANGE"
    if [ "$g" = noout ]; then echo "SKIP|the tone didn't show on the $DEV's output meter (the $DEV muted, or a driver without meters)"
    elif awk -v g="$g" -v n="$LOOP_GAIN_NONE" 'BEGIN { exit !(g <= n) }'; then
        echo "no signal through the loopback (gain $g dB)|Connect $LOOPBACK."
    elif awk -v g="$g" -v l="$lo" 'BEGIN { exit !(g < l) }'; then
        echo "a weak signal through the loopback (gain $g dB, not $lo to $hi dB)|Check $LOOPBACK."
    elif [ -n "$LOUD_FIX" ] && awk -v g="$g" -v h="$hi" 'BEGIN { exit !(g > h) }'; then
        echo "the loopback is louder than it should be (gain $g dB, not $lo to $hi dB)|$LOUD_FIX"
    elif awk -v g="$g" -v h="$hi" 'BEGIN { exit !(g > h) }'; then
        echo "ACCEPT|gain $g dB through the loopback, above the expected $lo to $hi dB, with no switch to change"
    else echo "OK|gain $g dB through the loopback (expected $lo to $hi dB)"
    fi
}
# The looped deck's two channels, one line as gain_now's: a different tone on each output at the same time (chancheck),
# and each has to come back on its own input, at the loop's gain, and on no other input. It needs the output at 0 dB.
channels_now() {
    local out lo hi
    # shellcheck disable=SC2086  # LOOP_OUTS: the looped pair's channels, one argument each
    out=$("$B/chancheck" "$DEV" $LOOP_OUTS "$NCH_IN" 2>&1) || { echo "SKIP|chancheck: $(printf '%s\n' "$out" | tail -1)"; return; }
    read -r lo hi <<< "$LOOP_GAIN_RANGE"
    printf '%s\n' "$out" | awk -v ins="$LOOP_INS" -v lo="$lo" -v hi="$hi" -v none="$LOOP_GAIN_NONE" -v stray="$LOOP_STRAY" \
        -v name="$LOOP_NAME" -v loop="$LOOPBACK" -v loud="$LOUD_FIX" '
        function say(what, fix) { print what "|" fix; exit }
        function db(v,   s) { s = sprintf("%.1f", v); return s == "-0.0" ? "0.0" : s }
        # path: "from <output> to <input>", for a prompt about one lead.
        BEGIN { path = loop; sub(/^a stereo cable /, "", path); sub(/, with .*/, "", path); split(ins, own, " "); side[1] = "L"; side[2] = "R"; colour[1] = "white"; colour[2] = "red" }
        /^out [0-9]+:/ { t++; for (i = 3; i <= NF; i++) { g[t, i - 2] = $i + 0; if (i - 2 != own[t] && (far == "" || $i + 0 > far)) far = $i + 0 }; n = NF - 2 }
        END {
            if (t != 2) say("SKIP", "chancheck gave no levels")
            for (t = 1; t <= 2; t++) { o = 3 - t; mine[t] = g[t, own[t]]; silent[t] = (mine[t] <= none); cross[t] = (g[t, own[o]] >= stray)
                wrong[t] = 0; for (c = 1; c <= n; c++) if (c != own[t] && g[t, c] >= stray) { wrong[t] = c; if (c != own[o]) break } }
            if (silent[1] && silent[2] && cross[1] && cross[2])
                say("L and R are swapped: each tone came back on the other channel of " name, "Swap the two leads at one end of the cable, so that L (white) goes to L and R (red) to R.")
            for (t = 1; t <= 2; t++) if (wrong[t])
                say("the " side[t] " tone came back on input channel " wrong[t] (silent[t] ? ", not on " own[t] : " as well as on " own[t]), "Check both leads, " path ".")
            if (silent[1] && silent[2]) say("no signal through the loopback, on L or R", "Connect " loop ".")
            for (t = 1; t <= 2; t++) if (silent[t])
                say(side[t] " is silent: its tone did not come back (gain " db(mine[t]) " dB)", "Check the " side[t] " lead (" colour[t] "), " path ".")
            for (t = 1; t <= 2; t++) if (mine[t] < lo) say("a weak signal on " side[t] " (gain " db(mine[t]) " dB, not " lo " to " hi " dB)", "Check the " side[t] " lead (" colour[t] "), " path ".")
            for (t = 1; t <= 2; t++) if (mine[t] > hi && loud != "") say(side[t] " is louder than it should be (gain " db(mine[t]) " dB, not " lo " to " hi " dB)", loud)
            printf "OK|%s L and R (channels %d and %d): each tone came back on its own input, at %s and %s dB, and on no other input (%.0f dB at most); no other deck is tested\n", name, own[1], own[2], db(mine[1]), db(mine[2]), far
        }'
}
# setup_now: the setup as it is now, in NOW: what the box reports first, then the loop: its gain (GAIN), then both its
# channels (CHANNELS), where both are looped; GAIN and CHANNELS are empty where they weren't measured. The gain comes
# first, as it tells a box that gives no sound at all from a loop with nothing in it; but a problem with both channels
# looped is told by the channels, which name the lead.
setup_now() {
    GAIN=""; CHANNELS=""
    NOW=$(setup_reported 2>/dev/null)
    [ -z "$NOW" ] || return 0
    GAIN=$(gain_now); NOW=$GAIN
    case ${GAIN%%|*} in SKIP) return 0 ;; esac
    [ -z "$LOOP_OUTS" ] || { CHANNELS=$(channels_now); NOW=$CHANNELS; }
}
# check_setup: each problem said once as an instruction, in the shared prompt format, and measured again every 2 s until
# it's right, for up to WAIT_S. The gain in a problem's text moves between measurements, so it's left out to tell whether
# the problem is another one. 0 right, 1 still wrong, 2 it can't be measured; NOW says which.
check_setup() {
    local found said="" t0=$SECONDS
    while :; do
        setup_now; found=${NOW%%|*}
        case $found in OK | ACCEPT) return 0 ;; SKIP) return 2 ;; esac
        if [ "${found%% (gain *}" != "$said" ]; then
            said=${found%% (gain *}
            act setup.fix "${NOW#*|}"; echo "    (found: $found)"
        fi
        [ $((SECONDS - t0)) -lt "$WAIT_S" ] || { echo "still $found after $WAIT_S s"; return 1; }
        sleep 2
    done
}
# loop_open: before each group of loopback tests, the one way to them: the output at full level, whatever the user's
# volume and mute are (saved, set to 0 dB and unmuted, and put back by loop_close, or by a trap if the script is
# interrupted), then the setup they need (check_setup, whose status it gives). A setup still wrong stops nothing: the
# tests show what the loopback does.
loop_open() {
    if save_volume; then have_volume=1; else have_volume=0; fi
    if [ "$VOLUME" = yes ] && { [ $have_volume = 0 ] || ! neutral_volume; }; then
        echo "   (could not set the output to 0 dB, unmuted: the loopback tests may fail for that reason)"
    fi
    check_setup
}
loop_close() { [ $have_volume = 0 ] || restore_volume; }

# ---------------------------------------------------------------------------- 0. preconditions

echo "$DEV hardware tests, $(date)"
# The tools it runs; the Api test only where there is an Api framework (API_NAMES), volctl only where the driver
# has an output volume (VOLUME=yes).
tools=("$PANEL" "$B/rtlat" "$B/sinetest" "$B/setrate" "$DBG" "$B/chrec" "$B/meters" "$B/startcheck" "$B/memload" "$B/devprobe")
[ -n "$API_NAMES" ] && tools+=("$APITEST")
[ -n "$LOOP_OUTS" ] && tools+=("$B/chancheck")
[ "$VOLUME" = yes ] && tools+=("$B/volctl")
for tool in "${tools[@]}"; do
    [ -x "$tool" ] || { echo "missing $tool: run make hwtest (it builds the tools)"; exit 2; }
done
# The installed driver's transaction lists must not cross a memory page: one that does can panic the
# Mac (the SL 2's docs/SL2-AUDIO-ENGINE.md, bug catalogue entry 82). Checked before any stream starts, and
# recorded first in step 1. A FAIL (exit 1), not "not run": validate must not pass such a driver.
if ! txout=$("$ROOT/tools/check-txlists.sh" "$DRIVER_BIN" 2>&1); then
    printf '%s\n' "$txout"
    echo "No test was run: the installed driver failed the check above, which guards against a Mac panic. Install a driver built from this tree (make install)."
    exit 1
fi
# The check passed: a run that stops for want of a box says so too, in a result's form, before its "not run".
tx_passed() { printf '%-4s  %s  (%s)\n' PASS "transaction lists, the installed driver" "${txout#check-txlists: }"; }
# A box that can't be tested (in its bootloader, say): nothing here can run until that is put right.
# The reason comes last, as validate gives a step's last line.
if why=$(not_testable); then
    "$PANEL" status
    tx_passed
    echo "$why"
    exit 2
fi
if ! connected; then
    "$PANEL" status
    tx_passed
    echo "not run: no $DEV connected, or the driver isn't loaded. Connect the $UNIT and run again."
    exit 2
fi
# A debug build accepts the driver's debug commands; errpkts 0 changes nothing.
if "$DBG" errpkts 0 >/dev/null 2>&1; then BUILD=debug; else BUILD=release; fi
tm "build $BUILD"
echo "driver: $BUILD build; firmware $(field 'Firmware Ver'); serial $(field 'Serial Number')"
CONFIG="$DEV${MODEL:+ ($MODEL)}, firmware $(field 'Firmware Ver'), $(field 'Sample Rate'), $(field 'USB Link') link, USB hubs $(field 'USB Hubs'), $BUILD driver, macOS $(sw_vers -productVersion) ($(sw_vers -buildVersion)), $(uname -m)"
# The driver's host process, which the survival checks watch: a crash in the driver restarts it
# (tools/latency/driver-host.sh).
hp=$(host_pid)
if [ -z "$hp" ]; then
    echo "driver host: no \"Core Audio Driver ($DRIVER_BUNDLE)\" process found: the survival checks will fail"
else
    echo "driver host: \"Core Audio Driver ($DRIVER_BUNDLE)\", pid $hp"
fi
# macOS's permission for the microphone, and a first stream, before any test: every section records, or holds a stream.
mic_act() { act setup.microphone "$1" "$MIC_WAIT"; }
mic_say() { echo "$1"; }
if ! mic_open "$B/chrec" "$DEV" 1 -; then
    echo "microphone: $(mic_said)"
    tx_passed
    echo "not run: $(mic_why "the tests" them)"
    exit 2
fi
echo "microphone: $(mic_said)"
# --check-setup: only that, then out.
if [ $SETUP_ONLY = 1 ]; then
    loop_open; rc=$?
    loop_close
    case $rc in
        0) case $NOW in ACCEPT*) echo "the setup is accepted: ${NOW#*|}" ;; *) echo "the setup is right: ${NOW#*|}" ;; esac ;;
        2) echo "not run: ${NOW#*|}" ;;
    esac
    exit $rc
fi
# The driver's log, streamed to a file for the whole run with a sync every second (docs/TEST-DESIGN.md, goal 12),
# beside the run's log; under validate, validate's stream (HWTEST_DRIVER_LOG). A watcher stops the stream once
# this script has ended, however it ends.
if [ -n "${HWTEST_DRIVER_LOG:-}" ]; then
    DRVLOG=$HWTEST_DRIVER_LOG
    echo "driver log: $DRVLOG (validate's)"
else
    DRVLOG="${LOG%.log}-driver.log"
    /usr/bin/log stream --level debug --predicate "subsystem == \"$SUBSYS\"" > "$DRVLOG" 2>&1 </dev/null &
    DRVLOG_PID=$!
    ( while kill -0 $$ 2>/dev/null; do sync; sleep 1; done; kill $DRVLOG_PID 2>/dev/null; sync ) >/dev/null 2>&1 &
    disown $DRVLOG_PID $!   # stopped by the watcher, without bash reporting them as killed
    echo "driver log: $DRVLOG"
fi
[ $BUILD = release ] && echo "(the debug-only tests will be skipped: make install DEBUG=1 installs a debug build)"
# When the person is needed (AT_BOX_*, in the device block): one line, from the times the block has.
if [ $PHYSICAL = 1 ]; then
    after=$([ $BUILD = release ] && echo "$AT_BOX_AFTER_MIN_RELEASE" || echo "$AT_BOX_AFTER_MIN_DEBUG")
    if [ -n "$(not_asked_for)" ] && [ "$(not_asked_for)" != audio ]; then when="after any automatic tests."
    elif [ -z "$AT_BOX_TAKES" ]; then when="after the automatic tests."
    elif asked audio && [ -n "$after" ]; then when="after about $after min of automatic tests. They take about $AT_BOX_TAKES."
    else when="after the automatic tests. They take about $AT_BOX_TAKES."; fi
    echo "The steps at the $UNIT come last, in step 3, $when"
fi
echo

# ---------------------------------------------------------------------------- 1. the box only

# The rate the device is at, which hwtest ends at, and how it is set ("unread" if it can't be read: the tests then take
# the first of RATES).
orig=$("$B/setrate" "$DEV" | grep -oE '[0-9]{5,6}' | head -1); how=$RATE_CONTROL
[ -n "$orig" ] || { orig=${RATES%% *}; how=unread; }

if asked basics; then
    SECTION=basics
    echo "  == Step 1. $UNIT attached, nothing else ($(date +%H:%M:%S))"
    step_mark 1 "$UNIT attached, nothing else"

    # The transaction lists, checked before anything ran (above).
    record PASS "transaction lists, the installed driver" "both slices: x86_64, arm64"

    # The status: connected, the running firmware's version (not Rane's firmware loader's 1.02) and serial
    # number, not in bootloader mode, on a high-speed link.
    fw=$(field 'Firmware Ver'); serial=$(field 'Serial Number'); link=$(field 'USB Link')
    # shellcheck disable=SC2086  # FW_NOT_RUNNING: the versions, one a line
    if [ -n "$fw" ] && ! printf '%s\n' $FW_NOT_RUNNING | grep -qxF "$fw" && [ -n "$serial" ] && [ "$serial" != "N/A" ] &&
       [ "$link" = "high speed" ]; then
        record PASS "status" "firmware $fw, serial $serial, $link"
    else
        record FAIL "status" "firmware '$fw', serial '$serial', link '$link'"
    fi

    # The firmware the box runs is the one the flasher would write: its --check, which reads the box and changes
    # nothing, has nothing to do. SKIP with no flasher (FLASHER "") or nothing it needs (no images installed), and
    # where the box runs newer firmware than the image (FLASH_NEWER). Where the flasher compares only versions
    # (FLASH_COMPARES=version), the detail says so.
    if [ -z "$FLASHER" ]; then
        record SKIP "firmware is the one the flasher would write" "not checked: no flasher check for the $DEV"
    elif ! fc=$(flasher_ready); then
        record SKIP "firmware is the one the flasher would write" "$fc"
    else
        running "the flasher's firmware check $(about "$T_FWCHECK")"
        fc=$(flasher_check "$FLASH_NOTHING" --wait 5); fc_rc=$?
        case $fc_rc in
            0) record PASS "firmware is the one the flasher would write" "$fw, the same as the image ($([ "$FLASH_COMPARES" = version ] && echo version || echo "whole firmware") compared)" ;;
            2) record SKIP "firmware is the one the flasher would write" "$fc" ;;
            3) record SKIP "firmware is the one the flasher would write" "the $UNIT runs newer firmware than the image ($fc)" ;;
            *) record FAIL "firmware is the one the flasher would write" "./$FLASHER --check --wait 5: ${fc:-it printed nothing}" ;;
        esac
        # Its label times the check alone, not the records after it.
        label_end
    fi

    # The Api framework the way Serato calls it: natively, and the x86_64 slice Serato loads. The record is the
    # same in every driver; the detail names this one (API_NAMES), and API_ARGS are its arguments. A device with no
    # Api framework (API_NAMES "") skips both.
    api="${APITEST##*/}${API_ARGS:+ $API_ARGS}"
    if [ -z "$API_NAMES" ]; then
        for t in "Api framework, arm64" "Api framework, x86_64 (Rosetta)"; do record SKIP "$t" "the $DEV has no Api framework"; done
    else
        keep_in "api arm64"
        # shellcheck disable=SC2086  # API_ARGS: the arguments, one each
        "$APITEST" $API_ARGS > "$OUT" 2>&1; rc=$?; kept $rc
        if [ $rc = 0 ]; then record PASS "Api framework, arm64" "$API_NAMES"; else record FAIL "Api framework, arm64" "$API_NAMES, exit $rc from ./$api$KEPT"; fi
        if arch -x86_64 /usr/bin/true 2>/dev/null; then
            keep_in "api x86_64"
            # shellcheck disable=SC2086  # API_ARGS: the arguments, one each
            arch -x86_64 "$APITEST" $API_ARGS > "$OUT" 2>&1; rc=$?; kept $rc
            if [ $rc = 0 ]; then record PASS "Api framework, x86_64 (Rosetta)" "$API_NAMES"
            else record FAIL "Api framework, x86_64 (Rosetta)" "$API_NAMES, exit $rc from arch -x86_64 ./$api$KEPT"; fi
        else
            record SKIP "Api framework, x86_64 (Rosetta)" "$API_NAMES: Rosetta not installed"
        fi
    fi

    # The device's channels as CoreAudio publishes them (devprobe: each scope's streams, summed) against the device
    # block's NCH_IN and NCH_OUT, and the channels a capture stream delivers (chrec, 1 s: "captured <n> frames, <c>
    # channels at <rate> Hz") against NCH_IN.
    probe=$("$B/devprobe" "$DEV" 2>/dev/null)
    chans() { echo "$probe" | grep -E "^  StreamConfiguration \\($1\\) *:" | grep -oE '[0-9]+ch' | awk '{ n += $0 } END { if (NR) print n }'; }
    din=$(chans in); dout=$(chans out)
    cap=$("$B/chrec" "$DEV" 1 "${TMPDIR:-/tmp}/$SLUG-hwtest-chrec.wav" 2>/dev/null | sed -nE 's/^captured [0-9]+ frames, ([0-9]+) channels at .*/\1/p')
    if [ "$din" = "$NCH_IN" ] && [ "$dout" = "$NCH_OUT" ] && [ "$cap" = "$NCH_IN" ]; then
        record PASS "channels" "$NCH_IN in, $NCH_OUT out; a capture stream delivers $cap"
    else
        record FAIL "channels" "the device has ${din:-?} in, ${dout:-?} out, a capture stream delivers ${cap:-?}; the $DEV has $NCH_IN in, $NCH_OUT out"
    fi

    # The rate the device is at. Where the host sets the rate, sample-rate switching: to each other rate and back,
    # the driver's status following each time; hwtest ends at the rate found. Where the box sets it: one of RATES,
    # the driver's and the box's the same, and a change asked of the driver from the Mac refused, the rate staying
    # as it was (setrate's try, in that device's tools). Where the rate is fixed: the driver reports it. A rate that
    # can't be read is a FAIL.
    case $how in
        unread) record FAIL "sample rate" "the driver's rate can't be read (setrate)" ;;
        host)
            ok=1; path=$orig
            for r in $(rate_order | tail -n +2) $orig; do
                "$B/setrate" "$DEV" "$r" >/dev/null
                wait_until "the driver to report $r Hz" sh -c "'$PANEL' status | grep -qE '^  Sample Rate +: $r Hz'" || ok=0
                path="$path -> $r"
            done
            # shellcheck disable=SC2015  # record returns 0, so the second runs only when the test fails (check-package, check 11, checks it)
            [ $ok = 1 ] && record PASS "sample rate" "$path Hz, set on the Mac" || record FAIL "sample rate" "$path Hz: the driver's status didn't follow" ;;
        box)
            other=$(rate_order | sed -n 2p)
            box=$(box_rate)
            try=$("$B/setrate" "$DEV" try "$other" 2>&1); refused=$?
            after=$(rate_now)
            # shellcheck disable=SC2015  # record returns 0, so the second runs only when the test fails (check-package, check 11, checks it)
            case " $RATES " in *" $orig "*) [ "$box" = "$orig" ] && [ $refused = 0 ] && [ "$after" = "$orig" ] ;; *) false ;; esac &&
                record PASS "sample rate" "$orig Hz; the Mac can't change it, only the $UNIT's switch" \
                || record FAIL "sample rate" "driver $orig Hz, $UNIT ${box:-?} Hz, then ${after:-?} Hz (the rates: $RATES Hz); $try" ;;
        fixed)
            # shellcheck disable=SC2015  # record returns 0, so the second runs only when the test fails (check-package, check 11, checks it)
            [ "$orig" = "$RATES" ] && record PASS "sample rate" "$orig Hz, the device's one rate" \
                || record FAIL "sample rate" "the driver reports $orig, not $RATES Hz" ;;
    esac

    # The thru tests read the driver's thru lines as they are ("Analogue thru restored", "Decks routed as before
    # the unplug", "No stream restarted within"), not through LOG_* keys: every driver with thru logs them. A device
    # without thru (NDECKS_THRU=0) skips the tests and the parts of the steps at the box that read them.
    #
    # Every deck with thru between USB audio and analogue thru, by the panel's usb and thru commands (each deck's
    # thru note, Note Off = USB audio, Note On = thru), the status following the box's confirmations each way. It
    # ends on thru, as the box is left with nothing streaming.
    # A stream leaves the decks on USB audio until the driver restores thru, STOP_WAIT_MS (1 s) after it stops. So the
    # test first waits for the restore after the previous test's stream, then for every deck on thru: from there, only
    # the panel's usb command can put them on USB audio.
    if [ "$NDECKS_THRU" = 0 ]; then
        record SKIP "thru switching" "the $DEV has no analogue thru"
    elif why=$(dev_thru_skip); then
        record SKIP "thru switching" "$why"
    else
        WAIT_S=3 wait_until "the thru restore after the previous test's stream" restore_done
        if ! WAIT_S=5 wait_until "every deck with thru on thru before the test" both_thru; then
            record FAIL "thru switching" "not tested: thru on $nthru/$NDECKS_THRU before it, so the decks didn't go back on thru after the previous test's stream"
            "$PANEL" thru >/dev/null
        else
            ok=1
            "$PANEL" usb >/dev/null || ok=0
            WAIT_S=5 wait_until "every deck with thru on USB audio" all_usb || ok=0
            "$PANEL" thru >/dev/null || ok=0
            WAIT_S=5 wait_until "every deck with thru back on thru" both_thru || ok=0
            # shellcheck disable=SC2015  # record returns 0, so the second runs only when the test fails (check-package, check 11, checks it)
            [ $ok = 1 ] && record PASS "thru switching" "USB audio on $nusb, then thru on $nthru" \
                || record FAIL "thru switching" "USB audio on $nusb/$NDECKS_THRU, then thru on $nthru/$NDECKS_THRU"
        fi
    fi

    # A stream stopped and another started within the driver's wait (STOP_WAIT_MS, 1 s), as Serato DJ Pro
    # 2.5.5 does at launch and around a reconnect: the decks must stay on USB audio across the gap, with no
    # thru between the two streams, and go back on thru once the wait has passed with nothing streaming.
    # The routing is read back throughout the two streams (the driver's status, as fast as the panel
    # answers), and the driver's log must show the one thru restore only after the second stream.
    # The restore from the stream before this test (the previous test's, stopped under STOP_WAIT_MS ago) would
    # count as a second one. So the test first waits for that restore, up to 3 s, and then counts the driver's
    # lines from its own first stream start: the log's times are read to the second, so a restore in the second
    # the window opens is still in it.
    if [ "$NDECKS_THRU" = 0 ]; then
        record SKIP "thru held across a stream restart" "the $DEV has no analogue thru"
    else
    WAIT_S=3 wait_until "the thru restore after the previous test's stream" restore_done
    start=$(now)
    samples="${TMPDIR:-/tmp}/$SLUG-hwtest-routing.txt"; : > "$samples"
    "$B/chrec" "$DEV" 3 "${TMPDIR:-/tmp}/$SLUG-hwtest-chrec.wav" >/dev/null 2>&1 &
    first=$!
    sleep 1.5   # the first stream running, its decks on USB audio
    ( while :; do thru_count >> "$samples"; sleep 0.02; done ) &
    poll=$!
    wait $first
    "$B/chrec" "$DEV" 2 "${TMPDIR:-/tmp}/$SLUG-hwtest-chrec.wav" >/dev/null 2>&1
    kill $poll 2>/dev/null; wait $poll 2>/dev/null
    n=$(grep -c . "$samples"); on_thru=$(grep -vc '^0$' "$samples")
    WAIT_S=5 wait_until "both decks on thru after the wait" both_thru; back=$?
    restores=$(driver_log_since "$start" 'Streaming started|Streaming stopped|Analogue thru restored' | awk '/Streaming started/ { s = 1 } s')
    nrest=$(echo "$restores" | grep -c 'Analogue thru restored')
    lastline=$(echo "$restores" | tail -1)
    if [ "$n" -gt 0 ] && [ "$on_thru" = 0 ] && [ $back = 0 ] && [ "$nrest" = 1 ] && echo "$lastline" | grep -q 'Analogue thru restored'; then
        record PASS "thru held across a stream restart" "$n routing reads during the two streams, none on thru; thru restored once, after the second"
    else
        record FAIL "thru held across a stream restart" "$on_thru of $n routing reads on thru; thru restored $nrest time(s), last driver line: ${lastline:-none}; thru after the wait: $([ $back = 0 ] && echo yes || echo no)"
    fi
    fi

    # The same across a rate change mid-stream: the HAL stops and restarts the stream around it, and the decks must
    # stay on USB audio, then go back on thru with nothing streaming. Where the host sets the rate, here
    # (tools/latency/ratechange-thru.sh, which puts the rate back); where the box sets it, in the rate step at the
    # box (step 3), which holds a stream across the change it asks for; a fixed rate has no change.
    if [ "$NDECKS_THRU" = 0 ]; then
        record SKIP "thru held across a rate change" "the $DEV has no analogue thru"
    elif [ "$RATE_CONTROL" = fixed ]; then
        record SKIP "thru held across a rate change" "the $DEV's rate is fixed"
    elif [ "$RATE_CONTROL" = host ]; then
        running "thru held across a rate change $(about "$T_RATETHRU")"
        keep_in "thru held across a rate change"
        "$ROOT/tools/latency/ratechange-thru.sh" > "$OUT" 2>&1; rc=$?
        detail=$(grep -vxE 'PASS|FAIL' "$OUT" | tail -1); kept $((rc % 2))
        case $rc in
            0) record PASS "thru held across a rate change" "$detail" ;;
            2) record SKIP "thru held across a rate change" "$detail" ;;
            *) record FAIL "thru held across a rate change" "$detail$KEPT" ;;
        esac
    fi

    # The input safety offset setting: set 2 ms with nothing streaming, and the driver must set the device
    # up again with it (the status reports what CoreAudio is using); then put the setting back.
    # The panel prints the setting exactly (to the microsecond), so it is put back exactly.
    orig_ms=$("$PANEL" safety | grep -oE '[0-9]+(\.[0-9]+)? ms' | head -1 | cut -d' ' -f1)
    if [ -z "$orig_ms" ]; then
        record FAIL "input safety offset setting" "${PANEL##*/} safety: no setting"
    else
        ok=1
        "$PANEL" safety 2 >/dev/null || ok=0
        WAIT_S=5 wait_until "the driver to use 2 ms" sh -c "'$PANEL' status | grep -q 'Input Safety  : 2 ms'" || ok=0
        "$PANEL" safety "$orig_ms" >/dev/null || ok=0
        WAIT_S=5 wait_until "the driver to use $orig_ms ms again" sh -c "'$PANEL' status | grep -q 'Input Safety  : $orig_ms ms'" || ok=0
        # shellcheck disable=SC2015  # record returns 0, so the second runs only when the test fails (check-package, check 11, checks it)
        [ $ok = 1 ] && record PASS "input safety offset setting" "2 ms, then back to $orig_ms ms" \
                    || record FAIL "input safety offset setting" "status: $(field 'Input Safety')"
    fi

    # The early capture read: after 3 s of capture (any input, no cable needed), the driver
    # must judge it working, and no input must have come late during it (the count of late input runs from
    # when the box connected, so compare before and after; the offset set above started it again). On a USB 2 (EHCI) controller it isn't possible, the
    # driver says so, and the input has a longer offset instead: the status says whether the offset in use allows for it
    # (at least the driver's own for that controller).
    late0=$(field 'Input Late')
    "$B/chrec" "$DEV" 3 "${TMPDIR:-/tmp}/$SLUG-hwtest-chrec.wav" >/dev/null 2>&1
    er=$(field 'Early Read'); late1=$(field 'Input Late')
    late=$(( ${late1:-0} - ${late0:-0} ))
    if [ "$er" = "working" ] && [ -n "$late1" ] && [ "$late" = 0 ]; then
        record PASS "early capture read working" "USB hubs: $(field 'USB Hubs')"
    elif [ "${er#not possible on this Mac}" != "$er" ] && [ "${er%allows for it)}" != "$er" ] && [ -n "$late1" ] && [ "$late" = 0 ]; then
        record PASS "early capture read working" "$er; input safety offset $(field 'Input Safety')"
    else
        record FAIL "early capture read working" "early read '$er', input late '$late' times"
    fi
    tell busy yes   # the device's own tests can change a setting the box keeps: not stopped in the middle
    dev_box_tests
    tell busy ""
    echo
fi

# ---------------------------------------------------------------------------- 2. loopback

if asked audio; then
    SECTION=audio
    echo "  == Step 2. loopback ($(date +%H:%M:%S))"
    step_mark 2 "loopback"
    # The setup they need, and the output at full level.
    loop_open

    # The loop's gain first: the cable in, and no preamp in the loop. As loop_open measured it last.
    lg=${GAIN:-$(gain_now)}
    case ${lg%%|*} in
        OK | ACCEPT) record PASS "loopback gain" "${lg#*|}" ;;
        SKIP) record SKIP "loopback gain" "${lg#*|}" ;;
        *) record FAIL "loopback gain" "${lg%%|*}: ${lg#*|}" ;;
    esac

    # Both channels of the looped deck: each output on its own input, and on no other. The tests after this use one
    # channel, as every channel travels in the same packets, so nothing else would show one that is silent, swapped or
    # in another's place. Both leads were asked for, so a silent one is a FAIL.
    if [ -z "$LOOP_OUTS" ]; then record SKIP "loopback channels" "only one channel is looped"
    else
        lc=${CHANNELS:-$(channels_now)}
        case ${lc%%|*} in
            OK) record PASS "loopback channels" "${lc#*|}" ;;
            SKIP) record FAIL "loopback channels" "not measured: ${lc#*|}" ;;
            *) record FAIL "loopback channels" "${lc%%|*}. ${lc#*|} If the leads are right, it's the driver or the $UNIT." ;;
        esac
    fi

    # A stream as the community test kit runs it (docs/COMMUNITY-TESTING.md): the panel's stream plays a quiet
    # tone (-30 dBFS) on the looped-back pair (LOOP_PAIR) for 5 s and prints each input pair's peak every second
    # ("   2 s  inputs (dBFS):  LEFT DECK -31.2  RIGHT DECK silent"). The pair whose name's first word is
    # LOOP_PAIR_IN must carry the tone in every second after the first (above -45 dBFS), and no input may be NaN.
    # It runs where the device block sets PANEL_STREAM=yes.
    if [ "$PANEL_STREAM" = yes ]; then
        running "input peaks, the panel's stream $(about "$T_PEAKS")"
        out=$("$PANEL" stream 5 "$LOOP_PAIR" 2>&1); rc=$?
        peaks=$(echo "$out" | awk -v want="$LOOP_PAIR_IN" '/^ *[0-9]+ s  inputs/ {
                n++; m = split($0, f, "  +")
                for (i = 1; i <= m; i++) {
                    if (f[i] !~ / (silent|NaN|-?[0-9.]+)$/ || f[i] ~ /^ *[0-9]+ s$/) continue
                    v = f[i]; sub(/.* /, "", v); name = f[i]; sub(/ [^ ]*$/, "", name)
                    if (v == "NaN") nan++
                    split(name, w, " "); if (toupper(w[1]) != toupper(want) || n == 1) continue
                    k++; if (v == "silent" || v == "NaN" || v + 0 <= -45) low++
                    if (v != "silent" && v != "NaN") { if (!seen || v + 0 < lo) lo = v + 0; if (!seen || v + 0 > hi) hi = v + 0; seen = 1 } } }
            END { printf "%d %d %d %d %.1f %.1f", n, k, low + 0, nan + 0, lo, hi }')
        read -r n k low nan lo hi <<< "$peaks"
        if [ $rc = 0 ] && [ "$k" -ge 3 ] && [ "$low" = 0 ] && [ "$nan" = 0 ]; then
            record PASS "input peaks" "$LOOP_NAME at $lo to $hi dBFS over $k s, the tone played at -30; no NaN"
        else
            record FAIL "input peaks" "exit $rc; $LOOP_NAME low in $low of $k s, $nan NaN; last: $(echo "$out" | tail -1)"
        fi
    else
        record SKIP "input peaks" "PANEL_STREAM is no in this driver's device block"
    fi

    # rate_tests <rate>: the loopback tests whose result depends on the rate, at that rate (already set). Each
    # result's detail starts with the rate.
    rate_tests() {
        local r=$1 out ok detail raw lat rt buf line h odd start sine er gap diff short margin hook starts seen sc balanced name rc
        # What sinetest found, from its output in OUT: "1 glitch, at 12.345 s (09:31:19.6)", or its last line if it
        # gave no result; and, after a failure on a debug build, the playback packets that USB reports as failed
        # since <start>.
        found() { local f; f=$(sed -n 's/^FOUND: //p' "$OUT"); echo "${f:-$(tail -1 "$OUT")}"; }
        lost() { driver_log_since "$1" 'playback packets failed on USB' | tail -1 | sed -nE 's/.*playback packets failed on USB ([0-9]+) of .*/, \1 playback packets failed on USB/p'; }
        # Three streams in a row, each starting cleanly and finding all its clicks.
        running "restarts, $r Hz $(about "$T_RESTARTS")"
        keep_in "restarts $r"
        "$ROOT/tools/latency/restartcheck.sh" > "$OUT" 2>&1; rc=$?; kept $rc
        if [ $rc = 0 ]; then record PASS "restarts" "$r Hz"
        else
            # Its reasons: a stream without all its clicks, its own FAIL lines, or why it didn't run.
            detail=$(grep -E '^(FAIL: |not run: )|^stream [0-9]+: ' "$OUT" | grep -v '(4/4 clicks)' | sed 's/^FAIL: //' | paste -sd ';' - | sed 's/;/; /g')
            record FAIL "restarts" "$r Hz: ${detail:-exit $rc}$KEPT"
        fi

        # A stream that plays a tone, then a silent one: the silent one's input must be silent. When capture
        # restarts, the box sends the end of the previous stream's audio again first; the driver discards it.
        running "stale audio at stream start, $r Hz $(about "$T_STALE")"
        keep_in "stale audio $r"
        "$B/startcheck" "$DEV" "$LOOP_OUT" "$LOOP_IN" 10 > "$OUT" 2>&1
        out=$(grep RESULT "$OUT" || tail -1 "$OUT"); ok=1
        echo "$out" | grep -q 'RESULT: 0 of' && ok=0
        kept $ok
        # shellcheck disable=SC2015  # record returns 0, so the second runs only when the test fails (check-package, check 11, checks it)
        [ $ok = 0 ] && record PASS "no stale audio at stream start" "$r Hz: ${out#RESULT: }" \
            || record FAIL "no stale audio at stream start" "$r Hz: ${out#RESULT: }$KEPT"

        # A 30 s glitch test with the Mac idle.
        running "glitch test, $r Hz (30 s)"
        keep_in "glitch test $r"; start=$(now)
        "$B/sinetest" "$DEV" "$LOOP_OUT" "$LOOP_IN" 30 128 "${OUT%.txt}-samples.txt" > "$OUT" 2>&1
        if grep -q 'RESULT: 0 glitches, 0 level drops' "$OUT"; then
            kept 0; record PASS "glitch test, 30 s, no heartbeat" "$r Hz"
        else
            kept 1; record FAIL "glitch test, 30 s, no heartbeat" "$r Hz: $(found)$(lost "$start")$KEPT"
        fi

        # Idle and under memload (the memory system loaded, not only the cores), with the driver's counters:
        # a debug build only.
        if [ $BUILD = debug ]; then
            running "glitch test idle and under memory load, $r Hz $(about "$T_DPTEST")"
            keep_in "dptest $r"
            "$ROOT/tools/latency/dptest.sh" 30 "${OUT%.txt}" > "$OUT" 2>&1; rc=$?
            # Its last line before PASS or FAIL: what each half found, and when.
            detail=$(grep -vxE 'PASS|FAIL' "$OUT" | tail -1); kept $rc
            if [ $rc = 0 ]; then record PASS "glitch test idle + loaded (dptest)" "$r Hz"
            else record FAIL "glitch test idle + loaded (dptest)" "$r Hz: $detail$KEPT"; fi
        fi

        # IO buffer sizes: every click found at each, and the round trip measured (45 is 1 ms at 44.1 kHz).
        # Records what each size gives, and in a debug build the samples the driver had too late to send at each: a
        # click can come back with some of its neighbours missing.
        running "IO buffer sizes, 7 sizes, $r Hz $(about "$T_IO_SIZES")"
        ok=1; detail=""; raw="$KEEP-io-buffer-sizes-$r.txt"; : > "$raw"; start=$(now)
        for buf in 32 45 48 64 128 256 512; do
            # rtlat's whole output kept for each size, then its result line read from it.
            out=$("$B/rtlat" "$DEV" "$LOOP_OUT" "$LOOP_IN" 4 "$buf" 2>&1)
            printf '== %s Hz, IO buffer %s frames\n%s\n\n' "$r" "$buf" "$out" >> "$raw"
            lat=$(echo "$out" | grep -E 'mean|not found' | head -1)
            rt=$(echo "$lat" | grep -oE 'DVS round trip est\. [0-9.]+' | grep -oE '[0-9.]+$')
            echo "$lat" | grep -q '(4/4 clicks)' || { ok=0; rt="FAIL"; }
            detail="$detail $buf:${rt:-?}"
        done
        if [ $BUILD = debug ]; then
            # The streams' result lines, the last 7, one for each size in order.
            late=$(driver_log_since "$start" 'DBG dp result' | tail -7 | sed -nE 's/.* late ([0-9]+), .*/\1/p' |
                awk 'BEGIN { split("32 45 48 64 128 256 512", b, " ") } $1 > 0 { printf "%s%s at %s", (s++ ? ", " : ""), $1, b[NR] }
                     END { print (NR != 7 ? "not known: " NR " of 7 results in the log" : s ? "" : "none") }')
            detail="$detail; samples sent too late: $late"
        fi
        # shellcheck disable=SC2015  # record returns 0, so the second runs only when the test fails (check-package, check 11, checks it)
        [ $ok = 1 ] && record PASS "IO buffer sizes" "$r Hz, round trip ms:$detail" \
            || record FAIL "IO buffer sizes" "$r Hz, round trip ms:$detail; rtlat's output: $raw"

        [ $BUILD = debug ] || return 0
        # The box's capture packet sizes (debug build): how many frames each microframe's packet carries. The
        # playback packet sizes are steered to match them (implicit feedback), so they must be the ones expected:
        # the rate's frames per microframe (8000 a second), both whole numbers around it where it isn't one (5
        # and 6 at 44.1 kHz, 5.5125 on average); where it is one (6 at 48 kHz, 12 at 96 kHz), that size and the
        # odd one either side, where the box corrects its clock against the bus's. Those corrections balance: the
        # +1 packets less the -1 ones are the frames the box's clock gained on the bus's, which two crystals keep
        # within a few hundred ppm. So the net may be at most 250 ppm of the stream's frames (seen: up to about
        # 100, on an SL 2 at 48 kHz), and the odd ones at most 5% of the packets (seen: up to about 1%, balanced,
        # on an SL 4 at 96 kHz); a one-sided or larger split is a fault. No packet may be outside those sizes
        # ("not live", cap_bytes_live; the stream's discarded first transfer isn't counted): the driver fills
        # each with silence.
        running "capture packet sizes, $r Hz $(about "$T_PACKETS")"
        start=$(now)
        "$B/sinetest" "$DEV" "$LOOP_OUT" "$LOOP_IN" 3 128 >/dev/null 2>&1
        line=$(driver_log_since "$start" 'DBG capture packet sizes' | head -1)
        h=$(echo "$line" | sed -E 's/.*\(frames:packets\): *//; s/ *\|.*//')
        odd=$(echo "$line" | sed -nE 's/.*\| not live: ([0-9]+).*/\1/p')
        # split: where the rate's frames per microframe are whole, the odd ones' share and the net, for the result.
        if [ "$odd" = 0 ] && split=$(awk -v h="$h" -v r="$r" 'BEGIN { f = r / 8000; n = split(h, kv, " ")
                if (f != int(f)) { lo = int(f); exit !(n == 2 && kv[1] ~ ("^" lo ":[0-9]+$") && kv[2] ~ ("^" (lo + 1) ":[0-9]+$")) }
                main = 0; minus = 0; plus = 0
                for (i = 1; i <= n; i++) { split(kv[i], p, ":")
                    if (p[1] == f) main += p[2]; else if (p[1] == f - 1) minus += p[2]; else if (p[1] == f + 1) plus += p[2]; else exit 1 }
                frames = main * f + minus * (f - 1) + plus * (f + 1); net = plus - minus; if (net < 0) net = -net
                if (main == 0) exit 1
                printf "; %.2f%% one frame off, net %d ppm", 100 * (minus + plus) / (main + minus + plus), 1e6 * net / frames
                exit !(minus + plus <= (main + minus + plus) * 5 / 100 && net <= frames * 250 / 1e6) }'); then
            record PASS "capture packet sizes" "$r Hz: ${h:-none}$split, not live ${odd:-?}"
        else
            record FAIL "capture packet sizes" "$r Hz: ${h:-none}${split:-}, not live ${odd:-?}"
        fi
        # The same stream's pad bytes (the low byte of each 32-bit capture sample, under the 24 bits of audio; the
        # tone makes the audio bytes non-zero): the box must write every one as 0. A device whose samples have no
        # pad byte (PAD_BYTE no) skips it.
        if [ "$PAD_BYTE" != yes ]; then
            record SKIP "capture pad byte is 0" "$r Hz: the $DEV's capture samples have no pad byte"
        else
            padnz=$(echo "$line" | sed -nE 's/.*\| pad byte not 0: ([0-9]+) of ([0-9]+) samples.*/\1/p')
            padn=$(echo "$line" | sed -nE 's/.*\| pad byte not 0: ([0-9]+) of ([0-9]+) samples.*/\2/p')
            if [ "$padnz" = 0 ] && [ "${padn:-0}" -gt 0 ]; then
                record PASS "capture pad byte is 0" "$r Hz: $padn samples"
            else
                record FAIL "capture pad byte is 0" "$r Hz: ${padnz:-?} of ${padn:-?} samples not 0"
            fi
        fi

        # The early capture read (debug build): a 20 ms stall in USB completion delivery, 3 s into a 10 s
        # glitch test at a 64-frame buffer, must make no gap (ReadInput takes the packets from the queued
        # buffers, not from the late completions), and the driver's early-read counters must show no frame
        # placed differently from the completion and none missing when ReadInput asked for it.
        # Not on a controller where the early read isn't possible (USB 2, EHCI): input held up by a stall reaches the HAL late
        # there, as silence, whatever the driver does, so the test would only measure that.
        er_status=$(field 'Early Read')
        if [ "${er_status#not possible on this Mac}" != "$er_status" ]; then
            record SKIP "early capture read" "$r Hz: $er_status"
        else
        running "early capture read under a 20 ms stall, $r Hz $(about "$T_EARLY")"
        start=$(now)
        ( sleep 3; "$DBG" stall 20 >/dev/null ) &
        keep_in "early capture read $r"
        "$B/sinetest" "$DEV" "$LOOP_OUT" "$LOOP_IN" 10 64 "${OUT%.txt}-samples.txt" > "$OUT" 2>&1; wait
        sine=$(grep RESULT "$OUT")
        er=$(driver_log_since "$start" 'DBG early read result' | head -1)
        gap=$(driver_log_since "$start" 'Capture: [0-9]+ ms not captured' | head -1)
        diff=$(echo "$er" | grep -oE 'completion found [0-9]+ different' | grep -oE '[0-9]+')
        short=$(echo "$er" | grep -oE 'SILENCE \(not captured yet\) [0-9]+' | grep -oE '[0-9]+$')
        margin=$(echo "$er" | grep -oE 'least margin -?[0-9.]+ ms')
        if echo "$sine" | grep -q ' 0 glitches' && [ -z "$gap" ] && [ "${diff:-x}" = 0 ] && [ "${short:-x}" = 0 ]; then
            kept 0; record PASS "early capture read" "$r Hz: 20 ms stall, no gap; $margin"
        else
            kept 1; record FAIL "early capture read" "$r Hz: $(found), different ${diff:-?}, missing ${short:-?}, ${gap:-no gap logged}$KEPT"
        fi
        fi

        # The fault hooks (debug build), each injected 3 s into a 10 s glitch test: a 300 ms stall in USB
        # completion delivery, longer than any of the drivers' capture queues (the driver must fill the gap with
        # silence and log it), and 20 errored
        # capture packets (the driver must take them, and playback must stay matched to capture: sent -
        # captured within +-2 frames of the driver's reserve at the end, DP_RESERVE, 2 in every driver). Either way the stream runs to the end, never restarted.
        running "fault hooks: a USB stall, errored capture packets, $r Hz $(about "$T_FAULTS")"
        for hook in "stall 300" "errpkts 20"; do
            start=$(now)
            # shellcheck disable=SC2086  # hook: the debug command and its argument
            ( sleep 3; "$DBG" $hook >/dev/null ) &
            keep_in "fault hook $hook $r"
            "$B/sinetest" "$DEV" "$LOOP_OUT" "$LOOP_IN" 10 128 > "$OUT" 2>&1; wait
            sine=$(grep RESULT "$OUT")
            starts=$(driver_log_since "$start" 'Streaming started' | wc -l | tr -d ' ')
            if [ "$hook" = "stall 300" ]; then
                name="fault hook: USB stall"
                seen=$(driver_log_since "$start" 'Capture: [0-9]+ ms not captured' | head -1)
                balanced=1
            else
                name="fault hook: errored capture packets"
                seen=$(driver_log_since "$start" 'capture packets treated as errored' | head -1)
                sc=$(driver_log_since "$start" 'dp result' | grep -oE 'sent-captured now -?[0-9.]+' | head -1 | grep -oE '[-0-9.]+$')
                balanced=$(awk -v v="${sc:-99}" 'BEGIN { print (v >= 2 - 2 && v <= 2 + 2) ? 1 : 0 }')
                seen="$seen; sent-captured ${sc:-?}"
            fi
            if [ -n "$sine" ] && [ -n "${seen%%;*}" ] && [ "$balanced" = 1 ] && [ "$starts" -le 1 ]; then
                kept 0; record PASS "$name" "$r Hz: $seen"
            else
                kept 1; record FAIL "$name" "$r Hz: ${sine:-$(tail -1 "$OUT")}, log '$seen', $starts stream starts$KEPT"
            fi
        done
    }

    # The rate-dependent tests. Where the host sets the rate: at each rate the device has (rate_order: the rate
    # it was found at first, then the others), and the rate put back where it was found; a rate the driver
    # doesn't report fails them there. Otherwise at the rate found (where the box sets it, step 3 runs them
    # again at the rate set there).
    if [ $RATE_CONTROL = host ]; then
        for r in $(rate_order); do
            if set_rate "$r"; then
                rate_tests "$r"
            else
                for t in "restarts" "no stale audio at stream start" "glitch test, 30 s, no heartbeat" "IO buffer sizes"; do
                    record FAIL "$t" "$r Hz: the driver didn't report the rate within 10 s"
                done
            fi
        done
        set_rate "$orig" || echo "      could not put the rate back to $orig Hz: set it in Audio MIDI Setup"
    else
        rate_tests "$orig"
    fi
    if [ $BUILD = release ]; then
        for t in "glitch test idle + loaded (dptest)" "capture packet sizes" "capture pad byte is 0" "early capture read" "fault hook: USB stall" "fault hook: errored capture packets"; do
            record SKIP "$t" "release build (make install DEBUG=1)"
        done
    fi

    if [ $VOLUME = no ]; then
        :
    elif [ $have_volume = 1 ]; then
        volume_check
    else
        record FAIL "output volume and mute" "the driver has no output volume controls (volctl)"
    fi

    # The level meters (which the control panel shows): while sinetest plays its 0.4 tone
    # (-8 dB) on the looped-back output, that output must read -8 dB +-1, its input must clearly get it
    # (the loopback), and the other outputs, which nothing plays to, must be silent.
    "$B/sinetest" "$DEV" "$LOOP_OUT" "$LOOP_IN" 4 128 >/dev/null 2>&1 &
    sine=$!
    sleep 1.5
    m=$("$B/meters" "$DEV" 1.5)
    wait $sine
    if awk -v m="$m" -v lo="$LOOP_OUT" -v li="$LOOP_IN" -v ni="$NCH_IN" -v no="$NCH_OUT" 'BEGIN {
            gsub(/in |, out | dB/, " ", m); n = split(m, v, " ")
            if (n != ni + no) exit 1
            for (i = ni + 1; i <= ni + no; i++) if (i != ni + lo && v[i] != "-inf" && v[i] + 0 > -60) exit 1
            exit !(v[ni + lo] + 0 > -9 && v[ni + lo] + 0 < -7 && v[li] != "-inf" && v[li] + 0 > -20) }'; then
        record PASS "level meters" "$m"
    else
        record FAIL "level meters" "${m:-no reading}"
    fi

    # The early read reported not working (debug build): with the early reader switched off (as on a
    # Mac where it can't work), a stream must judge it not working, and leave the input safety offset
    # alone; setting the setting again has the next stream judge it afresh.
    er=$(field 'Early Read')
    if [ $BUILD = debug ] && [ "${er#not possible on this Mac}" != "$er" ]; then
        record SKIP "early read reported not working" "$er"
    elif [ $BUILD = debug ]; then
        set_ms=$("$PANEL" safety | grep -oE '[0-9]+(\.[0-9]+)? ms' | head -1 | cut -d' ' -f1)
        "$DBG" noearly 1 >/dev/null
        "$B/sinetest" "$DEV" "$LOOP_OUT" "$LOOP_IN" 3 64 >/dev/null 2>&1
        "$DBG" noearly 0 >/dev/null
        er=$(field 'Early Read'); safety=$(field 'Input Safety')
        "$PANEL" safety "$set_ms" >/dev/null
        WAIT_S=5 wait_until "the judgement cleared" sh -c "'$PANEL' status | grep -q 'Early Read    : not judged yet'"; cleared=$?
        if [ "${er#NOT WORKING}" != "$er" ] && [ "$safety" = "$("$PANEL" status | sed -nE 's/^  Input Safety *: *//p')" ] && [ $cleared = 0 ]; then
            record PASS "early read reported not working" "offset left at $safety; judged afresh after setting it"
        else
            record FAIL "early read reported not working" "early read '$er', offset '$safety', cleared $([ $cleared = 0 ] && echo yes || echo no)"
        fi
    else
        record SKIP "early read reported not working" "release build (make install DEBUG=1)"
    fi

    dev_loop_tests
    loop_close
fi

if asked basics; then
    SECTION=basics
    # Streams stopped while the early capture read runs (debug build; no cable needed): stopstress.sh's 50 short
    # capture streams, each stopped after a 20 ms USB stall, every one recording and the driver's host process
    # surviving them all.
    if [ $BUILD = debug ]; then
        running "streams stopped under stress, 50 $(about "$T_STOPS")"
        keep_in "stops under stress"
        "$ROOT/tools/latency/stopstress.sh" > "$OUT" 2>&1; rc=$?
        detail=$(head -1 "$OUT"); kept $((rc % 2))
        case $rc in
            0) record PASS "stops under stress" "$detail" ;;
            2) record SKIP "stops under stress" "$detail" ;;
            *) record FAIL "stops under stress" "$detail$KEPT" ;;
        esac
    else
        record SKIP "stops under stress" "release build (make install DEBUG=1)"
    fi
fi
if asked basics audio; then echo; fi

# ---------------------------------------------------------------------------- 3. physical steps

if [ $PHYSICAL = 1 ]; then
    echo "  == Step 3. steps at the $UNIT ($(date +%H:%M:%S))"
    step_mark 3 "steps at the $UNIT"
fi
# The tests that need somebody, in the sections chosen.
PHYSICAL_TESTS=()
if asked switches; then
    [ $RATE_CONTROL = box ] && PHYSICAL_TESTS+=("the rate set at the box followed")
    [ $RATE_CONTROL = box ] && [ "$NDECKS_THRU" != 0 ] && PHYSICAL_TESTS+=("thru held across a rate change")
    [ "$SWITCHES_REPORTED" -gt 0 ] && PHYSICAL_TESTS+=("input switches reported")
fi
# A device with no switch its driver can see, whose rate isn't set on it, and with no steps of its own.
if asked switches && [ ${#PHYSICAL_TESTS[@]} = 0 ] && [[ "$(declare -f dev_phys_tests | tr -d ' \n')" =~ ^dev_phys_tests\(\)\{:\;?\}$ ]]; then absent switches; fi
asked sleep && PHYSICAL_TESTS+=("after the Mac sleeps")
if asked replug; then
    PHYSICAL_TESTS+=("unplug and replug, idle" "settings survive a replug" "unplug and replug, mid-stream" "status reads after a replug")
    [ -n "$FLASHER" ] && PHYSICAL_TESTS+=("check while unplugged")
fi
# There is no separate gate: the first step at the box that runs waits GATE_S for someone to walk there
# (step_wait), every later one WAIT_S. gate_missed <what wasn't seen>: nobody came, so every step at the box not
# yet recorded is skipped, and the rest don't run (nobody=1).
nobody=0
step_wait() { [ $at_box = 1 ] && echo "$WAIT_S" || echo "$GATE_S"; }
gate_missed() {
    local t r
    tm "at_box_skipped nobody at the box"; tell nobody yes
    nobody=1; nobody_why="nobody at the $UNIT: $1 seen within ${GATE_S} s"
    for t in ${PHYSICAL_TESTS[@]+"${PHYSICAL_TESTS[@]}"}; do
        for r in ${RESULTS[@]+"${RESULTS[@]}"}; do case "$r" in *"|$t|"*) continue 2 ;; esac; done
        left_undone "$t" "$nobody_why"
    done
    # Every section that needs somebody, not only the one its first step was in.
    for t in switches sleep replug; do asked $t && undone $t; done
}
read -r SW_A SW_B <<< "$SWITCH_POSITIONS"
# The stream held across the rate change at the box ("thru held across a rate change", where the box sets the
# rate and has thru): rate_thru_start starts it (chrec, keeping nothing, for as long as the gate and the driver's
# follow can take) and reads the decks' routing throughout; rate_thru_stop ends both; rate_thru_end <followed: 1
# or 0> ends them 2 s after the driver followed, so the stream the HAL restarts runs a moment at the new rate, and
# records the result: no routing read on thru while it ran, one thru restore after it, and every deck back on
# thru within 5 s.
rate_thru_start() {
    WAIT_S=3 wait_until "the thru restore after the previous test's stream" restore_done
    rt_samples="${TMPDIR:-/tmp}/$SLUG-hwtest-ratethru.txt"; : > "$rt_samples"
    "$B/chrec" "$DEV" $((GATE_S + 60)) - >/dev/null 2>&1 &
    rt_rec=$!
    sleep 1.5   # the stream running, its decks on USB audio
    ( while :; do thru_count >> "$rt_samples"; sleep 0.05; done ) &
    rt_poll=$!
}
rate_thru_stop() {
    # A stream that ended by itself (the HAL stopped it, or chrec stopped at the change) is a fault in itself.
    if kill -0 "$rt_rec" 2>/dev/null; then rt_ended=""; kill "$rt_rec" 2>/dev/null; wait "$rt_rec" 2>/dev/null
    else wait "$rt_rec" 2>/dev/null; rt_ended="the stream ended by itself (chrec exit $?)"; fi
    kill "$rt_poll" 2>/dev/null; wait "$rt_poll" 2>/dev/null
}
rate_thru_end() {
    local stop n on back nrest
    # The restarted stream a moment at the new rate, then the stream and the reads stopped.
    [ "$1" = 1 ] && sleep 2
    rate_thru_stop
    stop=$(now)
    n=$(grep -c . "$rt_samples"); on=$(grep -vc '^0$' "$rt_samples")
    # Thru back with nothing streaming, restored once.
    WAIT_S=5 wait_until "every deck on thru after the stream" both_thru; back=$?
    nrest=$(driver_log_since "$stop" 'Analogue thru restored' | grep -c .)
    if [ "$1" != 1 ]; then
        record FAIL "thru held across a rate change" "the driver didn't follow the $UNIT to $new Hz within 30 s; $on of $n routing reads on thru"
    elif [ -n "$rt_ended" ]; then
        record FAIL "thru held across a rate change" "$rt_ended; $on of $n routing reads on thru"
    elif [ "$n" -gt 0 ] && [ "$on" = 0 ] && [ $back = 0 ] && [ "$nrest" = 1 ]; then
        record PASS "thru held across a rate change" "$orig -> $new Hz, set on the $UNIT, while a stream ran: $n routing reads, none on thru; thru restored once, after it"
    else
        record FAIL "thru held across a rate change" "$orig -> $new Hz, set on the $UNIT: $on of $n routing reads on thru; thru restored $nrest time(s) after the stream; thru within 5 s: $([ $back = 0 ] && echo yes || echo no)"
    fi
}
at_box=0
if [ $PHYSICAL = 1 ]; then
    SECTION=switches
    # With other boxes: the steps at each in turn, the first wait as long as validate-together says (the gate for
    # the first box, WAIT_S once someone has acted), or none where nobody came to the first.
    meet at-the-box; turn at-the-box
    case $SAID in '') ;; nobody) gate_missed "no change at the first box" ;; *) GATE_S=$SAID ;; esac
    at_box_mark prompt
    # Where the box sets the rate: its rate switch (RATE_SWITCH; the prompt also says where it is,
    # RATE_SWITCH_WHERE), set to the other rate. The box reports the change and switches its clock, and the
    # driver must follow, the status showing the driver and the box at the new rate. It is the gate: it waits long enough for someone to walk to the box, and if nobody sets it,
    # every step at the box is skipped with that reason. The box's own rate report (Box Rate) tells a switch
    # nobody set from a driver not following. The run stays at the new rate: the rate-dependent tests run
    # there after the last step at the box. With thru, a stream runs across the change, and the decks must stay
    # on USB audio through it ("thru held across a rate change": rate_thru_start); the prompt is the same.
    # The box is read before it's asked for: one no longer at the rate the run began at was changed since, so it's put
    # back first. Else the change waited for would be there already, and pass with nobody at the box.
    if asked switches && [ $RATE_CONTROL = box ] && [ $nobody = 0 ]; then
        new=$(rate_order | sed -n 2p); stuck=""; at=$(box_rate)
        if [ -n "$at" ] && [ "$at" != "$orig" ]; then
            act phys.rate.back "Set the $RATE_SWITCH${RATE_SWITCH_WHERE:+ ($RATE_SWITCH_WHERE)} to $((orig / 1000))." "$GATE_S"
            if WAIT_S=$GATE_S wait_until "the $UNIT at $orig Hz" box_at "$orig"; then
                at_box_mark start
                at_box=1
                WAIT_S=30 wait_until "the driver at $orig Hz" rate_is "$orig" || stuck="the $UNIT was put back to $orig Hz, but the driver didn't follow within 30 s"
            else
                gate_missed "no $RATE_SWITCH change"
            fi
        fi
    fi
    if asked switches && [ $RATE_CONTROL = box ] && [ $nobody = 0 ]; then
        [ "$NDECKS_THRU" != 0 ] && rate_thru_start
        start=$(now); w=$(step_wait)
        act phys.rate.flip "Set the $RATE_SWITCH${RATE_SWITCH_WHERE:+ ($RATE_SWITCH_WHERE)} to $((new / 1000))." "$w"
        if WAIT_S=$w wait_until "the $UNIT at $new Hz" box_at "$new"; then
            [ $at_box = 1 ] || at_box_mark start
            at_box=1
            if [ -n "$stuck" ]; then
                followed=0
                record FAIL "the rate set at the box followed" "$stuck"
            elif WAIT_S=30 wait_until "the driver at $new Hz" rate_is "$new"; then
                followed=1
                changes=$(driver_log_since "$start" 'Sample rate changed to' | wc -l | tr -d ' ')
                record PASS "the rate set at the box followed" "$orig -> $new Hz; the driver logged it $([ "$changes" = 1 ] && echo once || echo "$changes times")"
            else
                followed=0
                record FAIL "the rate set at the box followed" "the $UNIT went to $new Hz, but the driver didn't follow within 30 s (driver at $(rate_now || :) Hz)"
            fi
            [ "$NDECKS_THRU" = 0 ] || rate_thru_end $followed
        else
            [ "$NDECKS_THRU" = 0 ] || rate_thru_stop
            if [ $at_box = 0 ]; then gate_missed "no $RATE_SWITCH change"
            else
                left_undone "the rate set at the box followed" "no $RATE_SWITCH change seen within $w s"
                [ "$NDECKS_THRU" = 0 ] || left_undone "thru held across a rate change" "no $RATE_SWITCH change seen within $w s"
            fi
        fi
    fi
    # The input switches (the device block's switch table): the status must follow each both ways, and only
    # that switch's once it has settled (the boxes don't debounce their switches: on an SL 3, flipping one made
    # its neighbour read PHONO for about 0.2 s). Each ends where it started. A flip not seen is a SKIP; another
    # switch moving is a FAIL. Where the rate step came first, the first flip waits as a step; otherwise it is the
    # gate.
    if asked switches && [ "$SWITCHES_REPORTED" -gt 0 ] && [ $nobody = 0 ]; then
        switch_at() { [ "$(switch_pos "$1")" = "$2" ]; }
        all_pos() { local i; for i in $(seq "$SWITCHES_REPORTED"); do printf '%s ' "$(switch_pos "$i")"; done; }
        # A switch's name without what it is, where the sockets it is for say which: "AUX (1-2)".
        switch_short() { switch_name "$1" | sed -E 's/ [A-Z]+ ?\/ ?[A-Z]+ switch$//'; }
        # others_moved <n> <positions before>: the switches other than <n> that moved, each with where it is now.
        others_moved() {
            local i=0 p now=() out=""
            read -r -a now <<< "$(all_pos)"
            for p in $2; do
                i=$((i + 1))
                [ "$i" = "$1" ] || [ "${now[$((i - 1))]:-}" = "$p" ] || out="$out, $(switch_short "$i") to $(switch_label "${now[$((i - 1))]:-?}")"
            done
            echo "${out#, }"
        }
        moved=""; missed=""; names=""
        for n in $(seq "$SWITCHES_REPORTED"); do
            name=$(switch_name "$n"); names="$names, the $name"
            gate=$(step_wait)
            first=$(switch_at "$n" "$SW_B" && echo "$SW_A" || echo "$SW_B")
            second=$([ "$first" = "$SW_B" ] && echo "$SW_A" || echo "$SW_B")
            before=$(all_pos)
            switch_flip "$n" "$first" "$gate"
            if WAIT_S=$gate wait_until "the $name on $first" switch_at "$n" "$first"; then
                [ $at_box = 1 ] || { at_box_mark start; at_box=1; }
                # Settled: a neighbour can read wrong for a moment while a switch moves.
                [ "$SWITCHES_REPORTED" = 1 ] || sleep 1
                other=$(others_moved "$n" "$before")
                [ -z "$other" ] || moved="$moved; another switch moved during the $(switch_short "$n") step: $other"
                switch_back "$n" "$second"
                wait_until "the $name on $second" switch_at "$n" "$second" ||
                    missed="$missed; the $name: not seen back on $(switch_label "$second") within ${WAIT_S} s"
            elif [ $at_box = 0 ]; then
                break   # nobody at the box
            else
                missed="$missed; the $name: no change seen within ${gate} s"
            fi
        done
        if [ $at_box = 0 ]; then
            gate_missed "no $(switch_name 1) change"
        elif [ -n "$moved" ]; then
            record FAIL "input switches reported" "${moved#; }. It may be the wrong switch flipped, or the $UNIT${missed:+ (also: ${missed#; })}"
        elif [ -n "$missed" ]; then
            left_undone "input switches reported" "${missed#; }: not flipped, or not reported"
        else
            record PASS "input switches reported" "${names#, }"
        fi
    fi
    turn_done
fi

if [ $PHYSICAL = 1 ] && [ $nobody = 0 ]; then
    # The Mac sleeping and waking, with nothing playing: the box is suspended with the Mac and resumed
    # after it. 8 s after the wake every deck with thru must be on it and the box's own rate (the panel's
    # Box Rate, where it reports one and the rate isn't fixed) the driver's: the driver's settle check puts
    # them back if the box lost them (and logs it). The sleep and the full wake are read from the power
    # management log (pmset -g log): a short sleep can't be told from the wall clock, as the Mac runs processes
    # again in a DarkWake soon after it sleeps, before the user wakes it. With no rate or switch at the box
    # before it, it is the gate.
    SECTION="sleep"
    if ! asked sleep; then :
    elif awake=$(keeps_awake); then
        record SKIP "after the Mac sleeps" "the Mac can't sleep: $awake"
    else
        pm_events() { pmset -g log | grep -E '^[0-9-]+ [0-9:]+ [+-][0-9]{4} (Sleep|Wake) {2,}' | cut -c27-31; }
        sleeps0=$(pm_events | grep -c Sleep)
        start=$(now)
        # SLEEP_S: how long the prompt asks for the Mac to stay asleep, so it reaches a full sleep, not only a
        # DarkWake, before it's woken.
        w=$(step_wait); SLEEP_S=15
        act phys.sleep "Put the Mac to sleep. Wait about $SLEEP_S s, then wake it." "$w"
        # Read the power log every 2 s for up to w seconds gone: each read takes a while, so the time is counted,
        # not the turns. A sleep longer than the wait still gets its read after the wake.
        slept=0; t0=$SECONDS
        while [ $((SECONDS - t0)) -lt "$w" ]; do
            sleep 2; ev=$(pm_events)
            # A sleep since the prompt, and the last event since then a full wake.
            if [ "$(echo "$ev" | grep -c Sleep)" -gt "$sleeps0" ] && [ "$(echo "$ev" | tail -1)" = "Wake " ]; then slept=1; break; fi
        done
        if [ $slept = 0 ] && [ $at_box = 0 ]; then
            gate_missed "no sleep and wake"
        elif [ $slept = 0 ]; then
            left_undone "after the Mac sleeps" "no sleep and wake seen within ${w} s"
        else
            [ $at_box = 1 ] || { at_box_mark start; at_box=1; }
            sleep 8   # the driver's settle check runs 4 s after the wake
            want=$(rate_now); box=$(box_rate)
            # The box's own rate is compared with the driver's only where it can differ and is reported: not at a
            # fixed rate, nor where the panel's status has no Box Rate line (nobox says which).
            if [ "$RATE_CONTROL" = fixed ]; then nobox="the $UNIT's rate not compared: the rate is fixed"
            elif [ -z "$BOX_RATE_FIELD" ] || [ -z "$(field "$BOX_RATE_FIELD")" ]; then nobox="the $UNIT's rate not compared: the panel's status has no ${BOX_RATE_FIELD:-rate of its own}"
            else nobox=""; fi
            if [ -n "$nobox" ]; then rates="driver at ${want:-?} Hz ($nobox)"; else rates="$UNIT at ${box:-?} Hz"; fi
            # What the box kept, where the driver doesn't log its check after the wake.
            case "$NDECKS_THRU,${nobox:+n}" in
                0,n) kept="nothing to put back" ;;
                0,) kept="the rate was kept through the sleep" ;;
                *,n) kept="the routing was kept through the sleep" ;;
                *) kept="the routing and the rate were kept through the sleep" ;;
            esac
            if [ -n "$LOG_WOKE" ]; then fixed=$(driver_log_since "$start" "$LOG_WOKE" | head -2 | tr '\n' ';')
            else fixed="the driver's check after the wake not checked: the $DEV driver doesn't log it"; fi
            if both_thru && { [ -n "$nobox" ] || { [ -n "$box" ] && [ "$box" = "$want" ]; }; }; then
                record PASS "after the Mac sleeps" "$(thru_said)$rates; ${fixed:-$kept}"
            else
                record FAIL "after the Mac sleeps" "$([ "$NDECKS_THRU" = 0 ] || echo "thru on $(thru_count)/$NDECKS_THRU decks, ")$rates$([ -n "$nobox" ] || echo ", driver at ${want:-?} Hz")"
            fi
        fi
    fi
    # With other boxes: nothing is unplugged until each has made its checks after the wake.
    [ $nobody = 1 ] || meet slept
fi

if asked replug && [ $nobody = 0 ]; then
    SECTION=replug
    # Unplug and replug with nothing playing: the device goes, comes back, and puts every deck with thru
    # on it. Its settings, set first (settings_set; by default the output volume at -20 dB, channels at
    # 0 dB, muted), come back the same (settings_check). (That shows the settings survive a replug; it
    # can't show who kept them, since the driver's own copy outlives the unplug too. The HAL restores a
    # device's controls whenever it is published.) The user's own volume is put back afterwards. The unplug
    # and the replug are seen on USB, without the driver: one nobody does is a SKIP, and only what the
    # driver does with them can FAIL.
    have_volume=0; settings_set; checked=0
    # The status reads run after the last step at the box; a step here that doesn't happen says why they can't.
    reads_skip=""; h0=""
    # With no step before it that ran (no rate or switch at the box, and the Mac couldn't sleep), it is the gate.
    w=$(step_wait); sock=$(usb_socket); tell socket "$sock"
    act phys.replug.idle.unplug "Unplug the $DEV's USB cable." "$w"
    if ! WAIT_S=$w wait_until "the $UNIT to leave USB" not on_usb && [ $at_box = 0 ]; then
        gate_missed "no unplug"
    elif on_usb; then
        left_undone "unplug and replug, idle" "not unplugged within ${WAIT_S} s"
        record SKIP "settings survive a replug" "not unplugged within ${WAIT_S} s"
        reads_skip="not unplugged within ${WAIT_S} s"
        [ -n "$FLASHER" ] && record SKIP "check while unplugged" "not unplugged within ${WAIT_S} s"
    else
        [ $at_box = 1 ] || { at_box_mark start; at_box=1; }
        # With other boxes: every one unplugged first, as the guard below wants no Rane device on USB.
        meet unplugged
        # The flasher, while the box is surely gone (before the replug prompt), must find no box: so
        # only with no Rane device on USB, by the attached-device guard, which also stops when the USB tree can't
        # be read. This box has left, so a trip isn't the driver's failure.
        if [ -n "$FLASHER" ]; then
            # shellcheck source=tools/firmware/rane-attached.sh
            if ! guard=$(g="$ROOT/tools/firmware/rane-attached.sh"
                    [ -f "$g" ] || { echo "guard: there is no attached-device guard (tools/firmware/rane-attached.sh)"; exit 1; }
                    . "$g" && no_rane_attached "guard" 2>&1); then
                case $guard in
                    *"is attached"*) record SKIP "check while unplugged" "not run: a Rane device is still on USB" ;;
                    *) record SKIP "check while unplugged" "not run: ${guard#guard: }" ;;
                esac
            else
                fc=$(flasher_check "$FLASH_NOBOX" --wait 5); fc_rc=$?
                case $fc_rc in
                    0) record PASS "check while unplugged" "$fc" ;;
                    2) record SKIP "check while unplugged" "$fc" ;;
                    *) record FAIL "check while unplugged" "./$FLASHER --check --wait 5 didn't say \"$FLASH_NOBOX\": ${fc:-it printed nothing}" ;;
                esac
            fi
        fi
        if ! WAIT_S=10 wait_until "the driver to see the $UNIT go" not connected; then
            record FAIL "unplug and replug, idle" "the $UNIT left USB, but the driver still had it 10 s later"
            record SKIP "settings survive a replug" "the driver didn't see the unplug"
            reads_skip="the driver didn't see the unplug"
        else
            act phys.replug.idle.plug "Plug the $DEV's USB cable back in${sock:+, to $sock}."
            if ! wait_until "the $UNIT back on USB" on_usb; then
                left_undone "unplug and replug, idle" "not plugged back in within ${WAIT_S} s"
                record SKIP "settings survive a replug" "not plugged back in within ${WAIT_S} s"
                reads_skip="not plugged back in within ${WAIT_S} s"
            elif WAIT_S=30 wait_until "the $UNIT to return" connected && WAIT_S=30 wait_until "every deck with thru on it" both_thru; then
                record PASS "unplug and replug, idle"
                sc=$(settings_check); checked=1; record "${sc%%|*}" "settings survive a replug" "${sc#*|}"
                # The driver host after the idle replug, for the status reads after the last step.
                h0=$(host_pid)
            else
                record FAIL "unplug and replug, idle" "back on USB, but within 30 s the driver $(connected && echo "had it with $(thru_count)/$NDECKS_THRU decks on thru" || echo "hadn't reconnected it")"
                record SKIP "settings survive a replug" "the $UNIT did not come back"
                reads_skip="the $UNIT did not come back"
            fi
        fi
    fi
    # What settings_set changed, where settings_check didn't run; then the user's volume.
    [ $checked = 1 ] || settings_restore
    [ $have_volume = 1 ] && restore_volume
fi

if [ $PHYSICAL = 1 ] && [ $nobody = 0 ]; then
    # Unplug while a stream runs (a silent, input-only one) and replug: the driver's host process and
    # coreaudiod survive (the host is the one a crash in the driver restarts: tools/latency/driver-host.sh),
    # the driver ends the stream cleanly, and a new stream starts after the replug. With thru, the driver
    # also routes the decks as they were during the stream (USB audio) while it waits for the client to come
    # back, and puts them back on thru when none does within 5 s. As above, the unplug and the replug are
    # seen on USB.
    # With other boxes: one at a time from here to the last step, the turn before this box's stream starts.
    tell socket_now "$(usb_socket)"; meet replugged; turn replugged
    SECTION=replug
    if ! asked replug; then :
    elif ! on_usb; then
        left_undone "unplug and replug, mid-stream" "the $UNIT isn't attached (not plugged back in after the last step)"
        reads_skip=${reads_skip:-"the $UNIT isn't attached"}
    else
        caud=$(pgrep -x coreaudiod)
        host=$(host_pid); sock=$(usb_socket)
        start=$(now)
        # The stream lasts as long as the prompt waits, so an unplug at any time within the wait is seen.
        "$B/chrec" "$DEV" $((WAIT_S + 10)) "${TMPDIR:-/tmp}/$SLUG-hwtest-chrec.wav" >/dev/null 2>&1 &
        rec=$!
        sleep 2
        act phys.replug.stream.unplug "Unplug the $DEV's USB cable now, while a stream runs."
        if ! wait_until "the $UNIT to leave USB" not on_usb; then
            kill $rec 2>/dev/null; wait $rec 2>/dev/null
            left_undone "unplug and replug, mid-stream" "not unplugged within ${WAIT_S} s"
            reads_skip=${reads_skip:-"the mid-stream unplug wasn't done within ${WAIT_S} s"}
        else
            kill $rec 2>/dev/null; wait $rec 2>/dev/null
            act phys.replug.stream.plug "Plug the $DEV's USB cable back in${sock:+, to $sock}."
            if ! wait_until "the $UNIT back on USB" on_usb; then
                left_undone "unplug and replug, mid-stream" "not plugged back in within ${WAIT_S} s"
                reads_skip=${reads_skip:-"not plugged back in after the mid-stream unplug within ${WAIT_S} s"}
            else
                WAIT_S=30 wait_until "the $UNIT to return" connected && WAIT_S=30 wait_until "every deck with thru on it" both_thru
                back=$?
                # A new stream after the replug.
                "$B/chrec" "$DEV" 2 "${TMPDIR:-/tmp}/$SLUG-hwtest-chrec.wav" >/dev/null 2>&1
                if [ -n "$LOG_DISCONNECT_STOP" ]; then ended=$(driver_log_since "$start" "$LOG_DISCONNECT_STOP" | head -1)
                else ended="not checked: the $DEV driver doesn't log it"; fi
                started=$(driver_log_since "$start" 'Streaming started' | wc -l | tr -d ' ')
                if [ "$NDECKS_THRU" = 0 ]; then kept="no thru"; fell="no thru"
                else
                    kept=$(driver_log_since "$start" 'Decks routed as before the unplug' | head -1)
                    fell=$(driver_log_since "$start" 'No stream restarted within' | head -1)
                fi
                host2=$(host_pid)
                if [ $back = 0 ] && [ -n "$host" ] && [ "$host2" = "$host" ] && [ "$(pgrep -x coreaudiod)" = "$caud" ] &&
                   [ -n "$ended" ] && [ "$started" -ge 2 ] && [ -n "$kept" ] && [ -n "$fell" ]; then
                    record PASS "unplug and replug, mid-stream" "$([ "$NDECKS_THRU" = 0 ] && echo "stream ended, a new one started after the replug" || echo "routing kept, then thru with no client back"); driver host pid $host kept$([ -n "$LOG_DISCONNECT_STOP" ] || echo "; the stream's end $ended")"
                else
                    record FAIL "unplug and replug, mid-stream" "returned $([ $back = 0 ] && echo yes || echo no), driver host pid ${host:-not found} -> ${host2:-not found}, coreaudiod pid $caud -> $(pgrep -x coreaudiod), stream end logged: ${ended:-no}, streams started $started$([ "$NDECKS_THRU" = 0 ] || echo ", routing kept: ${kept:+yes}, thru after 5 s: ${fell:+yes}")"
                fi
            fi
        fi
    fi

    SECTION=switches
    if asked switches; then dev_phys_tests; fi
    turn_done; meet box-steps-done

    # The steps at the box are over (nothing waits on this line). Then the HID side after both replugs, which
    # needs nobody: 1000 live reads (LIVE_READ, the device block's command), each a HID command through the
    # driver (its output has PANEL_LIVE only when the box answers it), with the driver host the same as after
    # the idle replug (h0).
    echo ">>> That's all the steps at the $UNIT."
    at_box_mark end
    SECTION=replug
    if ! asked replug; then :
    elif [ -n "$reads_skip" ]; then
        record SKIP "status reads after a replug" "$reads_skip"
    elif ! WAIT_S=30 wait_until "the $UNIT to return" connected; then
        record SKIP "status reads after a replug" "the $UNIT isn't back after the mid-stream replug"
    else
        running "1000 status reads $(about "$T_READS")"
        bad=0
        for i in $(seq 1000); do eval "$LIVE_READ" 2>&1 | grep -q "$PANEL_LIVE" || bad=$((bad + 1)); done
        h1=$(host_pid)
        if [ $bad = 0 ] && [ -n "$h0" ] && [ "$h0" = "$h1" ]; then
            record PASS "status reads after a replug" "1000 of 1000 answered; driver host pid kept across both replugs"
        else
            record FAIL "status reads after a replug" "$bad of 1000 unanswered; driver host pid ${h0:-not found} -> ${h1:-not found}"
        fi
    fi

    # Where the box set the rate: the rate-dependent tests again, at the rate set there, with nobody needed unless
    # the box isn't at it any more, or the loopback isn't set up (loop_open, as in step 2). The run ends at this rate.
    SECTION=audio
    if [ $RATE_CONTROL = box ] && asked switches && asked audio; then
        if [ $nobody = 0 ] && ! box_at "$new"; then
            act phys.rate.again "Set the $RATE_SWITCH${RATE_SWITCH_WHERE:+ ($RATE_SWITCH_WHERE)} to $((new / 1000))."
            wait_until "the $UNIT and the driver at $new Hz" rate_is "$new"
        fi
        if rate_is "$new"; then
            echo "      the rate-dependent tests again, at $new Hz"
            loop_open
            rate_tests "$new"
            loop_close
        else
            for t in "restarts" "no stale audio at stream start" "glitch test, 30 s, no heartbeat" "IO buffer sizes"; do
                record SKIP "$t" "$new Hz: the driver and the $UNIT aren't both at $new Hz (driver $(rate_now || :), $UNIT $(box_rate || :))"
            done
        fi
    fi
fi
# The device's own tests at the box, when the steps at the box didn't run: SKIP with the reason, the rest run.
SECTION=switches
if asked switches && [ $nobody = 1 ]; then dev_phys_tests "$nobody_why"; fi

# Last, so it covers the whole run: nothing from the box that the driver doesn't know. In no section: every run has it.
SECTION=""
if ! LC_ALL=C grep -qa "the driver doesn't know: " "$DRIVER_PATH/Contents/MacOS/$DRIVER" 2>/dev/null; then
    record SKIP "no unknown reports from the box" "the installed driver doesn't log them"
else
    if ! unknown=$(unknown_messages); then
        record FAIL "no unknown reports from the box" "not known: the system log couldn't be read ($(cat "$LOG_UNREAD"))"
    elif [ -z "$unknown" ]; then
        record PASS "no unknown reports from the box" "none $([ -n "$(unknown_since)" ] && echo "since the driver started" || echo "in the last hour")"
    else
        detail="the $UNIT sent what the driver doesn't know: $(echo "$unknown" | paste -sd, - | sed 's/,/, /g')"
        record FAIL "no unknown reports from the box" "$detail"
    fi
fi
# A check above that had to read the system log and couldn't may have taken that for an empty one.
[ ! -s "$LOG_UNREAD" ] || record FAIL "the system log read" "$(cat "$LOG_UNREAD")"
echo

# ---------------------------------------------------------------------------- summary
# Every result, then the counts, each failure with its reason, what wasn't tested and why, and the
# configuration: short enough to paste.

pass=0; fail=0; skip=0
label_end; step_end
tm "hwtest_end $(clock "$(date +%s)") $(date +%s) $(( $(date +%s) - T_START ))"
echo "  == summary ($BUILD build)"
for r in "${RESULTS[@]}"; do
    IFS='|' read -r s name detail <<< "$r"
    printf '%-4s  %s\n' "$s" "$name"
    case $s in PASS) pass=$((pass + 1)) ;; FAIL) fail=$((fail + 1)) ;; SKIP) skip=$((skip + 1)) ;; esac
done
echo
echo "$pass passed, $fail failed, $skip skipped."
if [ $fail -gt 0 ]; then
    echo "Failed:"
    for r in "${RESULTS[@]}"; do
        IFS='|' read -r s name detail <<< "$r"
        [ "$s" = FAIL ] && printf '  %s: %s\n' "$name" "${detail:-no detail recorded}"
    done
fi
if [ $skip -gt 0 ]; then
    echo "Not tested:"
    for r in "${RESULTS[@]}"; do
        IFS='|' read -r s name detail <<< "$r"
        [ "$s" = SKIP ] && printf '  %s: %s\n' "$name" "${detail:-no reason recorded}"
    done
fi
[ -z "$(not_asked_for)" ] || echo "Not asked for: $(not_asked_for)"
# Tests whose progress label states no time: what this run measured, for the device block's T_* key
# (docs/PHRASES.md, section 2).
if [ ${#UNTIMED[@]} -gt 0 ]; then
    echo "For the maintainers, times measured in this run for the labels that state none:"
    for u in "${UNTIMED[@]}"; do printf '  %s: %s s\n' "${u#*|}" "${u%%|*}"; done
fi
echo "Configuration: $CONFIG"
echo "Log: $LOG"
echo "Driver log: $DRVLOG"
echo "Timings: $TIMINGS"
if nothing_ran; then echo "not run: nothing of $(sec_of "$SEC_ON") was tested"; exit 2; fi
[ $fail = 0 ] && echo "PASS$(narrowed PASS)" || echo "FAIL$(narrowed FAIL)"
if [ $fail = 0 ]; then exit 0; else exit 1; fi
