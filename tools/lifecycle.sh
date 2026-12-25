#!/bin/bash
# lifecycle.sh [<checkout>...] [--only <step>...] | --list | --help — the box's life on USB that only someone at the
# box can test, for this checkout's box and every other checkout's given, all attached to this Mac at once: one
# window, one set of steps at the boxes, each prompt naming every box it is for. `make lifecycle WITH="<checkout>..."`.
# For the maintainers; it installs nothing, and only the listen step's coreaudiod restart asks for administrator approval.
#
# The steps, in this order (--only takes their names):
#   cold      every box unplugged, Audio MIDI Setup opened, then each box plugged in, one at a time: it connects
#             once, its device is listed once, and (debug build) one settle check runs for it
#   restart   each box's cable out and straight back in, within a second, idle: the box comes back, its device is
#             listed once, one settle check, no command left without a reply after it is back
#   double    unplugged and plugged in twice within 2 s, idle: one settle check, the last connection's
#   startio   unplugged and plugged back in while a client starts a stream over and over: streams started up to the
#             unplug, and nothing crashed (the driver's host process and coreaudiod the same)
#   stream    as restart, while a stream runs: the stream ends with the old device, and a new one starts on the box
#   listen    whether a client that listens to the driver, instead of polling it, hears every change (the Api frameworks'
#             events): a listener for each box (tools/latency/listencheck) runs through the whole
#             run, and after each step it checks that a report the driver queues is heard (the driver queues one at a
#             sample-rate change: setrate to another rate the device lists and back). A box that sets its own rate
#             (hwtest's RATE_CONTROL=box) has its rate switch (RATE_SWITCH, as printed) set to its other rate and back
#             by the person at it, the last step at the boxes, and its report heard then; its other checks are SKIP. A
#             box whose rate is fixed can make no report: its checks are SKIP. Then,
#             with nobody needed: the box closed as after a USB exception (the debug build's `<slug>dbg fault`) and
#             opened again, the status heard; the device set up again (`<slug>dbg relist`), the listener moved to it;
#             and coreaudiod restarted (tools/restart-audio.sh, administrator approval), a report heard after it
# Every step also checks that the driver's host process and coreaudiod are the ones from before it: a crash in the
# driver restarts its host. The checks marked "debug build" read lines only the debug build logs (make install
# DEBUG=1); with a release build they are SKIP.
#
# Before it: each box attached and running, its driver installed (its status tool in /usr/local/bin), and the
# latency tools built (it runs `make latency` here). A box that isn't attached is left out. The first step waits up to
# HWTEST_GATE_WAIT (default 900 s) for someone to come, each later one HWTEST_WAIT (300 s); a step nobody does is a
# SKIP. Everything goes to build/lifecycle-<date>-<time>/: this output, and each driver's log for the run.
# Exit status: 0 = nothing failed, 1 = something failed, 2 = not run.
# The same in the SL 2, SL 3, SL 4 and Sixty-series drivers.
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
FIRST_WAIT=${HWTEST_GATE_WAIT:-900}
NEXT_WAIT=${HWTEST_WAIT:-300}
BACK_S=30                 # how long a box has to connect again once it is back on USB
SETTLE_S=6                # after it connects: the settle check runs 2 s after a connection (SETTLE_CHECK_MS), with room
ALL_STEPS="cold restart double startio stream listen"
B="$ROOT/tools/latency/bin"

usage() { echo "usage: tools/lifecycle.sh [<checkout>...] [--only <step>...] | --list | --help"; }
ROOTS=("$ROOT"); ONLY=""; only=0
for a in "$@"; do
    case $a in
        --help | -h) sed -n '2,/^set -u$/p' "$0" | sed '$d' | sed 's/^# \{0,1\}//'; exit 0 ;;
        --list) echo "$ALL_STEPS" | tr ' ' '\n'; exit 0 ;;
        --only) only=1 ;;
        -*) usage; exit 2 ;;
        *)  if [ $only = 1 ]; then
                case " $ALL_STEPS " in *" $a "*) ONLY="$ONLY $a" ;; *) echo "not run: no step \"$a\" (--list gives them)"; exit 2 ;; esac
            else
                r=$(cd "$a" 2>/dev/null && pwd) || { echo "not run: no folder $a"; exit 2; }
                [ "$r" = "$ROOT" ] || ROOTS+=("$r")
            fi ;;
    esac
