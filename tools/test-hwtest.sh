#!/bin/bash
# test-hwtest.sh [<case>...]: tools/hwtest.sh's runs on stand-ins, case by case: no box, no driver, no audio, nothing
# installed (make hwtesttest). The same in every Rane driver but for its device block, below.
#
# Each case runs this checkout's hwtest.sh itself, with only its log reader (/usr/bin/log) pointed at a stand-in, in a
# stand-in checkout whose tools it calls are stand-ins: the status tool, the latency tools, the debug tool, the flasher,
# the Api test, and on PATH ioreg, pmset, arch (Rosetta), pgrep and ps (coreaudiod and the driver's host process). The
# installed driver it reads is a stand-in too (device.sh's DRIVER_PATH), and hwtest runs with no environment but what
# the case gives it, so a run of validate-together, say, doesn't reach it. The stand-ins answer from a folder of state
# (on USB, the rate, the box's rate, each deck's mode, each switch) as the box and its driver would, made from
# tools/device.sh and hwtest's device block (the channels, the rates, who sets them) by tools/standin-box.sh, which
# tools/test-together.sh shares. A stand-in person does each prompt's step as its step ID says, once it's printed.
# A case gives the hwtest arguments, the stand-ins' settings (STANDIN_*, below) and what its results must say.
# Prints PASS or FAIL for each check, then "test-hwtest: PASS" or "test-hwtest: FAIL (<n>)"; each run's output is in
# build/hwtesttest-<date>-<time>/<case>.txt. With case names, only those run. Exit 0 or 1.
#
# The stand-ins' settings, each off unless set:
#   STANDIN_DBG_RC=1        the debug tool refuses, as a release build's does
#   STANDIN_RATE=<hz>       the stand-in device's rate at the start (default the first of facts.sh's RATES)
#   STANDIN_NOTHRU=1        the status shows no thru
#   STANDIN_USB_STUCK=1     the last deck stays on thru when the status tool's usb is asked
#   STANDIN_PEAKS_LOW=1     the status tool's stream hears nothing back
#   STANDIN_NOCABLE=<w>     the loopback cable isn't in ("1"), or gives a weak signal whose level moves ("weak"), until
#                           the person puts it right (setup.fix)
#   STANDIN_SETUP=<list>    the device block has a setup_reported of its own, which gives these problems in turn
#                           ("<what is wrong>|<what to do>", split by ";"), each put right by the person's setup.fix
#   STANDIN_RATE_MOVED=<w>  the box's rate control moved with no prompt for it, "early" or "late" (standin-box.sh)
#   STANDIN_STOPS_RC=<n>    stopstress.sh's exit status (0 PASS, 1 FAIL, 2 not run)
#   STANDIN_SLEEP=1         the person sleeps the Mac (pmset's log shows a sleep and a full wake)
#   STANDIN_PREVENT_SLEEP=1 something holds PreventSystemSleep
#   STANDIN_SKIP=<ids>      the person doesn't do these steps (space-separated step IDs; "all": none)
#   STANDIN_OTHER_RANE=1    another Rane device on USB as well
#   STANDIN_MIC=<n>         macOS's answer for the microphone: 0 undecided, 1 restricted, 2 refused, 3 allowed (the default),
#                           "none" no answer at all; STANDIN_MIC_THEN=<n>: what the person's setup.microphone makes it (3);
#                           STANDIN_MIC_HOLD=<s>: how long a start is held before it fails (180)
#   STANDIN_NOSTART=1       chrec's streams don't start
#   STANDIN_EARLY=<text>    what the status says of the early read (default "working", once judged)
#   STANDIN_USB_PID=<n>     the box's USB product ID, decimal (default facts.sh's first, or the device block's)
set -u
ONLY="$*"
ROOT=$(cd "$(dirname "$0")/.." && pwd)
D=$(mktemp -d "${TMPDIR:-/tmp}/hwtesttest.XXXXXX") || exit 1
trap 'kill $(jobs -p) 2>/dev/null; wait 2>/dev/null; rm -rf "$D"' EXIT
KEEP="$ROOT/build/hwtesttest-$(date +%Y%m%d-%H%M%S)"
mkdir -p "$KEEP"
ok() { if [ "$1" = 0 ]; then echo "PASS  $2"; else echo "FAIL  $2${3:+: $3}"; fi; }

