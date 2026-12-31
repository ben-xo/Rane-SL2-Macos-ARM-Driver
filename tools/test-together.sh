#!/bin/bash
# test-together.sh <checkout>... [-- <case>...]: tools/validate-together.sh's whole run, for this checkout's box and each
# other checkout's, on stand-ins, case by case: no box, no driver, no install, no sudo, coreaudiod and the Mac's sound
# left alone (make togethertest WITH="<checkout>..." [CASES="<case>..."]). The same in every Rane driver.
#
# Each case is one stand-in Mac with the boxes on it, each a copy of its checkout's scripts (validate-together.sh,
# validate.sh and hwtest.sh themselves, with only the system log's path and Serato DJ Pro's folders pointed at the
# stand-in Mac's, and device.sh's DRIVER_PATH at its installed driver) and the stand-in box tools/standin-box.sh makes from that checkout: its facts, its
# status tool in its own form, its driver. The Mac's commands that could reach a box, an install, sudo, coreaudiod or
# Serato DJ Pro are stand-ins on PATH: make, installer, pkgutil, sudo, killall, open, say, system_profiler, ioreg,
# pmset, pgrep, ps, arch, mdfind, ditto, lipo, otool, git, sync, and the log. The scripts keep their own pace; a step
# at the boxes waits 60 s for the first, 30 s for the rest. A stand-in person does what each prompt's step ID says,
# with what it types not echoed, as at a password prompt, so it can't land inside a prompt's lines. Everything that happens
# goes in the Mac's events: streams, installs, loaded tests, builds, sleeps, Serato sessions, approvals, coreaudiod's
# restarts, and anything that mustn't happen (a VIOLATION: a stream cut by a restart, sudo without approval, the
# flasher's check with a box on USB).
#
# Each case is judged on: each box's verdict and the run's exit status; the run's own last lines (what it says it left
# out, or did only in part); what it asked for, and how often it called the person; and the events: no stream at the
# same time as an install, installs one at a time, a loaded test with no other box streaming and no build, a sleep with
# nothing streaming, one approval and sudo dropped at the end (or none, and no install, where nothing is installed),
# Serato DJ Pro with only its box on USB, and no VIOLATION; and in validate-together's own decisions, each turn given to
# one box at a time. A case that needs a box with a power supply step, or every box with a Serato DJ Pro step, is left
# out where there's none: a SKIP line saying why.
# Prints PASS or FAIL for each check, SKIP for each case left out, then "test-together: PASS" or "FAIL", with the counts
# ("<n> PASS, <m> FAIL, <k> SKIP"). Each case's run is kept in
# build/togethertest-<date>-<time>/<case>/. Exit 0 or 1. It takes about 20 minutes, up to five cases side by side.
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
ROOTS=("$ROOT"); ONLY=""
while [ $# -gt 0 ]; do
    case $1 in --) shift; ONLY="$*"; break ;; *) r=$(cd "$1" 2>/dev/null && pwd) || { echo "test-together: no folder $1"; exit 1; }; ROOTS+=("$r") ;; esac
    shift
