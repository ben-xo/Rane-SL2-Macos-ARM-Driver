#!/bin/bash
# restartcheck.sh — three streams in a row. Each must start the deep schedule cleanly (no "Failed to
# claim", no refused enqueues) and find all its loopback clicks; the driver's host process must survive
# them all; and what each stop left behind must pass tools/stoplog.sh's rule, the one validate's driver-log
# check uses (a debug build logs the counts it reads).
# Works with release and debug builds. It measures at the device's rate as it finds it, read once at the
# start: a rate change during the run isn't followed. Exit status 0 = pass, 1 = fail, 2 = not run (no
# device, or no driver host): no result either way.
S=$(dirname "$0")
B="$S/bin"                                   # built by: make latency
. "$S/../device.sh"                          # the device's facts: SUBSYS, LOG_TAG, DRIVER_BUNDLE, UNIT
. "$S/../facts.sh"                           # ... and from its model table: DEV where it has one model
# The loop: hwtest sets it. By itself, the output is hwtest's device block's LOOP_CH, and the input its LOOP_IN_CH
# where the loop comes back on another channel (the block sets it only then), else the same channel.
LOOP_CH=$(sed -n '/^# =====/,/^# =====/s/^LOOP_CH=\([0-9]*\).*/\1/p' "$S/../hwtest.sh")
LOOP_IN_CH=$(sed -n '/^# =====/,/^# =====/s/^LOOP_IN_CH=\([0-9]*\).*/\1/p' "$S/../hwtest.sh")
LOOP_OUT=${SL_LOOP_OUT:-${SL_LOOP_CH:-$LOOP_CH}}
LOOP_IN=${SL_LOOP_IN:-${SL_LOOP_CH:-${LOOP_IN_CH:-$LOOP_OUT}}}
BUNDLE=${SL_DRIVER_BUNDLE:-$DRIVER_BUNDLE}   # the driver's bundle: its host is "Core Audio Driver (<bundle>)"
start=$(date '+%Y-%m-%d %H:%M:%S')
fail=0
# The device, and its rate, read once. No device is "not run", not a failure.
rate=$("$B/setrate" "$DEV" 2>/dev/null | grep -oE '[0-9]{5,6}' | head -1)
[ -n "$rate" ] || { echo "not run: no \"$DEV\" device (is the $UNIT connected, and the driver loaded?)"; exit 2; }
echo "$DEV at $rate Hz (read once: a rate change during the run isn't followed)"
# The driver's host process before the streams (a crash in the driver restarts it: driver-host.sh). None
# means the driver isn't loaded: "not run" too.
host=$("$S/driver-host.sh" "$BUNDLE") || { echo "not run: the driver's host process wasn't found (is the driver loaded?)"; exit 2; }

# Three streams, each measuring round-trip latency with 4 clicks.
for i in 1 2 3; do
    echo -n "stream $i: "
    line=$("$B/rtlat" "$DEV" "$LOOP_OUT" "$LOOP_IN" 4 128 | grep -E 'mean|not found' | head -1)
    echo "$line"
    echo "$line" | grep -q '(4/4 clicks)' || fail=1
done

# What the driver logged for them.
sleep 1
all=$(/usr/bin/log show --start "$start" --style compact --predicate "subsystem == \"$SUBSYS\"" 2>&1) \
    || { echo "FAIL: the system log couldn't be read: $(echo "$all" | tail -1)"; exit 1; }
log=$(echo "$all" | grep -E 'Deep-schedule playback started|Failed to claim|enqueue refused|dp result' | sed -E "s/.*\\] \\[$LOG_TAG\\] //")
echo "$log"
# Pass only if all three streams started, none failed to claim, and no enqueue was refused.
[ "$(echo "$log" | grep -c 'Deep-schedule playback started')" -ge 3 ] || { echo "FAIL: fewer than 3 streams started"; fail=1; }
echo "$log" | grep -qE 'Failed to claim|enqueue refused for frame' && { echo "FAIL: a stream did not start cleanly"; fail=1; }
# The driver's host survived the three streams.
if [ -n "$host" ]; then
    host2=$("$S/driver-host.sh" "$BUNDLE" 2>/dev/null)
    if [ "$host2" = "$host" ]; then echo "driver host pid $host kept"
    else echo "FAIL: the driver's host process restarted (pid $host -> ${host2:-gone})"; fail=1; fi
fi
# What each stop left behind, by tools/stoplog.sh's rule (validate's driver-log check uses the same): no
# failed abort with the device attached, and every transfer still queued after the second abort completed within
# 30 ms of the release. A release build logs only failed aborts here.
if stops=$(echo "$all" | "$S/../stoplog.sh"); then echo "$stops"; else echo "FAIL: $stops"; fail=1; fi
[ $fail = 0 ] && echo "PASS" || echo "FAIL"
exit $fail
