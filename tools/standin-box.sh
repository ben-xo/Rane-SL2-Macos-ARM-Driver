# shellcheck shell=bash
# standin-box.sh: a stand-in box and its driver, for the tests that run hwtest and validate with no box
# (tools/test-hwtest.sh, tools/test-together.sh), which source it. The same in every Rane driver.
#
#   box_lib <checkout> <library>   the box's library, which every stand-in for it sources: its facts, from the checkout's
#                                  tools/device.sh and hwtest's device block; the functions below; and the checkout's
#                                  own test-hwtest device block (its status tool's form, the person's steps at it).
#                                  1, saying why, where hwtest's block doesn't set a fact it needs
#   box_state <state>              the box at the start: on USB, at its first rate, its decks as its block has them
#   box_tools <checkout copy> <state> <library>   the stand-ins in a copy of the checkout: the status tool, the Api test,
#                                  the flasher, the debug tool, the latency tools and scripts, and the device's own
#   box_step <step ID>             what the person does at the box for a step that every box has, after the device
#                                  block's std_step: unplug, plug, the rate control to its other rate; 1 for another
#
# The box's state is a folder, $S: usb (1 or 0), rate (the driver's), boxrate (the box's own), safety, early (the early
# read's judgement), vol (main then each channel, in dB) and mute, power (yes or no, where it reports one), log (its
# driver's log lines, as the system log gives them), streaming (the stream running, if one is, and streaming_what what
# its events call it), and its block's own.
# The hooks a test may define after the library: box_ev <begin|end|at> <what> (a stream, a loaded test), to watch what
# happens; drv_alive (0 while a stream may go on: a test that restarts coreaudiod ends it there); drv_debug (0 where the
# driver is a debug build: by default, unless STANDIN_DBG_RC is set); drv_down (0 while the driver has lost the box
# although it's on USB, as while coreaudiod restarts: by default never).

