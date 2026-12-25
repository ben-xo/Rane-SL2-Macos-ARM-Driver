#!/bin/bash
# test-lifecycle.sh [<checkout>...]: tools/lifecycle.sh's whole run, every step, for this checkout's box and each other
# checkout's at once, on stand-ins: no box, no driver, no app opened, coreaudiod left alone, nothing installed
# (make lifecycletest WITH="<checkout>..."). The same in every Rane driver.
#
# It runs lifecycle.sh itself, with only its two absolute paths pointed at stand-ins (/usr/bin/log and /usr/local/bin/,
# where the status tools are); everything else it calls is found on PATH, where the stand-ins are: the USB registry
# (ioreg), the latency tools, each status tool, each debug tool, sudo, open and osascript. Each box is a folder of
# state (on USB, connected to its driver, its rate) with its driver's log and the reports its listener hears, made from
# its checkout's tools/device.sh and hwtest.sh device block (its rates, who sets them, its USB ports). A stand-in
# person does each step's prompt as its step ID says.
# PASS: lifecycle.sh ends PASS, each step's results are PASS but for the SKIPs a box that sets its own rate, or whose
# rate is fixed, gives by design, and each prompt at the boxes names every box. Prints each step's "N PASS, M FAIL,
# K SKIP", and keeps lifecycle.sh's output in build/lifecycletest-<date>-<time>.txt. Exit 0 or 1.
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
D=$(mktemp -d "${TMPDIR:-/tmp}/lifecycletest.XXXXXX") || exit 1
trap 'kill $(jobs -p) 2>/dev/null; wait 2>/dev/null; rm -rf "$D"' EXIT
export LCT=$D
BIN=$D/bin; mkdir -p "$BIN" "$D/state" "$D/panels"
fails=0
ok() { if [ "$1" = 0 ]; then echo "PASS  $2"; else echo "FAIL  $2${3:+: $3}"; fails=$((fails + 1)); fi; }

# ---------------------------------------------------------------------------------------------------- the boxes
# Each checkout's box: its facts in state/<slug>/facts, and a stand-in checkout in co/<slug> (the first, this one's,
# holding lifecycle.sh and the tools it runs from its own checkout).
ROOTS=("$ROOT"); for a in "$@"; do r=$(cd "$a" 2>/dev/null && pwd) || { echo "test-lifecycle: no folder $a"; exit 1; }; ROOTS+=("$r"); done
SLUGS=(); DEVS=()
for r in "${ROOTS[@]}"; do
    f=$(. "$r/tools/device.sh"; . "$r/tools/facts.sh"
        printf '%s|%s|%s|%s|%s|%s|%s\n' "$DEV" "$SLUG" "$SUBSYS" "$PANEL_NAME" "$USB_ID" "$RATES" "$RATE_CONTROL")
    IFS='|' read -r dev slug sub panel ids rates rctl <<< "$f"
    blk=$(sed -n '/^# =\{20,\}/,/^# =\{20,\}/p' "$r/tools/hwtest.sh")
    # Two USB ports where the block's usb_socket does something (a box with one has `usb_socket() { :; }`).
    ports=2; echo "$blk" | grep -qE '^usb_socket\(\) \{ :; \}' && ports=1
    mkdir -p "$D/state/$slug" "$D/co/$slug/tools/latency/bin"
    read -r vid pid _ <<< "$ids"   # the first pair, where device.sh lists several
    printf 'DEV=%q\nSUBSYS=%q\nPANEL=%q\nVID=%q\nPID=%q\nRATES=%q\nRATE_CONTROL=%q\nPORTS=%q\n' \
        "$dev" "$sub" "$panel" "$vid" "$pid" "$rates" "$rctl" "$ports" > "$D/state/$slug/facts"
    echo "${rates%% *}" > "$D/state/$slug/rate"   # the stand-in box starts at one of its rates: the first will do
    : > "$D/state/$slug/notes"
    cp "$r/tools/device.sh" "$r/tools/facts.sh" "$r/tools/hwtest.sh" "$D/co/$slug/tools/"
    SLUGS+=("$slug"); DEVS+=("$dev")
