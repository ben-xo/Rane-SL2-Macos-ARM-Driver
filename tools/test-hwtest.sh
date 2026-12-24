#!/bin/bash
# test-hwtest.sh [<case>...]: tools/hwtest.sh's runs on stand-ins, case by case: no box, no driver, no audio, nothing
# installed (make hwtesttest). The same in every Rane driver but for its device block, below.
#
# Each case runs this checkout's hwtest.sh itself, with only its log reader (/usr/bin/log) pointed at a stand-in, in a
# stand-in checkout whose tools it calls are stand-ins: the status tool, the latency tools, the debug tool, the flasher,
# the Api test, and on PATH ioreg, pmset, arch (Rosetta), pgrep and ps (coreaudiod and the driver's host process). The
# installed driver it reads is a stand-in too (device.sh's DRIVER_PATH), and hwtest runs with no environment but what
# the case gives it, so a run of validate-together, say, doesn't reach it. They answer from a folder of state (on USB, the rate, the box's rate, each deck's
# mode, each switch) as the box and its driver would, made from tools/device.sh and hwtest's device block (the
# channels, the rates, who sets them). A stand-in person does each prompt's step as its step ID says, once it's printed.
# A case gives the hwtest arguments, the stand-ins' settings (STANDIN_*, below) and what its results must say.
# Prints PASS or FAIL for each check, then "test-hwtest: PASS" or "test-hwtest: FAIL (<n>)"; each run's output is in
# build/hwtesttest-<date>-<time>/<case>.txt. With case names, only those run. Exit 0 or 1.
#
# The stand-ins' settings, each off unless set:
#   STANDIN_DBG_RC=1        the debug tool refuses, as a release build's does
#   STANDIN_RATE=<hz>       the driver's rate at the start (default the first of the block's RATES)
#   STANDIN_NOTHRU=1        the status shows no thru
#   STANDIN_USB_STUCK=1     the last deck stays on thru when the status tool's usb is asked
#   STANDIN_PEAKS_LOW=1     the status tool's stream hears nothing back
#   STANDIN_NOCABLE=1       the meters hear nothing back on the loop's input
#   STANDIN_STOPS_RC=<n>    stopstress.sh's exit status (0 PASS, 1 FAIL, 2 not run)
#   STANDIN_SLEEP=1         the person sleeps the Mac (pmset's log shows a sleep and a full wake)
#   STANDIN_PREVENT_SLEEP=1 something holds PreventSystemSleep
#   STANDIN_SKIP=<ids>      the person doesn't do these steps (space-separated step IDs; "all": none)
#   STANDIN_OTHER_RANE=1    another Rane device on USB as well
#   STANDIN_USB_PID=<n>     the box's USB product ID, decimal (default device.sh's first, or the device block's)
set -u
ONLY="$*"
ROOT=$(cd "$(dirname "$0")/.." && pwd)
SELF="$ROOT/tools/test-hwtest.sh"
D=$(mktemp -d "${TMPDIR:-/tmp}/hwtesttest.XXXXXX") || exit 1
trap 'kill $(jobs -p) 2>/dev/null; wait 2>/dev/null; rm -rf "$D"' EXIT
KEEP="$ROOT/build/hwtesttest-$(date +%Y%m%d-%H%M%S)"
mkdir -p "$KEEP"
ok() { if [ "$1" = 0 ]; then echo "PASS  $2"; else echo "FAIL  $2${3:+: $3}"; fi; }

