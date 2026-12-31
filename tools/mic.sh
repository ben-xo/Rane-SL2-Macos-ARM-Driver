# shellcheck shell=bash
# mic.sh: macOS's permission for the microphone, sourced by hwtest.sh, validate.sh and the SL drivers' test kit. macOS
# treats every audio input as a microphone, the box's too: the app a test runs in (Terminal) has to be allowed it. Until
# the person has answered macOS's question, a stream's start is held, and then fails; once it's refused, everything
# recorded is silence.
#
#   mic_status                      macOS's answer now: allowed, refused, restricted, undecided, or "not known". It only
#                                   reads: it raises no question, and changes no setting
#   mic_open <stream command...>    before a run's first stream: the question put to the person if macOS is going to ask
#                                   it, then a stream of 1 s, which the command plays. 0: go on (FIRST_RC says whether
#                                   that stream ran); 1: nothing can be recorded (MIC says why)
#   mic_said                        the answer and the first stream, for a run's record
#   mic_why <what> <again>          for a run that stops there: why, and what to do about it, in one line. <what>: what
#                                   was to run ("the tests"); <again>: "them" or "it"
#
# The script that sources it has mic_act <en> <es>, which prints the prompt in its own form, and mic_say <en> <es>, a plain
# line. DEV is tools/device.sh's or tools/facts.sh's.
# The same in the SL 2, SL 3, SL 4 and Sixty-series drivers.
# shellcheck disable=SC2034  # what mic_open found is for the script that sources this
MIC_WAIT=${RANE_MIC_WAIT:-900}   # how long the question may wait for its answer: the person may not be at the Mac yet
MIC=""                           # mic_status's answer
MIC_WAS=""                       # what it was before the question
MIC_S=0                          # how long the answer took
FIRST_RC=""; FIRST_S=""; FIRST_SAID=""   # the first stream: its status, the seconds it took to start, its last line
BG=${BG:-}                       # the stream's pid while it runs, for a script that stops it when it's ended early

# osascript runs as part of the app that started the script, so macOS answers for that app. The class is looked up by its
# name: importing AVFoundation loads it, but doesn't define $.AVCaptureDevice. "soun" is AVMediaTypeAudio.
mic_status() {
    # shellcheck disable=SC2016  # the script is JavaScript: its $ is the Objective-C bridge
    case $(osascript -l JavaScript -e 'ObjC.import("AVFoundation"); $.NSClassFromString("AVCaptureDevice").authorizationStatusForMediaType("soun")' 2>/dev/null) in
        0) echo undecided ;; 1) echo restricted ;; 2) echo refused ;; 3) echo allowed ;; *) echo "not known" ;;
    esac
}

# mic_stop_stream: ends the stream. TERM, as a background command starts with INT ignored, and a stream whose start is
# held hasn't set its own handler yet.
mic_stop_stream() { kill "$BG" 2>/dev/null; wait "$BG" 2>/dev/null; BG=""; }

mic_open() {
    local t0 s0 out
    local en="macOS asks about the microphone, click Allow (or OK): macOS treats the $DEV's input as one."
    local es="macOS pregunta por el micrófono, haz clic en Permitir (u OK): macOS trata la entrada de la $DEV como uno."
    MIC=$(mic_status); MIC_WAS=$MIC; MIC_S=0; FIRST_RC=""; FIRST_S=""; FIRST_SAID=""
    case $MIC in
        refused | restricted) return 1 ;;
        # With other boxes on this Mac, one unanswered wait is enough: nobody is there for the next box's either.
        undecided) [ -z "${RANE_TOGETHER:-}" ] || [ ! -e "$RANE_TOGETHER/mic-unanswered" ] || return 1
            mic_act "When $en" "Cuando ${es/pregunta/pregunte}" ;;
        "not known") mic_say "If $en" "Si $es" ;;
    esac
    out=$(mktemp "${TMPDIR:-/tmp}/rane-mic.XXXXXX") || return 0
    t0=$SECONDS
    while :; do
        s0=$SECONDS
        "$@" > "$out" 2>&1 &
        BG=$!
        while kill -0 "$BG" 2>/dev/null; do
            sleep 0.5
            [ "$MIC" = undecided ] || continue
            MIC=$(mic_status); MIC_S=$((SECONDS - t0))
            [ "$MIC" = undecided ] && [ $MIC_S -lt "$MIC_WAIT" ] && continue
            # Answered, or the wait is over: this stream was held for the question, so it says nothing of a start.
            mic_stop_stream
            case $MIC in
                refused | restricted) rm -f "$out"; return 1 ;;
                undecided) rm -f "$out"; [ -z "${RANE_TOGETHER:-}" ] || touch "$RANE_TOGETHER/mic-unanswered"; return 1 ;;
            esac
            continue 2
        done
        # The stream ended by itself. While the question still waits, that was its start giving up: start another.
        if [ "$MIC" = undecided ]; then sleep 1; continue; fi
        wait "$BG" 2>/dev/null; FIRST_RC=$?; BG=""
        FIRST_S=$((SECONDS - s0 - 1)); [ $FIRST_S -ge 0 ] || FIRST_S=0
        FIRST_SAID=$(tail -1 "$out"); rm -f "$out"
        return 0
    done
}

mic_said() {
    local s=$MIC
    [ "$MIC_WAS" != undecided ] || if [ "$MIC" = undecided ]; then s="undecided, no answer in $MIC_S s"; else s="undecided, then $MIC after $MIC_S s"; fi
    case $FIRST_RC in
        "") ;;
        0) s="$s; the first stream started in about $FIRST_S s" ;;
        *) s="$s; the first stream didn't start (after $FIRST_S s): $FIRST_SAID" ;;
    esac
    echo "$s"
}

mic_why() {
    if [ "$MIC" = undecided ]; then
        echo "macOS's question about the microphone wasn't answered, so no stream can start. Run $1 again, and click Allow (or OK) when macOS asks."
    else
        echo "macOS has refused the microphone to the app running $1, so everything recorded is silence. Turn on Terminal in System Settings → Privacy & Security → Microphone, quit Terminal, and run $2 again."
    fi
}
