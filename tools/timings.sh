#!/bin/bash
# timings.sh <validate run folder | test kit results (zip or folder) | hwtest timings file> — the times a run
# measured, each as docs/PHRASES.md, section 2, gives it ("about 17 min", "about 80 s") and with its source, for
# the texts that give them: validate's device block, hwtest's progress labels, the test kit's maintainer notes.
#   timings.sh --about <minutes>    one time in that form (validate's prologue)
#   timings.sh --compare <after> <for> <run> <run folder>
#                                   validate's Timings block: the run's times against its device block's
#                                   AT_BOX_AFTER_MIN, AT_BOX_FOR_MIN and RUN_MIN ("" = no measured time), and, for
#                                   the maintainers, a line for each one with no time or off by more than a quarter
# It reads what each tool writes: validate's timings.txt (one line per phase, the steps at the box, the Serato
# step, the whole run), hwtest's hwtest-timings.txt (its steps, tests, progress labels and steps at the box),
# the kit's timings.txt and steps.txt, and its diagnostic's "== Run time", or the Sixty-series kit's
# results.json (its steps' seconds; run_seconds, at_box_seconds, at_box_prompt_seconds and at_box_wait_seconds
# where it has them). For a validate run folder from before timings.txt, it finds the same times in validate.txt's
# lines and the driver's log, and says so.
# The same in the SL 2, SL 3, SL 4 and Sixty-series drivers.
set -u

# A time in minutes (decimals allowed) as docs/PHRASES.md, section 2, gives it: "about <N> min", rounded to the
# nearest, or "about <N> s" under 2 min.
about() { awk -v m="$1" 'BEGIN { if (m < 2) printf "about %d s\n", m * 60 + 0.5; else printf "about %d min\n", m + 0.5 }'; }
# Seconds as minutes, to one decimal.
mins() { awk -v s="$1" 'BEGIN { printf "%.1f\n", s / 60 }'; }

# ------------------------------------------------------------------------------------------- validate's run

