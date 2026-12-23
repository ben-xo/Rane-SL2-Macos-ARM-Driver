#!/bin/sh
# check-kernel-buffers.sh <driver binary>: every buffer the driver and the flasher hand to the kernel is
# page-safe (AGENTS.md, "Platform lessons"):
#   1. the transaction lists are aligned to 256 bytes in every slice of the built driver
#      (tools/check-txlists.sh);
#   2. no IO buffer is made on the heap: the driver's and the flasher's sources make no NSMutableData
#      themselves (dataWithLength:, dataWithBytes:, alloc, new). Every IO buffer comes from IOUSBHost's
#      ioDataWithCapacity:.
# Exit 0 if both hold; 1 if not, or if the driver can't be read. The same in all four Rane drivers.

bin=${1:?usage: check-kernel-buffers.sh <driver binary>}
root=$(cd "$(dirname "$0")/.." && pwd)

"$root/tools/check-txlists.sh" "$bin" || exit $?

found=$(cd "$root" && grep -n -E '\[NSMutableData +(dataWith|alloc|new)|\[\[NSMutableData +alloc' \
    plugin/*.m tools/firmware/*.m 2>/dev/null)
if [ -n "$found" ]; then
    echo "check-kernel-buffers: IO buffers made on the heap (use ioDataWithCapacity:):"
    echo "$found" | sed 's/^/  /'
    exit 1
fi
echo "check-kernel-buffers: no heap IO buffers in plugin/ or tools/firmware/"
