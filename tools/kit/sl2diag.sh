#!/bin/bash
# <box>diag.sh [--out DIR] [--stdout] [--since TIME] | --help — the diagnostic for a Rane SL box
# (docs/COMMUNITY-TESTING.md): one plain-text file, rane-<box>-diagnostic-<date>-<time>.txt, on the Desktop, for
# a tester to read and attach to a GitHub issue. Run by Diagnostic-Capture.command (English only), and by the test
# kit, from the download.
#
# It needs no sudo. It sends the box nothing but the queries the panel's status makes (the driver's status,
# and the box's rate). It collects: macOS, Apple silicon or Intel, the Mac's model identifier; this driver's
# version and which of its files and of Rane's own components for the box are installed; for the box only (its
# USB vendor and product): product ID, bcdDevice, strings, link speed and its interfaces; the panel's status;
# whether coreaudiod runs the driver in a host process of its own; Serato DJ Pro's version; and the driver's
# log for the last 30 minutes, or since --since (its subsystem only).
# It never collects user or host names, anything from the home folder (paths become ~), serial numbers (the
# box's is only the one every box has, or "other"), other devices' names, network details, or any app's files.
# Everything particular to one box is in the device block below; the rest is the same in every SL driver's.
#
#   --out DIR    write the file in DIR (default: the Desktop)
#   --stdout     print the report instead of writing a file
#   --since TIME the driver's log from TIME ("YYYY-MM-DD HH:MM:SS"), not the last 30 minutes
set -uo pipefail

# >>> ui-lang: the same in every end-user script that speaks Spanish; tools/check-package.sh (check 8) checks the
# copies are identical. UI_LANG comes from the environment: es when one of the download's Español/ commands runs
# this one, en otherwise, whatever the Mac's language (docs/LOCALISATION.md). msg EN ES prints the message in
# that language, with a newline.
[ "${UI_LANG:-}" = es ] || UI_LANG=en
export UI_LANG
msg() {
    if [ "$UI_LANG" = es ]; then printf '%s\n' "$2"; else printf '%s\n' "$1"; fi
}
# <<< ui-lang

# ============================================================================================================
# The device: everything here is particular to the SL 2.
BOX_NAME="SL 2"
BOX_SLUG=sl2
PANEL_NAME=sl2panel
DRIVER=/Library/Audio/Plug-Ins/HAL/SL2Device.driver
SUBSYS=com.rane.sl2
HOST_BUNDLE='SL2Device\.driver'
USB_ID="7365 19"                             # USB vendor and product pairs, decimal (1CC5:0013)
SERIAL_ALL=SL2.01.00                         # the serial every box has; any other becomes "other"
# This driver's files (with the panel and the other tools, /usr/local/bin/sl2*).
OURS=("$DRIVER" "/Library/Frameworks/SL2Api.framework" "/Library/Extensions/SL2.10.9.kext" "/Applications/SL 2 Control Panel.app")
# Rane's own components for the box: what the package's preinstall removes.
RANES=("/Library/LaunchDaemons/com.rane.sl2.daemon.plist" "/Library/PrivilegedHelperTools/SL2SettingsService"
       "/Library/PreferencePanes/SL 2 Audio Control Panel.prefPane")
# ============================================================================================================

OUTDIR="$HOME/Desktop"
TO_STDOUT=0
SINCE=
while [ $# -gt 0 ]; do
    case "$1" in
        --out) [ $# -ge 2 ] || { msg "${BOX_SLUG}diag: --out needs a folder" "${BOX_SLUG}diag: --out necesita una carpeta"; exit 2; }; OUTDIR=$2; shift ;;
        --stdout) TO_STDOUT=1 ;;
        --since) [ $# -ge 2 ] || { msg "${BOX_SLUG}diag: --since needs a time" "${BOX_SLUG}diag: --since necesita una hora"; exit 2; }; SINCE=$2; shift ;;
        --help | -h) sed -n '2,/^set -uo pipefail$/p' "$0" | sed '$d' | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) msg "usage: ${BOX_SLUG}diag.sh [--out DIR] [--stdout] [--since TIME] | --help" \
               "uso: ${BOX_SLUG}diag.sh [--out CARPETA] [--stdout] [--since HORA] | --help"; exit 2 ;;
    esac
    shift