# <run folder>: the run's times as "key value" lines, in seconds from the run's start: at_box_prompt (the first
# prompt at the box), at_box_start (the first change made there, where the steps at the box start), at_box_end
# (or at_box_none <why>, or at_box_nobody <the seconds waited from that prompt> <the wait hwtest gave>: nobody
# came), serato (its seconds), run, note <what to know about them>, and source <how they were found>.
validate_times() {
    local d=$1 stamp t0 s0 end dl
    if [ -f "$d/timings.txt" ]; then
        awk '/^at_box_prompt /{ print "at_box_prompt " $3 }
             /^at_box_start /{ print "at_box_start " $3 } /^at_box_end /{ print "at_box_end " $3 }
             /^at_box_none /{ $1 = ""; print "at_box_none" $0 } /^at_box_nobody /{ print "at_box_nobody " $4 " " $5 }
             /^serato_start /{ s = $3 } /^serato_end /{ print "serato " $3 - s } /^run_end /{ print "run " $3 }' "$d/timings.txt"
        echo "source its timings.txt"
        return
    fi
    # An older run: its start from the folder's name, each phase's from its line in validate.txt, the Serato step
    # from its phase, the end from validate.txt's last change. The steps at the box: their first prompt at the
    # divider before it (validate.txt's prompts carry no time); their start at the driver's log line for the
    # change that prompt waits for, where the driver logs one (the box's rate switch, an unplug), else at the
    # prompt; their end at the end of that hwtest phase, as the line that ends them carries no time either.
    stamp=$(basename "$d" | grep -oE '[0-9]{8}-[0-9]{6}$') || { echo "source none: no timings.txt, and not a validate-<date>-<time> folder"; return; }
    grep -qE '^--- (Phase [A-Z]+|[0-9]+)\. [0-9]' "$d/validate.txt" ||
        { echo "source none: no timings.txt, and validate.txt's lines have no times (a run from before they did)"; return; }
    t0=$(date -j -f '%Y%m%d-%H%M%S' "$stamp" +%s)
    s0=$(( 10#${stamp:9:2} * 3600 + 10#${stamp:11:2} * 60 + 10#${stamp:13:2} ))
    end=$(( $(stat -f %m "$d/validate.txt") - t0 ))
    dl=$d/driver.log; [ -f "$dl" ] || dl=/dev/null
    awk -v s0="$s0" -v end="$end" -v dl="$dl" '
        function off(hms,   a) { split(hms, a, ":"); return (a[1] * 3600 + a[2] * 60 + a[3] - s0 + 86400) % 86400 }
        FILENAME != dl && /^--- (Phase [A-Z]+|[0-9]+)\. [0-9][0-9]:[0-9][0-9]:[0-9][0-9] / {
            t = off($0 ~ /^--- Phase/ ? $4 : $3); np++; ps[np] = t
            if ($0 ~ /Serato/) sp = np
        }
        FILENAME != dl && /== (Step [0-9]+|[0-9]+)\. steps at the box \([0-9][0-9]:[0-9][0-9]:[0-9][0-9]\)/ { match($0, /\([0-9][0-9]:[0-9][0-9]:[0-9][0-9]\)/); div = off(substr($0, RSTART + 1, 8)) }
        FILENAME != dl && !started && /\(waits up to .*; phys\./ {
            started = 1; abp = div; pp = np; match($0, /phys\.[a-z.]+/); pid = substr($0, RSTART, RLENGTH)
        }
        FILENAME == dl && $2 ~ /^[0-9:.]+/ && /The box changed its rate| USB disconnected/ {
            nc++; ct[nc] = off(substr($2, 1, 8)); cw[nc] = /The box changed its rate/ ? "rate" : "replug"
        }
        END {
            ps[np + 1] = end
            if (started) {
                hwend = ps[pp + 1]; abs = ""
                want = pid ~ /^phys\.rate\./ ? "rate" : pid ~ /^phys\.replug\./ ? "replug" : ""
                for (i = 1; i <= nc && abs == ""; i++) if (cw[i] == want && ct[i] >= abp && ct[i] <= hwend) abs = ct[i]
                print "at_box_prompt " abp
                if (abs != "") print "at_box_start " abs
                else print "at_box_start " abp "\nnote the steps at the box start at their first prompt: the driver'"'"'s log has no line for the change it waits for (" pid ")"
                print "at_box_end " hwend
                print "note the steps at the box end at that hwtest phase'"'"'s end, so they include its last reads and summary"
            } else print "at_box_none no prompt at the box in validate.txt"
            if (sp) print "serato " ps[sp + 1] - ps[sp]
            print "run " end
        }' "$d/validate.txt" "$dl"
    echo "source no timings.txt (an older run): found in validate.txt's phase lines and hwtest's dividers, the driver's log and validate.txt's last change"
}

# <run folder>: what validate's device block measures, as "<name> <minutes>": AT_BOX_AFTER_MIN (to the first
# prompt at the box, when someone is needed there), AT_BOX_FOR_MIN (from the first change made there to the end of
# the last step), RUN_MIN (the whole run without the Serato step, which the prologue gives apart, and without the
# wait below), and SERATO_MIN; and, where someone took time to reach the box, AT_BOX_WAIT_S (the seconds from that
# prompt to that change) and RUN_WAITED_MIN (the whole run without the Serato step, the wait included). Where nobody
# came, AT_BOX_NOBODY_S <seconds> <the wait hwtest gave>: that wait, left out of RUN_MIN as well.
device_mins() {
    validate_times "$1" | awk '
        $1 == "at_box_prompt" { p = $2 } $1 == "at_box_start" { a = $2; ha = 1 } $1 == "at_box_end" { e = $2 }
        $1 == "serato" { s = $2 } $1 == "run" { r = $2 } $1 == "at_box_none" { none = 1 }
        $1 == "at_box_nobody" { nw = $2; ng = $3; none = 1 }
        END {
            if (ha && !none) {
                if (p == "") p = a
                printf "AT_BOX_AFTER_MIN %.1f\nAT_BOX_FOR_MIN %.1f\n", p / 60, (e - a) / 60
                if (a > p) w = a - p
                if (w) printf "AT_BOX_WAIT_S %d\n", w
            }
            if (nw) printf "AT_BOX_NOBODY_S %d %d\n", nw, ng
            if (r != "") printf "RUN_MIN %.1f\n", (r - s - w - nw) / 60
            if (r != "" && (w || nw)) printf "RUN_WAITED_MIN %.1f\n", (r - s) / 60
            if (s != "") printf "SERATO_MIN %.1f\n", s / 60
        }'
}

# <timings file>: each hwtest run in it: its automatic part, its steps at the box, and its progress labels
# (each label's stated time against this run's, and what to write where it's not timed or off by more than a
# quarter).
hwtest_report() {
    awk '
        function rnd(s) { return s < 120 ? sprintf("about %d s", s + 0.5) : sprintf("about %d min", s / 60 + 0.5) }
        function flush() {
            if (!label) return
            printf "  %s:\n", label
            a0 = abp != "" ? abp : abs
            if (a0 != "") printf "    automatic tests before the steps at the box: %.1f min (%s)\n", (a0 - st) / 60, rnd(a0 - st)
            if (abp != "" && abs != "" && abs > abp) printf "    the wait for someone to reach the box: %d s\n", abs - abp
            if (abs != "" && abe != "") printf "    the steps at the box: %.1f min (%s)\n", (abe - abs) / 60, rnd(abe - abs)
            if (skipped) print "    the steps at the box: nobody came"
            for (i = 1; i <= nl; i++) {
                l = lab[i]; s = ls[i]; said = ""
                if (match(l, /\(about [0-9]+ (s|min)\)/)) { said = substr(l, RSTART + 7, RLENGTH - 8); n = said + 0; said = (said ~ /min/) ? n * 60 : n }
                else if (match(l, /\([0-9]+ s\)/)) said = substr(l, RSTART + 1, RLENGTH - 2) + 0
                if (said == "") flag = "  <- no time stated: write (" rnd(s) ")"
                else if (said != "" && (s - said > said / 4 || said - s > said / 4)) flag = "  <- off by more than a quarter: write (" rnd(s) ")"
                else flag = ""
                printf "    %s: %d s%s\n", l, s, flag
            }
            label = ""; nl = 0; abp = ""; abs = ""; abe = ""; skipped = 0
        }
        $1 == "hwtest_start" { flush(); st = $3; label = $0; sub(/^hwtest_start [^ ]+ [^ ]+ /, "", label) }
        $1 == "at_box_prompt" { abp = $3 } $1 == "at_box_start" { abs = $3 } $1 == "at_box_end" { abe = $3 }
        $1 == "at_box_skipped" { skipped = 1 }
        $1 == "running" { nl++; ls[nl] = $2; l = $0; sub(/^running [0-9]+ /, "", l); lab[nl] = l }
        END { flush() }' "$1"
}

# <run folder>: validate's run, as the texts give its times.
validate_report() {
    local d=$1 src
    src=$(validate_times "$d" | sed -n 's/^source //p')
    echo "$d ($src)"
    validate_times "$d" | awk '$1 == "note" { sub(/^note /, ""); print "  note: " $0 }
        $1 == "at_box_none" { sub(/^at_box_none /, ""); print "  the steps at the box: not in this run (" $0 ")" }'
    device_mins "$d" | while read -r k m; do
        case $k in
            AT_BOX_AFTER_MIN) w="the steps at the box start after" ;;
            AT_BOX_FOR_MIN) w="the steps at the box take" ;;
            SERATO_MIN) w="the Serato step" ;;
            RUN_MIN) w="the whole run, without the Serato step and the wait for someone to reach the box" ;;
            AT_BOX_WAIT_S) printf '  the wait for someone to reach the box, in none of these times: %s s\n' "$m"; continue ;;
            AT_BOX_NOBODY_S) read -r wait_s came_s <<< "$m"; printf '  the steps at the box: nobody came within %s s; that wait, %s s, is in none of these times\n' "$came_s" "$wait_s"; continue ;;
            RUN_WAITED_MIN) printf '  the whole run without the Serato step, that wait included: %s min\n' "$m"; continue ;;
        esac
        printf '  %s: %s min (%s)   [%s=%s]\n' "$w" "$m" "$(about "$m")" "$k" "$m"
    done
    [ -f "$d/hwtest-timings.txt" ] && hwtest_report "$d/hwtest-timings.txt"
    return 0
}

