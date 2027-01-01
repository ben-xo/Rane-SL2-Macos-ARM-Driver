#!/bin/bash
# The community test kit for a Rane SL box (docs/COMMUNITY-TESTING.md). Run by Test-Kit.command (and its Spanish
# twin, Español/Pruebas.command), from the download, with the driver installed. It answers the auto and guided
# rows of docs/OPEN-QUESTIONS.md, by the design goals of docs/TEST-DESIGN.md:
# - automatic checks first; then short steps, each a ">>>" line that leads with the instruction, with the
#   wait and the step's id on the next line. A step nobody does is SKIPPED, with the reason;
# - each result printed as it is found, and a summary at the end;
# - one zip on the Desktop with the results and the diagnostic (the box's diag script), for a GitHub issue;
# - English, or Spanish when UI_LANG is es (from Español/Pruebas.command).
# It plays only quiet tones (-30 dBFS), never writes the box's firmware, and never starts or quits an app. It
# sends the box only what the driver and the panel's status, stream and watch send.
#
# Everything particular to one box is in the device block below; the rest of this file is the same in every SL
# driver's kit. <BOX>KIT_WAIT_S sets every wait (default 300 s); a test with no tester sets it low.
set -uo pipefail

# >>> ui-lang: the same in every end-user script; tools/check-package.sh (check 8) checks the
# copies are identical. UI_LANG comes from the environment: es when one of the download's Español/ commands runs
# this one, en otherwise, whatever the Mac's language (docs/LOCALISATION.md). msg EN ES prints the message in
# that language, with a newline, through wrap80.
# wrap80 prints what it reads in lines of 80 columns at most, the width of a new Terminal window: a longer line is
# broken at its spaces, and carries on under its own text, past a list's dash, a prompt's >>> or a result's DONE. A
# word is never cut: one longer than a line, as an address can be, has a line to itself. A "..." stays with the word
# before it. An accented letter counts as one column in any locale (awk in the C locale sees bytes: a letter's second
# and later ones aren't counted).
# keep TEXT, in a message: TEXT isn't broken at its own spaces, for a path or a command someone may copy.
[ "${UI_LANG:-}" = es ] || UI_LANG=en
export UI_LANG
wrap80() {
    LC_ALL=C awk '
        function cols(s) { gsub(/[\200-\277]/, "", s); return length(s) }
        function out(s) { gsub(/\037/, " ", s); print s }
        {
            match($0, /^ *((-|>>>|==|DONE|FAIL|SKIP) +)?/)
            lead = RLENGTH; line = substr($0, 1, lead); rest = substr($0, lead + 1); words = 0
            while (match(rest, /^ *[^ ]+( \.\.\.)?/)) {
                word = substr(rest, 1, RLENGTH); rest = substr(rest, RLENGTH + 1)
                if (words++ && cols(line word) > 80) {
                    out(line); sub(/^ +/, "", word)
                    line = lead + cols(word) > 80 ? "" : sprintf("%*s", lead, "")
                }
                line = line word
            }
            out(line rest)
        }'
}
# shellcheck disable=SC2329  # not every script calls each of these two
keep() { printf '%s' "$1" | tr ' ' '\037'; }
# shellcheck disable=SC2329
msg() {
    if [ "$UI_LANG" = es ]; then printf '%s\n' "$2"; else printf '%s\n' "$1"; fi | wrap80
}
# <<< ui-lang

HERE=$(cd "$(dirname "$0")" && pwd)
# The device's facts, one folder up, in the download and in a checkout: its name, driver, panel, USB identity.
[ -r "$HERE/../device.sh" ] && [ -r "$HERE/../facts.sh" ] || {
    msg "${0##*/}: no tools/device.sh or tools/facts.sh (the device's facts): run it from the download's folder, or from a checkout." \
        "${0##*/}: falta tools/device.sh o tools/facts.sh (los datos del dispositivo): ejecútalo desde la carpeta de la descarga o desde un checkout."
    exit 2
}
. "$HERE/../device.sh"
. "$HERE/../facts.sh"
. "$HERE/../mic.sh"
PANEL=$PANEL_INSTALLED

# ============================================================================================================
# The device: everything here is particular to the SL 2, with its facts in tools/device.sh.
NEEDS=1.4.6                                  # the driver and panel with `stream` and `watch`
WAIT_S=${SL2KIT_WAIT_S:-300}
# The questions the shared steps answer (docs/OPEN-QUESTIONS.md).
Q_MAC=SYS-01; Q_USB=USB-02; Q_CONN=USB-04; Q_STREAM="SYS-01 FMT-01"; Q_TONE=SYS-01
Q_PAD=FMT-01                                 # the capture pad byte's question; empty if the box's samples have none
NOT_ASKED="USB-01 (a USB 1.1 hub), FW-03 to FW-07 (firmware tools, a box in its bootloader, a second SL 2)"
CONNECT_EN="Connect the SL 2 to this Mac with its USB cable."
CONNECT_ES="Conecta la SL 2 a este Mac con su cable USB."
TONE_PAIR=left                               # the panel's stream output for the tone
TONE_EN="Find your mixer channel for the SL 2's Left Deck output. Turn it all the way down, then up a little: the kit is playing a quiet tone there. Type y if you hear it, n if not."
TONE_ES="Busca el canal de tu mezclador para la salida Left Deck de la SL 2. Bájalo del todo y después súbelo un poco: ahí suena un tono suave. Escribe s si lo oyes, n si no."
# The Serato step's decks, in the order its answer gives them, as the box and the docs name them.
SERATO_DECKS_EN="the left deck then the right"
SERATO_DECKS_ES="el izquierdo y luego el derecho"
# The steps skipped when no box is connected, with the questions they answer.
NO_BOX_STEPS=("auto.usb USB-02" "auto.status FW-01 BOX-01" "auto.stream SYS-01 FMT-01" "guided.tone SYS-01"
              "guided.serato SERATO-01")