done
: > "$D/log.txt"
C=$D/co/${SLUGS[0]}
# lifecycle.sh, its two absolute paths pointed at the stand-ins, and nothing else changed.
sed -e "s#/usr/bin/log #$BIN/log #g" -e "s#\"/usr/local/bin/\$panel\"#\"$D/panels/\$panel\"#" "$ROOT/tools/lifecycle.sh" > "$C/tools/lifecycle.sh"
n=$(diff "$ROOT/tools/lifecycle.sh" "$C/tools/lifecycle.sh" | grep -c '^>')
ok "$([ "$n" = 3 ] && echo 0 || echo 1)" "lifecycle.sh run as it is, but for its log and status tool paths" "$n lines changed, not 3"
printf 'latency:\n\t@true\n' > "$C/Makefile"

# ---------------------------------------------------------------------------------------------------- the stand-ins
# shellcheck disable=SC2016  # the stand-in's own script, not expanded here
stand_in() { printf '#!/bin/bash\n. "$LCT/bin/common"\n%s\n' "$2" > "$1"; chmod +x "$1"; }
cat > "$BIN/common" <<'EOF'
# The stand-ins' helpers: a box's facts and state, its driver's log, its listener's reports.
st() { echo "$LCT/state/$1"; }
facts() { . "$(st "$1")/facts"; }
slugs() { ls "$LCT/state"; }
slug_of() { local s; for s in $(slugs); do ( facts "$s"; [ "$DEV" = "$1" ] ) && { echo "$s"; return 0; }; done; return 1; }
emit() { ( facts "$1"; echo "$(date '+%Y-%m-%d %H:%M:%S').000 Df x[1:1] [$SUBSYS:x] $2" >> "$LCT/log.txt" ); }
note() { echo "$(date +%s).000 $2${3:+ $3}" >> "$(st "$1")/notes"; }
EOF
# shellcheck disable=SC2016  # the stand-in's own script, not expanded here
stand_in "$BIN/box" 'case $2 in   # box <slug> out|in: its cable out or in
  out) [ -e "$(st "$1")/present" ] || exit 0
       rm -f "$(st "$1")/present" "$(st "$1")/connected"; facts "$1"; emit "$1" "Rane $DEV USB disconnected"
       note "$1" devices; note "$1" no device
       pgrep -f "bin/chrec $DEV [0-9]{2,}" >/dev/null && emit "$1" "1 client(s) were streaming when the box was unplugged" ;;
  in)  [ -e "$(st "$1")/present" ] && exit 0
       touch "$(st "$1")/present"; sleep 0.3; n=$(( $(cat "$(st "$1")/gen" 2>/dev/null || echo 1) + 1 )); echo $n > "$(st "$1")/gen"
       facts "$1"; emit "$1" "Rane $DEV USB connected"; touch "$(st "$1")/connected"; note "$1" devices; note "$1" listening 77
       ( sleep 2; [ "$(cat "$(st "$1")/gen")" = $n ] && [ -e "$(st "$1")/connected" ] && emit "$1" "After connecting: settle check, connection $n" ) & ;;
esac'
# shellcheck disable=SC2016  # the stand-in's own script, not expanded here
stand_in "$BIN/log" '# log show --start <time> --predicate "subsystem == \"<s>\"" ...: that subsystem'"'"'s lines from then
while [ $# -gt 0 ]; do case $1 in --start) t=$2; shift ;; --predicate) s=$(echo "$2" | sed -E "s/.*\"([^\"]+)\".*/\\1/"); shift ;; esac; shift; done
awk -v t="$t" -v s="[$s:" '"'"'substr($0, 1, 19) >= t && index($0, s)'"'"' "$LCT/log.txt"'
# shellcheck disable=SC2016  # the stand-in's own script, not expanded here
stand_in "$BIN/ioreg" 'for s in $(slugs); do [ -e "$(st "$s")/present" ] || continue; facts "$s"
  printf "+-o %s@1\n  \"idVendor\" = %s\n  \"idProduct\" = %s\n  \"bcdDevice\" = 256\n  \"USB Product Name\" = \"Rane %s\"\n" "$s" "$VID" "$PID" "$DEV"; done; exit 0'
# shellcheck disable=SC2016  # the stand-in's own script, not expanded here
stand_in "$BIN/devlist" 'for s in $(slugs); do [ -e "$(st "$s")/connected" ] || continue; facts "$s"; u=com.rane.$s.hal.device
  case $u in "${1:-}"*) printf "%s\tRane %s\n" "$u" "$DEV" ;; esac; done; exit 0'
