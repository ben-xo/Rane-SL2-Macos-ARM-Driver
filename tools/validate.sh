#!/bin/bash
# validate.sh [--package <pkg>] [--only-<section>... | --no-<section>... | --no-physical] | --help — a whole
# validation pass of this checkout on the box, in one terminal window with one sudo prompt (docs/TEST-DESIGN.md, goal
# 1a), or the sections chosen (tools/sections.sh), whose PASS then says it isn't a full validation. Before running it:
# the box attached and the driver's package installed once. It stops early, saying why, if the box isn't attached.
#   0. A prologue: the setup (LOOP_CABLE and LOOP_AT below) and when the person is needed (after AT_BOX_AFTER_MIN min, for
#      AT_BOX_FOR_MIN, of RUN_MIN in all: minutes from a measured run, if any, rounded as docs/PHRASES.md
#      says), confirmed with Return, then the one sudo prompt. Once the tools are built, hwtest checks the
#      setup (hwtest.sh --check-setup): what the box reports of it, and the loop's gain while a tone plays
#      (no cable, or a preamp in the loop); anything wrong is said as an instruction and measured again
#      until it's right.
#   1. It captures the driver's log to disk with a periodic sync, from first to last.
#   2. The debug build: built and installed (checked against the build), then hwtest with the loopback (it
#      runs its rate-dependent tests at each of the box's rates itself), and the extra checks below.
#   3. The release package: built by make package unless --package names one, installed, and checked
#      (pkgutil's version, the driver's "(release)" log line, every installed file against the payload).
#      Then the round-trip latency, the setup checked again before it, and hwtest with the loopback and the steps at the box last, prompted inline.
#      The sections but debug test this package. Where debug isn't chosen, it is built first, and installed only if
#      what is installed differs: if not, no administrator approval is needed. A run that installs the debug build
#      always ends with the package installed.
#   4. A step with Serato DJ Pro 2.5.5, where the device has one (its copy found by bundle ID, whatever its name):
#      it opens by itself, or by the test kit, and you quit it; the log must show the decks kept off thru while it ran and back on thru about 1 s after it
#      stopped. The result names the copy that ran, with a note if it wasn't 2.5.5.
#   5. The driver's log is checked, and one summary is printed: every step, each failure with its reason,
#      what wasn't tested and why, and the test configuration, ready to paste. A step that had to run and
#      didn't is a FAIL; only one somebody may leave out (Serato, the test kit, the power supply) is "not run".
# Each step is a phase, lettered in order: its line, `--- Phase M. HH:MM:SS <name>`, gives its letter and the
# time it started, so the times above can be measured again. hwtest's own steps are numbered, on indented
# dividers (`  == Step N. ...`).
# Everything goes to build/validate-<date>-<time>/ too: this run's output, each step's (numbered, for sorting),
# the driver's log, and timings.txt: each phase, the steps at the box, the Serato step and the whole run (with
# hwtest's own, hwtest-timings.txt), which the summary's last block sets against the times above
# (tools/timings.sh --compare), with lines for the maintainers where there is none or it is off by
# a quarter. The summary, which people paste, gives the home folder as ~.
# Exit status: 0 = nothing failed, 1 = something failed, 2 = not run (no box or no driver when it starts).
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
# The device's facts: its name, log subsystem, driver, panel, USB identity, repository and package.
[ -r "$ROOT/tools/device.sh" ] && [ -r "$ROOT/tools/facts.sh" ] || { echo "not run: no tools/device.sh or tools/facts.sh (the device's facts); run it from a checkout"; exit 2; }
. "$ROOT/tools/device.sh"
. "$ROOT/tools/facts.sh"
. "$ROOT/tools/together.sh"                   # where this run waits for other boxes' runs, if it isn't by itself
. "$ROOT/tools/sections.sh"                   # the sections, and the options that choose them
. "$ROOT/tools/mic.sh"                        # macOS's permission for the microphone, which recording from the box needs
PANEL=./$PANEL_NAME                          # the status tool (make panel): "Driver Build : release|DEBUG"

# ============================================================================================================
# The device: everything here is particular to the SL 2, with its facts in tools/device.sh. The rest of this file
# is the same in the SL 2, SL 3, SL 4 and Sixty-series drivers.
TOOLS="panel apitest latency flash"          # make targets built first, before the pre-checks
# The loopback's setup, for the prologue and validate-together's opening: where the stereo cable goes, from a deck's
# output to its input, named as printed ("": no cable, the loop is inside the device), and the control it needs, with
# its position.
# SL_LOOP_CH (1 to 4), as hwtest takes it: 3 or 4 is the right deck's loop, for a run that leaves the left deck to something else.
LOOP_CABLE="Left Deck Out to Left Deck In"
[ "${SL_LOOP_CH:-1}" -ge 3 ] && LOOP_CABLE="Right Deck Out to Right Deck In"
LOOP_AT="CD/PHONO on CD"
# When the person is needed, in minutes from the run's start, measured in build/validate-20261217-165028 (SL 2 by itself, 48 kHz and
# 44.1 kHz, 2026-12-17, the 1.5.0 package), without the wait for someone to reach the box (178 s) and without the Serato step (0.5 min).
# AT_BOX_AFTER_MIN: the steps at the box started 13.4 min in. AT_BOX_FOR_MIN: 1.5 min from the first change made there to the end of the
# last step. RUN_MIN: 15.7 min. The prologue rounds them (about_min); "": no measured time.
AT_BOX_AFTER_MIN=13.4
AT_BOX_FOR_MIN=1.5
RUN_MIN=15.7
RTLAT_ARGS=("${SL_LOOP_CH:-1}" "${SL_LOOP_CH:-1}" 20 64)   # rtlat's out channel, in channel (the loop's), clicks and IO buffer
RTLAT_REF="44100:9.3 48000:8.9"              # the round trip measured before at that buffer, at each rate: "<Hz>:<ms> ..."
PRE_CHECKS=()                                # commands run first; any failure stops the run (none for the SL 2)
EXTRA_CHECKS=()                              # commands, after the debug hwtest (none for the SL 2)
SERATO="Serato DJ Pro"                       # the client's process name, for the Serato step ("" = none)
RESTORE="curl -fLo /tmp/$PKG_FILE https://github.com/$REPO/releases/latest/download/$PKG_FILE && '$ROOT/Installer/Uninstall.command' < /dev/null && sudo installer -pkg /tmp/$PKG_FILE -target / && { sudo killall -9 AirPlayXPCHelper 2>/dev/null || true; }"
                                             # printed (never run) if anything fails: puts the released driver back. The
                                             # uninstall comes first: 1.5.0's package and earlier ones, over a newer
                                             # version, leave no driver. /dev/null answers its "Press Return"
                                             # (its postinstall, before 1.4.6, restarts coreaudiod but not AirPlayXPCHelper)
# ============================================================================================================

# With other boxes it has validate-together's sections, but for the flashers' tests, which that runs itself.
# No power step where the box doesn't report its power supply (facts.sh's REPORTS_POWER).
# shellcheck disable=SC2046  # an optional word: nothing, or the section's name
if together; then sections_for validate-together flash $([ -n "$SERATO" ] || echo serato) $([ "$REPORTS_POWER" = yes ] || echo power)
else sections_for validate $([ -n "$SERATO" ] || echo serato); fi
PACKAGE=""
while [ $# -gt 0 ]; do
    case "$1" in
        --package) PACKAGE=${2:?--package needs a .pkg}; shift ;;
        --help | -h) sed -n '2,/^set -u$/p' "$0" | sed '$d' | sed 's/^# \{0,1\}//'; echo; sections_help; exit 0 ;;
        *) section_option "$1" || { echo "usage: tools/validate.sh [--package <pkg>] [--only-<section>... | --no-<section>... | --no-physical] | --help"; exit 2; } ;;
    esac
    shift
