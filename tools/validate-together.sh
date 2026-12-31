#!/bin/bash
# validate-together.sh <checkout>... [--only-<section>... | --no-<section>... | --no-physical] | --help — a
# whole validation pass of several drivers, or the sections chosen (tools/sections.sh), at the same time, each on its own box, all attached to this Mac: one window, one administrator approval,
# one set of steps at the boxes. For the maintainers (docs/MAINTAINING.md, "Box runs"; docs/TEST-DESIGN.md, "Several
# boxes at once"). `make validate-together WITH="<checkout> <checkout>"` runs it for this checkout and those. With one
# checkout it is that box's validation with the test kit, the power supply and the flashers' tests, which validate.sh
# by itself doesn't have.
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
BACK_WAIT=${TOGETHER_BACK_WAIT:-60}      # how long to wait for every box after an install

. "$ROOT/tools/sections.sh"
sections_for validate-together
ROOTS=()
for a in "$@"; do
    case $a in
        --help | -h) sed -n '2,/^set -u$/p' "$0" | sed '$d' | sed 's/^# \{0,1\}//'; echo; sections_help; exit 0 ;;
        -*) section_option "$a" || { echo "usage: tools/validate-together.sh <checkout>... [--only-<section>... | --no-<section>... | --no-physical] | --help"; exit 2; } ;;
        *) r=$(cd "$a" 2>/dev/null && pwd) || { echo "not run: no folder $a"; exit 2; }; ROOTS+=("$r") ;;
    esac
