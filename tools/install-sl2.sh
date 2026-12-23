#!/bin/bash
# Install a freshly built driver (tools/device.sh's DRIVER) into the installed HAL plug-in bundle and restart
# CoreAudio; with --api, also install the freshly built Api frameworks (API_FRAMEWORKS: what Serato loads) into
# the installed ones; --restore-api puts back the framework binaries that were there before the first --api
# install. With --midi, where the device has a MIDI driver (MIDI_DRIVER), also install the freshly built one into
# the installed one and restart MIDIServer.
#
# Prerequisite: the driver, framework and MIDI driver bundles must already be installed, by the release
# package (PKG_FILE). This script only replaces the binaries inside them, and the driver's Info.plist
# (plugin/Device-Info.plist, with the version from VERSION stamped in, as the package has it), so the bundle's
# version, which the control panel shows, is the installed binary's.
#
# Restarting coreaudiod stops every audio device on the Mac for a moment, and restarting MIDIServer stops
# MIDI in every open app.
#
# usage: sudo tools/install-<SLUG>.sh [--api] [--midi] [driver-binary]
#        sudo tools/install-<SLUG>.sh --restore-api
#   default driver: DRIVER built by `make plugin` in this checkout; --api: the frameworks built by `make api`;
#   --midi: <MIDI_DRIVER>.plugin built by `make midi`
# The same in every Rane driver (tools/shared.txt).
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
# The device's facts: the driver's binary and where it is installed, the frameworks, the MIDI driver, the package.
. "$ROOT/tools/device.sh"
DRV=$DRIVER_PATH
ME=${0##*/}
VERSION=$(tr -d '[:space:]' 2>/dev/null < "$ROOT/VERSION" || true)   # the one place it is kept
[ -n "$VERSION" ] || { echo "$ME: no version: $ROOT/VERSION is missing or empty" >&2; exit 1; }

# Write beside the old binary and rename over it: a process that has it loaded keeps its mapped
# (old) file, instead of having its code pages rewritten under it (which gets it killed: Code
# Signature Invalid). Then re-sign the bundle.
install_binary() {   # <source> <bundle> <path of the binary inside the bundle>
    cp "$1" "$2/$3.new"
    mv -f "$2/$3.new" "$2/$3"
    codesign --force --sign - "$2"
}

need_bundle() {   # <bundle>
    if [ ! -d "$1" ]; then
        echo "$1 is not installed. Install the release package first ($PKG_FILE);" >&2
        echo "this script only replaces the binaries inside the installed bundles." >&2
        exit 1
    fi
}

# Each framework's bundle, and where its previous binary is kept: beside the framework, not inside it
# (that would break its signature).
fw_bundle() { echo "/Library/Frameworks/$1.framework"; }
fw_backup() { echo "/Library/Frameworks/$1.before-install"; }

# --restore-api: the framework binaries saved by the first --api install go back.
if [ "${1:-}" = "--restore-api" ]; then
    restored=0
    for NAME in $API_FRAMEWORKS; do
        FW=$(fw_bundle "$NAME"); BACKUP=$(fw_backup "$NAME")
        [ -f "$BACKUP" ] || continue
        need_bundle "$FW"
        install_binary "$BACKUP" "$FW" "Versions/A/$NAME"
        echo "restored $NAME from $BACKUP"
        restored=1
    done
    [ $restored = 1 ] || { echo "no saved framework binaries in /Library/Frameworks (*.before-install)" >&2; exit 1; }
    echo "restart Serato to load them"
    exit 0
fi

API=0; MIDIDRV=0
while [ $# -gt 0 ]; do
    case "$1" in
        --api) API=1; shift ;;
        --midi)
            [ -n "$MIDI_DRIVER" ] || { echo "$ME: --midi: this driver has no MIDI driver" >&2; exit 2; }
            MIDIDRV=1; shift ;;
        *) break ;;
    esac
done
SRC=${1:-$ROOT/$DRIVER}

# --api: save each framework binary the first time, then install the built one.
if [ "$API" = 1 ]; then
    for NAME in $API_FRAMEWORKS; do
        FW=$(fw_bundle "$NAME"); BACKUP=$(fw_backup "$NAME")
        need_bundle "$FW"
        [ -f "$ROOT/$NAME" ] || { echo "$ROOT/$NAME is not built: run make api" >&2; exit 1; }
        if [ ! -e "$BACKUP" ]; then
            cp "$FW/Versions/A/$NAME" "$BACKUP"
            echo "saved the previous $NAME as $BACKUP (put it back with --restore-api)"
        fi
        echo "installing $ROOT/$NAME"
        install_binary "$ROOT/$NAME" "$FW" "Versions/A/$NAME"
        echo "installed $NAME $(shasum -a 256 "$FW/Versions/A/$NAME" | cut -c1-16)"
    done
    echo "restart Serato to load the frameworks"
fi

# --midi: the MIDI driver's binary and Info.plist, as make midi built them.
if [ "$MIDIDRV" = 1 ]; then
    MIDI="/Library/Audio/MIDI Drivers/$MIDI_DRIVER.plugin"
    need_bundle "$MIDI"
    BUILT="$ROOT/$MIDI_DRIVER.plugin/Contents"
    [ -f "$BUILT/MacOS/$MIDI_DRIVER" ] || { echo "$BUILT/MacOS/$MIDI_DRIVER is not built: run make midi" >&2; exit 1; }
    echo "installing $ROOT/$MIDI_DRIVER.plugin"
    cp "$BUILT/Info.plist" "$MIDI/Contents/Info.plist.new"
    mv -f "$MIDI/Contents/Info.plist.new" "$MIDI/Contents/Info.plist"
    install_binary "$BUILT/MacOS/$MIDI_DRIVER" "$MIDI" "Contents/MacOS/$MIDI_DRIVER"
fi

# The driver, then restart CoreAudio and the processes that go stale when it restarts.
need_bundle "$DRV"
echo "installing $SRC"
cp "$ROOT/plugin/Device-Info.plist" "$DRV/Contents/Info.plist.new"
plutil -replace CFBundleShortVersionString -string "$VERSION" "$DRV/Contents/Info.plist.new"
plutil -replace CFBundleVersion -string "$VERSION" "$DRV/Contents/Info.plist.new"
mv -f "$DRV/Contents/Info.plist.new" "$DRV/Contents/Info.plist"
install_binary "$SRC" "$DRV" "Contents/MacOS/$DRIVER"
killall coreaudiod || true
killall -9 AirPlayXPCHelper 2>/dev/null || true   # can loop re-registering with the new coreaudiod; ignores SIGTERM
# Apps holding the old coreaudiod's device list drop the device and don't re-add it: refresh them.
sleep 2
killall ControlCenter 2>/dev/null || true
killall -9 QuickLookUIService 2>/dev/null || true   # ignores SIGTERM
echo "installed $(shasum -a 256 "$DRV/Contents/MacOS/$DRIVER" | cut -c1-16) and restarted coreaudiod"
# MIDIServer, once for each logged-in user, keeps the old MIDI driver loaded until it restarts; launchd
# starts it again when an app next uses MIDI.
if [ "$MIDIDRV" = 1 ]; then
    killall MIDIServer 2>/dev/null || true
    echo "restarted MIDIServer (reopen apps that use MIDI)"
fi
