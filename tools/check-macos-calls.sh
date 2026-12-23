#!/bin/bash
# check-macos-calls.sh [--names] <binary>...: nothing a built program calls is missing on macOS 12, the oldest the
# driver is for. The compiler checks what Apple's headers mark with a version (-Werror=unguarded-availability), but not
# every call is marked: IOUSBHost's currentMicroframeWithTime:error: isn't, and no macOS from 12 to 15 has it. Calling it
# there throws, in the middle of starting a stream (the bug catalogue in docs/*-AUDIO-ENGINE.md: on macOS 12 to 15 no
# stream started).
#
# Every system function and class (nm) and every Objective-C method name (the __objc_methname section) in both slices has
# to be in tools/macos12-calls.txt: `sym` and `sel` lines were found on a Mac with macOS 12, by tools/macos-calls.m; a
# `newer` line is a call that macOS 12 doesn't have and the program asks for before it uses it, with where it asks.
# A name that isn't there: look it up on such a Mac (--names prints what to ask), and add it only if it's found.
#
# The limit: a method is checked by its name only. A built program doesn't record which class it sends a message to, so a
# `sel` line says only that some class on macOS 12 has a method of that name (the class macos-calls.m found is noted after
# it, and not compared). A method added to an IOUSBHost class after macOS 12 under a name that a class of Foundation
# already had would pass. Uniquely named methods, such as currentMicroframeWithTime:error:, are what this catches.
# Exit 0 if every name is there; 1 if not, or if a binary can't be read.
root=$(cd "$(dirname "$0")/.." && pwd)
LIST="$root/tools/macos12-calls.txt"
names=0; [ "${1:-}" = --names ] && { names=1; shift; }
[ $# -gt 0 ] || { echo "usage: check-macos-calls.sh [--names] <binary>..."; exit 1; }

# called <binary>: what it calls, one "sym <name>" or "sel <name>" a line.
called() {
    local a archs syms sels
    archs=$(lipo -archs "$1" 2>/dev/null) || { echo "check-macos-calls: FAIL: lipo can't read $1" >&2; return 1; }
    for a in $archs; do
        syms=$(nm -arch "$a" -u "$1") && [ -n "$syms" ] || { echo "check-macos-calls: FAIL: no symbols read from $1 ($a)" >&2; return 1; }
        sels=$(otool -arch "$a" -v -s __TEXT __objc_methname "$1") || { echo "check-macos-calls: FAIL: otool can't read $1 ($a)" >&2; return 1; }
        echo "$syms" | awk 'NF { print "sym " $1 }'
        echo "$sels" | awk '$1 ~ /^[0-9a-f]+$/ && NF == 2 { print "sel " $2 }'
    done
}

status=0
for bin in "$@"; do
    all=$(called "$bin") || { status=1; continue; }
    all=$(echo "$all" | LC_ALL=C sort -u)
    if [ $names = 1 ]; then echo "$all"; continue; fi
    [ -s "$LIST" ] || { echo "check-macos-calls: FAIL: no $LIST"; exit 1; }
    missing=$(echo "$all" | awk 'NR == FNR { if ($1 == "sym" || $1 == "sel") ok[$1 " " $2] = 1; else if ($1 == "newer") ok["sel " $2] = 1; next } !($0 in ok)' "$LIST" -)
    if [ -n "$missing" ]; then
        echo "check-macos-calls: FAIL: $(basename "$bin") calls what isn't known to be on macOS 12:"
        echo "$missing" | sed 's/^sym /  function or class /; s/^sel /  method /'
        status=1
    else
        echo "check-macos-calls: all $(echo "$all" | wc -l | tr -d ' ') calls in $(basename "$bin") are on macOS 12, or asked for first"
    fi
done
exit $status
