#!/bin/bash
# kittest.sh: the shared test-kit code and validate's checks, with stand-ins: no box, no app opened, no
# audio, nothing installed. The device's names come from tools/device.sh. Prints PASS or FAIL per case and "kittest: PASS" or "kittest: FAIL (<n>)"; exit 0 or 1.
#   1. Serato DJ Pro: the kit's, the diagnostic's and validate's copies of the finder are the same; the finder on
#      fixture app bundles; the kit's Serato step (serato_step), its questions (serato_check) and the box's own (serato_more);
#      the diagnostic's list; validate's Serato step.
#   2. validate's check of the driver's log (check_driver_log, with tools/stoplog.sh) on made-up logs.
#   3. The kit and the diagnostic find tools/device.sh in a checkout and in the download's folder, and stop with one
#      line, in English or Spanish, without it. Only the kit's opening lines run, up to its helpers.
#   4. The whole kit on stand-ins, its window closed at a question: the zip is made, and nothing is left running.
# Every function this file defines stands in for one that the code it evals calls (SC2329), and `[ ... ]; ok $?` passes
# a test's status to ok() on purpose (SC2319): both throughout.
# shellcheck disable=SC2329,SC2319
R=$(cd "$(dirname "$0")/../.." && pwd)
[ -r "$R/tools/device.sh" ] && [ -r "$R/tools/facts.sh" ] || { echo "kittest: no tools/device.sh or tools/facts.sh"; exit 1; }
. "$R/tools/device.sh"
. "$R/tools/facts.sh"
KIT=$R/tools/kit/${SLUG}kit.sh; DIAG=$R/tools/kit/${SLUG}diag.sh; V=$R/tools/validate.sh; H=$R/tools/hwtest.sh
for f in "$KIT" "$DIAG" "$V" "$H"; do [ -f "$f" ] || { echo "kittest: no $f"; exit 1; }; done
# The fixtures live in a .noindex folder, so Spotlight never indexes their bundles (a tester's kit on this Mac
# would list them), and go when the test ends.
D=$(mktemp -d "${TMPDIR:-/tmp}/kittest.XXXXXX") || exit 1; trap 'rm -rf "$D"' EXIT; F=$D/fixtures.noindex
mkdir -p "$F/home/Applications" "$F/bin" "$F/Downloads" "$D/logs"
fails=0
ok() { if [ "$1" = 0 ]; then echo "PASS  $2"; else echo "FAIL  $2"; fails=$((fails + 1)); fi; }
# fits80: whether no line it reads is over 80 columns, but for one that's a single word, as an address is never cut. A
# terminal's recording has carriage returns, and accented letters are more than one byte.
fits80() { LC_ALL=C awk '{ gsub(/\r/, ""); gsub(/[\200-\277]/, ""); sub(/ +$/, ""); t = $0; sub(/^ +/, "", t); if (length($0) > 80 && t ~ / /) { print "over 80 columns: " $0; bad = 1 } } END { exit bad }'; }
block() { sed -n '/^# =====/,/^# =====/p' "$1"; }

# ---------------------------------------------------------------------------- 1. Serato DJ Pro

app() {   # <path.app> <bundle id> <version>
    mkdir -p "$1/Contents/MacOS"; local p="$1/Contents/Info.plist"
    plutil -create xml1 "$p"; plutil -insert CFBundleIdentifier -string "$2" "$p"; plutil -insert CFBundleShortVersionString -string "$3" "$p"
}
A=$F/home/Applications
app "$A/_Serato DJ Pro 2.5.5.app" com.serato.seratodj 2.5.5
app "$A/Serato DJ Pro.app" com.serato.seratodj 9.9.9
app "$A/Older/Serato DJ Pro 2.app" com.serato.seratodj 2.4.0
app "$A/Another App.app" com.example.other 1.0
app "$F/Downloads/Serato copy.app" com.serato.seratodj 2.5.5
# Stand-ins: Spotlight knows only the copy in Downloads; one Serato process, its executable in OPENED.
printf '%s\n' '#!/bin/bash' "echo \"$F/Downloads/Serato copy.app\"" > "$F/bin/mdfind"
# shellcheck disable=SC2016  # the stand-in's own lines, not expanded
printf '%s\n' '#!/bin/bash' '[ -n "$OPENED" ] && echo 4242' > "$F/bin/pgrep"
# shellcheck disable=SC2016  # the stand-in's own lines, not expanded
printf '%s\n' '#!/bin/bash' 'echo "$OPENED/Contents/MacOS/Serato DJ Pro"' > "$F/bin/ps"
chmod +x "$F/bin/"*
REAL_HOME=$HOME; export PATH="$F/bin:$PATH" HOME=$F/home

# The finder's helpers, from their comment to serato_from's end: the same text in the kit, the diagnostic and
# validate.
helpers() { awk '/^# Serato DJ Pro.s copies on this Mac/ { on = 1 } on { print } on && /^serato_from\(\)/ { f = 1 } f && /^}/ { exit }' "$1"; }
cmp -s <(helpers "$KIT") <(helpers "$DIAG"); ok $? "the kit's and the diagnostic's Serato helpers are the same"
cmp -s <(helpers "$KIT") <(helpers "$V"); ok $? "validate's Serato helpers are the kit's"

# serato_copies: the four Serato copies (one from Spotlight only), not the other app; the version first.
eval "$(helpers "$KIT")"; SERATO_DIRS=("$HOME/Applications")
out=$(serato_copies | sort)
want=$(printf '%s\t%s\n' 2.4.0 "$A/Older/Serato DJ Pro 2.app" 2.5.5 "$A/_Serato DJ Pro 2.5.5.app" 2.5.5 "$F/Downloads/Serato copy.app" 9.9.9 "$A/Serato DJ Pro.app" | sort)
[ "$out" = "$want" ]; ok $? "serato_copies: 4 copies by bundle ID, renamed, in a folder and from Spotlight; not another app's"
[ "$(serato_from "$A/_Serato DJ Pro 2.5.5.app" en)" = "from Applications" ] && [ "$(serato_from "$F/Downloads/x.app" en)" = "from $F/Downloads" ] &&
    [ "$(serato_from "$HOME/Music/x.app" es)" = "desde ~/Music" ]; ok $? "serato_from: Applications, else the folder (~ for the home folder)"
[ "$(serato_pick "$(serato_copies)" 2.5.5)" = "$A/_Serato DJ Pro 2.5.5.app" ] && [ -z "$(serato_pick "$(serato_copies)" 3.0.0)" ]
ok $? "serato_pick: the copy in Applications before Spotlight's in Downloads; none for a version not there"
out=$(OPENED="$A/Serato DJ Pro.app" serato_running); [ "$out" = "$(printf '9.9.9\t%s' "$A/Serato DJ Pro.app")" ]; ok $? "serato_running: the running copy's version and path"
out=$(OPENED='' serato_running); [ $? = 1 ] && [ -z "$out" ]; ok $? "serato_running: none running, status 1"

# The kit's Serato step (serato_step, in its body); its questions (serato_check) are a stand-in here that records
# CHECKED. kit_step <OPENED> [<running>] [<opens>]: the prompts and result; <running> 1: a copy is open before the step
# (the stand-in running() says so until the quit prompt); <opens> no: macOS doesn't open it, so the tester does.
# shellcheck disable=SC2034  # the names are for the code eval'd here
kit_step() {
    ( eval "$(helpers "$KIT")"; SERATO_DIRS=("$HOME/Applications")
      eval "$(sed -n '/^serato_step() {/,/^}/p' "$KIT")"
      RUNNING=${2:-0}
      now() { echo T; }; serato_check() { [ "$1" = T ] && echo "CHECKED"; }   # given the time before Serato was opened
      act() { echo "ACT $1 | $4 | $5"; case $1 in guided.serato.quit) RUNNING=0 ;; guided.serato.open) RUNNING=1 ;; esac; return 0; }
      msg() { echo "SAY $1 | $2"; }; OPENS=${3:-yes}; open() { echo "OPEN ${1#"$HOME"/}"; [ "$OPENS" = yes ] && RUNNING=1; }
      record() { echo "RECORD $1 $2 $3 | $4"; }
      wait_until() { shift; "$@"; }; not_running() { ! running; }; running() { [ "$RUNNING" = 1 ]; }; sleep() { :; }
      WAIT_S=3; OPENED=$1; export OPENED; serato_step )
}
block "$KIT" | grep -q '^serato_more() {'; ok $? "kit: the device block has serato_more"
[ "$(grep -c '; else serato_step; fi$' "$KIT")" = 1 ]; ok $? "kit: the body runs serato_step once"
# The automatic checks on a panel that says whether the driver has the box, and whose stream runs or not: what the box
# reports, and what a stream's samples held, are read only where there was a box and a stream.
# shellcheck disable=SC2034  # the names are for the code eval'd here
kit_auto() {   # <connected: yes or no> <the stream's status>
    ( HAS=$1; RC=$2; STREAMS=1; HEARS=1; mic_check() { :; }; NEW=1; NEEDS=1; Q_STREAM=ID-1; Q_PAD=ID-2; OUT=$D; NO_BOX_STEPS=("auto.usb ID-3" "auto.status ID-4 ID-5" "guided.tone ID-6")
      connected() { [ "$HAS" = yes ]; }; t0=$SECONDS; device_auto() { echo "RECORD DONE auto.status"; }; now() { echo T; }; sleep() { SECONDS=$((SECONDS + 1)); }
      panel() { return "$RC"; }; PANEL=panel; log_since() { :; }; record() { echo "RECORD $1 $2 $3 | $4"; }
      eval "$(sed -n '/^until connected || /,/^# -*- steps for the tester$/p' "$KIT")" )
}
out=$(kit_auto yes 0); [ "$(echo "$out" | grep -c '^RECORD DONE ')" = 3 ] && ! echo "$out" | grep -qE '^RECORD (FAIL|SKIP)'; ok $? "kit: the driver has the box, a stream: all DONE"
out=$(kit_auto no 1)
echo "$out" | grep -q "^RECORD FAIL auto.status ID-4 ID-5 | the $DEV is on USB, but the driver doesn't have it" && echo "$out" | grep -q '^RECORD FAIL auto.stream ' &&
    echo "$out" | grep -q "^RECORD SKIP auto.padbyte ID-2 | the stream didn't run" && ! echo "$out" | grep -q '^RECORD DONE'; ok $? "kit: on USB but not with the driver, no stream: nothing DONE"
