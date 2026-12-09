#!/bin/bash
# stoplog.sh — what each stream stop left behind, read from a driver's log (the file named, or standard input).
# Prints one line, the result's detail, and exits 0 = pass, 1 = fail. validate's driver-log check and
# tools/latency/restartcheck.sh both use it, so they can't disagree. The bug catalogue's entry on a stop that
# finds transfers still queued after its second abort says what each line it reads tells.
#
# Fails:
# - an abort that failed with the box attached ("Stop: the <pipe> pipe's <first|second> abort failed"). One after
#   "USB disconnected", before the next stream starts, is expected: the box is gone.
# - "DBG stop: still N transfer(s) queued X ms after the last release, at this stream's start".
# - a count after the second abort ("DBG stop: N transfer(s) queued and not completed after the second abort",
#   N > 0) with no "DBG stop: the last queued transfer completed" line before the next stream starts or the log
#   ends.
# - a completion later than LATE_MAX_MS after the release.
# Passes a count that drained within LATE_MAX_MS, with a note. A stop with the box gone is exempt from the count
# rules: with the device gone its completions may never arrive, so a count proves nothing. A log from a build
# without the completion lines fails any count with the box attached, as nothing shows it drained.
LATE_MAX_MS=30   # the top of the completion-delivery stalls (AGENTS.md, "Platform lessons")
[ $# = 0 ] || exec < "$1"

# Each stop, from the lines that tell its story: the box gone (gone), a count after the second abort waiting for
# its completion (pend, and pgone for that stop's box), then that completion, a "still" line at the next start,
# or the next start with neither.
read -r total abortfail undrained still slow slowmax late latemax < <(grep -E 'after the second abort|queued transfer completed|DBG stop: still|abort failed|USB disconnected|Streaming stopped|Streaming started' | awk -v max_ms="$LATE_MAX_MS" '
    function settle() { if (pend > 0 && !pgone) undrained++; pend = 0 }
    /Streaming started/ { settle(); gone = 0; next }
    /USB disconnected/ { gone = 1; next }
    /Streaming stopped \(box disconnected\)/ { gone = 1; if (pend > 0) pgone = 1; next }
    /abort failed/ { if (!gone) abortfail++; next }
    /after the second abort/ { settle(); total++; match($0, /DBG stop: [0-9]+ transfer/); n = substr($0, RSTART + 10) + 0
        if (n > 0) { pend = n; pgone = gone }; next }
    /queued transfer completed/ { if (pend > 0 && !pgone) { ms = 0; if (match($0, /completed [0-9.]+ ms/)) ms = substr($0, RSTART + 10) + 0
            if (ms > max_ms) { slow++; if (ms > slowmax) slowmax = ms } else { late++; if (ms > latemax) latemax = ms } }
        pend = 0; next }
    /DBG stop: still/ { if (!(pend > 0 && pgone)) still++; pend = 0; next }
    END { settle(); printf "%d %d %d %d %d %.1f %d %.1f\n", total, abortfail, undrained, still, slow, slowmax, late, latemax }')

# What failed, if anything; else the stops checked, and the late completions as a note.
why=
[ "$abortfail" = 0 ] || why="$why; $abortfail failed abort(s) with the box attached"
[ "$undrained" = 0 ] || why="$why; $undrained of $total stops left a transfer queued with the box attached"
[ "$still" = 0 ] || why="$why; $still stop(s) still had transfers queued at the next stream's start"
[ "$slow" = 0 ] || why="$why; $slow stop(s) delivered a completion later than $LATE_MAX_MS ms (max $slowmax ms)"
[ -z "$why" ] || { echo "${why#; }"; exit 1; }
echo "$total debug stops checked, none left a transfer with the box attached$([ "$late" = 0 ] || echo "; $late stop(s) delivered a completion late (max $latemax ms), none failed")"
