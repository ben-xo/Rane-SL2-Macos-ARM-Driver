#!/bin/bash
# validate-together.sh <checkout> <checkout>... [--no-physical] [--no-serato] — a whole validation pass of several
# drivers at the same time, each on its own box, all attached to this Mac: one window, one administrator approval,
# one set of steps at the boxes. For the maintainers (docs/MAINTAINING.md, "Box runs"; docs/TEST-DESIGN.md, "Several
# boxes at once"). `make validate-together WITH="<checkout> <checkout>"` runs it for this checkout and those.
#
# It starts each checkout's own tools/validate.sh, whose output goes to a file, and decides when each goes on:
# tools/together.sh has the calls validate, hwtest and dptest make, and says what each means. The boxes go in the
# order given. What can't run at the same time:
#   - an install, which restarts coreaudiod: every box waits with nothing streaming, and they install in turn;
#   - a test under memory load: the other boxes are stopped while it runs;
#   - the round trip, the steps at different boxes (but for the Mac's sleep and the idle replug, done once for
#     all), and the mid-stream replug: in turn;
#   - Serato DJ Pro, the test kit and the power supply: last, for each box with the others unplugged.
# It opens with when the person is needed and for how long, then prints what is being tested and when they're needed
# next, and the prompts of every run, each with its box's name. Where they're needed at the boxes it also says so out
# loud (macOS's say), once at the start of each such part, never through a Rane box: that would start a stream on it.
# A run that ends, fails or is stopped never holds up the others. One with nothing happening for STUCK_S, its waits
# left out, is stopped. A run is stopped with TERM, never KILL, and not during its device's own tests.
#
# Everything goes to build/together-<date>-<time>/: this command's output, each run's, and every wait and go-ahead
# (decisions.txt). Each run's own folder is in its checkout, as always. The summary is every run's, ready to paste.
# Exit status: 0 = nothing failed, 1 = something failed, 2 = not run.
# The same in the SL 2, SL 3, SL 4 and Sixty-series drivers.
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
STUCK_S=${TOGETHER_STUCK:-1200}          # a run with nothing happening for this long is stopped
FIRST_WAIT=${HWTEST_GATE_WAIT:-900}      # how long the first step at the boxes waits for someone to come
NEXT_WAIT=${HWTEST_WAIT:-300}            # how long each later one waits
BACK_WAIT=60                             # how long to wait for every box after an install

PHYSICAL=1; SERATO=1; ROOTS=()
for a in "$@"; do
    case $a in
        --no-physical) PHYSICAL=0 ;;
        --no-serato) SERATO=0 ;;
        -*) echo "usage: tools/validate-together.sh <checkout> <checkout>... [--no-physical] [--no-serato]"; exit 2 ;;
        *) r=$(cd "$a" 2>/dev/null && pwd) || { echo "not run: no folder $a"; exit 2; }; ROOTS+=("$r") ;;
    esac