# macOS's permission for the microphone: what the kit says, and what its steps that stream then record. kit_mic <macOS's
# answer: 0 undecided, 1 restricted, 2 refused, 3 allowed, x none> <what the prompt makes it> [<the streams' status>]: the
# answer is in a file, and a stream's start is held while it's 0. The tone's step after it, which asks nothing where no
# stream can start.
# shellcheck disable=SC2034  # the names are for the code eval'd here
kit_mic() {
    ( echo "$1" > "$D/mic"; THEN=$2; RC=${3:-0}; UI_LANG=${4:-en}; NEW=1; NEEDS=1; Q_STREAM=ID-1; Q_PAD=ID-2; Q_TONE=ID-3; OUT=$D; NO_BOX_STEPS=(); TMPDIR=$D; BG=""
      . "$R/tools/mic.sh"; MIC_WAIT=20
      osascript() { cat "$D/mic"; }; sleep() { SECONDS=$((SECONDS + 1)); command sleep 0.05; }; t0=$SECONDS
      eval "$(sed -n '/^mic_act() {/,/^tone_step/p' "$KIT" | sed -n '/^mic_act() {/,/^}$/p')"
      act() { echo "ACT $1 $2 | $4 | $5"; [ "$THEN" = - ] || echo "$THEN" > "$D/mic"; }; msg() { if [ "$UI_LANG" = es ]; then echo "SAY $2"; else echo "SAY $1"; fi; }
      connected() { :; }; device_auto() { :; }; now() { echo T; }; log_since() { :; }; record() { echo "RECORD $1 $2 $3 | $4"; }
      panel() { while [ "$(cat "$D/mic")" = 0 ]; do command sleep 0.05; done; echo "   1 s  inputs (dBFS):  A silent"; return "$RC"; }; PANEL=panel
      eval "$(sed -n '/^until connected || /,/^# -*- steps for the tester$/p' "$KIT")"
      eval "$(sed -n '/^tone_step() {/,/^}$/p' "$KIT")"; TONE_PAIR=x TONE_EN=T TONE_ES=T; ask() { echo "ASK $1"; ANSWER=yes; }; tone_step guided.tone ID-3 )
}
out=$(kit_mic 3 -); ! echo "$out" | grep -qE '^(ACT|SAY)' && echo "$out" | grep -q '^RECORD DONE auto.microphone - | allowed; the first stream started in about [0-9]* s$' && echo "$out" | grep -q '^RECORD DONE auto.stream .*A silent$' &&
    echo "$out" | grep -q '^RECORD DONE guided.tone '; ok $? "kit: the microphone allowed: nothing said, the first stream timed"
out=$(kit_mic 0 3); [ "$(echo "$out" | grep -c '^ACT ')" = 1 ] && [ "$(echo "$out" | head -1)" = "ACT auto.microphone 20 | When macOS asks about the microphone, click Allow (or OK): macOS treats the $DEV's input as one. | Cuando macOS pregunte por el micrófono, haz clic en Permitir (u OK): macOS trata la entrada de la $DEV como uno." ] &&
    echo "$out" | grep -q '^RECORD DONE auto.microphone - | undecided, then allowed after [0-9]* s; the first stream started ' && echo "$out" | grep -q '^RECORD DONE auto.stream '; ok $? "kit: the microphone undecided: announced before the first stream, then every step"
for a in "2 -" "1 -" "0 2"; do
    # shellcheck disable=SC2086  # a: kit_mic's arguments
    out=$(kit_mic $a); echo "$out" | grep -q '^RECORD SKIP auto.microphone ' && echo "$out" | grep -q '^SAY macOS has refused the microphone .* turn on Terminal in System Settings ' &&
        echo "$out" | grep -q '^RECORD DONE auto.stream .*the inputs not read: macOS refused the microphone$' && ! echo "$out" | grep -q 'A silent' && echo "$out" | grep -q '^ASK guided.tone$'
    ok $? "kit: the microphone refused or restricted ($a): said, no silence recorded as the inputs', the tone still asked about"
done
kit_mic 2 - 0 es | grep -q '^SAY macOS ha negado el micrófono .* activa Terminal en Ajustes del Sistema '; ok $? "kit: the microphone refused, said in Spanish"
out=$(kit_mic 0 -); echo "$out" | grep -q '^RECORD SKIP auto.microphone - | undecided, no answer in ' && echo "$out" | grep -q '^RECORD SKIP auto.stream .*wasn.t answered' && echo "$out" | grep -q '^RECORD SKIP guided.tone ' && ! echo "$out" | grep -q '^ASK'
ok $? "kit: the microphone's question never answered: no stream, and the tone isn't asked about"
out=$(kit_mic x -); echo "$out" | grep -q '^SAY If macOS asks about the microphone, click Allow (or OK)' && ! echo "$out" | grep -q '^ACT' && echo "$out" | grep -q '^RECORD DONE auto.microphone - | not known; the first stream ' && echo "$out" | grep -q '^RECORD DONE auto.stream .*A silent$'
ok $? "kit: macOS gives no answer: said that it may ask, then every step"
out=$(kit_mic 3 - 1); echo "$out" | grep -q "^RECORD FAIL auto.microphone - | allowed; the first stream didn't start " && echo "$out" | grep -q "^RECORD SKIP guided.tone ID-3 | the stream didn't start: " && ! echo "$out" | grep -q '^ASK'
ok $? "kit: a stream that doesn't start: FAIL, and the tone isn't asked about"
# The last question: <what is typed> [<whether the wait before it ran out>] [<left out>]: its prompt, then its line in the
# summary, as finish prints it.
# shellcheck disable=SC2034  # the names are for the code eval'd here
kit_heard() {
    ( eval "$(sed -n '/^HEARD=$/,/^}$/p' "$KIT")"; NOBODY=${2:-0}; OUTS=${3:-}; WAIT_S=5; AT_BOX_P=""; PROMPTED=0
      left_out() { [ "$1" = "$OUTS" ]; }; act() { AT_BOX_P=1; PROMPTED=1; echo "ACT $1 | $4 | $5"; }; record() { echo "RECORD $*"; }
      heard_step < <(printf '%b' "$1"); eval "$(grep 'Heard about the project' "$KIT")"; echo "[$AT_BOX_P$PROMPTED$LAST_QUESTION]" )
}
said="A \"friend\" 'n' \\ back|slash \$(id) \`id\` %s, a café, señor 🎧"
out=$(kit_heard "$(printf '%s' "$said" | sed 's/\\/\\\\/g')\t\033[31m\a\nFAIL\tsecond line\n")
[ "$(echo "$out" | sed -n 2,3p)" = "Heard about the project: ${said}[31m
[01]" ] && [ "$(echo "$out" | wc -l | tr -d ' ')" = 3 ]; ok $? "kit: where they heard of the project: kept as typed, on one line, no control characters"
[ "$(echo "$out" | head -1)" = "ACT guided.heard | Optional: where did you hear about this project? Type your answer, or press Return to skip. | Opcional: ¿dónde oíste hablar de este proyecto? Escribe tu respuesta, o pulsa Retorno para saltarla." ]; ok $? "kit: the last question, in English and Spanish"
out=$(kit_heard "$(printf 'ñ%.0s' $(seq 400))\n" | sed -n 2p); [ "${#out}" -le 700 ] && [ "$(printf '%s' "$out" | grep -o ñ | grep -c .)" -ge 150 ] && case $out in *...) true ;; *) false ;; esac && printf '%s' "$out" | iconv -f UTF-8 -t UTF-8 > /dev/null 2>&1
ok $? "kit: a very long answer is cut, with no half character"
for t in '\n' '  \n' ''; do
    out=$(kit_heard "$t"); [ "$(echo "$out" | grep -c '^ACT')" = 1 ] && [ "$(echo "$out" | tail -1)" = "[01]" ] && ! echo "$out" | grep -qE '^(Heard|RECORD)'; ok $? "kit: the last question skipped ('$t'): asked once, no line and no result"
