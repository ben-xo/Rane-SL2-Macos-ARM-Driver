#!/bin/bash
# ratechange-thru.sh — the decks' routing across a sample-rate change while a stream runs. The HAL stops and
# restarts the stream around the change (its configuration-change handshake); the driver must keep the decks on
# USB audio across it, as it does across any stop and start within its 1 s wait. A 6 s capture stream, the rate
# changed to the other one 2 s in: the routing, read back throughout from the panel's status, must never show
# a deck on thru. Then, with nothing streaming, the rate is put back and the decks must be on thru within 5 s.
# It reads the rate once at the start, and puts it back at the end. No device, panel or driver: "not run".
# Exit status 0 = pass, 1 = fail, 2 = not run.
S=$(dirname "$0")
B="$S/bin"                                   # built by: make latency
DEV=${SL_DEVICE:-SL 2}                       # CoreAudio device name (substring)
PANEL=${SL_PANEL:-$S/../../sl2panel}         # the device's status tool (make panel)
THRU=${SL_THRU_PATTERN:-Mode: ANALOG THRU}   # a status line per deck on analogue thru (grep -E)
NDECKS=${SL_NDECKS:-2}
RATES=${SL_RATES:-44100 48000}               # the rates the device takes
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT

# The device and its rate, read once; the other rate.
rate=$("$B/setrate" "$DEV" 2>/dev/null | grep -oE '[0-9]{5,6}' | head -1)
[ -n "$rate" ] || { echo "not run: no \"$DEV\" device (is the box connected, and the driver loaded?)"; exit 2; }
[ -x "$PANEL" ] || { echo "not run: no status tool at $PANEL (make panel)"; exit 2; }
other=$(for r in $RATES; do [ "$r" != "$rate" ] && echo "$r"; done | head -1)
[ -n "$other" ] || { echo "not run: no other rate than $rate in \"$RATES\""; exit 2; }
thru_count() { "$PANEL" status 2>/dev/null | grep -cE "$THRU"; }
echo "$DEV at $rate Hz (read once); changing to $other Hz mid-stream, then back"

# The stream (chrec with "-", which a rate change doesn't stop), the change 2 s in, and the routing read back
# throughout.
"$B/chrec" "$DEV" 6 - >/dev/null 2>&1 &
rec=$!
sleep 1
( while :; do thru_count >> "$TMP/samples"; sleep 0.05; done ) &
poll=$!
sleep 1
"$B/setrate" "$DEV" "$other" >/dev/null 2>&1
wait $rec
kill $poll 2>/dev/null; wait $poll 2>/dev/null
n=$(grep -c . "$TMP/samples"); on_thru=$(grep -vc '^0$' "$TMP/samples")

# The rate back with nothing streaming, and thru within 5 s.
"$B/setrate" "$DEV" "$rate" >/dev/null 2>&1
back=1
for i in $(seq 10); do [ "$(thru_count)" = "$NDECKS" ] && { back=0; break; }; sleep 0.5; done

if [ "$n" -gt 0 ] && [ "$on_thru" = 0 ] && [ $back = 0 ]; then
    echo "$n routing reads across the change to $other Hz, none on thru; thru on all $NDECKS decks after the stream; back at $rate Hz"
    echo "PASS"
else
    echo "$on_thru of $n routing reads on thru across the change; thru after the stream: $([ $back = 0 ] && echo yes || echo no)"
    echo "FAIL"; exit 1
fi