# ==================================================================================================== device block
# The SL 2's status tool, as the stand-ins give it: two decks, each with its mode, and the one CD/PHONO switch for
# both, which the status reports as Deck 1's input. State: input (LINE or PHONO), mode1 and mode2.
std_init() { echo "${STANDIN_INPUT:-LINE}" > "$S/input"; echo 'ANALOG THRU' > "$S/mode1"; echo 'ANALOG THRU' > "$S/mode2"; }
# std_gone: the status tool's status with the box gone.
std_gone() { echo '  USB Connected : NO'; }
# std_status: the status tool's status, connected (std_head and std_tail are the fields every driver's has).
std_status() {
    std_head
    printf '  Deck 1 Input  : %-5s  |  Mode: %s\n' "$(cat "$S/input")" "$(cat "$S/mode1")"
    printf '  Deck 2 Input  : %-5s  |  Mode: %s\n' "$(cat "$S/input")" "$(cat "$S/mode2")"
    std_tail
}
# std_mode <mode>: every deck to USB AUDIO or ANALOG THRU, as the status tool's usb and thru, or a stream, set them.
std_mode() { echo "$1" > "$S/mode1"; [ "$1" = 'USB AUDIO' ] && [ "${STANDIN_USB_STUCK:-}" = 1 ] || echo "$1" > "$S/mode2"; }
# std_panel <command>...: the status tool's own commands; 1 for one it doesn't have.
std_panel() {
    case $1 in
        stream) echo "Streaming for 5 s at $(cat "$S/rate") Hz: a quiet tone (1000 Hz, -30 dBFS) on the $(echo "$3" | tr '[:lower:]' '[:upper:]') DECK output; each input peak every second."
                for t in 1 2 3 4 5; do v=-31.0; [ "$t" = 1 ] && v=-60.0; [ "${STANDIN_PEAKS_LOW:-}" = 1 ] && v=silent
                    l=silent; r=silent; if [ "$(echo "$3" | tr '[:upper:]' '[:lower:]')" = left ]; then l=$v; else r=$v; fi
                    printf '%4d s  inputs (dBFS):  LEFT DECK %s  RIGHT DECK %s\n' "$t" "$l" "$r"; done ;;
        *) return 1 ;;
    esac
}
# std_step <step ID>: what the person does for a step at the box that isn't the same on every box; 1 for one it
# doesn't know.
std_step() {
    case $1 in
        phys.switch.flip) echo PHONO > "$S/input" ;;
        phys.switch.back | setup.fix) echo LINE > "$S/input" ;;
        *) return 1 ;;
    esac
}
FW_VER=2.00                         # the firmware the status gives
# The tests the whole run (the "all" case) SKIPs by design on this device, one a line: none.
STD_BY_DESIGN=""
# std_facts: facts hwtest's block can't give read alone (where it asks the status tool for them); none here.
std_facts() { :; }
# std_tools <stand-in checkout> <its latency tools' folder>: the device's own stand-in tools, made with sa; none here.
std_tools() { :; }
# The SL 2's own cases: the CD/PHONO switch on PHONO at the start (STANDIN_INPUT), asked for before the loopback tests.
std_cases() { case_ phono; }
c_phono() {
    STANDIN_INPUT=PHONO hw phono --loopback --no-physical; ends 0; none FAIL; prompts setup.fix 1
    says "Set the CD/PHONO switch to CD."; says "(found: the CD/PHONO switch is on PHONO, which clips the loopback's tones)"
}
# ==================================================================================================== device block

# ---------------------------------------------------------------------------------------------------- the box
# The box's library (tools/standin-box.sh): its facts from device.sh and hwtest's block, the stand-in driver, and the
# device block above; sourced here, and by each stand-in.
# shellcheck source=standin-box.sh
. "$ROOT/tools/standin-box.sh"
box_lib "$ROOT" "$D/lib.sh" || exit 1
# shellcheck source=/dev/null  # the library just made
. "$D/lib.sh"