done

TOOLS=/usr/local/bin

# ---------------------------------------------------------------------------- the probes

probe_mac() {
    printf 'macos: %s (%s)\n' "$(sw_vers -productVersion 2>/dev/null)" "$(sw_vers -buildVersion 2>/dev/null)"
    if [ "$(sysctl -n hw.optional.arm64 2>/dev/null)" = 1 ]; then printf 'arch: Apple silicon\n'; else printf 'arch: Intel\n'; fi
    printf 'mac_model: %s\n' "$(sysctl -n hw.model 2>/dev/null)"
}

# This driver's files, and Rane's own components for the box (what the package's preinstall removes).
probe_installed() {
    local p
    if [ -f "$DRIVER/Contents/Info.plist" ]; then
        printf 'driver_installed: yes\ndriver_version: %s\n' "$(plutil -extract CFBundleVersion raw -o - "$DRIVER/Contents/Info.plist" 2>/dev/null)"
    else
        printf 'driver_installed: no\n'
    fi
    for p in "${OURS[@]}" "$TOOLS/$BOX_SLUG"*; do
        [ -e "$p" ] && printf '  present: %s\n' "$p"
    done
    printf "Rane's own %s components:\n" "$BOX_NAME"
    for p in "${RANES[@]}"; do
        [ -e "$p" ] && printf '  present: %s\n' "$p"
    done
    return 0
}

# The box and its interfaces, from the USB registry (read only), the listed keys only. For each matching
# registry service, include its actual class so the IOUSBDevice and IOUSBHostDevice match queries can be compared.
# The serial becomes SERIAL_ALL or other.
probe_usb() {
    local cls
    for cls in IOUSBDevice IOUSBHostDevice IOUSBInterface IOUSBHostInterface; do
        ioreg -r -c "$cls" -l -w0 -d1 2>/dev/null | awk -v cls="$cls" -v ids="$USB_ID" -v all="$SERIAL_ALL" '
            BEGIN { k = split(ids, w, /[ \t]+/); for (i = 1; i < k; i += 2) want[w[i] " " w[i + 1]] = 1 }
            function flush() {
                if ((vendor " " product) in want) {
                    print "  " cls " class query:";
                    print "    matched service class: " service_class;
                    printf "%s", keep
                }
                vendor = 0; product = -1; keep = ""; service_class = "not reported"
            }
            /^\+-o / {
                flush()
                service_class = $0
                sub(/^.*<class /, "", service_class)
                sub(/,.*/, "", service_class)
                next
            }
            {
                line = $0; sub(/^[ |]*/, "", line)
                if (line ~ /^"idVendor" = /) { vendor = line; sub(/.* = /, "", vendor) }
                if (line ~ /^"idProduct" = /) { product = line; sub(/.* = /, "", product) }
                if (line ~ /^"(kUSBSerialNumberString|USB Serial Number)" = /) {
                    v = line; sub(/^[^=]*= /, "", v)
                    line = substr(line, 1, index(line, "=") + 1) (v == "\"" all "\"" ? "\"" all "\"" : "\"other\"")
                }
                if (line ~ /^"(idVendor|idProduct|bcdDevice|kUSBProductString|USB Product Name|kUSBVendorString|USB Vendor Name|kUSBSerialNumberString|USB Serial Number|Device Speed|UsbLinkSpeed|bNumConfigurations|kUSBCurrentConfiguration|bInterfaceNumber|bAlternateSetting|bInterfaceClass|bInterfaceSubClass|bInterfaceProtocol|bNumEndpoints)" = /)
                    keep = keep "    " line "\n"
            }
            END { flush() }'
    done
    return 0
}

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

# Whether coreaudiod runs the driver in a host process of its own.
probe_host() {
    if pgrep -f "^Core Audio Driver \\($HOST_BUNDLE\\)\$" >/dev/null 2>&1; then
        printf 'driver_host_process: yes\n'
    elif pgrep -f '^Core Audio Driver \(' >/dev/null 2>&1; then
        printf 'driver_host_process: no (other drivers have one)\n'
    else
        printf 'driver_host_process: none for any driver\n'
    fi
}