done
sections_set || exit 2
# PHYSICAL: somebody is needed at the box. DEBUG_HW: the hwtest sections the debug pass runs, all of the automatic
# ones unless left out by name. LOOPED: the loopback is needed.
PHYSICAL=0; asked switches sleep replug serato kit power && PHYSICAL=1
DEBUG_HW=""
if asked debug; then for s in basics audio; do sec_in $s "$SEC_NO" || DEBUG_HW="$DEBUG_HW --only-$s"; done; fi
LOOPED=0; { asked audio || sec_in --only-audio "$DEBUG_HW"; } && LOOPED=1
# The driver's log lines the checks look for (LOG_*), as hwtest's device block declares them, so they are declared
# once; "" where the driver doesn't log one.
eval "$(sed -n '/^# =====/,/^# =====/p' "$ROOT/tools/hwtest.sh" | grep -E '^LOG_[A-Z_]+=')"
: "${LOG_ASSUMPTION?the device block of tools/hwtest.sh sets no LOG_ASSUMPTION}" "${LOG_ROUTED?the device block of tools/hwtest.sh sets no LOG_ROUTED}"
cd "$ROOT" || exit 2
[ -n "$PACKAGE" ] && PACKAGE=$(cd "$(dirname "$PACKAGE")" && pwd)/$(basename "$PACKAGE")
B=tools/latency/bin
# The version the installed package must have: VERSION from the environment for a test package built with its own (make package
# VERSION=x.y.z), else the file.
VERSION=${VERSION:-$(tr -d '[:space:]' < VERSION)}

# ---------------------------------------------------------------------------------------------------- helpers

# The box on USB with its firmware running, from the USB registry, without the driver: by bcdDevice > 0, or
# (USB_FIRMWARE=name) by a USB Product Name, which only the firmware's descriptors carry; never with
# bcdDevice USB_BOOT_BCD (an updater). Any of USB_ID's vendor and product pairs.
on_usb() {
    ioreg -p IOUSB -l -w0 2>/dev/null | awk -v ids="$USB_ID" -v fw="$USB_FIRMWARE" -v boot="$USB_BOOT_BCD" '
        BEGIN { k = split(ids, w, /[ \t]+/); for (i = 1; i < k; i += 2) want[w[i] " " w[i + 1]] = 1 }
        /\+-o /{ v = 0; p = 0; b = -1; n = 0 }
        /"idVendor" = /{ v = $NF } /"idProduct" = /{ p = $NF } /"bcdDevice" = /{ b = $NF } /"USB Product Name" = /{ n = 1 }
        ((v " " p) in want) && (fw == "name" ? n : b > 0) && (boot == "" || b != boot + 0) { f = 1 } END { exit !f }'
}
connected() { "$PANEL" status 2>/dev/null | grep -q 'USB Connected : YES'; }
panel_field() { "$PANEL" status 2>/dev/null | sed -nE "s/^  $1 *: *//p" | head -1; }
wait_box() {   # up to 60 s for the driver to have the box again (after an install restarts coreaudiod)
    local t=0
    until connected; do sleep 1; t=$((t + 1)); [ $t -ge 60 ] && return 1; done
    sleep 2
}
now() { date '+%Y-%m-%d %H:%M:%S'; }
# One instruction for the person at the box, in the shared prompt format (TEST-DESIGN.md, goals 5 and 6).
# shellcheck disable=SC2329  # called by the steps that step() runs by name
act() { printf '>>> %s\n    (waits up to %s s for the change; %s)\n' "$2" "$3" "$1"; }
# A time in minutes (decimals allowed) as docs/PHRASES.md section 2 gives it: "about <N> min", rounded to the
# nearest, or "about <N> s" under 2 min.
about_min() { "$ROOT/tools/timings.sh" --about "$1"; }