done
[ "$(kit_heard 'x\n' 1)" = "[01]" ] && [ "$(kit_heard 'x\n' 0 heard)" = "[01]" ]; ok $? "kit: the last question isn't asked where nobody is there, or in validate's run"
# What validate leaves out when it opens the kit (left_out, from the kit's leave-out file): nothing without one.
# shellcheck disable=SC2034  # the names are for the code eval'd here
leaves() { ( HERE=$D; printf '%s' "$1" > "$D/leave-out"; [ -n "$1" ] || rm -f "$D/leave-out"
    eval "$(grep -E '^(LEAVE_OUT=|left_out\(\))' "$KIT")"; for w in listening serato; do left_out $w && printf '%s ' $w; done ); }
[ "$(leaves "")" = "" ] && [ "$(leaves listening)" = "listening " ] && [ "$(leaves "$(printf 'listening\nserato')")" = "listening serato " ]
ok $? "kit: asks everything with no leave-out file, and leaves out what one names"
out=$(kit_step "$A/_Serato DJ Pro 2.5.5.app")
[ "$out" = "SAY Opening _Serato DJ Pro 2.5.5 from Applications. | Abriendo _Serato DJ Pro 2.5.5 desde Aplicaciones.
OPEN Applications/_Serato DJ Pro 2.5.5.app
CHECKED" ]; ok $? "kit: opens the renamed 2.5.5 copy itself, once, then the questions"
out=$(kit_step "$A/_Serato DJ Pro 2.5.5.app" 0 no)
echo "$out" | grep -qF 'ACT guided.serato.open | Open _Serato DJ Pro 2.5.5 from Applications. Or type n to skip. | Abre _Serato DJ Pro 2.5.5 desde Aplicaciones. O escribe n para saltar.' &&
    [ "$(echo "$out" | tail -1)" = CHECKED ]; ok $? "kit: macOS doesn't open it: asks for it by its name, then the questions"
out=$(kit_step "$A/_Serato DJ Pro 2.5.5.app" 1)
[ "$(echo "$out" | cut -c1-21 | paste -sd'|' -)" = "ACT guided.serato.qui|SAY Opening _Serato D|OPEN Applications/_Se|CHECKED" ]
ok $? "kit: a copy open: quit, then open, then the questions"
out=$(kit_step "$A/Serato DJ Pro.app")
echo "$out" | grep -qF 'RECORD SKIP guided.serato SERATO-01 | Serato DJ Pro 9.9.9 was opened, not 2.5.5' && ! echo "$out" | grep -q '^CHECKED'
ok $? "kit: another version opened: SKIP, said plainly, no questions"
# The questions: <what is typed at each> <listening left out: yes or no> <what the box adds> <what the driver logged of a
# stream; "-": nothing> <connected: yes, no, or streaming: yes, with a stream running>: each prompt's English, then the record.
# shellcheck disable=SC2034  # the names are for the code eval'd here
kit_asks() {
    ( eval "$(sed -n '/^serato_check() {/,/^}/p' "$KIT")"; N=0; TYPED=("$1" "$2"); OUT=$3; ADDS=${4:-}; LOGGED=${5:-Streaming started}; HAS=${6:-yes}
      ask() { echo "ASK $1 | $2"; ANSWER_ALL=${TYPED[$N]}; ANSWER=${ANSWER_ALL%% *}; case $ANSWER in y) ANSWER=yes ;; n) ANSWER=no ;; esac; N=$((N + 1)); }
      left_out() { [ "$OUT" = yes ]; }; serato_more() { MORE=$ADDS; }; now() { echo T; }; sleep() { :; }
      log_since() { case $2 in *captured*) echo "Capture: 12 ms not captured" ;; *) [ "$LOGGED" = - ] || echo "$LOGGED" ;; esac; }
      connected() { [ "$HAS" != no ]; }; streaming() { [ "$HAS" = streaming ]; }; record() { echo "RECORD $1 $2 $3 | $4"; }; serato_check T )
}
out=$(kit_asks "rel thru" y no)
[ "$(echo "$out" | grep -c '^ASK')" = 2 ] && echo "$out" | grep -q '^ASK guided.serato.play | Play any track through the '"$DEV"' for about a minute' &&
    echo "$out" | sed -E 's/a track, [0-9]+ s:/a track, N s:/' |   # the seconds the track took, by the clock: any number
    grep -qF 'RECORD DONE guided.serato SERATO-01 | decks at launch: rel thru; driver: Streaming started;; a track, N s: clean: yes; capture gaps: Capture: 12 ms not captured;'
ok $? "kit: in Serato, what the decks show, then a track, in one record with the driver's gaps"
kit_asks "" n yes "the switch held" | grep -q '^ASK guided.serato.play | Play any track on a deck in INT' &&
    kit_asks "" n yes "the switch held" | grep -q '^RECORD DONE .*decks at launch: no answer; .*clean: no; .*; the switch held$'
ok $? "kit: with the loopback in, a deck in INT; what the box adds ends the record"
kit_asks "" "" no | grep -q '^RECORD SKIP guided.serato SERATO-01 | no answer'; ok $? "kit: nothing answered: SKIP"
kit_asks "rel thru" y no "" - | grep -q '^RECORD FAIL guided.serato SERATO-01 | Serato opened no stream on the .*; decks at launch: rel thru; '; ok $? "kit: answered, but Serato opened no stream: FAIL, with the answers"
kit_asks "rel thru" y no "" - no | grep -q "^RECORD SKIP guided.serato SERATO-01 | the $DEV wasn't connected; decks at launch: rel thru; "; ok $? "kit: answered, with no box connected: SKIP, with the answers"
kit_asks "rel thru" y no "" - streaming | grep -q '^RECORD DONE '; ok $? "kit: answered, no start logged but a stream running (another app's first): the answers kept"
kit_asks "rel thru" y no "" "not known: the system log couldn't be read" | grep -q '^RECORD DONE '; ok $? "kit: answered, the log not readable: the answers kept"
mv "$A/_Serato DJ Pro 2.5.5.app" "$D/"; mv "$F/Downloads/Serato copy.app" "$D/"
out=$(kit_step "")
echo "$out" | grep -qF 'RECORD SKIP guided.serato SERATO-01 | no copy of Serato DJ Pro 2.5.5 on this Mac (found: ' && echo "$out" | grep -q '9.9.9' &&
    ! echo "$out" | grep -qE '^(ACT|OPEN)'; ok $? "kit: no 2.5.5: SKIP before any prompt, with the versions found"
mv "$D/_Serato DJ Pro 2.5.5.app" "$A/"

# The diagnostic: every copy, the home folder as ~.
diag() {   # <dir>: the diagnostic's Serato lines, with Spotlight answering nothing
    ( eval "$(helpers "$DIAG")"; SERATO_DIRS=("$1"); mdfind() { :; }
      eval "$(sed -n '/^# Every copy of Serato DJ Pro/,/^}/p' "$DIAG")"; probe_serato )
}
want=$(printf 'serato_dj_pro: %s\n' "2.4.0 at ~/Applications/Older/Serato DJ Pro 2.app" "2.5.5 at ~/Applications/_Serato DJ Pro 2.5.5.app" "9.9.9 at ~/Applications/Serato DJ Pro.app" | sort)
[ "$(diag "$HOME/Applications" | sort)" = "$want" ]; ok $? "diag: every copy, its version, ~ for the home folder"
[ "$(diag "$F/empty")" = "serato_dj_pro: not installed" ]; ok $? "diag: none: not installed"

