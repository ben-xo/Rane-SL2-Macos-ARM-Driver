#!/bin/sh
# check-txlists.sh <driver binary>: the driver's isochronous transaction lists (g_dp_tx, g_cap_tx) must
# be aligned to 256 bytes in every architecture slice, so that no list crosses a memory page (a list
# that crosses a page can panic the Mac: the engine doc's bug catalogue). The driver's _Static_asserts
# check that each list is one 256-byte block; this checks where the linker put them.
# Exit 0 if both are aligned in every slice, 1 if not, 2 if the binary or a symbol is missing.

bin=${1:?usage: check-txlists.sh <driver binary>}
[ -f "$bin" ] || { echo "check-txlists: no $bin"; exit 2; }
command -v nm >/dev/null 2>&1 || { echo "check-txlists: nm not found (install the Xcode command line tools)"; exit 2; }

status=0
for arch in $(lipo -archs "$bin" 2>/dev/null || echo ""); do
    for sym in _g_dp_tx _g_cap_tx; do
        addr=$(nm -arch "$arch" "$bin" 2>/dev/null | awk -v s="$sym" '$3 == s { print $1 }')
        if [ -z "$addr" ]; then
            echo "check-txlists: $sym not found in the $arch slice of $bin"
            [ $status = 0 ] && status=2
            continue
        fi
        if [ $(( 0x$addr % 256 )) -ne 0 ]; then
            echo "check-txlists: $sym at 0x$addr in the $arch slice is not aligned to 256 bytes"
            status=1
        fi
    done
done
[ $status = 0 ] && echo "check-txlists: transaction lists aligned to 256 bytes ($(lipo -archs "$bin" | tr ' ' ','))"
exit $status
