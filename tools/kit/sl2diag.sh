#!/bin/bash
# <box>diag.sh [--out DIR] [--stdout] [--since TIME] | --ports | --help — the diagnostic for a Rane device
# (docs/COMMUNITY-TESTING.md): one plain-text file, rane-<box>-diagnostic-<date>-<time>.txt, on the Desktop, for
# a tester to read and attach to a GitHub issue. Run by Diagnostic-Capture.command (English only), and by the test
# kit.
#
# It needs no sudo. It sends the box nothing but the queries the panel's status makes (the driver's status,
# and the box's rate), and the read-only queries of the device block's own sections, which it names. It collects:
# macOS, Apple silicon or Intel, the Mac's model identifier; this driver's version and which of its files and of
# Rane's own components for the box are installed; for the box only (its USB vendor and product): product ID,
# bcdDevice, class, strings, link speed and its interfaces; the USB path to it (the hubs between it and the Mac, by
# vendor and product ID and speed, and the location IDs), with the counts macOS keeps for
# each port on it; the panel's status, with the rate and the latency the
# driver reports; the process that hosts the driver, and that process's errors and
# sandbox refusals; Serato DJ Pro's version; and the driver's log (its subsystem only). The logs are the last 24
# hours', or since --since.
# It never collects user or host names, anything from the home folder (paths become ~), serial numbers (the
# box's is only the one every box has, or "other"), other devices' names (a hub is given by its IDs), other
# drivers' names (their hosts are only counted), network details, or any app's files.
# Everything particular to one box is in the device block below, with any sections of its own (dev_head, first, and
# dev_sections, before the logs); the rest is the same in every Rane driver's.
#
#   --out DIR    write the file in DIR (default: the Desktop)
#   --stdout     print the report instead of writing a file
#   --since TIME the logs from TIME ("YYYY-MM-DD HH:MM:SS"), not the last 24 hours
#   --ports      print the counts of the ports to the box, and nothing else (the test kit's start and end)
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

# ============================================================================================================
# The device: everything here is particular to the SL 2, with its facts in tools/device.sh.
# This driver's files (with the panel and the other tools, /usr/local/bin/sl2*).
OURS=("$DRIVER_PATH" "/Library/Frameworks/SL2Api.framework" "/Library/Extensions/SL2.10.9.kext" "/Applications/SL 2 Control Panel.app")
# Rane's own components for the box: what the package's preinstall removes.
RANES=("/Library/LaunchDaemons/com.rane.sl2.daemon.plist" "/Library/PrivilegedHelperTools/SL2SettingsService"
       "/Library/PreferencePanes/SL 2 Audio Control Panel.prefPane")
# The SL 2 has no sections of its own.
dev_head() { :; }
dev_sections() { :; }
# ============================================================================================================

OUTDIR="$HOME/Desktop"
TO_STDOUT=0
SINCE=
PORTS_ONLY=0
while [ $# -gt 0 ]; do
    case "$1" in
        --out) [ $# -ge 2 ] || { msg "${SLUG}diag: --out needs a folder" "${SLUG}diag: --out necesita una carpeta"; exit 2; }; OUTDIR=$2; shift ;;
        --stdout) TO_STDOUT=1 ;;
        --since) [ $# -ge 2 ] || { msg "${SLUG}diag: --since needs a time" "${SLUG}diag: --since necesita una hora"; exit 2; }; SINCE=$2; shift ;;
        --ports) PORTS_ONLY=1 ;;
        --help | -h) sed -n '2,/^set -uo pipefail$/p' "$0" | sed '$d' | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) msg "usage: ${SLUG}diag.sh [--out DIR] [--stdout] [--since TIME] | --ports | --help" \
               "uso: ${SLUG}diag.sh [--out CARPETA] [--stdout] [--since HORA] | --ports | --help"; exit 2 ;;
    esac
    shift
done

TOOLS=/usr/local/bin

# ---------------------------------------------------------------------------- the probes

# shellcheck disable=SC2329  # called by name, through section()
probe_mac() {
    printf 'macos: %s (%s)\n' "$(sw_vers -productVersion 2>/dev/null)" "$(sw_vers -buildVersion 2>/dev/null)"
    if [ "$(sysctl -n hw.optional.arm64 2>/dev/null)" = 1 ]; then printf 'arch: Apple silicon\n'; else printf 'arch: Intel\n'; fi
    printf 'mac_model: %s\n' "$(sysctl -n hw.model 2>/dev/null)"
}