done
N=${#ROOTS[@]}
[ "$N" -ge 2 ] || { echo "test-together: give another checkout or more (make togethertest WITH=\"<checkout>...\")"; exit 1; }
D=$(mktemp -d "${TMPDIR:-/tmp}/togethertest.XXXXXX") || exit 1
trap 'kill $(jobs -p) 2>/dev/null; wait 2>/dev/null; rm -rf "$D"' EXIT
KEEP="$ROOT/build/togethertest-$(date +%Y%m%d-%H%M%S)"
mkdir -p "$KEEP"
ok() { if [ "$1" = 0 ]; then echo "PASS  $2"; else echo "FAIL  $2${3:+: $3}"; fi; }
# shellcheck source=standin-box.sh
. "$ROOT/tools/standin-box.sh"

# ---------------------------------------------------------------------------------------------------- the boxes
# Each checkout's box: its library (box_lib), and its slug, device, and package's file and receipt, for the stand-ins
# that are told a package; POWER: some box has a power supply step; SERATO: every box has a Serato DJ Pro step.
SLUGS=(); DEVS=(); POWER=no; SERATO=yes
for i in $(seq 0 $((N - 1))); do
    r=${ROOTS[$i]}
    box_lib "$r" "$D/lib-$i.sh" || exit 1
    # shellcheck source=/dev/null disable=SC2153  # the library just made; DEV: set by the checkout's facts.sh
    f=$(. "$r/tools/device.sh"; . "$r/tools/facts.sh"; printf '%s|%s|%s|%s|' "$SLUG" "$DEV" "$PKG_FILE" "$PKG_ID"; . "$D/lib-$i.sh"; printf '%s|%s' "$REPORTS_POWER" "$V_SERATO")
    IFS='|' read -r slug dev pkg pid power serato <<< "$f"
    [ "$power" != yes ] || POWER=yes; [ "$serato" != none ] || SERATO=no
    SLUGS+=("$slug"); DEVS+=("$dev"); printf '%s %s %s\n' "$pkg" "$pid" "$slug" >> "$D/packages"
done

# ---------------------------------------------------------------------------------------------------- the Mac
# mac_new <dir>: the stand-in Mac, in <dir>/mac, with no box on it yet.
mac_new() {
    local M=$1/mac B=$1/mac/bin
    mkdir -p "$B" "$M/lib" "$M/tmp" "$M/home/Desktop" "$M/Apps/Serato DJ Pro 2.5.5.app/Contents"
    echo 500 > "$M/caud"; : > "$M/events"; : > "$M/boxes"; cp "$D/packages" "$M/packages"
    cat > "$M/Apps/Serato DJ Pro 2.5.5.app/Contents/Info.plist" <<P
<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>CFBundleIdentifier</key><string>com.serato.seratodj</string><key>CFBundleShortVersionString</key><string>2.5.5</string></dict></plist>
P
    # The Mac's own helpers, which the Mac's stand-ins source: its events, and a restart of coreaudiod (every stream on
    # it cut; each box's driver gone a moment, then back with a new host process, logging what it is).
    # shellcheck disable=SC2016  # the helpers' own script, not expanded here
    printf 'M=%q\n%s\n' "$M" '
ev() { printf "%s %s\n" "$(perl -MTime::HiRes=time -e "printf q(%.2f), time")" "$*" >> "$M/events"; }
box_of() { local s; for s in $(cat "$M/boxes"); do [ "$s" = "$1" ] && echo "$M/box/$s" && return 0; done; return 1; }
restart_caud() {
    local s S
    ev - at coreaudiod-restart; echo $(( $(cat "$M/caud") + 1 )) > "$M/caud"
    for s in $(cat "$M/boxes"); do
        S=$M/box/$s; echo $(( $(cat "$S/host") + 10 )) > "$S/host"
        [ "$(cat "$S/usb")" = 1 ] || continue
        touch "$S/down"
        ( . "$S/lib.sh"; drv_log "$DRIVER $(cat "$S/version") ($(cat "$S/build")) AudioServerPlugIn Initialized" )
        ( /bin/sleep 1; rm -f "$S/down" ) > /dev/null 2>&1 &
    done
}' > "$M/mac.sh"
    sa() { printf '#!/bin/bash\n. %q\n%s\n' "$M/mac.sh" "$2" > "$1"; chmod +x "$1"; }
    # shellcheck disable=SC2016  # the stand-ins' own scripts, from here to the end of mac_new: not expanded here
    {
    sa "$B/sync" 'exit 0'
    sa "$B/git" 'case "$*" in *rev-parse*) echo abc1234 ;; esac; exit 0'
    sa "$B/ioreg" 'printf "+-o Root  <class IORegistryEntry, id 0x100000100>\n  +-o AppleT8142USBXHCI@00000000  <class AppleT8142USBXHCI, id 0x1000004bb>\n"
for s in $(cat "$M/boxes"); do (
    S=$M/box/$s; . "$S/lib.sh"; [ "$(cat "$S/usb")" = 1 ] || exit 0
    printf "  | +-o %s@1\n  |   \"idVendor\" = %s\n  |   \"idProduct\" = %s\n  |   \"bcdDevice\" = %s\n  |   \"USB Product Name\" = \"Rane\"\n" \
        "$s" "$USB_VID" "$USB_PID" "$([ "$USB_FIRMWARE" = name ] && echo 0 || echo 256)" ); done
exit 0'
    sa "$B/pmset" 'case "$*" in "-g log") cat "$M/pmlog" 2>/dev/null ;; esac; exit 0'
    sa "$B/pgrep" 'case "$*" in "-x coreaudiod") cat "$M/caud" ;; "-x Serato DJ Pro") [ -e "$M/serato" ] && echo 777 ;; *) exec /usr/bin/pgrep "$@" ;; esac'
    sa "$B/ps" 'case "$*" in *"comm= -p 777") echo "$M/Apps/Serato DJ Pro 2.5.5.app/Contents/MacOS/Serato DJ Pro" ;; *lstart=*) date -v-1H "+%a %b %d %T %Y" ;; *) exec /bin/ps "$@" ;; esac'
    sa "$B/arch" '[ "$1" = -x86_64 ] && shift; exec "$@"'
    sa "$B/mdfind" 'echo "$M/Apps/Serato DJ Pro 2.5.5.app"'
    sa "$B/killall" 'ev - at killall "$*"; case "$*" in *coreaudiod) restart_caud ;; esac; exit 0'
    # sudo: -v is the approval (STANDIN_NO_SUDO=1: refused); anything run without one is a VIOLATION.
    sa "$B/sudo" 'case ${1:-} in
    -k) rm -f "$M/sudo"; ev - at sudo-k ;;
    -v) ev - at APPROVAL; [ "${STANDIN_NO_SUDO:-}" = 1 ] && exit 1; touch "$M/sudo" ;;
    -n) shift; [ -e "$M/sudo" ] || exit 1; exec "$@" ;;
    *) [ -e "$M/sudo" ] || ev - at VIOLATION "sudo without approval: $*"; exec "$@" ;;
esac; exit 0'
    # installer: the package's driver installed (as release) and coreaudiod restarted. STANDIN_HANG=<slug>: that box's
    # install doesn't end until it's stopped (its end logged then).
    sa "$B/installer" 'read -r _ _ s <<< "$(grep "^$(basename "$2") " "$M/packages")"; S=$M/box/$s
