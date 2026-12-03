# SPDX-License-Identifier: GPL-3.0-or-later
# rane-attached.sh: sourced by a script that runs a flasher binary (tools/firmware/check-firmware-tools.sh).
# no_rane_attached returns 0 only when the USB device tree was read and holds no Rane device. It fails
# closed: it also returns 1 when ioreg fails, or when its output doesn't show the tree's root and at least one
# USB host controller (XHCI, EHCI, OHCI or UHCI), as every Mac's does: then the tree wasn't read properly. (Not
# "no idVendor lines": on an Apple silicon Mac with nothing plugged in the USB plane lists only the root and its
# controllers, which carry no idVendor [measured, macOS 27 on an M-series Mac, 2026-12-03].) Review lens 40: no
# flasher binary runs while a box is attached, outside an approved run plan. Rane's USB vendor ID is 0x1CC5 (7365).
# On 1 it prints why to stderr, prefixed with $1 (the caller's name). ioreg is looked up on PATH, so a test can
# stand in for it (tools/firmware/test-rane-attached.sh).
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
        echo "$who: a Rane USB device (an SL box or a Sixty-series mixer) is attached: not running. Unplug it first." >&2
        return 1
    fi
    return 0
}