# make_case <dir>: a stand-in checkout in <dir>/root, the box's state in <dir>/state, the Mac's stand-ins on PATH in
# <dir>/stub.
make_case() {
    local O=$1 R ST
    R=$O/root; ST=$O/stub
    mkdir -p "$ST" "$O/tmp" "$R/tools/firmware" "$R/tools/latency"
    box_state "$O/state"
    # hwtest and what it reads beside it, its log reader the stand-in's, and the installed driver a stand-in: a bundle
    # whose binary has the line the driver logs for a report it doesn't know, and the flasher's images beside it.
    sed "s#/usr/bin/log#$ST/log#" "$ROOT/tools/hwtest.sh" > "$R/tools/hwtest.sh"
    sed "s#^DRIVER_PATH=[^ ]*#DRIVER_PATH=$O/HAL/$DRIVER_BUNDLE#" "$ROOT/tools/device.sh" > "$R/tools/device.sh"
    grep -q "^DRIVER_PATH=$O/HAL/" "$R/tools/device.sh" || { echo "FAIL  $CASE: device.sh's DRIVER_PATH line not found, so not stood in for"; return 1; }
    mkdir -p "$O/HAL/$DRIVER_BUNDLE/Contents/MacOS" "$O/HAL/${DRIVER_BUNDLE%.driver}.firmware"
    echo "the driver doesn't know: " > "$O/HAL/$DRIVER_BUNDLE/Contents/MacOS/$DRIVER"
    # STANDIN_SETUP: a setup_reported in hwtest's device block, giving the first problem left in the state's list.
    if [ -n "${STANDIN_SETUP:-}" ]; then
        printf '%s\n' "$STANDIN_SETUP" | tr ';' '\n' > "$O/state/setup"
        awk -v f="$O/state/setup" '/^# =====/ && ++n == 2 { print "setup_reported() { head -1 \"" f "\"; }" } { print }' "$R/tools/hwtest.sh" > "$R/tools/hwtest.new"
        mv "$R/tools/hwtest.new" "$R/tools/hwtest.sh"
    fi
    cp "$ROOT/tools/facts.sh" "$ROOT/tools/sections.sh" "$ROOT/tools/mic.sh" "$R/tools/"
    echo "${STANDIN_MIC:-3}" > "$O/state/mic"
    [ -f "$ROOT/tools/together.sh" ] && cp "$ROOT/tools/together.sh" "$R/tools/"
    cp "$ROOT/tools/firmware/rane-attached.sh" "$R/tools/firmware/"
    # The box's stand-ins in the checkout, and dptest (whose glitch tests the cases leave to sinetest's).
    box_tools "$R" "$S" "$D/lib.sh"
    # shellcheck disable=SC2016  # the stand-ins' own scripts, from here to the end of make_case: not expanded here
    {
    sa "$R/tools/latency/dptest.sh" 'exit 0'
    sa "$ST/osascript" 'm=$(cat "$S/mic"); [ "$m" != none ] || { echo "execution error" >&2; exit 1; }; echo "$m"'
    # The Mac: the USB registry, sleep, Rosetta, coreaudiod's pid (constant), the driver's host process (started an hour
    # ago), and the system log.
    sa "$ST/ioreg" 'printf "+-o Root  <class IORegistryEntry, id 0x100000100>\n  +-o AppleT8142USBXHCI@00000000  <class AppleT8142USBXHCI, id 0x1000004bb>\n"
[ "${STANDIN_OTHER_RANE:-}" = 1 ] && printf "  | +-o Other@2\n  |   \"idVendor\" = 7365\n  |   \"idProduct\" = 99\n"
# The box running its firmware, as device.sh says that shows: a bcdDevice above 0, or a USB Product Name.
[ "$(cat "$S/usb")" = 1 ] && printf "    +-o Box@1\n      \"idVendor\" = %s\n      \"idProduct\" = %s\n      \"bcdDevice\" = %s\n      \"USB Product Name\" = \"Rane\"\n" \
    "$USB_VID" "${STANDIN_USB_PID:-$USB_PID}" "$([ "$USB_FIRMWARE" = name ] && echo 0 || echo 256)"
exit 0'
    sa "$ST/pmset" 'case "$*" in
    "-g assertions") [ "${STANDIN_PREVENT_SLEEP:-}" = 1 ] && echo "   PreventSystemSleep             1" ;;
    "-g log") [ -e "$S/slept" ] && { echo "2026-12-09 10:00:00 +0000 Sleep               Entering Sleep"; echo "2026-12-09 10:00:20 +0000 Wake                Wake from Deep Idle"; } ;;
esac
exit 0'
    sa "$ST/arch" '[ "$1" = -x86_64 ] && shift; exec "$@"'
    sa "$ST/pgrep" '[ "$*" = "-x coreaudiod" ] && echo 88'
    sa "$ST/ps" 'date -v-1H "+%a %b %d %T %Y"'
    # The log: "stream" follows the driver's log as it grows, "show --start <time>" gives it from then.
    sa "$ST/log" 'case $1 in
    stream) exec tail -n 0 -F "$S/log" ;;
    show) [ "${2:-}" = --start ] && awk -v t="$3" "substr(\$0, 1, 19) >= t" "$S/log" ;;
esac
exit 0'
    }
}

# person <dir>: the stand-in person, in the background, doing each step whose ID hwtest's output gives, once a prompt.
person() {
    local O=$1 S=$1/state done_ids=" " at id
    while :; do
        for at in $(grep -noE '; (phys|loop|setup)\.[a-z0-9.]+\)$' "$O/raw.txt" 2>/dev/null | tr -d '; )'); do
            case $done_ids in *" $at "*) continue ;; esac
            done_ids="$done_ids$at "; id=${at#*:}
            case " ${STANDIN_SKIP:-} " in *" $id "* | *" all "*) continue ;; esac
            sleep 0.5
            # What every box's setup prompt may ask for: the cable, or the first problem left in STANDIN_SETUP's list.
            if [ "$id" = setup.fix ]; then touch "$S/cabled"; [ ! -e "$S/setup" ] || sed -i '' 1d "$S/setup"; fi
            if [ "$id" = setup.microphone ]; then echo "${STANDIN_MIC_THEN:-3}" > "$S/mic"; continue; fi
            std_step "$id" || box_step "$id" || case $id in
                phys.sleep) [ "${STANDIN_SLEEP:-}" = 1 ] && { touch "$S/slept"; [ -z "$H_LOG_WOKE" ] || drv_log "$H_LOG_WOKE: the box answered, its routing as before"; } ;;
            esac
        done
        [ -e "$O/raw.txt" ] || return 0
        grep -q '^  == summary' "$O/raw.txt" 2>/dev/null && return 0
        sleep 0.2
    done
}

