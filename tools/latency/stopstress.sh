#!/bin/bash
# stopstress.sh [streams] — streams stopped while the early capture read runs. Each of N short capture streams
# (default 50) gets a 20 ms USB stall from the debug build's hook just before it ends, so its stop releases the
# capture buffers while the early reader may be in them. The driver's host process must survive every one (the
# same pid: a crash in the driver restarts it). Debug build only, as the stall hook is; with a release build,
# no device or no driver host, it says "not run". It measures at the device's rate as it finds it.
# Exit status 0 = pass, 1 = fail, 2 = not run.
S=$(dirname "$0")
B="$S/bin"                                   # built by: make latency
DEV=${SL_DEVICE:-SL 2}                       # CoreAudio device name (substring)
BUNDLE=${SL_DRIVER_BUNDLE:-SL2Device.driver} # the driver's bundle: its host is "Core Audio Driver (<bundle>)"
DBG=${SL_DBG_TOOL:-$B/sl2dbg}                # the debug build's test-hook tool
N=${1:-50}
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT

# A device, a driver host and the debug build's hooks, or no result.
"$B/setrate" "$DEV" >/dev/null 2>&1 || { echo "not run: no \"$DEV\" device (is the box connected, and the driver loaded?)"; exit 2; }
host=$("$S/driver-host.sh" "$BUNDLE" 2>/dev/null) || { echo "not run: the driver's host process wasn't found"; exit 2; }
"$DBG" errpkts 0 >/dev/null 2>&1 || { echo "not run: a release build (the stall hook needs make install DEBUG=1)"; exit 2; }

# The streams: each 1 s, with the stall sent 0.7 s in.
for i in $(seq "$N"); do
    ( sleep 0.7; "$DBG" stall 20 >/dev/null 2>&1 ) &
    "$B/chrec" "$DEV" 1 "$TMP/stop.wav" >/dev/null 2>&1
    wait
done
host2=$("$S/driver-host.sh" "$BUNDLE" 2>/dev/null)
if [ "$host2" = "$host" ]; then
    echo "$N streams, each stopped after a 20 ms stall; driver host pid $host kept"
    echo "PASS"
else
    echo "the driver's host process restarted (pid $host -> ${host2:-gone}) during $N stalled streams"
    echo "FAIL"; exit 1
fi