# ==================================================================================================== device block
# The SL 2's status tool, as the stand-ins give it: two decks, each with its mode, and the one CD/PHONO switch for
# both, which the status reports as Deck 1's input. State: input (LINE or PHONO), mode1 and mode2.
std_init() { echo LINE > "$S/input"; echo 'ANALOG THRU' > "$S/mode1"; echo 'ANALOG THRU' > "$S/mode2"; }
# std_gone: the status tool's status with the box gone.
std_gone() { echo '  USB Connected : NO'; }
# std_status: the status tool's status, connected (std_head and std_tail are the fields every driver's has).
std_status() {
    std_head
    printf '  Deck 1 Input  : %-5s  |  Mode: %s\n' "$(cat "$S/input")" "$(cat "$S/mode1")"
    printf '  Deck 2 Input  : %-5s  |  Mode: %s\n' "$(cat "$S/input")" "$(cat "$S/mode2")"
    std_tail
}
# std_mode <mode>: every deck to USB AUDIO or ANALOG THRU, as the status tool's usb and thru, or a stream, set them.
std_mode() { echo "$1" > "$S/mode1"; [ "$1" = 'USB AUDIO' ] && [ "${STANDIN_USB_STUCK:-}" = 1 ] || echo "$1" > "$S/mode2"; }
# std_panel <command>...: the status tool's own commands; 1 for one it doesn't have.
std_panel() {
    case $1 in
        stream) echo "Streaming for 5 s at $(cat "$S/rate") Hz: a quiet tone (1000 Hz, -30 dBFS) on the $(echo "$3" | tr '[:lower:]' '[:upper:]') DECK output; each input peak every second."
                for t in 1 2 3 4 5; do v=-31.0; [ "$t" = 1 ] && v=-60.0; [ "${STANDIN_PEAKS_LOW:-}" = 1 ] && v=silent
                    l=silent; r=silent; if [ "$(echo "$3" | tr '[:upper:]' '[:lower:]')" = left ]; then l=$v; else r=$v; fi
                    printf '%4d s  inputs (dBFS):  LEFT DECK %s  RIGHT DECK %s\n' "$t" "$l" "$r"; done ;;
        *) return 1 ;;
    esac
}
# std_step <step ID>: what the person does for a step at the box that isn't the same on every box; 1 for one it
# doesn't know.
std_step() {
    case $1 in
        phys.switch.flip) echo PHONO > "$S/input" ;;
        phys.switch.back | setup.switch.cd) echo LINE > "$S/input" ;;
        *) return 1 ;;
    esac
}
FW_VER=2.00                         # the firmware the status gives
# The tests the whole run (the "all" case) SKIPs by design on this device, one a line: none.
STD_BY_DESIGN=""
# std_facts: facts hwtest's block can't give read alone (where it asks the status tool for them); none here.
std_facts() { :; }
# std_tools <stand-in checkout> <its latency tools' folder>: the device's own stand-in tools, made with sa; none here.
std_tools() { :; }
# The SL 2's own cases: none beyond the shared ones.
std_cases() { :; }
# ==================================================================================================== device block

# ---------------------------------------------------------------------------------------------------- the facts
# shellcheck source=device.sh
. "$ROOT/tools/device.sh"
read -r USB_VID USB_PID _ <<< "$USB_ID"
# hwtest's device block, read in a subshell: the facts it states (of the tools it names, only their names are taken, so
# the folders it puts them in, which hwtest sets before it, may be unset here; a block that asks the status tool asks
# one that fails, and std_facts gives those facts). Each must be set: a name the block no longer sets stops it here.
BLOCK=$(sed -n '/^# =\{20,\}/,/^# =\{20,\}/p' "$ROOT/tools/hwtest.sh")
NAMES="RATES RATE_CONTROL NCH_IN NCH_OUT DBG APITEST FLASH_NOBOX LOOP_CH NDECKS_THRU BOX_RATE_FIELD LOG_DISCONNECT_STOP LOG_WOKE PANEL_STREAM"
# shellcheck disable=SC2034  # PANEL: for the block eval'd here
FACTS=$(set +u; PANEL=/usr/bin/false; eval "$BLOCK" >/dev/null 2>&1
        for n in $NAMES; do eval "[ -n \"\${$n+x}\" ]" || { echo "unset: $n"; exit 1; }; done
        # shellcheck disable=SC2153  # APITEST, DBG and the rest: set by the block eval'd above
        printf '%q ' "$RATES" "$RATE_CONTROL" "$NCH_IN" "$NCH_OUT" "${DBG##*/}" "${APITEST##*/}" "$FLASH_NOBOX" "$LOOP_CH" \
            "$NDECKS_THRU" "$BOX_RATE_FIELD" "$LOG_DISCONNECT_STOP" "$LOG_WOKE" "${LOOP_IN_CH:-$LOOP_CH}" "$PANEL_STREAM")
case $FACTS in "" | "unset: "*) echo "test-hwtest: hwtest's device block doesn't set every fact it needs (${FACTS:-none read})"; exit 1 ;; esac
eval "set -- $FACTS"
H_RATES=$1; H_RATE_CONTROL=$2; H_NCH_IN=$3; H_NCH_OUT=$4; H_DBG=$5; H_APITEST=$6; H_FLASH_NOBOX=$7; H_LOOP_CH=$8
H_NDECKS_THRU=$9; H_BOX_RATE_FIELD=${10}; H_LOG_DISCONNECT_STOP=${11}; H_LOG_WOKE=${12}; H_LOOP_IN=${13}; H_PANEL_STREAM=${14}
set --
std_facts