# hw <case> [hwtest argument...]: hwtest in a fresh stand-in checkout, the person at the box; its output, with the
# run's times and paths made constant, in $OUT (and kept in build/), its exit status in $RC.
hw() {
    local name=$1 O=$D/$1 p e envs=(); shift
    rm -rf "$O"; make_case "$O" || { RC=x; OUT=""; return 1; }; : > "$O/raw.txt"
    # The case's STANDIN_* settings, and nothing else of this environment.
    while IFS= read -r e; do envs+=("$e"); done < <(env | grep '^STANDIN_')
    person "$O" & p=$!
    ( cd "$O/root" && env -i PATH="$O/stub:/usr/bin:/bin:/usr/sbin:/sbin" HOME="$HOME" TMPDIR="$O/tmp/" LANG=en_US.UTF-8 \
        HWTEST_GATE_WAIT=3 HWTEST_WAIT=5 RANE_MIC_WAIT="${MIC_WAIT_S:-20}" ${envs[@]+"${envs[@]}"} /bin/bash tools/hwtest.sh "$@" > "$O/raw.txt" 2>&1 < /dev/null ); RC=$?
    # hwtest's output goes through tee, which may finish after it: its last line, the verdict, is waited for.
    for _ in 1 2 3 4 5 6 7 8 9 10; do tail -1 "$O/raw.txt" | grep -qE '^(PASS|FAIL|not run)' && break; sleep 0.5; done
    kill "$p" 2>/dev/null; wait "$p" 2>/dev/null
    OUT=$(sed -E "s#$O#<O>#g" "$O/raw.txt")
    { echo "hwtest $* (exit $RC)"; printf '%s\n' "$OUT"; } > "$KEEP/$name.txt"
    cp -R "$O/tmp" "$KEEP/$name-tmp" 2>/dev/null
}
# row <test>: the summary's line for a test, "<RESULT>  <test>" (the first, if it ran at several rates), and its detail
# from the summary's lists, if it has one.
row() {
    local r d
    r=$(printf '%s\n' "$OUT" | sed -n '/^  == summary/,$p' | awk -v t="$1" '$0 == "PASS  " t || $0 == "FAIL  " t || $0 == "SKIP  " t' | head -1)
    d=$(printf '%s\n' "$OUT" | sed -n '/^  == summary/,$p' | awk -v t="  $1: " 'index($0, t) == 1' | head -1)
    echo "${r%%  *} ${d#*: }"
}
# clean: no shell error in the run's output (a command not found, an unset variable, a bad test or expansion).
clean() { ! printf '%s\n' "$OUT" | grep -qE 'line [0-9]+: |command not found|unbound variable|syntax error|bad substitution|integer expression expected'; }
# is <test> <RESULT> [<text in its detail>]: a check of one test's result.
is() {
    local r; r=$(row "$1")
    [ "${r%% *}" = "$2" ] && case $r in *"${3:-}"*) true ;; *) false ;; esac
    ok $? "$CASE: \"$1\" $2${3:+, \"$3\"}" "$r"
}
# says <text>: the run's output has it.
says() { printf '%s\n' "$OUT" | grep -qF "$1"; ok $? "$CASE: says \"$1\""; }
# timed <text> [<text after>]: the run's output has the text, a number of seconds, then the text after. The number is a
# measurement, which a busy Mac makes longer, so any will do.
timed() {
    printf '%s\n' "$OUT" | A=$1 B=${2:-} perl -ne '$f = 1 if /\Q$ENV{A}\E\d+ s\Q$ENV{B}\E/; END { exit !$f }'
    ok $? "$CASE: says \"$1<seconds> s${2:-}\""
}
# prompts <step ID> <n>: the run printed that step's prompt n times.
prompts() { local n; n=$(printf '%s\n' "$OUT" | grep -c "; $1)\$"); ok "$([ "$n" = "$2" ] && echo 0 || echo 1)" "$CASE: $1 asked for $2 time$([ "$2" = 1 ] || echo s)" "$n"; }
# ends <exit status>: the run's exit status, and no shell error in it.
ends() { [ "$RC" = "$1" ] && clean; ok $? "$CASE: exit $1, no shell error" "exit $RC$(clean || echo "; $(printf '%s\n' "$OUT" | grep -m1 -E 'line [0-9]+: |command not found|unbound variable|syntax error|bad substitution|integer expression expected')")"; }
# none <RESULT> [<test>...]: a summary, and no test in it with that result but those named.
none() {
    local l t r=$1; shift
    l=$(printf '%s\n' "$OUT" | sed -n '/^  == summary/,$p' | grep -E "^$r  " | cut -c7- | while IFS= read -r t; do
        printf '%s\n' "$@" | grep -qxF "$t" || echo "$t"; done | paste -sd';' -)
    printf '%s\n' "$OUT" | grep -q '^  == summary' && [ -z "$l" ]; ok $? "$CASE: a summary, no $r$([ $# = 0 ] || echo " but by design")" "${l:-no summary}"
}