# shellcheck disable=SC2016  # the stand-in's own script, not expanded here
stand_in "$BIN/chrec" 's=$(slug_of "$1") || exit 1; facts "$s"   # chrec <device> <seconds> -: a stream; its start opens the box
[ -e "$(st "$s")/present" ] && [ ! -e "$(st "$s")/connected" ] && { touch "$(st "$s")/connected"; note "$s" status; }
[ -e "$(st "$s")/connected" ] || exit 1
emit "$s" "Streaming started on Rane $DEV ($(cat "$(st "$s")/rate") Hz)"
w=${2%.*}; [ "$w" = 0 ] && sleep 0.3 || sleep "$w"
[ -e "$(st "$s")/connected" ] && emit "$s" "Streaming stopped" || emit "$s" "Streaming stopped (box disconnected)"'
# shellcheck disable=SC2016  # the stand-in's own script, not expanded here
stand_in "$BIN/setrate" 's=$(slug_of "$1") || exit 1; facts "$s"   # setrate <device> [rate]: a box that sets its own lists only it
[ -e "$(st "$s")/connected" ] || exit 1; r=$(cat "$(st "$s")/rate")
if [ $# = 1 ]; then [ "$RATE_CONTROL" = box ] && l=$r || l=$RATES; echo "$DEV: $r Hz (available: $l)"; exit 0; fi
[ "$RATE_CONTROL" = box ] && [ "$2" != "$r" ] && exit 1
echo "$2" > "$(st "$s")/rate"; note "$s" queue'
# shellcheck disable=SC2016  # the stand-in's own script, not expanded here
stand_in "$BIN/listencheck" 's=$(slug_of "$1") || exit 1   # listencheck <device> <status> <queue>: what it hears, a line each
echo "$(date +%s).000 start 77"; echo "$(date +%s).000 listening 77"; exec tail -n0 -F "$(st "$s")/notes" 2>/dev/null'
for s in "${SLUGS[@]}"; do
    stand_in "$D/co/$s/tools/latency/bin/${s}dbg" "case \$1 in   # the debug build's ${s}dbg fault | relist
  fault) rm -f \"\$(st $s)/connected\"; note $s status ;;
  relist) note $s devices; note $s listening 77 ;;
esac"
    # shellcheck source=/dev/null disable=SC2153  # a stand-in box's facts, written above: PANEL among them
    p=$(. "$D/state/$s/facts"; echo "$PANEL")
    stand_in "$D/panels/$p" "facts $s   # <panel> status: what lifecycle.sh reads
[ -e \"\$(st $s)/connected\" ] && echo '  USB Connected : YES' || echo '  USB Connected : NO'
echo '  Driver Build  : DEBUG'
[ \"\$PORTS\" = 2 ] && printf '  USB Port      : A\n  Other Port    : none\n'; exit 0"
done
mkdir -p "$C/tools/latency"
stand_in "$C/tools/latency/driver-host.sh" 'echo 4242'
# shellcheck disable=SC2016  # the stand-in's own script, not expanded here
stand_in "$C/tools/restart-audio.sh" 'for s in $(slugs); do note "$s" devices; note "$s" listening 78; done'
for t in chrec devlist listencheck setrate; do cp "$BIN/$t" "$C/tools/latency/bin/$t"; done
stand_in "$BIN/sudo" '"$@"'
stand_in "$BIN/open" 'exit 0'
stand_in "$BIN/osascript" 'exit 0'
for s in "${SLUGS[@]}"; do "$BIN/box" "$s" in; done
sleep 2.5

# ---------------------------------------------------------------------------------------------------- the person
# Each prompt's step ID, done once.
(
    done_ids=" "
    while :; do
        for id in $(grep -oE '; phys\.[a-z0-9.]+\)' "$D/out.txt" 2>/dev/null | tr -d ';) '); do
            case "$done_ids" in *" $id "*) continue ;; esac
            done_ids="$done_ids$id "; sleep 1
            all() { for s in "${SLUGS[@]}"; do "$BIN/box" "$s" "$1"; done; }
            case $id in
                phys.cold.unplug | phys.startio.unplug) all out ;;
                phys.cold.plug.*) "$BIN/box" "${id#phys.cold.plug.}" in ;;
                phys.startio.plug) all in ;;
                phys.restart | phys.stream) all out; sleep 0.5; all in ;;
                phys.double) all out; sleep 0.3; all in; sleep 0.5; all out; sleep 0.3; all in ;;
                phys.listen.rate.*)
                    s=${id#phys.listen.rate.}; r=$(cat "$D/state/$s/rate")
                    # shellcheck source=/dev/null disable=SC2031  # a stand-in box's facts, written above: RATES set here
                    o=$(. "$D/state/$s/facts"; for x in $RATES; do [ "$x" = "$r" ] || echo "$x"; done | head -1)
                    echo "$o" > "$D/state/$s/rate"; echo "$(date +%s).000 queue" >> "$D/state/$s/notes"; sleep 1
                    echo "$r" > "$D/state/$s/rate"; echo "$(date +%s).000 queue" >> "$D/state/$s/notes" ;;
            esac
        done
        grep -qE '^lifecycle: (PASS|FAIL|not run)' "$D/out.txt" 2>/dev/null && exit 0
        sleep 0.5
    done
) &