# ---------------------------------------------------------------------------------------------------- the stand-ins
# The stand-ins' library, which each sources: the facts above, the device block, and the stand-in driver below. $S is
# the case's state folder.
# std_head and std_tail: the status fields every driver's status tool gives, before and after its decks.
std_head() {
    printf '  USB Connected : YES\n  Driver Build  : %s\n  Streaming I/O : IDLE\n' "$([ "${STANDIN_DBG_RC:-0}" = 0 ] && echo DEBUG || echo release)"
    printf '  Sample Rate   : %s Hz\n' "$(cat "$S/rate")"
    [ -z "$H_BOX_RATE_FIELD" ] || printf '  %-13s : %s Hz\n' "$H_BOX_RATE_FIELD" "$(cat "$S/boxrate")"
    printf '  Firmware Ver  : %s\n  USB Link      : high speed\n  Serial Number : STANDIN.01\n' "$FW_VER"
}
std_tail() {
    printf '  Input Safety  : %s ms\n  Early Read    : %s\n  Input Dropouts: 0\n  Input Lost    : none\n' "$(cat "$S/safety")" "$(cat "$S/early")"
    printf '  USB Hubs      : 0 (connected directly)\n'
}
# drv_log <message>: a line in the driver's log, as the system log gives it.
drv_log() { printf '%s.000000+0000 0x1 Default 0x0 99 0 coreaudiod: [%s:HAL] [%s] %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$SUBSYS" "$LOG_TAG" "$1" >> "$S/log"; }
# played: something was played to the loopback (a latency tool that plays through it ran).
played() { touch "$S/played"; }
# drv_start and drv_stop: a stream starts and stops, as the driver logs and routes it. The decks go to USB audio at the
# start; at the stop, 1 s later, back to thru, unless another stream has started (as the driver's pending restore).
# A debug driver logs its capture counters at the stop.
drv_start() {
    echo "$1" > "$S/streaming"
    # The early read judged afresh: not working while the debug tool has it off.
    if [ -e "$S/noearly" ]; then echo "NOT WORKING (use an input safety offset of 8 ms)" > "$S/early"
    elif [ "$(cat "$S/early")" = "not judged yet" ]; then echo working > "$S/early"; fi
    [ "$H_NDECKS_THRU" = 0 ] || std_mode 'USB AUDIO'
    drv_log 'Streaming started'
}
drv_stop() {
    local r f lo
    [ -n "$1" ] && [ "$(cat "$S/streaming" 2>/dev/null)" = "$1" ] || return 0
    rm -f "$S/streaming"
    if [ "${STANDIN_DBG_RC:-0}" = 0 ]; then
        r=$(cat "$S/rate"); f=$((r / 8000)); lo="$f:$((r / 1000))"
        [ $((r % 8000)) = 0 ] || lo="$f:$(( (8000 - (r % 8000)) * 8 / 1000 )) $((f + 1)):$(( (r % 8000) * 8 / 1000 ))"
        drv_log "DBG capture packet sizes (frames:packets): $lo | not live: 0 | pad byte not 0: 0 of $((r * 2)) samples"
        drv_log 'DBG early read result: completion found 0 different, SILENCE (not captured yet) 0, least margin 1.2 ms'
        drv_log 'DBG dp result: late 0, sent-captured now 0.0'
    fi
    drv_log 'Streaming stopped'
    [ "$H_NDECKS_THRU" = 0 ] && return 0
    ( sleep 1; [ -e "$S/streaming" ] || [ "$(cat "$S/usb")" != 1 ] || { std_mode 'ANALOG THRU'; drv_log 'Analogue thru restored'; } ) > /dev/null 2>&1 &
}
# drv_stream <seconds>: a client's stream for about that long (to the second, on the shell's clock), or until it's stopped. A rate set at the box
# meanwhile is the HAL's stop and restart, the decks left on USB audio.
drv_stream() {
    local id=$$ end b0 b
    drv_start "$id"
    trap 'drv_stop "$id"; exit 0' TERM INT
    b0=$(cat "$S/boxrate"); end=$((SECONDS + $1))
    while [ $SECONDS -lt $end ]; do
        sleep 0.1 & wait $!
        b=$(cat "$S/boxrate"); [ "$b" = "$b0" ] && continue
        b0=$b; drv_log 'Streaming stopped'; drv_log "Sample rate changed to $b Hz"; drv_log 'Streaming started'
    done
    drv_stop "$id"
}
# drv_unplug and drv_plug: the box leaves USB and comes back. A stream running then ends as the driver logs it; back on
# USB, the decks are routed as before, then put on thru when no client has started a stream again.
drv_unplug() {
    # The stream ended first, so a client stopping it once the box is seen gone finds it ended.
    if [ -e "$S/streaming" ]; then
        rm -f "$S/streaming"; touch "$S/was_streaming"
        drv_log "$(printf '%s' "${H_LOG_DISCONNECT_STOP:-Streaming stopped}" | sed 's/\\//g')"
    fi
    echo 0 > "$S/usb"
}
drv_plug() {
    echo 1 > "$S/usb"
    [ -e "$S/was_streaming" ] && [ "$H_NDECKS_THRU" != 0 ] || return 0
    rm -f "$S/was_streaming"
    drv_log 'Decks routed as before the unplug'
    ( sleep 1; [ -e "$S/streaming" ] || { std_mode 'ANALOG THRU'; drv_log 'No stream restarted within 1 s: analogue thru'; } ) > /dev/null 2>&1 &
}
# The volume (vol: main, then each channel, in dB; mute), and the level rtlat hears back on the loop's channel. volctl's
# main sets the virtual main volume, which the HAL maps to dB by its square curve, here over a 64 dB range.
vol_get() { printf 'volume %s dB, channels %s dB, mute %s\n' "$(cut -d' ' -f1 "$S/vol")" "$(cut -d' ' -f2- "$S/vol")" "$(cat "$S/mute")"; }
vol_level() { [ "$(cat "$S/mute")" = 1 ] && return 1; awk -v c="$1" '{ printf "%.6f\n", 0.4 * 10 ^ (($1 + $(c + 1)) / 20) }' "$S/vol"; }
{ declare -p USB_VID USB_PID USB_FIRMWARE H_FLASH_NOBOX H_RATES H_RATE_CONTROL H_NCH_IN H_NCH_OUT H_LOOP_CH H_LOOP_IN H_NDECKS_THRU H_BOX_RATE_FIELD H_LOG_DISCONNECT_STOP H_LOG_WOKE SUBSYS LOG_TAG
  declare -f std_head std_tail played drv_log drv_start drv_stop drv_stream drv_unplug drv_plug vol_get vol_level
  sed -n '/^# =\{20,\}/,/^# =\{20,\}/p' "$SELF"; } > "$D/lib.sh"

# make_case <dir>: a stand-in checkout in <dir>/root, its state in <dir>/state, its PATH stand-ins in <dir>/stub.
make_case() {
    local O=$1 R S ST B zeros
    R=$O/root; S=$O/state; ST=$O/stub; B=$R/tools/latency/bin
    mkdir -p "$B" "$S" "$ST" "$O/tmp" "$R/tools/firmware"
    echo "${STANDIN_RATE:-${H_RATES%% *}}" > "$S/rate"; echo "${STANDIN_RATE:-${H_RATES%% *}}" > "$S/boxrate"
    echo 1.5 > "$S/safety"; echo 1 > "$S/usb"; echo working > "$S/early"; : > "$S/log"
    zeros=$(printf ' 0%.0s' $(seq "$H_NCH_OUT")); echo "0$zeros" > "$S/vol"; echo 0 > "$S/mute"
    std_init
    # hwtest and what it reads beside it, its log reader the stand-in's, and the installed driver a stand-in: a bundle
    # whose binary has the line the driver logs for a report it doesn't know, and the flasher's images beside it.
    sed "s#/usr/bin/log#$ST/log#" "$ROOT/tools/hwtest.sh" > "$R/tools/hwtest.sh"
    sed "s#^DRIVER_PATH=[^ ]*#DRIVER_PATH=$O/HAL/$DRIVER_BUNDLE#" "$ROOT/tools/device.sh" > "$R/tools/device.sh"
    grep -q "^DRIVER_PATH=$O/HAL/" "$R/tools/device.sh" || { echo "FAIL  $CASE: device.sh's DRIVER_PATH line not found, so not stood in for"; return 1; }
    mkdir -p "$O/HAL/$DRIVER_BUNDLE/Contents/MacOS" "$O/HAL/${DRIVER_BUNDLE%.driver}.firmware"
    echo "the driver doesn't know: " > "$O/HAL/$DRIVER_BUNDLE/Contents/MacOS/$DRIVER"
    cp "$ROOT/tools/sections.sh" "$R/tools/"
    [ -f "$ROOT/tools/together.sh" ] && cp "$ROOT/tools/together.sh" "$R/tools/"
    cp "$ROOT/tools/firmware/rane-attached.sh" "$R/tools/firmware/"
    sa() { printf '#!/bin/bash\nS=%q\n. %q\n%s\n' "$S" "$D/lib.sh" "$2" > "$1"; chmod +x "$1"; }
    # shellcheck disable=SC2016  # the stand-ins' own scripts, from here to the end of make_case: not expanded here
    {
    sa "$R/$PANEL_NAME" '[ "$(cat "$S/usb")" = 1 ] || { std_gone; exit 0; }
case ${1:-status} in
    status) std_status ;;
    safety) if [ -n "${2:-}" ]; then echo "$2" > "$S/safety"; echo "not judged yet" > "$S/early"; else echo "Input safety offset: $(cat "$S/safety") ms"; fi ;;
    usb) std_mode "USB AUDIO"; echo "USB audio (analogue thru off)" ;;
    thru) std_mode "ANALOG THRU"; echo "Analogue thru on" ;;
    *) std_panel "$@" ;;
