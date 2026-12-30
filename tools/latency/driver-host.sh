#!/bin/sh
# driver-host.sh <driver bundle, e.g. SL3Device.driver>: print the pid of the process CoreAudio runs that
# HAL driver in. A test that checks the driver survived must watch that process: a crash in the driver
# restarts it, not coreaudiod.
# coreaudiod loads each third-party driver into a process of its own [read: Apple's AudioServerPlugIn.h, "An
# AudioServerPlugIn operates in its own process separate from the system daemon"], named
# "Core Audio Driver (<bundle>)" [measured: macOS 12.7.6, 26.7.1 and 27]. None for this driver: it isn't
# loaded. Exit 1, with a message on stderr.

bundle=${1:?usage: driver-host.sh <driver bundle, e.g. SL3Device.driver>}
# The host's name exactly, with the regex characters in the bundle's name (the dot) escaped.
pat="^Core Audio Driver \($(printf '%s' "$bundle" | sed 's/[.]/\\./g')\)$"
pid=$(pgrep -f "$pat" | head -1)
if [ -n "$pid" ]; then
    echo "$pid"
    exit 0
fi
echo "driver-host.sh: no \"Core Audio Driver ($bundle)\" process: is the driver loaded?" >&2
exit 1