[ -n "$s" ] || { ev - at VIOLATION "installer given $2, no package of a box"; exit 1; }
ev "$s" begin install package
[ "${STANDIN_HANG:-}" = "$s" ] && { touch "$M/happened"; trap "ev \"\$s\" end install package; exit 1" TERM INT HUP; /bin/sleep 4000 & wait $!; }
d=$(. "$S/lib.sh"; echo "$DRIVER")
echo release > "$S/build"; cat "$S/checkout-version" > "$S/version"; echo release > "$M/lib/$d.driver/Contents/MacOS/$d"
/bin/sleep 0.5; restart_caud; ev "$s" end install package; echo "installer: The upgrade was successful."'
    sa "$B/pkgutil" 'case $1 in
    --pkg-info) read -r _ _ s <<< "$(awk -v id="$2" "\$2 == id" "$M/packages")"; echo "version: $(cat "$M/box/$s/version")" ;;
    --expand-full) read -r _ _ s <<< "$(grep "^$(basename "$2") " "$M/packages")"; d=$(. "$M/box/$s/lib.sh"; echo "$DRIVER")
        mkdir -p "$3/a.pkg/Payload$M/lib/$d.driver/Contents/MacOS"; echo release > "$3/a.pkg/Payload$M/lib/$d.driver/Contents/MacOS/$d" ;;
esac; exit 0'
    sa "$B/lipo" 'echo arm64'
    # macOS's answer for the microphone (STANDIN_MIC: 0 undecided, 2 refused, 3 allowed), one for the whole Mac.
    sa "$B/osascript" 'cat "$M/mic" 2>/dev/null || echo "${STANDIN_MIC:-3}"'
    sa "$B/otool" 'for a; do f=$a; done; echo "      cmd LC_UUID"; echo " cmdsize 24"; echo "    uuid $(md5 -q "$f")"'
    sa "$B/open" 'ev - at open "$*"; exit 0'
    sa "$B/ditto" 'for a; do f=$a; done; t=$(cat "$PWD/.ziptop"); mkdir -p "$f/$t"; touch "$f/$t/Test-Kit.command"'
    # The Mac's sound: its own speakers, or with STANDIN_SOUND=rane-only the first box, and no speakers.
    sa "$B/system_profiler" 'd() { printf "        %s:\n\n" "$1"; [ -z "$3" ] || printf "          Default Output Device: Yes\n"; printf "          Output Channels: 2\n          Transport: %s\n\n" "$2"; }
first=$(. "$M/box/$(head -1 "$M/boxes")/lib.sh"; echo "$DEV")
printf "Audio:\n\n    Devices:\n\n"
if [ "${STANDIN_SOUND:-}" = rane-only ]; then d "$first" USB y; else d "$first" USB ""; d "MacBook Pro Speakers" Built-in y; fi'
    sa "$B/say" 'ev - at say "$*"'
    # make: in a box's copy (by its .slug): install builds it and installs it under sudo (STANDIN_INSTALL_FAILS=<slug>:
    # that box's fails; STANDIN_CRASH=<slug>: its validate dies holding its install turn); package builds the package
    # and the zip (STANDIN_NOZIP=<slug>: no zip); the flashers' stand-in tests check no Rane box is on USB; the rest
    # take a moment.
    sa "$B/make" '[ "${1:-}" = -C ] && { cd "$2" || exit 2; shift 2; }
s=$(cat .slug); S=$M/box/$s; d=$(. "$S/lib.sh"; echo "$DRIVER")
ev "$s" begin make "$*"; rc=0
case "$*" in
    install*) b=release; case "$*" in *DEBUG=1*) b=debug ;; esac
        if [ "${STANDIN_INSTALL_FAILS:-}" = "$s" ]; then touch "$M/happened"; echo "make: *** [install] Error 1"; rc=2
        elif [ "${STANDIN_CRASH:-}" = "$s" ]; then touch "$M/happened"
            # validate.sh itself: the furthest ancestor running it (its subshells and pipelines carry its arguments too).
            v=$PPID top=""; while [ "$v" -gt 1 ]; do ps -o args= -p "$v" | grep -q "tools/validate\.sh" && top=$v; v=$(ps -o ppid= -p "$v" | tr -d " "); done
            [ -n "$top" ] && kill -9 "$top"; rc=2
        else [ -e "$M/sudo" ] || ev - at VIOLATION "make install without approval"
            ev "$s" begin install debug; echo "$b" > "$d"; cp "$d" "$M/lib/$d.driver/Contents/MacOS/$d"; echo "$b" > "$S/build"; /bin/sleep 0.3; restart_caud; ev "$s" end install debug; echo installed; fi ;;
    package*) /bin/sleep 0.5; mkdir -p build; ( . tools/device.sh; echo pkg > "build/$PKG_FILE"; [ "${STANDIN_NOZIP:-}" = "$s" ] && { touch "$M/happened"; exit 0; }; echo zip > "build/$ZIP_FILE" )
        echo "check-package: PASS" ;;
    flash*test) for x in $(cat "$M/boxes"); do [ "$(cat "$M/box/$x/usb")" = 0 ] || ev "$s" at VIOLATION "$1 with $x on USB"; done; echo "$1: PASS" ;;
    *) /bin/sleep 0.2 ;;
esac
ev "$s" end make "$*"; exit $rc'
    # The system log: a box's driver lines, by its subsystem, streamed or shown from a time.
    sa "$B/log" 'S=""; for s in $(cat "$M/boxes"); do (. "$M/box/$s/lib.sh"; case "$*" in *"\"$SUBSYS\""*) exit 0 ;; esac; exit 1) && S=$M/box/$s; done
[ -n "$S" ] || exit 0
case $1 in stream) echo "Filtering the log data using \"subsystem\""; exec /usr/bin/tail -n 0 -F "$S/log" ;; show) awk -v t="$3" "substr(\$0, 1, 19) >= t" "$S/log" ;; esac; exit 0'
    }
}