esac'
    sa "$R/$H_APITEST" 'exit 0'
    sa "$R/$FLASHER" 'if [ "$(cat "$S/usb")" = 1 ]; then echo "nothing to do (--force rewrites it anyway)"; else echo "$H_FLASH_NOBOX"; fi'
    sa "$B/$H_DBG" '[ "${STANDIN_DBG_RC:-0}" = 0 ] || exit 1
case $1 in
    stall) [ "$2" -ge 100 ] && drv_log "Capture: $2 ms not captured: silence in its place" ;;
    errpkts) drv_log "$2 capture packets treated as errored" ;;
    noearly) if [ "$2" = 1 ]; then touch "$S/noearly"; else rm -f "$S/noearly"; fi ;;
esac
exit 0'
    sa "$B/setrate" 'if [ "${2:-}" = try ]; then echo "switching to $3 Hz refused"
elif [ -n "${2:-}" ]; then echo "$2" > "$S/rate"; [ "$H_RATE_CONTROL" = host ] && echo "$2" > "$S/boxrate"; true
else echo "$(cat "$S/rate") Hz"; fi'
    # sinetest's stream lasts 1 s, whatever it's asked for: what hwtest reads of it is logged at its start and stop.
    sa "$B/sinetest" 'played; drv_stream 1