# ---------------------------------------------------------------------------------------------- the kit

# sixty_json <results.json>: the Sixty-series kit's results as the SL kit's files have them: `key value` lines
# (run_seconds, at_box_seconds, at_box_prompt_seconds and at_box_wait_seconds where it has them, the steps' total,
# simulated, config), then one `step<tab>key<tab>section<tab>status<tab>seconds` line a step. JavaScript for Automation reads the JSON.
sixty_json() {
    osascript -l JavaScript - "$1" <<'EOF'
function run(argv) {
    var r = JSON.parse($.NSString.stringWithContentsOfFileEncodingError(argv[0], $.NSUTF8StringEncoding, null).js);
    var out = [], c = r.config || {}, steps = r.steps || [], total = 0;
    ["run_seconds", "at_box_seconds", "at_box_prompt_seconds", "at_box_wait_seconds"].forEach(function (k) { if (typeof r[k] === "number") out.push(k + " " + r[k]); });
    steps.forEach(function (t) { if (typeof t.seconds === "number") total += t.seconds; });
    out.push("steps_seconds " + total);
    if (r.simulated) out.push("simulated " + (c.simulator || "yes"));
    out.push("config " + c.model + ", firmware " + c.firmware + ", " + c.usb_link + " link, USB hubs " + c.hub_depth +
             "; driver " + c.driver_version + " (" + c.driver_build + "), kit " + c.kit_version + "; macOS " + c.macos +
             ", " + c.arch + ", " + c.mac_model);
    steps.forEach(function (t) {
        out.push(["step", t.key, t.section, t.status, typeof t.seconds === "number" ? t.seconds : ""].join("\t"));
    });
    return out.join("\n");
}
EOF
}