# mac_box <dir> <index>: box <index> on the Mac, its checkout's copy in <dir>/<slug>, its state in <dir>/mac/box/<slug>.
mac_box() {
    local O=$1 i=$2 M=$1/mac s=${SLUGS[$2]} r=${ROOTS[$2]} R S f
    R=$O/$s; S=$M/box/$s
    mkdir -p "$R/tools/firmware" "$R/tools/latency" "$S"
    echo "$s" >> "$M/boxes"; echo "$s" > "$R/.slug"
    # Its library: the box's, then what the Mac adds: its events, a stream cut by a coreaudiod restart, the driver
    # gone while coreaudiod restarts, and the build installed.
    # shellcheck disable=SC2016  # the library's own lines, not expanded here
    { cat "$D/lib-$i.sh"; printf '. %q\n%s\n' "$M/mac.sh" '
box_ev() { ev "$SLUG" "$@"; [ "$1 $2" != "begin stream" ] || cat "$M/caud" > "$S/caud0"; }
drv_alive() { [ "$(cat "$M/caud")" = "$(cat "$S/caud0")" ] || { ev "$SLUG" at VIOLATION "a stream cut by a coreaudiod restart"; return 1; }; }
drv_debug() { [ "$(cat "$S/build")" = debug ]; }
drv_down() { [ -e "$S/down" ]; }'; } > "$S/lib.sh"
    # shellcheck source=/dev/null  # the library just made
    ( . "$S/lib.sh"; box_state "$S"; box_tools "$R" "$S" "$S/lib.sh"
      # The driver's host process, which a coreaudiod restart changes; and devlist, the Mac's Rane audio devices.
      # shellcheck disable=SC2016  # the stand-ins' own scripts
      { sa "$R/tools/latency/driver-host.sh" 'cat "$S/host"'
        sa "$R/tools/latency/bin/devlist" 'for x in $(cat "$M/boxes"); do (. "$M/box/$x/lib.sh"; printf "com.rane.%s:1\t%s\n" "$x" "$DEV"); done'; }
      # STANDIN_GLITCH=<slug>: that box's first 30 s glitch test finds a glitch.
      # shellcheck disable=SC2016  # the stand-in's own script
      [ "${STANDIN_GLITCH:-}" != "$s" ] || sa "$R/tools/latency/bin/sinetest" 'played; drv_stream 1 "sinetest ${4:-}"
if [ "${4:-}" = 30 ] && [ ! -e "$S/glitched" ]; then touch "$S/glitched" "$M/happened"; echo "FOUND: 1 glitch, at 12.345 s"; echo "RESULT: 1 glitches, 0 level drops"
else echo "RESULT: 0 glitches, 0 level drops"; fi'
      # The installed driver, a release build of the checkout's version.
      mkdir -p "$M/lib/$DRIVER_BUNDLE/Contents/MacOS" "$M/lib/${DRIVER_BUNDLE%.driver}.firmware"
      echo release > "$M/lib/$DRIVER_BUNDLE/Contents/MacOS/$DRIVER" )
    # STANDIN_ABSENT=<slug>: that box is never on USB.
    [ "${STANDIN_ABSENT:-}" != "$s" ] || { echo 0 > "$S/usb"; touch "$S/dead"; }
    echo 4242 > "$S/host"; echo release > "$S/build"; cat "$r/VERSION" > "$S/checkout-version"; cat "$r/VERSION" > "$S/version"
    # The scripts, the checkout's own: the system log's path the stand-in's, the installed driver the Mac's, Serato's
    # folder the Mac's.
    for f in validate.sh hwtest.sh validate-together.sh latency/dptest.sh; do
        sed -e "s#/usr/bin/log#$M/bin/log#g" -e "s#^SERATO_DIRS=.*#SERATO_DIRS=(\"$M/Apps\")#" "$r/tools/$f" > "$R/tools/$f"; chmod +x "$R/tools/$f"
    done
    sed "s#^DRIVER_PATH=[^ ]*#DRIVER_PATH=$M/lib/\$DRIVER_BUNDLE#" "$r/tools/device.sh" > "$R/tools/device.sh"
    # Each change made, so no copy reads the real system's.
    if ! grep -q "^DRIVER_PATH=$M/" "$R/tools/device.sh" || ! grep -q "^SERATO_DIRS=(\"$M/Apps\")" "$R/tools/validate.sh" ||
        grep -q /usr/bin/log "$R"/tools/*.sh "$R/tools/latency/dptest.sh"; then
        echo "test-together: $r's scripts don't take the stand-in Mac's paths"; return 1
    fi
    for f in facts.sh together.sh sections.sh mic.sh timings.sh stoplog.sh firmware/rane-attached.sh; do [ ! -f "$r/tools/$f" ] || cp "$r/tools/$f" "$R/tools/$f"; done
    cp "$r/VERSION" "$R/"; ( . "$R/tools/device.sh"; echo "$ZIP_TOP" > "$R/.ziptop" )
    # The Makefile's flashers' stand-in tests, the ones validate-together runs.
    grep -oE '^(flashstandintest|flashimagetest):' "$r/Makefile" > "$R/Makefile"
}

# ---------------------------------------------------------------------------------------------------- the person
# person <dir>: does what each prompt's step ID says, once it's printed. STANDIN_SKIP: IDs left; STANDIN_S: IDs answered
# by typing s; STANDIN_NOBODY=1: nobody comes; STANDIN_FLAT=1: the power reading never changes, so y is typed;
# STANDIN_SETUP_KEY: typed at the opening.
# shellcheck source=/dev/null disable=SC2030,SC2031  # the Mac's helpers and each box's library, made by the case; each
# box's subshell sets S for its own library
person() {
    local O=$1 M=$1/mac done=" " id s S x line only BX=()
    while read -r x; do BX+=("$x"); done < "$M/boxes"
    while [ ! -e "$O/over" ]; do
        while IFS= read -r line; do
            id=${line##*; }; id=${id%)}
            case $done in *" $id "*) continue ;; esac
            done="$done$id "
            [ "${STANDIN_NOBODY:-}" = 1 ] && [ "$id" != together.setup ] && continue
            case " ${STANDIN_SKIP:-} " in *" $id "*) continue ;; esac
            case " ${STANDIN_S:-} " in *" $id "*) /bin/sleep 1; key s; continue ;; esac
            /bin/sleep 0.5
            s=${id%%.*}; S=$M/box/$s
            case $id in
                together.setup) key "${STANDIN_SETUP_KEY:-}" ;;
                phys.sleep) /bin/sleep 1; ( . "$M/mac.sh"; ev - begin sleep ); /bin/sleep 0.3
                    echo "$(date '+%Y-%m-%d %H:%M:%S') +0000 Sleep               	Entering Sleep" >> "$M/pmlog"; /bin/sleep 0.5
                    echo "$(date '+%Y-%m-%d %H:%M:%S') +0000 Wake                	Wake from Deep Idle" >> "$M/pmlog"
                    ( . "$M/mac.sh"; ev - end sleep )
                    for x in "${BX[@]}"; do ( S=$M/box/$x; . "$S/lib.sh"; [ -z "$H_LOG_WOKE" ] || drv_log "$H_LOG_WOKE: the box answered, its routing as before" ); done ;;
                phys.replug.idle.*) for x in "${BX[@]}"; do [ -e "$M/box/$x/dead" ] || ( S=$M/box/$x; . "$S/lib.sh"; box_step "$id" ); /bin/sleep 0.4; done ;;
                # The box named in the prompt, the line above the step ID's.
                usb.only.*) only=$(grep -E '^>>> .* only (the )?.* on USB now' "$O/raw.txt" | tail -1 | sed -nE 's/.* only (the )?(.*) on USB now.*/\2/p')
                    for x in "${BX[@]}"; do [ -e "$M/box/$x/dead" ] || ( S=$M/box/$x; . "$S/lib.sh"
                        if [ "$DEV" = "$only" ]; then [ "$(cat "$S/usb")" = 1 ] || drv_plug; else [ "$(cat "$S/usb")" = 0 ] || drv_unplug; fi ); done ;;
                usb.none) for x in "${BX[@]}"; do ( S=$M/box/$x; . "$S/lib.sh"; [ "$(cat "$S/usb")" = 0 ] || drv_unplug ); done ;;
                *.setup.microphone) echo "${STANDIN_MIC_THEN:-3}" > "$M/mic" ;;
                *.client.serato) touch "$M/serato"
                    ( . "$M/mac.sh"; ev - begin serato "$(for x in "${BX[@]}"; do [ "$(cat "$M/box/$x/usb")" = 1 ] && printf '%s ' "$x"; done)" )
                    /bin/sleep 2; ( . "$S/lib.sh"; drv_stream 2 serato ); /bin/sleep 1; rm -f "$M/serato"; ( . "$M/mac.sh"; ev - end serato ) ;;
                *.kit.finish) touch "$M/home/Desktop/rane-$s-results-x.zip" ;;
                *.power.plug) if [ "${STANDIN_FLAT:-}" = 1 ]; then /bin/sleep 2; key y; else echo yes > "$S/power"; fi ;;
                *.power.unplug) if [ "${STANDIN_FLAT:-}" = 1 ]; then /bin/sleep 2; key y; else echo no > "$S/power"; fi ;;
                *.*) [ -e "$S/dead" ] || ( . "$S/lib.sh"; std_step "${id#*.}" || box_step "${id#*.}" ) ;;
            esac
        done < <(grep -hE '^    \(.*; [a-z0-9.]+\)$' "$O/raw.txt" 2>/dev/null |
                 awk '/usb\.only/ { n++; last = $0; next } { print } END { if (n) { sub(/usb\.only/, "usb.only." n, last); print last } }')
        /bin/sleep 0.2
    done
}