echo "RESULT: 0 glitches, 0 level drops"'
    sa "$B/rtlat" 'played; n=${4:-4}; c=${2:-$H_LOOP_CH}; case $c in *[!0-9]*) c=$H_LOOP_CH ;; esac
if l=$(vol_level "$c"); then echo "mean 1.0 ms, DVS round trip est. 9.3 ms ($n/$n clicks), peak $l"
else for _ in $(seq "$n"); do echo "click not found"; done; fi'
    sa "$B/meters" 'o=${SL_LOOP_OUT:-$H_LOOP_CH}; i=${SL_LOOP_IN:-$H_LOOP_IN}; ins=""; outs=""
for c in $(seq "$H_NCH_IN"); do if [ "$c" = "$i" ] && [ "${STANDIN_NOCABLE:-}" != 1 ]; then ins="$ins -8.0"; else ins="$ins -90.0"; fi; done
for c in $(seq "$H_NCH_OUT"); do if [ "$c" = "$o" ]; then outs="$outs -8.0"; else outs="$outs -inf"; fi; done
echo "in$ins dB, out$outs dB"'
    sa "$B/chancheck" 'played; i=0; for o in "$2" "$3"; do i=$((i + 1)); l=""; for c in $(seq "$4"); do if [ "$c" = "$o" ]; then l="$l -0.1"; else l="$l -90.0"; fi; done; echo "out $i:$l"; done'
    sa "$B/volctl" 'case ${2:-get} in
    get) ;;
    mute) echo 1 > "$S/mute" ;; unmute) echo 0 > "$S/mute" ;;
    main) awk -v v="$3" "{ \$1 = -64 * (1 - sqrt(v)); print }" "$S/vol" > "$S/vol.new" && mv "$S/vol.new" "$S/vol" ;;
    *) if [ $# -gt 2 ]; then case $3 in "" | *[!0-9]*) echo "no volume control on output channel $3" >&2; exit 2 ;; esac
           awk -v c="$3" -v v="$2" "{ \$(c + 1) = v; print }" "$S/vol" > "$S/vol.new" && mv "$S/vol.new" "$S/vol"
       else awk -v v="$2" "{ \$1 = v; print }" "$S/vol" > "$S/vol.new" && mv "$S/vol.new" "$S/vol"; fi ;;
esac
vol_get'
    sa "$B/startcheck" 'played; echo "RESULT: 0 of 10 starts with stale audio"'
    sa "$B/chrec" 'drv_stream "${2:-1}"
echo "captured 48000 frames, $H_NCH_IN channels at $(cat "$S/rate") Hz"'
    sa "$B/memload" 'exit 0'
    sa "$B/devprobe" 'echo "  StreamConfiguration (out)    : 1 buffers: ${H_NCH_OUT}ch"; echo "  StreamConfiguration (in)     : 1 buffers: ${H_NCH_IN}ch"'
    sa "$R/tools/check-txlists.sh" 'exit 0'
    sa "$R/tools/latency/driver-host.sh" 'echo 4242'
    sa "$R/tools/latency/restartcheck.sh" 'echo "${SL_LOOP_OUT:-unset} ${SL_LOOP_IN:-unset}" > "$S/loopenv"; exit 0'
    sa "$R/tools/latency/dptest.sh" 'exit 0'
    sa "$R/tools/latency/ratechange-thru.sh" 'echo "thru never seen during the change; thru again 1 s after"; echo PASS'
    sa "$R/tools/latency/stopstress.sh" 'case ${STANDIN_STOPS_RC:-0} in
    0) echo "50 streams, each stopped after a 20 ms stall; driver host pid 4242 kept"; echo PASS ;;
    2) echo "not run: a release build"; exit 2 ;;
    *) echo "the driver host process restarted (pid 4242 -> 4243) during 50 stalled streams"; echo FAIL; exit 1 ;;