# This driver's files, and Rane's own components for the box (what the package's preinstall removes).
# shellcheck disable=SC2329  # called by name, through section()
probe_installed() {
    local p
    if [ -f "$DRIVER_PLIST" ]; then
        printf 'driver_installed: yes\ndriver_version: %s\n' "$(plutil -extract CFBundleVersion raw -o - "$DRIVER_PLIST" 2>/dev/null)"
    else
        printf 'driver_installed: no\n'
    fi
    for p in "${OURS[@]}" "$TOOLS/$SLUG"*; do
        [ -e "$p" ] && printf '  present: %s\n' "$p"
    done
    printf "Rane's own %s components:\n" "$DEV"
    for p in "${RANES[@]}"; do
        [ -e "$p" ] && printf '  present: %s\n' "$p"
    done
    return 0
}

# The box and its interfaces, from the USB registry (read only), the listed keys only. The serial becomes
# SERIAL_ALL or other. Each is asked for by its modern name and by its older one, with the class of what came back: on an
# Intel Mac the older name gives a separate entry, which the driver can't open.
# shellcheck disable=SC2329  # called by name, through section()
probe_usb() {
    local cls
    for cls in IOUSBHostDevice IOUSBHostInterface IOUSBDevice IOUSBInterface; do
        ioreg -r -c "$cls" -l -w0 -d1 2>/dev/null | awk -v cls="$cls" -v ids="$USB_ID_ALL" -v all="$SERIAL_ALL" '
            BEGIN { k = split(ids, w, /[ \t]+/); for (i = 1; i < k; i += 2) want[w[i] " " w[i + 1]] = 1 }
            function flush() {
                if ((vendor " " product) in want) { print "  " cls (is == cls ? "" : " (its class: " is ")") ":"; printf "%s", keep }
                vendor = 0; product = -1; keep = ""
            }
            /^\+-o / { flush(); is = $0; sub(/.*<class /, "", is); sub(/,.*/, "", is); next }
            {
                line = $0; sub(/^[ |]*/, "", line)
                if (line ~ /^"idVendor" = /) { vendor = line; sub(/.* = /, "", vendor) }
                if (line ~ /^"idProduct" = /) { product = line; sub(/.* = /, "", product) }
                if (line ~ /^"(kUSBSerialNumberString|USB Serial Number)" = /) {
                    v = line; sub(/^[^=]*= /, "", v)
                    line = substr(line, 1, index(line, "=") + 1) (v == "\"" all "\"" ? "\"" all "\"" : "\"other\"")
                }
                if (line ~ /^"(idVendor|idProduct|bcdDevice|kUSBProductString|USB Product Name|kUSBVendorString|USB Vendor Name|kUSBSerialNumberString|USB Serial Number|Device Speed|UsbLinkSpeed|bDeviceClass|bDeviceSubClass|bDeviceProtocol|bNumConfigurations|kUSBCurrentConfiguration|bInterfaceNumber|bAlternateSetting|bInterfaceClass|bInterfaceSubClass|bInterfaceProtocol|bNumEndpoints|kUSBString)" = /)
                    keep = keep "    " line "\n"
            }
            END { flush() }'
    done
    return 0
}