done
[ $only = 0 ] || [ -n "$ONLY" ] || { usage; exit 2; }
STEPS=${ONLY:-$ALL_STEPS}; STEPS=${STEPS# }
asked() { case " $STEPS " in *" $1 "*) return 0 ;; esac; return 1; }

# ---------------------------------------------------------------------------------------------------- the boxes
# By box number, from each checkout's tools/device.sh and tools/facts.sh (its model table's): its name, slug, log
# subsystem and tag, status tool, USB identity, and driver bundle.
SOCKS=(); DEVS=(); SLUGS=(); SUBS=(); PANELS=(); IDS=(); FWS=(); BOOTS=(); BUNDLES=(); UNITS=()
RCTLS=(); RSWS=(); RSWWS=(); RATESS=()   # who sets the rate and the rates (facts.sh); the rate switch and where (hwtest's block)
for r in "${ROOTS[@]}"; do
    [ -r "$r/tools/device.sh" ] && [ -r "$r/tools/facts.sh" ] || { echo "not run: $r has no tools/device.sh or tools/facts.sh"; exit 2; }
    # shellcheck source=/dev/null disable=SC2153
    f=$(. "$r/tools/device.sh"; . "$r/tools/facts.sh"; printf '%s|%s|%s|%s|%s|%s|%s|%s|%s\n' "$DEV" "$SLUG" "$SUBSYS" "$PANEL_NAME" "$USB_ID" \
        "$USB_FIRMWARE" "$USB_BOOT_BCD" "$DRIVER_BUNDLE" "$UNIT")
    IFS='|' read -r dev slug sub panel ids fw boot bundle unit <<< "$f"
    for s in ${SLUGS[@]+"${SLUGS[@]}"}; do [ "$s" != "$slug" ] || { echo "not run: two checkouts for the $dev"; exit 2; }; done
    UNITS+=("$unit"); DEVS+=("$dev"); SLUGS+=("$slug"); SUBS+=("$sub"); PANELS+=("/usr/local/bin/$panel"); IDS+=("$ids"); FWS+=("$fw")
    BOOTS+=("$boot"); BUNDLES+=("$bundle")
    # Who sets the rate and the rates (facts.sh); the rate switch and where it is, from hwtest's device block (between its
    # "# ====" lines: plain assignments, check 16's keys).
    # shellcheck source=/dev/null disable=SC2153  # RATES: set by the checkout's facts.sh, sourced here
    f=$(. "$r/tools/facts.sh"; eval "$(sed -n '/^# =\{20,\}/,/^# =\{20,\}/p' "$r/tools/hwtest.sh" 2>/dev/null | grep -E '^(RATE_SWITCH|RATE_SWITCH_WHERE)=')"
        printf '%s|%s|%s|%s\n' "$RATE_CONTROL" "${RATE_SWITCH:-}" "${RATE_SWITCH_WHERE:-}" "$RATES")
    IFS='|' read -r rctl rsw rsww rates <<< "$f"
    RCTLS+=("$rctl"); RSWS+=("$rsw"); RSWWS+=("$rsww"); RATESS+=("$rates")
done

T="$ROOT/build/lifecycle-$(date +%Y%m%d-%H%M%S)"
mkdir -p "$T"
exec > >(tee "$T/lifecycle.txt") 2>&1
T0=$(date '+%Y-%m-%d %H:%M:%S')