# together <case> [validate-together argument...]: the run, the person at the boxes; its output in $O/raw.txt, the
# Mac's events in $O/mac/events, its exit status last in raw.txt; a case's settings in the environment. A run still
# going after 30 minutes is stopped (exit 124).
together() {
    local c=$1 O=$D/$1 i p run w e envs=() boxes=(); shift
    mkdir -p "$O"; mac_new "$O"
    for i in $(seq 0 $((N - 1))); do mac_box "$O" "$i" || { echo "exit 1" > "$O/raw.txt"; return 1; }; boxes+=("$O/${SLUGS[$i]}"); done
    mkfifo "$O/keys"; exec 7<>"$O/keys"
    : > "$O/raw.txt"
    person "$O" & p=$!
    while IFS= read -r e; do envs+=("$e"); done < <(env | grep '^STANDIN_')
    ( cd "${boxes[0]}" && exec env -i HOME="$O/mac/home" PATH="$O/mac/bin:/usr/bin:/bin:/usr/sbin:/sbin" TMPDIR="$O/mac/tmp/" \
        LANG=en_US.UTF-8 HWTEST_GATE_WAIT=60 HWTEST_WAIT=30 RANE_MIC_WAIT=20 TOGETHER_STUCK="${STANDIN_STUCK:-600}" TOGETHER_BACK_WAIT=5 ${envs[@]+"${envs[@]}"} \
        python3 -c "$PTYRUN" "$O/keys" /bin/bash tools/validate-together.sh "${boxes[@]}" "$@" ) > "$O/raw.txt" 2>&1 < /dev/null & run=$!
    ( /bin/sleep 1800; touch "$O/timedout"; kill -TERM "$run" ) > /dev/null 2>&1 & w=$!
    wait "$run"; e=$?; [ ! -e "$O/timedout" ] || e=124; echo "exit $e" >> "$O/raw.txt"; touch "$O/over"; exec 7>&-
    kill "$w" 2>/dev/null; wait "$w" 2>/dev/null
    kill $p 2>/dev/null; wait $p 2>/dev/null
    cp -R "$O" "$KEEP/$c" 2>/dev/null
}
key() { echo "${1:-}" >&7; }
# The run in a terminal of its own (validate-together reads its keys from one), what the person types written there.
PTYRUN='
import os,pty,select,signal,sys
pid,fd=pty.fork()
if pid==0:
    signal.signal(signal.SIGINT,signal.SIG_DFL)
    import termios
    a=termios.tcgetattr(0); a[3]&=~termios.ECHO; termios.tcsetattr(0,termios.TCSANOW,a)
    os.execvp(sys.argv[2],sys.argv[2:])
