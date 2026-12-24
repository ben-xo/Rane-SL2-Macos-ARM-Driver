# shellcheck shell=bash
# sections.sh: the sections of a hardware run, and the options that choose among them: --only-<section> and
# --no-<section>, the same in validate-together.sh, validate.sh and hwtest.sh, which source it. Run by itself, it
# prints the list as docs/TEST-DESIGN.md, "Sections", has it (check-package's check 16 compares them).
#
# SECTIONS is the one list: "<name>|<the scripts that have it>|<whether somebody is needed: you or auto>|<what it is>".
#
#   sections_for <script> [<section>...]   first: which script this is, and the sections this device has nothing for
#   section_option <argument>              whether it's one of these options; if so, it's noted
#   sections_set                           after the last: 0, or 1 having said what is wrong
#   asked <section>...                     whether any of these is chosen
#   ran <section>                          something of it was tested (passed or failed)
#   undone <section>                       something of it was left undone by whoever had to do it: nobody came, or they
#                                          skipped it
#   absent <section>                       this device has nothing in it, so nothing is missing
#   ran_there <file>                       what another script noted, run with SECTIONS_RAN=<file>
#   missed, in_part                        the chosen sections nothing of was done, and those done only in part
#   section_flags <section>...             the options that give another script what is chosen of these, all the sections
#                                          it has: nothing for a whole run. Only where at least one is asked
#   narrowed <PASS|FAIL>                   for the end of a verdict: "" for a whole run; else what ran, for a PASS also
#                                          what wasn't done, and that it isn't a full validation
#   not_asked_for                          the sections left out, for the summary: never mixed with what should have run
#   sections_help                          the options and this script's sections, for --help
#   keeps_awake                            what stops the Mac from being put to sleep, named; 1 if nothing does
#   say_awake                              for a run's opening: that, and what to do about it, if sleep is chosen
#
# A run never says a plain PASS if a section was left out, or a chosen one wasn't done in full, whoever decided it: so
# it can't be taken for the whole run before a merge or a release.
# The same in the SL 2, SL 3, SL 4 and Sixty-series drivers.
SECTIONS=(
    "debug|validate validate-together|auto|the debug build: installed, then its automatic tests, with its counters and faults"
    "basics|hwtest validate validate-together|auto|the automatic tests that need no loopback"
    "audio|hwtest validate validate-together|auto|the automatic tests through the loopback"
    "switches|hwtest validate validate-together|you|the switches, and the device's own steps"
    "sleep|hwtest validate validate-together|you|the Mac's sleep"
    "replug|hwtest validate validate-together|you|unplugging and plugging back in, idle and with a stream running"
    "serato|validate validate-together|you|Serato DJ Pro 2.5.5, opened by the test, and quit"
    "kit|validate-together|you|the test kit"
    "power|validate-together|you|a power supply, plugged into the device and out again"
    "flash|validate-together|you|the flashers' tests on stand-ins, with every Rane device unplugged"
)
SEC_SCRIPT=""; SEC_HAVE=""; SEC_LACK=""; SEC_ON=""; SEC_ONLY=""; SEC_NO=""; SEC_RAN=""; SEC_UNDONE=""; SEC_ABSENT=""; SEC_PHYSICAL=1

