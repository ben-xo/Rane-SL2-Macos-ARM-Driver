#!/bin/bash
# test-control-panel.sh [--picture yes|no <png>]: builds the control panel's own source with test-control-panel.swift,
# which stands in for CoreAudio, and runs it: no box, no driver (make controlpaneltest).
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
# The test has the program's entry point, so the app's goes.
sed 's/^@main$//' "$HERE/RanePanel.swift" > "$TMP/RanePanel.swift"
swiftc -O -warnings-as-errors -parse-as-library -target "$(uname -m)-apple-macos12.0" -import-objc-header "$HERE/../../plugin/RaneStatus.h" \
    "$TMP/RanePanel.swift" "$HERE/SL2Panel.swift" "$HERE/test-control-panel.swift" -o "$TMP/test"
"$TMP/test" "$@"