# Serato DJ Pro's copies on this Mac, found by its bundle ID, not by name: a copy can be renamed, and several
# versions can sit side by side. Spotlight finds what it has indexed, and a scan of SERATO_DIRS (an app there, or
# in a folder there) what it hasn't. serato_copies prints "<version><TAB><path>" for each copy; serato_running the
# same for the copy running, from its process (1: none). serato_pick chooses a version's copy, and serato_from says
# where it is, for a prompt. The same in the kit (sl2kit.sh), its diagnostic (sl2diag.sh) and tools/validate.sh.
SERATO_ID=com.serato.seratodj
SERATO_EXE="Serato DJ Pro"
SERATO_DIRS=("/Applications" "$HOME/Applications")
serato_info() { plutil -extract "$2" raw -o - "$1/Contents/Info.plist" 2>/dev/null; }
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
serato_running() {
    local p a
    for p in $(pgrep -x "$SERATO_EXE" 2>/dev/null); do
        a=$(ps -o comm= -p "$p" 2>/dev/null); a=${a%%.app/Contents/MacOS/*}.app
        [ "$(serato_info "$a" CFBundleIdentifier)" = "$SERATO_ID" ] || continue
        printf '%s\t%s\n' "$(serato_info "$a" CFBundleShortVersionString)" "$a"; return 0
    done
    return 1
}
serato_pick() {   # <serato_copies' lines> <version>: that version's copy, one in an Applications folder first
    printf '%s\n' "$1" | awk -F'\t' -v v="$2" -v h="$HOME/Applications/" '$1 == v {
        if (index($2, "/Applications/") == 1 || index($2, h) == 1) { print $2; f = 1; exit } if (o == "") o = $2 }
        END { if (!f && o != "") print o }'
}
serato_from() {   # <path> <en|es>: "from Applications" (/Applications, ~/Applications), else "from <its folder>"
    local d; d=$(dirname "$1")
    case $d in "$HOME"/*) d="~${d#"$HOME"}" ;; esac
    case $d in /Applications | "~/Applications") if [ "$2" = es ]; then echo "desde Aplicaciones"; else echo "from Applications"; fi ;;
        *) if [ "$2" = es ]; then echo "desde $d"; else echo "from $d"; fi ;; esac
}
# Every copy of Serato DJ Pro, its version and where it is (the home folder as ~).
probe_serato() {
    local v a n=0
    while IFS=$'\t' read -r v a; do
        case $a in "$HOME"/*) a="~${a#"$HOME"}" ;; esac
        printf 'serato_dj_pro: %s at %s\n' "${v:-version not known}" "$a"; n=$((n + 1))
    done < <(serato_copies)
    [ $n -gt 0 ] || printf 'serato_dj_pro: not installed\n'
}

probe_log() {
    local when=(--last 30m)
    [ -n "$SINCE" ] && when=(--start "$SINCE")
    /usr/bin/log show "${when[@]}" --style compact --predicate "subsystem == \"$SUBSYS\"" 2>/dev/null | tail -n 3000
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
    printf 'Rane %s diagnostic\ndate: %s\n' "$BOX_NAME" "$(date '+%Y-%m-%d %H:%M')"
    section "The Mac" probe_mac
    section "Installed" probe_installed
    section "The $BOX_NAME on USB (registry)" probe_usb
    section "$PANEL_NAME" probe_panel
    section "The driver's host process" probe_host
    section "Serato DJ Pro" probe_serato
    section "The driver's log, ${SINCE:+since }${SINCE:-last 30 minutes}" probe_log
    # How long this report took to collect, for the times the texts give (docs/PHRASES.md, section 2).
    printf '\n== Run time\n%s s\n' "$(awk -v a="$t0" -v b="$(now)" 'BEGIN { printf "%.2f", b - a }')"
    printf '\n== end\n'
}

if [ $TO_STDOUT = 1 ]; then
    report | scrub
    exit 0
fi
mkdir -p "$OUTDIR" || exit 1
REPORT="$OUTDIR/rane-$BOX_SLUG-diagnostic-$(date '+%Y-%m-%d-%H%M%S').txt"
msg "Collecting the diagnostic..." "Recogiendo el diagnóstico..."
report | scrub > "$REPORT"
msg "Written: $REPORT" "Escrito: $REPORT"
exit 0