# The USB path to the box, from the registry's USB plane (read only): the box's speed and location ID, then each
# hub between it and the Mac, the box's side first, by vendor and product ID (never its name), speed and location
# ID, then the Mac's USB controller, by its driver's class. A display or dock with USB ports counts as a hub, as
# the registry shows it. On macOS 12 to 15 the plane has the legacy classes: the box and its hubs are AppleUSBDevice,
# and the Mac's ports a root hub (AppleUSBRootHubDevice) named after its controller ("AppleUSBEHCI Root Hub
# Simulation"), so the controller is that name.
# shellcheck disable=SC2329  # called by the probes, which section() calls by name
usb_tree() { ioreg -p IOUSB -l -w0 2>/dev/null; }
# shellcheck disable=SC2329  # called by name, through section()
probe_usb_path() {
    usb_tree | awk -v ids="$USB_ID_ALL" -v unit="$UNIT" -v dev="$DEV" '
        BEGIN { k = split(ids, w, /[ \t]+/); for (i = 1; i < k; i += 2) want[w[i] " " w[i + 1]] = 1 }
        function speed(v) {
            if (v == "") return "speed not known"
            return v == 0 ? "low speed" : v == 1 ? "full speed (12 Mb/s)" : v == 2 ? "high speed (480 Mb/s)" : v == 3 ? "SuperSpeed (5 Gb/s)" : "SuperSpeed+ (10 Gb/s or more)"
        }
        function where(i) { return loc[i] == "" ? "" : sprintf(", location ID 0x%08x", loc[i]) }
        function isdev(c) { return c == "IOUSBHostDevice" || c == "AppleUSBDevice" }
        /\+-o / {
            n++; depth[n] = index($0, "+-o")
            c = $0; sub(/.*<class /, "", c); sub(/,.*/, "", c); cls[n] = c
            nm = $0; sub(/.*\+-o /, "", nm); sub(/(@|  <class).*/, "", nm); name[n] = nm
            vid[n] = ""; pid[n] = ""; loc[n] = ""; spd[n] = ""; dcl[n] = ""
            par[n] = 0
            for (i = n - 1; i > 0; i--) if (depth[i] < depth[n]) { par[n] = i; break }
            next
        }
        n {
            line = $0; sub(/^[ |]*/, "", line); v = line; sub(/^[^=]*= /, "", v)
            if (line ~ /^"idVendor" = /) vid[n] = v
            else if (line ~ /^"idProduct" = /) pid[n] = v
            else if (line ~ /^"locationID" = /) loc[n] = v
            else if (line ~ /^"Device Speed" = /) spd[n] = v
            else if (line ~ /^"bDeviceClass" = /) dcl[n] = v
        }
        END {
            for (m = 1; m <= n; m++) {
                if (!isdev(cls[m]) || !((vid[m] " " pid[m]) in want)) continue
                found++
                printf "%s: %04x:%04x, %s%s\n", unit, vid[m], pid[m], speed(spd[m]), where(m)
                hubs = 0; out = ""; ctl = "not known"
                for (i = par[m]; i > 0; i = par[i]) {
                    if (isdev(cls[i])) {
                        hubs++
                        out = out sprintf("  hub %d: %04x:%04x%s, %s%s\n", hubs, vid[i], pid[i], (dcl[i] == 9 ? "" : " (not a hub by its class)"), speed(spd[i]), where(i))
                    } else if (cls[i] == "AppleUSBRootHubDevice") { ctl = name[i]; sub(/ Root Hub Simulation$/, "", ctl); break }
                    else if (cls[i] != "IORegistryEntry") { ctl = cls[i]; break }
                }
                if (hubs == 0) print "path: direct, in one of the Mac'"'"'s own USB ports"
                else printf "path: through %d hub%s, the %s'"'"'s side first\n%s", hubs, (hubs == 1 ? "" : "s"), unit, out
                printf "controller: %s\n", ctl
            }
            if (!found) print "no " dev " on USB"
        }'
    return 0
}

# The counts macOS keeps for the port the box is in and each hub's above it (probe_usb_path's location IDs: a port has
# that of what is plugged into it): connections, failed enumerations, failed addresses and overcurrents, from the port's
# "port-statistics" [measured: read with no administrator approval on macOS 27.2]. A count, a port's statistics or the
# ports' class that this macOS doesn't have is left out. They tell a connection that drops from one that is only damaged,
# and on which port: a poor plug or cable makes its port's connections climb
# [inferred].
# shellcheck disable=SC2329  # called by the probe, which section() calls by name
usb_ports() { ioreg -r -c AppleUSBHostPort -l -w0 -d1 2>/dev/null; }
# shellcheck disable=SC2329  # called by name, through section()
probe_usb_ports() {
    { probe_usb_path | sed -nE 's/^ *(.*): [0-9a-f]{4}:[0-9a-f]{4}.*, location ID 0x([0-9a-f]+)$/at \2 \1/p'; usb_ports; } | awk '
        BEGIN { k = split("Connect connections EnumerationFailure failed-enumerations AddressFailure failed-addresses OverCurrent overcurrents", w, " ") }
        /^at / { n++; loc[n] = $2; sub(/^at [^ ]* /, ""); name[n] = $0; next }
        /^\+-o / { here = ""; stats = ""; next }
        /^[ |]*"locationID" = / { here = sprintf("%08x", $NF) }
        /^[ |]*"port-statistics" = / {
            for (i = 1; i < k; i += 2) if (match($0, "\"kPortStat" w[i] "Count\"=[0-9]+")) {
                v = substr($0, RSTART, RLENGTH); sub(/.*=/, "", v); what = w[i + 1]; sub(/-/, " ", what)
                stats = stats (stats == "" ? "" : ", ") what " " v
            }
        }
        here != "" && stats != "" { got[here] = stats; here = ""; stats = "" }
        END {
            for (i = 1; i <= n; i++) if (loc[i] in got) { printf "port of %s, location ID 0x%s: %s\n", name[i], loc[i], got[loc[i]]; some = 1 }
            if (!some) print (n ? "this macOS gives no counts for them" : "not on USB")
        }'
    return 0
}

