#!/bin/sh
# driver-host.sh <driver bundle, e.g. SL3Device.driver>: print the pid of the process CoreAudio runs that
# HAL driver in. A test that checks the driver survived must watch that process: a crash in the driver
# restarts it.
# - coreaudiod loads each third-party driver into a host process of its own, named
#   "Core Audio Driver (<bundle>)" [measured: macOS 27.0.1]. If that process exists, it is the host.
# - A macOS that runs no such host processes at all (none for any driver) loads drivers into coreaudiod
#   itself [inferred: not seen on a Mac yet]. Then coreaudiod is the host: its pid is printed, with a note
#   on stderr. (Whether coreaudiod has the bundle loaded can't be checked without root: it runs as
#   _coreaudiod, so lsof and vmmap can't read it as the user.)
# - Host processes for other drivers, but none for this one: the driver isn't loaded. Exit 1, with a
#   message on stderr.

bundle=${1:?usage: driver-host.sh <driver bundle, e.g. SL3Device.driver>}
# The host's name exactly, with the regex characters in the bundle's name (the dot) escaped.
pat="^Core Audio Driver \($(printf '%s' "$bundle" | sed 's/[.]/\\./g')\)$"
pid=$(pgrep -f "$pat" | head -1)
if [ -n "$pid" ]; then
    echo "$pid"
    exit 0
fi
# No host of its own: coreaudiod, if this macOS runs no driver hosts at all.
if [ -z "$(pgrep -f '^Core Audio Driver \(' | head -1)" ]; then
    pid=$(pgrep -x coreaudiod | head -1)
    if [ -n "$pid" ]; then
        echo "driver-host.sh: $bundle: hosted in coreaudiod (this macOS runs no \"Core Audio Driver\" processes)" >&2
        echo "$pid"
        exit 0
    fi
fi
echo "driver-host.sh: no \"Core Audio Driver ($bundle)\" process: is the driver loaded?" >&2
exit 1
