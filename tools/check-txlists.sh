#!/bin/sh
# check-txlists.sh <driver binary>: the driver's isochronous transaction lists (g_dp_tx, g_cap_tx) must
# be aligned to 256 bytes in both its slices, x86_64 and arm64, so that no list crosses a memory page (a list
# that crosses a page can panic the Mac: the engine doc's bug catalogue). The driver's _Static_asserts
# check that each list is one 256-byte block; this checks where the linker put them.
# Exit 0 only if both lists were found and are aligned in both slices; 1 if not, or if anything can't be read.

bin=${1:?usage: check-txlists.sh <driver binary>}
[ -f "$bin" ] || { echo "check-txlists: FAIL: no $bin"; exit 1; }
for tool in lipo nm; do
    command -v $tool >/dev/null 2>&1 || { echo "check-txlists: FAIL: $tool not found (install the Xcode command line tools)"; exit 1; }
done
archs=$(lipo -archs "$bin" 2>/dev/null) || { echo "check-txlists: FAIL: lipo can't read $bin"; exit 1; }

status=0
for arch in x86_64 arm64; do
    case " $archs " in
        *" $arch "*) ;;
        *) echo "check-txlists: FAIL: no $arch slice in $bin (it has: $archs)"; status=1; continue ;;
    esac
    for sym in _g_dp_tx _g_cap_tx; do
        addr=$(nm -arch "$arch" "$bin" 2>/dev/null | awk -v s="$sym" '$3 == s { print $1 }')
        case $addr in
            "" | *[!0-9a-fA-F]*)
                echo "check-txlists: FAIL: $sym can't be read in the $arch slice of $bin"; status=1 ;;
            *)  [ $(( 0x$addr % 256 )) -eq 0 ] ||
                    { echo "check-txlists: FAIL: $sym at 0x$addr in the $arch slice is not aligned to 256 bytes"; status=1; } ;;
        esac
    done
done
[ $status = 0 ] && echo "check-txlists: transaction lists aligned to 256 bytes (x86_64,arm64)"
exit $status