# want <case>: the case is to run (no case names given, or it's one of them).
want() { [ -z "$ONLY" ] || case " $ONLY " in *" $1 "*) ;; *) return 1 ;; esac; }

# ---------------------------------------------------------------------------------------------------- the cases
# Each case is a function c_<name>, run in the background beside the others; its checks' lines are printed in order.
CASES=()
case_() { CASES+=("$1"); }

# all: --loopback, a debug build, the person doing every step, the Mac slept: every test PASS but those the device SKIPs
# by design, exit 0.
case_ all
c_all() {
    local by=(); [ -z "$STD_BY_DESIGN" ] || while IFS= read -r t; do by+=("$t"); done <<< "$STD_BY_DESIGN"
    STANDIN_SLEEP=1 hw all --loopback; ends 0; none FAIL; none SKIP ${by[@]+"${by[@]}"}
    # The latency scripts given the loop's channels.
    ok "$([ "$(cat "$D/all/state/loopenv" 2>/dev/null)" = "$H_LOOP_CH $H_LOOP_IN" ] && echo 0 || echo 1)" "$CASE: the latency scripts given the loop, $H_LOOP_CH to $H_LOOP_IN" "$(cat "$D/all/state/loopenv" 2>/dev/null || echo none)"
}
# release: a release build's run: the debug build's tests SKIP, saying so.
case_ release
c_release() {
    STANDIN_DBG_RC=1 hw release --loopback --no-physical; ends 0; none FAIL
    is "early capture read" SKIP "release build"; is "stops under stress" SKIP; is "fault hook: USB stall" SKIP
}
# usb2: a Mac whose USB controller is a USB 2 one: the early read's test runs there too, and only the one that
# switches the early read off is left out.
case_ usb2
c_usb2() {
    STANDIN_EARLY="finished packets only, on this Mac's USB (the input safety offset allows for it)" hw usb2 --loopback --no-physical; ends 0; none FAIL
    is "early capture read working" PASS; is "early capture read" PASS; is "early read reported not working" SKIP "finished packets only"
}
# The setup the loopback tests need (loop_open): asked for only when it's wrong, each problem once, and waited for.
# setup: two problems from the device block's own setup_reported, put right in turn.
case_ setup
c_setup() {
    STANDIN_SETUP="the fader is down|Raise the fader.;the selector is wrong|Set the selector." hw setup --loopback --no-physical
    ends 0; none FAIL; prompts setup.fix 2; says ">>> Raise the fader."; says "(found: the selector is wrong)"
}
# setupright: nothing wrong: no prompt.
case_ setupright
c_setupright() { STANDIN_SETUP="" hw setupright --loopback --no-physical; ends 0; none FAIL; prompts setup.fix 0; }
# setupnever: nobody puts it right: it goes on after the wait, and the tests say what the loopback does.
case_ setupnever
c_setupnever() { STANDIN_SKIP=setup.fix STANDIN_NOCABLE=1 hw setupnever --loopback --no-physical; ends 1; prompts setup.fix 1; is "loopback gain" FAIL "no signal through the loopback"; }
# cable: the cable connected when it's asked for.
case_ cable
c_cable() { STANDIN_NOCABLE=1 hw cable --loopback --no-physical; ends 0; none FAIL; prompts setup.fix 1; is "loopback gain" PASS; }
# checksetup: --check-setup: put right, exit 0; never put right, exit 1.
case_ checksetup
c_checksetup() {
    STANDIN_NOCABLE=1 hw checksetup --check-setup; ends 0; prompts setup.fix 1; says "the setup is right: "
    STANDIN_SKIP=setup.fix STANDIN_NOCABLE=1 hw checksetup-never --check-setup; ends 1; prompts setup.fix 1; says "still "
}
# setupweak: a weak signal whose level moves from one measurement to the next: still one problem, so one prompt.
case_ setupweak
c_setupweak() { STANDIN_SKIP=setup.fix STANDIN_NOCABLE=weak hw setupweak --check-setup; ends 1; prompts setup.fix 1; says "still a weak signal "; }
# The rate control at the box, where the box sets the rate, moved with no prompt for it.
# ratemoved: before the step, with nobody at the box: a SKIP, not a pass of the change it finds; with somebody, put back,
# then changed.
[ "$H_RATE_CONTROL" != box ] || case_ ratemoved
c_ratemoved() {
    STANDIN_RATE_MOVED=early STANDIN_SKIP=all hw ratemoved-nobody --loopback; ends 0; is "the rate set at the box followed" SKIP "nobody at the"; prompts phys.rate.flip 0
    STANDIN_RATE_MOVED=early STANDIN_SLEEP=1 hw ratemoved --loopback; ends 0; prompts phys.rate.back 1; prompts phys.rate.flip 1; is "the rate set at the box followed" PASS
}
# rateagain: moved after the step: asked for again before the loopback tests at that rate, which then run.
[ "$H_RATE_CONTROL" != box ] || case_ rateagain
c_rateagain() {
    STANDIN_RATE_MOVED=late STANDIN_SLEEP=1 hw rateagain --loopback; ends 0; none FAIL; prompts phys.rate.again 1
    ok "$([ "$(printf '%s\n' "$OUT" | sed '/^  == summary/,$d' | grep -c '^PASS  restarts ')" = 2 ] && echo 0 || echo 1)" "$CASE: the restarts tested at both rates"
}
# macOS's permission for the microphone (tools/mic.sh). micallowed: nothing asked, and the first stream timed. micasked: the
# question announced once, answered, and the run goes on; a start that gives up meanwhile is made again. micno: answered with
# no, or refused before the run, or restricted: "not run", with how to allow it, no test and no verdict. micnobody: nobody
# answers. micunknown: no answer from macOS: a line that it may ask, and the run goes on. nostart: allowed, but the stream
# doesn't start: said, with the error.
case_ micallowed
c_micallowed() { hw micallowed --no-physical; ends 0; prompts setup.microphone 0; timed "microphone: allowed; the first stream started in about "; }
case_ micasked
c_micasked() {
    STANDIN_MIC=0 STANDIN_MIC_HOLD=0 hw micasked --no-physical; ends 0; none FAIL; prompts setup.microphone 1
    says ">>> When macOS asks about the microphone, click Allow (or OK): macOS treats the $DEV's input as one."
    says "microphone: undecided, then allowed after "; timed "; the first stream started in about "
    STANDIN_MIC=0 hw micasked-setup --check-setup; ends 0; prompts setup.microphone 1; says "the setup is right: "
}
case_ micno
c_micno() {
    local c m
    for c in "refused 2" "restricted 1"; do
        m=${c% *}; STANDIN_MIC=${c#* } hw "micno-$m" --loopback --no-physical; stopped_for_mic; prompts setup.microphone 0; says "microphone: $m"
    done
    STANDIN_MIC=0 STANDIN_MIC_THEN=2 hw micno-asked --loopback --no-physical; stopped_for_mic; prompts setup.microphone 1; says "microphone: undecided, then refused after "
    STANDIN_MIC=2 hw micno-setup --check-setup; stopped_for_mic
}
# stopped_for_mic: the run ended there: exit 2, why and how to allow it in its last line, and no stream, test or verdict.
stopped_for_mic() {
    ends 2
    case $(printf '%s\n' "$OUT" | tail -1) in "not run: macOS has refused the microphone "*" Turn on Terminal in System Settings "*) true ;; *) false ;; esac
    ok $? "$CASE: the last line says why, and how to allow it" "$(printf '%s\n' "$OUT" | tail -1)"
    ok "$(printf '%s\n' "$OUT" | grep -v 'transaction lists' | grep -qE '^(PASS|FAIL)|== Step' && echo 1 || echo 0)" "$CASE: no test and no verdict"
    ok "$(grep -q 'Streaming started' "$D"/micno*/state/log && echo 1 || echo 0)" "$CASE: nothing recorded"
}
case_ micnobody
c_micnobody() {
    MIC_WAIT_S=3 STANDIN_SKIP=setup.microphone STANDIN_MIC=0 hw micnobody --loopback --no-physical; ends 2; prompts setup.microphone 1
    says "microphone: undecided, no answer in "; says "not run: macOS's question about the microphone wasn't answered"
}
case_ micunknown
c_micunknown() {
    STANDIN_MIC=none hw micunknown --no-physical; ends 0; none FAIL; prompts setup.microphone 0
    says "If macOS asks about the microphone, click Allow (or OK)"; says "microphone: not known; the first stream started in "
}
case_ nostart
c_nostart() { STANDIN_NOSTART=1 hw nostart --no-physical; ends 1; timed "didn't start (after " "): chrec: the stream didn't start (error 35, 0x00000023)"; is "channels" FAIL; }
# captools: the latency tools themselves, built with CoreAudio's calls stood in for: a device named STANDIN, whose input is
# its output looped back, or silence (CAP=silence), or whose stream doesn't start (CAP=nostart: the error a start held for
# 180 s gave a tester).
case_ captools
c_captools() {
    local O=$D/captools t out
    mkdir -p "$O"
    cat > "$O/standin.h" <<'EOF'
#include <CoreAudio/CoreAudio.h>
#include <stdlib.h>
#include <string.h>
static AudioDeviceIOProc t_proc;
static OSStatus t_get(AudioObjectID o, const AudioObjectPropertyAddress *a, UInt32 qs, const void *q, UInt32 *size, void *out) {
    switch (a->mSelector) {
        case kAudioHardwarePropertyDevices: *(AudioObjectID *)out = 2; *size = sizeof(AudioObjectID); return 0;
        case kAudioObjectPropertyName: *(CFStringRef *)out = CFStringCreateCopy(NULL, CFSTR("STANDIN")); return 0;
        case kAudioDevicePropertyNominalSampleRate: *(Float64 *)out = 48000; return 0;
        case kAudioDevicePropertyBufferFrameSize: *(UInt32 *)out = 128; return 0;
        case kAudioDevicePropertyStreamConfiguration: {
            AudioBufferList *bl = out;
            bl->mNumberBuffers = 1; bl->mBuffers[0].mNumberChannels = 2; return 0;
        }
        default: return kAudioHardwareUnknownPropertyError;
    }
}
static OSStatus t_size(AudioObjectID o, const AudioObjectPropertyAddress *a, UInt32 qs, const void *q, UInt32 *size) {
    *size = a->mSelector == kAudioDevicePropertyStreamConfiguration ? sizeof(AudioBufferList) : sizeof(AudioObjectID);
    return 0;
}
static OSStatus t_set(AudioObjectID o, const AudioObjectPropertyAddress *a, UInt32 qs, const void *q, UInt32 size, const void *in) { return 0; }
static OSStatus t_listen(AudioObjectID o, const AudioObjectPropertyAddress *a, AudioObjectPropertyListenerProc p, void *c) { return 0; }
static OSStatus t_create(AudioObjectID o, AudioDeviceIOProc p, void *c, AudioDeviceIOProcID *id) { t_proc = p; *id = p; return 0; }
static OSStatus t_stop(AudioObjectID o, AudioDeviceIOProcID id) { return 0; }
// A start: 3 s of 128-frame cycles at once, each one's input the output of the cycle before.
static OSStatus t_start(AudioObjectID o, AudioDeviceIOProcID id) {
    static float in[256], out[256];
    const char *cap = getenv("CAP");
    if (cap && !strcmp(cap, "nostart")) return 0x10004003;
    for (int i = 0; i < 1125; i++) {
        AudioBufferList il = { 1, { { 2, sizeof in, in } } }, ol = { 1, { { 2, sizeof out, out } } };
        AudioTimeStamp now = { .mSampleTime = i * 128.0 };
        t_proc(o, &now, &il, &now, &ol, &now, NULL);
        if (cap && !strcmp(cap, "silence")) memset(in, 0, sizeof in); else memcpy(in, out, sizeof in);
    }
    return 0;
}
#define AudioObjectGetPropertyData t_get
#define AudioObjectGetPropertyDataSize t_size
#define AudioObjectSetPropertyData t_set
#define AudioObjectAddPropertyListener t_listen
#define AudioObjectRemovePropertyListener t_listen
#define AudioDeviceCreateIOProcID t_create
#define AudioDeviceDestroyIOProcID t_stop
#define AudioDeviceStart t_start
#define AudioDeviceStop t_stop
EOF
    captool() { cc -O1 -w -include "$O/standin.h" -I"$ROOT/plugin" -framework CoreAudio -framework CoreFoundation "$ROOT/tools/latency/$1.c" -o "$O/$1"; }
    captool sinetest; ok $? "$CASE: sinetest builds on the stand-in"
    out=$("$O/sinetest" STANDIN 1 1 2 2>&1); t=$?
    [ $t = 0 ] && case $out in *"RESULT: 0 glitches, 0 level drops"*) true ;; *) false ;; esac; ok $? "$CASE: sinetest, the tone back: 0 glitches" "exit $t: $(echo "$out" | tail -1)"
    out=$(CAP=silence "$O/sinetest" STANDIN 1 1 2 2>&1); t=$?
    [ $t = 1 ] && case $out in *"0 glitches"*) false ;; *"RESULT: FAILED: the tone on output 1 didn't come back on input 1"*) true ;; *) false ;; esac
    ok $? "$CASE: sinetest, silence back: FAILED, not 0 glitches" "exit $t: $(echo "$out" | tail -1)"
    for t in "sinetest 1 1 2" "rtlat 1 1 1" "chrec 1 -" "chtone 1 1" "chancheck 1 2 2"; do
        # shellcheck disable=SC2086  # t: the tool's name and its arguments
        set -- $t
        captool "$1" && out=$(tool=$1; shift; CAP=nostart "$O/$tool" STANDIN "$@" 2>&1); [ $? = 1 ] && [ "$out" = "$1: the stream didn't start (error 268451843, 0x10004003)" ]
        ok $? "$CASE: $1, a stream that doesn't start: said, exit 1" "$out"
    done
}
# noloop: no loopback: nothing is played through it, and nothing at the box is asked for.
case_ noloop
c_noloop() {
    hw noloop --no-physical; ends 0; none FAIL
    ok "$([ ! -e "$D/noloop/state/played" ] && echo 0 || echo 1)" "$CASE: nothing played to the loopback"
    printf '%s\n' "$OUT" | grep -q '^>>> '; ok $((!$?)) "$CASE: no prompt"
}
# nobody: nobody at the box: each step there SKIP once, the run still ends.
case_ nobody
c_nobody() { STANDIN_SKIP=all hw nobody --loopback; ends 0; none FAIL; is "unplug and replug, idle" SKIP; is "after the Mac sleeps" SKIP; }
# thrusw: a deck that stays on thru when asked for USB audio: "thru switching" FAIL, exit 1. Where there is thru.
[ "$H_NDECKS_THRU" = 0 ] || case_ thrusw
c_thrusw() { STANDIN_USB_STUCK=1 hw thrusw --no-physical; ends 1; is "thru switching" FAIL; }
# peaks: the status tool's stream hears nothing back: "input peaks" FAIL. Where the status tool has a stream.
[ "$H_PANEL_STREAM" != yes ] || case_ peaks
c_peaks() { STANDIN_PEAKS_LOW=1 hw peaks --loopback --no-physical; ends 1; is "input peaks" FAIL "low in"; }
# stops: stopstress.sh fails: "stops under stress" FAIL with its line.
case_ stops
c_stops() { STANDIN_STOPS_RC=1 hw stops --no-physical; ends 1; is "stops under stress" FAIL "driver host process restarted"; }
# reserve: playback that ends beside capture instead of the driver's reserve ahead of it: the errored-packets hook FAIL.
case_ reserve
c_reserve() { STANDIN_SENT_CAPTURED=-0.5 hw reserve --loopback --no-physical; ends 1; is "fault hook: errored capture packets" FAIL "sent-captured -0.5"; }
# nosleep: something no process names holds PreventSystemSleep: the sleep test says so, and with nothing else asked
# for, the run says "not run" (exit 2).
case_ nosleep
c_nosleep() { STANDIN_PREVENT_SLEEP=1 STANDIN_SLEEP=1 hw nosleep --only-sleep; ends 2; is "after the Mac sleeps" SKIP "something that pmset -g assertions doesn't name"; }
# other: another Rane device on USB: the flasher's check while unplugged isn't run.
case_ other
c_other() { STANDIN_OTHER_RANE=1 hw other --only-replug; ends 0; is "check while unplugged" SKIP "a Rane device is still on USB"; }
std_cases