# The summary's configuration fields for this box.
device_config() { printf 'firmware %s, %s link, USB hubs %s, %s Hz' "${CFG_FW:-?}" "${CFG_LINK:-?}" "${CFG_HUBS:-?}" "${CFG_RATE:-?}"; }
# The box's own automatic checks, after auto.usb: its status, and the state dump's note 0x60 (BOX-01).
device_auto() {
    CFG_FW=$(field 'Firmware Ver'); CFG_RATE=$(field 'Box Rate' | grep -oE '^[0-9]+'); CFG_HUBS=$(field 'USB Hubs' | awk '{ print $1 }')
    local n60="not known (needs the panel of $NEEDS or later)"
    if [ $NEW = 1 ]; then
        n60=$("$PANEL" watch 2 2>/dev/null | grep -oE 'note 60 (on|off)' | tail -1 | awk '{ print $3 }')
        n60=${n60:-not reported}
    fi
    N60=$n60
    record DONE auto.status "FW-01 BOX-01" "firmware ${CFG_FW:-not known}, note 0x60 (input PC7) ${N60}, rate ${CFG_RATE:-not known} Hz, USB hubs ${CFG_HUBS:-not known}"
}
# The box's own guided steps, before the Serato step: none.
device_guided() { :; }
# The Serato step (SERATO-01) asks every box's owner the same (serato_check, in the body). What this box asks besides, with
# Serato still open: its answer goes into MORE, for the same record. The SL 2 has nothing more.
serato_more() { :; }
# The box's optional special steps, after the Serato step: none.
device_special() { :; }
# ============================================================================================================

# What validate leaves out when it opens the kit in a run with the loopback cable in (tools/validate.sh writes the
# file; a tester's download has none, so a tester is asked everything): "listening", what needs the box on a
# mixer, "serato", the Serato step, and "heard", the last question. left_out <name>: whether it is.
LEAVE_OUT=" $(cat "$HERE/leave-out" 2>/dev/null | tr '\n' ' ') "
left_out() { case $LEAVE_OUT in *" $1 "*) return 0 ;; esac; return 1; }

KIT_VERSION=@VERSION@
# The package stamps its version in; run from a checkout, it is VERSION's.
case $KIT_VERSION in @*@) KIT_VERSION=$(tr -d '[:space:]' < "$HERE/../../VERSION" 2>/dev/null || echo unknown) ;; esac
KIT_T0=$(date +%s)
STAMP=$(date -r "$KIT_T0" '+%Y-%m-%d-%H%M%S')
START=$(date -r "$KIT_T0" '+%Y-%m-%d %H:%M:%S')
NAME=rane-$SLUG-results-$STAMP
WORK=$(mktemp -d "${TMPDIR:-/tmp}/rane-$SLUG-kit.XXXXXX") || exit 1
OUT=$WORK/$NAME
mkdir -p "$OUT"
RES=$OUT/results.txt
BG=                              # a background stream's pid, stopped on exit

# ---------------------------------------------------------------------------- helpers