done
[ ${#ROOTS[@]} -ge 2 ] || { echo "not run: give two checkouts or more (make validate-together WITH=\"<checkout> <checkout>\")"; exit 2; }

# The boxes' facts, from each checkout's tools/device.sh; every checkout with the same hooks as this one.
DEVS=(); SLUGS=(); USB_IDS=(); PANELS=()
for r in "${ROOTS[@]}"; do
    [ -r "$r/tools/device.sh" ] || { echo "not run: $r has no tools/device.sh"; exit 2; }
    cmp -s "$ROOT/tools/together.sh" "$r/tools/together.sh" || { echo "not run: $r/tools/together.sh isn't the same as this checkout's: copy the shared files first (docs/MAINTAINING.md, section 3)"; exit 2; }
    f=$(. "$r/tools/device.sh"; printf '%s|%s|%s|%s\n' "$DEV" "$SLUG" "$USB_ID_ALL" "$PANEL_NAME")
    IFS='|' read -r dev slug ids panel <<< "$f"
    for s in ${SLUGS[@]+"${SLUGS[@]}"}; do [ "$s" != "$slug" ] || { echo "not run: two checkouts for the $dev"; exit 2; }; done
    DEVS+=("$dev"); SLUGS+=("$slug"); USB_IDS+=("$ids"); PANELS+=("$r/$panel")
done
N=${#ROOTS[@]}; ALL=$(seq 0 $((N - 1)))

T="$ROOT/build/together-$(date +%Y%m%d-%H%M%S)"
mkdir -p "$T"; echo $$ > "$T/pid"
exec 3<&0                                # the terminal, for Return
exec > >(tee "$T/together.txt") 2>&1

# ---------------------------------------------------------------------------------------------------- the stages
# The points where the runs wait for each other, in order: the names meet and turn use. Each has who it needs (you, or
# auto), how many seconds it takes, and what is done from it on, as the person sees it ("": nothing to say, as it's
# only for a run that failed). The seconds, for "in about N min": build/together-20261216-092353 (an SL 2, an SL 3 and
# an SL 4, 2026-12-16), from each stage's line to the next's, without the two stages that test a failed run again. The
# last one's is 5 min a box: the SL 2's took 4.6 min there, and the others' aren't timed yet.
STAGES=(
    "ready|auto|0|"
    "setup|auto|15|Checking each loopback"
    "debug-install|auto|27|Installing the debug builds"
    "debug-installed|auto|642|Testing the debug builds"
    "debug-tested|auto|0|"
    "package|auto|21|Building the packages"
    "package-install|auto|55|Installing the packages"
    "package-installed|auto|39|Measuring each round trip"
    "release-tests|auto|230|Testing the packages"
    "at-the-box|you|147|the switches, the Mac's sleep and the USB cables"
    "slept|you|13|unplugging every box"
    "unplugged|you|18|plugging them back in"
    "replugged|you|114|unplugging each with a stream running"
    "box-steps-done|auto|172|The last automatic tests"
    "release-tested|auto|0|"
    "last|you|$((300 * N))|Serato, the test kit and the power supplies, one box at a time"
)
# Without the steps at the boxes, the runs never come to these.
if [ $PHYSICAL = 0 ]; then
    k=0; for s in "${STAGES[@]}"; do case $s in *"|you|"* | box-steps-done*) unset "STAGES[k]" ;; esac; k=$((k + 1)); done
    STAGES=("${STAGES[@]}")
fi
part() { echo "${STAGES[$1]}" | cut -d'|' -f$(($2 + 1)); }   # <place> <1: who, 2: seconds, 3: what>
# until_you <place>: the seconds from there to the next stage that needs the person, then that stage's place; "" if none.
until_you() {
    local k=$1 t=0
    while [ "$k" -lt ${#STAGES[@]} ]; do
        [ "$(part "$k" 1)" != you ] || { echo "$t $k"; return; }
        t=$((t + $(part "$k" 2))); k=$((k + 1))
    done
}
you_for() {   # <place>: the seconds from there that need the person, one stage after another
    local k=$1 t=0
    while [ "$k" -lt ${#STAGES[@]} ] && [ "$(part "$k" 1)" = you ]; do t=$((t + $(part "$k" 2))); k=$((k + 1)); done
    echo "$t $k"
}
stage() {   # <name>: its place in the order, or -1
    local i=0 s
    for s in "${STAGES[@]}"; do [ "${s%%|*}" = "$1" ] && { echo $i; return; }; i=$((i + 1)); done
    echo -1
}
S_UNPLUGGED=$(stage unplugged)
# The prompts given once for every box, and the stage that comes after each.
once_for_all() { case $1 in phys.sleep) stage slept ;; phys.replug.idle.unplug) stage unplugged ;; phys.replug.idle.plug) stage replugged ;; *) echo -1 ;; esac; }

# ---------------------------------------------------------------------------------------------------- each run
# By box number: its process, whether it has ended, its exit status; the stage it last passed; what it waits for
# (its number, kind and name; "" = it's running); the turns it has had; its output read so far; its last sign of
# life; what its output last said it was doing; and a prompt's first line, until its second comes.
PIDS=(); ENDED=(); STATUS=(); PASSED=(); ASKED=(); KIND=(); NAME=(); HAD=(); SEEN=(); DOING=(); PTEXT=(); STUCK=(); ONCE=(); TAIL=()
for i in $ALL; do ENDED[i]=0; STATUS[i]=0; PASSED[i]=-1; ASKED[i]=0; KIND[i]=""; NAME[i]=""; HAD[i]=" "; SEEN[i]=$SECONDS; DOING[i]=starting; PTEXT[i]=""; STUCK[i]=0; ONCE[i]=" "; TAIL[i]=""; done
TURN=-1                                  # the box whose turn it is
ALONE=-1                                 # the box that is the only one running
SOMEONE=""                               # someone has acted at a box (yes), or nobody came (no)
SUDO_PID=""; KEYS_PID=""; DONE=0

say() { printf '%s  %s\n' "$(date +%H:%M:%S)" "$*"; }
note() { printf '%s  %s\n' "$(date +%H:%M:%S)" "$*" >> "$T/decisions.txt"; }
verdict() { case $1 in 0) echo PASS ;; 2) echo "not run" ;; *) echo FAIL ;; esac; }   # a run's exit status
the() { echo "the ${DEVS[$1]}"; }
list() {   # <word>...: "a", "a and b", "a, b and c"
    local out="" n=$#
    while [ $# -gt 0 ]; do
        if [ -z "$out" ]; then out=$1; elif [ $# = 1 ]; then out="$out and $1"; else out="$out, $1"; fi; shift
    done
    echo "$out"
}
the_list() { local w=() i; for i in "$@"; do w+=("$(the "$i")"); done; list ${w[@]+"${w[@]}"}; }
the_boxes() { the_list "$@" | sed 's/, the /, /g; s/ and the / and /'; }   # "the SL 2, SL 3 and SL 4"
told() { cat "$T/${SLUGS[$1]}/told.$2" 2>/dev/null; }
live() { [ "${ENDED[$1]}" = 0 ]; }
# How far a run has come: the stage it waits at, or the last it passed.
reached() { if [ "${KIND[$1]}" = meet ]; then stage "${NAME[$1]}"; else echo "${PASSED[$1]}"; fi; }
all_reached() { local i; for i in $ALL; do live $i || continue; [ "$(reached $i)" -ge "$1" ] || return 1; done; }
go() {   # <box> [text]: its wait is over
    echo "${2:-}" > "$T/${SLUGS[$1]}/go.new"; mv "$T/${SLUGS[$1]}/go.new" "$T/${SLUGS[$1]}/go.${ASKED[$1]}"
    note "${DEVS[$1]}: ${KIND[$1]} ${NAME[$1]}: go${2:+ ($2)}"
    KIND[$1]=""; NAME[$1]=""; SEEN[$1]=$SECONDS
}
# The Rane devices on USB, by product ID; a box on USB; every box still running seen by its driver.
rane_products() { ioreg -p IOUSB -l -w0 2>/dev/null | awk '/\+-o /{ v = 0 } /"idVendor" = /{ v = $NF } /"idProduct" = /{ if (v == 7365) print $NF }'; }
on_usb() {
    local p w k; p=$(rane_products)
    read -r -a w <<< "${USB_IDS[$1]}"
    for ((k = 1; k < ${#w[@]}; k += 2)); do echo "$p" | grep -qx "${w[k]}" && return 0; done
    return 1
}
only_on_usb() { on_usb "$1" && [ "$(rane_products | wc -l | tr -d ' ')" = 1 ]; }
all_back() { local i; for i in $ALL; do live $i || continue; "${PANELS[$i]}" status 2>/dev/null | grep -q 'USB Connected : YES' || return 1; done; }
# Where the spoken call goes: "default"; the Mac's own speakers, by name, where the Mac's sound goes to a Rane box, or
# to several devices joined, which may have one in it; "" where it has no speakers of its own then.
voice() {
    system_profiler SPAudioDataType 2>/dev/null | awk -v boxes="$(printf '|%s' "${DEVS[@]}")|" '
        function done_() { if (n == "") return; if (def) { d = n; agg = (tr ~ /Aggregate/) } if (out && tr == "Built-in" && own == "") own = n }
        /^        [^ ].*:$/ { done_(); n = $0; sub(/^ +/, "", n); sub(/:$/, "", n); def = 0; out = 0; tr = "" }
        /^ +Default Output Device: Yes/ { def = 1 } /^ +Output Channels: / { out = 1 } /^ +Transport: / { tr = $0; sub(/^ +Transport: /, "", tr) }
        END { done_(); print (index(boxes, "|" d "|") && d != "" || agg) ? own : "default" }'
}
# call_person: out loud, the run and its boxes, in the background, so a voice that hangs holds nothing up. Once at the
# start of each part that needs the person, never at a step.
call_person() {
    local v who=() i
    v=$(voice)
    for i in $ALL; do live $i && who+=("$i"); done
    [ ${#who[@]} -gt 0 ] || for i in $ALL; do who+=("$i"); done
    if [ -z "$v" ]; then say "(Not said out loud: the Mac's sound goes to a Rane box, and the Mac has no speakers of its own.)"; return 0; fi
    set --; [ "$v" = default ] || set -- -a "$v"
    # command: macOS's say, not the function above.
    command say "$@" "Rane tests: $(the_boxes "${who[@]}") $([ ${#who[@]} = 1 ] && echo needs || echo need) you." < /dev/null > /dev/null 2>&1 &
    note "said out loud ($v)"
}
# A prompt, in the format every Rane test uses; what was typed before it doesn't count.
prompt() {   # <who> <text> <seconds> <id>
    rm -f "$T/key"
    printf '>>> %s%s\n    (waits up to %s s for the change; %s)\n' "${1:+$1: }" "$2" "$3" "$4"
    case $4 in
        *client.serato | *kit.finish | usb.only) echo "    (or type s and press Return to skip it)" ;;
        *power.plug) echo "    (if it's in and nothing happens, type y and press Return; to leave it out, press Return)" ;;
        *power.unplug) echo "    (if it's out and nothing happens, type y and press Return)" ;;
        *phys.phonocd) echo "    (or press Return when it's done)" ;;
    esac
}

# A process and everything it started, the youngest last; and a run stopped: TERM to all of it, once its device's own
# tests are over. Never KILL: a run puts the box's settings back as it ends.
family() { local c; echo "$1"; for c in $(pgrep -P "$1"); do family "$c"; done; }
stop_run() {
    local i=$1 t=0 p left
    live $i || return 0
    while [ "$(told $i busy)" = yes ] && [ $t -lt 15 ]; do sleep 1; t=$((t + 1)); done
    p=$(family "${PIDS[$i]}")
    # shellcheck disable=SC2086
    kill -TERM $p 2>/dev/null
    for t in $(seq 60); do
        left=""; for c in $p; do kill -0 "$c" 2>/dev/null && left="$left $c"; done
        [ -n "$left" ] || break
        sleep 0.5
    done
    [ -z "$left" ] || say "${DEVS[$i]}: still running after 30 s, left alone: process$left"
    ENDED[i]=1; STATUS[i]=1; KIND[i]=""; note "${DEVS[$i]}: stopped"
    [ $TURN = $i ] && TURN=-1
    [ $ALONE = $i ] && ALONE=-1
    return 0
}
drop_sudo() { [ -n "$SUDO_PID" ] || return 0; kill "$SUDO_PID" 2>/dev/null; wait "$SUDO_PID" 2>/dev/null; SUDO_PID=""; sudo -k; note "sudo dropped"; }
finish() {
    [ $DONE = 0 ] || return 0
    DONE=1
    for i in $ALL; do [ -z "${PIDS[$i]:-}" ] || stop_run $i; done
    [ -z "$KEYS_PID" ] || kill "$KEYS_PID" 2>/dev/null
    drop_sudo; rm -f "$T/pid"
}
trap finish EXIT
trap 'echo; say "Stopping every run."; exit 130' INT TERM

# ------------------------------------------------------------------------------------------- what the runs say

read_asks() {   # each run's next wait, if it has one
    local i n k m
    for i in $ALL; do
        live $i || continue
        [ -z "${KIND[$i]}" ] || { SEEN[i]=$SECONDS; continue; }
        read -r n k m 2>/dev/null < "$T/${SLUGS[$i]}/ask" || continue
        [ "$n" != "${ASKED[$i]}" ] || continue
        ASKED[i]=$n; KIND[i]=$k; NAME[i]=$m; SEEN[i]=$SECONDS
        note "${DEVS[$i]}: $k $m"
        case $k in
            turn_done) TURN=-1; HAD[i]="${HAD[$i]}$TURN_NAME "; go $i ;;
            alone_done) ALONE=-1; go $i ;;
            meet) [ "$(stage "$m")" -ge 0 ] || { say "${DEVS[$i]}: waits at a stage this command doesn't know: $m"; go $i; } ;;
        esac
    done
}
# Each run's new output lines: its prompts, its steps' results and its failures are shown, with the box's name.
read_output() {
    local i line fd id secs
    for i in $ALL; do
        fd=$((10 + i))
        while IFS= read -r -u $fd line || { TAIL[i]="${TAIL[$i]}$line"; false; }; do
            line="${TAIL[$i]}$line"; TAIL[i]=""; SEEN[i]=$SECONDS
            case $line in
                '>>> '*) PTEXT[i]=${line#>>> }; DOING[i]="its step at the box" ;;
                '    (waits up to '*' s for the change; '*')')
                    secs=${line#    (waits up to }; secs=${secs%% *}; id=${line##*; }; id=${id%)}
                    SEEN[i]=$((SECONDS + secs)); [ "$id" != client.serato ] || SEEN[i]=$((SECONDS + secs + 1800))
                    if [ "$(once_for_all "$id")" -ge 0 ]; then ONCE[i]="${ONCE[$i]}$id "
                    else prompt "${DEVS[$i]}" "${PTEXT[$i]}" "$secs" "${SLUGS[$i]}.$id"; fi ;;
                '--- Phase '*)
                    DOING[i]=${line#--- Phase * ??:??:?? }
                    case $line in *', again by itself') say "${DEVS[$i]}: testing again what failed, with the others stopped" ;; esac ;;
                '      ... '*) DOING[i]=${line#      ... } ;;
                # A result's detail can go on for lines: its first only where it ends there.
                'PASS    '* | 'FAIL    '* | 'SKIP    '*) case $line in *')') ;; *) line=${line%%  (*} ;; esac; say "${DEVS[$i]}  $line" ;;
                # One of hwtest's own results, as it fails.
                'FAIL  '*'  ('*) say "${DEVS[$i]}  $line" ;;
            esac
        done
    done
}
# A prompt for every box, once each run still going has come to it or is past it.
read_once() {
    local id i s who sock text
    for id in phys.sleep phys.replug.idle.unplug phys.replug.idle.plug; do
        case " $SHOWN " in *" $id "*) continue ;; esac
        s=$(once_for_all $id); who=()
        for i in $ALL; do
            live $i || continue
            case ${ONCE[$i]} in *" $id "*) who+=("$i") ;; *) [ "$(reached $i)" -ge "$s" ] || continue 2 ;; esac
        done
        [ ${#who[@]} -gt 0 ] || continue
        SHOWN="$SHOWN $id"
        case $id in
            phys.sleep) text=${PTEXT[${who[0]}]} ;;
            # Every box on USB, one whose run has ended too: the checks while unplugged want no Rane device there.
            phys.replug.idle.unplug) who=(); for i in $ALL; do on_usb $i && who+=("$i"); done
                [ ${#who[@]} -gt 0 ] || continue
                text="Unplug the USB cables of $(the_list "${who[@]}")." ;;
            phys.replug.idle.plug) text=""
                for i in "${who[@]}"; do sock=$(told $i socket); text="$text|$(the $i)${sock:+ ($sock)}"; done
                IFS='|' read -r -a who <<< "${text#|}"; text="Plug the USB cables back into $(list "${who[@]}")." ;;
        esac
        prompt "" "$text" "$NEXT_WAIT" "$id"
    done
}
SHOWN=""
read_people() {   # whether someone is at the boxes
    local i
    for i in $ALL; do
        [ "$(told $i at_box)" != start ] && [ "$(told $i at_box)" != end ] || { SOMEONE=yes; return; }
        [ -z "$(told $i nobody)" ] || [ "$SOMEONE" = yes ] || SOMEONE=no
    done
}