# A case named that this device doesn't have fails; so does a case that gives no check, or a line that isn't one.
for c in $ONLY; do printf '%s\n' "${CASES[@]}" | grep -qxF "$c" || echo "FAIL  $c: no such case on this device" > "$D/$c.none"; done
for c in "${CASES[@]}"; do want "$c" || continue; ( CASE=$c; "c_$c" > "$D/$c.res" 2>&1 ) & done
wait
for c in "${CASES[@]}"; do
    want "$c" || continue
    grep -q . "$D/$c.res" || echo "FAIL  $c: no check made" >> "$D/$c.res"
    stray=$(grep -vE '^(PASS|FAIL)  ' "$D/$c.res" | sed "s/^/FAIL  $c: not a check: /")
    [ -z "$stray" ] || printf '%s\n' "$stray" >> "$D/$c.res"
    grep -E '^(PASS|FAIL)  ' "$D/$c.res"
done
cat "$D"/*.none 2>/dev/null
fails=$(cat "$D"/*.res "$D"/*.none 2>/dev/null | grep -c '^FAIL')
if [ "$fails" = 0 ]; then echo "test-hwtest: PASS (output in ${KEEP#"$ROOT"/})"; else echo "test-hwtest: FAIL ($fails) (output in ${KEEP#"$ROOT"/})"; exit 1; fi
