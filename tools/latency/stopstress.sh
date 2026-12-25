#!/bin/bash
# stopstress.sh [streams] — streams stopped while the early capture read runs. Each of N short capture streams
# (default 50) gets a 20 ms USB stall from the debug build's hook just before it ends, so its stop releases the
# capture buffers while the early reader may be in them. Every stream must record (chrec exit 0), and the
# driver's host process must survive every one (the same pid: a crash in the driver restarts it). Debug build
# only, as the stall hook is; with a release build, no device or no driver host, it says "not run". It
# measures at the device's rate as it finds it.
# The first line is the result; then each stream that didn't record, with chrec's reason; then PASS or FAIL.
# Exit status 0 = pass, 1 = fail, 2 = not run. The same in every Rane driver (tools/shared.txt).
S=$(cd "$(dirname "$0")" && pwd)
B="$S/bin"                                   # built by: make latency
. "$S/../device.sh"                          # the device's facts: UNIT, SLUG, DRIVER_BUNDLE
. "$S/../facts.sh"                           # ... and from its model table: DEV where it has one model
DBG="$B/${SLUG}dbg"                          # the debug build's test-hook tool
N=${1:-50}
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT

# A device, a driver host and the debug build's hooks, or no result.
"$B/setrate" "$DEV" >/dev/null 2>&1 || { echo "not run: no \"$DEV\" device (is the $UNIT connected, and the driver loaded?)"; exit 2; }
host=$("$S/driver-host.sh" "$DRIVER_BUNDLE" 2>/dev/null) || { echo "not run: the driver's host process wasn't found"; exit 2; }
"$DBG" errpkts 0 >/dev/null 2>&1 || { echo "not run: a release build (the stall hook needs make install DEBUG=1)"; exit 2; }

# The streams: each 1 s, with the stall sent 0.7 s in. One that doesn't record is counted, its reason kept.
failed=0; : > "$TMP/failed"
for i in $(seq "$N"); do
    ( sleep 0.7; "$DBG" stall 20 >/dev/null 2>&1 ) &
    "$B/chrec" "$DEV" 1 "$TMP/stop.wav" > "$TMP/chrec.out" 2>&1 ||
        { failed=$((failed + 1)); echo "  stream $i ($(date +%H:%M:%S)): $(tail -1 "$TMP/chrec.out")" >> "$TMP/failed"; }
    wait
done
host2=$("$S/driver-host.sh" "$DRIVER_BUNDLE" 2>/dev/null)
if [ "$host2" = "$host" ] && [ $failed = 0 ]; then
    echo "$N streams, each stopped after a 20 ms stall, all recorded; driver host pid $host kept"
    echo "PASS"
else
    echo "$failed of $N streams didn't record; driver host pid $host $([ "$host2" = "$host" ] && echo kept || echo "-> ${host2:-gone}")"
    cat "$TMP/failed"
    echo "FAIL"; exit 1
fi