# shellcheck disable=SC2329  # called by name, through section()
probe_panel() {
    if [ -x "$TOOLS/$PANEL_NAME" ]; then
        "$TOOLS/$PANEL_NAME" --version 2>&1
        "$TOOLS/$PANEL_NAME" status 2>&1 | awk -v all="$SERIAL_ALL" '
            /^  Serial Number : / { v = $0; sub(/^  Serial Number : /, "", v); if (v != all && v != "N/A") $0 = "  Serial Number : other" }
            { print }'
    else
        printf '%s: not installed\n' "$PANEL_NAME"
    fi
    return 0
}

# The process macOS runs the driver in, "Core Audio Driver (<bundle>)", and for how long; with none, the driver isn't
# loaded. Other drivers' hosts are only counted.
# shellcheck disable=SC2329  # called by the probes, which section() calls by name
processes() { ps -axo pid=,etime=,comm= 2>/dev/null; }
# shellcheck disable=SC2329  # called by name, through section()
probe_host() {
    processes | awk -v host="Core Audio Driver ($DRIVER_BUNDLE)" '
        length($0) >= length(host) && substr($0, length($0) - length(host) + 1) == host { printf "driver_host: %s, pid %s, running for %s\n", host, $1, $2; own = 1; next }
        /Core Audio Driver \(/ { others++; next }
        $3 ~ /(^|\/)coreaudiod$/ { printf "coreaudiod: pid %s, running for %s\n", $1, $2; cad = 1 }
        END {
            if (!own) print "driver_host: none (the driver isn'"'"'t loaded)"
            if (!cad) print "coreaudiod: not running"
            printf "other_driver_hosts: %d\n", others
        }'
}

# The system log's lines for a predicate, over the report's time: the last 24 hours, or since --since. If it can't be
# read, a line that says so and why, so the section doesn't look as if nothing was logged.
syslog() {
    local when=(--last 1d) err
    [ -n "$SINCE" ] && when=(--start "$SINCE")
    { err=$(/usr/bin/log show "${when[@]}" --style compact --predicate "$1" 2>&1 >&3); } 3>&1 ||
        printf "(the system log couldn't be read: %s)\n" "$(printf '%s' "$err" | tr '\n' ' ')"
}
# The driver's own lines, read once: both log sections are from them.
DRIVER_LINES=
driver_lines() { syslog "subsystem == \"$SUBSYS\""; }

# shellcheck disable=SC2329  # called by name, through section()
probe_log() { printf '%s\n' "$DRIVER_LINES" | tail -n 3000; }