k=os.open(sys.argv[1],os.O_RDWR|os.O_NONBLOCK)
while True:
    r,_,_=select.select([fd,k],[],[],1)
    if k in r: os.write(fd,os.read(k,1024))
    if fd in r:
        try: b=os.read(fd,65536)
        except OSError: b=b""
        if not b: break
        os.write(1,b.replace(b"\r",b""))
_,st=os.waitpid(pid,0)
sys.exit(os.WEXITSTATUS(st) if os.WIFEXITED(st) else 128+os.WTERMSIG(st))'

# ---------------------------------------------------------------------------------------------------- the judging
# judge <dir>: from the Mac's events, nothing at the same time that mustn't be; one line a check.
JUDGE='
import sys,glob,re
ev=[]
for l in open(sys.argv[1]+"/mac/events"):
    p=(l.rstrip("\n").split(" ",3)+["",""])[:4]
    try: ev.append((float(p[0]),p[1],p[2],p[3]))
    except ValueError: pass
def say(c,m): print(("PASS  " if c else "FAIL  ")+m)
def spans(pred):
    open_={}; out=[]
    for t,b,k,w in ev:
        if not pred(b,w): continue
        if k=="begin": open_.setdefault((b,w),[]).append(t)
        elif k=="end" and open_.get((b,w)): out.append((open_[(b,w)].pop(0),t,b,w))
    end=ev[-1][0] if ev else 0
    for (b,w),ts in open_.items(): out+=[(t,end,b,w+" (no end)") for t in ts]
    return sorted(out)
streams=spans(lambda b,w:w.startswith("stream")); inst=spans(lambda b,w:w.startswith("install "))
mem=spans(lambda b,w:w=="memload"); slp=spans(lambda b,w:w=="sleep"); builds=spans(lambda b,w:w.startswith("make ") and "install" not in w)
def over(A,B,other=False): return [(a,b) for a in A for b in B if a is not b and a[0]<b[1] and b[0]<a[1] and (not other or a[2]!=b[2])]
def ex(x): return (": "+"; ".join(f"{a[2]} {a[3]} with {b[2]} {b[3]}" for a,b in x[:3])) if x else ""
v=[e for e in ev if e[2]=="at" and e[3].startswith("VIOLATION")]
say(not v,"no VIOLATION"+("" if not v else ": "+"; ".join(e[1]+" "+e[3] for e in v[:3])))
x=over(streams,inst); say(not x,f"{len(streams)} streams, {len(inst)} installs: none at the same time"+ex(x))
x=over(inst,inst); say(not x,"installs one at a time"+ex(x))
x=over(mem,streams,True); say(not x,f"{len(mem)} loaded tests, no other box streaming"+ex(x))
x=over(mem,builds,True); say(not x,"loaded tests with no build under way"+ex(x))
x=over(slp,streams); say(not x,f"{len(slp)} sleeps with nothing streaming"+ex(x))
# validate-together'"'"'s own decisions, in their order: a turn goes to one box at a time, held until its turn_done or
# the end of its run (ended, or stopped by validate-together).
held=None; bad=[]; turns=0; logs=glob.glob(sys.argv[1]+"/*/build/together-*/decisions.txt")
for d in logs:
    for l in open(d):
        m=re.match(r"\S+\s+(.+?): (turn \S+|turn_done -): go$",l) or re.match(r"\S+\s+(.+?): (ended), exit",l) or re.match(r"\S+\s+(.+?): (stopped)$",l)
        if not m: continue
        b,k=m[1],m[2]
        if k.startswith("turn ") and k!="turn_done -":
            turns+=1
            if held and held!=b: bad.append(b+" "+k+" while "+held+" held one")
            held=b
        elif held==b: held=None