# The diagnostic's USB path and host sections, on canned answers: the box's hubs; the driver's host, its own lines and
# refusals, and not those of a program that was given the same pid.
diag_part() {   # <probe>: what it prints
    ( SINCE=
      eval "$(sed -n '/^usb_tree() /,/^probe_panel() {/p' "$DIAG" | sed '$d')"; eval "$(sed -n '/^processes() /,/^# Serato DJ Pro.s copies/p' "$DIAG" | sed '$d')"
      read -r VID PID _ <<< "$USB_ID_ALL"
      usb_tree() { printf '+-o Root  <class IORegistryEntry, id 1>\n  +-o XHCI@00  <class AppleT8142USBXHCI, id 2>\n    +-o A Named Hub@01  <class IOUSBHostDevice, id 3>\n    |   "idVendor" = 1507\n    |   "idProduct" = 1552\n    |   "Device Speed" = 2\n    |   "bDeviceClass" = 9\n    |   "locationID" = 1048576\n      +-o Box@02  <class IOUSBHostDevice, id 4>\n          "idVendor" = %s\n          "idProduct" = %s\n          "Device Speed" = 2\n          "locationID" = 1179648\n' "$VID" "$PID"; }
      # macOS 12 to 15: the legacy classes, as on a 2010 MacBook Air with macOS 12.7.6 (its EHCI root hub, the box in one of its ports).
      [ -n "${PLANE12:-}" ] && usb_tree() { printf '+-o Root  <class IORegistryEntry, id 1>\n  +-o AppleUSBEHCI Root Hub Simulation@24000000  <class AppleUSBRootHubDevice, id 2>\n  | +-o FaceTime Camera (Built-in)@24600000  <class AppleUSBDevice, id 3>\n  |       "idVendor" = 1452\n  |       "idProduct" = 34064\n  | +-o Box@24100000  <class AppleUSBDevice, id 4>\n  |       "idProduct" = %s\n  |       "bDeviceClass" = 0\n  |       "locationID" = 605028352\n  |       "Device Speed" = 2\n  |       "idVendor" = %s\n' "$PID" "$VID"; }
      if [ -n "${NO_HOST:-}" ]; then processes() { printf '  123 01:00:00 /usr/sbin/coreaudiod\n'; }; else
      processes() { printf '  123 01:00:00 /usr/sbin/coreaudiod\n  456 00:30:00 Core Audio Driver (%s)\n  457 00:30:00 Core Audio Driver (Other.driver)\n' "$DRIVER_BUNDLE"; }; fi
      HELPER=com.apple.audio.Core-Audio-Driver-Service.helper
      DRIVER_LINES="2026-12-16 10:00:00.000 Df ${HELPER}[456:1a] ($DRIVER) [$SUBSYS:HAL] connected"
      syslog() { printf '%s\n' "Timestamp  Ty Process[PID:TID]" "2026-12-16 10:00:01.000 E  ${HELPER}[456:1a] (IOUSBHost) HOST-LINE" "2026-12-16 09:00:01.000 E  otherapp[456:2b] usb OTHER-LINE" \
          "2026-12-16 10:00:02.000 E  kernel[0:3c] (Sandbox) Sandbox: com.apple.audio.(456) deny(1) REFUSED" "2026-12-16 09:00:02.000 E  kernel[0:3c] (Sandbox) Sandbox: otherapp(456) deny(1) OTHER-REFUSED"; }
      "$1" )
}
out=$(diag_part probe_usb_path)
echo "$out" | grep -q 'high speed (480 Mb/s), location ID 0x00120000$' && echo "$out" | grep -q '^path: through 1 hub, ' && echo "$out" | grep -q '^  hub 1: 05e3:0610, high speed' &&
    echo "$out" | grep -q '^controller: AppleT8142USBXHCI$' && ! echo "$out" | grep -q 'Named'; ok $? "diag: the USB path: the hub by its IDs, not its name, and the controller"
out=$(PLANE12=1 diag_part probe_usb_path)
echo "$out" | grep -q 'high speed (480 Mb/s), location ID 0x24100000$' && echo "$out" | grep -q '^path: direct' &&
    echo "$out" | grep -q '^controller: AppleUSBEHCI$'; ok $? "diag: the USB path on macOS 12 to 15: the legacy classes, the controller from the root hub's name"
# macOS's counts for those ports: the box's and each hub's, found by location ID, and no other port's; a count this macOS
# doesn't have left out; no statistics at all, or no box: said so.
port_block() { printf '+-o port@%s  <class %s, id 9>\n      "locationID" = %s\n      "port-statistics" = {%s}\n' "$1" "$2" "$3" "$4"; }
ports_of() {   # <the ports' blocks>
    ( PORTS=$1; eval "$(sed -n '/^usb_ports() /,/^probe_panel() {/p' "$DIAG" | sed '$d')"
      usb_ports() { printf '%s\n' "$PORTS"; }
      probe_usb_path() { printf '%s: 1cc5:0013, high speed (480 Mb/s), location ID 0x00132000\npath: through 1 hub, first\n  hub 1: 05e3:0610, high speed (480 Mb/s), location ID 0x00130000\ncontroller: X\n' "$UNIT"; }
      [ -z "${NOT_THERE:-}" ] || probe_usb_path() { echo "no $DEV on USB"; }
      probe_usb_ports )
}
want=$(printf 'port of %s, location ID 0x00132000: connections 4, failed enumerations 1, failed addresses 2, overcurrents 3\nport of hub 1, location ID 0x00130000: connections 7' "$UNIT")
blocks=$(port_block 00130000 AppleUSB20HubPort 1245184 '"kPortStatPowerStateTime"={"kPowerStateOff"="0ms (0%)"},"kPortStatConnectCount"=7'
         port_block 00131000 AppleUSB20HubPort 1249280 '"kPortStatConnectCount"=99'
         port_block 00132000 AppleUSB20HubPort 1253376 '"kPortStatOverCurrentCount"=3,"kPortStatEOF2ViolationCurrentConnectCount"=88,"kPortStatConnectCount"=4,"kPortStatAddressFailureCount"=2,"kPortStatEnumerationFailureCount"=1')