# What the driver's host logged of its own, beyond the driver's log: its errors and faults, its lines about USB and
# IOKit, and the sandbox's refusals of anything it asked. The host's processes are the ones the driver's log names
# (its pid changes at each restart). A pid is used again by other programs, so a line also has to come from a host, or
# be a refusal that names one. Refusals are looked for only where they come from, the kernel and sandboxd: asking
# every process's messages for them takes minutes.
# shellcheck disable=SC2329  # called by name, through section()
probe_host_log() {
    local tag="\\[${SUBSYS//./\\.}" pids pred="" refused="" p
    # The host's process, as the log names it: "com.apple.audio.Core-Audio-Driver-Service.helper[pid:tid]" on
    # macOS 27, "Core-Audio-Driver-Service[pid:tid]" on 12.7.6, so the name is matched anywhere in its token.
    pids=$(printf '%s\n' "$DRIVER_LINES" | sed -nE "s/^.*Core-Audio-Driver-Service[^[ ]*\\[([0-9]+):[0-9a-fx]+\\] (\\([^)]*\\) )?$tag.*/\\1/p" | sort -un | tail -n 20)
    # None found: where the driver's log couldn't be read, that is why, so say that.
    if [ -z "$pids" ]; then
        printf '%s\n' "$DRIVER_LINES" | grep "^(the system log couldn't be read" ||
            printf 'no host process found in the driver'"'"'s log\n'
        return 0
    fi
    printf 'host pids: %s\n' "$(printf '%s\n' "$pids" | tr '\n' ' ')"
    for p in $pids; do
        pred="$pred${pred:+ OR }(processID == $p AND subsystem != \"$SUBSYS\" AND (messageType >= 16 OR eventMessage CONTAINS[c] \"usb\" OR eventMessage CONTAINS[c] \"iokit\" OR eventMessage CONTAINS[c] \"ioservice\"))"
        refused="$refused${refused:+ OR }eventMessage CONTAINS \"($p)\""
    done
    syslog "$pred OR ((processID == 0 OR process == \"sandboxd\") AND eventMessage CONTAINS \"Sandbox\" AND ($refused))" | awk '
        /^\(the system log/ { print; next }
        /Sandbox: (com\.apple\.audio|Core ?Audio)/ { print; next }
        /Core-Audio-Driver-Service[^[ ]*\[/ { print }' | tail -n 300
}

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
# Every copy of Serato DJ Pro, its version and where it is (the home folder as ~).
# shellcheck disable=SC2329  # called by name, through section()
probe_serato() {
    local v a n=0
    while IFS=$'\t' read -r v a; do
        case $a in "$HOME"/*) a="~${a#"$HOME"}" ;; esac
        printf 'serato_dj_pro: %s at %s\n' "${v:-version not known}" "$a"; n=$((n + 1))
    done < <(serato_copies)
    [ "$n" -gt 0 ] || printf 'serato_dj_pro: not installed\n'
}

# What must never reach the report: the home folder, user and host names, the Mac's serial and UUID.
private_strings() {
    printf '%s\n' "$(id -un)" "$(id -F 2>/dev/null)" "$(hostname)" "$(hostname -s)"
    id -F 2>/dev/null | tr ' ' '\n'
    scutil --get ComputerName 2>/dev/null
    scutil --get LocalHostName 2>/dev/null
    ioreg -rd1 -c IOPlatformExpertDevice 2>/dev/null | sed -nE 's/.*"IOPlatform(SerialNumber|UUID)" = "([^"]+)".*/\2/p'
}

# ---------------------------------------------------------------------------- the report

# Each word to keep out, as a sed pattern matching it as a whole word; the home folder and /Users/<name>
# become ~ first.
scrub() {
    local s pat args=()
    args+=(-e "s#$(printf '%s' "$HOME" | sed 's/[][\.*^$/#+?(){}|]/\\&/g')#~#g" -e 's#/Users/[^/ "]*#~#g')
    while IFS= read -r s; do
        [ ${#s} -ge 3 ] || continue
        pat=$(printf '%s' "$s" | sed 's/[][\.*^$/#+?(){}|]/\\&/g')
        args+=(-e "s#[[:<:]]${pat}[[:>:]]#<private>#g")
    done < <(private_strings | sort -u)
    sed -E "${args[@]}"
}

section() {   # <title> <probe>
    printf '\n== %s\n' "$1"
    "$2"
}

# now: seconds since 1970, to the hundredth (perl's clock; whole seconds from date where there's no perl).
now() { perl -MTime::HiRes=time -e 'printf "%.2f\n", time' 2>/dev/null || date +%s; }

report() {
    local t0; t0=$(now)
    printf 'Rane %s diagnostic\ndate: %s\n' "$PRODUCT" "$(date '+%Y-%m-%d %H:%M')"
    dev_head
    section "The Mac" probe_mac
    section "Installed" probe_installed
    section "The $DEV on USB (registry)" probe_usb
    section "The USB path to the $DEV (registry)" probe_usb_path
    section "macOS's counts for the USB ports to the $DEV (registry)" probe_usb_ports
    section "$PANEL_NAME" probe_panel
    section "The driver's host process" probe_host
    section "Serato DJ Pro" probe_serato
    dev_sections
    DRIVER_LINES=$(driver_lines)
    section "The driver's log, ${SINCE:+since }${SINCE:-last 24 hours}" probe_log
    section "The driver's host: its errors, its USB lines and sandbox refusals, ${SINCE:+since }${SINCE:-last 24 hours}" probe_host_log
    # How long this report took to collect, for the times the texts give (docs/PHRASES.md, section 2).
    printf '\n== Run time\n%s s\n' "$(awk -v a="$t0" -v b="$(now)" 'BEGIN { printf "%.2f", b - a }')"
    printf '\n== end\n'
}

if [ $PORTS_ONLY = 1 ]; then
    probe_usb_ports
    exit 0
fi
if [ $TO_STDOUT = 1 ]; then
    report | scrub
    exit 0
fi
mkdir -p "$OUTDIR" || exit 1
REPORT="$OUTDIR/rane-$SLUG-diagnostic-$(date '+%Y-%m-%d-%H%M%S').txt"
msg "Collecting the diagnostic..." "Recogiendo el diagnóstico..."
report | scrub > "$REPORT"
AT=$(keep "$REPORT")
msg "Written: $AT" "Escrito: $AT"
msg "Drag it into your GitHub issue." "Arrástralo a tu issue de GitHub."
exit 0