# <results folder>: the kit's run, as its maintainer notes give it, each step's seconds, and the diagnostic's run time.
kit_report() {
    local d=$1 j tim stp
    echo "$d (the test kit's results)"
    if [ -f "$d/results.json" ]; then
        # The Sixty-series kit: its JSON, in the SL kit's shape.
        j=$(sixty_json "$d/results.json") || { echo "  can't read results.json"; return 0; }
        tim=$(printf '%s\n' "$j" | sed '/^step\t/d')
        stp=$(printf 'key\tsection\tstatus\tseconds\n'; printf '%s\n' "$j" | sed -n 's/^step\t//p')
    elif [ -f "$d/timings.txt" ]; then
        tim=$(cat "$d/timings.txt"); stp=$(cat "$d/steps.txt" 2>/dev/null)
    else
        echo "  no timings.txt: a kit from before it recorded its times"; return 0
    fi
    printf '%s\n' "$tim" | awk '
        function rnd(s) { return s < 120 ? sprintf("about %d s", s + 0.5) : sprintf("about %d min", s / 60 + 0.5) }
        $1 == "simulated" { $1 = ""; print "  SIMULATED, not a tester'"'"'s run:" $0 }
        $1 == "run_seconds" { printf "  the whole run: %.1f min (%s)\n", $2 / 60, rnd($2); run = 1 }
        $1 == "at_box_seconds" { printf "  at the box, from the first change made there to the last step: %.1f min (%s)\n", $2 / 60, rnd($2) }
        $1 == "at_box_prompt_seconds" { ap = $2 } $1 == "at_box_wait_seconds" { aw = $2 }
        $1 == "steps_seconds" { steps = $2 }
        $1 == "config" { $1 = ""; cfg = "  configuration:" $0 }
        END { if (aw != "") printf "  the wait for someone to reach the box, from the first prompt%s, not in the time at the box: %d s\n", (ap != "" ? sprintf(" (%d s into the run)", ap) : ""), aw
              if (!run && steps != "") printf "  the steps add up to: %.1f min (%s); no run_seconds in these results\n", steps / 60, rnd(steps)
              if (cfg != "") print cfg }'
    [ -n "$stp" ] && printf '%s\n' "$stp" | awk -F'\t' 'NR > 1 { printf "    %-22s %-34s %-14s %6s s\n", $1, $2, $3, $4 }'
    # The diagnostic's own run time, from its report's "== Run time" section: the SL kit's
    # rane-<box>-diagnostic-<date>.txt, or the Sixty-series kit's diagnostic.txt (SIMULATED-diagnostic.txt in a
    # simulated run).
    local f
    for f in "$d"/rane-*-diagnostic-*.txt "$d"/diagnostic.txt "$d"/SIMULATED-diagnostic.txt; do
        [ -f "$f" ] && awk '/^== Run time$/ { getline; print "  the diagnostic: " $0 }' "$f"
    done
    return 0
}

# ---------------------------------------------------------------------------------------------- compare

# <after> <for> <run> <run folder>: validate's Timings block.
compare() {
    local want_after=$1 want_for=$2 want_run=$3 d=$4 got
    got=$(device_mins "$d")
    echo "Timings (this run; the expected time in brackets; tools/timings.sh $d for more):"
    printf '%s\n' "$got" | awk -v a="$want_after" -v f="$want_for" -v r="$want_run" -v d="$d" '
        function show(x) { return x == "" ? "none" : x }
        { m[$1] = $2; m3[$1] = $3 }
        END {
            if ("AT_BOX_AFTER_MIN" in m) printf "  the steps at the box started %s min in [%s] and took %s min [%s]\n", m["AT_BOX_AFTER_MIN"], show(a), m["AT_BOX_FOR_MIN"], show(f)
            else if ("AT_BOX_NOBODY_S" in m) printf "  the steps at the box: nobody came within %s s, left out of the run time\n", m3["AT_BOX_NOBODY_S"]
            else print "  the steps at the box: not in this run"
            if ("AT_BOX_WAIT_S" in m) printf "  someone reached the box %d s after its first prompt: a wait left out of these times\n", m["AT_BOX_WAIT_S"]
            waited = ("AT_BOX_WAIT_S" in m) ? m["AT_BOX_WAIT_S"] : m["AT_BOX_NOBODY_S"]
            if ("RUN_MIN" in m) {
                if ("RUN_WAITED_MIN" in m) printf "  the whole run took %s min%s, of which %.1f min waiting for someone: %s min without it [%s]%s\n", m["RUN_WAITED_MIN"], ("SERATO_MIN" in m) ? " without the Serato step" : "", waited / 60, m["RUN_MIN"], show(r), ("SERATO_MIN" in m) ? "; the Serato step " m["SERATO_MIN"] " min" : ""
                else printf "  the whole run took %s min%s [%s]%s\n", m["RUN_MIN"], ("SERATO_MIN" in m) ? " without the Serato step" : "", show(r), ("SERATO_MIN" in m) ? "; the Serato step " m["SERATO_MIN"] " min" : ""
            }
            # A value is pasted when there is none, or it is off by more than a quarter; RUN_MIN only from a run with
            # the steps at the box, as the device block measures it.
            n = 0
            if ("AT_BOX_AFTER_MIN" in m) {
                k[++n] = "AT_BOX_AFTER_MIN"; w[n] = a; k[++n] = "AT_BOX_FOR_MIN"; w[n] = f
                if ("RUN_MIN" in m) { k[++n] = "RUN_MIN"; w[n] = r }
            }
            out = ""
            for (i = 1; i <= n; i++) {
                x = m[k[i]] + 0; y = w[i] + 0
                if (w[i] == "" || x - y > y / 4 || y - x > y / 4) out = out sprintf("    %s=%s   # measured in %s\n", k[i], m[k[i]], d)
            }
            if (!("AT_BOX_AFTER_MIN" in m)) print "  The expected times need a run with the steps at the box."
            else if (out == "") print "  All within a quarter of the expected times."
            else printf "  For the maintainers: times to write in, where none is stated or it is off by more than a quarter (nothing for you to change):\n%s", out
        }'
}

# ---------------------------------------------------------------------------------------------- main

case ${1:-} in
    --about) [ $# = 2 ] || { echo "usage: timings.sh --about <minutes>"; exit 2; }; about "$2"; exit 0 ;;
    --compare) [ $# = 5 ] || { echo "usage: timings.sh --compare <after> <for> <run> <run folder>"; exit 2; }
               compare "$2" "$3" "$4" "${5%/}"; exit 0 ;;
    "" | -h | --help) sed -n '2,/^set -u$/p' "$0" | sed '$d' | sed 's/^# \{0,1\}//'; [ -n "${1:-}" ]; exit $? ;;