say(len(logs)==1 and not bad,f"{turns} turns, one box at a time"+("" if len(logs)==1 else f": {len(logs)} decisions logs, wanted 1")+("" if not bad else ": "+"; ".join(bad[:3])))
for t,b,k,w in ev:
    if k=="begin" and w.startswith("serato"):
        on=w.split()[1:]; say(len(on)==1,"Serato DJ Pro with only its box on USB"+("" if len(on)==1 else ": "+(" ".join(on) or "none")))
a=[w for *_,w in ev if w in("APPROVAL","sudo-k")]; n=a.count("APPROVAL")
if sys.argv[2]=="1":
    say(n==1,f"{n} approvals, wanted 1")
    say(a[-1:]==["sudo-k"],"sudo dropped at the end")
elif sys.argv[2]=="0":
    say(n==0 and not inst,f"{n} approvals and {len(inst)} installs, wanted none")'
# The checks of a case's run, after together: verdicts <P|F per box, in order> <exit status>; last <the run's verdict
# line>; called <times said out loud>; has <text in the run's output>; no_event <text in an event>; judged [1: one
# approval, dropped at the end (the default); 0: none, and no install; -: either].
verdicts() {
    local got
    got=$(sed -n '/^==== Together/,$p' "$O/raw.txt" | sed -nE 's/^[^:]+: (PASS|FAIL).*/\1/p' | cut -c1 | tr -d '\n')
    got="${got:--} $(tail -1 "$O/raw.txt" | sed 's/^exit //')"
    [ "$got" = "$1 $2" ]; ok $? "$CASE: each box's verdict and the exit status, $1 $2" "got $got"
}
last() { local v; v=$(tail -2 "$O/raw.txt" | head -1); [ "$v" = "$1" ]; ok $? "$CASE: the run says \"$1\"" "it says \"$v\""; }
called() { local n; n=$(grep -c ' at say Rane tests: ' "$O/mac/events"); [ "$n" = "$1" ]; ok $? "$CASE: the person called out loud $1 times" "$n times"; }
has() { grep -qF -- "$1" "$O/raw.txt"; ok $? "$CASE: says \"$1\""; }
no_event() { ! grep -qF -- "$1" "$O/mac/events"; ok $? "$CASE: no \"$1\" in its events"; }
happened() { [ -e "$O/mac/happened" ]; ok $? "$CASE: its fault happened"; }
judged() { python3 -c "$JUDGE" "$O" "${1:-1}" | sed -E "s/^(PASS|FAIL)  /\1  $CASE: /"; }
# P for every box, but F for the one at <index>.
all_p() { local i v=""; for i in $(seq 0 $((N - 1))); do if [ "$i" = "${1:-x}" ]; then v="${v}F"; else v="${v}P"; fi; done; echo "$v"; }