esac'
    sa "$ST/ioreg" 'printf "+-o Root  <class IORegistryEntry, id 0x100000100>\n  +-o AppleT8142USBXHCI@00000000  <class AppleT8142USBXHCI, id 0x1000004bb>\n"
[ "${STANDIN_OTHER_RANE:-}" = 1 ] && printf "  | +-o Other@2\n  |   \"idVendor\" = 7365\n  |   \"idProduct\" = 99\n"
# The box running its firmware, as device.sh says that shows: a bcdDevice above 0, or a USB Product Name.
[ "$(cat "$S/usb")" = 1 ] && printf "    +-o Box@1\n      \"idVendor\" = %s\n      \"idProduct\" = %s\n      \"bcdDevice\" = %s\n      \"USB Product Name\" = \"Rane\"\n" \
    "$USB_VID" "${STANDIN_USB_PID:-$USB_PID}" "$([ "$USB_FIRMWARE" = name ] && echo 0 || echo 256)"
exit 0'
    sa "$ST/pmset" 'case "$*" in
    "-g assertions") [ "${STANDIN_PREVENT_SLEEP:-}" = 1 ] && echo "   PreventSystemSleep             1" ;;
    "-g log") [ -e "$S/slept" ] && { echo "2026-12-09 10:00:00 +0000 Sleep               Entering Sleep"; echo "2026-12-09 10:00:20 +0000 Wake                Wake from Deep Idle"; } ;;
esac
exit 0'
    # Rosetta there; coreaudiod's pid, constant; the driver's host process started an hour ago.
    sa "$ST/arch" '[ "$1" = -x86_64 ] && shift; exec "$@"'
    sa "$ST/pgrep" '[ "$*" = "-x coreaudiod" ] && echo 88'
    sa "$ST/ps" 'date -v-1H "+%a %b %d %T %Y"'
    std_tools "$R" "$B"
    # The log: "stream" follows the driver's log as it grows, "show --start <time>" gives it from then.
    sa "$ST/log" 'case $1 in
    stream) exec tail -n 0 -F "$S/log" ;;
    show) [ "${2:-}" = --start ] && awk -v t="$3" "substr(\$0, 1, 19) >= t" "$S/log" ;;
esac
exit 0'
    }
}

# person <dir>: the stand-in person, in the background, doing each step whose ID hwtest's output gives, once.
person() {
    local O=$1 S=$1/state done_ids=" " id r x
    while :; do
        for id in $(grep -oE '; (phys|loop|setup)\.[a-z0-9.]+\)$' "$O/raw.txt" 2>/dev/null | tr -d ';)'); do
            case $done_ids in *" $id "*) continue ;; esac
            done_ids="$done_ids$id "
            case " ${STANDIN_SKIP:-} " in *" $id "* | *" all "*) continue ;; esac
            sleep 0.5
            std_step "$id" && continue
            case $id in
                phys.sleep) [ "${STANDIN_SLEEP:-}" = 1 ] && { touch "$S/slept"; [ -z "$H_LOG_WOKE" ] || drv_log "$H_LOG_WOKE: the box answered, its routing as before"; } ;;
                phys.replug.*.unplug) drv_unplug ;;
                phys.replug.*.plug) drv_plug ;;
                # The box's rate control to its other rate; the driver follows it.
                phys.rate.flip) r=""
                    for x in $H_RATES; do [ "$x" = "$(cat "$S/boxrate")" ] || { r=$x; break; }; done
                    echo "$r" > "$S/boxrate"; echo "$r" > "$S/rate" ;;
            esac
        done
        [ -e "$O/raw.txt" ] || return 0
        grep -q '^  == summary' "$O/raw.txt" 2>/dev/null && return 0
        sleep 0.2
    done
}