out=$(ports_of "$blocks"); [ "$out" = "$want" ]; ok $? "diagnostic: macOS's counts for the box's port and the hub's, by location ID"
[ "$(ports_of "$(printf '+-o port@00132000  <class P, id 9>\n      "locationID" = 1253376\n')")" = "this macOS gives no counts for them" ]; ok $? "diagnostic: ports with no statistics: said so"
[ "$(ports_of "")" = "this macOS gives no counts for them" ]; ok $? "diagnostic: a macOS without the ports' class: said so"
[ "$(NOT_THERE=1 ports_of "$blocks")" = "not on USB" ]; ok $? "diagnostic: no box: no port's counts"
# The kit's: the counts at its start and its end, compared.
# shellcheck disable=SC2034  # the names are for the code eval'd here
kit_ports() {   # <at the start> <at the end>
    ( eval "$(sed -n '/^ports_check() {/,/^}/p' "$KIT")"; PORTS_START=$1; END=$2; Q_CONN=ID-1
      usb_ports_now() { printf '%s\n' "$END"; }; record() { printf '%s %s %s | %s\n' "$1" "$2" "$3" "$4"; }; ports_check )
}
a=$(printf 'port of A, location ID 0x1: connections 4\nport of hub 1, location ID 0x2: connections 7')
[ "$(kit_ports "$a" "$a")" = "DONE auto.ports ID-1 | the same at the start and the end: port of A, location ID 0x1: connections 4; port of hub 1, location ID 0x2: connections 7" ]; ok $? "kit: the ports' counts unchanged"
kit_ports "$a" "${a/connections 4/connections 5}" | grep -q '^DONE auto.ports ID-1 | at the start: port of A, .*connections 4; port of hub 1.*; at the end: port of A, location ID 0x1: connections 5; port of hub'; ok $? "kit: a connection more by the end: both shown"
[ "$(kit_ports "" "$a")" = "SKIP auto.ports ID-1 | no counts at the start" ]; ok $? "kit: no box at the start: SKIP"
# The kit's question about a disconnect: only for one no step asked for, once, and the answer kept.
# shellcheck disable=SC2034  # the names are for the code eval'd here
kit_unplugs() {   # <the driver's lines> <asked for> <typed>
    ( eval "$(sed -n '/^unplug_check() {/,/^}/p' "$KIT")"; LINES_=$1; UNPLUGS_ASKED=$2; SAID=$3; BOX_SINCE=T; Q_CONN=ID-1
      log_since() { [ -z "$LINES_" ] || printf '%s\n' "$LINES_"; }; ask() { echo "ASK $1 | $2"; ANSWER=$SAID; }
      record() { echo "RECORD $1 $2 $3 | $4"; }; unplug_check )
}
one="$DEV USB disconnected"
two=$(printf '%s\n%s' "$one" "$one")
[ "$(kit_unplugs "" 0 yes)" = "RECORD DONE guided.unplugged ID-1 | no disconnect that no step asked for" ]; ok $? "kit: no disconnect: not asked"
[ "$(kit_unplugs "$one" 1 yes)" = "RECORD DONE guided.unplugged ID-1 | no disconnect that no step asked for" ]; ok $? "kit: a disconnect a step asked for: not asked"
out=$(kit_unplugs "$two" 1 no)
[ "$(echo "$out" | grep -c '^ASK guided.unplugged | Did you unplug the ')" = 1 ] && echo "$out" | grep -q '^RECORD DONE .* | disconnects: 2, asked for: 1; the tester unplugged it: no$'; ok $? "kit: one more than asked for: asked once, no"
kit_unplugs "$one" 0 yes | grep -q 'the tester unplugged it: yes$' && kit_unplugs "$one" 0 "" | grep -q 'the tester unplugged it: no answer$'; ok $? "kit: yes, and no answer, each kept"
kit_unplugs "not known: the system log couldn't be read" 0 yes | grep -q '^RECORD SKIP guided.unplugged ID-1 | not known: '; ok $? "kit: the log not readable: SKIP, not asked"
out=$(diag_part probe_host)
echo "$out" | grep -q '^driver_host: Core Audio Driver (.*), pid 456, running for 00:30:00$' && echo "$out" | grep -q '^other_driver_hosts: 1$' && ! echo "$out" | grep -q 'Other.driver'; ok $? "diag: the driver's host, the others only counted"
out=$(NO_HOST=1 diag_part probe_host); echo "$out" | grep -qx "driver_host: none (the driver isn't loaded)" && echo "$out" | grep -q '^coreaudiod: pid 123, '; ok $? "diag: no host process: the driver isn't loaded, coreaudiod running or not"
# The driver's host process, on a stand-in pgrep: HOSTS are the processes' names; coreaudiod always runs, and is never
# taken for the host. driver-host.sh's pid and status, and the kit's record.
mkdir -p "$D/hostbin"
# shellcheck disable=SC2016  # the stand-in's own lines, not expanded
printf '%s\n' '#!/bin/bash' '[ "$1" = -x ] && { [ "$2" = coreaudiod ] && echo 88; exit; }' 'printf "%s\n" "$HOSTS" | grep -nE -- "$2" | cut -d: -f1 | grep .' > "$D/hostbin/pgrep"
chmod +x "$D/hostbin/pgrep"
host_of() {   # <the host processes' names>: driver-host.sh's output and status, then the kit's record
    ( export HOSTS=$1 PATH="$D/hostbin:$PATH"; "$R/tools/latency/driver-host.sh" "$DRIVER_BUNDLE" 2>/dev/null; echo "status $?"
      record() { echo "RECORD $1 $2"; }; eval "$(sed -n '/^if pgrep -f "^Core Audio Driver/,/; fi$/p' "$KIT")" )
}
[ "$(host_of "$(printf 'Core Audio Driver (Other.driver)\nCore Audio Driver (%s)' "$DRIVER_BUNDLE")")" = "$(printf '2\nstatus 0\nRECORD DONE auto.host')" ]; ok $? "the driver's host process: its pid, and the kit's DONE"
[ "$(host_of "Core Audio Driver (Other.driver)")" = "$(printf 'status 1\nRECORD FAIL auto.host')" ] && [ "$(host_of "")" = "$(printf 'status 1\nRECORD FAIL auto.host')" ]
ok $? "no host process, with another driver's or none at all: not loaded, and the kit's FAIL"
out=$(diag_part probe_host_log)
echo "$out" | grep -q '^host pids: 456 $' && echo "$out" | grep -q HOST-LINE && echo "$out" | grep -q ' REFUSED$' && ! echo "$out" | grep -q OTHER; ok $? "diag: the host's lines and refusals, and none from a program given its pid"

# validate's Serato step: the 2.5.5 copy named in the prompt; the copy that ran, from its process, in the result.
# shellcheck disable=SC2034  # the names are for the code eval'd here
val_step() {   # <OPENED> [<the kit is open>] [<opens>] [open]: the step's prompt, result and status; <opens> no: macOS doesn't open it;
               # open: a copy is open before the step
    ( eval "$(helpers "$V")"; SERATO_DIRS=("$HOME/Applications"); mdfind() { :; }
      eval "$(sed -n '/^check_serato() {/,/^}/p' "$V")"
      SERATO="Serato DJ Pro"; KIT_T0=${2:-}; OPENED=$1; export OPENED; OPENS=${3:-yes}; rm -f "$F/running"; [ "${4:-}" = open ] && touch "$F/running"
      open() { echo "OPEN ${1#"$HOME"/}"; [ "$OPENS" = yes ] && touch "$F/running"; }; skipped() { false; }
      act() { echo "ACT $1 | $2"; touch "$F/running"; }; pgrep() { [ -n "$OPENED" ] && [ -f "$F/running" ] && echo 4242; }; sleep() { rm -f "$F/running"; }
      now() { echo 0; }; listen() { :; }; log_since() { printf "%s\n" "2026-12-09 10:00:00.000 Streaming started" "2026-12-09 10:00:05.000 Streaming stopped" \
          "2026-12-09 10:00:06.000 Analogue thru restored"; }
      check_serato; echo "STATUS $?" )
}
out=$(val_step "$A/_Serato DJ Pro 2.5.5.app")
[ "$(echo "$out" | grep -c '^OPEN ')" = 1 ] && echo "$out" | grep -qF "OPEN Applications/_Serato DJ Pro 2.5.5.app" &&
    echo "$out" | grep -qF "ACT client.serato | Wait until the decks appear in _Serato DJ Pro 2.5.5, then quit it." &&
    echo "$out" | grep -qF "thru restored once after it stopped (10:00:05.000 10:00:06.000); Serato DJ Pro 2.5.5 at ~/Applications/_Serato DJ Pro 2.5.5.app" &&
    echo "$out" | grep -q "^STATUS 0"; ok $? "validate: opens the 2.5.5 copy itself, once; the result names the copy that ran (~), PASS"
out=$(val_step "$A/_Serato DJ Pro 2.5.5.app" "" no)
echo "$out" | grep -qF "ACT client.serato | Open _Serato DJ Pro 2.5.5 from Applications. Wait until its decks appear, then quit it." && echo "$out" | grep -q "^STATUS 0"
ok $? "validate: macOS doesn't open it: asks for it by its name"
out=$(val_step "$A/_Serato DJ Pro 2.5.5.app" kit-open)
echo "$out" | grep -qF "ACT client.serato | Answer the test kit's questions about _Serato DJ Pro 2.5.5, which the kit opens. Then quit it." && ! echo "$out" | grep -q '^OPEN '
ok $? "validate: with the test kit open, the kit opens it, not validate"
out=$(val_step "$A/Serato DJ Pro.app" "" yes open)
! echo "$out" | grep -q '^OPEN ' && echo "$out" | grep -qF "ACT client.serato | Wait until the decks appear in Serato DJ Pro, then quit it." && echo "$out" | grep -qF "; Serato DJ Pro 9.9.9 at ~/Applications/Serato DJ Pro.app; Serato DJ Pro 9.9.9 was opened, not 2.5.5" && echo "$out" | grep -q "^STATUS 0"
ok $? "validate: another version opened: the note in the result"
rm -rf "$A/_Serato DJ Pro 2.5.5.app"
out=$(val_step "")
echo "$out" | grep -qF "not run: no copy of Serato DJ Pro 2.5.5 on this Mac (found: " && echo "$out" | grep -q "^STATUS 2" && ! echo "$out" | grep -qE "^(ACT|OPEN)"
ok $? "validate: no 2.5.5: not run, with the versions found, before any prompt"
export HOME=$REAL_HOME

# hwtest's "no unknown reports from the box": the driver's lines for what it doesn't know, each named once.
unknown_of() {   # <the log's lines>: what hwtest makes of them
    ( host_pid() { [ "$HOST" = none ] || echo $$; }; HOST=${2:-}; LOG_UNREAD="$D/log-unread"; rm -f "$LOG_UNREAD"
      eval "$(sed -n -e '/^syslog() {/,/^}/p' -e '/^unknown_since() {/,/^}/p' -e '/^unknown_messages() {/,/^}/p' "$H" | sed 's#/usr/bin/log show#fake_log#')"
      # It refuses what log show refuses: an argument that is no option's value, or a time that isn't one.
      fake_log() {
          local a=$#
          while [ $# -gt 0 ]; do
              case $1 in
                  --start) date -j -f '%Y-%m-%d %H:%M:%S' "${2:-}" +%s >/dev/null 2>&1 || { echo "Bad date" >&2; return 64; } ;;
                  --last | --style | --predicate) [ $# -ge 2 ] || return 64 ;;
                  *) echo "Too many arguments to 'show' verb" >&2; return 64 ;;
              esac
              shift 2
          done
          [ "$a" -gt 0 ] && [ "$LINES_" != UNREADABLE ] || { echo "Could not open the log" >&2; return 64; }
          printf '%s\n' "$LINES_"
      }
      LINES_=$1; out=$(unknown_messages) || { echo "UNREAD $(cat "$LOG_UNREAD")"; exit; }
      echo "$out" | paste -sd, - )
}
N='2026-12-16 10:00:00.000 Df helper[1:2] [x:HAL] [SL2]'
# hwtest's volume test (volume_check), on a stand-in volctl that keeps the volumes and refuses a channel that isn't a number,
# as the real one does, and a stand-in rtlat whose clicks come back at the level they give: with the loop's output a number,
# PASS, the deck's other channel set by its number; given by name, the main volume never set to -20 dB but by the
# volume keys' step (volctl with no channel), and the other channel said to be not checked. The box's output channels are
# its own (facts.sh's NCH_OUT).
# shellcheck disable=SC2034  # the names are for the code eval'd here
volume_of() {   # <LOOP_OUT> <OTHER>: the volctl calls, then the record
    ( VD=$D/vol; rm -rf "$VD"; mkdir -p "$VD/bin"; B=$VD/bin LOOP_OUT=$1 LOOP_IN=$1 OTHER=$2 T_VOLUME=
      zeros=$(printf '0 %.0s' $(seq "$NCH_OUT")); zeros=${zeros% }
      printf '0\n' > "$VD/main"; printf '%s\n' "$zeros" > "$VD/ch"; printf '0\n' > "$VD/mute"
      cat > "$VD/bin/volctl" <<'VOL'
#!/bin/bash
V=$(dirname "$0")/..; echo "volctl ${*:2}" >> "$V/calls"
case $2 in
    mute) echo 1 > "$V/mute" ;; unmute) echo 0 > "$V/mute" ;;
    main) echo -20 > "$V/main"; echo "volume -20 dB, channels $(cat "$V/ch") dB, mute 0"; exit 0 ;;
    *) if [ $# -gt 2 ]; then
           case $3 in *[!0-9]* | '') echo "no volume control on output channel $3" >&2; exit 2 ;; esac
           awk -v c="$3" -v v="$2" '{ $c = v; print }' "$V/ch" > "$V/ch2" && mv "$V/ch2" "$V/ch"
       else echo "$2" > "$V/main"; fi ;;
