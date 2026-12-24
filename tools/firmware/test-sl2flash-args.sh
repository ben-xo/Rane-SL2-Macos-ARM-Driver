#!/bin/bash
# test-sl2flash-args.sh: sl2flash's argument rules, tested on a build that stops once the arguments are
# parsed (-DSL2FLASH_ARGS_ONLY), so no image is read and no device is looked for: safe with a box attached.
# - No action, two actions, --force or --yes alone or with --check, and unknown arguments: a usage error
#   (exit 2) that names the actions, before anything else.
# - Each valid action, with its options: parsed as given (exit 0).
# - --help (-h) and --version: printed on stdout, exit 0, whatever else is given.
# Prints PASS or FAIL for each case, then the summary; exit status 0 = every case passed.
set -u
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
clang -fobjc-arc -O0 -Wall -Wextra -Wno-unused-parameter -Werror -DSL2FLASH_ARGS_ONLY -DSL2_VERSION=\"args-test\" -I"$ROOT/tools" \
    -framework Foundation -framework CoreAudio -framework IOKit -framework IOUSBHost \
    "$ROOT/tools/firmware/sl2flash.m" "$ROOT/tools/SL2Passthrough.m" -o "$T/sl2flash" || { echo "FAIL: build"; exit 1; }

fails=0
# <want exit> <text the output must hold> <args...>
case_() {
    local want=$1 text=$2; shift 2
    local out rc
    out=$("$T/sl2flash" "$@" 2>&1); rc=$?
    if [ "$rc" = "$want" ] && printf '%s' "$out" | grep -qF -- "$text"; then
        echo "PASS  sl2flash $*  -> exit $rc"
    else
        echo "FAIL  sl2flash $*  -> exit $rc (want $want, with \"$text\"): $(printf '%s' "$out" | head -1)"
        fails=$((fails + 1))
    fi
}

# Usage errors: each names the actions and exits 2.
case_ 2 "no action given"                 # no arguments at all
case_ 2 "no action given"        --force
case_ 2 "no action given"        --yes
case_ 2 "no action given"        --firmware /nonexistent --wait 5 --blank-fx2
case_ 2 "more than one action"   --check --update
case_ 2 "more than one action"   --update --backup-only
case_ 2 "more than one action"   --check --backup-only
case_ 2 "more than one action"   --dry-run --check
case_ 2 "not --check"            --check --force
case_ 2 "not --check"            --dry-run --yes
case_ 2 "unknown argument"       --upgrade
case_ 2 "--update | --check | --backup-only"    # the usage names the three actions
# --help and --version: answered at once, before the other arguments are judged.
case_ 0 "write the Rane SL 2's firmware"         --help
case_ 0 "Exit status:"                           -h
case_ 0 "--update | --check | --backup-only"     --help --update --check
case_ 0 "sl2flash args-test"                     --version
case_ 0 "sl2flash args-test"                     --version --upgrade
# Valid: parsed as given.
case_ 0 "action update; force 0; yes 0"          --update
case_ 0 "action update; force 1; yes 1"          --update --force --yes
case_ 0 "action check; force 0; yes 0"           --check
case_ 0 "action check"                           --dry-run
case_ 0 "action backup-only; force 0; yes 1"     --backup-only --yes
case_ 0 "firmware /x; wait 5; blank-fx2 1"       --update --firmware /x --wait 5 --blank-fx2

if [ $fails = 0 ]; then echo "test-sl2flash-args: PASS"; else echo "test-sl2flash-args: FAIL ($fails)"; exit 1; fi