# hw <case> [hwtest argument...]: hwtest in a fresh stand-in checkout, the person at the box; its output, with the
# run's times and paths made constant, in $OUT (and kept in build/), its exit status in $RC.
hw() {
    local name=$1 O=$D/$1 p e envs=(); shift
    rm -rf "$O"; make_case "$O" || { RC=x; OUT=""; return 1; }; : > "$O/raw.txt"
    # The case's STANDIN_* settings, and nothing else of this environment.
    while IFS= read -r e; do envs+=("$e"); done < <(env | grep '^STANDIN_')
    person "$O" & p=$!
    ( cd "$O/root" && env -i PATH="$O/stub:/usr/bin:/bin:/usr/sbin:/sbin" HOME="$HOME" TMPDIR="$O/tmp/" LANG=en_US.UTF-8 \
        HWTEST_GATE_WAIT=3 HWTEST_WAIT=5 ${envs[@]+"${envs[@]}"} /bin/bash tools/hwtest.sh "$@" > "$O/raw.txt" 2>&1 < /dev/null ); RC=$?
    # hwtest's output goes through tee, which may finish after it: its last line, the verdict, is waited for.
    for _ in 1 2 3 4 5 6 7 8 9 10; do tail -1 "$O/raw.txt" | grep -qE '^(PASS|FAIL|not run)' && break; sleep 0.5; done
    kill "$p" 2>/dev/null; wait "$p" 2>/dev/null
    OUT=$(sed -E "s#$O#<O>#g" "$O/raw.txt")
    { echo "hwtest $* (exit $RC)"; printf '%s\n' "$OUT"; } > "$KEEP/$name.txt"
    cp -R "$O/tmp" "$KEEP/$name-tmp" 2>/dev/null
}
# row <test>: the summary's line for a test, "<RESULT>  <test>" (the first, if it ran at several rates), and its detail
# from the summary's lists, if it has one.
row() {
    local r d
    r=$(printf '%s\n' "$OUT" | sed -n '/^  == summary/,$p' | awk -v t="$1" '$0 == "PASS  " t || $0 == "FAIL  " t || $0 == "SKIP  " t' | head -1)
    d=$(printf '%s\n' "$OUT" | sed -n '/^  == summary/,$p' | awk -v t="  $1: " 'index($0, t) == 1' | head -1)
    echo "${r%%  *} ${d#*: }"
}
# clean: no shell error in the run's output (a command not found, an unset variable, a bad test or expansion).
clean() { ! printf '%s\n' "$OUT" | grep -qE 'line [0-9]+: |command not found|unbound variable|syntax error|bad substitution|integer expression expected'; }
# is <test> <RESULT> [<text in its detail>]: a check of one test's result.
is() {
    local r; r=$(row "$1")
    [ "${r%% *}" = "$2" ] && case $r in *"${3:-}"*) true ;; *) false ;; esac
    ok $? "$CASE: \"$1\" $2${3:+, \"$3\"}" "$r"
}
# says <text>: the run's output has it.
says() { printf '%s\n' "$OUT" | grep -qF "$1"; ok $? "$CASE: says \"$1\""; }
# ends <exit status>: the run's exit status, and no shell error in it.
ends() { [ "$RC" = "$1" ] && clean; ok $? "$CASE: exit $1, no shell error" "exit $RC$(clean || echo "; $(printf '%s\n' "$OUT" | grep -m1 -E 'line [0-9]+: |command not found|unbound variable|syntax error|bad substitution|integer expression expected')")"; }
# none <RESULT> [<test>...]: a summary, and no test in it with that result but those named.
none() {
    local l t r=$1; shift
    l=$(printf '%s\n' "$OUT" | sed -n '/^  == summary/,$p' | grep -E "^$r  " | cut -c7- | while IFS= read -r t; do
        printf '%s\n' "$@" | grep -qxF "$t" || echo "$t"; done | paste -sd';' -)
    printf '%s\n' "$OUT" | grep -q '^  == summary' && [ -z "$l" ]; ok $? "$CASE: a summary, no $r$([ $# = 0 ] || echo " but by design")" "${l:-no summary}"
}

# want <case>: the case is to run (no case names given, or it's one of them).
want() { [ -z "$ONLY" ] || case " $ONLY " in *" $1 "*) ;; *) return 1 ;; esac; }

# ---------------------------------------------------------------------------------------------------- the cases
# Each case is a function c_<name>, run in the background beside the others; its checks' lines are printed in order.
CASES=()
case_() { CASES+=("$1"); }

