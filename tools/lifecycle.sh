#!/bin/bash
# lifecycle.sh [<checkout>...] [--only <step>...] | --list | --help — the box's life on USB that only someone at the
# box can test, for this checkout's box and every other checkout's given, all attached to this Mac at once: one
# window, one set of steps at the boxes, each prompt naming every box it is for. `make lifecycle WITH="<checkout>..."`.
# For the maintainers; it installs nothing and needs no administrator approval.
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
ALL_STEPS="cold restart double startio stream"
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
STEPS=${ONLY:-$ALL_STEPS}
asked() { case " $STEPS " in *" $1 "*) return 0 ;; esac; return 1; }

# ---------------------------------------------------------------------------------------------------- the boxes
# By box number, from each checkout's tools/device.sh: its name, slug, log subsystem and tag, status tool, USB
# identity, and driver bundle.
DEVS=(); SLUGS=(); SUBS=(); PANELS=(); IDS=(); FWS=(); BOOTS=(); BUNDLES=()
for r in "${ROOTS[@]}"; do
    [ -r "$r/tools/device.sh" ] || { echo "not run: $r has no tools/device.sh"; exit 2; }
    # shellcheck source=/dev/null disable=SC2153
    f=$(. "$r/tools/device.sh"; printf '%s|%s|%s|%s|%s|%s|%s|%s\n' "$DEV" "$SLUG" "$SUBSYS" "$PANEL_NAME" "$USB_ID" \
        "$USB_FIRMWARE" "$USB_BOOT_BCD" "$DRIVER_BUNDLE")
    IFS='|' read -r dev slug sub panel ids fw boot bundle <<< "$f"
    for s in ${SLUGS[@]+"${SLUGS[@]}"}; do [ "$s" != "$slug" ] || { echo "not run: two checkouts for the $dev"; exit 2; }; done
    DEVS+=("$dev"); SLUGS+=("$slug"); SUBS+=("$sub"); PANELS+=("/usr/local/bin/$panel"); IDS+=("$ids"); FWS+=("$fw")
    BOOTS+=("$boot"); BUNDLES+=("$bundle")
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
them() { if [ $# = 1 ]; then echo it; else echo them; fi; }   # <box>...: what a prompt calls the cables after naming them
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
listed() { system_profiler SPAudioDataType 2>/dev/null | awk -v d="${DEVS[$1]}:" '{ sub(/^ +/, "") } $0 == d { n++ } END { print n + 0 }'; }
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
echo "      testing $(names "${BOXES[@]}")"
echo "      the steps at the boxes come one after another: unplugging and plugging in each box's USB cable"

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
            act "phys.cold.plug.${SLUGS[i]}" "Plug the ${DEVS[i]}'s USB cable back in." "$WAIT"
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
    if ! wait_for "$WAIT" "each box to be unplugged" replugged "$since" "${BOXES[@]}"; then :; fi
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
    quick restart "restart, idle" "Unplug $(cables "${BOXES[@]}") and plug $(them "${BOXES[@]}") straight back in, within a second." 1 1
fi
if asked double; then
    echo "--- unplugged twice within 2 s, idle"
    quick double "replugged twice within 2 s" "Unplug $(cables "${BOXES[@]}"), plug $(them "${BOXES[@]}") in, unplug $(them "${BOXES[@]}") and plug $(them "${BOXES[@]}") in again, all within 2 seconds." 1 2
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
    act phys.startio.unplug "Unplug $(cables "${BOXES[@]}") now, while streams start." "$WAIT"
    gone=()
    for i in "${BOXES[@]}"; do
        if wait_for "$WAIT" "the ${DEVS[i]} to leave USB" not on_usb "$i"; then gone+=("$i"); else record SKIP "$i" "StartIO during an unplug" "not unplugged within $WAIT s"; fi
        next_wait
    done
    sleep 3
    if [ ${#gone[@]} -gt 0 ]; then
        act phys.startio.plug "Plug $(cables "${gone[@]}") back in." "$WAIT"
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
    quick stream "restart while streaming" "Unplug $(cables "${BOXES[@]}") and plug $(them "${BOXES[@]}") straight back in, within a second, while a stream runs." 1 1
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
    done
fi

# ---------------------------------------------------------------------------------------------------- after
echo ">>> That's all the steps at the boxes."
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
