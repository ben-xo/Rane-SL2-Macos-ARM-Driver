#!/bin/bash
# test-control-panel.sh [--picture yes|no <png> [12] | --picture update|nobox|simulated <png> | --facts]: builds the control panel's own source with the
# shared checks (test-panel-core.swift, which stands in for CoreAudio) and the box's (test-control-panel.swift), and runs
# them: no box, no driver (make controlpaneltest).
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
# The app's version, which build-app.sh stamps from VERSION, for the About box: in the test's own Info.plist, linked into it.
# No bundle ID there, so the test never touches the app's settings.
VERSION=$(tr -d '[:space:]' < "$HERE/../../VERSION")
plutil -create xml1 "$TMP/Info.plist"
plutil -insert CFBundleShortVersionString -string "$VERSION" "$TMP/Info.plist"
# The test has the program's entry point, so the app's goes.
sed 's/^@main$//' "$HERE/RanePanel.swift" > "$TMP/RanePanel.swift"
swiftc -O -warnings-as-errors -parse-as-library -target "$(uname -m)-apple-macos12.0" -import-objc-header "$HERE/SL2Panel-Bridging.h" \
    "$TMP/RanePanel.swift" "$HERE/SL2Panel.swift" "$HERE/test-panel-core.swift" "$HERE/test-control-panel.swift" -o "$TMP/test" \
    -Xlinker -sectcreate -Xlinker __TEXT -Xlinker __info_plist -Xlinker "$TMP/Info.plist"
# The BoxModel against the driver (driver-facts.m, built with its source), tools/device.sh and the plug-in's Info.plist: the
# panel's copy of what they say of the box, which mustn't drift from them.
if [ $# = 0 ]; then
    clang -fobjc-arc -O0 -Wall -Wextra -Wno-unused-parameter -Werror -mmacosx-version-min=12.0 -DSL2_VERSION=\"facts\" -framework Foundation -framework CoreAudio \
        -framework IOKit -framework IOUSBHost -I"$HERE/../../plugin" "$HERE/driver-facts.m" -o "$TMP/facts"
    { "$TMP/facts"
      (. "$HERE/../device.sh"; echo "app name $APP_NAME"; echo "driver path $DRIVER_PATH")
      echo "plugin bundle $(plutil -extract CFBundleIdentifier raw "$HERE/../../plugin/Device-Info.plist")"
      echo "about version $VERSION"
      (. "$HERE/../device.sh"; echo "about link https://github.com/$REPO"); } > "$TMP/want"
    "$TMP/test" --facts > "$TMP/got"
    if diff "$TMP/want" "$TMP/got" > "$TMP/diff"; then
        echo "PASS  the BoxModel says what the driver, device.sh and the plug-in say of the box ($(wc -l < "$TMP/want" | tr -d ' ') facts)"
    else
        echo "FAIL  the BoxModel differs from the driver, device.sh or the plug-in (< theirs, > the BoxModel's):"; sed 's/^/      /' "$TMP/diff"
        "$TMP/test"; echo "controlpaneltest: FAIL"; exit 1
    fi
fi
"$TMP/test" "$@"
