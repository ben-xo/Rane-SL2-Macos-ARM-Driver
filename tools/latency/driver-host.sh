#!/bin/sh
# driver-host.sh <driver bundle, e.g. SL3Device.driver>: print the pid of the process CoreAudio runs that
# HAL driver in. coreaudiod loads each third-party driver into a host process of its own, named
# "Core Audio Driver (<bundle>)", so a crash in the driver restarts that host, not coreaudiod: a test that
# checks the driver survived must watch the host's pid [measured: macOS 27.0.1]. Exit 1, with a message on
# stderr, if there is no such process (the driver isn't loaded, or this macOS hosts it differently).

bundle=${1:?usage: driver-host.sh <driver bundle, e.g. SL3Device.driver>}
# The host's name exactly, with the regex characters in the bundle's name (the dot) escaped.
pat="^Core Audio Driver \($(printf '%s' "$bundle" | sed 's/[.]/\\./g')\)$"
pid=$(pgrep -f "$pat" | head -1)
if [ -z "$pid" ]; then
    echo "driver-host.sh: no \"Core Audio Driver ($bundle)\" process: is the driver loaded?" >&2
    exit 1
fi
echo "$pid"