# record <DONE|FAIL|SKIP> <step> <question IDs> <detail>: one result, printed and kept, and its time in
# steps.txt: the step's key, its section, its status (done, failed, not-run) and its seconds, as the Sixty-series
# kit's results.json names them, then its start and end. Its section is the kit's heading for its key's prefix
# (auto, phys: the automatic checks; guided: the steps for the tester; special: the special setups), so a step
# skipped early is in its own. A step began at the result before it. The steps that prompt the tester (act) are
# the time at the box: from the first response to a prompt (a change seen, an answer) to the last such step's
# end, so the wait for the tester to start isn't in it; the first prompt's time is kept apart.
T_MARK=$KIT_T0
PROMPTED=0
AT_BOX_P=; AT_BOX_T0=; AT_BOX_T1=
# responded: the tester has responded to a prompt (a change seen, an answer typed); the first one starts the
# time at the box.
# NOBODY: whether the last wait for the tester ran out (1), so nobody is there.
NOBODY=0
responded() { NOBODY=0; if [ $PROMPTED = 1 ] && [ -z "$AT_BOX_T0" ]; then AT_BOX_T0=$(date +%s); fi; return 0; }
record() {
    printf '%s\t%s\t%s\t%s\n' "$1" "$2" "$3" "$4" >> "$RES"
    printf '%-4s  %s (%s): %s\n' "$1" "$2" "$3" "$4" | wrap80
    local t st sec; t=$(date +%s)
    case $1 in DONE) st="done" ;; FAIL) st=failed ;; *) st=not-run ;; esac
    case $2 in guided.*) sec="Steps for the tester" ;; special.*) sec="Special setups" ;; *) sec="Automatic checks" ;; esac
    [ -f "$OUT/steps.txt" ] || printf 'key\tsection\tstatus\tseconds\tstart\tend\n' > "$OUT/steps.txt"
    printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$2" "$sec" "$st" $((t - T_MARK)) "$(date -r "$T_MARK" +%H:%M:%S)" "$(date -r "$t" +%H:%M:%S)" >> "$OUT/steps.txt"
    if [ $PROMPTED = 1 ]; then
        AT_BOX_T1=$t; PROMPTED=0
    fi
    T_MARK=$t
}
# act <id> <wait s> <change|answer> <EN> <ES>: a step's prompt, the instruction first, then its wait and id.
act() {
    local w
    PROMPTED=1
    [ -n "${AT_BOX_P:-}" ] || AT_BOX_P=$(date +%s)
    if [ "$UI_LANG" = es ]; then
        if [ "$3" = change ]; then w="espera hasta $2 s el cambio"; else w="espera hasta $2 s tu respuesta"; fi
        printf '>>> %s\n    (%s; %s)\n' "$5" "$w" "$1"
    else
        if [ "$3" = change ]; then w="waits up to $2 s for the change"; else w="waits up to $2 s for your answer"; fi
        printf '>>> %s\n    (%s; %s)\n' "$4" "$w" "$1"
    fi | wrap80
}
# ask <id> <EN> <ES>: ANSWER becomes the tester's first word, in lower case: y or n (s, si, sí and no in
# Spanish), A or B; ANSWER_ALL every word, in lower case. Both empty if they only pressed Return or nothing
# came in time.
ANSWER=
ANSWER_ALL=
ask() {
    act "$1" "$WAIT_S" answer "$2" "$3"
    ANSWER=
    if read -r -t "$WAIT_S" ANSWER; then responded; else ANSWER=; NOBODY=1; fi
    ANSWER_ALL=$(printf '%s' "$ANSWER" | tr '[:upper:]' '[:lower:]' | tr -s ' ' | sed 's/^ //; s/ $//')
    ANSWER=$(printf '%s' "$ANSWER_ALL" | awk '{ print $1 }')
    case "$ANSWER" in y | yes | s | si | sí | sÍ) ANSWER=yes ;; n | no) ANSWER=no ;; esac
}
# wait_until <seconds> <command...>: until the command succeeds, checked each second. 0 when it did, 1 when
# the time ran out, 2 when the tester typed n to skip.
wait_until() {
    local s=$1 t0=$SECONDS r0 k rc
    shift
    # The wait is in seconds gone, not turns of the loop: bash 3.2's read returns 1 both when its second runs
    # out and at the end of its input, and the check itself can take time.
    while [ $((SECONDS - t0)) -lt "$s" ]; do
        "$@" && { responded; return 0; }
        r0=$SECONDS
        read -r -t 1 k
        rc=$?
        if [ $rc = 0 ]; then case "$k" in n | N | no | NO) responded; return 2 ;; esac
        elif [ $SECONDS = "$r0" ]; then sleep 1; fi   # read returned at once (no terminal to read): wait the second anyway
    done
    NOBODY=1
    return 1
}
ver_ge() {   # <a> <b>: a is b or later (x.y.z)
    awk -v a="$1" -v b="$2" 'BEGIN { split(a, x, "."); split(b, y, ".")
        for (i = 1; i <= 3; i++) { if (x[i] + 0 > y[i] + 0) exit 0; if (x[i] + 0 < y[i] + 0) exit 1 } exit 0 }'
}
running() { pgrep -x "$1" >/dev/null 2>&1; }
# shellcheck disable=SC2329  # called through wait_until
not_running() { ! running "$1"; }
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
# The box on USB with its firmware running, from the USB registry: by bcdDevice > 0, or (USB_FIRMWARE=name)
# by a USB Product Name; never with bcdDevice USB_BOOT_BCD. Any of USB_ID_ALL's vendor and product pairs.
on_usb() {
    ioreg -p IOUSB -l -w0 2>/dev/null | awk -v ids="$USB_ID_ALL" -v fw="$USB_FIRMWARE" -v boot="$USB_BOOT_BCD" '
        BEGIN { k = split(ids, w, /[ \t]+/); for (i = 1; i < k; i += 2) want[w[i] " " w[i + 1]] = 1 }
        /\+-o /{ v = 0; p = 0; b = -1; n = 0 }
        /"idVendor" = /{ v = $NF } /"idProduct" = /{ p = $NF } /"bcdDevice" = /{ b = $NF } /"USB Product Name" = /{ n = 1 }
        ((v " " p) in want) && (fw == "name" ? n : b > 0) && (boot == "" || b != boot + 0) { f = 1 } END { exit !f }'
}
status() { "$PANEL" status 2>/dev/null; }
connected() { case $(status) in *"  USB Connected : YES"*) return 0 ;; esac; return 1; }   # the driver has the box
streaming() { case $(status) in *"  Streaming I/O : ACTIVE"*) return 0 ;; esac; return 1; }   # something streams through it
field() { status | sed -nE "s/^  $1 *: //p" | head -1; }
log_since() {   # <start> <pattern>: the driver's log lines since then that match, or that the log couldn't be read
    local l
    l=$(/usr/bin/log show --start "$1" --style compact --predicate "subsystem == \"$SUBSYS\"" 2>/dev/null) ||
        { echo "not known: the system log couldn't be read"; return 1; }
    printf '%s\n' "$l" | grep -E "$2" | sed -E "s/.*\\[$LOG_TAG\\] //"
}
now() { date '+%Y-%m-%d %H:%M:%S'; }
# The counts macOS keeps for the USB ports to the box (the diagnostic's probe_usb_ports), at the start and at the end: a
# connection that dropped in between shows, and on which port.
PORTS_START=
usb_ports_now() { /bin/bash "$HERE/${SLUG}diag.sh" --ports 2>/dev/null; }
ports_check() {
    local end one
    end=$(usb_ports_now)
    case $PORTS_START in "port of "*) ;; *) record SKIP auto.ports "$Q_CONN" "no counts at the start${PORTS_START:+: $PORTS_START}"; return ;; esac
    one=$(printf '%s\n' "$PORTS_START" | paste -sd';' - | sed 's/;/; /g')
    if [ "$end" = "$PORTS_START" ]; then record DONE auto.ports "$Q_CONN" "the same at the start and the end: $one"
    else record DONE auto.ports "$Q_CONN" "at the start: $one; at the end: $(printf '%s\n' "$end" | paste -sd';' - | sed 's/;/; /g')"; fi
}
# unplug_check: whether the box's USB connection held from BOX_SINCE, by the driver's log. Where it was disconnected more
# often than the steps asked for (UNPLUGS_ASKED, which a device block's step that asks for an unplug adds to), the tester is
# asked once whether they did it: only they can tell a pulled cable from a poor one.
BOX_SINCE=
UNPLUGS_ASKED=0
unplug_check() {
    local lines n
    lines=$(log_since "$BOX_SINCE" 'USB disconnected')
    case $lines in "not known: "*) record SKIP guided.unplugged "$Q_CONN" "$lines"; return ;; esac
    n=$(printf '%s' "$lines" | grep -c .)
    if [ "$n" -le "$UNPLUGS_ASKED" ]; then record DONE guided.unplugged "$Q_CONN" "no disconnect that no step asked for"; return; fi
    ask guided.unplugged "Did you unplug the $DEV? It was disconnected during the test. Type y or n." \
        "¿Has desconectado la $DEV? Se desconectó durante la prueba. Escribe s o n."
    case $ANSWER in yes | no) ;; *) ANSWER="no answer" ;; esac
    record DONE guided.unplugged "$Q_CONN" "disconnects: $n, asked for: $UNPLUGS_ASKED; the tester unplugged it: $ANSWER"
}
# heard_step: the last question, which isn't a test: where the tester heard about the project. HEARD is the answer as
# typed, for the summary: one line, with no control characters, cut at 300 characters; "" if it was skipped. It has no
# result, and its wait is in no step's time. Not asked where nobody is there.
HEARD=
LAST_QUESTION=0                  # 1 once the tests are over: a run stopped from there on isn't one ended early
heard_step() {
    local p=$AT_BOX_P line=""
    LAST_QUESTION=1
    if left_out heard || [ $NOBODY = 1 ]; then return 0; fi
    act guided.heard "$WAIT_S" answer "Optional: where did you hear about this project? Type your answer, or press Return to skip." \
        "Opcional: ¿dónde oíste hablar de este proyecto? Escribe tu respuesta, o pulsa Retorno para saltarla."
    IFS= read -r -t "$WAIT_S" line || line=""
    # iconv drops what isn't whole UTF-8, half a character at the cut included.
    line=$(printf '%s' "$line" | LC_ALL=C tr -d '\000-\037\177' | iconv -c -f UTF-8 -t UTF-8 2>/dev/null)
    [ ${#line} -le 300 ] || line="$(printf '%s' "${line:0:300}" | iconv -c -f UTF-8 -t UTF-8 2>/dev/null)..."
    case $line in *[![:space:]]*) HEARD=$line ;; esac
    AT_BOX_P=$p; PROMPTED=0; T_MARK=$(date +%s)
}
stop_bg() { if [ -n "$BG" ]; then kill "$BG" 2>/dev/null; wait "$BG" 2>/dev/null; BG=; fi; }
# mic.sh's prompt and its plain line.
mic_act() { act auto.microphone "$MIC_WAIT" answer "$1" "$2"; }
mic_say() { msg "$1" "$2"; }
# mic_check: macOS's permission for the microphone, and a first stream, before the steps that stream. STREAMS: whether they
# can (1), or why not; HEARS: whether what the panel says of the inputs is the box's (1), or silence that macOS put there (0).
STREAMS=1; HEARS=1
mic_check() {
    local why
    if mic_open "$PANEL" stream 1; then
        if [ "$FIRST_RC" = 0 ]; then record DONE auto.microphone - "$(mic_said)"
        else record FAIL auto.microphone - "$(mic_said)"; STREAMS="the stream didn't start: $FIRST_SAID"; fi
        return
    fi
    record SKIP auto.microphone - "$(mic_said)"
    if [ "$MIC" = undecided ]; then
        STREAMS="macOS's question about the microphone wasn't answered, so no stream can start"
        why=$(mic_why "the kit" it)
        msg "$why" "La pregunta de macOS sobre el micrófono quedó sin respuesta, así que no se puede abrir el audio. Vuelve a ejecutar el kit y haz clic en Permitir (u OK) cuando macOS pregunte."
    else
        HEARS=0
        msg "macOS has refused the microphone to the app running the kit, so everything it records is silence: the steps that measure a recording are skipped. To include them, turn on Terminal in System Settings → Privacy & Security → Microphone, quit Terminal, and run the kit again." \
            "macOS ha negado el micrófono a la app que ejecuta el kit, así que todo lo que graba es silencio: se saltan los pasos que miden una grabación. Para incluirlos, activa Terminal en Ajustes del Sistema → Privacidad y seguridad → Micrófono, cierra Terminal y vuelve a ejecutar el kit."
    fi
}

# ---------------------------------------------------------------------------- the end: summary and zip

finish() {
    trap - INT TERM; trap '' HUP
    stop_bg
    ports_check
    # shellcheck disable=SC1010  # done: the count of steps done, a name here, not the keyword
    local done fail skip t1 at
    # The run's times, for tools/timings.sh and the summary: `key value` lines, a time as HH:MM:SS then
    # seconds since the run's start.
    t1=$(date +%s)
    {
        echo "# the test kit's timings (tools/timings.sh reads them): a time as HH:MM:SS, then seconds since run_start"
        echo "run_start $START 0"
        [ -n "$AT_BOX_P" ] && echo "at_box_prompt_seconds $((AT_BOX_P - KIT_T0))"
        if [ -n "$AT_BOX_T0" ] && [ -n "$AT_BOX_T1" ]; then
            echo "at_box_start $(date -r "$AT_BOX_T0" +%H:%M:%S) $((AT_BOX_T0 - KIT_T0))"
            echo "at_box_end $(date -r "$AT_BOX_T1" +%H:%M:%S) $((AT_BOX_T1 - KIT_T0))"
            echo "at_box_seconds $((AT_BOX_T1 - AT_BOX_T0))"
            echo "at_box_wait_seconds $((AT_BOX_T0 - AT_BOX_P))"
        fi
        echo "run_end $(date -r "$t1" +%H:%M:%S) $((t1 - KIT_T0))"
        echo "run_seconds $((t1 - KIT_T0))"
        echo "config $DEV, $(device_config); driver ${DRV_VER:-none}, kit $KIT_VERSION; macOS $(sw_vers -productVersion), $(uname -m), $(sysctl -n hw.model 2>/dev/null)"
    } > "$OUT/timings.txt"
    # The whole run, and the time with the box from the tester's first change to the last step, in minutes.
    all=$(awk -v s=$((t1 - KIT_T0)) 'BEGIN { printf "%.1f", s / 60 }')
    at=$([ -n "$AT_BOX_T0" ] && [ -n "$AT_BOX_T1" ] && awk -v s=$((AT_BOX_T1 - AT_BOX_T0)) 'BEGIN { printf "%.1f", s / 60 }')
    done=$(grep -c '^DONE' "$RES" 2>/dev/null); fail=$(grep -c '^FAIL' "$RES" 2>/dev/null); skip=$(grep -c '^SKIP' "$RES" 2>/dev/null)
    {
        printf '\n== Summary\n'
        printf 'Done: %s   Failed: %s   Skipped: %s\n' "${done:-0}" "${fail:-0}" "${skip:-0}"
        if [ "${fail:-0}" != 0 ]; then printf 'Failed:\n'; awk -F'\t' '$1 == "FAIL" { print "  " $2 ": " $4 }' "$RES"; fi
        if [ "${skip:-0}" != 0 ]; then printf 'Skipped:\n'; awk -F'\t' '$1 == "SKIP" { print "  " $2 ": " $4 }' "$RES"; fi
        printf 'Not asked (special setups or unsafe): %s\n' "$NOT_ASKED"
        [ -z "$HEARD" ] || printf 'Heard about the project: %s\n' "$HEARD"
        if [ -n "$at" ]; then
            msg "Time: $all min in all; $at min of it with the $DEV." "Tiempo: $all min en total; $at min de ellos con la $DEV."
        else
            msg "Time: $all min in all." "Tiempo: $all min en total."
        fi
        printf 'Configuration: %s, %s; driver %s, kit %s; macOS %s (%s), %s, %s\n' "$DEV" "$(device_config)" \
            "${DRV_VER:-none}" "$KIT_VERSION" "$(sw_vers -productVersion)" "$(sw_vers -buildVersion)" "$(uname -m)" \
            "$(sysctl -n hw.model 2>/dev/null)"
    } | tee -a "$RES" | wrap80   # the file keeps each line whole
    echo ""
    msg "Collecting the diagnostic for the results..." "Recogiendo el diagnóstico para los resultados..."
    /bin/bash "$HERE/${SLUG}diag.sh" --out "$OUT" --since "$START" > /dev/null
    local shown zip="$HOME/Desktop/$NAME.zip"
    if (cd "$WORK" && zip -qr "$zip" "$NAME"); then
        shown=$(keep "$zip")
        msg "Your results: $shown" "Tus resultados: $shown"
        msg "Attach that zip to a new issue (the \"$DEV test report\" form):" \
            "Adjunta ese zip a un issue nuevo (el formulario \"$DEV test report\"):"
        msg "  https://github.com/$REPO/issues/new/choose" "  https://github.com/$REPO/issues/new/choose"
        rm -rf "${WORK:?}"
        # A Finder window on the Desktop with the zip selected, said before it opens, so the tester sees which
        # file to attach.
        msg "A Finder window opens with the zip selected." "Se abre una ventana del Finder con el zip seleccionado."
        open -R "$zip" 2>/dev/null || true
    else
        msg "The zip couldn't be written; the results are in $OUT" "No se pudo escribir el zip; los resultados están en $OUT"
    fi
    exit 0
}
# Ended early, by Control-C or a closed window (HUP): the results so far, and the zip. With the window closed there is
# nothing to print to or read from; and a second HUP, to this or to what finish runs, is ignored, or it would end them
# before the zip.
# shellcheck disable=SC2329  # called by the traps
stopped() {   # <what happened>
    trap '' HUP
    echo ""; msg "Stopped: writing the results so far." "Detenido: escribiendo los resultados hasta ahora."
    [ "$LAST_QUESTION" = 1 ] || record SKIP kit.stopped - "$1 before the run's end"
    finish
}
trap 'stopped "the run was stopped"' INT TERM
trap 'exec < /dev/null > /dev/null 2>&1; stopped "the window was closed"' HUP

# ---------------------------------------------------------------------------- automatic checks

msg "== Automatic checks (nothing to do yet)" "== Comprobaciones automáticas (aún no hay que hacer nada)"
record DONE auto.mac "$Q_MAC" "macOS $(sw_vers -productVersion) ($(sw_vers -buildVersion)), $(uname -m), $(sysctl -n hw.model 2>/dev/null)"

# Nothing if there is no driver: macOS 12's plutil prints why it failed where the version would be.
DRV_VER=$(plutil -extract CFBundleVersion raw -o - "$DRIVER_PLIST" 2>/dev/null) || DRV_VER=
PANEL_VER=$("$PANEL" --version 2>/dev/null | awk '{ print $2 }')
if [ -z "$DRV_VER" ] || [ -z "$PANEL_VER" ]; then
    record SKIP auto.driver - "the driver isn't installed"
    msg "Install the driver first (Install.command), then run this again." \
        "Instala antes el driver (Instalar.command) y vuelve a ejecutar esto."
    finish
fi
record DONE auto.driver - "driver $DRV_VER, panel $PANEL_VER, kit $KIT_VERSION"
NEW=0
ver_ge "$DRV_VER" "$NEEDS" && ver_ge "$PANEL_VER" "$NEEDS" && NEW=1

# The process macOS runs the driver in, "Core Audio Driver (<bundle>)": with none, the driver isn't loaded.
if pgrep -f "^Core Audio Driver \\($HOST_BUNDLE\\)\$" >/dev/null 2>&1; then record DONE auto.host - "the driver is loaded, in its own process"
else record FAIL auto.host - "the driver is installed, but macOS isn't running it: no \"Core Audio Driver ($DRIVER_BUNDLE)\" process"; fi

if ! on_usb; then
    echo ""
    act phys.connect "$WAIT_S" change "$CONNECT_EN Or type n to skip." "$CONNECT_ES O escribe n para saltar."
    wait_until "$WAIT_S" on_usb; rc=$?
    if [ $rc != 0 ]; then
        if [ $rc = 2 ]; then why="skipped by the tester"; else why="no $DEV seen on USB within ${WAIT_S} s"; fi
        record SKIP phys.connect - "$why"
        for s in "${NO_BOX_STEPS[@]}"; do record SKIP "${s%% *}" "${s#* }" "no $DEV connected"; done
        finish
    fi
    sleep 3   # the driver opens the box
fi

PORTS_START=$(usb_ports_now)
BOX_SINCE=$(now)

# The box's USB identity and link, from the registry; the serial only as SERIAL_ALL or other.
ID=$(ioreg -p IOUSB -l -w0 2>/dev/null | awk -v ids="$USB_ID_ALL" -v all="$SERIAL_ALL" '
    BEGIN { k = split(ids, w, /[ \t]+/); for (i = 1; i < k; i += 2) want[w[i] " " w[i + 1]] = 1 }
    /\+-o / { if ((v " " p) in want) { found = 1; exit } v = 0; p = 0; b = ""; prod = ""; ser = ""; sp = "" }
    /"idVendor" = / { v = $NF } /"idProduct" = / { p = $NF } /"bcdDevice" = / { b = $NF }
    /"(USB Product Name|kUSBProductString)" = / { prod = $0; sub(/.*= /, "", prod) }
    /"(USB Serial Number|kUSBSerialNumberString)" = / { ser = $0; sub(/.*= /, "", ser); ser = (ser == "\"" all "\"") ? all : "other" }
    /"Device Speed" = / { sp = $NF }
    END { if (found || ((v " " p) in want)) printf "product ID %d, bcdDevice 0x%04x, product %s, serial %s, registry speed %s", p, b, prod, ser, sp }')
CFG_LINK=$(field 'USB Link')
record DONE auto.usb "$Q_USB" "${ID:-not found in the registry}; the box's link (0x0a): ${CFG_LINK:-not known}"

# What the box reports, through the driver, which may still be opening it. On USB, but the driver doesn't have it: there is
# nothing to read.
t0=$SECONDS
until connected || [ $((SECONDS - t0)) -ge 10 ]; do sleep 1; done
if connected; then device_auto
else
    for s in "${NO_BOX_STEPS[@]}"; do
        [ "${s%% *}" != auto.status ] || record FAIL auto.status "${s#* }" "the $DEV is on USB, but the driver doesn't have it"
    done
fi

if [ $NEW = 1 ]; then
    if connected; then mic_check; fi
    t0=$(now); streamed=1
    if [ "$STREAMS" != 1 ]; then
        streamed=0
        record SKIP auto.stream "$Q_STREAM" "$STREAMS"
    elif "$PANEL" stream 10 > "$OUT/stream-silence.txt" 2>&1; then
        said=$(tail -1 "$OUT/stream-silence.txt")
        [ $HEARS = 1 ] || said="the inputs not read: macOS refused the microphone"
        record DONE auto.stream "$Q_STREAM" "10 s of silence through the driver; $said"
    else
        streamed=0
        record FAIL auto.stream "$Q_STREAM" "the stream didn't run: $(tail -1 "$OUT/stream-silence.txt")"
    fi
    # The capture pad byte, if the box's samples have one: the driver logs one line at the stream's stop if
    # any sample's pad byte wasn't 0.
    if [ -n "$Q_PAD" ] && [ $streamed = 0 ]; then record SKIP auto.padbyte "$Q_PAD" "the stream didn't run"
    elif [ -n "$Q_PAD" ]; then
        sleep 2
        pad=$(log_since "$t0" 'non-zero pad byte' | tail -1)
        record DONE auto.padbyte "$Q_PAD" "${pad:-no capture sample had a non-zero pad byte}"
    fi
else
    record SKIP auto.stream "$Q_STREAM" "the installed driver ($DRV_VER) is older than $NEEDS: install this download's driver"
fi

# ---------------------------------------------------------------------------- steps for the tester

echo ""
msg "== A few steps for you. Each one waits. Press Return without typing anything to skip a question." \
    "== Unos pasos para ti. Cada uno espera. Pulsa Retorno sin escribir nada para saltar una pregunta."

tone_step() {   # <step id> <question IDs>
    [ "$STREAMS" = 1 ] || { record SKIP "$1" "$2" "$STREAMS"; return; }
    "$PANEL" stream "$WAIT_S" "$TONE_PAIR" > "$OUT/$1.txt" 2>&1 &
    BG=$!
    ask "$1" "$TONE_EN" "$TONE_ES"
    local a=$ANSWER rc
    kill -INT "$BG" 2>/dev/null; wait "$BG"; rc=$?; BG=
    if [ "$rc" != 0 ] && [ "$rc" != 130 ]; then
        record FAIL "$1" "$2" "the tone's stream stopped: $(tail -1 "$OUT/$1.txt")"
    elif [ "$a" = yes ] || [ "$a" = no ]; then
        record DONE "$1" "$2" "heard the tone: $a"
    else
        record SKIP "$1" "$2" "no answer"
    fi
}
if left_out listening; then record SKIP guided.tone "$Q_TONE" "left out: the loopback cable is in, so there is nothing to hear"
elif [ $NEW = 1 ]; then tone_step guided.tone "$Q_TONE"; else record SKIP guided.tone "$Q_TONE" "the installed driver is older than $NEEDS"; fi

device_guided

# serato_check: what each deck shows as Serato opens (issue #56), then a track for about a minute, with the capture gaps the driver
# logs in it, then what the box asks besides (serato_more). With the loopback cable in (left_out listening) there's no mixer to
# hear it on and no timecode: a deck in INT plays by itself, and the screen shows it. The answers count only if Serato had a
# stream on the box, which it opens by itself: without one, whatever played wasn't through it. The driver logs a stream's
# start, but not a second app's, so one still running counts too.
serato_check() {   # <when Serato was opened>
    local t0=$1 s0 seen launch played gaps said MORE=""
    ask guided.serato "When Serato's decks appear, type what each shows, $SERATO_DECKS_EN: REL, ABS, INT or THRU (for example: rel thru)." \
        "Cuando aparezcan los decks de Serato, escribe lo que muestra cada uno, $SERATO_DECKS_ES: REL, ABS, INT o THRU (por ejemplo: rel thru)."
    sleep 1
    seen=$(log_since "$t0" 'Streaming started|Streaming stopped|thru restored|Decks routed' | head -4 | tr '\n' ';')
    case "$ANSWER" in rel | abs | int | thru) launch=$ANSWER_ALL ;; *) launch="" ;; esac
    t0=$(now); s0=$SECONDS
    if left_out listening; then
        ask guided.serato.play "Play any track on a deck in INT for about a minute. Then type y if it kept moving on screen, n if it didn't." \
            "Pon cualquier pista en un deck en INT durante un minuto más o menos. Después escribe s si siguió moviéndose en la pantalla, n si no."
    else
        ask guided.serato.play "Play any track through the $DEV for about a minute. Then type y if it played cleanly, n if it didn't." \
            "Pon cualquier pista por la $DEV durante un minuto más o menos. Después escribe s si sonó bien, n si no."
    fi
    case "$ANSWER" in yes | no) played=$ANSWER ;; *) played="" ;; esac
    gaps=$(log_since "$t0" 'ms not captured' | head -3 | tr '\n' ';')
    s0=$((SECONDS - s0))
    serato_more
    if [ -z "$launch$played$MORE" ]; then record SKIP guided.serato SERATO-01 "no answer (driver: ${seen:-nothing logged})"; return; fi
    said="decks at launch: ${launch:-no answer}; driver: ${seen:-nothing logged}; a track, $s0 s: ${played:+clean: }${played:-no answer}; capture gaps: ${gaps:-none logged}${MORE:+; $MORE}"
    if [ -n "$(log_since "$1" 'Streaming started')" ] || streaming; then record DONE guided.serato SERATO-01 "$said"
    elif connected; then record FAIL guided.serato SERATO-01 "Serato opened no stream on the $DEV, so nothing played through it; $said"
    else record SKIP guided.serato SERATO-01 "the $DEV wasn't connected; $said"; fi
}