# all: --loopback, a debug build, the person doing every step, the Mac slept: every test PASS but those the device SKIPs
# by design, exit 0.
case_ all
c_all() {
    local by=(); [ -z "$STD_BY_DESIGN" ] || while IFS= read -r t; do by+=("$t"); done <<< "$STD_BY_DESIGN"
    STANDIN_SLEEP=1 hw all --loopback; ends 0; none FAIL; none SKIP ${by[@]+"${by[@]}"}
    # The latency scripts given the loop's channels.
    ok "$([ "$(cat "$D/all/state/loopenv" 2>/dev/null)" = "$H_LOOP_CH $H_LOOP_IN" ] && echo 0 || echo 1)" "$CASE: the latency scripts given the loop, $H_LOOP_CH to $H_LOOP_IN" "$(cat "$D/all/state/loopenv" 2>/dev/null || echo none)"
}
# release: a release build's run: the debug build's tests SKIP, saying so.
case_ release
c_release() {
    STANDIN_DBG_RC=1 hw release --loopback --no-physical; ends 0; none FAIL
    is "early capture read" SKIP "release build"; is "stops under stress" SKIP; is "fault hook: USB stall" SKIP
}
# noloop: no loopback: nothing is played through it, and nothing at the box is asked for.
case_ noloop
c_noloop() {
    hw noloop --no-physical; ends 0; none FAIL
    ok "$([ ! -e "$D/noloop/state/played" ] && echo 0 || echo 1)" "$CASE: nothing played to the loopback"
    printf '%s\n' "$OUT" | grep -q '^>>> '; ok $((!$?)) "$CASE: no prompt"
}
# nobody: nobody at the box: each step there SKIP once, the run still ends.
case_ nobody
c_nobody() { STANDIN_SKIP=all hw nobody --loopback; ends 0; none FAIL; is "unplug and replug, idle" SKIP; is "after the Mac sleeps" SKIP; }
# thrusw: a deck that stays on thru when asked for USB audio: "thru switching" FAIL, exit 1. Where there is thru.
[ "$H_NDECKS_THRU" = 0 ] || case_ thrusw
c_thrusw() { STANDIN_USB_STUCK=1 hw thrusw --no-physical; ends 1; is "thru switching" FAIL; }
# peaks: the status tool's stream hears nothing back: "input peaks" FAIL. Where the status tool has a stream.
[ "$H_PANEL_STREAM" != yes ] || case_ peaks
c_peaks() { STANDIN_PEAKS_LOW=1 hw peaks --loopback --no-physical; ends 1; is "input peaks" FAIL "low in"; }
# stops: stopstress.sh fails: "stops under stress" FAIL with its line.
case_ stops
c_stops() { STANDIN_STOPS_RC=1 hw stops --no-physical; ends 1; is "stops under stress" FAIL "driver host process restarted"; }
# nosleep: something no process names holds PreventSystemSleep: the sleep test says so, and with nothing else asked
# for, the run says "not run" (exit 2).
case_ nosleep
c_nosleep() { STANDIN_PREVENT_SLEEP=1 STANDIN_SLEEP=1 hw nosleep --only-sleep; ends 2; is "after the Mac sleeps" SKIP "something that pmset -g assertions doesn't name"; }
# other: another Rane device on USB: the flasher's check while unplugged isn't run.
case_ other
c_other() { STANDIN_OTHER_RANE=1 hw other --only-replug; ends 0; is "check while unplugged" SKIP "a Rane device is still on USB"; }
std_cases

# A case named that this device doesn't have fails; so does a case that gives no check, or a line that isn't one.
for c in $ONLY; do printf '%s\n' "${CASES[@]}" | grep -qxF "$c" || echo "FAIL  $c: no such case on this device" > "$D/$c.none"; done
for c in "${CASES[@]}"; do want "$c" || continue; ( CASE=$c; "c_$c" > "$D/$c.res" 2>&1 ) & done
wait
for c in "${CASES[@]}"; do
    want "$c" || continue
    grep -q . "$D/$c.res" || echo "FAIL  $c: no check made" >> "$D/$c.res"
    stray=$(grep -vE '^(PASS|FAIL)  ' "$D/$c.res" | sed "s/^/FAIL  $c: not a check: /")
    [ -z "$stray" ] || printf '%s\n' "$stray" >> "$D/$c.res"
    grep -E '^(PASS|FAIL)  ' "$D/$c.res"
done
cat "$D"/*.none 2>/dev/null
fails=$(cat "$D"/*.res "$D"/*.none 2>/dev/null | grep -c '^FAIL')
if [ "$fails" = 0 ]; then echo "test-hwtest: PASS (output in ${KEEP#"$ROOT"/})"; else echo "test-hwtest: FAIL ($fails) (output in ${KEEP#"$ROOT"/})"; exit 1; fi