RESULTS=()    # "<PASS|FAIL|SKIP> US <step> US <detail>", in order: US (\x1f) can't be in a command, as | can
US=$'\x1f'
result() {
    RESULTS+=("$1$US$2$US${3:-}")
    printf '%-7s %s%s\n' "$1" "$2" "${3:+  ($3)}" | wrap
}
# no_home: standard input with the home folder as ~, for the summary, which people paste: its path holds their name.
no_home() {
    awk 'BEGIN { h = ENVIRON["HOME"]; sub(/\/+$/, "", h); n = length(h) }
         { out = ""; s = $0
           while (n && (i = index(s, h))) {
               c = substr(s, i + n, 1)   # only the whole folder: not /Users/ann in /Users/anna
               out = out substr(s, 1, i - 1) (c ~ /[A-Za-z0-9._-]/ ? h : "~"); s = substr(s, i + n)
           }
           print out s }'
}
# wrap: standard input's lines, each broken at spaces to at most 120 columns, the rest of it on lines indented 6
# spaces; a word longer than that stays whole. So a step's detail is printed whole, a path in it included.
wrap() {
    awk '{ n = split($0, a, / /); line = a[1]
           for (i = 2; i <= n; i++) if (length(line) + 1 + length(a[i]) > 120 && line !~ /^ *$/) { print line; line = "      " a[i] } else line = line " " a[i]
           print line }'
}
# The letter of phase <n>: A to Z, then AA, AB, ...
phase_letter() {
    local n=$1 s=""
    while [ "$n" -gt 0 ]; do
        n=$((n - 1))
        # shellcheck disable=SC2059  # the format is the letter's octal escape, made here on purpose
        s=$(printf "\\$(printf '%03o' $((65 + n % 26)))")$s; n=$((n / 26))
    done
    printf '%s' "$s"
}
# <step> <command...>: run a step, its output shown and kept in the run folder; exit 0 PASS, 2 NOT RUN (SKIP),
# anything else FAIL. The detail is its last line that isn't PASS or FAIL, or the last that matches DETAIL_RE if set. Its first line gives its phase
# letter and the time it started; its file in the run folder keeps the number, so the files sort in order.
NSTEP=0
# An exit status of 2 is "not run". A step that had to run is then a FAIL, so a run can't end in PASS without its
# tests. Only a step someone can leave out (optional) is a SKIP then, and only while the driver has the box.
optional() { local NOT_RUN=SKIP; "$@"; }
step() {
    local name=$1; shift
    local t0; t0=$(date +%s)
    NSTEP=$((NSTEP + 1))
    local out; out="$RUN/$(printf '%02d' $NSTEP)-$(printf '%s' "$name" | tr -cs 'A-Za-z0-9' '-' | sed 's/-$//').txt"
    echo "--- Phase $(phase_letter $NSTEP). $(date '+%H:%M:%S') $name"
    "$@" 2>&1 | tee "$out"
    local rc=${PIPESTATUS[0]}
    local t1; t1=$(date +%s)
    tm "phase $(phase_letter $NSTEP) $(clock "$t0") $(clock "$t1") $((t1 - t0)) $name"
    local detail=""
    [ -z "${DETAIL_RE:-}" ] || detail=$(grep -E "$DETAIL_RE" "$out" | tail -1)
    [ -n "$detail" ] || detail=$(grep -vE '^(PASS|FAIL)$' "$out" | grep -v '^ *$' | tail -1)
    case $rc in
        0) result PASS "$name" "$detail" ;;
        2)  if [ "${NOT_RUN:-FAIL}" = SKIP ] && ! connected; then NOT_RUN=FAIL; detail="the driver doesn't have the $DEV (${detail#not run: })"; fi
            result "${NOT_RUN:-FAIL}" "$name" "not run: ${detail#not run: }" ;;
        *) result FAIL "$name" "$detail" ;;
    esac
    LAST_OUT=$out
    return "$rc"
}
# The run's timings (timings.txt, `key value` lines, read by tools/timings.sh): a time as HH:MM:SS, then
# seconds since the run's start.
tm() { echo "$*" >> "$RUN/timings.txt"; }
clock() { date -r "$1" +%H:%M:%S; }   # <seconds since 1970>: HH:MM:SS
# The last hwtest run's steps at the box (from its hwtest-timings.txt, in seconds since 1970), in this run's: its
# first prompt there, the first change made there (where the steps start), and the end of the last one. When
# nobody came, at_box_nobody: that first prompt, the seconds from it to hwtest's end (the steps at the box are
# its last, so all of it was the wait), and hwtest's stated wait (HWTEST_GATE_WAIT, 900 s unless set).
at_box_times() {
    [ -f "$RUN/hwtest-timings.txt" ] || { tm "at_box_none no hwtest timings"; return; }
    awk -v t0="$RUN_T0" -v gate="${HWTEST_GATE_WAIT:-900}" '/^hwtest_start /{ p = ""; s = ""; e = ""; k = 0; pt = ""; pe = ""; he = "" }
        /^at_box_prompt /{ p = $2 " " $3 - t0; pt = $2; pe = $3 } /^at_box_start /{ s = $2 " " $3 - t0 } /^at_box_end /{ e = $2 " " $3 - t0 }
        /^at_box_skipped/{ k = 1 } /^hwtest_end /{ he = $3 }
        END { if (k && pe != "" && he != "") print "at_box_nobody " pt " " pe - t0 " " he - pe " " gate
              else if (k) print "at_box_none nobody at the box"
              else if (s != "" && e != "") print (p != "" ? "at_box_prompt " p "\n" : "") "at_box_start " s "\nat_box_end " e
              else print "at_box_none the steps at the box did not finish" }' "$RUN/hwtest-timings.txt" >> "$RUN/timings.txt"
}
# A hwtest run as a step: its counts as the detail, and its own results kept for the summary. Its timings go
# to the run folder, under its label.
hwtest_step() {
    local label=$1; shift
    HWTEST_TIMINGS="$RUN/hwtest-timings.txt" HWTEST_DRIVER_LOG="$RUN/driver.log" HWTEST_LABEL="hwtest, $label" \
        DETAIL_RE='^[0-9]+ passed, [0-9]+ failed, [0-9]+ skipped' step "hwtest, $label" tools/hwtest.sh "$@"
    local rc=$?
    # Each test's result, before hwtest's own summary, for the summary's "not tested" (tests skipped in every run):
    # `<status>|<test>|<detail>|<run>`. Only the detail can hold a "|" (a command in it), so readers take the run
    # from the last field and the detail from the fields between (hwtest_detail).
    awk -v run="$label" '/^ *== summary/{ exit } /^(PASS|FAIL|SKIP)  /{ s = $1; t = substr($0, 7); d = ""
        i = index(t, "  ("); if (i) { d = substr(t, i + 3); sub(/\)$/, "", d); t = substr(t, 1, i - 1) }
        print s "|" t "|" d "|" run }' "$LAST_OUT" >> "$RUN/hwtest-results.txt"
    grep -E '^Configuration: ' "$LAST_OUT" | tail -1 > "$RUN/configuration.txt.new" && [ -s "$RUN/configuration.txt.new" ] &&
        mv "$RUN/configuration.txt.new" "$RUN/configuration.txt"
    return $rc
}

# The driver's log, to disk, with a periodic sync, so a crash can't take the last seconds (goal 12).
capture_start() {
    /usr/bin/log stream --level debug --predicate "subsystem == \"$SUBSYS\"" > "$RUN/driver.log" 2>&1 </dev/null &
    CAPTURE_PID=$!
    ( while kill -0 $$ 2>/dev/null; do sync; sleep 1; done ) &
    SYNC_PID=$!
}
capture_stop() {
    [ -n "${CAPTURE_PID:-}" ] && { kill "$CAPTURE_PID" 2>/dev/null; wait "$CAPTURE_PID" 2>/dev/null; CAPTURE_PID=; }
    [ -n "${SYNC_PID:-}" ] && { kill "$SYNC_PID" 2>/dev/null; wait "$SYNC_PID" 2>/dev/null; SYNC_PID=; }
    sync
}
# The driver's messages since a time: "<time>  <text>", from the captured log.
# shellcheck disable=SC2329  # called by the steps that step() runs by name
log_since() {
    sed -E 's/\x1b\[[0-9;]*m//g' "$RUN/driver.log" | awk -v s="$1" '/\] \[/ && $0 ~ /^[0-9]/ {
        t = substr($1 " " $2, 1, 26); if (substr(t, 1, 19) < s) next; m = $0; sub(/.*\] \[[A-Z0-9]+\] /, "", m); print t "  " m }'
}