# Serato DJ Pro 2.5.5 (SERATO-01): its copy, found by bundle ID whatever its name (serato_copies), is opened here, or by the
# tester if macOS doesn't open it, and its version checked; serato_check then asks its questions. A copy already running
# quits first, so the launch is seen.
serato_step() {
    local copies c name ver rc from_en from_es opened
    # The copy of 2.5.5; none: say so, with the versions found.
    copies=$(serato_copies)
    c=$(serato_pick "$copies" 2.5.5)
    if [ -z "$c" ]; then
        record SKIP guided.serato SERATO-01 "no copy of Serato DJ Pro 2.5.5 on this Mac$([ -z "$copies" ] ||
            printf ' (found: %s)' "$(printf '%s\n' "$copies" | cut -f1 | paste -sd, - | sed 's/,/, /g')")"
        return
    fi
    name=$(basename "$c" .app)
    if running "$SERATO_EXE"; then
        act guided.serato.quit "$WAIT_S" change "Quit Serato DJ Pro. Or type n to skip the Serato step." \
            "Cierra Serato DJ Pro. O escribe n para saltar el paso de Serato."
        if ! wait_until "$WAIT_S" not_running "$SERATO_EXE"; then record SKIP guided.serato SERATO-01 "Serato not quit"; return; fi
    fi
    # Open the 2.5.5 copy, unless a copy is open; another version answers nothing for SERATO-01.
    opened=$(now)
    if ! running "$SERATO_EXE"; then
        from_en=$(serato_from "$c" en); from_es=$(serato_from "$c" es)
        msg "Opening $name $from_en." "Abriendo $name $from_es."
        rc=1
        if open "$c"; then wait_until 60 running "$SERATO_EXE"; rc=$?; fi
        if [ $rc = 2 ]; then record SKIP guided.serato SERATO-01 "skipped by the tester"; return; fi
    fi
    if ! running "$SERATO_EXE"; then
        act guided.serato.open "$WAIT_S" change "Open $name $(serato_from "$c" en). Or type n to skip." \
            "Abre $name $(serato_from "$c" es). O escribe n para saltar."
        if ! wait_until "$WAIT_S" running "$SERATO_EXE"; then record SKIP guided.serato SERATO-01 "Serato not opened"; return; fi
    fi
    ver=$(serato_running | cut -f1)
    if [ "$ver" != 2.5.5 ]; then record SKIP guided.serato SERATO-01 "Serato DJ Pro ${ver:-(version not known)} was opened, not 2.5.5"; return; fi
    serato_check "$opened"
}
if left_out serato; then record SKIP guided.serato SERATO-01 "left out of this run"; else serato_step; fi

# ---------------------------------------------------------------------------- optional: special setups

device_special

unplug_check

heard_step

finish
