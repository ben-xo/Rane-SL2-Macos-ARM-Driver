#!/bin/bash
# dptest.sh <seconds> [keep] — glitch test on playback, idle and then under memload (one thread per core
# copying over buffers far larger than the cache: the memory system loaded, not only the cores), plus
# the driver's deep-schedule counters from its log and the load memload applied (GB/s). The counters
# come from a debug build (make plugin DEBUG=1); without them the test fails, so a release build can't
# look like a pass. The last line before PASS or FAIL says what each half found, and when. With [keep], the
# samples around each glitch go to <keep>-idle-samples.txt or <keep>-loaded-samples.txt.
# Exit status 0 = no glitches in either run and counters present.
S=$(dirname "$0")
B="$S/bin"                                   # built by: make latency
. "$S/../device.sh"                          # the device's facts: SUBSYS, LOG_TAG
. "$S/../facts.sh"                           # ... and from its model table: DEV where it has one model
# The loop: hwtest sets it. By itself, the output is hwtest's device block's LOOP_CH, and the input its LOOP_IN_CH
# where the loop comes back on another channel (the block sets it only then), else the same channel.
LOOP_CH=$(sed -n '/^# =====/,/^# =====/s/^LOOP_CH=\([0-9]*\).*/\1/p' "$S/../hwtest.sh")
LOOP_IN_CH=$(sed -n '/^# =====/,/^# =====/s/^LOOP_IN_CH=\([0-9]*\).*/\1/p' "$S/../hwtest.sh")
LOOP_OUT=${SL_LOOP_OUT:-${SL_LOOP_CH:-$LOOP_CH}}
LOOP_IN=${SL_LOOP_IN:-${SL_LOOP_CH:-${LOOP_IN_CH:-$LOOP_OUT}}}
SECS=${1:?usage: dptest.sh <seconds> [keep]}
KEEP=${2:-}
LOADOUT=$(mktemp -t dptest-memload)
trap 'rm -f "$LOADOUT"' EXIT
. "$S/../together.sh"                       # the loaded run waits until no other device is being tested
fail=0; halves=""
# Run twice: once idle, once under memload.
for load in idle loaded; do
    # Start the memory load for the second run.
    pid=""
    if [ "$load" = loaded ]; then
        [ -x "$B/memload" ] || { echo "FAIL: $B/memload missing (make latency)"; exit 1; }
        alone memload
        "$B/memload" > "$LOADOUT" & pid=$!
        sleep 2                                  # its buffers allocated and the copying under way
    fi
    start=$(date '+%Y-%m-%d %H:%M:%S')
    echo "=== $load, $SECS s"

    # The glitch test itself.
    out=$("$B/sinetest" "$DEV" "$LOOP_OUT" "$LOOP_IN" "$SECS" 128 ${KEEP:+"$KEEP-$load-samples.txt"} 2>&1)
    echo "$out"
    if echo "$out" | grep -q 'RESULT: 0 glitches, 0 level drops'; then half="no glitch"
    else
        fail=1; half=$(echo "$out" | sed -n 's/^FOUND: //p')
        [ -n "$half" ] || half="no result ($(echo "$out" | tail -1))"
    fi
    # Stop the load, and say how much it applied.
    if [ -n "$pid" ]; then
        kill -TERM "$pid" 2>/dev/null; wait "$pid" 2>/dev/null
        cat "$LOADOUT"
        alone_done
    fi

    # The driver's counters for that stream (debug build only).
    sleep 1
    counters=$(/usr/bin/log show --start "$start" --style compact --predicate "subsystem == \"$SUBSYS\"" 2>/dev/null \
        | grep -E 'dp result|dp enqueue refused|capture handler vs bus' | sed -E "s/.*\] \[$LOG_TAG\] //" | tail -4)
    if [ -z "$counters" ]; then
        echo "no driver counters in the log (is the driver a debug build? make plugin DEBUG=1)"
        fail=1; half="$half, no driver counters in the log"
    else
        echo "$counters"
        # Playback packets that USB reports as failed: the one sign that a glitch began in the Mac's USB.
        lost=$(echo "$counters" | sed -nE 's/.*playback packets failed on USB ([0-9]+) of .*/\1/p' | tail -1)
        [ "$half" = "no glitch" ] && [ "${lost:-0}" = 0 ] || half="$half${lost:+, $lost playback packets failed on USB}"
    fi
    halves="$halves${halves:+; }$load half: $half"
done
echo "$halves"
[ $fail = 0 ] && echo "PASS" || echo "FAIL"
exit $fail
