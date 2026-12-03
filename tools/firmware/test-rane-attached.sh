#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# test-rane-attached.sh: the lens-40 guard (rane-attached.sh) against a stand-in ioreg on PATH, on each path:
# a Rane device attached, none, ioreg failing, and a tree with no devices. Runs no flasher and reads no device.
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
. "$HERE/rane-attached.sh"
STUB=$(mktemp -d)
trap 'rm -rf "$STUB"' EXIT
fails=0
# case NAME WANT IOREG-BODY: WANT is 0 (run) or 1 (stop)
case_() {
    local name=$1 want=$2 body=$3 rc=0 err
    printf '#!/bin/bash\n%s\n' "$body" > "$STUB/ioreg"
    chmod +x "$STUB/ioreg"
    err=$(PATH="$STUB:$PATH" no_rane_attached test-guard 2>&1) || rc=$?
    if [ "$rc" = "$want" ]; then echo "PASS  $name -> $rc${err:+: $err}"
    else echo "FAIL  $name -> $rc, want $want${err:+: $err}"; fails=$((fails + 1)); fi
}
# The shapes ioreg -p IOUSB -l -w0 prints: the root, a controller, and a device under it with its idVendor.
ROOT="echo '+-o Root  <class IORegistryEntry, id 0x100000100, retain 30>'"
XHCI="echo '  +-o AppleT8142USBXHCI@00000000  <class AppleT8142USBXHCI, id 0x1000004bb, registered>'"
INTEL="echo '  +-o XHC1@14000000  <class AppleUSBXHCISPTLP, id 0x100000300, registered>'"
DEV() { echo "echo '  | +-o A device@00100000  <class IOUSBHostDevice>'; echo '  |   \"idVendor\" = $1'"; }
case_ "a Rane device attached"                1 "$ROOT; $XHCI; $(DEV 1452); $(DEV 7365)"
case_ "only a Rane device attached"           1 "$ROOT; $XHCI; $(DEV 7365)"
case_ "another vendor's device only"          0 "$ROOT; $XHCI; $(DEV 1452)"
case_ "nothing plugged in (controllers only)" 0 "$ROOT; $XHCI"
case_ "an Intel Mac's controller"             0 "$ROOT; $INTEL; $(DEV 1452)"
case_ "a vendor ID that starts 7365"          0 "$ROOT; $XHCI; $(DEV 73650)"
case_ "ioreg exits non-zero"                  1 "$ROOT; $XHCI; exit 1"
case_ "ioreg missing"                         1 "exit 127"
case_ "ioreg prints nothing"                  1 "exit 0"
case_ "no root"                               1 "$XHCI; $(DEV 1452)"
case_ "a root and no controller"              1 "$ROOT; $(DEV 1452)"
if [ $fails = 0 ]; then echo "test-rane-attached: PASS"; else echo "test-rane-attached: FAIL ($fails)"; exit 1; fi