esac
VOL
      cat > "$VD/bin/rtlat" <<'RT'
#!/bin/bash
V=$(dirname "$0")/..; c=$3; case $c in *[!0-9]*) c=1 ;; esac
if [ "$(cat "$V/mute")" = 1 ]; then for _ in 1 2 3; do echo "click not found"; done; exit 0; fi
awk -v m="$(cat "$V/main")" -v c="$c" '{ printf "(3/3 clicks) peak %.6f\n", 0.5 * 10 ^ ((m + $c) / 20) }' "$V/ch"
RT
      chmod +x "$VD/bin/volctl" "$VD/bin/rtlat"
      running() { :; }; about() { :; }; neutral_volume() { echo 0 > "$VD/main"; echo "$zeros" > "$VD/ch"; echo 0 > "$VD/mute"; }
      record() { echo "RECORD $1 | $3"; }
      eval "$(sed -n '/^volume_check() {/,/^}/p' "$H")"
      volume_check > "$VD/out"; cat "$VD/calls" "$VD/out" )
}
out=$(volume_of 1 2)
echo "$out" | grep -qx 'volctl -20 2' && echo "$out" | grep -q '^RECORD PASS | channel 1 at -20 dB: -20.0 dB; channel 2 at -20 dB: channel 1 0.0 dB'
ok $? "hwtest: the volume test, the loop's output a number: PASS, the deck's other channel set by its number"
out=$(volume_of "Left Deck L" "")
! echo "$out" | grep -qx 'volctl -20' && echo "$out" | grep -q "^RECORD [A-Z]* | .*the deck's other channel not checked (the loop's output is given by name: Left Deck L)"
ok $? "hwtest: the volume test, the loop's output by name: the main volume not set to -20 dB, the other channel not checked"
# hwtest's wait for the thru restore: one failed read of the system log earlier in the run doesn't fail it, when this read
# worked (the streamed log file); a read that fails now does.
restore_of() {   # <the streamed log's line, or nothing>
    ( LOG_UNREAD="$D/log-unread"; echo "an earlier read failed" > "$LOG_UNREAD"; DRVLOG="$D/drvlog"
      eval "$(sed -n -e '/^syslog() {/,/^}/p' -e '/^driver_log_since() {/,/^}/p' -e '/^restore_done() {/,/^}/p' "$H" |
              sed 's#/usr/bin/log show#false#')"
      sleep() { :; }
      printf '%s' "${1:+$1
}" > "$DRVLOG"
      restore_done )
}
# The diagnostic's host-log section when the system log can't be read: it says so, not that the driver's log names no host.
# shellcheck disable=SC2034  # the names are for the code eval'd here
host_log_of() {   # <the driver's log lines>
    ( eval "$(sed -n -e '/^syslog() {/,/^}/p' -e '/^probe_host_log() {/,/^}/p' "$DIAG" | sed 's#/usr/bin/log show#false#')"
      DRIVER_LINES=$1; probe_host_log )
}
# shellcheck disable=SC2034  # the names are for the code eval'd here
out=$(host_log_of "$( ( eval "$(sed -n '/^syslog() {/,/^}/p' "$DIAG" | sed 's#/usr/bin/log show#false#')"; SINCE=; syslog x ) )")
echo "$out" | grep -q "^(the system log couldn't be read" && ! echo "$out" | grep -q 'no host process'
ok $? "diag: the host log, the system log unreadable: says so"
out=$(host_log_of "2026-12-16 10:00:00.000 Df x[1:2] [other] nothing"); [ "$out" = "no host process found in the driver's log" ]
ok $? "diag: the host log, no host in a log that was read: says so"
restore_of "$(date '+%Y-%m-%d %H:%M:%S').000 Df x [x:HAL] [$LOG_TAG] Analogue thru restored"; ok $? "hwtest: the thru restore seen, after an earlier failed log read"
! restore_of ""; ok $? "hwtest: the thru restore not known when this read of the system log fails"
# The driver's start time on a Mac set to Spanish: ps gives it in English, which date must read in English too (the real ps
# and date: the stand-ins in $F/bin are for the kit).
since_es=$( ( PATH=/usr/bin:/bin; host_pid() { echo $$; }; eval "$(sed -n '/^unknown_since() {/,/^}/p' "$H")"; LANG=es_ES.UTF-8 LC_ALL=es_ES.UTF-8 unknown_since ) )
echo "$since_es" | grep -qE '^[0-9]{4}-[0-9]{2}-[0-9]{2} [0-9:]{8}$'; ok $? "hwtest: the driver's start time read on a Mac set to Spanish"
[ -z "$(unknown_of "Timestamp   Ty Process[PID:TID]")" ]; ok $? "hwtest: no unknown messages"
[ -z "$(unknown_of "Timestamp   Ty Process[PID:TID]" none)" ]; ok $? "hwtest: no unknown messages, the driver's host not found"
[ "$(unknown_of UNREADABLE)" = "UNREAD Could not open the log" ]; ok $? "hwtest: a log that can't be read isn't one with nothing in it"
[ "$(unknown_of "$N The box sent a note the driver doesn't know: 0x62 (91 62 40, passed on to clients; logged once a connection)
$N The box sent a note the driver doesn't know: 0x62 (91 62 40, passed on to clients; logged once a connection)
$N The box sent a report of a type the driver doesn't know: 0x44 (05 00 00 00 00 00 00 00, not passed on; logged once a connection)")" = "note 0x62,report type 0x44" ]
ok $? "hwtest: an unknown note and an unknown report type, each once"
[ "$(unknown_of "$N The box sent a report of a type the driver doesn't know: 0x0c, 01 02 03 04 05 06 07 08 (not passed on; logged once a type)")" = "report type 0x0c" ]
ok $? "hwtest: an unknown report type in the SL 4 driver's words"
# The driver's own words are the ones looked for: each driver that logs them has both parts.
if grep -q "driver doesn't know: 0x%02x" "$R/plugin/$DRIVER.m"; then
    grep -qE 'LOG\("The (box|mixer) sent a (note|report of a type) the driver doesn.t know: 0x%02x' "$R/plugin/$DRIVER.m"; ok $? "hwtest: looks for the words the driver logs"
fi

# validate's power supply step: what the panel's status says, read in turn from a list (the real power_read and panel_field
# read it), and what the person types. A reading: yes, no, 1 or 0 (an older SL 3 panel's), unknown (the status's "not known")
# or noline (a panel with no such line).
# shellcheck disable=SC2034  # the names are for the code eval'd here
power_step() {   # <readings, one each time it asks> <what is typed at the plug prompt> <at the unplug prompt>
    ( echo "$1" | tr ' ' '\n' > "$D/readings"; KEY_PLUG=$2; KEY_OUT=$3; KEY=none
      without() { return 1; }; nobody_there() { return 1; }; gone_away() { :; }; listen() { KEY=none; }; on_usb() { return 0; }; connected() { return 0; }
      sleep() { SECONDS=$((SECONDS + 1)); }; box_streams() { return 0; }; act() { case $1 in power.plug) KEY=$KEY_PLUG ;; *) KEY=$KEY_OUT ;; esac; }
      typed() { [ "$KEY" = "$1" ]; }; skipped() { typed s; }
      # The panel's status, with the reading at the head of the list.
      panel() { local v; v=$(head -1 "$D/readings")
                case $v in noline) echo "  Sample Rate   : 44100 Hz" ;; unknown) echo "  Ext. Power    : not known" ;; *) echo "  Ext. Power    : $v" ;; esac; }
      PANEL=panel
      eval "$(sed -n '/^panel_field() {/p' "$V")"
      eval "real_$(sed -n '/^power_read() {/p' "$V")"
      # Each read takes the next reading; the last stays.
      power_read() { real_power_read; [ "$(wc -l < "$D/readings")" -le 1 ] || { sed 1d "$D/readings" > "$D/r2"; mv "$D/r2" "$D/readings"; }; }
      eval "$(sed -n '/^power_change() {/,/^}/p; /^check_power() {/,/^}/p' "$V")"; check_power; echo "STATUS $?" )
}
while IFS='|' read -r what readings plug unplug want status; do
    out=$(power_step "$readings" "$plug" "$unplug")
    echo "$out" | grep -qF "$want" && echo "$out" | grep -q "^STATUS $status"; ok $? "validate: the power supply, $what"