# ---------------------------------------------------------------------------------------------------- the library
# box_lib <checkout> <library>
box_lib() {
    local r=$1 lib=$2 facts
    # The device's facts (device.sh, and facts.sh from its model table), then hwtest's device block, read in a subshell:
    # the facts it states (of the tools it names, only their names are taken,
    # so the folders it puts them in, which hwtest sets before it, may be unset here; a block that asks the status tool
    # asks one that fails, and std_facts gives those facts). Each must be set: a name the block no longer sets stops it.
    # shellcheck disable=SC2016  # the subshell's own script, run by bash -c
    facts=$(bash -c '
        set +u; r=$1
        . "$r/tools/device.sh"
        . "$r/tools/facts.sh"
        eval "$(sed -n "/^# =\{20,\}/,/^# =\{20,\}/p" "$r/tools/test-hwtest.sh")"
        PANEL=/usr/bin/false
        eval "$(sed -n "/^# =\{20,\}/,/^# =\{20,\}/p" "$r/tools/hwtest.sh")" >/dev/null 2>&1
        for n in RATES RATE_CONTROL NCH_IN NCH_OUT DBG APITEST FLASH_NOBOX LOOP_CH NDECKS_THRU BOX_RATE_FIELD \
                 LOG_DISCONNECT_STOP LOG_WOKE PANEL_STREAM REPORTS_POWER; do
            eval "[ -n \"\${$n+x}\" ]" || { echo "unset: $n"; exit 1; }
        done
        read -r USB_VID USB_PID _ <<< "$USB_ID"   # the first pair, where device.sh lists several
        H_RATES=$RATES H_RATE_CONTROL=$RATE_CONTROL H_NCH_IN=$NCH_IN H_NCH_OUT=$NCH_OUT H_DBG=${DBG##*/}
        H_APITEST=${APITEST##*/} H_FLASH_NOBOX=$FLASH_NOBOX H_LOOP_CH=$LOOP_CH H_LOOP_IN=${LOOP_IN_CH:-$LOOP_CH}
        H_NDECKS_THRU=$NDECKS_THRU H_BOX_RATE_FIELD=$BOX_RATE_FIELD H_LOG_DISCONNECT_STOP=$LOG_DISCONNECT_STOP
        H_LOG_WOKE=$LOG_WOKE H_PANEL_STREAM=$PANEL_STREAM
        # validate'"'"'s device block, in a subshell of its own: whether the box has a Serato DJ Pro step.
        V_SERATO=$(eval "$(sed -n "/^# =\{20,\}/,/^# =\{20,\}/p" "$r/tools/validate.sh")" >/dev/null 2>&1
                   [ -n "${SERATO+x}" ] && printf "%s" "${SERATO:-none}")
        [ -n "$V_SERATO" ] || { echo "unset: SERATO"; exit 1; }
        std_facts
        declare -p DEV SLUG SUBSYS LOG_TAG DRIVER DRIVER_BUNDLE PANEL_NAME FLASHER USB_VID USB_PID USB_FIRMWARE REPORTS_POWER \
            H_RATES H_RATE_CONTROL H_NCH_IN H_NCH_OUT H_DBG H_APITEST H_FLASH_NOBOX H_LOOP_CH H_LOOP_IN H_NDECKS_THRU \
            H_BOX_RATE_FIELD H_LOG_DISCONNECT_STOP H_LOG_WOKE H_PANEL_STREAM V_SERATO' _ "$r")
    case $facts in "" | "unset: "*) echo "$r: hwtest's device block doesn't set every fact it needs (${facts:-none read})"; return 1 ;; esac
    { printf '%s\n' "$facts"
      declare -f box_step std_head std_tail played drv_log drv_start drv_stop drv_stream drv_unplug drv_plug vol_get vol_level box_ev drv_alive \
          drv_debug drv_down cabled loop_back
      sed -n '/^# =\{20,\}/,/^# =\{20,\}/p' "$r/tools/test-hwtest.sh"; } > "$lib"
}

# std_head and std_tail: the status fields every driver's status tool gives, before and after its decks; the power
# supply's where the box reports one.
std_head() {
    printf '  USB Connected : YES\n  Driver Build  : %s\n  Streaming I/O : IDLE\n' "$(drv_debug && echo DEBUG || echo release)"
    printf '  Sample Rate   : %s Hz\n' "$(cat "$S/rate")"
    [ -z "$H_BOX_RATE_FIELD" ] || printf '  %-13s : %s Hz\n' "$H_BOX_RATE_FIELD" "$(cat "$S/boxrate")"
    printf '  Firmware Ver  : %s\n  USB Link      : high speed\n  Serial Number : STANDIN.01\n' "$FW_VER"
}
std_tail() {
    printf '  Input Safety  : %s ms\n  Early Read    : %s\n  Input Late    : 0\n  Input Missed  : none\n  Input Damaged : none\n' "$(cat "$S/safety")" "$(cat "$S/early")"
    printf '  USB Hubs      : 0 (connected directly)\n'
    [ "$REPORTS_POWER" != yes ] || printf '  Ext. Power    : %s\n' "$(cat "$S/power")"
}
# The hooks, as they are with no test watching.
box_ev() { :; }
drv_alive() { :; }
drv_debug() { [ "${STANDIN_DBG_RC:-0}" = 0 ]; }
drv_down() { return 1; }
# cabled: the loopback cable is in: always, unless STANDIN_NOCABLE is set, and then once the person has connected it.
# loop_back <level>: what comes back through it, in dB: that level, or nothing; or, with STANDIN_NOCABLE=weak, a weak
# signal whose level moves with each second.
cabled() { [ -z "${STANDIN_NOCABLE:-}" ] || [ -e "$S/cabled" ]; }
loop_back() { if cabled; then echo "$1"; elif [ "$STANDIN_NOCABLE" = weak ]; then echo "-2$(date +%S | cut -c2).0"; else echo -90.0; fi; }
# drv_log <message>: a line in the driver's log, as the system log gives it.
drv_log() { printf '%s.000000+0000 0x1 Default 0x0 99 0 coreaudiod: [%s:HAL] [%s] %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$SUBSYS" "$LOG_TAG" "$1" >> "$S/log"; }
# played: something was played to the loopback (a latency tool that plays through it ran).
played() { touch "$S/played"; }
# drv_start <id> <what> and drv_stop <id> <what>: a stream starts and stops, as the driver logs and routes it. The decks
# go to USB audio at the start; at the stop, 1 s later, back to thru, unless another stream has started (as the driver's
# pending restore). A debug driver logs its capture counters at the stop.
drv_start() {
    echo "$1" > "$S/streaming"; echo "$2" > "$S/streaming_what"
    # The early read judged afresh: not working while the debug tool has it off.
    if [ -e "$S/noearly" ]; then echo "NOT WORKING (use an input safety offset of 8 ms)" > "$S/early"
    elif [ "$(cat "$S/early")" = "not judged yet" ]; then echo working > "$S/early"; fi
    [ "$H_NDECKS_THRU" = 0 ] || std_mode 'USB AUDIO'
    drv_log 'Streaming started'
    box_ev begin stream "$2"
}
drv_stop() {
    local r f lo
    [ -n "$1" ] && [ "$(cat "$S/streaming" 2>/dev/null)" = "$1" ] || return 0
    rm -f "$S/streaming"
    box_ev end stream "$2"
    if drv_debug; then
        r=$(cat "$S/rate"); f=$((r / 8000)); lo="$f:$((r / 1000))"
        [ $((r % 8000)) = 0 ] || lo="$f:$(( (8000 - (r % 8000)) * 8 / 1000 )) $((f + 1)):$(( (r % 8000) * 8 / 1000 ))"
        drv_log "DBG capture packet sizes (frames:packets): $lo | not live: 0 | pad byte not 0: 0 of $((r * 2)) samples"
        drv_log 'DBG early read result: completion found 0 different, SILENCE (not captured yet) 0, least margin 1.2 ms'
        drv_log "DBG dp result: late 0, sent-captured now ${STANDIN_SENT_CAPTURED:-2.0}"
    fi
    drv_log 'Streaming stopped'
    [ "$H_NDECKS_THRU" = 0 ] && return 0
    ( sleep 1; [ -e "$S/streaming" ] || [ "$(cat "$S/usb")" != 1 ] || { std_mode 'ANALOG THRU'; drv_log 'Analogue thru restored'; } ) > /dev/null 2>&1 &
}
# drv_stream <seconds> <what>: a client's stream for about that long (to the second, on the shell's clock), or until
# it's stopped, the box leaves USB, or drv_alive says it ends. A rate set at the box meanwhile is the HAL's stop and
# restart, the decks left on USB audio.
drv_stream() {
    # what: the stream's name, kept for the trap, which runs in whatever function the loop is in when the signal comes
    # (drv_alive's, say), where $2 is that function's.
    local id=$$.$RANDOM what=$2 end b0 b
    drv_start "$id" "$what"
    trap 'drv_stop "$id" "$what"; exit 0' TERM INT
    b0=$(cat "$S/boxrate"); end=$((SECONDS + $1))
    while [ $SECONDS -lt $end ]; do
        sleep 0.1 & wait $!
        if ! { [ "$(cat "$S/usb")" = 1 ] && drv_alive; }; then break; fi
        b=$(cat "$S/boxrate"); [ "$b" = "$b0" ] && continue
        b0=$b; drv_log 'Streaming stopped'; drv_log "Sample rate changed to $b Hz"; drv_log 'Streaming started'
    done
    drv_stop "$id" "$what"
}
# drv_unplug and drv_plug: the box leaves USB and comes back. A stream running then ends as the driver logs it; back on
# USB, the decks are routed as before, then put on thru when no client has started a stream again.
drv_unplug() {
    # The stream ended first, so a client stopping it once the box is seen gone finds it ended.
    if [ -e "$S/streaming" ]; then
        rm -f "$S/streaming"; touch "$S/was_streaming"
        box_ev end stream "$(cat "$S/streaming_what")"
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

# ---------------------------------------------------------------------------------------------------- the box
# box_state <state>, with the box's library sourced.
box_state() {
    local zeros
    S=$1; mkdir -p "$S"
    echo "${STANDIN_RATE:-${H_RATES%% *}}" > "$S/rate"; echo "${STANDIN_RATE:-${H_RATES%% *}}" > "$S/boxrate"
    echo 1.5 > "$S/safety"; echo 1 > "$S/usb"; echo "${STANDIN_EARLY:-working}" > "$S/early"; echo no > "$S/power"; : > "$S/log"
    zeros=$(printf ' 0%.0s' $(seq "$H_NCH_OUT")); echo "0$zeros" > "$S/vol"; echo 0 > "$S/mute"
    std_init
}

# box_step <step ID>, with the box's library sourced and $S its state.
box_step() {
    local r x
    case $1 in
        phys.replug.*.unplug) drv_unplug ;;
        phys.replug.*.plug) drv_plug
            if [ "${STANDIN_RATE_MOVED:-}" = late ] && [ "$1" = phys.replug.stream.plug ]; then box_step phys.rate.moved; fi ;;
        # The box's rate control to its other rate; the driver follows it.
        phys.rate.*) r=""
            for x in $H_RATES; do [ "$x" = "$(cat "$S/boxrate")" ] || { r=$x; break; }; done
            echo "$r" > "$S/boxrate"; echo "$r" > "$S/rate"; drv_log "Sample rate changed to $r Hz" ;;
        *) return 1 ;;
    esac
}