# ---------------------------------------------------------------------------------------------------- the run
others=(); for r in "${ROOTS[@]:1}"; do others+=("$D/co/$(. "$r/tools/device.sh"; echo "$SLUG")"); done
PATH="$BIN:$PATH" HWTEST_GATE_WAIT=60 HWTEST_WAIT=60 /bin/bash "$C/tools/lifecycle.sh" ${others[@]+"${others[@]}"} > "$D/out.txt" 2>&1
rc=$?
ok "$([ $rc = 0 ] && echo 0 || echo 1)" "lifecycle.sh ends PASS" "exit $rc: $(grep '^lifecycle: ' "$D/out.txt" | tail -1)"
# Each step's results, from its own lines: a SKIP is a FAIL here, but the report SKIPs of a box that sets its own rate
# or whose rate is fixed.
awk '/^--- /{ step = $0; sub(/^--- /, "", step) } /^=== lifecycle summary/{ exit }
     /^(PASS|FAIL|SKIP)  /{ n[step, $1]++; if (!(step in seen)) { seen[step] = 1; order[++k] = step }
                           if ($1 == "SKIP" && $0 !~ /the device (lists|has) one rate/) bad[step] = bad[step] "\n      " $0
                           if ($1 == "FAIL") bad[step] = bad[step] "\n      " $0 }
     END { for (i = 1; i <= k; i++) { s = order[i]
               printf "%s  %s: %d PASS, %d FAIL, %d SKIP%s\n", (s in bad) ? "FAIL" : "PASS", s, n[s, "PASS"], n[s, "FAIL"], n[s, "SKIP"], bad[s] } }' "$D/out.txt" > "$D/steps"
cat "$D/steps"; fails=$((fails + $(grep -c '^FAIL' "$D/steps")))
ok "$([ "$(wc -l < "$D/steps" | tr -d ' ')" -ge 5 ] && echo 0 || echo 1)" "every step ran" "$(wc -l < "$D/steps" | tr -d ' ') steps with results"
# Every prompt at the boxes that asks for an unplug names each box.
miss=$(grep -E '^>>> Unplug' "$D/out.txt" | while read -r l; do for d in "${DEVS[@]}"; do case $l in (*"$d"*) ;; (*) echo "$l (no $d)" ;; esac; done; done)
ok "$([ -z "$miss" ] && echo 0 || echo 1)" "each unplug prompt names every box (${#DEVS[@]})" "$miss"
# lifecycle.sh's output, kept.
mkdir -p "$ROOT/build"; KEEP="$ROOT/build/lifecycletest-$(date +%Y%m%d-%H%M%S).txt"; cp "$D/out.txt" "$KEEP"
echo "      lifecycle.sh's output: ${KEEP#"$ROOT"/}"
if [ $fails != 0 ]; then echo "test-lifecycle: FAIL ($fails)"; exit 1; fi
echo "test-lifecycle: PASS (${DEVS[*]})"
exit 0