done <<'CASES'
reported at once|no yes yes yes no no|none|none|the reading went from no to yes, then no without it;|0
reported only with a stream, after y; an older SL 3 panel's 0 and 1|0 0 1 1 0 0|y|none|the reading went from no to yes, then no without it;|0
reported late, at the unplug prompt: not taken for the unplug|no no no yes yes no no|y|none|the reading went from no to yes, late, then no without it;|0
on and off again|no yes no no no|none|y|went from no to yes, but didn't stay there|0
never reported, y typed|no|y|y|the reading stayed no;|0
the status says "not known": nothing read|unknown|y|y|the reading stayed nothing;|0
Return: left out|no||none|not run: no power supply|2
a panel with no line for it|noline|y|y|has no line for a power supply|2
CASES

# ---------------------------------------------------------------------------- 2. the driver's log

# validate's check_driver_log, with the device's names from tools/device.sh: the CoreAudio name (DEV), and the
# driver's binary, log subsystem and log tag for the made-up lines.
eval "$(sed -n '/^check_driver_log() {/,/^}/p' "$V")"
# shellcheck disable=SC2034  # read by check_driver_log, eval'd above
ROOT=$R
P="2026-12-09 10:00:00.000000+0000 0x1 x: ($DRIVER) [$SUBSYS:HAL] [$LOG_TAG]"
mk() { mkdir -p "$D/logs/$1"; cat > "$D/logs/$1/driver.log"; }
case_() {   # <name> <expected exit> <case>: the status and line, and the same through stoplog.sh's standard input
    local out rc out2 rc2
    RUN=$D/logs/$3; out=$(check_driver_log); rc=$?
    out2=$("$R/tools/stoplog.sh" < "$RUN/driver.log"); rc2=$?
    case $out in *"$out2"*) [ "$rc2" = "$rc" ] ;; *) false ;; esac && [ "$rc" = "$2" ]
    ok $? "driver log: $1 (exit $rc, standard input exit $rc2): $out"
}
mk slow <<EOF
$P Streaming started on Rane $DEV (48000 Hz)
$P DBG stop: 3 transfer(s) queued and not completed after the second abort
$P Streaming stopped
$P DBG stop: the last queued transfer completed 31.5 ms after the release
$P Streaming started on Rane $DEV (48000 Hz)
EOF
mk still <<EOF
$P Streaming started on Rane $DEV (48000 Hz)
$P DBG stop: 192 transfer(s) queued and not completed after the second abort
$P Streaming stopped
$P DBG stop: still 192 transfer(s) queued 55.0 ms after the last release, at this stream's start
$P Streaming started on Rane $DEV (48000 Hz)
$P DBG stop: 0 transfer(s) queued and not completed after the second abort
$P Streaming stopped
EOF
mk abort-attached <<EOF
$P Streaming started on Rane $DEV (48000 Hz)
$P Stop: the capture pipe's first abort failed: Error Domain=IOUSBHostErrorDomain Code=-536870160 "Unable to abort IO."
$P Streaming stopped
EOF
mk abort-gone <<EOF
$P Streaming started on Rane $DEV (48000 Hz)
$P DBG stop: 2 transfer(s) queued and not completed after the second abort
$P DBG stop: the last queued transfer completed at the release
$P Streaming stopped
$P Streaming started on Rane $DEV (48000 Hz)
$P Rane $DEV USB disconnected
$P Stop: the playback pipe's first abort failed: Error Domain=IOUSBHostErrorDomain Code=-536870160 "Unable to abort IO."
$P Stop: the playback pipe's second abort failed: Error Domain=IOUSBHostErrorDomain Code=-536870160 "Unable to abort IO."
$P DBG stop: 64 transfer(s) queued and not completed after the second abort
$P Streaming stopped (box disconnected)
EOF
mk abort-gone-then-attached < "$D/logs/abort-gone/driver.log"
cat >> "$D/logs/abort-gone-then-attached/driver.log" <<EOF
$P Streaming started on Rane $DEV (48000 Hz)
$P Stop: the capture pipe's first abort failed: Error Domain=IOUSBHostErrorDomain Code=-536870160 "Unable to abort IO."
$P Streaming stopped
EOF
mk undrained-at-end <<EOF
$P Streaming started on Rane $DEV (48000 Hz)
$P DBG stop: 1 transfer(s) queued and not completed after the second abort
$P Streaming stopped
EOF
mk empty < /dev/null
case_ "a completion 31.5 ms after the release" 1 slow
case_ "transfers still queued at the next stream's start" 1 still
case_ "a failed abort with the box attached" 1 abort-attached
case_ "late at the release; failed aborts and 64 left after the box was unplugged" 0 abort-gone
case_ "the same, then a failed abort with the box attached" 1 abort-gone-then-attached
case_ "a count with nothing after it before the log ends" 1 undrained-at-end
RUN=$D/logs/empty; out=$(check_driver_log); rc=$?
[ "$rc" = 1 ] && [ "$out" = "the driver's log is empty" ]; ok $? "driver log: an empty log (exit $rc): $out"
# The LOG_* keys, set here (each block's own are its business): an assumption line fails; with LOG_ASSUMPTION
# empty it is "not checked", never a PASS of the line; the routing times read by LOG_ROUTED, or "not checked"
# without it.
mk keys <<EOF
$P Streaming started on Rane $DEV (48000 Hz)
$P capture: assumption broken: packet 3 has 44 bytes
$P Decks routed as before the unplug; waiting 5 s for the stream to restart (routed 137 ms after the box appeared)
$P Decks routed as before the unplug; waiting 5 s for the stream to restart (routed 90 ms after the box appeared)
$P Streaming stopped
EOF
keys() {   # <LOG_ASSUMPTION> <LOG_ROUTED> <expected exit> <expected text> <name>
    local out rc
    RUN=$D/logs/keys; out=$(LOG_ASSUMPTION=$1 LOG_ROUTED=$2 check_driver_log); rc=$?
    [ "$rc" = "$3" ] && printf '%s\n' "$out" | grep -qF "$4"; ok $? "driver log: $5 (exit $rc): $out"
}
A_RE='capture: assumption broken'; R_RE='routed [0-9]+ ms after the box appeared'
keys "$A_RE" "$R_RE" 1 "1 'assumption broken' line(s)" "LOG_ASSUMPTION set: the line counted"
keys "" "$R_RE" 0 "broken assumption not checked: the $DEV driver doesn't log it" "LOG_ASSUMPTION empty: not checked"
keys "" "$R_RE" 0 "replug routing: 137 ms 90 ms" "LOG_ROUTED: both routing times"
keys "" "" 0 "replug routing not checked: the $DEV driver doesn't log it" "LOG_ROUTED empty: not checked"

# ---------------------------------------------------------------------------- 3. the device's facts