# box_tools <checkout copy> <state> <library>, with the box's library sourced.
box_tools() {
    local R=$1 B=$1/tools/latency/bin
    S=$2; LIB=$3
    mkdir -p "$B"
    # sa <file> <script>: a stand-in, which sources the box's library with $S its state (the device block's std_tools
    # makes its own with it too).
    sa() { printf '#!/bin/bash\nS=%q\n. %q\n%s\n' "$S" "$LIB" "$2" > "$1"; chmod +x "$1"; }
    # shellcheck disable=SC2016  # the stand-ins' own scripts, from here to the end of box_tools: not expanded here
    {
    sa "$R/$PANEL_NAME" '[ "$(cat "$S/usb")" = 1 ] && ! drv_down || { std_gone; exit 0; }
case ${1:-status} in
    status) std_status ;;
    safety) if [ -n "${2:-}" ]; then echo "$2" > "$S/safety"; echo "${STANDIN_EARLY:-not judged yet}" > "$S/early"; else echo "Input safety offset: $(cat "$S/safety") ms"; fi ;;
    usb) std_mode "USB AUDIO"; echo "USB audio (analogue thru off)" ;;
    thru) std_mode "ANALOG THRU"; echo "Analogue thru on" ;;
    *) std_panel "$@" ;;
esac'
    sa "$R/$H_APITEST" 'exit 0'
    [ -z "$FLASHER" ] || sa "$R/$FLASHER" 'if [ "$(cat "$S/usb")" = 1 ]; then echo "nothing to do (--force rewrites it anyway)"; else echo "$H_FLASH_NOBOX"; fi'
    sa "$B/$H_DBG" 'drv_debug || exit 1
