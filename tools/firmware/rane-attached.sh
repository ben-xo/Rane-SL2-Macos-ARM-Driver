# SPDX-License-Identifier: GPL-3.0-or-later
# shellcheck shell=bash
# rane-attached.sh: sourced by scripts that exercise more of the real flasher than its read-only --check, before
# they build or run anything: they refuse while a box is attached (AGENTS.md, "Safety first").
# no_rane_attached returns 0 only when the USB device tree was read and holds no Rane device. It fails
# closed: it also returns 1 when ioreg fails, or when its output doesn't show the tree's root and at least one
# USB host controller (XHCI, EHCI, OHCI or UHCI), as every Mac's does: then the tree wasn't read properly. (Not
# "no idVendor lines": on an Apple silicon Mac with nothing plugged in the USB plane lists only the root and its
# controllers, which carry no idVendor [measured, macOS 27 on an M-series Mac, 2026-12-03].) Rane's
# USB vendor ID is 0x1CC5 (7365).
# On 1 it prints why to stderr, prefixed with $1 (the caller's name). ioreg is looked up on PATH, so a test can
# stand in for it (test-rane-attached.sh, beside this file).
no_rane_attached() {
    local who=${1:-flasher} tree rc=0
    tree=$(ioreg -p IOUSB -l -w0 2>/dev/null) || rc=$?
    if [ "$rc" != 0 ]; then
        echo "$who: couldn't read the USB devices (ioreg exited $rc), so can't tell whether a Rane device is attached: not running." >&2
        return 1
    fi
    if ! grep -qE '^\+-o Root ' <<< "$tree" || ! grep -qE '<class [A-Za-z0-9_]*[XEOU]HCI' <<< "$tree"; then
        echo "$who: ioreg's USB tree has no root or no USB controller, so can't tell whether a Rane device is attached: not running." >&2
        return 1
    fi
    if grep -qE '"idVendor" = 7365$' <<< "$tree"; then
        echo "$who: a Rane USB device (vendor ID 0x1CC5) is attached: not running. Unplug it first." >&2
        return 1
    fi
    return 0
}

# not_run_here <test> <why>: for a host test that refuses here (no_rane_attached returned 1), says it wasn't run and
# why, and adds that to build/hosttests-not-run.txt under the repository's root ($ROOT). make hosttests empties the
# file first, and check-package's last line names what it holds, so a run without the test never ends in a plain PASS.
not_run_here() {
    mkdir -p "$ROOT/build" && printf '%s: %s\n' "$1" "$2" >> "$ROOT/build/hosttests-not-run.txt"
    echo "$1: not run: $2"
}