# facts <folder>: the kit's opening lines and the diagnostic's usage line, from <folder>/tools/kit. The kit is cut
# where its helpers start, so nothing in it can reach a box.
facts() {
    local k="$1/tools/kit"
    # shellcheck disable=SC2016  # the line written into the copy, not expanded here
    { sed '/^# -*- helpers$/,$d' "$KIT"; echo 'echo "kit: $DEV|$SLUG|$PANEL|$USB_ID_ALL|$NAME"'; } > "$k/${SLUG}kit.sh"
    cp "$DIAG" "$k/${SLUG}diag.sh"
    (cd / && TMPDIR=$D /bin/bash "$k/${SLUG}kit.sh" 2>&1; echo "exit $?"; /bin/bash "$k/${SLUG}diag.sh" --no-such-option 2>&1; echo "exit $?")
}
grep -q '^# -*- helpers$' "$KIT"; ok $? "kit: its helpers start at a \"helpers\" rule, where the cases below cut it"
for d in "checkout" "the download/$ZIP_TOP"; do
    mkdir -p "$D/$d/tools/kit"; cp "$R/tools/device.sh" "$R/tools/facts.sh" "$R/tools/mic.sh" "$D/$d/tools/"
    out=$(UI_LANG=en facts "$D/$d")
    printf '%s\n' "$out" | grep -qF "kit: $DEV|$SLUG|$PANEL_INSTALLED|$USB_ID_ALL|rane-$SLUG-results-" &&
        printf '%s\n' "$out" | grep -qF "usage: ${SLUG}diag.sh " && ! printf '%s\n' "$out" | grep -qF 'no tools/device.sh'
    ok $? "tools/device.sh read from ${d%%/*}"
    rm "$D/$d/tools/device.sh"
    for l in "en:no tools/device.sh" "es:falta tools/device.sh"; do
        out=$(UI_LANG=${l%%:*} facts "$D/$d")
        # Each message is one sentence, which wrap80 breaks at 80 columns.
        printf '%s' "$out" | tr '\n' ' ' | grep -qE "^${SLUG}kit\.sh: ${l#*:} [^:]*: [^:]* checkout\. exit 2 ${SLUG}diag\.sh: ${l#*:} [^:]*: [^:]* checkout\. exit 2\$" && fits80 <<< "$out"
        ok $? "no tools/device.sh in ${d%%/*} (${l%%:*}): one sentence and exit 2 from each"
    done
done

# ---------------------------------------------------------------------------- 4. the window closed

# The whole kit in a terminal of its own (script), on stand-ins: a box on USB, a panel whose tone plays until it's told to
# stop and ignores a closed window. The window is closed (script killed, which ends its terminal) while the tone's question
# waits: the zip is on the Desktop with the results so far and the diagnostic, the tone is stopped, and nothing is left.
C=$D/closed; CK=$C/tools/kit; mkdir -p "$CK" "$C/bin" "$C/home/Desktop"
cp "$R/tools/facts.sh" "$R/tools/mic.sh" "$C/tools/"; echo 1.0.0 > "$C/VERSION"
plutil -create xml1 "$C/Info.plist"; plutil -insert CFBundleVersion -string 99.0.0 "$C/Info.plist"
{ cat "$R/tools/device.sh"; printf 'DRIVER_PLIST=%q\nPANEL_INSTALLED=%q\n' "$C/Info.plist" "$C/bin/panel"; } > "$C/tools/device.sh"
sed "s#/usr/bin/log#$C/bin/log#" "$KIT" > "$CK/${SLUG}kit.sh"
# shellcheck disable=SC2016  # the stand-ins' own lines, not expanded
{
printf '%s\n' '#!/bin/bash' 'while [ $# -gt 0 ]; do [ "$1" = --out ] && echo diagnostic > "$2/diagnostic.txt"; shift; done; sleep 1; exit 0' > "$CK/${SLUG}diag.sh"
printf '%s\n' '#!/bin/bash' 'exit 0' > "$C/bin/log"
printf '%s\n' '#!/bin/bash' 'echo 3' > "$C/bin/osascript"
cp "$C/bin/log" "$C/bin/open"; cp "$C/bin/log" "$C/bin/mdfind"; cp "$C/bin/log" "$C/bin/pgrep"
printf '%s\n' '#!/bin/bash' "V=${USB_ID_ALL%% *}; P=$(echo "$USB_ID_ALL" | cut -d' ' -f2)" \
    'printf "+-o Box@1\n  \"idVendor\" = %s\n  \"idProduct\" = %s\n  \"bcdDevice\" = 256\n  \"USB Product Name\" = \"Rane\"\n" "$V" "$P"' > "$C/bin/ioreg"
printf '%s\n' '#!/bin/bash' 'case $1 in --version) echo "panel 99.0.0" ;; status) echo "  USB Connected : YES"; echo "  Firmware Ver  : 2.00" ;;' \
    'stream) [ $# = 2 ] || { echo $$ > "$HOME/tone.pid"; exec perl -e '"'"'$SIG{HUP} = "IGNORE"; $SIG{INT} = sub { exit 130 }; sleep 1 while 1'"'"'; } ;; esac' 'exit 0' > "$C/bin/panel"
}
chmod +x "$C/bin/"*
env TMPDIR="$C" UI_LANG=en HOME="$C/home" PATH="$C/bin:/usr/bin:/bin:/usr/sbin:/sbin" script -q -F "$C/screen" /bin/bash "$CK/${SLUG}kit.sh" < <(exec sleep 45 2> /dev/null) > /dev/null 2>&1 &
term=$!
for _ in $(seq 60); do grep -q '; guided\.tone)' "$C/screen" 2>/dev/null && [ -s "$C/home/tone.pid" ] && break; sleep 0.5; done
grep -q '; guided\.tone)' "$C/screen" 2>/dev/null; ok $? "kit, the window closed: it got as far as the tone's question"
kill -KILL "$term"; wait "$term" 2>/dev/null
for _ in $(seq 40); do ls -d "$C/rane-$SLUG-kit."* > /dev/null 2>&1 || break; sleep 0.5; done
( cd "$C" && unzip -q -o "$C/home/Desktop/rane-$SLUG-results-"*.zip ) 2>/dev/null
cat "$C/rane-$SLUG-results-"*/results.txt 2>/dev/null | grep -q "^SKIP.kit\.stopped.*the window was closed before the run's end" &&
    [ -f "$(ls -d "$C/rane-$SLUG-results-"*/ 2>/dev/null)diagnostic.txt" ]; ok $? "kit, the window closed: a zip on the Desktop, with the results so far and the diagnostic"
tone=$(cat "$C/home/tone.pid" 2>/dev/null); [ -n "$tone" ] && ! kill -0 "$tone" 2>/dev/null; ok $? "kit, the window closed: the tone stopped"
! /usr/bin/pgrep -f "$C/" > /dev/null; ok $? "kit, the window closed: nothing of it left running"

# The whole kit with nobody there, each wait 1 s, in both languages: every prompt and result it prints fits 80 columns, and
# its results file keeps each result on one line.
for l in en es; do
    rm -rf "$C/home3"; mkdir -p "$C/home3/Desktop"
    env TMPDIR="$C" UI_LANG=$l "$(tr '[:lower:]' '[:upper:]' <<< "$SLUG")KIT_WAIT_S=1" HOME="$C/home3" PATH="$C/bin:/usr/bin:/bin:/usr/sbin:/sbin" /bin/bash "$CK/${SLUG}kit.sh" < /dev/null > "$C/alone" 2>&1 &
    run=$!
    for _ in $(seq 240); do kill -0 "$run" 2>/dev/null || break; sleep 0.5; done
    kill -KILL "$run" 2>/dev/null; wait "$run" 2>/dev/null
    grep -q '; guided\.tone)' "$C/alone" && grep -q '^== Summary' "$C/alone" && fits80 < "$C/alone"; ok $? "kit, nobody there ($l): it runs to its summary, and every line fits 80 columns"
    unzip -p "$C/home3/Desktop/rane-$SLUG-results-"*.zip '*/results.txt' > "$C/alone-results" 2>/dev/null
    # Before the summary: nothing but results, each with its four fields.
    [ "$(sed '/^== Summary/,$d' "$C/alone-results" | grep -c .)" -ge 8 ] && ! sed '/^== Summary/,$d' "$C/alone-results" | grep . | grep -vqE "^(DONE|FAIL|SKIP)"$'\t[^\t]+\t[^\t]+\t.'; ok $? "kit, nobody there ($l): the results file's lines are whole"
done

# The same kit where the panel is installed and the driver isn't, with a plutil that prints its error as macOS 12's does.
mkdir -p "$C/home2/Desktop"; rm "$C/Info.plist"
# shellcheck disable=SC2016  # the stand-in's own lines, not expanded
printf '%s\n' '#!/bin/bash' 'for f; do :; done; [ -f "$f" ] && exec /usr/bin/plutil "$@"; echo "$f: file does not exist or is not readable"; exit 1' > "$C/bin/plutil"
chmod +x "$C/bin/plutil"
env TMPDIR="$C" UI_LANG=en HOME="$C/home2" PATH="$C/bin:/usr/bin:/bin:/usr/sbin:/sbin" /bin/bash "$CK/${SLUG}kit.sh" < /dev/null > "$C/nodriver" 2>&1 &
run=$!
for _ in $(seq 120); do kill -0 "$run" 2>/dev/null || break; sleep 0.5; done
kill -KILL "$run" 2>/dev/null; wait "$run" 2>/dev/null
grep -q "Install the driver first" "$C/nodriver" && fits80 < "$C/nodriver"; ok $? "kit, no driver installed: it says so and stops, whatever plutil prints"

if [ $fails = 0 ]; then echo "kittest: PASS"; else echo "kittest: FAIL ($fails)"; exit 1; fi