done
[ ${#ROOTS[@]} -ge 1 ] || { echo "not run: give a checkout or more (make validate-together WITH=\"<checkout> <checkout>\")"; exit 2; }

sections_set || exit 2
# The boxes' facts, from each checkout's tools/device.sh and tools/facts.sh (its model table's), and whether it has a
# Serato step (SERATO, in its validate.sh's
# device block, read as validate reads it: in a shell of its own, after device.sh); every checkout with the same hooks
# as this one.
DEVS=(); SLUGS=(); USB_IDS=(); PANELS=(); POWERS=(); SERATOS=()
for r in "${ROOTS[@]}"; do
    [ -r "$r/tools/device.sh" ] && [ -r "$r/tools/facts.sh" ] || { echo "not run: $r has no tools/device.sh or tools/facts.sh: copy the shared files first (docs/MAINTAINING.md, section 3)"; exit 2; }
    for s in together sections; do
        cmp -s "$ROOT/tools/$s.sh" "$r/tools/$s.sh" || { echo "not run: $r/tools/$s.sh isn't the same as this checkout's: copy the shared files first (docs/MAINTAINING.md, section 3)"; exit 2; }
    done
    # shellcheck disable=SC2153  # SERATO: set by the device block eval'd here
    f=$(. "$r/tools/device.sh"; . "$r/tools/facts.sh"; printf '%s|%s|%s|%s|%s|' "$DEV" "$SLUG" "$USB_ID_ALL" "$PANEL_NAME" "$REPORTS_POWER"
        set +u; eval "$(sed -n '/^# =\{20,\}/,/^# =\{20,\}/p' "$r/tools/validate.sh")" >/dev/null 2>&1; printf '%s\n' "$SERATO")
    IFS='|' read -r dev slug ids panel power serato <<< "$f"
    for s in ${SLUGS[@]+"${SLUGS[@]}"}; do [ "$s" != "$slug" ] || { echo "not run: two checkouts for the $dev"; exit 2; }; done
    DEVS+=("$dev"); SLUGS+=("$slug"); USB_IDS+=("$ids"); PANELS+=("$r/$panel"); POWERS+=("$power"); SERATOS+=("$serato")
done
N=${#ROOTS[@]}; ALL=$(seq 0 $((N - 1)))

T="$ROOT/build/together-$(date +%Y%m%d-%H%M%S)"
mkdir -p "$T"; echo $$ > "$T/pid"
exec 3<&0                                # the terminal, for Return
exec > >(tee "$T/together.txt") 2>&1

# ---------------------------------------------------------------------------------------------------- the stages
# The points where the runs wait for each other, in order: the names meet and turn use. Each has who it needs (you, or
# auto), how many seconds it takes, and what is done from it on, as the person sees it ("": nothing to say, as no
# section of it is chosen, or it's only for a run that failed). The seconds, for "in about N min", each with the section
# that takes them: build/together-20261216-092353 (an SL 2, an SL 3 and an SL 4, 2026-12-16), from each stage's line
# to the next's, without the two stages that test a failed run again; shared out between sections by its runs'
# hwtest timings and decisions.txt. The last one's are for each box, 5 min in all: the SL 2's took 4.6 min there
# (LAST_S), and the others' aren't timed yet.
s_if() { local n=$1; shift; if asked "$@"; then echo "$n"; else echo 0; fi; }                # <seconds> <section>...
who() { if asked "$@"; then echo you; else echo auto; fi; }                                    # <section>...
t_if() { local t=$1; shift; asked "$@" && echo "$t"; return 0; }                               # <text> <section>...
left_in() { asked debug && ! sec_in "$1" "$SEC_NO"; }                                          # <section>: in the debug pass
things=()
asked switches && things+=("the switches"); asked sleep && things+=("the Mac's sleep"); asked replug && things+=("the USB cables")
BOX_STEPS=$(sec_list ${things[@]+"${things[@]}"}); things=()
asked serato && things+=("Serato"); asked kit && things+=("the test kit"); asked power && things+=("the power supply")
LAST_STEPS=$(sec_list ${things[@]+"${things[@]}"})
LAST_S=$(($(s_if 75 serato) + $(s_if 135 kit) + $(s_if 90 power)))
STAGES=(
    "ready|auto|0|"
    "microphone|auto|0|"
    "setup|auto|$(if asked audio || left_in audio; then echo "15|Checking each loopback"; else echo "0|"; fi)"
    "debug-install|auto|$(s_if 27 debug)|$(t_if "Installing the debug builds" debug)"
    "debug-installed|auto|$(($(left_in basics && echo 38 || echo 0) + $(left_in audio && echo 604 || echo 0)))|$(t_if "Testing the debug builds" debug)"
    "debug-tested|auto|0|"
    "package|auto|$(s_if 21 debug)|$(t_if "Building the packages" debug)"
    "package-install|auto|55|Installing the packages"
    "package-installed|auto|$(s_if 39 audio)|$(t_if "Measuring each round trip" audio)"
    "release-tests|auto|$(($(s_if 35 basics) + $(s_if 195 audio)))|$(t_if "Testing the packages" basics audio)"
    "at-the-box|$(who switches sleep)|$(($(s_if 109 switches) + $(s_if 38 sleep)))|$BOX_STEPS"
    "slept|$(who replug)|$(s_if 13 replug)|$(t_if "$BOX_STEPS" replug)"
    "unplugged|$(who replug)|$(s_if 18 replug)|$(t_if "$BOX_STEPS" replug)"
    "replugged|$(who replug switches)|$(($(s_if 80 replug) + $(s_if 34 switches)))|$BOX_STEPS"
    "box-steps-done|auto|$(($(s_if 42 replug) + $(s_if 1 audio) * $(s_if 130 switches)))|$(if asked replug || { asked switches && asked audio; }; then echo "The last automatic tests"; fi)"
    "release-tested|auto|0|"
    "last|$(who serato kit power)|$((LAST_S * N))|$LAST_STEPS$([ "$N" = 1 ] || echo ", one box at a time")"
)
part() { echo "${STAGES[$1]}" | cut -d'|' -f$(($2 + 1)); }   # <place> <1: who, 2: seconds, 3: what>
# until_you <place>: the seconds from there to the next stage that needs the person, then that stage's place; "" if none.
until_you() {
    local k=$1 t=0
    while [ "$k" -lt ${#STAGES[@]} ]; do
        [ "$(part "$k" 1)" != you ] || { echo "$t $k"; return; }
        t=$((t + $(part "$k" 2))); k=$((k + 1))
    done
}
# A stage with nothing in it (a section left out, or only for a run that failed) doesn't end the part it is in. The
# last stage, one box at a time, is always a part of its own.
empty() { [ "$(part "$1" 1)" = auto ] && [ "$(part "$1" 2)" = 0 ]; }                          # <place>
you_for() {   # <place>: the seconds from there that need the person, one stage after another; then the place after
    local k=$1 t=0
    while [ "$k" -lt ${#STAGES[@]} ] && { [ "$k" = "$1" ] || [ "${STAGES[$k]%%|*}" != last ]; } && { [ "$(part "$k" 1)" = you ] || empty "$k"; }; do t=$((t + $(part "$k" 2))); k=$((k + 1)); done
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
for i in $ALL; do PIDS[i]=""; ENDED[i]=0; STATUS[i]=0; PASSED[i]=-1; ASKED[i]=0; KIND[i]=""; NAME[i]=""; HAD[i]=" "; SEEN[i]=$SECONDS; DOING[i]=starting; PTEXT[i]=""; STUCK[i]=0; ONCE[i]=" "; TAIL[i]=""; done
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
all_reached() { local i; for i in $ALL; do live "$i" || continue; [ "$(reached "$i")" -ge "$1" ] || return 1; done; }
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
# A Rane device on USB that is none of these boxes.
others_on_usb() {
    local p ids; ids=" ${USB_IDS[*]} "
    for p in $(rane_products); do case $ids in *" $p "*) ;; *) return 0 ;; esac; done
    return 1
}
only_on_usb() { on_usb "$1" && [ "$(rane_products | wc -l | tr -d ' ')" = 1 ]; }
all_back() { local i; for i in $ALL; do live "$i" || continue; "${PANELS[$i]}" status 2>/dev/null | grep -q 'USB Connected : YES' || return 1; done; }
# Where the spoken call goes: "default"; the Mac's own speakers, by name, where the Mac's sound goes to a Rane box, or
# to several devices joined, which may have one in it; "" where it has no speakers of its own then. A Rane box's device is
# one whose UID starts with com.rane. (devlist, which `make latency` builds before the run): its name can be its model's.
voice() {
    system_profiler SPAudioDataType 2>/dev/null | awk -v boxes="$("$ROOT/tools/latency/bin/devlist" com.rane. | cut -f2 | awk '{ printf "|%s", $0 } END { print "|" }')" '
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
    for i in $ALL; do live "$i" && who+=("$i"); done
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
    live "$i" || return 0
    while [ "$(told "$i" busy)" = yes ] && [ $t -lt 15 ]; do sleep 1; t=$((t + 1)); done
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
    [ "$TURN" = "$i" ] && TURN=-1
    [ "$ALONE" = "$i" ] && ALONE=-1
    return 0
}
drop_sudo() { [ -n "$SUDO_PID" ] || return 0; kill "$SUDO_PID" 2>/dev/null; wait "$SUDO_PID" 2>/dev/null; SUDO_PID=""; sudo -k; note "sudo dropped"; }
# shellcheck disable=SC2329  # the EXIT trap's
finish() {
    [ "$DONE" = 0 ] || return 0
    DONE=1
    for i in $ALL; do [ -z "${PIDS[$i]:-}" ] || stop_run "$i"; done
    [ -z "$KEYS_PID" ] || kill "$KEYS_PID" 2>/dev/null
    drop_sudo; rm -f "$T/pid"
}
trap finish EXIT
trap 'echo; say "Stopping every run."; exit 130' INT TERM

# ------------------------------------------------------------------------------------------- what the runs say

read_asks() {   # each run's next wait, if it has one
    local i n k m
    for i in $ALL; do
        live "$i" || continue
        [ -z "${KIND[$i]}" ] || { SEEN[i]=$SECONDS; continue; }
        read -r n k m 2>/dev/null < "$T/${SLUGS[$i]}/ask" || continue
        [ "$n" != "${ASKED[$i]}" ] || continue
        ASKED[i]=$n; KIND[i]=$k; NAME[i]=$m; SEEN[i]=$SECONDS
        note "${DEVS[$i]}: $k $m"
        case $k in
            turn_done) TURN=-1; HAD[i]="${HAD[$i]}$TURN_NAME "; go "$i" ;;
            alone_done) ALONE=-1; go "$i" ;;
            meet) [ "$(stage "$m")" -ge 0 ] || { say "${DEVS[$i]}: waits at a stage this command doesn't know: $m"; go "$i"; } ;;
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
            live "$i" || continue
            case ${ONCE[$i]} in *" $id "*) who+=("$i") ;; *) [ "$(reached "$i")" -ge "$s" ] || continue 2 ;; esac
        done
        [ ${#who[@]} -gt 0 ] || continue
        SHOWN="$SHOWN $id"
        case $id in
            phys.sleep) text=${PTEXT[${who[0]}]} ;;
            # Every box on USB, one whose run has ended too: the checks while unplugged want no Rane device there.
            phys.replug.idle.unplug) who=(); for i in $ALL; do on_usb "$i" && who+=("$i"); done
                [ ${#who[@]} -gt 0 ] || continue
                text="Unplug the USB cables of $(the_list "${who[@]}")." ;;
            phys.replug.idle.plug) text=""
                for i in "${who[@]}"; do sock=$(told "$i" socket); text="$text|$(the "$i")${sock:+ ($sock)}"; done
                IFS='|' read -r -a who <<< "${text#|}"; text="Plug the USB cables back into $(list "${who[@]}")." ;;
        esac
        # Where it's the first thing anybody is asked at the boxes, the runs wait longer.
        prompt "" "$text" "$([ -n "$SOMEONE" ] && echo "$NEXT_WAIT" || echo "$FIRST_WAIT")" "$id"
    done
}
SHOWN=""
read_people() {   # whether someone is at the boxes
    local i
    # A wait of the last steps ran out: they have gone, and the boxes after it aren't waited for.
    for i in $ALL; do [ -z "$(told "$i" gone)" ] || { SOMEONE=no; return; }; done
    for i in $ALL; do
        [ "$(told "$i" at_box)" != start ] && [ "$(told "$i" at_box)" != end ] || { SOMEONE=yes; return; }
        [ -z "$(told "$i" nobody)" ] || [ "$SOMEONE" = yes ] || SOMEONE=no
    done
}

# --------------------------------------------------------------------------------------------- who goes next

mins() { if [ "$1" -lt 120 ]; then echo "$1 s"; else echo "$((($1 + 30) / 60)) min"; fi; }   # <seconds>
# The stage line: what starts now, and when the person is needed next, or that they are now. Each part that needs them
# starts with the spoken call.
show_stage() {
    local k=$1 what t next before
    what=$(part "$k" 3); [ -n "$what" ] || return 0
    if [ "$(part "$k" 1)" = you ]; then
        # Within a part the prompts say it all.
        before=$((k - 1)); while [ $before -ge 0 ] && empty $before; do before=$((before - 1)); done
        [ $before -lt 0 ] || [ "$(part $before 1)" != you ] || [ "${STAGES[$k]%%|*}" = last ] || return 0
        echo
        if [ "$SOMEONE" = no ]; then say "== Nobody came to the boxes, so this is left out: $what."; return 0; fi
        say "== You're needed at the boxes: $what."
        call_person
        return 0
    fi
    echo
    read -r t next <<< "$(until_you "$k")"
    if [ -z "$next" ] || [ "$SOMEONE" = no ]; then say "== $what. That's everything from you, thank you. The rest runs by itself."
    else say "== $what. Next: you, at the boxes, in about $(mins "$t")."; fi
}
next_meet() {
    local i k low
    # The earliest stage a run waits at: everyone goes on together once all have reached it.
    low=-1
    for i in $ALL; do
        live "$i" && [ "${KIND[$i]}" = meet ] || continue
        k=$(stage "${NAME[$i]}"); { [ "$low" = -1 ] || [ "$k" -lt "$low" ]; } && low=$k
    done
    if ! { [ "$low" -ge 0 ] && all_reached "$low"; }; then UNPLUG_T0=""; return 0; fi
    # The checks while unplugged want every Rane device off USB: one whose run has ended too.
    if [ "$low" = "$S_UNPLUGGED" ] && [ -n "$(rane_products)" ]; then
        : "${UNPLUG_T0:=$SECONDS}"; [ $((SECONDS - UNPLUG_T0)) -ge "$BACK_WAIT" ] || return 0
    fi
    [ "$low" = "$(stage package-installed)" ] && drop_sudo
    # A cable put back into another of the box's sockets.
    if [ "$low" = "$(stage replugged)" ]; then
        for i in $ALL; do live "$i" && [ -e "$T/${SLUGS[$i]}/told.socket" ] && [ "$(told "$i" socket)" != "$(told "$i" socket_now)" ] &&
            say "${DEVS[$i]}: now on $(told "$i" socket_now), not $(told "$i" socket) as before: the rest is tested there."; done
    fi
    show_stage "$low"
    for i in $ALL; do
        live "$i" && [ "${KIND[$i]}" = meet ] && [ "$(stage "${NAME[$i]}")" = "$low" ] || continue
        PASSED[i]=$low; go "$i"
    done
}
TURN_NAME=""; TURN_FOR=""; TURN_T0=0; UNPLUG_T0=""
next_turn() {
    local i j k said="" who text
    # One turn at a time. In today's flow the wait below for the boxes before and the meet between any two turns of
    # a box already keep turns apart, so no case can see this line go; it keeps the promise if a flow ever puts two
    # turns with no meet between them (two installs would restart coreaudiod at once).
    [ "$TURN" = -1 ] || return 0
    for i in $ALL; do
        live "$i" && [ "${KIND[$i]}" = turn ] || continue
        # A box before it that hasn't had this turn and may still ask for it goes first.
        k=$(stage "${NAME[$i]}")
        for j in $ALL; do
            [ "$j" -lt "$i" ] || break
            live "$j" || continue
            case ${HAD[$j]} in *" ${NAME[$i]} "*) continue ;; esac
            [ "$(reached "$j")" -gt "$k" ] || continue 2
        done
        [ "$TURN_FOR" = "$i ${NAME[$i]}" ] || { TURN_FOR="$i ${NAME[$i]}"; TURN_T0=$SECONDS; TURN_ASKED=""; }
        case ${NAME[$i]} in
            # Every box back from the install before.
            debug-install | package-install) all_back || [ $((SECONDS - TURN_T0)) -ge "$BACK_WAIT" ] || return 0 ;;
            at-the-box) case $SOMEONE in yes) said=$NEXT_WAIT ;; no) said=nobody ;; *) said=$FIRST_WAIT ;; esac ;;
            # The last steps: this box the only one on USB.
            last)
                if [ "$SOMEONE" = no ]; then said="nobody at the boxes"
                elif only_on_usb "$i"; then said=ready
                elif [ -z "$TURN_ASKED" ]; then
                    TURN_ASKED=1; who=(); for j in $ALL; do [ "$j" != "$i" ] && on_usb "$j" && who+=("$j"); done
                    text=""; [ ${#who[@]} = 0 ] || text="Unplug $(the_list "${who[@]}")"
                    # A Rane device that isn't being tested here has to go too.
                    others_on_usb && text="${text:+$text, and }$([ -n "$text" ] && echo unplug || echo Unplug) every other Rane device"
                    on_usb "$i" || text="${text:+$text, and plug $(the "$i") in}"
                    prompt "" "${text:-Plug $(the "$i") in}: only $(the "$i") on USB now." "$FIRST_WAIT" usb.only; return 0
                elif [ "$(cat "$T/key" 2>/dev/null)" = s ]; then said="skipped by the person at the box"
                elif [ $((SECONDS - TURN_T0)) -ge "$FIRST_WAIT" ]; then said="$(the "$i") wasn't the only Rane box on USB within $FIRST_WAIT s"; echo yes > "$T/${SLUGS[$i]}/told.gone"
                else return 0; fi ;;
        esac
        TURN=$i; TURN_NAME=${NAME[$i]}; go "$i" "$said"
        return 0
    done
}
# The hold file tells the runs to stop at their next pause_point: it's there while a box is alone, or waits to be.
next_alone() {   # the box that waits to be alone, once every other is waiting too
    local i j
    for i in $ALL; do
        live "$i" && [ "${KIND[$i]}" = alone ] || continue
        touch "$T/hold"
        for j in $ALL; do [ "$j" = "$i" ] || ! live "$j" || [ -n "${KIND[$j]}" ] || return 0; done
        ALONE=$i; go "$i"; return 0
    done
    # None waits to be alone: the paused go on.
    rm -f "$T/hold"
    for i in $ALL; do live "$i" && [ "${KIND[$i]}" = pause ] && go "$i"; done
    return 0
}
WAITED=""; WAITED_T0=$SECONDS
show_waiting() {   # who is waited for, once it has been a while
    local i here=() on=() now
    for i in $ALL; do live "$i" || continue; if [ -n "${KIND[$i]}" ]; then here+=("$i"); else on+=("$i"); fi; done
    [ ${#here[@]} -gt 0 ] && [ ${#on[@]} -gt 0 ] || { WAITED=""; return 0; }
    now=""; for i in "${on[@]}"; do now="$now; $(the "$i"): ${DOING[$i]}"; done
    [ "$now" = "$WAITED" ] || { WAITED=$now; WAITED_T0=$SECONDS; return 0; }
    [ $((SECONDS - WAITED_T0)) -ge 20 ] && [ "$SAID_WAIT" != "$now" ] || return 0
    SAID_WAIT=$now; say "Waiting for ${now#; }. ($(the_list "${here[@]}") ready)"
}
SAID_WAIT=""
check_runs() {   # the runs that have ended, and those with no sign of life
    local i
    for i in $ALL; do
        live "$i" || continue
        if ! kill -0 "${PIDS[$i]}" 2>/dev/null; then
            wait "${PIDS[$i]}"; STATUS[i]=$?; ENDED[i]=1; KIND[i]=""
            say "${DEVS[$i]}: its run has ended ($(verdict "${STATUS[$i]}"))"; note "${DEVS[$i]}: ended, exit ${STATUS[$i]}"
            [ "$TURN" = "$i" ] && TURN=-1
            [ "$ALONE" = "$i" ] && ALONE=-1
        elif [ $((SECONDS - SEEN[i])) -ge "$STUCK_S" ]; then
            say "${DEVS[$i]}: FAIL: nothing happened for $STUCK_S s (${DOING[$i]}): stopping its run"
            STUCK[i]=1; stop_run "$i"
        fi
    done
    return 0
}

# ------------------------------------------------------------------------------------------------------ the run

say "$(list "${DEVS[@]}") validated$([ "$N" = 1 ] || echo " together"); this command's folder: ${T#"$ROOT"/}"
# The boxes' own runs. Not for the flashers' tests alone, which need no box.
BOXES=0; if asked debug basics audio switches sleep replug serato kit power; then BOXES=1; fi
if [ $BOXES = 1 ]; then
    # What `make validate` builds before it starts a run.
    for i in $ALL; do
        make -C "${ROOTS[$i]}" panel apitest latency > "$T/${SLUGS[$i]}-make.txt" 2>&1 || { echo "not run: the ${DEVS[$i]}'s tools don't build: $T/${SLUGS[$i]}-make.txt"; exit 2; }
    done
    # Each run, with no keyboard and none of the settings for one box's tests that this shell may have.
    for i in $ALL; do
        d="$T/${SLUGS[$i]}"; mkdir -p "$d"; : > "$d/ask"; : > "$d/out"
        others=(); for j in $ALL; do [ "$j" = "$i" ] || others+=("${DEVS[$j]}"); done
        # The sections chosen, of those this device has: one with no Serato step has no serato.
        # shellcheck disable=SC2046  # an optional word: nothing, or the section's name
        args=$(section_flags debug basics audio switches sleep replug $([ -z "${SERATOS[$i]}" ] || echo serato) kit $([ "${POWERS[$i]}" != yes ] || echo power))
        [ -z "$SEC_ONLY" ] || [ -n "$args" ] || { echo "not run: there is nothing for $(sec_of "$SEC_ON") on the ${DEVS[$i]}"; exit 2; }
        # shellcheck disable=SC2086  # args: the flags, one argument each
        env -u SL_LOOP_CH -u SL_LOOP_OUT -u SL_LOOP_IN -u SL_DEVICE -u SL_LOG_SUBSYSTEM -u SL_DRIVER_BUNDLE \
            RANE_TOGETHER="$T" RANE_TOGETHER_BOX="${SLUGS[$i]}" RANE_TOGETHER_WITH="$(list ${others[@]+"${others[@]}"})" \
            /bin/bash "${ROOTS[$i]}/tools/validate.sh" $args > "$d/out" 2>&1 < /dev/null 3<&- &
        PIDS[i]=$!
        eval "exec $((10 + i))< \"\$d/out\""
    done
    asked debug || say "Building the packages, to see which have to be installed."
    # Every run at its start, or ended because it can't run.
    until all_reached 0; do read_asks; read_output > /dev/null; check_runs > /dev/null; sleep 0.2; done
    for i in $ALL; do
        live "$i" || say "The ${DEVS[$i]} isn't tested: $(grep . "$T/${SLUGS[$i]}/out" | tail -1)"
    done
    left=(); for i in $ALL; do live "$i" && left+=("$i"); done
    [ ${#left[@]} -gt 0 ] || { echo "not run: no box can be tested"; exit 2; }

    # Whether any has something to install: if not, no administrator approval.
    INSTALL=0; LOOPED=0
    for i in "${left[@]}"; do [ "$(told "$i" install)" = 0 ] || INSTALL=1; [ -z "$(told "$i" loopback)" ] || LOOPED=1; done
    [ $INSTALL = 1 ] || STAGES[$(stage package-install)]="package-install|auto|0|"

    # in_about <seconds>: when a part starts; "Then" where nothing to speak of comes before it.
    in_about() { if [ "$1" -lt 30 ]; then echo Then; else echo "In about $(mins "$1")"; fi; }
    # The opening: how long it takes and when the person is needed, from the stages' seconds; then each box's loopback.
    row() { printf '  %-17s %-62s %s\n' "$1" "$2" "${3:-}"; }
    often() { case $1 in 1) echo once ;; 2) echo twice ;; *) echo "$(number "$1") times" ;; esac; }
    number() { case $1 in 1) echo one ;; 2) echo two ;; 3) echo three ;; 4) echo four ;; *) echo "$1" ;; esac; }
    # The steps of each part, in a few words: Ben's for a whole run, else those chosen.
    box_said() {
        local w=() ws; asked switches && w+=("flip switches"); asked sleep && w+=("sleep the Mac"); asked replug && w+=("replug the boxes")
        if [ ${#w[@]} = 3 ]; then echo "Flip switches, sleep the Mac, replug the boxes etc"; return; fi
        ws=$(sec_list "${w[@]}"); echo "$(echo "${ws:0:1}" | tr '[:lower:]' '[:upper:]')${ws:1}"
    }
    last_said() {
        local w=() ws; asked serato && w+=("Serato"); asked kit && w+=("test kit"); asked power && w+=("power supply")
        if [ ${#w[@]} = 3 ]; then echo "Serato and power supply tests"; return; fi
        ws=$(sec_list "${w[@]}"); echo "$(echo "${ws:0:1}" | tr '[:lower:]' '[:upper:]')${ws:1}"
    }
    all=0; k=0; while [ $k -lt ${#STAGES[@]} ]; do all=$((all + $(part $k 2))); k=$((k + 1)); done
    times=1; at=0; k=0
    while read -r t next <<< "$(until_you "$k")" && [ -n "$next" ]; do times=$((times + 1)); read -r t k <<< "$(you_for "$next")"; done
    echo
    echo "Testing $(the_boxes "${left[@]}")$([ ${#left[@]} = 1 ] || echo " together"). It takes about $(mins $all), and needs you $(often $times):"
    echo
    now=(); [ $LOOPED = 0 ] || now+=("connect the cables below"); now+=("press Return"); [ $INSTALL = 0 ] || now+=("give the approval")
    nows=$(printf ', %s' "${now[@]}"); nows=${nows#, }
    row Now "$(echo "${nows:0:1}" | tr '[:lower:]' '[:upper:]')${nows:1}."
    k=0
    while read -r t next <<< "$(until_you "$k")" && [ -n "$next" ]; do
        at=$((at + t)); read -r t k <<< "$(you_for "$next")"
        if [ "${STAGES[$next]%%|*}" = last ]; then
            row "$(in_about $at)" "Follow instructions on screen." "$(mins $((t / N)))$([ "$N" = 1 ] || echo " per box")"; row "" "($(last_said).)"
        else
            row "$(in_about $at)" "Follow instructions on screen." "$(mins "$t")"; row "" "($(box_said).)"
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
    echo "In between, leave the boxes and the Mac alone.$(asked debug basics audio && echo " If a test fails, it runs again by itself, which adds up to 10 min.")"
    [ -z "$(not_asked_for)" ] || echo "Not a full validation: $(not_asked_for) left out."
    echo
    [ $LOOPED = 0 ] || for i in "${left[@]}"; do
        port=$("${PANELS[$i]}" status 2>/dev/null | sed -nE 's/^  USB Port *: *//p' | head -1)
        IFS='|' read -r cable at <<< "$(told "$i" loopback)"
        printf '  %-15s %-39s %s\n' "${DEVS[$i]}${port:+ (USB $port)}" "$cable" "$at"
    done
    [ $LOOPED = 0 ] || echo
    say_awake
    ! asked power || echo "The last part uses a 7.5 V power supply, which goes into each box in turn. Without one, type n and press Return: those steps are left out."
    if [ $LOOPED = 1 ]; then echo ">>> Connect the $([ ${#left[@]} = 1 ] && echo cable || echo "$(number ${#left[@]}) cables") above, then press Return."
    else echo ">>> Press Return to start."; fi
    if asked power; then echo "    (or type n and press Return if you don't have a power supply; together.setup)"
    else echo "    (press Return when you're ready; together.setup)"; fi
    read -r ans <&3 || ans=""
    case $ans in n | N) touch "$T/without.power" ;; esac
    # The one approval, kept alive until the last install; a run works in the background, so it's tried from there.
    if [ $INSTALL = 0 ]; then say "Nothing has to be installed: no approval is needed."
    else
        sudo -k
        sudo -v || { echo "not run: sudo is needed to install the drivers"; exit 2; }
        ( while kill -0 $$ 2>/dev/null; do sudo -n true 2>/dev/null; sleep 30; done ) < /dev/null &
        SUDO_PID=$!
        sudo -n true < /dev/null > /dev/null 2>&1 &
        wait $! || { echo "not run: the approval doesn't reach a run in the background"; exit 2; }
    fi
    # What the person types from here: key holds the last line.
    ( while IFS= read -r l; do echo "$l" > "$T/key.new"; mv "$T/key.new" "$T/key"; done ) <&3 &
    KEYS_PID=$!

    while :; do
        read_asks; read_output; check_runs; read_people; read_once
        if [ "$ALONE" = -1 ]; then
            next_alone
            # While a box is alone, or waits to be, no other starts.
            [ -e "$T/hold" ] || { next_turn; next_meet; }
        fi
        show_waiting
        going=0; for i in $ALL; do live "$i" && going=1; done
        [ $going = 1 ] || break
        sleep 0.2
    done
    read_output
fi

# The flashers' tests on stand-ins, which run only with no Rane device on USB (tools/firmware/rane-attached.sh).
FLASH=()
if asked flash && [ "$SOMEONE" != no ]; then
    if [ -n "$(rane_products)" ]; then
        who=(); for i in $ALL; do on_usb "$i" && who+=("$i"); done
        echo; prompt "" "Unplug ${who[0]+$(the_list "${who[@]}")}: the last tests need no Rane box on USB." "$NEXT_WAIT" usb.none
        t0=$SECONDS; while [ -n "$(rane_products)" ] && [ $((SECONDS - t0)) -lt "$NEXT_WAIT" ]; do sleep 1; done
    fi
    say "That's everything from you, thank you. The rest runs by itself."
    for i in $ALL; do
        for t in flashstandintest flashimagetest; do      # the ones this driver has
            grep -q "^$t:" "${ROOTS[$i]}/Makefile" 2>/dev/null || continue
            o="$T/${SLUGS[$i]}/$t.txt"
            if [ -n "$(rane_products)" ]; then FLASH+=("SKIP  ${DEVS[$i]}, make $t: a Rane device is still on USB")
            elif ran flash; mkdir -p "$T/${SLUGS[$i]}"; make -C "${ROOTS[$i]}" $t > "$o" 2>&1; then FLASH+=("PASS  ${DEVS[$i]}, make $t")
            else FLASH+=("FAIL  ${DEVS[$i]}, make $t: ${o#"$ROOT"/}"); fi
        done
    done
fi

# ---------------------------------------------------------------------------------------------------- the summary

bad=0; tested=0
[ $BOXES = 0 ] || for i in $ALL; do
    echo; echo "==== ${DEVS[$i]}"
    if grep -q '^== validate summary' "$T/${SLUGS[$i]}/out"; then sed -n '/^== validate summary/,$p' "$T/${SLUGS[$i]}/out" | sed 1d
    else echo "No summary: $(grep . "$T/${SLUGS[$i]}/out" | tail -1)"; fi
done
echo; echo "==== Together ($(list "${DEVS[@]}"))"
# Whether any box was tested: if none was (macOS refused the microphone, say), nothing failed, and each is "not run".
some=0; for i in $ALL; do [ "${STATUS[$i]}" = 2 ] || some=1; done
[ $BOXES = 0 ] || for i in $ALL; do
    v=$(verdict "${STATUS[$i]}")
    # A box given but not tested, where another was, is a failure too: the PASS at the end is for every box asked for.
    # A box's verdict is its run's own last line, which says what ran where not everything was asked for.
    ran_there "$T/${SLUGS[$i]}/told.ran"
    case $v in PASS) tested=1; v=$(tail -1 "$T/${SLUGS[$i]}/out") ;; FAIL) bad=1; tested=1 ;; *) bad=1; v="$([ $some = 0 ] || echo "FAIL, ")not run: $(grep . "$T/${SLUGS[$i]}/out" | tail -1 | sed 's/^not run: //')" ;; esac
    [ "${STUCK[$i]}" = 0 ] || v="FAIL, stopped: nothing happened for $STUCK_S s"
    echo "${DEVS[$i]}: $v"
done
for f in ${FLASH[@]+"${FLASH[@]}"}; do echo "$f"; case $f in SKIP*) undone flash ;; FAIL*) bad=1; tested=1 ;; PASS*) tested=1 ;; esac; done
[ -z "$(not_asked_for)" ] || echo "Not asked for: $(not_asked_for)"
echo "Folder: ${T#"$ROOT"/}, in this checkout"
[ $tested = 1 ] || { echo "not run"; exit 2; }
[ $bad = 0 ] && { echo "PASS$(narrowed PASS)"; exit 0; }
echo "FAIL$(narrowed FAIL)"; exit 1
