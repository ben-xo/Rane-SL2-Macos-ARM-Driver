#!/bin/bash
# dptest.sh <seconds> — glitch test on playback, idle and then under memload (one thread per core
# copying over buffers far larger than the cache: the memory system loaded, not only the cores), plus
# the driver's deep-schedule counters from its log and the load memload applied (GB/s). The counters
# come from a debug build (make plugin DEBUG=1); without them the test fails, so a release build can't
# look like a pass. Exit status 0 = no glitches in either run and counters present.
S=$(dirname "$0")
B="$S/bin"                                   # built by: make latency
DEV=${SL_DEVICE:-SL 2}                       # CoreAudio device name (substring)
SUBSYS=${SL_LOG_SUBSYSTEM:-com.rane.sl2}     # the driver's os_log subsystem
LOOP_OUT=${SL_LOOP_OUT:-${SL_LOOP_CH:-1}}     # the output the loop starts from: 1 = Left deck L (hwtest sets it)
LOOP_IN=${SL_LOOP_IN:-$LOOP_OUT}             # the input it comes back on: the same channel, unless set
SECS=${1:?usage: dptest.sh <seconds>}
LOADOUT=$(mktemp -t dptest-memload)
trap 'rm -f "$LOADOUT"' EXIT
. "$S/../together.sh"                       # the loaded run waits until no other box is being tested
fail=0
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
    out=$("$B/sinetest" "$DEV" "$LOOP_OUT" "$LOOP_IN" "$SECS" 128)
    echo "$out" | grep -E 'RESULT|glitch at|level drop|not found' | head -8
    echo "$out" | grep -q 'RESULT: 0 glitches, 0 level drops' || fail=1
    # Stop the load, and say how much it applied.
    if [ -n "$pid" ]; then
        kill -TERM "$pid" 2>/dev/null; wait "$pid" 2>/dev/null
        cat "$LOADOUT"
        alone_done
    fi

    # The driver's counters for that stream (debug build only).
    sleep 1
    counters=$(/usr/bin/log show --start "$start" --style compact --predicate "subsystem == \"$SUBSYS\"" 2>/dev/null \
        | grep -E 'dp result|dp enqueue refused|capture handler vs bus' | sed -E 's/.*\] \[SL[0-9]\] //' | tail -4)
    if [ -z "$counters" ]; then
        echo "FAIL: no driver counters in the log (is the driver a debug build? make plugin DEBUG=1)"
        fail=1
    else
        echo "$counters"
    fi
done
[ $fail = 0 ] && echo "PASS" || echo "FAIL"
exit $fail
