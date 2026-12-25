#!/bin/bash
# ratechange-thru.sh — the decks' routing across a sample-rate change while a stream runs, where the Mac sets the
# rate. The HAL stops and restarts the stream around the change (its configuration-change handshake); the driver
# must keep the decks on USB audio across it, as it does across any stop and start within its 1 s wait. A 6 s
# capture stream, the rate changed to the other one 2 s in: the routing, read back throughout from the panel's
# status, must never show a deck on thru, and the stream must record to its end. Then, with nothing streaming,
# the rate is put back and the decks must be on thru within 5 s. The driver's log must show the stream restarted
# after the change, both rate changes, and one thru restore, after the stream's last stop.
# It reads the rate once at the start, and puts it back at the end. No device, panel or driver: "not run".
# The last line before PASS or FAIL is the result. Exit status 0 = pass, 1 = fail, 2 = not run. The same in every
# Rane driver whose rate the Mac sets and whose decks have thru (tools/shared.txt).
S=$(cd "$(dirname "$0")" && pwd)
B="$S/bin"                                   # built by: make latency
. "$S/../device.sh"                          # the device's facts: UNIT, SUBSYS, LOG_TAG, PANEL_NAME
. "$S/../facts.sh"                           # ... from its model table: RATES, NDECKS_THRU; DEV where it has one model
PANEL="$S/../../$PANEL_NAME"                 # the status tool (make panel)
# A status line of a deck on thru (THRU_RE, grep -E): from hwtest's device block, which declares it, so it has one value.
eval "$(sed -n '/^# =====/,/^# =====/p' "$S/../hwtest.sh" | grep -E '^THRU_RE=')"
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT

# The device and its rate, read once; the other rate.
rate=$("$B/setrate" "$DEV" 2>/dev/null | grep -oE '[0-9]{5,6}' | head -1)
[ -n "$rate" ] || { echo "not run: no \"$DEV\" device (is the $UNIT connected, and the driver loaded?)"; exit 2; }
[ -x "$PANEL" ] || { echo "not run: no status tool at $PANEL (make panel)"; exit 2; }
other=$(for r in $RATES; do [ "$r" != "$rate" ] && echo "$r"; done | head -1)
[ -n "$other" ] || { echo "not run: no other rate than $rate in \"$RATES\""; exit 2; }
thru_count() { "$PANEL" status 2>/dev/null | grep -cE "$THRU_RE"; }
echo "$DEV at $rate Hz (read once); changing to $other Hz mid-stream, then back"
start=$(date '+%Y-%m-%d %H:%M:%S')

# The stream (chrec with "-", which a rate change doesn't stop), the change 2 s in, and the routing read back
# throughout.
"$B/chrec" "$DEV" 6 - > "$TMP/chrec.out" 2>&1 &
rec=$!
sleep 1
( while :; do thru_count >> "$TMP/samples"; sleep 0.05; done ) &
poll=$!
sleep 1
"$B/setrate" "$DEV" "$other" >/dev/null 2>&1
wait $rec; recrc=$?
kill $poll 2>/dev/null; wait $poll 2>/dev/null
n=$(grep -c . "$TMP/samples"); on_thru=$(grep -vc '^0$' "$TMP/samples")

# The rate back with nothing streaming, and thru within 5 s.
"$B/setrate" "$DEV" "$rate" >/dev/null 2>&1
back=1
for _ in $(seq 10); do [ "$(thru_count)" = "$NDECKS_THRU" ] && { back=0; break; }; sleep 0.5; done

# The driver's log since the start: the stream started again after the change, both rate changes, and one thru
# restore, after the stream's last stop (the stop before it was within the wait). Counted from the stream's own
# start: the log is asked from a whole second, so it can begin with the restore after an earlier stream.
sleep 2
/usr/bin/log show --start "$start" --style compact --predicate "subsystem == \"$SUBSYS\"" 2>/dev/null \
    | grep -E 'Streaming started|Streaming stopped|Analogue thru restored|Sample rate changed' | sed -E "s/.*\] \[$LOG_TAG\] //" \
    | awk '/Streaming started/ { s = 1 } s' > "$TMP/log"
nstart=$(grep -c 'Streaming started' "$TMP/log"); nrate=$(grep -c 'Sample rate changed' "$TMP/log")
nrest=$(grep -c 'Analogue thru restored' "$TMP/log")
after_last_stop=$(awk '/Streaming stopped/{ s = NR } /Analogue thru restored/{ r = NR } END { exit !(r > s && s > 0) }' "$TMP/log" && echo yes || echo no)

if [ "$recrc" = 0 ] && [ "$n" -gt 0 ] && [ "$on_thru" = 0 ] && [ $back = 0 ] &&
   [ "$nstart" -ge 2 ] && [ "$nrate" = 2 ] && [ "$nrest" = 1 ] && [ "$after_last_stop" = yes ]; then
    echo "$rate -> $other Hz, set on the Mac, while a stream ran: $n routing reads, none on thru; thru restored once, after it"
    echo "PASS"
else
    echo "the driver's log:"; sed 's/^/  /' "$TMP/log"
    [ "$recrc" = 0 ] || echo "chrec: $(tail -1 "$TMP/chrec.out")"
    echo "$rate -> $other Hz, set on the Mac: $on_thru of $n routing reads on thru; the stream $([ "$recrc" = 0 ] && echo "recorded to its end" || echo "ended early (chrec exit $recrc)"), started $nstart times (2 or more expected); $nrate rate changes logged (2 expected); thru restored $nrest times (1 expected), after the last stop: $after_last_stop; thru within 5 s: $([ $back = 0 ] && echo yes || echo no)"
    echo "FAIL"; exit 1
fi