sec_part() {   # <section> <2: scripts, 3: who, 4: what>
    local s; for s in "${SECTIONS[@]}"; do [ "${s%%|*}" = "$1" ] && { echo "$s" | cut -d'|' -f"$2"; return; }; done
}
sec_in() { case " $2 " in *" $1 "*) return 0 ;; esac; return 1; }   # <word> <words>
sec_list() {   # <word>...: "a", "a and b", "a, b and c"
    local out="" n=$# i=0 w
    for w in "$@"; do i=$((i + 1)); if [ $i = 1 ]; then out=$w; elif [ $i = "$n" ]; then out="$out and $w"; else out="$out, $w"; fi; done
    echo "$out"
}
# sec_of <list>: sec_list of one of the lists here (SEC_HAVE, SEC_ON and the others), which are strings of names.
# shellcheck disable=SC2086  # the list's names, one argument each
sec_of() { sec_list $1; }
sections_for() {
    local s; SEC_SCRIPT=$1; shift; SEC_LACK="$*"
    for s in "${SECTIONS[@]}"; do
        s=${s%%|*}; sec_in "$SEC_SCRIPT" "$(sec_part "$s" 2)" && ! sec_in "$s" "$SEC_LACK" && SEC_HAVE="$SEC_HAVE $s"
    done
    SEC_ON=$SEC_HAVE
}
section_option() {
    case $1 in
        --no-physical) SEC_PHYSICAL=0 ;;
        --only-?*) SEC_ONLY="$SEC_ONLY ${1#--only-}" ;;
        --no-?*) SEC_NO="$SEC_NO ${1#--no-}" ;;
        *) return 1 ;;
    esac
}
sections_set() {
    local s on="" have in; have=$(sec_of "$SEC_HAVE")
    for s in $SEC_ONLY $SEC_NO; do
        sec_in "$s" "$SEC_HAVE" && continue
        if sec_in "$s" "$SEC_LACK"; then echo "There is nothing for $s on this device. The sections: $have."
        elif in=$(sec_part "$s" 2) && [ -n "$in" ]; then echo "$SEC_SCRIPT has no section $s: it's in $(sec_of "$in"). Its sections: $have."
        else echo "There is no section $s. The sections: $have."; fi
        return 1
    done
    if [ -n "$SEC_ONLY" ] && { [ -n "$SEC_NO" ] || [ $SEC_PHYSICAL = 0 ]; }; then
        echo "Give --only-<section> or --no-<section> (--no-physical is one), not both. The sections: $have."; return 1
    fi
    for s in $SEC_HAVE; do
        if [ -n "$SEC_ONLY" ]; then sec_in "$s" "$SEC_ONLY" || continue
        else sec_in "$s" "$SEC_NO" && continue; [ $SEC_PHYSICAL = 0 ] && [ "$(sec_part "$s" 3)" = you ] && continue; fi
        on="$on $s"
    done
    SEC_ON=$on
    [ -n "$SEC_ON" ] || { echo "That leaves nothing to run. The sections: $have."; return 1; }
}
asked() { local s; for s in "$@"; do sec_in "$s" "$SEC_ON" && return 0; done; return 1; }
# With SECTIONS_RAN, a file, a script that runs another learns what ran there: a line each, "<ran|undone|absent> <section>".
sec_note() { [ -z "${SECTIONS_RAN:-}" ] || echo "$1 $2" >> "$SECTIONS_RAN"; return 0; }
ran() { sec_in "$1" "$SEC_RAN" || SEC_RAN="$SEC_RAN $1"; sec_note ran "$1"; }
undone() { sec_in "$1" "$SEC_UNDONE" || SEC_UNDONE="$SEC_UNDONE $1"; sec_note undone "$1"; }
absent() { sec_in "$1" "$SEC_ABSENT" || SEC_ABSENT="$SEC_ABSENT $1"; sec_note absent "$1"; }
ran_there() { local w s; while read -r w s; do case $w in ran | undone | absent) $w "$s" ;; esac; done < <(cat "$1" 2>/dev/null); return 0; }
missed() {
    local s out=""
    for s in $SEC_ON; do sec_in "$s" "$SEC_RAN" || { sec_in "$s" "$SEC_ABSENT" && ! sec_in "$s" "$SEC_UNDONE"; } || out="$out $s"; done
    echo "${out# }"
}
in_part() { local s out=""; for s in $SEC_ON; do sec_in "$s" "$SEC_RAN" && sec_in "$s" "$SEC_UNDONE" && out="$out $s"; done; echo "${out# }"; }
section_flags() {
    local s f=""
    for s in "$@"; do
        if [ -n "$SEC_ONLY" ]; then asked "$s" && f="$f --only-$s"; else asked "$s" || f="$f --no-$s"; fi
    done
    echo "${f# }"
}
not_asked_for() { local s out=""; for s in $SEC_HAVE; do asked "$s" || out="$out $s"; done; sec_of "$out"; }
narrowed() {
    local s did="" base="" not part but=""
    not=$(missed); part=$(in_part)
    if [ -n "$SEC_ONLY" ] && [ -n "$(not_asked_for)" ]; then
        for s in $SEC_ON; do sec_in "$s" "$SEC_RAN" && did="$did $s"; done
        base=", only $([ -n "$did" ] && sec_of "$did" || echo "what prepares them")"
    elif [ -n "$(not_asked_for)" ]; then base=", all but $(not_asked_for)"; fi
    if [ "$1" = PASS ]; then
        [ -z "$not" ] || { but="$(sec_of "$not") $(case "$not" in (*' '* | switches) echo "weren't" ;; (*) echo "wasn't" ;; esac) done"; }
        [ -z "$part" ] || but="$but${but:+, and }$(sec_of "$part") $([ -n "$but" ] || case "$part" in (*' '* | switches) echo "were done " ;; (*) echo "was done " ;; esac)only in part"
    fi
    if [ -n "$base" ]; then but=${but:+; $but}; else but=${but:+, but $but}; fi
    [ -z "$base$but" ] || echo "$base$but (not a full validation)"
}
# What keeps the Mac awake even when somebody puts it to sleep (a PreventSystemSleep assertion: pmset -g assertions), by
# the program that holds it and its own name for it. An app that only holds off idle sleep doesn't count.
keeps_awake() {
    local all who; all=$(pmset -g assertions 2>/dev/null)
    grep -qE '^ *PreventSystemSleep +1' <<< "$all" || return 1
    who=$(sed -nE 's/^ *pid [0-9]+\((.*)\): \[[^]]*\] [0-9:]+ PreventSystemSleep named: "(.*)" *$/\1 ("\2")/p' <<< "$all" | sort -u | paste -sd, - | sed 's/,/, /g')
    [ -n "$who" ] || who="something that pmset -g assertions doesn't name"
    echo "$who"
}
say_awake() {
    local a; asked sleep && a=$(keeps_awake) || return 0
    echo "The Mac can't sleep now, so the sleep test would be left out: $a."
    echo "If that's Internet Sharing, turn it off before you start: System Settings → General → Sharing."
}
# nothing_ran: in a run of chosen sections, none of them was tested: no verdict then.
nothing_ran() { [ -n "$SEC_ONLY" ] && [ -z "$SEC_RAN" ]; }
sections_help() {
    local s
    echo "Choosing what to run: --only-<section>, or --no-<section>, each as often as needed, but not both kinds together."
    echo "--no-physical leaves out every section marked *, which needs somebody at the ${UNIT:-boxes}. The sections:"
    for s in $SEC_HAVE; do printf '  %-10s%s %s\n' "$s" "$([ "$(sec_part "$s" 3)" = you ] && echo '*' || echo ' ')" "$(sec_part "$s" 4)"; done
}
# Run by itself: the list, as Markdown.
if [ "${BASH_SOURCE[0]}" = "$0" ]; then
    echo "| Section | What it runs | Needs somebody | In |"
    echo "|---|---|---|---|"
    for s in "${SECTIONS[@]}"; do
        n=${s%%|*}; w=$(sec_part "$n" 4)
        echo "| \`$n\` | $(echo "${w:0:1}" | tr '[:lower:]' '[:upper:]')${w:1} | $([ "$(sec_part "$n" 3)" = you ] && echo yes || echo no) | $(for x in $(sec_part "$n" 2); do echo "\`$x\`"; done | paste -sd, - | sed 's/,/, /g') |"
    done
fi