# ---------------------------------------------------------------------------------------------------- the cases
# Each case is a function c_<name>, its name's - as _; up to five run at once.
CASES=(); case_() { CASES+=("$1"); }
FIRST=${SLUGS[0]}; SECOND=${SLUGS[1]}; LAST=${SLUGS[$((N - 1))]}
# all: every box, every section, the person doing every step: PASS on every box.
case_ all; c_all() { together all; verdicts "$(all_p)" 0; last PASS; called 2; judged; }
# nobody: nobody comes to the boxes: the steps there are left out, said so, and nothing more is asked.
case_ nobody; c_nobody() { STANDIN_NOBODY=1 together nobody; verdicts "$(all_p)" 0; has "weren't done (not a full validation)"; called 1; judged; }
# nophys: no steps at the boxes: nobody is called.
case_ nophys; c_nophys() { together nophys --no-physical; verdicts "$(all_p)" 0; has "PASS, all but"; called 0; judged; }
# fails: the second box's 30 s glitch test fails once: that box FAIL, the others PASS.
case_ fails; c_fails() { STANDIN_GLITCH=$SECOND together fails; verdicts "$(all_p 1)" 1; happened; judged; }
# install: the first box's debug install fails: that box FAIL, the others go on.
case_ install; c_install() { STANDIN_INSTALL_FAILS=$FIRST together install; verdicts "$(all_p 0)" 1; happened; judged; }
# crash: the second box's validate dies holding the install turn: the others go on.
case_ crash; c_crash() { STANDIN_CRASH=$SECOND together crash; verdicts "$(all_p 1)" 1; happened; judged; }
# hang: the last box's package install never ends: its run is stopped for nothing happening (180 s here, three times
# the longest quiet step, hwtest's 1000 status reads, for every box), the install with it, and the others end.
case_ hang; c_hang() { STANDIN_HANG=$LAST STANDIN_STUCK=180 together hang; verdicts "$(all_p $((N - 1)))" 1; happened; has "nothing happened for 180 s"; judged; }
# absent: the last box isn't on USB at all: it isn't tested, the others are.
case_ absent; c_absent() { STANDIN_ABSENT=$LAST together absent; verdicts "$(all_p $((N - 1)))" 1; has "isn't tested"; judged; }
# skiplast: someone skips the second box's turn at the last steps: PASS, saying what was done only in part.
case_ skiplast; c_skiplast() { STANDIN_S=usb.only.2 together skiplast; verdicts "$(all_p)" 0; has "only in part (not a full validation)"; judged; }
# flatpower: a power reading that never changes, the person typing y: PASS, saying the reading stayed.
case_ flatpower; c_flatpower() { STANDIN_FLAT=1 together flatpower; verdicts "$(all_p)" 0; has "supply plugged in, the reading stayed"; judged; }
# nopower: no power supply, said at the start: the power step left out, never a plain PASS.
case_ nopower; c_nopower() { STANDIN_SETUP_KEY=n together nopower; verdicts "$(all_p)" 0; last "PASS, but power wasn't done (not a full validation)"; judged; }
# rane-only: the Mac's sound goes to a box, and it has no speakers: nothing said out loud.
case_ rane-only; c_rane_only() { STANDIN_SOUND=rane-only together rane-only; verdicts "$(all_p)" 0; called 0; has "Not said out loud"; judged; }
# only-serato: one section: only it runs, and nothing is installed.
case_ only-serato; c_only_serato() { together only-serato --only-serato; verdicts "$(all_p)" 0; last "PASS, only serato (not a full validation)"; judged 0; }
# no-audio: all but one section.
case_ no-audio; c_no_audio() { together no-audio --no-audio; verdicts "$(all_p)" 0; last "PASS, all but audio (not a full validation)"; no_event "begin stream sinetest 30"; judged; }
# ctrlc: stopped with ^C while the debug builds are tested: every run stopped, exit 130.
case_ ctrlc; c_ctrlc() {
    ( until grep -q '== Testing the debug builds' "$O/raw.txt" 2>/dev/null || [ -e "$O/over" ]; do /bin/sleep 0.3; done
      [ -e "$O/over" ] || { /bin/sleep 1; printf '\003' > "$O/keys"; } ) &
    together ctrlc; verdicts - 130; /bin/sleep 2
    ! pgrep -f "$O/" > /dev/null; ok $? "$CASE: every run stopped" "$(pgrep -fl "$O/" | head -3 | tr '\n' ' ')"
    judged -
}
# mic: macOS hasn't asked about the microphone yet: the first box's run asks once, for them all, and every test runs.
# micno: it was refused before: no run starts, and nothing is installed. micnever: nobody answers: the first run waits, the
# others don't.
case_ mic; c_mic() { STANDIN_MIC=0 together mic --no-physical; verdicts "$(all_p)" 0; asked_mic 1; judged; }
case_ micno; c_micno() { STANDIN_MIC=2 together micno --no-physical; verdicts - 2; asked_mic 0; has "Turn on Terminal in System Settings"; judged -; no_event "install"; no_event "begin stream"; }
case_ micnever; c_micnever() { STANDIN_MIC=0 STANDIN_SKIP="$(for s in "${SLUGS[@]}"; do printf '%s.setup.microphone ' "$s"; done)" together micnever --no-physical; verdicts - 2; asked_mic 1; judged -; no_event "begin stream"; }
asked_mic() { local n; n=$(grep -c 'setup\.microphone)$' "$O/raw.txt"); [ "$n" = "$1" ]; ok $? "$CASE: the microphone's question announced $1 times" "$n times"; }
# noapproval: the approval is refused: nothing installed, "not run", exit 2.
case_ noapproval; c_noapproval() { STANDIN_NO_SUDO=1 together noapproval; verdicts - 2; has "not run: sudo is needed"; judged -; no_event "install"; }

want() { [ -z "$ONLY" ] || case " $ONLY " in *" $1 "*) ;; *) return 1 ;; esac; }
# Why a case can't run with these boxes, if it can't.
why_left() {
    case $1 in
        flatpower | nopower) [ $POWER = yes ] || echo "no box has a power supply step" ;;
        only-serato) [ $SERATO = yes ] || echo "not every box has a Serato DJ Pro step" ;;
    esac
}
for c in $ONLY; do printf '%s\n' "${CASES[@]}" | grep -qxF "$c" || echo "FAIL  $c: no such case" > "$D/$c.none"; done
for c in "${CASES[@]}"; do
    want "$c" || continue
    why=$(why_left "$c"); [ -z "$why" ] || { echo "SKIP  $c: $why" > "$D/$c.res"; continue; }
    while [ "$(jobs -rp | wc -l)" -ge 5 ]; do /bin/sleep 1; done
    ( CASE=$c O=$D/$c; "c_${c//-/_}" > "$D/$c.res" 2>&1 ) &
done
wait
for c in "${CASES[@]}"; do
    want "$c" || continue
    grep -q . "$D/$c.res" || echo "FAIL  $c: no check made" >> "$D/$c.res"
    stray=$(grep -vE '^(PASS|FAIL|SKIP)  ' "$D/$c.res" | sed "s/^/FAIL  $c: not a check: /")
    [ -z "$stray" ] || printf '%s\n' "$stray" >> "$D/$c.res"
    grep -E '^(PASS|FAIL|SKIP)  ' "$D/$c.res"
done
cat "$D"/*.none 2>/dev/null
all=$(cat "$D"/*.res "$D"/*.none 2>/dev/null)
n() { printf '%s\n' "$all" | grep -c "^$1  "; }
fails=$(n FAIL); counts="$(n PASS) PASS, $fails FAIL$([ "$(n SKIP)" = 0 ] || echo ", $(n SKIP) SKIP")"
if [ "$fails" = 0 ]; then echo "test-together: PASS ($counts; runs in ${KEEP#"$ROOT"/})"; else echo "test-together: FAIL ($counts; runs in ${KEEP#"$ROOT"/})"; exit 1; fi
