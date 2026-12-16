# shellcheck shell=bash
# together.sh: sourced by validate.sh, hwtest.sh and tools/latency/dptest.sh: where a run stops for the runs on other
# boxes, when tools/validate-together.sh runs several drivers' validates at once on one Mac (docs/TEST-DESIGN.md,
# "Several boxes at once"). In a run by itself (RANE_TOGETHER unset) every function here returns at once.
#
#   meet <name>          wait until every box still running is here, or past it
#   turn <name>          wait for this box's turn: one box at a time, in the boxes' order; the others may carry on
#   turn_done
#   alone <name>         wait until every other box is stopped in one of these, then be the only one that runs
#   alone_done
#   pause_point          stop here while another box is alone, or waiting to be: only where nothing is under way
#   tell <name> <value>  say something to validate-together, without waiting
#   listen               what the person typed before now doesn't count: before a prompt that the next two go with
#   typed <text>         the person typed this, then Return; "": Return alone
#   skipped              the person asked to skip this step (s, then Return)
#   returned             the person pressed Return, with or without anything typed
#   without <name>       the person said at the start that they haven't got this (power: the boxes' power supplies)
#
# A box waits by writing "<n> <kind> <name>" to its ask file, and goes on when validate-together writes go.<n>, whose
# text is then in SAID. n counts up, in a file, since validate, hwtest and dptest each ask for the same box.
# The same in the SL 2, SL 3, SL 4 and Sixty-series drivers.
# shellcheck disable=SC2034
SAID=""
TOGETHER_BOX=${RANE_TOGETHER:+$RANE_TOGETHER/${RANE_TOGETHER_BOX:?together.sh: RANE_TOGETHER without RANE_TOGETHER_BOX}}
together() { [ -n "$TOGETHER_BOX" ]; }
together_ask() {   # <kind> <name>
    local n
    n=$(( $(cat "$TOGETHER_BOX/n" 2>/dev/null || echo 0) + 1 ))
    echo $n > "$TOGETHER_BOX/n"
    # Written beside it and renamed, so it's never read half written.
    echo "$n $1 $2" > "$TOGETHER_BOX/ask.new"; mv "$TOGETHER_BOX/ask.new" "$TOGETHER_BOX/ask"
    until [ -e "$TOGETHER_BOX/go.$n" ]; do
        kill -0 "$(cat "$RANE_TOGETHER/pid")" 2>/dev/null || { echo "together: validate-together has ended: stopping"; exit 1; }
        sleep 0.2
    done
    SAID=$(cat "$TOGETHER_BOX/go.$n"); rm -f "$TOGETHER_BOX/go.$n"
}
meet() { together || return 0; together_ask meet "$1"; }
turn() { together || return 0; together_ask turn "$1"; }
turn_done() { together || return 0; together_ask turn_done -; }
alone() { together || return 0; together_ask alone "$1"; }
alone_done() { together || return 0; together_ask alone_done -; }
pause_point() { together || return 0; [ ! -e "$RANE_TOGETHER/hold" ] || together_ask pause -; }
tell() { together || return 0; echo "$2" > "$TOGETHER_BOX/told.$1.new"; mv "$TOGETHER_BOX/told.$1.new" "$TOGETHER_BOX/told.$1"; }
listen() { together || return 0; rm -f "$RANE_TOGETHER/key"; }
returned() { together && [ -e "$RANE_TOGETHER/key" ]; }
typed() { returned && [ "$(cat "$RANE_TOGETHER/key")" = "$1" ]; }
skipped() { typed s; }
without() { together && [ -e "$RANE_TOGETHER/without.$1" ]; }