case $1 in
    stall) [ "$2" -ge 100 ] && drv_log "Capture: $2 ms not captured: silence in its place" ;;
    errpkts) drv_log "$2 capture packets treated as errored" ;;
    noearly) if [ "$2" = 1 ]; then touch "$S/noearly"; else rm -f "$S/noearly"; fi ;;
esac
exit 0'
    sa "$B/setrate" 'if [ "${2:-}" = try ]; then echo "switching to $3 Hz refused"
elif [ -n "${2:-}" ]; then echo "$2" > "$S/rate"; [ "$H_RATE_CONTROL" = host ] && echo "$2" > "$S/boxrate"; true
else echo "$(cat "$S/rate") Hz"; fi'
    # STANDIN_RATE_MOVED=<early|late>: the box's rate control moved with no prompt for it, once: after the
    # loopback tests, or as the box is plugged back in at the end (box_step).
    # sinetest's stream lasts 1 s, whatever it's asked for: what's read of it is logged at its start and stop.
    sa "$B/sinetest" 'played; drv_stream 1 "sinetest ${4:-}"
echo "RESULT: 0 glitches, 0 level drops"'
    sa "$B/rtlat" 'played; drv_stream 1 rtlat; n=${4:-4}; c=${2:-$H_LOOP_CH}; case $c in *[!0-9]*) c=$H_LOOP_CH ;; esac
if l=$(vol_level "$c"); then echo "mean 1.0 ms, DVS round trip est. 9.3 ms ($n/$n clicks), peak $l"
else for _ in $(seq "$n"); do echo "click not found"; done; fi'
    # cabled: the loop's cable is in (STANDIN_NOCABLE: not, until the person puts it in).
    sa "$B/meters" 'o=${SL_LOOP_OUT:-$H_LOOP_CH}; i=${SL_LOOP_IN:-$H_LOOP_IN}; ins=""; outs=""