# --------------------------------------------------------------------------------------------- who goes next

mins() { if [ "$1" -lt 120 ]; then echo "$1 s"; else echo "$((($1 + 30) / 60)) min"; fi; }   # <seconds>
# The stage line: what starts now, and when the person is needed next, or that they are now. Each part that needs them
# starts with the spoken call.
show_stage() {
    local k=$1 what t next
    what=$(part "$k" 3); [ -n "$what" ] || return 0
    if [ "$(part "$k" 1)" = you ]; then
        # Within a part the prompts say it all.
        [ "$k" = 0 ] || [ "$(part $((k - 1)) 1)" != you ] || return 0
        echo
        if [ "$SOMEONE" = no ]; then say "== Nobody came to the boxes, so this is left out: $what."; return 0; fi
        say "== You're needed at the boxes: $what."
        call_person
        return 0
    fi
    echo
    read -r t next <<< "$(until_you "$k")"
    if [ -z "$next" ] || [ "$SOMEONE" = no ]; then say "== $what. You're not needed any more."
    else say "== $what. Next: you, at the boxes, in about $(mins "$t")."; fi
}
next_meet() {
    local i k low
    # The earliest stage a run waits at: everyone goes on together once all have reached it.
    low=-1
    for i in $ALL; do
        live $i && [ "${KIND[$i]}" = meet ] || continue
        k=$(stage "${NAME[$i]}"); { [ $low = -1 ] || [ "$k" -lt $low ]; } && low=$k
    done
    [ $low -ge 0 ] && all_reached $low || { UNPLUG_T0=""; return 0; }
    # The checks while unplugged want every Rane device off USB: one whose run has ended too.
    if [ $low = "$S_UNPLUGGED" ] && [ -n "$(rane_products)" ]; then
        : "${UNPLUG_T0:=$SECONDS}"; [ $((SECONDS - UNPLUG_T0)) -ge $BACK_WAIT ] || return 0
    fi
    [ $low = "$(stage package-installed)" ] && drop_sudo
    # A cable put back into another of the box's sockets.
    if [ $low = "$(stage replugged)" ]; then
        for i in $ALL; do live $i && [ "$(told $i socket)" != "$(told $i socket_now)" ] &&
            say "${DEVS[$i]}: now on $(told $i socket_now), not $(told $i socket) as before: the rest is tested there."; done
    fi
    show_stage $low
    for i in $ALL; do
        live $i && [ "${KIND[$i]}" = meet ] && [ "$(stage "${NAME[$i]}")" = $low ] || continue
        PASSED[i]=$low; go $i
    done
}
TURN_NAME=""; TURN_FOR=""; TURN_T0=0; UNPLUG_T0=""
next_turn() {
    local i j k said="" who text
    [ $TURN = -1 ] || return 0
    for i in $ALL; do
        live $i && [ "${KIND[$i]}" = turn ] || continue
        # A box before it that hasn't had this turn and may still ask for it goes first.
        k=$(stage "${NAME[$i]}")
        for j in $ALL; do
            [ "$j" -lt "$i" ] || break
            live $j || continue
            case ${HAD[$j]} in *" ${NAME[$i]} "*) continue ;; esac
            [ "$(reached $j)" -gt "$k" ] || continue 2
        done
        [ "$TURN_FOR" = "$i ${NAME[$i]}" ] || { TURN_FOR="$i ${NAME[$i]}"; TURN_T0=$SECONDS; TURN_ASKED=""; }
        case ${NAME[$i]} in
            # Every box back from the install before.
            debug-install | package-install) all_back || [ $((SECONDS - TURN_T0)) -ge $BACK_WAIT ] || return 0 ;;
            at-the-box) case $SOMEONE in yes) said=$NEXT_WAIT ;; no) said=nobody ;; *) said=$FIRST_WAIT ;; esac ;;
            # The last steps: this box the only one on USB.
            last)
                if [ "$SOMEONE" = no ]; then said="nobody at the boxes"
                elif only_on_usb $i; then said=ready
                elif [ -z "$TURN_ASKED" ]; then
                    TURN_ASKED=1; who=(); for j in $ALL; do [ "$j" != "$i" ] && on_usb "$j" && who+=("$j"); done
                    text=""; [ ${#who[@]} = 0 ] || text="Unplug $(the_list "${who[@]}")"
                    on_usb "$i" || text="${text:+$text, and plug $(the "$i") in}"
                    prompt "" "${text:-Plug $(the "$i") in}: only $(the "$i") on USB now." "$FIRST_WAIT" usb.only; return 0
                elif [ "$(cat "$T/key" 2>/dev/null)" = s ]; then said="skipped by the person at the box"
                elif [ $((SECONDS - TURN_T0)) -ge "$FIRST_WAIT" ]; then said="$(the $i) wasn't the only Rane box on USB within $FIRST_WAIT s"
                else return 0; fi ;;
        esac
        TURN=$i; TURN_NAME=${NAME[$i]}; go $i "$said"
        return 0
    done
}
# The hold file tells the runs to stop at their next pause_point: it's there while a box is alone, or waits to be.
next_alone() {   # the box that waits to be alone, once every other is waiting too
    local i j
    for i in $ALL; do
        live $i && [ "${KIND[$i]}" = alone ] || continue
        touch "$T/hold"
        for j in $ALL; do [ "$j" = "$i" ] || ! live $j || [ -n "${KIND[$j]}" ] || return 0; done
        ALONE=$i; go $i; return 0
    done
    # None waits to be alone: the paused go on.
    rm -f "$T/hold"
    for i in $ALL; do live $i && [ "${KIND[$i]}" = pause ] && go $i; done
    return 0
}
WAITED=""; WAITED_T0=$SECONDS
show_waiting() {   # who is waited for, once it has been a while
    local i here=() on=() now
    for i in $ALL; do live $i || continue; if [ -n "${KIND[$i]}" ]; then here+=("$i"); else on+=("$i"); fi; done
    [ ${#here[@]} -gt 0 ] && [ ${#on[@]} -gt 0 ] || { WAITED=""; return 0; }
    now=""; for i in "${on[@]}"; do now="$now; $(the $i): ${DOING[$i]}"; done
    [ "$now" = "$WAITED" ] || { WAITED=$now; WAITED_T0=$SECONDS; return 0; }
    [ $((SECONDS - WAITED_T0)) -ge 20 ] && [ "$SAID_WAIT" != "$now" ] || return 0
    SAID_WAIT=$now; say "Waiting for ${now#; }. ($(the_list "${here[@]}") ready)"
}
SAID_WAIT=""
check_runs() {   # the runs that have ended, and those with no sign of life
    local i
    for i in $ALL; do
        live $i || continue
        if ! kill -0 "${PIDS[$i]}" 2>/dev/null; then
            wait "${PIDS[$i]}"; STATUS[i]=$?; ENDED[i]=1; KIND[i]=""
            say "${DEVS[$i]}: its run has ended ($(verdict "${STATUS[$i]}"))"; note "${DEVS[$i]}: ended, exit ${STATUS[$i]}"
            [ $TURN = $i ] && TURN=-1
            [ $ALONE = $i ] && ALONE=-1
        elif [ $((SECONDS - SEEN[i])) -ge "$STUCK_S" ]; then
            say "${DEVS[$i]}: FAIL: nothing happened for $STUCK_S s (${DOING[$i]}): stopping its run"
            STUCK[i]=1; stop_run $i
        fi
    done
    return 0
}

# ------------------------------------------------------------------------------------------------------ the run

say "$(list "${DEVS[@]}") validated together; this command's folder: ${T#"$ROOT"/}"
# What `make validate` builds before it starts a run.
for i in $ALL; do
    make -C "${ROOTS[$i]}" panel apitest latency > "$T/${SLUGS[$i]}-make.txt" 2>&1 || { echo "not run: the ${DEVS[$i]}'s tools don't build: $T/${SLUGS[$i]}-make.txt"; exit 2; }
done
# Each run, with no keyboard and none of the settings for one box's tests that this shell may have.
for i in $ALL; do
    d="$T/${SLUGS[$i]}"; mkdir -p "$d"; : > "$d/ask"; : > "$d/out"
    others=(); for j in $ALL; do [ $j = $i ] || others+=("${DEVS[$j]}"); done
    args=(); [ $PHYSICAL = 1 ] || args+=(--no-physical)
    [ $SERATO = 0 ] || [ $PHYSICAL = 0 ] || grep -q '^SERATO=""' "${ROOTS[$i]}/tools/validate.sh" || args+=(--serato)
    env -u SL_LOOP_CH -u SL_LOOP_OUT -u SL_LOOP_IN -u SL_DEVICE -u SL_LOG_SUBSYSTEM -u SL_DRIVER_BUNDLE \
        RANE_TOGETHER="$T" RANE_TOGETHER_BOX="${SLUGS[$i]}" RANE_TOGETHER_WITH="$(list "${others[@]}")" \
        /bin/bash "${ROOTS[$i]}/tools/validate.sh" ${args[@]+"${args[@]}"} > "$d/out" 2>&1 < /dev/null 3<&- &
    PIDS[i]=$!
    eval "exec $((10 + i))< \"\$d/out\""
done
# Every run at its start, or ended because it can't run.
until all_reached 0; do read_asks; read_output > /dev/null; check_runs > /dev/null; sleep 0.2; done
for i in $ALL; do
    live $i || say "The ${DEVS[$i]} isn't tested: $(grep . "$T/${SLUGS[$i]}/out" | tail -1)"
done
left=(); for i in $ALL; do live $i && left+=("$i"); done
[ ${#left[@]} -gt 0 ] || { echo "not run: no box can be tested"; exit 2; }

# The opening: how long it takes and when the person is needed, from the stages' seconds; then each box's loopback.
row() { printf '  %-17s %-62s %s\n' "$1" "$2" "${3:-}"; }
often() { case $1 in 1) echo once ;; 2) echo twice ;; *) echo "$(number "$1") times" ;; esac; }
number() { case $1 in 1) echo one ;; 2) echo two ;; 3) echo three ;; 4) echo four ;; *) echo "$1" ;; esac; }
all=0; k=0; while [ $k -lt ${#STAGES[@]} ]; do all=$((all + $(part $k 2))); k=$((k + 1)); done
times=1; at=0; k=0
while read -r t next <<< "$(until_you $k)" && [ -n "$next" ]; do times=$((times + 1)); read -r t k <<< "$(you_for "$next")"; done
echo
echo "Testing $(the_boxes "${left[@]}") together. It takes about $(mins $all), and needs you $(often $times):"
echo
row Now "Connect the cables below, press Return, give the approval."
k=0
while read -r t next <<< "$(until_you $k)" && [ -n "$next" ]; do
    at=$((at + t)); read -r t k <<< "$(you_for "$next")"
    if [ "${STAGES[$next]%%|*}" = last ]; then
        row "In about $(mins $at)" "Follow instructions on screen." "$(mins $((t / N))) per box"; row "" "(Serato and power supply tests.)"
    else
        row "In about $(mins $at)" "Follow instructions on screen." "$(mins "$t")"; row "" "(Flip switches, sleep the Mac, replug the boxes etc.)"
    fi
    at=$((at + t))
done
echo
v=$(voice)
[ $times = 1 ] || if [ -n "$v" ]; then
    echo "When it's time, the Mac says so out loud$([ "$v" = default ] || echo " (through $v)"). Then follow this screen: it gives one step at a time."
else
    echo "It can't call you out loud: the Mac's sound goes to a Rane box, and the Mac has no speakers of its own."
    echo "Watch this screen: it gives one step at a time."
fi
echo "In between, leave the boxes and the Mac alone. If a test fails, it runs again by itself, which adds up to 10 min."
echo
for i in "${left[@]}"; do
    port=$("${PANELS[$i]}" status 2>/dev/null | sed -nE 's/^  USB Port *: *//p' | head -1)
    IFS='|' read -r cable at <<< "$(told $i loopback)"
    printf '  %-15s %-39s %s\n' "${DEVS[$i]}${port:+ (USB $port)}" "$cable" "$at"
done
echo
[ $PHYSICAL = 0 ] || echo "The last part uses each box's own power supply. Without them, type n and press Return: those steps are left out."
echo ">>> Connect the $([ ${#left[@]} = 1 ] && echo cable || echo "$(number ${#left[@]}) cables") above, then press Return."
if [ $PHYSICAL = 1 ]; then echo "    (or type n and press Return if you don't have the power supplies; together.setup)"
else echo "    (press Return when it's set up; together.setup)"; fi
read -r ans <&3 || ans=""
case $ans in n | N) touch "$T/without.power" ;; esac
# The one approval, kept alive until the last install; a run works in the background, so it's tried from there.
sudo -k
sudo -v || { echo "not run: sudo is needed to install the drivers"; exit 2; }
( while kill -0 $$ 2>/dev/null; do sudo -n true 2>/dev/null; sleep 30; done ) < /dev/null &
SUDO_PID=$!
sudo -n true < /dev/null > /dev/null 2>&1 &
wait $! || { echo "not run: the approval doesn't reach a run in the background"; exit 2; }
# What the person types from here: key holds the last line.
( while IFS= read -r l; do echo "$l" > "$T/key.new"; mv "$T/key.new" "$T/key"; done ) <&3 &
KEYS_PID=$!

while :; do
    read_asks; read_output; check_runs; read_people; read_once
    if [ $ALONE = -1 ]; then
        next_alone
        # While a box is alone, or waits to be, no other starts.
        [ -e "$T/hold" ] || { next_turn; next_meet; }
    fi
    show_waiting
    going=0; for i in $ALL; do live $i && going=1; done
    [ $going = 1 ] || break
    sleep 0.2
done
read_output

# The flashers' tests on stand-ins, which run only with no Rane device on USB (tools/firmware/rane-attached.sh).
FLASH=()
if [ $PHYSICAL = 1 ] && [ "$SOMEONE" != no ]; then
    if [ -n "$(rane_products)" ]; then
        who=(); for i in $ALL; do on_usb $i && who+=("$i"); done
        echo; prompt "" "Unplug ${who[0]+$(the_list "${who[@]}")}: the last tests need no Rane box on USB." "$NEXT_WAIT" usb.none
        t0=$SECONDS; while [ -n "$(rane_products)" ] && [ $((SECONDS - t0)) -lt "$NEXT_WAIT" ]; do sleep 1; done
    fi
    say "You're not needed any more."
    for i in $ALL; do
        for t in flashstandintest flashimagetest; do      # the ones this driver has
            grep -q "^$t:" "${ROOTS[$i]}/Makefile" 2>/dev/null || continue
            o="$T/${SLUGS[$i]}/$t.txt"
            if [ -n "$(rane_products)" ]; then FLASH+=("SKIP  ${DEVS[$i]}, make $t: a Rane device is still on USB")
            elif make -C "${ROOTS[$i]}" $t > "$o" 2>&1; then FLASH+=("PASS  ${DEVS[$i]}, make $t")
            else FLASH+=("FAIL  ${DEVS[$i]}, make $t: ${o#"$ROOT"/}"); fi
        done
    done
fi

# ---------------------------------------------------------------------------------------------------- the summary

bad=0; ran=0
for i in $ALL; do
    echo; echo "==== ${DEVS[$i]}"
    if grep -q '^== validate summary' "$T/${SLUGS[$i]}/out"; then sed -n '/^== validate summary/,$p' "$T/${SLUGS[$i]}/out" | sed 1d
    else echo "No summary: $(grep . "$T/${SLUGS[$i]}/out" | tail -1)"; fi
done
echo; echo "==== Together ($(list "${DEVS[@]}"))"
for i in $ALL; do
    v=$(verdict "${STATUS[$i]}")
    # A box given but not tested is a failure too: the PASS at the end is for every box asked for.
    case $v in PASS) ran=1 ;; FAIL) bad=1; ran=1 ;; *) bad=1; v="FAIL, not run: $(grep . "$T/${SLUGS[$i]}/out" | tail -1 | sed 's/^not run: //')" ;; esac
    [ ${STUCK[$i]} = 0 ] || v="FAIL, stopped: nothing happened for $STUCK_S s"
    echo "${DEVS[$i]}: $v"
done
for f in ${FLASH[@]+"${FLASH[@]}"}; do echo "$f"; case $f in FAIL*) bad=1 ;; esac; done
echo "Folder: ${T#"$ROOT"/}, in this checkout"
[ $ran = 1 ] || { echo "not run"; exit 2; }
[ $bad = 0 ] && { echo PASS; exit 0; }
echo FAIL; exit 1