# build_id <binary>: per slice, "<arch> <LC_UUID> <md5 of its __TEXT sections>": what identifies a build. Signing
# rewrites the header's load commands and __LINKEDIT (whose vmsize can grow a page), never __TEXT's sections or
# the UUID the linker gave it, so a build and its signed install give the same lines, and another build doesn't.
# shellcheck disable=SC2329  # called by the steps that step() runs by name
build_id() {
    local a sects s
    for a in $(lipo -archs "$1" 2>/dev/null); do
        sects=$(otool -arch "$a" -l "$1" | awk '/^ *sectname / { s = $2; next } /^ *segname / { if (s != "" && $2 == "__TEXT") print s; s = "" }')
        printf '%s %s %s\n' "$a" "$(otool -arch "$a" -l "$1" | awk '/cmd LC_UUID/ { getline; getline; print $2; exit }')" \
            "$(for s in $sects; do otool -arch "$a" -X -s __TEXT "$s" "$1"; done | md5 -q)"
    done
}
# The debug install: the installed binary is this build, by build_id, and the panel says DEBUG.
# shellcheck disable=SC2329  # called by name, through step()
check_debug_install() {
    local inst="$DRIVER_PATH/Contents/MacOS/$DRIVER" want got b
    [ -r "$inst" ] || { echo "could not read $inst"; return 1; }
    want=$(build_id "$DRIVER"); got=$(build_id "$inst")
    [ -n "$want" ] || { echo "could not read the build's slices ($DRIVER)"; return 1; }
    if [ "$want" != "$got" ]; then
        echo "the installed $DRIVER isn't this build: built $(echo "$want" | awk '{ printf "%s%s %s", (NR > 1 ? ", " : ""), $1, $2 }'); installed $(echo "$got" | awk '{ printf "%s%s %s", (NR > 1 ? ", " : ""), $1, $2 }')"
        return 1
    fi
    b=$(panel_field 'Driver Build')
    [ "$b" = DEBUG ] || { echo "the panel says the driver is a $b build, not DEBUG"; return 1; }
    echo "the installed $DRIVER is this build (UUIDs match); the panel says DEBUG"
}
# The package install: pkgutil's version, the driver's "(release)" log line, and every file of the payload
# installed as it is in the package.
# shellcheck disable=SC2329  # called by name, through step()
check_package_install() {
    local since=$1
    log_since "$since" | grep -q "$DRIVER $VERSION (release) AudioServerPlugIn Initialized" ||
        { echo "no \"$DRIVER $VERSION (release) AudioServerPlugIn Initialized\" in the driver's log since the install"; return 1; }
    package_installed && echo "version $VERSION; the driver logs $VERSION (release); all $PKG_FILES installed files are the package's"
}
# package_installed: what is installed is the package (PKG): pkgutil's version, and every file of its payload. Says
# what differs. PKG_FILES: how many files that is.
package_installed() {
    local v x n=0 bad=0 f
    v=$(pkgutil --pkg-info "$PKG_ID" 2>/dev/null | sed -n 's/^version: //p')
    [ "$v" = "$VERSION" ] || { echo "pkgutil says $PKG_ID is ${v:-not installed}, not $VERSION"; return 1; }
    x="$RUN/payload"; rm -rf "$x"
    pkgutil --expand-full "$PKG" "$x" >/dev/null || { echo "could not expand $PKG"; return 1; }
    while IFS= read -r f; do
        n=$((n + 1))
        cmp -s "$f" "/${f#*/Payload/}" || { bad=$((bad + 1)); echo "differs or missing: /${f#*/Payload/}"; }
    done < <(find "$x" -path '*/Payload/*' -type f)
    rm -rf "$x"
    [ $n -gt 0 ] || { echo "the package's payload has no files"; return 1; }
    [ $bad = 0 ] || { echo "$bad of $n installed files differ from the package"; return 1; }
    PKG_FILES=$n
}
# make exits 2 when it fails, which step takes for "not run": mk gives make's failure as 1.
# shellcheck disable=SC2329  # called by name, through step()
mk() { make "$@" || return 1; }
# shellcheck disable=SC2086,SC2329  # TOOLS: the targets, one argument each; called by name, through step()
build_tools() { mk $TOOLS && echo "make $TOOLS: built"; }
# The tools the steps use, built once: TOOLS_BUILT.
TOOLS_BUILT=""
tools_step() { TOOLS_BUILT=1; step "tools built" build_tools; }
# The package built (or given), as PKG: a build that fails leaves it empty, as an older package may still be there.
package_step() {
    PKG=${PACKAGE:-$ROOT/build/$PKG_FILE}
    [ -n "$PACKAGE" ] || step "package built" mk package || PKG=""
}
# The round trip at one IO buffer: the loopback's setup checked first (hwtest.sh --check-setup, which asks for what it
# needs and waits), then every click found, the mean shown beside the one measured before at the rate in use (RTLAT_REF).
# shellcheck disable=SC2329  # called by name, through step()
check_rtlat() {
    local out rate ref
    tools/hwtest.sh --check-setup; [ $? != 1 ] || return 1   # its last line says what is still wrong
    rate=$(panel_field 'Sample Rate' | grep -oE '^[0-9]+')
    # shellcheck disable=SC2086  # RTLAT_REF: "<rate>:<ms>" pairs, one a line
    ref=$(printf '%s\n' $RTLAT_REF | sed -n "s/^${rate:-none}://p")
    out=$("$B/rtlat" "$DEV" "${RTLAT_ARGS[@]}" 2>&1); echo "$out" | tail -3
    echo "$out" | grep -oE '\([0-9]+/[0-9]+ clicks\)' | tail -1 | awk -F'[(/ ]' '{ exit !($2 > 0 && $2 == $3) }' ||
        { echo "not every click found"; return 1; }
    echo "$(echo "$out" | grep -oE 'DVS round trip est\. [0-9.]+ ms' | tail -1 | grep -oE '[0-9.]+ ms') ($([ -n "$ref" ] && echo "before: $ref ms" || echo "not measured before at ${rate:-an unknown rate} Hz"))"
}
# The driver's log over the whole run: no broken data assumption (LOG_ASSUMPTION); what each stop left behind, by
# tools/stoplog.sh's rule (shared with tools/latency/restartcheck.sh); and the replug routing times (LOG_ROUTED).
# A line the driver doesn't log is "not checked".
# shellcheck disable=SC2329  # called by name, through step()
check_driver_log() {
    local L="$RUN/driver.log" n a stops r
    [ -s "$L" ] || { echo "the driver's log is empty"; return 1; }
    if [ -n "$LOG_ASSUMPTION" ]; then
        n=$(grep -cE "$LOG_ASSUMPTION" "$L")
        [ "$n" = 0 ] || { echo "$n 'assumption broken' line(s)"; return 1; }
        a="no broken assumption"
    else
        a="broken assumption not checked: the $DEV driver doesn't log it"
    fi
    stops=$("$ROOT/tools/stoplog.sh" "$L") || { echo "$stops"; return 1; }
    if [ -n "$LOG_ROUTED" ]; then
        r=$(grep -oE "$LOG_ROUTED" "$L" | grep -oE '[0-9]+ ms' | paste -sd' ' -)
        r="replug routing: ${r:-none logged}"
    else
        r="replug routing not checked: the $DEV driver doesn't log it"
    fi
    echo "$a; $stops; $r"
}
# Serato DJ Pro's copies on this Mac, found by its bundle ID, not by name: a copy can be renamed, and several
# versions can sit side by side. Spotlight finds what it has indexed, and a scan of SERATO_DIRS (an app there, or
# in a folder there) what it hasn't. serato_copies prints "<version><TAB><path>" for each copy; serato_running the
# same for the copy running, from its process (1: none). serato_pick chooses a version's copy, and serato_from says
# where it is, for a prompt. The same in the SL drivers' kit (<box>kit.sh), the diagnostic and tools/validate.sh.
SERATO_ID=com.serato.seratodj
SERATO_EXE="Serato DJ Pro"
SERATO_DIRS=("/Applications" "$HOME/Applications")
# shellcheck disable=SC2329  # one of the Serato helpers the kit, the diagnostic and validate share, the same in each; not every copy calls every one
serato_info() { plutil -extract "$2" raw -o - "$1/Contents/Info.plist" 2>/dev/null; }
# shellcheck disable=SC2329  # one of the Serato helpers the kit, the diagnostic and validate share, the same in each; not every copy calls every one
serato_copies() {
    local a
    { mdfind "kMDItemCFBundleIdentifier == '$SERATO_ID'" 2>/dev/null
      find "${SERATO_DIRS[@]}" -maxdepth 2 -name '*.app' -type d -prune 2>/dev/null; } | sort -u |
    while IFS= read -r a; do
        [ "$(serato_info "$a" CFBundleIdentifier)" = "$SERATO_ID" ] || continue
        printf '%s\t%s\n' "$(serato_info "$a" CFBundleShortVersionString)" "$a"
    done
    return 0
}
# shellcheck disable=SC2329  # one of the Serato helpers the kit, the diagnostic and validate share, the same in each; not every copy calls every one
serato_running() {
    local p a
    for p in $(pgrep -x "$SERATO_EXE" 2>/dev/null); do
        a=$(ps -o comm= -p "$p" 2>/dev/null); a=${a%%.app/Contents/MacOS/*}.app
        [ "$(serato_info "$a" CFBundleIdentifier)" = "$SERATO_ID" ] || continue
        printf '%s\t%s\n' "$(serato_info "$a" CFBundleShortVersionString)" "$a"; return 0
    done
    return 1
}
# shellcheck disable=SC2329  # one of the Serato helpers the kit, the diagnostic and validate share, the same in each; not every copy calls every one
serato_pick() {   # <serato_copies' lines> <version>: that version's copy, one in an Applications folder first
    printf '%s\n' "$1" | awk -F'\t' -v v="$2" -v h="$HOME/Applications/" '$1 == v {
        if (index($2, "/Applications/") == 1 || index($2, h) == 1) { print $2; f = 1; exit } if (o == "") o = $2 }
        END { if (!f && o != "") print o }'
}
# shellcheck disable=SC2329  # one of the Serato helpers the kit, the diagnostic and validate share, the same in each; not every copy calls every one
serato_from() {   # <path> <en|es>: "from Applications" (/Applications, ~/Applications), else "from <its folder>"
    local d; d=$(dirname "$1")
    case $d in "$HOME"/*) d="~${d#"$HOME"}" ;; esac
    # shellcheck disable=SC2088  # the path as no_home writes it: ~ is text here
    case $d in /Applications | "~/Applications") if [ "$2" = es ]; then echo "desde Aplicaciones"; else echo "from Applications"; fi ;;
        *) if [ "$2" = es ]; then echo "desde $d"; else echo "from $d"; fi ;; esac
}
# Serato DJ Pro 2.5.5: its copy found by bundle ID and opened, here or by the test kit where that shares the session; the
# person quits it, and opens it only if macOS didn't. Its decks open the stream by themselves, so nothing has to be played: the loopback is in, with no timecode and
# nothing to hear. Then the log, from its first stream on (a thru restore before that is an earlier stream's), must
# show the decks kept off thru while it streamed (no restore before its last stop) and one restore about 1 s after
# that stop. The result names the copy that ran, from its process,
# with a note if it wasn't 2.5.5.
# shellcheck disable=SC2329  # called by name, through step()
check_serato() {
    local t0 t1 w=0 lines last_stop restores copies c name run v a who
    # The copy of 2.5.5, whatever its name; none: not run, with the versions found.
    copies=$(serato_copies)
    c=$(serato_pick "$copies" 2.5.5)
    [ -n "$c" ] || { echo "not run: no copy of $SERATO 2.5.5 on this Mac$([ -z "$copies" ] ||
        printf ' (found: %s)' "$(printf '%s\n' "$copies" | cut -f1 | paste -sd, - | sed 's/,/, /g')")"; return 2; }
    listen
    name=$(basename "$c" .app)
    if [ -z "$KIT_T0" ] && ! pgrep -x "$SERATO" >/dev/null; then
        echo "    Opening $name $(serato_from "$c" en)"
        if open "$c"; then until pgrep -x "$SERATO" >/dev/null || [ "$w" -ge 60 ]; do sleep 1; w=$((w + 1)); done; w=0; fi
    fi
    if [ -n "$KIT_T0" ]; then act client.serato "Answer the test kit's questions about $name, which the kit opens. Then quit it." 900
    elif run=$(serato_running); then act client.serato "Wait until the decks appear in $(basename "${run#*$'\t'}" .app), then quit it." 1800
    else act client.serato "Open $name $(serato_from "$c" en). Wait until its decks appear, then quit it." 900; fi
    until pgrep -x "$SERATO" >/dev/null; do sleep 1; w=$((w + 1)); skipped && { echo "not run: skipped by the person at the box"; return 2; }; [ "$w" -ge 900 ] && { gone_away; echo "not run: $SERATO wasn't opened within 900 s"; return 2; }; done
    # The copy that runs: its version and path; another version than 2.5.5 gets a note.
    run=$(serato_running); v=${run%%$'\t'*}; a=${run#*$'\t'}
    case $a in "$HOME"/*) a="~${a#"$HOME"}" ;; esac
    if [ -z "$run" ]; then who="$SERATO's copy not found from its process"
    else who="$SERATO $v at $a"; [ "$v" = 2.5.5 ] || who="$who; $SERATO $v was opened, not 2.5.5"; fi
    t0=$(now); echo "    $SERATO is running ($who); waiting for it to quit"
    w=0
    while pgrep -x "$SERATO" >/dev/null; do sleep 1; w=$((w + 1)); skipped && { echo "not run: skipped by the person at the box"; return 2; }; [ "$w" -ge 1800 ] && { gone_away; echo "not run: $SERATO still running after 30 min; $who"; return 2; }; done
    sleep 3; t1=$(now)
    lines=$(log_since "$t0" | grep -E 'Streaming started|Streaming stopped|Analogue thru restored' | awk '/Streaming started/ { s = 1 } s')
    [ -n "$lines" ] || { echo "no stream started while $SERATO ran; $who"; return 1; }
    last_stop=$(echo "$lines" | grep 'Streaming stopped' | tail -1 | cut -c1-23)
    restores=$(echo "$lines" | awk -v s="$last_stop" '/Analogue thru restored/{ t = substr($0, 1, 23); if (t < s) b++; else a++ } END { print b + 0, a + 0 }')
    # shellcheck disable=SC2086  # restores: the two counts, one argument each
    set -- $restores
    [ "$1" = 0 ] || { echo "$1 thru restore(s) while $SERATO was streaming; $who"; return 1; }
    [ "$2" = 1 ] || { echo "$2 thru restore(s) after its last stop, not 1; $who"; return 1; }
    echo "decks kept off thru while $SERATO ran; thru restored once after it stopped ($(echo "$lines" | tail -2 | cut -c12-23 | paste -sd' ' -)); $who"
}

# ----------------------------------------------------------------------------- with other boxes (validate-together)

# The box back after the other boxes' installs, each of which restarted coreaudiod since this one's.
back_again() { ! together || wait_box; }
# rerun_alone <meet> <hwtest's exit status> <label> <hwtest's options, without the steps at the box>: an hwtest that failed while other boxes were being tested, once
# more with those stopped, to tell the driver from the company. Both results count, so the failure stays one. A FAIL
# in the steps at the box doesn't ask for it, as this run leaves them out.
rerun_alone() {
    together || return 0
    meet "$1"; turn "$1"
    if [ "$2" = 1 ] && [ -n "$4" ] && [ -n "$RANE_TOGETHER_WITH" ] && awk '/^ *== summary/ { exit } /^  == Step [0-9]+\. steps at the / { box = 1 } /^>>> That.s all the steps/ { box = 0 }
            /^FAIL  / && !box { f = 1 } END { exit !f }' "$LAST_OUT"; then
        # shellcheck disable=SC2086  # $4: hwtest's arguments, one each
        hwtest_step "$3, again by itself" $4
    fi
    turn_done
}
# The last steps, for the one box left attached: the test kit, in its own window, which shares validate's Serato
# session, then the power supply. only_box waits for this box's turn and opens the kit; NOT_ALONE is why they can't
# run, NOT_ALONE_IS their result: SKIP, or FAIL if the box is missing; KIT_T0 is a file made as the kit was opened.
# The kit leaves out what needs the box on a mixer, as the loopback cable is in, and its last question, which is for a
# tester (its leave-out file).
NOT_ALONE=""; NOT_ALONE_IS=SKIP; KIT_T0=""
# gone_away: a wait for the person ran out, so nobody is there any more: the steps after it don't wait again, nor does
# validate-together at the next box. nobody_there: whether that happened. A file, as each step runs in a shell of its own.
# shellcheck disable=SC2329  # called by the steps that step() runs by name
gone_away() { touch "$RUN/gone-away"; tell gone yes; }
# shellcheck disable=SC2329  # called by the steps that step() runs by name
nobody_there() { [ -e "$RUN/gone-away" ]; }
only_box() {
    together || return 0
    meet last; turn last
    [ "$SAID" = ready ] || NOT_ALONE=${SAID:-another box may be attached}
    [ -n "$NOT_ALONE" ] || wait_box || { NOT_ALONE="the driver doesn't have the $DEV"; NOT_ALONE_IS=FAIL; }
    [ -z "$NOT_ALONE" ] || return 0
    if asked kit && [ -f "build/$ZIP_FILE" ]; then
        rm -rf "$RUN/kit"; KIT_T0="$RUN/kit-opened"; touch "$KIT_T0"
        ditto -x -k "build/$ZIP_FILE" "$RUN/kit" && mkdir -p "$RUN/kit/$ZIP_TOP/tools/kit" &&
            { echo listening; echo heard; asked serato || echo serato; } > "$RUN/kit/$ZIP_TOP/tools/kit/leave-out" && open "$RUN/kit/$ZIP_TOP/Test-Kit.command" || KIT_T0=""
    fi
}
only_box_end() {
    together || return 0
    local s
    for s in serato kit power; do
        asked $s || continue
        case $s in serato) set -- "$SERATO" : ;; kit) set -- "test kit" check_kit ;; power) set -- "power supply" check_power ;; esac
        if [ -n "$NOT_ALONE" ]; then result $NOT_ALONE_IS "$1" "not run: $NOT_ALONE"
        elif [ $s != serato ]; then optional step "$1" "$2"; [ $? = 2 ] || ran $s; fi
    done
    turn_done
}
# The kit's results: the zip it leaves on the Desktop when it's done.
# shellcheck disable=SC2329  # called by name, through step()
check_kit() {
    local w=0 zip
    [ -n "$KIT_T0" ] || { echo "no test kit could be opened from build/$ZIP_FILE"; return 1; }
    # Nobody there: its results may be there all the same, but they aren't waited for.
    if nobody_there; then w=1799; else listen; fi
    nobody_there || act kit.finish "Finish the test kit in its own window." 1800
    while :; do
        zip=$(find "$HOME/Desktop/" -maxdepth 1 -name "rane-$SLUG-results-*.zip" -newer "$KIT_T0" 2>/dev/null | tail -1)
        [ -z "$zip" ] || { echo "its results: $zip"; return 0; }
        skipped && { echo "not run: skipped by the person at the box"; return 2; }
        sleep 1; w=$((w + 1)); [ "$w" -ge 1800 ] && { nobody_there && echo "not run: nobody at the $UNIT" || echo "not run: no results on the Desktop within 1800 s"; gone_away; return 2; }
    done
}
# What the box reports for its power supply (the panel's status, "Ext. Power : yes" or "no"), without it, with it and
# without it again. The readings are a measurement, so only a box that doesn't work after a change fails. A
# reading that never changes is an answer too, but only where the person types y: the supply is in, or out. Return
# alone leaves the step out, so a supply nobody has can't count as tested.
# 1 and 0 are yes and no from an SL 3's older panel. Nothing where the panel has no such line, or the box didn't say.
# shellcheck disable=SC2329  # called by the steps that step() runs by name
power_read() { panel_field 'Ext\. Power' | sed -nE 's/^(yes|1)$/yes/p; s/^(no|0)$/no/p'; }
# power_change <id> <instruction> <reading before> [<reading without the supply>]: 0 done, 2 left out or not seen.
# CHANGED is the reading that ended it ("" where y did), LATE one that came only now; LEFT_USB=1 if the box went. With
# the fourth, the supply is being unplugged: only its return to that reading says so. Another one is the supply's going
# in, reported late, as a driver may hear of it only with the box's next report.
# shellcheck disable=SC2329  # called by the steps that step() runs by name
power_change() {
    local t0=$SECONDS now before=$3 home=${4:-}
    CHANGED=""; LATE=""
    listen
    act "$1" "$2" 300; sleep 1
    while [ $((SECONDS - t0)) -lt 300 ]; do
        on_usb || LEFT_USB=1
        now=$(power_read)
        if [ -n "$now" ] && [ "$now" != "$before" ]; then
            if [ -z "$home" ] || [ "$now" = "$home" ]; then CHANGED=$now; else before=$now; LATE=$now; fi
        fi
        if [ -n "$CHANGED" ] || typed y; then
            sleep 1; on_usb || LEFT_USB=1
            t0=$SECONDS; until connected || [ $((SECONDS - t0)) -ge 30 ]; do LEFT_USB=1; sleep 1; done
            return 0
        fi
        [ "$1" = power.plug ] && { typed "" || skipped; } && return 2
        sleep 0.2      # a supply that comes and goes can be on for only half a second
    done
    return 2
}
# shellcheck disable=SC2329  # called by the steps that step() runs by name
box_streams() { "$B/chrec" "$DEV" 2 - 2>/dev/null | grep -qE '^captured [1-9][0-9]* frames'; }
# shellcheck disable=SC2329  # called by name, through step()
check_power() {
    local r0 r1 r2 said bad="" LEFT_USB=0 CHANGED LATE
    "$PANEL" status 2>/dev/null | grep -q '^  Ext\. Power ' || { echo "not run: ${PANEL#./} has no line for a power supply"; return 2; }
    without power && { echo "not run: no power supply"; return 2; }
    nobody_there && { echo "not run: nobody at the $UNIT"; return 2; }
    r0=$(power_read); r0=${r0:-nothing}
    power_change power.plug "Plug a 7.5 V power supply into the $DEV." "$r0" ||
        { if typed "" || skipped; then echo "not run: no power supply"; else gone_away; echo "not run: no power supply plugged in within 300 s"; fi; return 2; }
    # Read after a stream, which has the box report; a change seen before it counts, whatever the reading is then.
    box_streams || bad="no stream with the supply in"
    r1=$(power_read); r1=${r1:-nothing}
    if [ "$r1" != "$r0" ]; then said="went from $r0 to $r1"
    elif [ -n "$CHANGED" ]; then said="went from $r0 to $CHANGED, but didn't stay there: is the supply's plug well seated?"
    else said="stayed $r0"; fi
    if power_change power.unplug "Unplug the power supply from the $DEV." "$r1" "$r0"; then
        [ -z "$LATE" ] || { said="went from $r0 to $LATE, late"; r1=$LATE; }
        r2=$(power_read); r2=${r2:-nothing}; box_streams || bad="$bad${bad:+; }no stream after it was unplugged"
        [ "$r2" = "$r1" ] || said="$said, then $r2 without it"
    else said="$said; not seen unplugged"; fi
    echo "supply plugged in, the reading $said; the $UNIT $([ "$LEFT_USB" = 1 ] && echo "left USB at a change and came back" || echo "stayed on USB")${bad:+; $bad}"
    [ -z "$bad" ]
}

# ------------------------------------------------------------------------------------------- before anything

# The box and the installed driver, or nothing to do (no sudo prompt yet).
if ! on_usb; then
    echo "not run: no $DEV on USB with its firmware running (connect it; a box in its bootloader needs its firmware first)"
    exit 2
fi
if [ ! -d "$DRIVER_PATH" ]; then
    echo "not run: no $DRIVER_BUNDLE installed: install the driver's package once first (make install replaces its binary)"
    exit 2
fi
[ -z "$PACKAGE" ] || [ -f "$PACKAGE" ] || { echo "not run: no package at $PACKAGE"; exit 2; }
# macOS has refused the microphone: nothing here could record. A question still to come is asked once the tools are built.
MIC=$(mic_status)
case $MIC in refused | restricted) echo "not run: $(mic_why "the tests" them)"; exit 2 ;; esac

RUN_T0=$(date +%s)
RUN="$ROOT/build/validate-$(date -r "$RUN_T0" +%Y%m%d-%H%M%S)"
mkdir -p "$RUN"
exec > >(tee "$RUN/validate.txt") 2>&1
tm "# validate's timings (tools/timings.sh reads them): a time as HH:MM:SS, then seconds since run_start"
tm "run_start $(date -r "$RUN_T0" '+%Y-%m-%d %H:%M:%S') 0"
echo "$DEV validation, $(date); this checkout at $(git rev-parse --short HEAD 2>/dev/null)$(git diff --quiet 2>/dev/null || echo ' (with local changes)'), version $VERSION"
echo "Run folder: $RUN"

# The prologue: when the person is needed (times from the measured run in the device block), then the setup,
# confirmed with Return: the run's one wait for a key, since it confirms the setup (the steps at the box wait
# for their changes). The release package's hwtest is phase K (its letter) when every step runs: the tools, the
# pre-checks, the setup, the debug build installed and checked, its hwtest, the extra checks, the package built
# (unless --package), installed and checked, and the round trip.
K=$((1 + ${#PRE_CHECKS[@]} + 1 + 2 + 1 + ${#EXTRA_CHECKS[@]} + (${#PACKAGE} > 0 ? 0 : 1) + 3 + 1))
echo
if [ -n "$(not_asked_for)" ]; then
    echo "Chosen: $(sec_of "$SEC_ON"). Not a full validation: $(not_asked_for) left out."
    echo "After Return below, it asks for administrator approval if anything has to be installed, then works by itself$([ $PHYSICAL = 0 ] && echo . || echo ,)"
    [ $PHYSICAL = 0 ] || echo "until the steps at the $UNIT, which come last."
elif [ -n "$RUN_MIN" ]; then
    echo "When you're needed (times from a measured run): after Return below, it asks for administrator approval once,"
    echo "checks the setup, and then works by itself. The steps at the box start after $(about_min "$AT_BOX_AFTER_MIN"), in"
    echo "phase $(phase_letter $K) (hwtest on the release package), and take $(about_min "$AT_BOX_FOR_MIN"). The whole run takes $(about_min "$RUN_MIN")."
else
    echo "When you're needed: after Return below, it asks for administrator approval once, checks the setup, and then"
    echo "works by itself until the steps at the box, in phase $(phase_letter $K) (hwtest on the release package)."
fi
! asked serato || echo "Then, last, the $SERATO step: it opens by itself; quit it when asked."
together || say_awake
if [ $LOOPED = 1 ]; then
    printf '>>> %s%s.\n    (press Return when it'\''s set up; validate.setup)\n' "${LOOP_CABLE:+Connect a stereo cable from $LOOP_CABLE, with }" "$LOOP_AT"
else printf '>>> Press Return to start.\n    (no cable is needed; validate.setup)\n'; fi
read -r _ || true      # at the end of input (no terminal), go on: the setup check still measures it
# Without the debug build, the package is all there is to install: built first, so that the approval is asked only
# if it isn't the one already there, running. INSTALL: something has to be installed.
INSTALL=1; PKG=""
if ! asked debug; then
    if tools_step; then package_step; fi
    [ -n "$PKG" ] || STOPPED=1
    if [ -n "$PKG" ] && [ -f "$PKG" ] && package_installed > /dev/null && [ "$(panel_field 'Driver Build')" = release ]; then INSTALL=0; fi
fi
tell loopback "$([ $LOOPED = 0 ] || echo "$LOOP_CABLE|$LOOP_AT")"; tell install $INSTALL; meet ready
# The one sudo prompt: sudo -k first, so it always comes. sudo is then kept alive for the run, and dropped at
# the end. With other boxes, validate-together does all of that, once for every run.
SUDO_PID=""
if ! together && [ $INSTALL = 1 ]; then
    sudo -k
    sudo -v || { echo "not run: sudo is needed to install the driver"; exit 2; }
    ( while kill -0 $$ 2>/dev/null; do sudo -n true 2>/dev/null; sleep 30; done ) &
    SUDO_PID=$!
fi
# shellcheck disable=SC2329  # the EXIT trap's
cleanup() {
    capture_stop
    [ -z "$SUDO_PID" ] || { kill "$SUDO_PID" 2>/dev/null; wait "$SUDO_PID" 2>/dev/null; sudo -k; }
}
trap cleanup EXIT
capture_start

# The tools built, if they aren't yet, the setup checked (the loopback, and what the box reports), then the pre-checks, if
# the device has any: each must pass, or nothing else runs. A setup that can't be measured is a FAIL, but the rest
# runs: the tests show what the loopback does.
[ -n "$TOOLS_BUILT" ] || tools_step || STOPPED=1
# macOS's permission for the microphone, and a first stream: one box at a time, as one answer goes for them all.
mic_act() { act setup.microphone "$1" "$MIC_WAIT"; }
mic_say() { echo "$1"; }
if [ -z "${STOPPED:-}" ]; then
    turn microphone
    mic_open "$B/chrec" "$DEV" 1 -; rc=$?
    turn_done
    echo "microphone: $(mic_said)"
    [ $rc = 0 ] || { echo "not run: $(mic_why "the tests" them)"; exit 2; }
fi
if [ -z "${STOPPED:-}" ] && [ $LOOPED = 1 ]; then
    meet setup; turn setup
    step "setup checked" tools/hwtest.sh --check-setup; rc=$?
    turn_done
    [ $rc = 1 ] && { echo "stopping: the setup isn't right"; STOPPED=1; }
fi
for c in "${PRE_CHECKS[@]+"${PRE_CHECKS[@]}"}"; do
    [ -n "${STOPPED:-}" ] && break
    step "pre-check: $c" bash -c "$c" || { echo "stopping: a pre-check didn't pass"; STOPPED=1; break; }
done

if [ -z "${STOPPED:-}" ] && asked debug; then
    echo
    echo "== the debug build"
    meet debug-install; turn debug-install
    step "debug build installed" mk install DEBUG=1; rc=$?
    [ $rc != 0 ] || wait_box || { rc=1; result FAIL "debug build installed" "the box didn't come back within 60 s of the install"; }
    turn_done; meet debug-installed; ran debug
    if [ $rc = 0 ] && { back_again || { result FAIL "debug build installed" "the box didn't come back after the installs"; false; }; }; then
        step "debug install checked" check_debug_install
        rc=0
        # shellcheck disable=SC2086  # DEBUG_HW: hwtest's arguments, one each
        [ -z "$DEBUG_HW" ] || { hwtest_step "debug build" $DEBUG_HW; rc=$?; }
        rerun_alone debug-tested $rc "debug build" "$DEBUG_HW"
        for c in "${EXTRA_CHECKS[@]+"${EXTRA_CHECKS[@]}"}"; do step "$c" bash -c "$c"; done
    fi
fi

if [ -z "${STOPPED:-}" ]; then
    echo
    echo "== the release package"
    if asked debug; then
        meet package       # with other boxes: no build while one is still being tested
        package_step
    fi
    if [ -f "$PKG" ]; then
        meet package-install; rc=0
        if [ $INSTALL = 1 ]; then
            turn package-install
            since=$(now)
            step "package installed" sudo installer -pkg "$PKG" -target / && wait_box; rc=$?
            turn_done
        else result PASS "package installed" "it already was: every file is the package's, so nothing was installed"; fi
        meet package-installed
        if [ $rc = 0 ] && back_again; then
            [ $INSTALL = 0 ] || step "package install checked" check_package_install "$since"
            if asked audio; then
                turn package-installed
                step "round trip" check_rtlat
                turn_done
            fi
            meet release-tests
            # hwtest on the package: the sections chosen of those it has. auto: the same without the steps at the box.
            hw=$(section_flags basics audio switches sleep replug); auto=""
            for s in basics audio; do asked $s && auto="$auto --only-$s"; done
            if asked basics audio switches sleep replug; then
                # Only steps at the box: nobody coming is then "not run", as for any step somebody may leave out.
                may=""; asked basics audio || may=optional
                export SECTIONS_RAN="$RUN/sections-ran.txt"
                # shellcheck disable=SC2086  # may: optional or nothing; hw: hwtest's arguments, one each
                $may hwtest_step "release package" --loopback $hw; rc=$?
                unset SECTIONS_RAN
                ran_there "$RUN/sections-ran.txt"
                if asked switches sleep replug; then at_box_times; else tm "at_box_none not asked for"; fi
                rerun_alone release-tested $rc "release package" "$auto"
            fi
            ! asked serato kit power || only_box
            # By itself, where nobody came to the steps at the box, nobody is there for Serato either: it isn't waited for.
            # With other boxes, validate-together knows, and only_box has its answer.
            if asked serato && ! together && grep -q '^at_box_nobody ' "$RUN/timings.txt"; then
                result SKIP "$SERATO: thru kept while it runs, back after it quits" "not run: nobody at the $UNIT"
            elif asked serato && [ -z "$NOT_ALONE" ]; then
                echo
                echo "== $SERATO"
                tm "serato_start $(clock "$(date +%s)") $(( $(date +%s) - RUN_T0 ))"
                optional step "$SERATO: thru kept while it runs, back after it quits" check_serato
                [ $? = 2 ] || ran serato
                tm "serato_end $(clock "$(date +%s)") $(( $(date +%s) - RUN_T0 ))"
            fi
            ! asked serato kit power || only_box_end
        else
            result FAIL "package installed" "the install failed, or the box didn't come back within 60 s"
        fi
    elif [ -n "$PKG" ]; then
        result FAIL "package" "no package at $PKG"
    fi
fi

# --------------------------------------------------------------------------------------------------- the end

capture_stop
echo
step "driver log checked" check_driver_log
tm "run_end $(clock "$(date +%s)") $(( $(date +%s) - RUN_T0 ))"

echo
echo "== validate summary"
pass=0; fail=0; skip=0
for r in "${RESULTS[@]}"; do
    IFS=$US read -r s name detail <<< "$r"
    printf '%-4s  %s%s\n' "$s" "$name" "${detail:+: $detail}" | no_home | wrap
    case $s in PASS) pass=$((pass + 1)) ;; FAIL) fail=$((fail + 1)) ;; *) skip=$((skip + 1)) ;; esac
done
echo
echo "$pass passed, $fail failed, $skip not run (steps; hwtest's own counts are on its lines)."
H="$RUN/hwtest-results.txt"
# An awk function for hwtest-results.txt's lines: the detail, fields 3 to the one before the last, joined again.
# shellcheck disable=SC2016  # an awk function: its $ are awk's
HWTEST_DETAIL='function hwtest_detail(   d, i) { d = $3; for (i = 4; i < NF; i++) d = d "|" $i; return d }'
if [ $fail -gt 0 ] || grep -q '^FAIL|' "$H" 2>/dev/null; then
    echo "Failed:"
    { for r in "${RESULTS[@]}"; do IFS=$US read -r s name detail <<< "$r"; [ "$s" = FAIL ] && echo "  $name: $detail"; done
      [ -f "$H" ] && awk -F'|' "$HWTEST_DETAIL"' $1 == "FAIL" { print "  hwtest (" $NF "), " $2 ": " hwtest_detail() }' "$H"; } | no_home | wrap
fi
# Not tested: steps that didn't run, and hwtest's tests that were skipped in every run that had them.
nt=$( { for r in "${RESULTS[@]}"; do IFS=$US read -r s name detail <<< "$r"; [ "$s" = SKIP ] && echo "  $name: $detail"; done
        [ -f "$H" ] && awk -F'|' "$HWTEST_DETAIL"' { seen[$2] = 1; if ($1 != "SKIP") ran[$2] = 1
                else if (!index(why[$2], d = hwtest_detail())) why[$2] = why[$2] (why[$2] == "" ? "" : "; ") d }
            END { for (t in seen) if (!ran[t]) print "  " t ": " why[t] }' "$H" | sort; } )
[ -n "$SERATO" ] || nt="$nt
  Serato: no Serato step for this device"
[ -n "$nt" ] && { echo "Not tested:"; echo "$nt" | grep -v '^$' | no_home | wrap; }
[ -z "$(not_asked_for)" ] || echo "Not asked for: $(not_asked_for)"
cat "$RUN/configuration.txt" 2>/dev/null || echo "Configuration: $DEV (no hwtest ran)"
# The run's times against the device block's, with lines for the maintainers where there is none or it is off.
if together; then
    echo "Run $([ -z "$RANE_TOGETHER_WITH" ] || echo "at the same time as the $RANE_TOGETHER_WITH ")by tools/validate-together.sh, so its times aren't compared."
elif [ -n "$(not_asked_for)" ]; then
    echo "Not a full validation, so its times aren't compared."
else
    "$ROOT/tools/timings.sh" --compare "$AT_BOX_AFTER_MIN" "$AT_BOX_FOR_MIN" "$RUN_MIN" "${RUN#"$ROOT"/}"
fi
{ echo "Driver log: $RUN/driver.log"; echo "Run folder: $RUN"; } | no_home
tell ran "$(for s in $SEC_RAN; do echo "ran $s"; done; for s in $SEC_UNDONE $(missed); do echo "undone $s"; done; for s in $SEC_ABSENT; do echo "absent $s"; done)"
if [ $fail = 0 ] && ! grep -q '^FAIL|' "$H" 2>/dev/null; then
    if nothing_ran; then echo "not run: nothing of $(sec_of "$SEC_ON") was tested"; exit 2; fi
    echo "PASS$(narrowed PASS)"; exit 0
fi
[ -n "$RESTORE" ] && echo "To put the released driver back: $RESTORE"
echo "FAIL$(narrowed FAIL)"; exit 1