esac
[ $# = 1 ] || { echo "usage: timings.sh <validate run folder | kit results zip or folder | hwtest timings file>"; exit 2; }
p=${1%/}
if [ -f "$p" ] && [ "${p%.zip}" != "$p" ]; then
    # A results zip: unpacked into a folder of its own, read, then removed.
    tmp=$(mktemp -d "${TMPDIR:-/tmp}/timings.XXXXXX") || exit 1
    trap 'rm -rf "$tmp"' EXIT
    unzip -q "$p" -d "$tmp" || { echo "timings: can't unzip $p"; exit 1; }
    r=$(find "$tmp" -maxdepth 3 \( -name results.txt -o -name results.json \) | head -1)
    [ -n "$r" ] || { echo "timings: no results.txt or results.json in $p"; exit 1; }
    kit_report "$(dirname "$r")" | sed "1s|^.*(|$p (|"
elif [ -f "$p" ]; then
    echo "$p (hwtest's timings)"; hwtest_report "$p"
elif [ -f "$p/validate.txt" ]; then
    validate_report "$p"
elif [ -f "$p/results.txt" ] || [ -f "$p/results.json" ]; then
    kit_report "$p"
else
    echo "timings: $p is not a validate run folder, test kit results or an hwtest timings file"; exit 2
fi