now() { date '+%Y-%m-%d %H:%M:%S'; }
list() {   # <word>...: "a", "a and b", "a, b and c"
    local out=""
    while [ $# -gt 0 ]; do
        if [ -z "$out" ]; then out=$1; elif [ $# = 1 ]; then out="$out and $1"; else out="$out, $1"; fi; shift
    done
    echo "$out"
}
names() { local w=() i; for i in "$@"; do w+=("the ${DEVS[i]}"); done; list "${w[@]}"; }   # <box>...: "the SL 2 and the SL 3"
# "the SL 2's and SL 3's USB cables": each box's possessive, for a prompt.
cables() {
    local w=() i
    for i in "$@"; do w+=("${DEVS[i]}'s"); done
    if [ $# = 1 ]; then echo "the ${w[0]} USB cable"; else echo "the $(list "${w[@]}") USB cables"; fi
}
them() { if [ $# = 1 ]; then echo it; else echo them; fi; }
# The USB socket each box's cable is in, as printed on the box, where it has two: its panel's status gives an "Other Port"
# line only for a box with two, and "USB Port" says which this Mac is on (A or B). read_sockets reads them before an
# unplug; into <box>... is what a plug prompt adds: for one box ", to the SL 4's USB A socket"; for several, each socket
# against its box, so it can't read as every cable's: " (the SL 4's to its USB A socket)"; or nothing.
read_sockets() {
    local i p
    for i in "${BOXES[@]}"; do
        SOCKS[i]=""
        status "$i" | grep -q '^  Other Port *:' || continue
        p=$(status "$i" | sed -nE 's/^  USB Port *: *([AB])([^A-Za-z].*)?$/\1/p' | head -1)
        [ -z "$p" ] || SOCKS[i]=$p
    done
}
into() {
    local w=() i
    if [ $# = 1 ]; then [ -z "${SOCKS[$1]:-}" ] || echo ", to the ${DEVS[$1]}'s USB ${SOCKS[$1]} socket"; return; fi
    for i in "$@"; do [ -z "${SOCKS[i]:-}" ] || w+=("the ${DEVS[i]}'s to its USB ${SOCKS[i]} socket"); done
    [ ${#w[@]} = 0 ] || echo " ($(list "${w[@]}"))"
}   # <box>...: what a plug prompt adds after naming the cables
# The box on USB with its firmware running, from the USB registry, without the driver: as hwtest's on_usb.
on_usb() {   # <box>
    ioreg -p IOUSB -l -w0 2>/dev/null | awk -v ids="${IDS[$1]}" -v fw="${FWS[$1]}" -v boot="${BOOTS[$1]}" '
        BEGIN { k = split(ids, w, /[ \t]+/); for (i = 1; i < k; i += 2) want[w[i] " " w[i + 1]] = 1 }
        /\+-o /{ v = 0; p = 0; b = -1; n = 0 }
        /"idVendor" = /{ v = $NF } /"idProduct" = /{ p = $NF } /"bcdDevice" = /{ b = $NF } /"USB Product Name" = /{ n = 1 }
        ((v " " p) in want) && (fw == "name" ? n : b > 0) && (boot == "" || b != boot + 0) { f = 1 } END { exit !f }'
}
status() { "${PANELS[$1]}" status 2>&1; }
connected() { status "$1" | grep -q 'USB Connected : YES'; }
debug_build() { status "$1" | grep -E '^ *Driver Build *:' | grep -q DEBUG; }
host_pid() { "$ROOT/tools/latency/driver-host.sh" "${BUNDLES[$1]}" 2>/dev/null; }
# How many audio devices of the box's name the Mac lists: one, after every step.
# A driver's devices, by UID: each Rane driver's device UID starts with com.rane.<slug>.hal.device (a device's name can be
# its model's, as the Sixty-series driver's are, not DEV, the latency tools' name for it).
devices() { "$B/devlist" "com.rane.${SLUGS[$1]}.hal.device"; }
listed() { devices "$1" | wc -l | tr -d ' '; }
# The box's driver log since <time>, its lines matching <pattern>, counted.
log_count() {   # <box> <time> <pattern>
    /usr/bin/log show --start "$2" --style compact --predicate "subsystem == \"${SUBS[$1]}\"" 2>/dev/null | grep -cE "$3"
}
# wait_for <seconds> <description> <command...>: check every half second.
wait_for() {
    local s=$1 what=$2 t0=$SECONDS; shift 2
    while ! "$@" >/dev/null 2>&1; do
        [ $((SECONDS - t0)) -lt "$s" ] || { echo "      timed out after $s s waiting for: $what"; return 1; }
        sleep 0.5
    done
}
# shellcheck disable=SC2329   # (wait_for runs it)
not() { ! "$@"; }
# A prompt, in the format every Rane test uses: the instruction, then its wait and step id.
act() { printf '>>> %s\n    (waits up to %s s for the change; %s)\n' "$2" "$3" "$1"; }
WAIT=$FIRST_WAIT
next_wait() { WAIT=$NEXT_WAIT; }

RESULTS=()
record() {   # <PASS|FAIL|SKIP> <box> <test> [detail]
    RESULTS+=("$1|${DEVS[$2]}: $3|${4:-}")
    printf '%-4s  %s: %s%s\n' "$1" "${DEVS[$2]}" "$3" "${4:+  ($4)}"
    return 0
}

# ---------------------------------------------------------------------------------------------------- before
echo "lifecycle: $(list "${DEVS[@]}"), steps: $STEPS"
make -s -C "$ROOT" latency >/dev/null 2>&1 || { echo "not run: the latency tools didn't build (make latency)"; exit 2; }
BOXES=(); DEBUG=()
for i in "${!DEVS[@]}"; do
    if [ ! -x "${PANELS[i]}" ]; then echo "      the ${DEVS[i]} is left out: its driver isn't installed (no ${PANELS[i]})"
    elif ! on_usb "$i"; then echo "      the ${DEVS[i]} is left out: it isn't attached"
    elif ! connected "$i"; then echo "      the ${DEVS[i]} is left out: attached, but its driver doesn't have it"
    else BOXES+=("$i"); if debug_build "$i"; then DEBUG[i]=1; else DEBUG[i]=0; echo "      the ${DEVS[i]} runs a release build: the debug-build checks are SKIP"; fi
    fi
done
[ ${#BOXES[@]} -gt 0 ] || { echo "lifecycle: not run: no box to test"; exit 2; }
# Each box by its device's own name, without "Rane" (the model, where the driver drives several), in the prompts and
# results; the latency tools find it by that too.
for i in "${BOXES[@]}"; do
    n=$(devices "$i" | head -1 | cut -f2 | sed 's/^Rane //')
    [ -z "$n" ] || DEVS[i]=$n
done
# What the texts call them: the units' word ("box", "mixer"), "boxes" for several kinds.
kinds=$(for i in "${BOXES[@]}"; do echo "${UNITS[i]}"; done | sort -u)
if [ "$(echo "$kinds" | wc -l | tr -d ' ')" = 1 ]; then UNIT1=$kinds; UNITN=${kinds}s; else UNIT1=box; UNITN=boxes; fi
[ "$UNITN" != boxs ] || UNITN=boxes
echo "      testing $(names "${BOXES[@]}")"
echo "      the steps at the $UNITN come one after another: unplugging and plugging in each $UNIT1's USB cable"

# The listeners, for the listen step: one for each box from here to the end, each to its own file. A driver's status
# and report queue properties are its slug's first three letters and s, q ('sl2s', 'sl2q'; the Sixty's 'sixs', 'sixq').
LISTEN=0; LPIDS=()
if asked listen; then
    LISTEN=1
    for i in "${BOXES[@]}"; do
        "$B/listencheck" "${DEVS[i]}" "${SLUGS[i]:0:3}s" "${SLUGS[i]:0:3}q" > "$T/${SLUGS[i]}-listen.txt" 2>&1 &
        LPIDS+=($!)
    done
fi
# heard_since <box> <seconds since 1970> <what>: the listener's lines of that kind since then.
heard_since() { awk -v t="$2" -v w="$3" '$1 >= t && $2 == w { n++ } END { print n + 0 }' "$T/${SLUGS[$1]}-listen.txt"; }
# shellcheck disable=SC2329   # (wait_for runs it)
queue_heard() { [ "$(heard_since "$1" "$2" queue)" -gt 0 ]; }   # <box> <since>: a report heard since then
# report_now <box>: have the driver queue a report: a sample-rate change to another rate the device lists, and back.
# 1 where it lists one rate (the box sets it, or the rate is fixed).
report_now() {
    local out now other r
    out=$("$B/setrate" "${DEVS[$1]}" 2>/dev/null) || return 1
    now=$(echo "$out" | sed -nE 's/.*: ([0-9]+) Hz.*/\1/p')
    other=""; for r in $(echo "$out" | sed -nE 's/.*available: ([0-9 ]+)\).*/\1/p'); do [ "$r" = "$now" ] || other=$r; done
    [ -n "$other" ] || return 1
    "$B/setrate" "${DEVS[$1]}" "$other" >/dev/null 2>&1; sleep 1
    "$B/setrate" "${DEVS[$1]}" "$now" >/dev/null 2>&1; sleep 1
}
# heard <box> <after what>: a report the driver queues now is heard by the listener (listen step).
heard() {
    [ "$LISTEN" = 1 ] || return 0
    local t; sleep 1; t=$(date +%s)
    if ! report_now "$1"; then
        if [ "${RCTLS[$1]}" = fixed ]; then record SKIP "$1" "a report heard after $2" "the device has one rate, so no report can be made"
        else record SKIP "$1" "a report heard after $2" "the device lists one rate: no report without someone at the box"; fi
        return
    fi
    sleep 1
    if [ "$(heard_since "$1" "$t" queue)" -gt 0 ]; then record PASS "$1" "a report heard after $2"
    else record FAIL "$1" "a report heard after $2" "the driver queued one (a rate change); the listener heard nothing"; fi
}

caud=$(pgrep -x coreaudiod)
HOSTS=(); for i in "${BOXES[@]}"; do HOSTS[i]=$(host_pid "$i"); done
# kept <box>: the driver's host process and coreaudiod are the ones from the start; else what changed.
kept() {
    local h; h=$(host_pid "$1")
    [ -n "${HOSTS[$1]}" ] && [ "$h" = "${HOSTS[$1]}" ] && [ "$(pgrep -x coreaudiod)" = "$caud" ] && return 0
    echo "driver host pid ${HOSTS[$1]:-none} -> ${h:-none}, coreaudiod pid $caud -> $(pgrep -x coreaudiod)"; return 1
}
# back <box> <since> <test> [settle checks wanted]: the box connected again, its device listed once, nothing crashed,
# and (debug build) the settle checks since <since> and no command left without a reply since it came back. PASS or FAIL.
back() {
    local i=$1 since=$2 test=$3 want=${4:-1} n k why="" back_at settles
    if ! wait_for $BACK_S "the ${DEVS[i]} to connect" connected "$i"; then record FAIL "$i" "$test" "back on USB, not connected within $BACK_S s"; return; fi
    back_at=$(now); sleep $SETTLE_S
    n=$(listed "$i"); [ "$n" = 1 ] || why="$why; listed $n times"
    k=$(kept "$i") || why="$why; $k"
    if [ "${DEBUG[i]}" = 1 ]; then
        settles=$(log_count "$i" "$since" 'settle check, connection')
        [ "$settles" = "$want" ] || why="$why; $settles settle checks, not $want"
        n=$(log_count "$i" "$back_at" 'no reply within'); [ "$n" = 0 ] || why="$why; $n commands without a reply after it was back"
    fi
    if [ -z "$why" ]; then record PASS "$i" "$test" "listed once$([ "${DEBUG[i]}" = 1 ] && echo ", $settles settle check")"
    else record FAIL "$i" "$test" "${why#; }"; fi
    # (Not while the stream step's streams may still run: a rate change waits for them. That step asks after them.)
    [ "${NO_HEARD:-0}" = 1 ] || heard "$i" "$test"
}
# replugged <since> <box>...: the driver saw each box go since then, each box's count in GONE: its "USB disconnected",
# once for each unplug (a restarted box whose new device arrives first logs that arrival too, and the old device's
# removal once).
GONE=()
replugged() {
    local since=$1 i all=0; shift
    for i in "$@"; do GONE[i]=$(log_count "$i" "$since" 'USB disconnected'); [ "${GONE[i]}" -gt 0 ] || all=1; done
    return $all
}

# ---------------------------------------------------------------------------------------------------- cold
if asked cold; then
    echo "--- the cold plug, with Audio MIDI Setup open"
    read_sockets
    act phys.cold.unplug "Unplug $(cables "${BOXES[@]}")." "$WAIT"
    gone=()
    for i in "${BOXES[@]}"; do
        if wait_for "$WAIT" "the ${DEVS[i]} to leave USB" not on_usb "$i"; then gone+=("$i"); else record SKIP "$i" "cold plug" "not unplugged within $WAIT s"; fi
        next_wait
    done
    if [ ${#gone[@]} -gt 0 ]; then
        ams=0; pgrep -xq "Audio MIDI Setup" || ams=1
        open -g -a "Audio MIDI Setup"; sleep 3
        for i in "${gone[@]}"; do
            since=$(now)
            act "phys.cold.plug.${SLUGS[i]}" "Plug the ${DEVS[i]}'s USB cable back in$(into "$i")." "$WAIT"
            if ! wait_for "$WAIT" "the ${DEVS[i]} on USB" on_usb "$i"; then record SKIP "$i" "cold plug" "not plugged in within $WAIT s"; continue; fi
            back "$i" "$since" "cold plug, Audio MIDI Setup open"
            n=$(log_count "$i" "$since" 'USB connected$'); [ "$n" = 1 ] || record FAIL "$i" "cold plug: one connection" "$n"
        done
        [ $ams = 0 ] || osascript -e 'quit app "Audio MIDI Setup"' >/dev/null 2>&1
    fi
fi

# ---------------------------------------------------------------------------------------------------- restart, double
# A quick replug of every box at once, idle: <step> <test> <instruction> <settle checks wanted> <unplugs wanted>.
quick() {
    local step=$1 test=$2 how=$3 want=$4 times=$5 since i t0
    since=$(now)
    act "phys.$step" "$how" "$WAIT"
    t0=$SECONDS
    if ! wait_for "$WAIT" "each $UNIT1 to be unplugged" replugged "$since" "${BOXES[@]}"; then :; fi
    next_wait
    # A second unplug, where one is wanted, comes within 2 s of the first: 4 s more lets it reach the log.
    [ "$times" = 1 ] || { sleep 4; replugged "$since" "${BOXES[@]}"; }
    for i in "${BOXES[@]}"; do
        if [ "${GONE[i]:-0}" = 0 ]; then record SKIP "$i" "$test" "not unplugged within $WAIT s"
        elif [ "${GONE[i]}" -lt "$times" ]; then wait_for $BACK_S "the ${DEVS[i]} on USB" on_usb "$i"; record SKIP "$i" "$test" "unplugged ${GONE[i]} time(s), not $times"
        elif ! wait_for $BACK_S "the ${DEVS[i]} on USB" on_usb "$i"; then record SKIP "$i" "$test" "not plugged back in within $BACK_S s"
        else back "$i" "$since" "$test" "$want"; fi
    done
}
if asked restart; then
    echo "--- a restart, idle"
    read_sockets
    quick restart "restart, idle" "Unplug $(cables "${BOXES[@]}") and plug $(them "${BOXES[@]}") straight back in$(into "${BOXES[@]}"), within a second." 1 1
fi
if asked double; then
    echo "--- unplugged twice within 2 s, idle"
    read_sockets
    quick double "replugged twice within 2 s" "Unplug $(cables "${BOXES[@]}"), plug $(them "${BOXES[@]}") in, unplug $(them "${BOXES[@]}") and plug $(them "${BOXES[@]}") in again$(into "${BOXES[@]}"), all within 2 seconds." 1 2
fi

# ---------------------------------------------------------------------------------------------------- startio
if asked startio; then
    echo "--- unplugged while streams start"
    since=$(now); pids=()
    # For each box, a client that starts a short stream over and over: each start is a StartIO.
    for i in "${BOXES[@]}"; do
        ( while :; do "$B/chrec" "${DEVS[i]}" 0.3 - >/dev/null 2>&1; sleep 0.05; done ) &
        pids+=($!)
    done
    sleep 2
    read_sockets
    act phys.startio.unplug "Unplug $(cables "${BOXES[@]}") now, while streams start." "$WAIT"
    gone=()
    for i in "${BOXES[@]}"; do
        if wait_for "$WAIT" "the ${DEVS[i]} to leave USB" not on_usb "$i"; then gone+=("$i"); else record SKIP "$i" "StartIO during an unplug" "not unplugged within $WAIT s"; fi
        next_wait
    done
    sleep 3
    if [ ${#gone[@]} -gt 0 ]; then
        act phys.startio.plug "Plug $(cables "${gone[@]}") back in$(into "${gone[@]}")." "$WAIT"
        for i in "${gone[@]}"; do
            if ! wait_for "$WAIT" "the ${DEVS[i]} on USB" on_usb "$i"; then record SKIP "$i" "StartIO during an unplug" "not plugged back in within $WAIT s"; continue; fi
            started=$(log_count "$i" "$since" 'Streaming started')
            back "$i" "$since" "StartIO during an unplug" 1
            [ "$started" -gt 0 ] || record FAIL "$i" "StartIO during an unplug: streams started" "none: the client's streams didn't start, so nothing was tested"
        done
    fi
    # (A stream under way when its loop stops ends by itself within 0.3 s.)
    for p in "${pids[@]}"; do kill "$p" 2>/dev/null; done; wait "${pids[@]}" 2>/dev/null; sleep 1
fi

# ---------------------------------------------------------------------------------------------------- stream
if asked stream; then
    echo "--- a restart while streaming"
    since=$(now); pids=()
    for i in "${BOXES[@]}"; do "$B/chrec" "${DEVS[i]}" $((WAIT + 60)) - >/dev/null 2>&1 & pids+=($!); done
    sleep 2
    read_sockets
    NO_HEARD=1 quick stream "restart while streaming" "Unplug $(cables "${BOXES[@]}") and plug $(them "${BOXES[@]}") straight back in$(into "${BOXES[@]}"), within a second, while a stream runs." 1 1
    for p in "${pids[@]}"; do kill "$p" 2>/dev/null; done; wait "${pids[@]}" 2>/dev/null
    for i in "${BOXES[@]}"; do
        if [ "${GONE[i]:-0}" = 0 ] || ! connected "$i"; then continue; fi
        # The old stream's end: the HAL's stop after the removal, the removal's count of clients streaming, or a restarted box's device set up again.
        ended=$(log_count "$i" "$since" 'Streaming stopped \(box disconnected\)|were streaming when the box was unplugged|restarted while streaming')
        t=$(now)
        if "$B/chrec" "${DEVS[i]}" 2 - >/dev/null 2>&1 && [ "$(log_count "$i" "$t" 'Streaming started')" -gt 0 ] && [ "$ended" -gt 0 ]; then
            record PASS "$i" "a new stream after the restart" "the old one ended with its device"
        else
            record FAIL "$i" "a new stream after the restart" "old stream's end logged: $ended; a new stream $([ "$(log_count "$i" "$t" 'Streaming started')" -gt 0 ] && echo started || echo "didn't start")"
        fi
        heard "$i" "restart while streaming"
    done
fi

# ---------------------------------------------------------------------------------------------------- listen
if [ "$LISTEN" = 1 ]; then
    echo "--- the listeners, with nobody needed"
    for i in "${BOXES[@]}"; do
        dbg="${ROOTS[i]}/tools/latency/bin/${SLUGS[i]}dbg"
        # The box closed as after a USB exception, then opened again by a short stream (a stream's start opens the box in
        # every driver; not every status tool has a command that asks the box): the status heard twice, closed and open.
        t=$(date +%s)
        if [ "${DEBUG[i]}" != 1 ] || ! "$dbg" fault >/dev/null 2>&1; then record SKIP "$i" "the status heard at a fault and the reopen" "needs the debug build's ${SLUGS[i]}dbg fault"
        else
            sleep 1; "$B/chrec" "${DEVS[i]}" 0.3 - >/dev/null 2>&1
            wait_for $BACK_S "the ${DEVS[i]} to connect" connected "$i"; sleep 1
            n=$(heard_since "$i" "$t" status)
            if [ "$n" -ge 2 ]; then record PASS "$i" "the status heard at a fault and the reopen" "$n changes"
            else record FAIL "$i" "the status heard at a fault and the reopen" "$n status changes heard, not 2 or more"; fi
            heard "$i" "a fault"
        fi
        # The device set up again: out of the HAL's list and back, the listener moved to it.
        t=$(date +%s)
        if [ "${DEBUG[i]}" != 1 ] || ! "$dbg" relist >/dev/null 2>&1; then record SKIP "$i" "the listener follows a relist" "needs the debug build's ${SLUGS[i]}dbg relist"
        else
            sleep 2
            n=$(heard_since "$i" "$t" listening)
            if [ "$n" -ge 1 ]; then record PASS "$i" "the listener follows a relist"; else record FAIL "$i" "the listener follows a relist" "no list change heard, or the device not found again"; fi
            heard "$i" "a relist"
        fi
    done
    # coreaudiod restarted, once for every box: whether the listeners still hear the drivers after it.
    t=$(date +%s)
    echo "      a coreaudiod restart next: it asks for administrator approval"
    if ! sudo "$ROOT/tools/restart-audio.sh" >/dev/null 2>&1; then
        for i in "${BOXES[@]}"; do record SKIP "$i" "a report heard after a coreaudiod restart" "coreaudiod not restarted (no administrator approval)"; done
    else
        for i in "${BOXES[@]}"; do
            if ! wait_for $BACK_S "the ${DEVS[i]} back" connected "$i"; then record FAIL "$i" "a report heard after a coreaudiod restart" "the driver didn't have the box again within $BACK_S s"; continue; fi
            sleep 2
            echo "      the ${DEVS[i]}'s listener after the restart: $(heard_since "$i" "$t" devices) list changes, $(heard_since "$i" "$t" listening) times listening again"
            heard "$i" "a coreaudiod restart"
        done
        # The driver hosts are new after the restart: kept would say so for every box; nothing after this checks them.
    fi
fi
# A box that sets its own rate: its rate switch set to its other rate and back, by the person at it, last, after the
# coreaudiod restart: the report it sends heard (the listen step's queue check for it, after the restart too).
if [ "$LISTEN" = 1 ]; then
    for i in "${BOXES[@]}"; do
        [ "${RCTLS[i]}" = box ] && [ -n "${RSWS[i]}" ] || continue
        now=$("$B/setrate" "${DEVS[i]}" 2>/dev/null | sed -nE 's/.*: ([0-9]+) Hz.*/\1/p')
        other=""; for r in ${RATESS[i]}; do [ "$r" = "$now" ] || other=$r; done
        [ -n "$now" ] && [ -n "$other" ] || { record SKIP "$i" "a report heard at the ${RSWS[i]}, after the coreaudiod restart" "its rate isn't known"; continue; }
        t=$(date +%s)
        act "phys.listen.rate.${SLUGS[i]}" "Set the ${RSWS[i]}${RSWWS[i]:+ (${RSWWS[i]})} to $((other / 1000)), then back to $((now / 1000))." "$WAIT"
        if ! wait_for "$WAIT" "a report from the ${DEVS[i]}" queue_heard "$i" "$t"; then
            record SKIP "$i" "a report heard at the ${RSWS[i]}, after the coreaudiod restart" "no report within $WAIT s: the switch not set, or the report not heard"
        else
            # Back at its first rate, connected.
            wait_for 60 "the ${DEVS[i]} back at $now Hz" sh -c "\"$B/setrate\" \"${DEVS[i]}\" | grep -q ': $now Hz'"
            record PASS "$i" "a report heard at the ${RSWS[i]}, after the coreaudiod restart" "reports heard: $(heard_since "$i" "$t" queue)"
        fi
        next_wait
    done
fi
if [ "$LISTEN" = 1 ]; then
    for p in "${LPIDS[@]}"; do kill "$p" 2>/dev/null; done; wait "${LPIDS[@]}" 2>/dev/null
fi
echo ">>> That's all the steps at the $UNITN."

# ---------------------------------------------------------------------------------------------------- after
for i in "${BOXES[@]}"; do
    /usr/bin/log show --start "$T0" --style compact --predicate "subsystem == \"${SUBS[i]}\"" > "$T/${SLUGS[i]}-log.txt" 2>&1
done
echo
echo "=== lifecycle summary: $(names "${BOXES[@]}"), steps: $STEPS"
failed=0; skipped=0
for r in ${RESULTS[@]+"${RESULTS[@]}"}; do
    IFS='|' read -r v t d <<< "$r"
    printf '%-4s  %s%s\n' "$v" "$t" "${d:+  ($d)}"
    case $v in FAIL) failed=1 ;; SKIP) skipped=$((skipped + 1)) ;; esac
done
echo "Its output and each driver's log: ${T#"$ROOT"/}"
# Never a plain PASS for a run not done in full: some steps chosen, or some left undone.
part=""
[ -z "$ONLY" ] || part="only$ONLY"
[ $skipped = 0 ] || part="${part:+$part; }$skipped SKIP"
if [ $failed = 1 ]; then echo "lifecycle: FAIL"; exit 1; fi
echo "lifecycle: PASS${part:+ (not in full: $part)}"; exit 0
