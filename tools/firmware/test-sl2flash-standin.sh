#!/bin/bash
# test-sl2flash-standin.sh: every way out of sl2flash, on a build with stand-ins for the USB registry, the
# driver (test-sl2flash-standin.m) and IOUSBHost (test-fx2flash-standin.h), so it can't reach a device, and with
# made-up images:
# - The box is looked for before the images are read, and the images are checked before anything is written.
# - Every way out ends on its verdict, whole on the last line, with the right exit status; and nothing is
#   written to the box but by an --update that goes ahead.
# - No line before the verdict is over 80 columns, the width of a new Terminal window, but for one naming a folder here.
# - The cable pulled while the bootstrap is loaded: a request that failed, in words, and never a signal.
# Not covered: what needs one of Rane's images (a box on the bootstrap with a newer build in its EEPROM).
# It runs the flasher's writing paths, so it refuses while a Rane device is attached (rane-attached.sh).
# Prints PASS or FAIL for each case, then the summary; exit status 0 = every case passed. Everything it prints, a
# refusal included, is also kept in build/flashstandintest-<date>-<time>.txt, so the result can be read after the
# window is closed.
set -u
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
mkdir -p "$ROOT/build"
LOG="$ROOT/build/flashstandintest-$(date +%Y%m%d-%H%M%S).txt"
echo "test-sl2flash-standin: its output is kept in ${LOG#"$ROOT"/}"
exec > >(tee "$LOG") 2>&1
# With a Rane device attached (or the USB tree unread) it doesn't run, and says so where make package's last line shows it.
. "$ROOT/tools/firmware/rane-attached.sh" || exit 1
if ! why=$(no_rane_attached "test-sl2flash-standin" 2>&1); then why=${why#test-sl2flash-standin: }; not_run_here flashstandintest "${why%%: not running*}"; exit 0; fi
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
fails=0

# IOUSBHost's place is taken by the stand-in's header, which the build finds first; it doesn't link the real one.
mkdir -p "$T/F/IOUSBHost.framework/Headers"
cp "$ROOT/tools/firmware/test-fx2flash-standin.h" "$T/F/IOUSBHost.framework/Headers/IOUSBHost.h"
clang -fobjc-arc -O0 -Wall -Wextra -Wno-unused-parameter -Werror -DSL2_VERSION=\"stand-in\" -I"$ROOT/tools" -F"$T/F" \
    -Dusleep=fake_usleep -DIOServiceGetMatchingServices=fake_match \
    -DIOIteratorNext=fake_next -DIOObjectRelease=fake_release -DIORegistryEntryGetRegistryEntryID=fake_id \
    -DIORegistryEntryCreateCFProperty=fake_prop -framework Foundation -framework CoreAudio -framework IOKit \
    "$ROOT/tools/firmware/sl2flash.m" "$ROOT/tools/firmware/test-sl2flash-standin.m" \
    -o "$T/standin" || { echo "FAIL: build with stand-ins"; exit 1; }
# Made-up images in Rane's format, and EEPROMs: the image's (bootable, and not), and another.
mkdir "$T/fw" "$T/none" "$T/bad" "$T/run" "$T/old" "$T/boot"
python3 - "$T" <<'PY' || { echo "FAIL: the made-up images"; exit 1; }
import struct, sys, zlib
t = sys.argv[1]
pay = bytearray(bytes([0xC0, 0xC5, 0x1C, 0x13, 0x00]) + bytes(i * 7 & 255 for i in range(0x10000 - 5)))
hdr = bytearray(0x40)
hdr[0:12] = b"Copyright 20"
hdr[0x20:0x26] = bytes([1, 0x1C, 0xC5, 0, 0x13, 1])
hdr[0x27], hdr[0x28] = 2, 0
hdr[0x38:0x40] = struct.pack(">II", len(pay), zlib.crc32(pay))
open(t + "/fw/final.bin", "wb").write(hdr + pay)
open(t + "/boot/final.bin", "wb").write(hdr + pay)
open(t + "/boot/bootstrap.bin", "wb").write(b"\x02" + bytes(i * 5 & 255 for i in range(1, 1000)))
hdr[0x27], hdr[0x28] = 1, 10
open(t + "/old/final.bin", "wb").write(hdr + pay)
hdr[0x27], hdr[0x28] = 2, 0
hdr[0x3F] ^= 1
open(t + "/bad/final.bin", "wb").write(hdr + pay)
open(t + "/noboot", "wb").write(pay)
open(t + "/same", "wb").write(b"\xC2" + pay[1:])
open(t + "/other", "wb").write(b"\xC2" + pay[1:-1] + b"\x00")
PY
# run_ <want exit> <the last line, a pattern> <writes: the commands sent, in order, or ""> <VAR=value...> -- <args...>
run_() {
    local want=$1 last=$2 writes=$3 rc got w over vars=(); shift 3
    while [ "$1" != -- ]; do vars+=("$1"); shift; done; shift
    : > "$T/wrote"
    (cd "$T/run" && env BOX=running DRIVER= VERSION=2.00 AFTER=2.00 EEPROM="$T/same" STREAMING= FAIL= WROTE="$T/wrote" \
        "${vars[@]}" "$T/standin" "$@") > "$T/out" 2>&1 </dev/null; rc=$?
    got=$(tail -n 1 "$T/out"); w=$(tr '\n' ' ' < "$T/wrote"); over=$(sed '$d' "$T/out" | awk -v t="$T" 'length($0) > 80 && !index($0, t)')
    if [ "$rc" = "$want" ] && printf '%s\n' "$got" | grep -qE "^$last\$" && [ "${w% }" = "$writes" ] && [ -z "$over" ]; then
        echo "PASS  ${vars[*]/$T\//} sl2flash ${*/$T\//}  -> exit $rc: $got"
    else
        echo "FAIL  ${vars[*]/$T\//} sl2flash ${*/$T\//}  -> exit $rc (want $want), sent '${w% }' (want '$writes'), last line: $got${over:+; over 80 columns: $over}"
        fails=$((fails + 1))
    fi
}
F=(--firmware "$T/fw")
# No box, with images and without: the box first, for every action.
for a in --check --update --backup-only; do
    run_ 1 "no SL 2 found" "" BOX=none -- "$a" "${F[@]}"
    run_ 1 "no SL 2 found" "" BOX=none -- $a --firmware "$T/missing"
done
run_ 1 "no SL 2 found" "" BOX=none -- --check "${F[@]}" --wait 1
# A box that can't be used.
run_ 1 "2 SL 2s .* connect only the one to flash" "" BOX=two -- --check "${F[@]}"
run_ 1 "not touching it: .* --blank-fx2" "" BOX=blank -- --check "${F[@]}"
run_ 1 "an SL 2 in its bootloader is connected, .*: nothing loaded into the box" "" BOX=loader DRIVER=no -- --update "${F[@]}" --yes
run_ 1 "the SL 2 reports bcdDevice 0x0200, .*: not touching it" "" BOX=odd -- --update "${F[@]}" --yes
run_ 1 "the SL 2 is connected, but the SL 2 audio driver has no device for it .*" "" DRIVER=no -- --check "${F[@]}"
run_ 1 "the SL 2 doesn't answer through the driver .* --wait 10\)" "" VERSION= -- --check "${F[@]}"
run_ 1 "the SL 2 is in use for audio; .*" "" STREAMING=yes -- --update "${F[@]}" --force --yes
# The images, once there is a box: missing, damaged, not one of Rane's; nothing is written.
run_ 1 "cannot read the firmware directory .*" "" X= -- --update --firmware "$T/missing" --yes
run_ 1 "no final firmware image .*" "" X= -- --check --firmware "$T/none"
run_ 1 "final.bin: CRC .* does not match its header .*" "" X= -- --update --firmware "$T/bad" --force --yes
run_ 1 "not writing a final image that isn't one of Rane's known builds without --force" "" "EEPROM=$T/other" -- --update "${F[@]}" --yes
run_ 1 "no bootstrap image in .*" "" BOX=loader -- --check "${F[@]}"
run_ 1 "not writing firmware 1.10 without --force: Rane's last for the SL 2 is 2.00" "" "EEPROM=$T/other" -- --update --firmware "$T/old" --yes
run_ 1 "check: --update would not write firmware 1.10 without --force: .*" "" "EEPROM=$T/other" -- --check --firmware "$T/old"
run_ 1 "not writing firmware 1.10 without --force: .*" "" BOX=loader -- --update --firmware "$T/old" --yes
run_ 1 "nothing changed" "" "EEPROM=$T/other" -- --update --firmware "$T/old" --force
# --check's answers.
run_ 0 "nothing to do .*" "" X= -- --check "${F[@]}"
run_ 3 "check: would program the EEPROM" "" "EEPROM=$T/other" -- --check "${F[@]}"
run_ 3 "check: would mark the EEPROM bootable" "" "EEPROM=$T/noboot" -- --check "${F[@]}"
run_ 3 "check: would mark the EEPROM bootable" "" VERSION=1.02 -- --check "${F[@]}"
run_ 0 "the box runs firmware 2.10, newer than the image's 2.00: not writing it .*" "" VERSION=2.10 "EEPROM=$T/other" -- --check "${F[@]}"
run_ 1 "EEPROM read failed at 0x2000" "" FAIL=read -- --check "${F[@]}"
# --backup-only: read, saved, nothing written.
run_ 0 "saved the EEPROM as it was to sl2-eeprom-backup-.*" "" X= -- --backup-only --firmware "$T/missing"
run_ 0 "saved the EEPROM as it was to sl2-eeprom-backup-.*" "" VERSION=1.02 -- --backup-only "${F[@]}"
# --backup-only on a box in its bootloader, with only Rane's bootstrap beside it (no final image): the bootstrap is
# taken as Rane's, and it gets as far as asking (no answer: nothing changed). Rane's bootstrap is copied from the
# installed driver's firmware, here only, when it is there; it is never part of this repository.
RANE_BOOT=/Library/Audio/Plug-Ins/HAL/SL2Device.firmware/sl2_bootstrap_firmware.deobfuscated.bin
if [ -f "$RANE_BOOT" ]; then
    mkdir "$T/bootonly" && cp "$RANE_BOOT" "$T/bootonly/"
    run_ 1 "nothing changed" "" BOX=loader -- --backup-only --firmware "$T/bootonly"
    rm -rf "$T/bootonly"
else
    echo "SKIP  --backup-only with only Rane's bootstrap: it isn't installed ($RANE_BOOT; Update-Firmware.command installs it)"
fi
# --update: without a yes, done, and each way it can fail.
run_ 1 "nothing changed" "" "EEPROM=$T/other" -- --update "${F[@]}" --force
run_ 0 "done: the box is running firmware 2.00" "0x17 0x02 0x16" "EEPROM=$T/other" -- --update "${F[@]}" --force --yes
run_ 1 "FAILED before the EEPROM was marked bootable.*run sl2flash --update again." "0x17 0x02" "EEPROM=$T/other" FAIL=write -- --update "${F[@]}" --force --yes
run_ 1 "FAILED before the EEPROM was marked bootable.*run sl2flash --update again." "0x17 0x02" "EEPROM=$T/other" FAIL=verify -- --update "${F[@]}" --force --yes
run_ 1 "the box is running firmware 1.10, not the image's 2.00" "0x17 0x02 0x16" "EEPROM=$T/other" AFTER=1.10 -- --update "${F[@]}" --force --yes
run_ 1 "the box did not come back within 30 s" "0x17 0x02 0x16" "EEPROM=$T/other" FAIL=restart -- --update "${F[@]}" --force --yes
# A box in its bootloader, with a made-up bootstrap (so --force): loaded, started, and the update done; then each way the load can
# fail. Nothing is written to its EEPROM then.
B=(--firmware "$T/boot" --force --yes)
run_ 0 "done: the box is running firmware 2.00" "ram run 0x17 0x02 0x16" BOX=loader VERSION=1.02 "EEPROM=$T/other" -- --update "${B[@]}"
run_ 0 "saved the EEPROM as it was to sl2-eeprom-backup-.*" "ram run" BOX=loader VERSION=1.02 -- --backup-only "${B[@]}"
run_ 1 "bootstrap RAM verify failed at 0x0040" "ram" BOX=loader VERSION=1.02 FAIL=ram -- --update "${B[@]}"
run_ 1 "cannot allocate the requests' buffers: their memory could not be mapped" "" BOX=loader VERSION=1.02 FAIL=dropped-buffers -- --update "${B[@]}"
run_ 1 "write RAM \(wValue 0x0140\): control transfer failed: no device \(0/32 bytes\)" "ram" BOX=loader VERSION=1.02 FAIL=dropped-write -- --update "${B[@]}"
run_ 1 "read RAM \(wValue 0x0140\): control transfer failed: no device \(0/32 bytes\)" "ram" BOX=loader VERSION=1.02 FAIL=dropped-read -- --update "${B[@]}"
run_ 1 "the bootstrap did not answer through the driver within 20 s .*" "ram" BOX=loader VERSION=1.02 FAIL=dropped-run -- --update "${B[@]}"

if [ $fails = 0 ]; then echo "test-sl2flash-standin: PASS"; else echo "test-sl2flash-standin: FAIL ($fails)"; exit 1; fi
