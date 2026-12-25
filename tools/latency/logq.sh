#!/bin/bash
# usage: logq.sh [minutes] [lines]
. "$(dirname "$0")/../device.sh"             # the device's facts: LOG_TAG, SUBSYS
. "$(dirname "$0")/../facts.sh"              # ... and from its model table: DEV where it has one model
M=${1:-30}; N=${2:-300}
# The driver's log, coreaudiod lines naming the device or the driver (LOG_TAG, in both its names) or an error, and
# Audio MIDI Setup.
/usr/bin/log show --last "${M}m" --style compact \
  --predicate "subsystem == \"$SUBSYS\" OR (process == \"coreaudiod\" AND (eventMessage CONTAINS[c] \"$DEV\" OR eventMessage CONTAINS[c] \"$LOG_TAG\" OR eventMessage CONTAINS[c] \"error\" OR eventMessage CONTAINS[c] \"fail\")) OR (process == \"Audio MIDI Setup\")" \
  2>&1 | tail -n "$N"
