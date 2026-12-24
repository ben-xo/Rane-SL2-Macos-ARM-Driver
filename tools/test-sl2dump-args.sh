#!/bin/bash
# test-sl2dump-args.sh: sl2dump's argument rules, tested on a build that stops once the arguments are parsed
# (-DSL2DUMP_ARGS_ONLY), so no device is looked for: safe with a box attached.
# - No file, two files, and an unknown option: a usage error (exit 2) that gives the usage.
# - A file, with or without --verify: parsed as given (exit 0).
# - --help (-h) and --version: printed on stdout, exit 0, whatever else is given.
# Prints PASS or FAIL for each case, then the summary; exit status 0 = every case passed.
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
clang -fobjc-arc -O0 -Wall -Wextra -Wno-unused-parameter -Werror -DSL2DUMP_ARGS_ONLY -DSL2_VERSION=\"args-test\" -framework Foundation -framework CoreAudio \
    "$ROOT/tools/sl2dump.m" "$ROOT/tools/SL2Passthrough.m" -o "$T/sl2dump" || { echo "FAIL: build"; exit 1; }

fails=0
# <want exit> <text the output must hold> <args...>
case_() {
    local want=$1 text=$2; shift 2
    local out rc
    out=$("$T/sl2dump" "$@" 2>&1); rc=$?
    if [ "$rc" = "$want" ] && printf '%s' "$out" | grep -qF -- "$text"; then
        echo "PASS  sl2dump $*  -> exit $rc"
    else
        echo "FAIL  sl2dump $*  -> exit $rc (want $want, with \"$text\"): $(printf '%s' "$out" | head -1)"
        fails=$((fails + 1))
    fi
}

# Usage errors.
case_ 2 "no file given"                     # no arguments at all
case_ 2 "no file given"            --verify
case_ 2 "more than one file"       a.bin b.bin
case_ 2 "unknown argument"         --verfiy a.bin
case_ 2 "sl2dump --verify FILE.bin"  --bogus      # the usage is given
# --help and --version: answered at once.
case_ 0 "It only reads"                     --help
case_ 0 "Exit status:"                      -h
case_ 0 "sl2dump args-test"                 --version
case_ 0 "sl2dump args-test"                 --version a.bin b.bin
# Valid: parsed as given.
case_ 0 "verify 0; file a.bin"              a.bin
case_ 0 "verify 1; file a.bin"              --verify a.bin
case_ 0 "verify 1; file a.bin"              a.bin --verify

if [ $fails = 0 ]; then echo "test-sl2dump-args: PASS"; else echo "test-sl2dump-args: FAIL ($fails)"; exit 1; fi