for c in $(seq "$H_NCH_IN"); do if [ "$c" = "$i" ]; then ins="$ins $(loop_back -8.0)"; else ins="$ins -90.0"; fi; done
for c in $(seq "$H_NCH_OUT"); do if [ "$c" = "$o" ]; then outs="$outs -8.0"; else outs="$outs -inf"; fi; done
echo "in$ins dB, out$outs dB"'
    sa "$B/chancheck" 'played; drv_stream 1 chancheck; i=0; for o in "$2" "$3"; do i=$((i + 1)); l=""; for c in $(seq "$4"); do if [ "$c" = "$o" ]; then l="$l $(loop_back -0.1)"; else l="$l -90.0"; fi; done; echo "out $i:$l"; done'
    sa "$B/volctl" 'case ${2:-get} in
    get) ;;
    mute) echo 1 > "$S/mute" ;; unmute) echo 0 > "$S/mute" ;;
    main) awk -v v="$3" "{ \$1 = -64 * (1 - sqrt(v)); print }" "$S/vol" > "$S/vol.new" && mv "$S/vol.new" "$S/vol" ;;
    *) if [ $# -gt 2 ]; then case $3 in "" | *[!0-9]*) echo "no volume control on output channel $3" >&2; exit 2 ;; esac
           awk -v c="$3" -v v="$2" "{ \$(c + 1) = v; print }" "$S/vol" > "$S/vol.new" && mv "$S/vol.new" "$S/vol"
       else awk -v v="$2" "{ \$1 = v; print }" "$S/vol" > "$S/vol.new" && mv "$S/vol.new" "$S/vol"; fi ;;
esac
vol_get'
    sa "$B/startcheck" 'played; drv_stream 1 startcheck; echo "RESULT: 0 of 10 starts with stale audio"'
    sa "$B/chrec" 'if [ "$(osascript)" = 0 ]; then
    # Held for macOS'"'"'s question, as a start is, until this gives up (STANDIN_MIC_HOLD seconds).
    e=$((SECONDS + ${STANDIN_MIC_HOLD:-180})); while [ "$(osascript)" = 0 ] && [ $SECONDS -lt $e ]; do sleep 0.2; done
    echo "chrec: the stream didn'"'"'t start (error 268451843, 0x10004003)" >&2; exit 1
fi
[ "${STANDIN_NOSTART:-}" != 1 ] || { echo "chrec: the stream didn'"'"'t start (error 35, 0x00000023)" >&2; exit 1; }
drv_stream "${2:-1}" chrec
echo "captured 48000 frames, $H_NCH_IN channels at $(cat "$S/rate") Hz"'
    # memload: a load on the Mac until it's stopped, or for 30 s.
    sa "$B/memload" 'box_ev begin memload; trap "box_ev end memload; exit 0" TERM INT
for _ in $(seq 300); do sleep 0.1; done; box_ev end memload'
    sa "$B/devprobe" 'echo "  StreamConfiguration (out)    : 1 buffers: ${H_NCH_OUT}ch"; echo "  StreamConfiguration (in)     : 1 buffers: ${H_NCH_IN}ch"'
    sa "$R/tools/check-txlists.sh" 'echo "check-txlists: transaction lists aligned to 256 bytes (x86_64,arm64)"'
    sa "$R/tools/latency/driver-host.sh" 'echo 4242'
    sa "$R/tools/latency/restartcheck.sh" 'drv_stream 1 restartcheck; echo "${SL_LOOP_OUT:-unset} ${SL_LOOP_IN:-unset}" > "$S/loopenv"; echo PASS'
    sa "$R/tools/latency/ratechange-thru.sh" 'drv_stream 1 ratechange-thru; echo "thru never seen during the change; thru again 1 s after"; echo PASS'
    sa "$R/tools/latency/stopstress.sh" 'drv_stream 1 stopstress; [ "${STANDIN_RATE_MOVED:-}" != early ] || box_step phys.rate.moved; case ${STANDIN_STOPS_RC:-0} in
    0) echo "50 streams, each stopped after a 20 ms stall; driver host pid 4242 kept"; echo PASS ;;
    2) echo "not run: a release build"; exit 2 ;;
    *) echo "the driver host process restarted (pid 4242 -> 4243) during 50 stalled streams"; echo FAIL; exit 1 ;;
esac'
    }
    std_tools "$R" "$B"
}
