#!/bin/bash
# check-package.sh [--<option>] <package> [version] [zip] — static checks of a built installer package and its
# download zip (default: the one beside the package, under tools/device.sh's name), run by `make package`.
# Nothing is installed or run: the package is only listed and expanded, and the zip listed and unpacked,
# into a temporary folder. An option is the device's own (its dev_option; only the Sixty-series has one).
#
# The SL 2, SL 3, SL 4 and Sixty-series drivers share this file: everything particular to one is in its device
# block below, with its facts in tools/device.sh, and the rest is the same in all four (tools/shared.txt). The
# numbers are the same in all four too (docs/LOCALISATION.md, section 6). 10 is the Sixty-series' own, in its
# device block (dev_checks, which run last).
#   1. The payload, as pkgutil --payload-files lists it, is exactly Installer/package/payload.txt.
#   2. The receipt ID is tools/device.sh's PKG_ID, and every part has the version asked for (default: VERSION):
#      the binaries that hold it and the Api frameworks, in both slices; the bundles' Info.plists; the package, its
#      Distribution and its Welcome pages; and the test kit. No page is left with @VERSION@; the installer's
#      background (drawn from the app's icon) is a PNG in its resources.
#      The package installs over any version: its PackageInfo lists no bundle whose version the installer checks,
#      which would leave out the driver where a newer one was installed (Installer/build-pkg.sh).
#   3. Every Mach-O file in the payload has an arm64 and an x86_64 slice, each built for macOS 12.0, and a
#      valid signature, both slices signed (a release once shipped tools with an unsigned x86_64 slice); the
#      driver is a release build (no debug log lines); every bundle and Api framework has a valid signature.
#   4. Each stub kext's CFBundleVersion (Info.plist only, where Serato DJ Pro 2.5.5 looks for Rane's kext) passes
#      Serato's version check: at least 2.0.0b3, with each dotted part read as hex.
#   5. /bin/bash -n passes on every script in Installer/, tools/ and the package (and sh -n on /bin/sh ones):
#      macOS's own bash, 3.2, which a tester's Terminal runs, whatever bash is first on this Mac's PATH. (A
#      newer bash parses a case pattern without its opening parenthesis inside $(...); 3.2 doesn't.) And no
#      script has a single quote in the word of a ${NAME:-word} expansion (the operators - = ? +, each with or
#      without the colon), before any double quote in that word: 3.2 reads it as an opening quote and pairs it
#      with a later one, so the script can still parse, as something else. In a double-quoted part of the word
#      it is literal, and in a $(...) in the word 3.2 reads it right: both are allowed. A stand-in script's three
#      such lines must be found, and nothing else in it.
#   6. The tools are in /usr/local/bin. In the zip, the scripts an owner runs (the test kit and the diagnostic)
#      have their version stamped in and no firmware tool or command in them, and tools/device.sh, which they
#      read, is the repository's file byte for byte. Neither the package nor the zip holds a firmware image (a
#      .bin file, or any file starting with Rane's image header, "Copyright 20").
#   7. The installer's languages: Resources/en.lproj and es.lproj hold the same files, and each gives the
#      title (DISTRIBUTION_TITLE in Localizable.strings).
#   8. The end-user scripts' language: the ui-lang snippet, the same in every copy, takes UI_LANG from the
#      environment, es only when it is es and en otherwise (unset, en, es_ES, fr), under set -u, and exports
#      it; every English .command in the zip holds it, and each but Diagnostic-Capture.command prints every message
#      through msg, in English and Spanish; Diagnostic-Capture.command, English only, sets UI_LANG=en and
#      has no msg; the zip's scripts (the test kit's, the diagnostic) hold the snippet and give every msg both
#      languages (the diagnostic's report, which stays English, it writes with printf). The commands, run on
#      stand-ins in both languages, print no line over 80 columns, cut no word and have no message broken by hand.
#   9. The instructions: the zip's README.md is the repository's. Its English half names every English command, its
#      Spanish half every Spanish one and Diagnostic-Capture.command, and its first lines link to the Spanish. It
#      sends nobody to xattr: "Open Anyway" is enough, as Install.command unblocks the rest of the folder.
#  11. hwtest's prompts (tools/hwtest.sh, not in the package; checked here because make package is where the
#      tree's scripts are checked): its act() helper, run alone, prints the instruction first, `>>> <text>`,
#      then `    (waits up to <n> s for the change; <id>)`, from one printf; nothing else in hwtest prints a
#      `>>>` line but the one that ends the steps at the device, ">>> That's all the steps at the box." (or
#      mixer: tools/device.sh's UNIT); there's no gate or step list; every act call has a stable id; and every
#      wait for a person is 300 s or more (HWTEST_WAIT, HWTEST_GATE_WAIT, and any act given its own wait). Its
#      dividers are `  == Step N. <name> (<time>)`, numbered from 1 in order, and `  == summary (...)`, indented
#      two spaces (validate's are `--- Phase M.` and `== <group>`), and its header names the step with the steps
#      at the device. The test kit's act(), where the kit is a script (KIT_SH), the same in English and Spanish,
#      and its waits 300 s by default. A latency script (tools/latency/*.sh) that prompts does so only from an
#      act() the same as hwtest's. hwtest's record(), the kit's record() and validate's result() return 0,
#      with and without a progress label open, so a caller's `cond && record PASS ... || record FAIL ...` records
#      one result, not two; and validate's summary prints a hwtest result whose detail holds a "|" (a command)
#      whole, in "Failed:" and "Not tested:".
#      Every name hwtest records a result under is in tools/hwtest-tests.txt, the record names the four
#      drivers share: each literal one, and each value of a variable it records under ($t from its SKIP
#      loops and PHYSICAL_TESTS, $name); the list has no name twice and gives each a capability its header
#      defines; and a stand-in hwtest with an unlisted name fails.
#  12. CHANGELOG.md (not in the package; checked here so it can't regress): each entry is one line, never
#      hard-wrapped, and so is each sub-bullet: `grep -n '^  [^ -]' CHANGELOG.md` finds nothing (AGENTS.md,
#      "Docs").
#  13. The zip's .command launchers start with no screen to clear: each one's screen clear is `clear 2>/dev/null
#      || true`, and its lines up to it, run alone (the language snippet and the clear: nothing that installs or
#      removes anything), get past it with TERM=dumb and with no TERM. A bare clear exits 1 there, and under the
#      install and uninstall commands' set -e it stopped them before they printed or did anything. The cut that
#      runs ends at the clear's line number and is refused if it would run sudo, installer, pkgutil, rm,
#      launchctl or killall; stand-ins check that a bare clear ends it at the clear and that both refusals work.
#      And they end with exit status 0 at the end of input: a closing "Press Return" read is `read ... || true`.
#      Every bash a launcher runs is /bin/bash, macOS's own (3.2), never the first bash on PATH (a tester's
#      Homebrew bash 5 would run what these checks never did); the checks here run /bin/bash too.
#  14. The zip's layout: one folder, tools/device.sh's ZIP_TOP, holding exactly the English commands,
#      README.md, the package, Español/ (the Spanish commands), and the device block's files and
#      committed folders (ZIP_FILES, ZIP_TREES); names byte for byte (Español in NFC). Each Español/ command is
#      three lines, its shebang, one comment and `UI_LANG=es exec /bin/bash` on its English twin in the folder
#      above, resolved from its own path, and is executable; each one, run from a folder whose path has a space
#      with a stand-in twin, runs that twin with UI_LANG=es.
#  15. The shared phrases (docs/PHRASES.md): no file git tracks holds a phrase from its retired list (the
#      `- "<text>"` lines after its "retired:" comment), case ignored, but docs/PHRASES.md, CHANGELOG.md and
#      UPSTREAM.md (or docs/UPSTREAM.md), which quote history. A phrase wrapped onto the next line is found
#      too: each line is joined to the next, that one's comment marker and indent dropped. Each hit is printed
#      as file:line, the line it starts on.
#  16. The files the four drivers share (tools/shared.txt, itself the same in all four): each one listed for this
#      driver has the md5 its line gives, of the whole file, of what's outside its device block, of its ui-lang
#      snippet, or of a doc without its marked per-device lines; and each device block sets the names its keys line
#      gives. A shared file changed here is a NOTE, and passes: a contributor changes it here and says so in the pull
#      request (CONTRIBUTING.md, section 10). In the maintainers' strict mode it fails, until the change is in all
#      four (docs/MAINTAINING.md): `git config rane.maintainer true` turns that on, and STRICT=1 or STRICT=0 (make
#      package STRICT=1) decides for one run. A listed file that's missing or has lost its markers, a key not set, and
#      a line of the list that is neither a comment, a keys line nor a whole entry, fail in both.
#      Two more rules, also in both: no shared script sets a name tools/device.sh or tools/facts.sh sets, in its
#      device block or its body (nor device.sh one of facts.sh's), so each fact has one name and one value; and
#      tools/device.sh and tools/facts.sh hold only comments and assignments of plain values, each using only names
#      set above it, so sourcing them on a tester's Mac runs nothing. And
#      docs/TEST-DESIGN.md's table of a run's sections is the one tools/sections.sh prints.
#  17. No file git tracks cites a source or doc file by line number: `file.m:<n>`, `file.md:<n>-<m>`, `#L<n>`,
#      "`file.m`, line <n>", "lines <n>-<m> of `file.md`", "(:<n>)". Line numbers go stale when the file above them
#      changes; a reference anchors on a marker a search finds instead: a heading, a bug catalogue entry, a
#      function or key name, or a quoted string. UPSTREAM.md (or docs/UPSTREAM.md) quotes history and is left
#      out, as commit messages and pull request descriptions are. LINE_CITE_ALLOW lists the lines that are test
#      data (a path and a text on the line), and a stand-in's lines marked F must be found, and none marked N.
#      And each marker cited after its file (`file.md`, "a heading", "a phrase"; `file.m`, `a_function()`) is found in
#      that file, over line breaks and comment signs. It can't see: a citation by number ("section 3", "entry 101"); a renamed heading whose words
#      are still elsewhere in the file; a file that isn't here, as another driver's doc isn't. Quotes with a "$" are
#      shell code. The files that quote history, and CHANGELOG.md, are left out. It has a stand-in of its own.
#  18. No evidence tag ([read], [inferred], [measured], [reported], [estimate], [untested], [unknown], [evidence])
#      in the text owners read: README.md; under Installer/, every .html and .command file; the issue forms
#      (.github/ISSUE_TEMPLATE/); and the Control Panel's string literals (tools/controlpanel/*Panel.swift,
#      but comment lines). The tags belong in the developer docs; a text for owners states the advice plainly. A
#      stand-in's lines marked F must be found, and none marked N.
#  19. The shared engine files (plugin/engine/*.inc.m and *.h) name no box, in code or comments: no SL2_, SL3_, SL4_ or
#      SIXTY_ macro (one only its driver defines vanishes, or fails to build, in the others), no 'sl2h'-style
#      selector, no "SL 2" or "the Sixty". What a box sets reaches them through a neutral name its driver defines
#      (ENGINE_DEBUG). A stand-in's lines marked F must be found, and none marked N.
#  20. No file in the repository (tracked, or new and not ignored; but this one, which holds the names) names the
#      maintainers' private working folder (SL-ALIGNMENT), their working sessions (sl-unified, sl-orchestrator) or a
#      row of their working list ("ledger I11"): a reader can't follow any of them. Commit messages and pull request
#      descriptions leave them out too, though nothing here checks those. A stand-in's lines marked F must be found,
#      and none marked N.
#  21. The Clang static analyzer finds nothing in the C and Objective-C built here (make analyze: each with its build's
#      flags, each slice; a stand-in's leak must be found first).
#  22. shellcheck finds nothing in any tracked shell script (a shell shebang, or a .sh name: the sourced ones too), run
#      from the repository's root following what each sources (-x, with its own folder, the root and tools/ to look
#      in: tools/device.sh is beside the scripts in the download). Each finding meant is told so at its line, with its
#      reason. A stand-in's unquoted expansion must be found. With no shellcheck on this Mac it fails, saying how to
#      install it.
#  23. Every Swift file git tracks, or would add, is laid out as `make format` lays it out (tools/format.sh --check, which
#      has the one version of swift-format used). A badly laid out stand-in must be found, and two statements on a line,
#      which are allowed, not. On a Mac with another version, or none, it is a SKIP, and the last line says so.
#  24. The credits: every name in CREDITS.md is on the installer's last page (Conclusion.html), in each language: the
#      owners by name, and each contributor and tester in the list by GitHub name.
# Prints PASS or FAIL for each check, and exits 1 if any failed.
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
# The device's facts: its names, the package's file and receipt, the zip's file and folder.
. "$ROOT/tools/device.sh"

# ============================================================================================================
# The device: everything here is particular to the SL 2, with its facts in tools/device.sh. The rest of this file
# is the same in all four.
# Paths in the payload are from its root. Check 2 reads each one's version, and check 3 each bundle's signature.
VERSION_BINS=("${DRIVER_PATH#/}/Contents/MacOS/$DRIVER" "usr/local/bin/$PANEL_NAME")   # the version is a string in it
VERSION_BUNDLES=("${DRIVER_PATH#/}" "${APP_PATH#/}")                                 # it is in the Info.plist
KIT_SH=tools/kit/sl2kit.sh                   # the test kit, from the repository's top; "": it isn't a script
ZIP_SCRIPTS=(tools/kit/sl2diag.sh tools/kit/sl2kit.sh)                   # what an owner runs from the zip, stamped
ZIP_FILES=("${ZIP_SCRIPTS[@]}" tools/device.sh tools/facts.sh tools/mic.sh)          # the zip's files besides the commands,
ZIP_TREES=(tools/firmware)                                               # and its folders, as git tracks them
# The Spanish commands and their English twins; Diagnostic-Capture.command has no twin.
ES_COMMANDS=(Instalar:Install Desinstalar:Uninstall Panel-de-Control:Control-Panel Actualizar-Firmware:Update-Firmware
             Pruebas:Test-Kit)
# What writes firmware, as a pattern no line of ZIP_SCRIPTS may have: the flasher, the dump tool, and the EEPROM and
# identity commands 0x02, 0x03, 0x16, 0x17, 0x1a, 0x1b.
FIRMWARE_WORDS='sl2flash|sl2dump|0x(0[23]|1[67abAB])([^0-9a-fA-F]|$)'
# dev_option <option>: sets up a run with one of the device's own options; fails for any other. None here.
dev_option() { return 1; }
# dev_checks: the checks only this driver has, run last. None here.
dev_checks() { :; }
# ============================================================================================================

# What an option may change (dev_option): the zip checked by default, the driver's build (release or debug), and
# what is in the payload besides Installer/package/payload.txt.
OPTION_ZIP=""; DRIVER_BUILD=release; EXTRA_PAYLOAD=""
USAGE="usage: check-package.sh [--<option>] <package> [version] [zip]"
case ${1:-} in --*) dev_option "$1" || { echo "check-package.sh: no option $1; $USAGE" >&2; exit 1; }; shift ;; esac
PKG=${1:?$USAGE}
VERSION=${2:-$(tr -d '[:space:]' 2>/dev/null < "$ROOT/VERSION" || true)}
ZIP=${3:-$(dirname "$PKG")/${OPTION_ZIP:-$ZIP_FILE}}
[ -n "$VERSION" ] || { echo "check-package.sh: no version: $ROOT/VERSION is missing or empty" >&2; exit 1; }
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
FAILS=0
TOP="$WORK/zip/$ZIP_TOP"
ES=Español                                            # NFC, as build-pkg.sh writes it and check 14 checks
# commas <word>...: the words, with commas.
commas() { local w out=""; for w in "$@"; do out="$out${out:+, }$w"; done; printf '%s' "$out"; }
pass() { echo "PASS: $*"; }
fail() { echo "FAIL: $*"; FAILS=$((FAILS + 1)); }

# Expand the package, and unpack the zip.
pkgutil --expand-full "$PKG" "$WORK/x"
COMP=$(find "$WORK/x" -maxdepth 1 -name '*.pkg' -type d)
[ "$(printf '%s\n' "$COMP" | wc -l | tr -d ' ')" = 1 ] && [ -n "$COMP" ] || { fail "the package holds one component package (found: ${COMP:-none})"; exit 1; }
P="$COMP/Payload"
if [ -f "$ZIP" ]; then
    mkdir -p "$WORK/zip"
    unzip -q "$ZIP" -d "$WORK/zip"
else
    fail "no zip at $ZIP"
fi

# 1. The payload listing against the expected one.
check_payload() {
    pkgutil --payload-files "$PKG" | LC_ALL=C sort > "$WORK/payload.txt"
    { cat "$ROOT/Installer/package/payload.txt"; [ -z "$EXTRA_PAYLOAD" ] || printf '%s\n' "$EXTRA_PAYLOAD"; } | LC_ALL=C sort > "$WORK/expected.txt"
    if diff -u "$WORK/expected.txt" "$WORK/payload.txt" > "$WORK/payload.diff"; then
        pass "payload matches Installer/package/payload.txt${EXTRA_PAYLOAD:+ and $EXTRA_PAYLOAD} ($(wc -l < "$WORK/payload.txt" | tr -d ' ') entries)"
    else
        fail "payload differs from Installer/package/payload.txt (- expected, + built):"
        tail -n +3 "$WORK/payload.diff" | grep '^[-+]' | sed 's/^/    /'
    fi
}
check_payload

# 2. The receipt ID, and every part has the version asked for.
# same_version <part> <its version>: fails, naming the part, if it isn't the one asked for.
same_version() { [ "$2" = "$VERSION" ] || fail "$1: version ${2:-unknown}, not $VERSION"; }
check_versions() {
    local mark=$FAILS a b f k v
    v=$(sed -nE '/<pkg-info /s/.* identifier="([^"]*)".*/\1/p' "$COMP/PackageInfo")
    [ "$v" = "$PKG_ID" ] || fail "the package's receipt ID is '$v', not $PKG_ID"
    # Its bundles whose version is checked: an empty <bundle-version/>, or none at all.
    v=$(sed -n '/<bundle-version>/,/<\/bundle-version>/s/.*<bundle id="\([^"]*\)".*/\1/p' "$COMP/PackageInfo" | tr '\n' ' ')
    [ -z "$v" ] || fail "the installer would keep a newer copy of: ${v% } (PackageInfo's bundle-version)"
    same_version "the preinstall script's version" "$(cat "$COMP/Scripts/version" 2>/dev/null || true)"
    # The version a tool prints or logs, from its binary: it is a string of its own there.
    for b in "${VERSION_BINS[@]}"; do
        for a in arm64 x86_64; do
            v=$(strings -arch "$a" "$P/$b" 2>/dev/null || true)
            if grep -qxF -- "$VERSION" <<< "$v"; then v=$VERSION; else v=$(grep -xE '[0-9]+\.[0-9]+\.[0-9]+' <<< "$v" | sort -u | tr '\n' ' ' || true); fi
            same_version "$b ($a)" "${v% }"
        done
    done
    for f in $API_FRAMEWORKS; do
        b=Library/Frameworks/$f.framework/Versions/A/$f
        for a in arm64 x86_64; do
            v=$(otool -arch "$a" -l "$P/$b" 2>/dev/null | awk '/LC_ID_DYLIB/ { p = 1 } p && /current version/ { print $3; p = 0 }' || true)
            same_version "$b ($a)" "$v"
        done
    done
    for b in "${VERSION_BUNDLES[@]}"; do
        for k in CFBundleShortVersionString CFBundleVersion; do
            same_version "$b, $k" "$(plutil -extract "$k" raw "$P/$b/Contents/Info.plist" 2>/dev/null || true)"
        done
    done
    same_version "the package's receipt" "$(sed -nE '/<pkg-info /s/.* version="([^"]*)".*/\1/p' "$COMP/PackageInfo")"
    same_version "Distribution's package" "$(sed -nE '/<pkg-ref .*version=/s/.* version="([^"]*)".*/\1/p' "$WORK/x/Distribution" | sort -u | tr '\n' ' ' | sed 's/ $//')"
    for f in "$WORK/x/Resources"/*.lproj/Welcome.html; do
        grep -qF -- "$VERSION" "$f" || fail "${f#"$WORK/x/"}: doesn't say $VERSION"
    done
    v=$(cd "$WORK/x" && grep -rl '@VERSION@' Distribution Resources | tr '\n' ' ' || true)
    [ -z "$v" ] || fail "@VERSION@ left in: $v"
    file -b "$WORK/x/Resources/background.png" 2>/dev/null | grep '^PNG image' >/dev/null || fail "no installer background (Resources/background.png)"
    if [ -n "$KIT_SH" ] && [ -d "$WORK/zip" ]; then
        same_version "the zip's $KIT_SH" "$(sed -nE 's/^KIT_VERSION=//p' "$TOP/$KIT_SH" 2>/dev/null | head -n 1)"
    fi
    if [ "$FAILS" = "$mark" ]; then
        v=$(for b in "${VERSION_BINS[@]}" "${VERSION_BUNDLES[@]}" $API_FRAMEWORKS ${KIT_SH:+"$KIT_SH"}; do printf '%s, ' "${b##*/}"; done)
        pass "every part is version $VERSION: ${v}the package and its pages; the receipt is $PKG_ID, and the background is there"
    fi
}
check_versions

# 3. Every Mach-O file: both architectures, macOS 12.0, a valid signature.
check_binaries() {
    local mark=$FAILS n=0 f rel archs a minos b
    while IFS= read -r -d '' f; do
        file -b "$f" | grep 'Mach-O' >/dev/null || continue
        n=$((n + 1))
        rel=${f#"$P"/}
        archs=$(lipo -archs "$f" 2>/dev/null || true)
        for a in arm64 x86_64; do
            case " $archs " in *" $a "*) ;; *) fail "$rel: no $a slice (has: ${archs:-none})" ;; esac
        done
        minos=$(vtool -show-build "$f" 2>/dev/null | awk '/minos/{print $2}' | sort -u | tr '\n' ' ')
        [ "$minos" = "12.0 " ] || fail "$rel: built for macOS ${minos:-unknown}, not 12.0"
        codesign --verify --strict "$f" 2>/dev/null || fail "$rel: no valid signature"
        for a in arm64 x86_64; do
            codesign -dv --arch "$a" "$f" >/dev/null 2>&1 || fail "$rel: its $a slice isn't signed"
        done
    done < <(find "$P" -type f -print0)
    # A debug build has debug log lines in it.
    f=$P$DRIVER_PATH/Contents/MacOS/$DRIVER
    b=release
    [ ! -f "$f" ] || [ "$(strings "$f" | grep -c 'DBG ' || true)" = 0 ] || b=debug
    [ -f "$f" ] && [ "$b" = "$DRIVER_BUILD" ] || fail "the driver isn't a $DRIVER_BUILD build"
    for b in "${VERSION_BUNDLES[@]}" $API_FRAMEWORKS; do
        case $b in */*) ;; *) b=Library/Frameworks/$b.framework ;; esac
        codesign --verify --deep --strict "$P/$b" 2>/dev/null || fail "$b: the bundle's signature isn't valid"
    done
    [ "$n" -gt 0 ] || fail "no Mach-O files in the payload"
    if [ "$FAILS" = "$mark" ]; then pass "$n Mach-O files: arm64 and x86_64, macOS 12.0, both slices signed; the driver is a $DRIVER_BUILD build"; fi
}
check_binaries

# 4. Each stub kext's CFBundleVersion, by Serato's rule: split on '.', each part read as hex (its leading hex
# digits; none reads as 0), up to four parts, compared in order with 2.0.0b3 = (2, 0, 0xb3, 0). Serato also
# strips text after a space; a version with a space fails here rather than being guessed at.
serato_parts() {
    local IFS=. parts=() out="" i h
    read -ra parts <<< "$1"
    for i in 0 1 2 3; do
        h=$(printf '%s' "${parts[$i]:-}" | sed -E 's/^([0-9A-Fa-f]*).*/\1/')
        out+="$((16#${h:-0})) "
    done
    echo "$out"
}
at_least_2_0_0b3() {
    local -a have want
    read -ra have <<< "$(serato_parts "$1")"
    read -ra want <<< "$(serato_parts 2.0.0b3)"
    local i
    for i in 0 1 2 3; do
        [ "${have[$i]}" -gt "${want[$i]}" ] && return 0
        [ "${have[$i]}" -lt "${want[$i]}" ] && return 1
    done
    return 0
}
check_stub_kext() {   # <kext>
    local k=$1 v parts
    v=$(plutil -extract CFBundleVersion raw -o - "$P/Library/Extensions/$k/Contents/Info.plist" 2>/dev/null) || v=
    case $v in
        '') fail "$k: no CFBundleVersion"; return ;;
        *' '*) fail "$k: CFBundleVersion '$v' has a space"; return ;;
    esac
    parts="($(serato_parts "$v" | sed 's/ $//; s/ /, /g'))"
    if at_least_2_0_0b3 "$v"; then pass "$k: CFBundleVersion $v reads as $parts, at least 2.0.0b3"
    else fail "$k: CFBundleVersion $v reads as $parts, older than 2.0.0b3"; fi
}
for k in $STUB_KEXTS; do check_stub_kext "$k.10.9.kext"; done

# 5. Every script parses, in macOS's own bash.
# quote_in_expansion <script>: its lines, numbered, with a single quote in a ${NAME:-word} expansion's word before
# any double quote there (comment lines aside), which bash 3.2 reads as an opening quote. Each $(...) on a line
# (the innermost first, to the outermost) stands as $_ first: bash 3.2 reads a quote inside one right.
quote_in_expansion() {
    # shellcheck disable=SC2016  # the $ is text matched or written, not expanded
    sed -E -e ':a' -e 's/\$\([^()]*\)/$_/' -e 'ta' "$1" |
        grep -nE "\\\$\{[A-Za-z_][A-Za-z0-9_]*:?[-=?+][^}\"]*'" | grep -vE '^[0-9]+:[[:space:]]*#'
}
check_scripts_parse() {
    local mark=$FAILS nscripts=0 s q found
    while IFS= read -r -d '' s; do
        head -n 1 "$s" | grep '^#!.*sh' >/dev/null || continue
        nscripts=$((nscripts + 1))
        /bin/bash -n "$s" 2>"$WORK/err" || fail "/bin/bash -n ${s#"$ROOT"/}: $(cat "$WORK/err")"
        if head -n 1 "$s" | grep '^#! */bin/sh' >/dev/null; then
            sh -n "$s" 2>"$WORK/err" || fail "sh -n ${s#"$ROOT"/}: $(cat "$WORK/err")"
        fi
        quote_in_expansion "$s" > "$WORK/quote" &&
            fail "${s#"$ROOT"/}: a single quote in an expansion's word, which macOS's bash reads as an opening quote (put the word's text in double quotes): $(cut -c1-120 "$WORK/quote" | tr '\n' ' ')"
    done < <(find "$ROOT/Installer" "$ROOT/tools" "$COMP/Scripts" -type f -print0)
    # The stand-in: lines 2, 3 and 9 must be found; a double-quoted word, a comment, a word with no quote, and quotes
    # inside a $(...) in the word (nested too, and line 10, a record line from the SL 3's kit) must not.
    q="'"
    # shellcheck disable=SC2016  # the stand-in script's own lines, not expanded
    printf '%s\n' '#!/bin/bash' ": \"\${X?it${q}s gone}\"" "echo \"\${y:-the box${q}s}\"" "r=\${r:-\"it isn${q}t\"}" \
        "# \"\${X?it${q}s}\" in a comment" 'echo "${y:+fine}"' \
        "echo \"\${a:-\$(printf ${q}%s${q} \"\$b\")}\"" "x=\${a:-\${b:-\$(echo \$(printf ${q}%s${q} deep))}}" \
        "echo \"\${a:-\$(printf ${q}%s${q} hi) it${q}s}\"" > "$WORK/quote-standin.sh"
    cat >> "$WORK/quote-standin.sh" <<'EOF'
record DONE guided.serato SERATO-01 "Serato played $(( $(date +%s) - s0 )) s; gaps: $n${gaps:+ ($(printf '%s' "$gaps" | head -3 | tr '\n' ';'))}"
EOF
    found=$(quote_in_expansion "$WORK/quote-standin.sh" | cut -d: -f1 | tr '\n' ' ')
    [ "$found" = "2 3 9 " ] || fail "check 5's quote rule finds lines '$found' of its stand-in, not '2 3 9 '"
    if [ "$FAILS" = "$mark" ]; then pass "$nscripts scripts parse (/bin/bash -n, macOS's bash $(/bin/bash -c 'echo ${BASH_VERSINFO[0]}.${BASH_VERSINFO[1]}'), and sh -n for /bin/sh ones), with no single quote in an expansion's word; a stand-in's three are found"; fi
}
check_scripts_parse

# 6. The tools, the zip, and no firmware image anywhere.
check_tools_zip() {
    local mark=$FAILS t f
    for t in $BIN_TOOLS; do
        [ -f "$P/usr/local/bin/$t" ] || fail "/usr/local/bin/$t isn't in the package"
    done
    if [ -d "$WORK/zip" ]; then
        for f in tools/device.sh tools/facts.sh tools/mic.sh; do
            [ ! -f "$TOP/$f" ] || cmp -s "$TOP/$f" "$ROOT/$f" || fail "the zip's $f isn't the repository's"
        done
        # The scripts an owner runs: their version stamped in, and nothing in them that writes firmware.
        for f in "${ZIP_SCRIPTS[@]}"; do
            [ -f "$TOP/$f" ] || { fail "the zip has no $ZIP_TOP/$f"; continue; }
            if grep -q '@VERSION@' "$TOP/$f"; then fail "the zip's $f still says @VERSION@"; fi
            if grep -nE "$FIRMWARE_WORDS" "$TOP/$f" | grep -vE '^[0-9]+: *#' | grep . >/dev/null; then fail "the zip's $f calls a firmware tool or names a firmware command"; fi
        done
    fi
    while IFS= read -r -d '' f; do
        case "$f" in *.bin) fail "a .bin file in the package or zip: ${f#"$WORK"/}"; continue ;; esac
        [ "$(head -c 12 "$f" 2>/dev/null)" = "Copyright 20" ] && fail "a firmware image in the package or zip: ${f#"$WORK"/}"
    done < <(find "$P" "$WORK/zip" -type f -print0 2>/dev/null)
    # shellcheck disable=SC2086  # BIN_TOOLS: the tools' names, one argument each
    if [ "$FAILS" = "$mark" ]; then pass "$(commas $BIN_TOOLS) are in /usr/local/bin; the zip's $(commas "${ZIP_SCRIPTS[@]##*/}") have their version and no firmware tool in them, with the repository's tools/device.sh; no firmware image"; fi
}
check_tools_zip

# 7. The installer's languages: en.lproj and es.lproj hold the same files, and each Localizable.strings gives
# the title Distribution names by its key. installer -pkginfo reads the title as Installer shows it, in this
# Mac's language; it installs nothing and runs no script.
check_lproj() {
    local mark=$FAILS R="$WORK/x/Resources" key lp t
    if [ -d "$R/en.lproj" ] && [ -d "$R/es.lproj" ]; then
        diff <(cd "$R/en.lproj" && find . -type f | LC_ALL=C sort) <(cd "$R/es.lproj" && find . -type f | LC_ALL=C sort) \
            > "$WORK/lproj.diff" || fail "en.lproj and es.lproj hold different files (< en, > es): $(grep '^[<>]' "$WORK/lproj.diff" | tr '\n' ' ')"
    else
        fail "the package has no Resources/en.lproj or no Resources/es.lproj"
    fi
    key=$(xmllint --xpath 'string(/installer-gui-script/title)' "$WORK/x/Distribution" 2>/dev/null || true)
    [ "$key" = DISTRIBUTION_TITLE ] || fail "Distribution's title is '$key', not the key DISTRIBUTION_TITLE"
    for lp in en es; do
        t=$(plutil -convert json -o - "$R/$lp.lproj/Localizable.strings" 2>/dev/null | plutil -extract DISTRIBUTION_TITLE raw -o - - 2>/dev/null || true)
        [ -n "$t" ] || fail "$lp.lproj/Localizable.strings doesn't give DISTRIBUTION_TITLE"
    done
    t=$(installer -pkginfo -pkg "$PKG" 2>/dev/null | head -n 1 || true)
    [ -n "$t" ] && [ "$t" != DISTRIBUTION_TITLE ] || fail "installer -pkginfo shows the title as '$t'"
    if [ "$FAILS" = "$mark" ]; then pass "en.lproj and es.lproj hold the same files, each with the title; installer shows '$t'"; fi
}
check_lproj

# 8. The end-user scripts' language. The ui-lang snippet takes UI_LANG from the environment (es when an
# Español/ command runs its twin, en otherwise), checked here from Install.command's copy, which every other copy
# must equal. Every English .command holds it, and each but Diagnostic-Capture.command prints only through msg,
# each message in English and Spanish; Diagnostic-Capture.command is English only. The scripts aren't run here.
snippet() { sed -n '/^# >>> ui-lang/,/^# <<< ui-lang/p' "$1"; }
check_ui_lang() {
    local mark=$FAILS SNIP="$WORK/ui-lang.sh" in want got f name n=0 dc=0 bad calls ok
    snippet "$TOP/Install.command" > "$SNIP" 2>/dev/null || true
    if [ ! -s "$SNIP" ]; then fail "Install.command holds no ui-lang snippet"; return; fi
    # The snippet with each UI_LANG, under set -euo pipefail ("-" for unset); what it exports.
    while IFS='|' read -r in want; do
        if [ "$in" = - ]; then
            got=$(env -u UI_LANG /bin/bash -c 'set -euo pipefail; . "$1"; echo "$UI_LANG $(msg en es) $(/bin/bash -c '\''echo $UI_LANG'\'')"' _ "$SNIP" 2>&1 || true)
        else
            got=$(UI_LANG="$in" /bin/bash -c 'set -euo pipefail; . "$1"; echo "$UI_LANG $(msg en es) $(/bin/bash -c '\''echo $UI_LANG'\'')"' _ "$SNIP" 2>&1 || true)
        fi
        [ "$got" = "$want $want $want" ] || fail "the ui-lang snippet: UI_LANG '$in' gives '$got', not '$want $want $want'"
    done <<'EOF'
-|en
|en
en|en
es|es
es_ES|en
fr|en
EOF
    # Each English script: the snippet as Install.command's; outside it (comments dropped, continuation lines
    # joined), echo only for blank and ruled lines, no printf, read -p prompts from msg, and two non-empty strings
    # to each msg. Diagnostic-Capture.command instead: English only, UI_LANG=en, the snippet and no msg.
    for f in "$TOP"/*.command; do
        [ -f "$f" ] || continue
        name=${f##*/}
        if [ "$name" = Diagnostic-Capture.command ]; then
            dc=$((dc + 1))
            grep -qx 'export UI_LANG=en' "$f" || fail "$name doesn't set UI_LANG=en"
            snippet "$f" | cmp -s - "$SNIP" || fail "$name's ui-lang snippet isn't Install.command's"
            grep -qE '(^|[^[:alnum:]_])msg([[:space:]]|$)' <<< "$(sed '/^# >>> ui-lang/,/^# <<< ui-lang/d' "$f")" && fail "$name, English only, has a msg"
            continue
        fi
        n=$((n + 1))
        snippet "$f" | cmp -s - "$SNIP" || fail "$name's ui-lang snippet isn't Install.command's"
        sed '/^# >>> ui-lang/,/^# <<< ui-lang/d' "$f" | { grep -v '^[[:space:]]*#' || true; } \
            | awk '{ line = line $0 } /\\$/ { sub(/\\$/, "", line); next } { print line; line = "" }' > "$WORK/logical"
        bad=$(grep -nE '^[[:space:]]*(echo|printf)([[:space:]]|$)' "$WORK/logical" \
              | grep -vE '^[0-9]+:[[:space:]]*echo([[:space:]]+"[=[:space:]]*")?[[:space:]]*$' || true)
        # shellcheck disable=SC2016  # the $ is text matched or written, not expanded
        bad+=$(grep -nE '(^|[[:space:]])read[[:space:]].*-p[[:space:]]' "$WORK/logical" | grep -v '"\$(msg ' || true)
        [ -z "$bad" ] || fail "$name prints text not through msg: $(printf '%s' "$bad" | tr '\n' ' ')"
        calls=$({ grep -oE '(^|[^[:alnum:]_])msg([[:space:]]|$)' "$WORK/logical" || true; } | wc -l | tr -d ' ')
        ok=$({ grep -oE '(^|[^[:alnum:]_])msg[[:space:]]+"([^"\\]|\\.)+"[[:space:]]+"([^"\\]|\\.)+"' "$WORK/logical" || true; } | wc -l | tr -d ' ')
        [ "$calls" = "$ok" ] || fail "$name: $((calls - ok)) of its $calls msg calls don't give an English and a Spanish string"
    done
    [ $((n + dc)) -gt 0 ] || fail "no .command at the top of the zip's $ZIP_TOP folder"
    # The scripts an owner runs, in the zip: the snippet, and every msg in both languages.
    for f in "${ZIP_SCRIPTS[@]}"; do
        f=$TOP/$f
        [ -f "$f" ] || continue
        n=$((n + 1))
        name=${f#"$WORK"/}
        snippet "$f" | cmp -s - "$SNIP" || fail "$name's ui-lang snippet isn't Install.command's"
        sed '/^# >>> ui-lang/,/^# <<< ui-lang/d' "$f" | { grep -v '^[[:space:]]*#' || true; } \
            | awk '{ line = line $0 } /\\$/ { sub(/\\$/, "", line); next } { print line; line = "" }' > "$WORK/logical"
        calls=$({ grep -oE '(^|[^[:alnum:]_])msg([[:space:]]|$)' "$WORK/logical" || true; } | wc -l | tr -d ' ')
        ok=$({ grep -oE '(^|[^[:alnum:]_])msg[[:space:]]+"([^"\\]|\\.)+"[[:space:]]+"([^"\\]|\\.)+"' "$WORK/logical" || true; } | wc -l | tr -d ' ')
        [ "$calls" = "$ok" ] || fail "$name: $((calls - ok)) of its $calls msg calls don't give an English and a Spanish string"
    done
    if [ "$FAILS" = "$mark" ]; then pass "the ui-lang snippet speaks Spanish only with UI_LANG=es and exports it; the English commands and the zip's scripts, $n files, hold it (Diagnostic-Capture.command is English only) and give every message in both"; fi
}
check_ui_lang

# 8, continued. 80 columns, the width of a new Terminal window: what the commands print has no line over that and no
# word cut, and no message is broken by hand (one msg, or one line of wrap80's, for each paragraph). The zip's commands
# are run on stand-ins, in both languages, with the longest names a driver has, the Sixty-series': nothing is installed,
# removed, downloaded or opened.
# columns_over <file>: its lines over 80 columns, but for one that's a single word: an address is never cut.
columns_over() { LC_ALL=C awk '{ s = $0; gsub(/[\200-\277]/, "", s); sub(/ +$/, "", s); t = s; sub(/^ +/, "", t); if (length(s) > 80 && t ~ / /) print }' "$1"; }
# hand_broken <file>: the lines that the next one carries on: it ends in a comma, or it ends no sentence and the
# next starts in lower case.
hand_broken() { LC_ALL=C awk 'NR > 1 && last != "" && (last ~ /,$/ || (last !~ /[.!?]$/ && $0 ~ /^[a-z]/)) && $0 != "" { print last " / " $0 } { last = $0 }' "$1"; }
# unwrapped <script>: the script, its wrap80 leaving each line whole.
unwrapped() { awk '/^wrap80\(\) \{/ { print "wrap80() { tr \"\\037\" \" \"; }"; cut = 1 } !cut { print } /^}/ { cut = 0 }' "$1"; }
check_columns() {
    local mark=$FAILS C="$WORK/columns" SNIP="$WORK/ui-lang.sh" f name lang how case_ before after has says out want LONG n=0
    [ -s "$SNIP" ] || { fail "no ui-lang snippet to check at 80 columns"; return; }
    mkdir -p "$C/bin" "$C/dl/tools" "$C/home/Downloads" "$C/driver"
    # wrap80 itself, in a UTF-8 locale and in the C locale: where it breaks, what it carries on under, accented letters,
    # a path kept whole, an address longer than a line, and a prompt's last space.
    want='>>> Busca el canal de tu mezclador para la salida Left Deck de la SL 2. Bájalo
    del todo y después súbelo un poco.
 - áéíóú áéíóú áéíóú áéíóú áéíóú áéíóú áéíóú áéíóú áéíóú áéíóú áéíóú áéíóú áéíóú
   ñ
 - The app, with a name that takes it past the end of the line, is this one:
   /Applications/SL 2 Control Panel.app
See
https://example.com/a-long-address/a-long-address/a-long-address/a-long-address/a-long-address
Now? [y/N] |'
    for lang in en_US.UTF-8 C; do
        # shellcheck disable=SC2016  # the script's own text, not expanded here
        out=$(LC_ALL=$lang /bin/bash -c '. "$1"; A="áéíóú áéíóú áéíóú áéíóú"
              { echo ">>> Busca el canal de tu mezclador para la salida Left Deck de la SL 2. Bájalo del todo y después súbelo un poco."
                echo " - $A $A $A áéíóú ñ"
                echo " - The app, with a name that takes it past the end of the line, is this one: $(keep "/Applications/SL 2 Control Panel.app")"
                echo "See https://example.com/a-long-address/a-long-address/a-long-address/a-long-address/a-long-address"; } | wrap80
              printf "%s|" "$(msg "Now? [y/N] " x)"' _ "$SNIP" 2>&1 || true)
        [ "$out" = "$want" ] || fail "wrap80 in the locale $lang breaks its stand-in lines wrongly: $(printf '%s' "$out" | tr '\n' '/')"
    done
    # The two rules find what they're for.
    printf '%s\n' "$(printf 'word %.0s' $(seq 17))" 'A line broken by hand,' 'Then this.' 'Another, broken' 'by hand.' 'A whole one.' 'Another.' > "$C/bad"
    [ "$(columns_over "$C/bad" | wc -l | tr -d ' ')" = 1 ] && [ "$(hand_broken "$C/bad" | wc -l | tr -d ' ')" = 2 ] || fail "check 8 misses a line over 80 columns, or one broken by hand, in its stand-in"
    # The stand-ins: a command that says nothing and works, for each that would change or open something.
    printf '%s\n' '#!/bin/bash' 'exit 0' > "$C/bin/open"
    for f in xattr clear kmutil killall; do cp "$C/bin/open" "$C/bin/$f"; done
    # shellcheck disable=SC2016  # the stand-ins' own lines, not expanded
    {
    printf '%s\n' '#!/bin/bash' '[ "$HAS_ZIP" = yes ] || exit 22' 'while [ "$1" != -o ]; do shift; done; touch "$2"' > "$C/bin/curl"
    LONG="a long line of a tool's own text, with a file's name in it, that goes past the end of the line."
    printf '%s\n' '#!/bin/bash' "case \$1 in *firmware-install.sh) echo \"Installed: $LONG\" ;; esac" > "$C/bin/sudo"
    # The installed version: none, one before the install and the package's after it, or the same old one after.
    printf '%s\n' '#!/bin/bash' 'case $2 in CFBundleShortVersionString) ;; *) exec /usr/bin/plutil "$@" ;; esac' \
        'n=$(cat "$CASE_DIR/asked" 2>/dev/null || echo 0); echo $((n + 1)) > "$CASE_DIR/asked"' \
        'if [ "$n" = 0 ]; then v=$V_BEFORE; else v=$V_AFTER; fi; [ -n "$v" ] || exit 1; echo "$v"' > "$C/bin/plutil"
    printf '%s\n' '#!/bin/bash' 'echo "$FW_SHA_WANTED  x"' > "$C/bin/shasum"
    printf '%s\n' '#!/bin/bash' 'while [ $# -gt 1 ]; do shift; done; mkdir -p "$1"; touch "$1/$FW_PKG_WANTED"' > "$C/bin/unzip"
    printf '%s\n' '#!/bin/bash' 'mkdir -p "$3"; for f in $FW_OUT_WANTED; do touch "$3/$f"; done' "echo \"Extracted: $LONG\"" > "$C/bin/python3"
    printf '%s\n' '#!/bin/bash' '[ "$1" = --check ] || exit 0' "echo \"Checked: $LONG\"" 'exit "$FLASHER_SAYS"' > "$C/bin/flasher"
    printf '%s\n' '#!/bin/bash' 'echo "  Firmware Ver  : 1.10 (older than 2.00, the last: Update-Firmware.command or the Control Panel updates it)"' > "$C/bin/panel"
    }
    chmod +x "$C/bin/"*
    # The longest names, and nowhere real: an app and a driver that aren't installed, and the stand-in flasher and panel.
    { cat "$ROOT/tools/device.sh"
      printf '%s\n' 'PRODUCT=Sixty-series' 'PRODUCT_ES="serie Sixty"' 'APP_NAME="Sixty Control Panel"' 'API_FRAMEWORKS="SixtyOneApi SixtyTwoApi SIXTY-EIGHTApi"' \
          'MIDI_DRIVER=SixtyMidiDriver' 'BIN_TOOLS="sixtypanel sixtydump"' 'APP_PATH="/Applications/Sixty Control Panel (a stand-in).app"' 
      # shellcheck disable=SC2028  # the lines hold no escapes
      echo "PANEL_INSTALLED=\${PANEL_WANTED}"; echo "DRIVER_PATH=\${DRIVER_WANTED}"; echo "FLASHER=\${FLASHER_WANTED}"; } > "$C/dl/tools/device.sh"
    for f in "$TOP"/*.command; do
        [ -f "$f" ] || continue
        sed "s#/usr/local/bin/\$FLASHER#$C/bin/\$FLASHER#" "$f" > "$C/dl/${f##*/}"
    done
    ! grep -n 'FLASH=/usr/local/bin' "$C/dl/"*.command > /dev/null || { fail "check 8 would run the installed flasher: $(grep -l 'FLASH=/usr/local/bin' "$C/dl/"*.command)"; return; }
    ln -sf "$PKG" "$C/dl/$PKG_FILE"
    # Each command, in its cases: <command> <case> <the driver's version before> <after> <zip there> <the flasher's status>.
    while read -r name case_ before after has says; do
        f=$C/dl/$name
        [ -f "$f" ] || continue
        [ "$after" != VER ] || after=$VERSION
        for lang in en es; do
            [ "$name" != Diagnostic-Capture.command ] || [ $lang = en ] || continue
            n=$((n + 1))
            # Once as it is, and once with its lines left unbroken, to compare.
            for how in wrapped whole; do
                rm -rf "$C/case"; mkdir -p "$C/case"
                if [ $how = whole ]; then unwrapped "$f"; else cat "$f"; fi > "$C/dl/this.command"
                env -i HOME="$C/home" TMPDIR="$C/case" PATH="$C/bin:/usr/bin:/bin:/usr/sbin:/sbin" UI_LANG=$lang CASE_DIR="$C/case" V_BEFORE="${before#-}" V_AFTER="${after#-}" \
                    HAS_ZIP="$has" FLASHER_SAYS="$says" FLASHER_WANTED="$([ "$case_" = no-flasher ] && echo none || echo flasher)" PANEL_WANTED="$C/bin/$([ "$case_" = status ] && echo panel || echo none)" DRIVER_WANTED="$C/driver" \
                    FW_SHA_WANTED="$([ "$has" = yes ] && sed -nE 's/^FW_SHA=//p' "$f")" FW_PKG_WANTED="$(sed -nE 's/^FW_PKG=//p' "$f")" \
                    FW_OUT_WANTED="$(sed -nE 's/^FW_(BOOT|FINAL)=//p' "$f" | tr '\n' ' ')" \
                    /bin/bash "$C/dl/this.command" < /dev/null > "$C/$how" 2>&1 || true
            done
            [ -s "$C/wrapped" ] && [ "$(grep -c . "$C/wrapped")" -ge 4 ] || fail "$name ($case_, $lang) printed almost nothing on its stand-ins: $(head -n 3 "$C/wrapped" | tr '\n' '/')"
            out=$(columns_over "$C/wrapped" | head -n 2); [ -z "$out" ] || fail "$name ($case_, $lang) prints a line over 80 columns: $out"
            out=$(hand_broken "$C/whole" | head -n 2); [ -z "$out" ] || fail "$name ($case_, $lang) has a message broken by hand: $out"
            [ "$(tr -s ' \n' ' ' < "$C/wrapped")" = "$(tr -s ' \n' ' ' < "$C/whole")" ] || fail "$name ($case_, $lang): its words at 80 columns aren't the words it prints"
        done
    done <<'EOF'
Install.command new - VER - 0
Install.command over 1.5.0 VER - 0
Install.command failed 1.5.0 1.5.0 - 0
Uninstall.command it - - - 0
Control-Panel.command status - - - 0
Control-Panel.command nothing - - - 0
Diagnostic-Capture.command it - - - 0
Test-Kit.command it - - - 0
Update-Firmware.command no-zip - - no 0
Update-Firmware.command no-flasher - - yes 0
Update-Firmware.command to-write - - yes 3
Update-Firmware.command no-box - - yes 1
EOF
    if [ "$FAILS" = "$mark" ]; then pass "the commands' text fits 80 columns, no word cut and no message broken by hand: $n runs on stand-ins, with the longest names"; fi
}
check_columns

# 9. The instructions: one README.md, the page on GitHub and the file in the download, English and then Spanish. Each
# half names every command its reader can open, so a reader of either finds them all; Diagnostic-Capture.command,
# English only, is in both.
check_instructions() {
    local mark=$FAILS f en es
    if [ ! -s "$TOP/README.md" ]; then fail "the zip has no README.md"; return; fi
    cmp -s "$ROOT/README.md" "$TOP/README.md" || fail "the zip's README.md isn't the repository's"
    # The Spanish half starts at its heading, the only "## " one with its folder's name.
    en=$(sed "/^## .*$ES/,\$d" "$TOP/README.md")
    es=$(sed -n "/^## .*$ES/,\$p" "$TOP/README.md")
    [ -n "$es" ] || fail "README.md has no Spanish half (a \"## \" heading with $ES)"
    for f in "$TOP"/*.command; do
        grep -qF "${f##*/}" <<< "$en" || fail "README.md's English half doesn't name ${f##*/}"
    done
    for f in "$TOP/$ES"/*.command "$TOP/Diagnostic-Capture.command"; do
        grep -qF "${f##*/}" <<< "$es" || fail "README.md's Spanish half doesn't name ${f##*/}"
    done
    if ! head -n 20 "$TOP/README.md" | grep -F '][es]' >/dev/null || ! grep -q '^\[es\]: #' "$TOP/README.md"; then
        fail "README.md's first lines don't link to its Spanish half ([...][es])"
    fi
    if grep -n xattr "$TOP/README.md" >/dev/null; then fail "README.md sends its reader to xattr"; fi
    if [ "$FAILS" = "$mark" ]; then pass "the zip's README.md is the repository's; each half names every command in its language, and its first lines link to the Spanish"; fi
}
check_instructions

# 11, continued: tools/lifecycle.sh's prompts, in the same format: from its one act(), with its wait given each time; no
# other '>>>' line but the one that ends the steps at the boxes; no wait for a person under 300 s; stable step ids.
check_lifecycle_prompts() {
    local L="$ROOT/tools/lifecycle.sh" out body calls w other
    [ -f "$L" ] || { fail "there is no tools/lifecycle.sh"; return; }
    out=$(eval "$(sed -n '/^act() {/,/}$/p' "$L" | head -1)"; act phys.check "Do a step." 900)
    [ "$out" = ">>> Do a step.
    (waits up to 900 s for the change; phys.check)" ] || fail "lifecycle.sh's act() doesn't print the shared two lines: $(printf '%s' "$out" | head -1)"
    body=$(sed -n '/^act() {/p' "$L")
    [ "$(printf '%s\n' "$body" | grep -oE '(^|[^a-z])printf ' | wc -l | tr -d ' ')" = 1 ] || fail "lifecycle.sh's act() isn't one printf"
    other="^[0-9]+: *#|^[0-9]+:act\(\) \{ printf '>>> %s|^[0-9]+:echo \">>> That's all the steps at the \\\$UNITN\.\"$"
    grep -nE '>>>' "$L" | grep -vE "$other" >/dev/null && fail "lifecycle.sh prints a '>>>' line outside act(): $(grep -nE '>>>' "$L" | grep -vE "$other" | head -1)"
    calls=$(grep -oE '^ *act "?[^ "]+' "$L" | awk '{ print $2 }' | tr -d '"' || true)
    [ -n "$calls" ] || fail "lifecycle.sh calls act() nowhere"
    # shellcheck disable=SC2016  # the $ is text matched or written, not expanded
    printf '%s\n' "$calls" | sed 's/\${SLUGS\[i\]}/slug/; s/\$step/step/' | grep -vE '^[a-z0-9._-]+$' >/dev/null && fail "lifecycle.sh has an act() id that isn't a stable id: $(printf '%s\n' "$calls" | head -1)"
    # shellcheck disable=SC2016  # the $ is text matched or written, not expanded
    grep -E '^ *act ' "$L" | grep -v '"\$WAIT"$' >/dev/null && fail "lifecycle.sh has a prompt whose wait isn't \$WAIT: $(grep -E '^ *act ' "$L" | grep -v '"\$WAIT"$' | head -1)"
    while read -r w; do
        [ "$w" -ge 300 ] || fail "lifecycle.sh waits $w s for a person: under 300 s"
    done < <(sed -nE 's/.*HWTEST_(GATE_)?WAIT:-([0-9]+).*/\2/p' "$L")
}

# 11. hwtest's prompts: the shared format (docs/TEST-DESIGN.md, goals 2, 5 to 7), from its one helper, and no wait
# for a person shorter than 300 s. act() is taken out of the script and run alone; nothing else of hwtest runs.
check_hwtest_prompts() {
    local mark=$FAILS H="$ROOT/tools/hwtest.sh" out body n w calls old
    # shellcheck disable=SC2034  # WAIT_S: read by the act() eval'd here
    out=$(WAIT_S=300; eval "$(sed -n '/^act() {/,/^}/p' "$H")"; act phys.check "Do a step." 900; act phys.check.default "Do another step.")
    n=$(printf '%s\n' "$out" | wc -l | tr -d ' ')
    [ "$n" = 4 ] || fail "hwtest's act() printed $n lines for two prompts, not 4"
    # The instruction first: ">>> <text>", nothing in brackets before it.
    printf '%s\n' "$out" | sed -n '1p;3p' | grep -vE '^>>> [^[ ].*[^ ]$' >/dev/null && fail "hwtest's act() prints a prompt that doesn't lead with the instruction: $(printf '%s' "$out" | head -1)"
    # Then the wait and the step id, as given (the default wait is HWTEST_WAIT's).
    [ "$(printf '%s\n' "$out" | sed -n 2p)" = "    (waits up to 900 s for the change; phys.check)" ] &&
    [ "$(printf '%s\n' "$out" | sed -n 4p)" = "    (waits up to 300 s for the change; phys.check.default)" ] ||
        fail "hwtest's act() doesn't print '    (waits up to <n> s for the change; <id>)' after its instruction: $(printf '%s\n' "$out" | sed -n 2p)"
    # Both lines from one printf, so they go out whole and at once (goal 6).
    body=$(sed -n '/^act() {/,/^}/p' "$H")
    [ "$(printf '%s\n' "$body" | grep -oE '(^|[^a-z])printf ' | wc -l | tr -d ' ')" = 1 ] || fail "hwtest's act() prints its two lines with more than one printf"
    # Nothing else prints a '>>>' line but the one that ends the steps at the box, which waits for nothing.
    local other="^[0-9]+:#|printf '>>> %s|^[0-9]+: *echo \">>> That's all the steps at the \\\$UNIT\.\"$"
    grep -nE '>>>' "$H" | grep -vE "$other" >/dev/null && fail "hwtest prints a '>>>' line outside act(): $(grep -nE '>>>' "$H" | grep -vE "$other" | head -1)"
    # shellcheck disable=SC2016  # the $ is text matched or written, not expanded
    [ "$(grep -cE '^ *echo ">>> That'"'"'s all the steps at the \$UNIT\."$' "$H")" = 1 ] || fail "hwtest doesn't end its steps at the box with one '>>> That's all the steps at the \$UNIT.' line"
    # No up-front list and no Return gate (goal 2): the first step's own wait is the gate.
    old=$(grep -nE 'PROMPT|ack_wait|READY_FILE|HWTEST_AT_BOX|physical_plan|at_box_gate|read -r -t' "$H" | grep -vE '^[0-9]+: *#' || true)
    [ -z "$old" ] || fail "hwtest still has the old gate or prompt format: $(printf '%s\n' "$old" | head -1)"
    # The prompt ids at every call of act.
    calls=$(grep -oE '^ *act [^ ]+' "$H" | awk '{ print $2 }' || true)
    [ -n "$calls" ] || fail "hwtest calls act() nowhere"
    printf '%s\n' "$calls" | grep -vE '^[a-z0-9._-]+$' >/dev/null && fail "hwtest has an act() id that isn't a stable id: $(printf '%s\n' "$calls" | grep -vE '^[a-z0-9._-]+$' | head -1)"
    for w in $(sed -nE 's/.*HWTEST_(GATE_)?WAIT:-([0-9]+).*/\2/p' "$H") $(grep -E '^ *act ' "$H" | grep -oE '" [0-9]+( |$)' | tr -d '" '); do
        [ "$w" -ge 300 ] || fail "hwtest waits $w s for a person: under 300 s"
    done
    # Its dividers, indented two spaces so they can't be taken for validate's: `  == Step N. <name> (<time>)`,
    # numbered from 1 in order, and `  == summary (...)`. Its header names the step with the steps at the box, in
    # one line of the source (the shared body's; its times come from the device block). "box" or "mixer" is
    # tools/device.sh's UNIT, written $UNIT in the divider and the header.
    local divs steps atbox
    case "${UNIT:-}" in box | mixer) ;; *) fail "tools/device.sh sets no UNIT of box or mixer: '${UNIT:-}'" ;; esac
    divs=$(grep -nE '^ *echo " *==' "$H" || true)
    [ -n "$divs" ] || fail "hwtest prints no dividers"
    printf '%s\n' "$divs" | grep -vE '^[0-9]+: *echo "  == (Step [0-9]+\. [^ ].* \(\$\(date \+%H:%M:%S\)\)|summary \(.*\))"$' >/dev/null &&
        fail "hwtest has a divider that isn't '  == Step N. <name> (<time>)' or '  == summary (...)': $(printf '%s\n' "$divs" | grep -vE '^[0-9]+: *echo "  == (Step [0-9]+\. [^ ].* \(\$\(date \+%H:%M:%S\)\)|summary \(.*\))"$' | head -1)"
    steps=$(printf '%s\n' "$divs" | grep -oE '== Step [0-9]+' | grep -oE '[0-9]+$' | tr '\n' ' ')
    [ "$steps" = "$(seq 1 "$(printf '%s' "$steps" | wc -w)" | tr '\n' ' ')" ] || fail "hwtest's steps aren't numbered 1, 2, ... in order: $steps"
    # shellcheck disable=SC2016  # the $ is text matched or written, not expanded
    atbox=$(printf '%s\n' "$divs" | grep -oE '== Step [0-9]+\. steps at the \$UNIT' | grep -oE '[0-9]+' || true)
    if [ -z "$atbox" ]; then fail "hwtest has no '  == Step N. steps at the \$UNIT' divider"
    else
        [ "$(grep -cE "The steps at the \\\$UNIT come last, in step $atbox, " "$H")" = 1 ] ||
            fail "hwtest's header doesn't say in one line of its source that the steps at the $UNIT are in step $atbox"
    fi
    # The test kit's prompts (KIT_SH, where it is a script), in each language: the same two lines from its act(), each
    # language's from one printf; no '>>>' line printed elsewhere; and 300 s for a person unless a test says less.
    local K="$ROOT/$KIT_SH" lang want kits=""
    if [ -n "$KIT_SH" ]; then
        kits=" and the kit's"
        for lang in en es; do
            # shellcheck disable=SC2034  # UI_LANG: read by the act() eval'd here
            out=$(UI_LANG=$lang; eval "$(snippet "$K")"; eval "$(sed -n '/^act() {/,/^}/p' "$K")"
                  act kit.check 300 change "Do a step." "Haz un paso."; act kit.ask 300 answer "Answer." "Responde.")
            if [ $lang = en ]; then
                want=$'>>> Do a step.\n    (waits up to 300 s for the change; kit.check)\n>>> Answer.\n    (waits up to 300 s for your answer; kit.ask)'
            else
                want=$'>>> Haz un paso.\n    (espera hasta 300 s el cambio; kit.check)\n>>> Responde.\n    (espera hasta 300 s tu respuesta; kit.ask)'
            fi
            [ "$out" = "$want" ] || fail "the kit's act() in $lang doesn't print the instruction, then its wait and id: $(printf '%s\n' "$out" | head -2 | tr '\n' '|')"
        done
        [ "$(sed -n '/^act() {/,/^}/p' "$K" | grep -oE '(^|[^a-z])printf ' | wc -l | tr -d ' ')" = 2 ] || fail "the kit's act() doesn't print each language's prompt with one printf"
        # (The ui-lang snippet's wrap80 knows the mark, to carry on a prompt's text under it, and prints none.)
        if sed '/^# >>> ui-lang/,/^# <<< ui-lang/d' "$K" | grep -nE '>>>' | grep -vE "^[0-9]+:#|printf '>>> %s" >/dev/null; then fail "the kit prints a '>>>' line outside act()"; fi
        grep -qE '^WAIT_S=\$\{[A-Z0-9]+KIT_WAIT_S:-300\}' "$K" || fail "the kit's waits for a person aren't 300 s by default"
    fi
    # The latency scripts' prompts (hwtest runs them; some ask for a step at the device): only from an act() the same as
    # hwtest's, so they print the same two lines; no other '>>>' line.
    local L lat=0 hw_act
    hw_act=$(sed -n '/^act() {/,/^}/p' "$H")
    for L in "$ROOT"/tools/latency/*.sh; do
        grep -nE '>>>' "$L" | grep -vE '^[0-9]+: *#' >/dev/null || continue
        lat=$((lat + 1))
        [ "$(sed -n '/^act() {/,/^}/p' "$L")" = "$hw_act" ] || fail "${L#"$ROOT"/} prints a prompt without an act() the same as hwtest's"
        grep -nE '>>>' "$L" | grep -vE "^[0-9]+: *#|^[0-9]+: +printf '>>> %s" >/dev/null &&
            fail "${L#"$ROOT"/} prints a '>>>' line outside act(): $(grep -nE '>>>' "$L" | grep -vE "^[0-9]+: *#|^[0-9]+: +printf '>>> %s" | head -1)"
    done
    [ $lat = 0 ] || kits="${kits/ and/,} and the latency scripts'"
    if [ "$FAILS" = "$mark" ]; then pass "hwtest's$kits prompts: the instruction first, then its wait and id, from one printf in act(); $(printf '%s\n' "$calls" | wc -l | tr -d ' ') hwtest act calls with stable ids; no gate or step list; every wait 300 s or more; $(printf '%s\n' "$steps" | wc -w | tr -d ' ') indented steps, the steps at the $UNIT in step $atbox, named in one header line"; fi
}
check_hwtest_prompts
check_lifecycle_prompts

# 11, continued. The record names: every name hwtest records under is in tools/hwtest-tests.txt, the list the four
# drivers share. hwtest_record_names <hwtest> prints each name it records under, one a line: the literal ones, and
# the values of the variables it records under ($t, from its SKIP loops' lists and PHYSICAL_TESTS; $name, from its
# assignments). A record under any other variable prints "?<variable>", which no list holds. left_undone records under
# the name it is given, so its calls count as records, and its own line ($1) doesn't.
hwtest_record_names() {
    local h=$1
    # The literal names, and the variables.
    grep -v '^left_undone() {' "$h" | grep -oE '(^|[^[:alnum:]_])(record (PASS|FAIL|SKIP)|left_undone) "[^"]*"' | sed -E 's/.*(record (PASS|FAIL|SKIP)|left_undone) "//; s/"$//' |
        while IFS= read -r n; do
            # shellcheck disable=SC2016  # the names as hwtest writes them: $t and $name are text
            case "$n" in
                '$t'|'$name') ;;
                *'$'*) printf '?%s\n' "$n" ;;
                *) printf '%s\n' "$n" ;;
            esac
        done
    # $t: the quoted strings of every `for t in "..."` list and of PHYSICAL_TESTS.
    { grep -E '^ *for t in "[^$]' "$h" | sed -E 's/^ *for t in //; s/; *do.*$//'
      grep -E 'PHYSICAL_TESTS\+?=\(' "$h" | sed -E 's/.*PHYSICAL_TESTS\+?=\(//; s/\).*$//'; } | grep -oE '"[^"$]+"' | tr -d '"'
    # $name: its assignments.
    sed -nE 's/^ *name="([^"$]+)" *$/\1/p' "$h"
}
check_hwtest_record_names() {
    local mark=$FAILS L="$ROOT/tools/hwtest-tests.txt" H="$ROOT/tools/hwtest.sh" caps names dup bad n
    [ -f "$L" ] || { fail "tools/hwtest-tests.txt is missing"; return; }
    # The list: each line a name and one capability its header defines, no name twice.
    caps=$(sed -nE 's/^#   ([a-z][a-z-]*)  +[^ ].*/\1/p' "$L")
    names=$(grep -vE '^(#|$)' "$L" | sed -E 's/ [^ ]+$//')
    bad=$(grep -vE '^(#|$)' "$L" | awk '{ print $NF }' | grep -vxF -f <(printf '%s\n' "$caps") || true)
    [ -z "$bad" ] || fail "tools/hwtest-tests.txt gives a capability its header doesn't define: $(printf '%s\n' "$bad" | sort -u | tr '\n' ' ')"
    dup=$(printf '%s\n' "$names" | sort | uniq -d)
    [ -z "$dup" ] || fail "tools/hwtest-tests.txt lists a name twice: $(printf '%s\n' "$dup" | head -1)"
    # hwtest's names, each in the list.
    bad=$(hwtest_record_names "$H" | sort -u | grep -vxF -f <(printf '%s\n' "$names") || true)
    [ -z "$bad" ] || fail "hwtest records a name tools/hwtest-tests.txt doesn't list: $(printf '%s\n' "$bad" | tr '\n' '|' | sed 's/|$//')"
    n=$(hwtest_record_names "$H" | sort -u | wc -l | tr -d ' ')
    # A stand-in: a literal, a looped and an assigned name that aren't listed must each be found.
    # shellcheck disable=SC2016  # the stand-in hwtest's own lines, not expanded
    printf '%s\n' 'record PASS "status"' 'record FAIL "a stand-in name"' 'for t in "status" "a looped stand-in"; do' \
        '    record SKIP "$t" "x"' 'done' '    name="an assigned stand-in"' 'record PASS "$name"' 'record PASS "$other"' 'left_undone "an undone stand-in" "x"' > "$WORK/hwtest-standin.sh"
    bad=$(hwtest_record_names "$WORK/hwtest-standin.sh" | sort -u | grep -vxF -f <(printf '%s\n' "$names") | tr '\n' '|')
    # shellcheck disable=SC2016  # the names found, a $ among them as text
    [ "$bad" = '?$other|a looped stand-in|a stand-in name|an assigned stand-in|an undone stand-in|' ] ||
        fail "check 11's record-name rule misses an unlisted name in a stand-in hwtest: found '$bad'"
    if [ "$FAILS" = "$mark" ]; then pass "hwtest's $n record names are all in tools/hwtest-tests.txt ($(printf '%s\n' "$names" | wc -l | tr -d ' ') shared names, each with a defined capability); a stand-in's unlisted names are found"; fi
}
check_hwtest_record_names
# Each recorder, run with stand-ins for what it writes to: `true && <it> PASS ... || <it> FAIL ...` must record
# one result, and `false && ...` one FAIL. hwtest's with no progress label open and with one.
check_recorders() {
    local mark=$FAILS out want tmp kits=""
    tmp=$(mktemp -d)
    # shellcheck disable=SC2034,SC2329,SC2015  # the names and tm() are for the record() eval'd here; A && record PASS || record FAIL is the pattern under test
    out=$(RESULTS=(); T_MARK=0; RUN_LABEL=; RUN_END=; tm() { :; }
          eval "$(sed -n '/^record() {/,/^}/p' "$ROOT/tools/hwtest.sh")"
          { true && record PASS a || record FAIL a
            RUN_LABEL=label; true && record PASS b || record FAIL b
            false && record PASS c || record FAIL c; } >/dev/null
          printf '%s\n' "${RESULTS[@]}")
    want=$'PASS|a|\nPASS|b|\nFAIL|c|'
    [ "$out" = "$want" ] || fail "hwtest's record() doesn't return 0, so 'cond && record PASS || record FAIL' records twice: $(printf '%s' "$out" | tr '\n' ' ')"
    if [ -n "$KIT_SH" ]; then
        kits=", the kit's record()"
        # shellcheck disable=SC2034,SC2015  # the names are for the record() eval'd here; A && record PASS || record FAIL is the pattern under test
        out=$(RES=$tmp/results.txt; OUT=$tmp; T_MARK=$(date +%s); PROMPTED=0; AT_BOX_T0=; AT_BOX_T1=
              eval "$(snippet "$ROOT/$KIT_SH")"; eval "$(sed -n '/^record() {/,/^}/p' "$ROOT/$KIT_SH")"
              { true && record DONE k.a - x || record FAIL k.a - x; } >/dev/null
              cut -f1,2 "$tmp/results.txt" | tr '\t' '|')
        [ "$out" = "DONE|k.a" ] || fail "the kit's record() doesn't return 0: $(printf '%s' "$out" | tr '\n' ' ')"
    fi
    # shellcheck disable=SC2015  # A && result PASS || result FAIL is the pattern under test
    out=$(RESULTS=(); US=$'\x1f'
          eval "$(sed -n '/^result() {/,/^}/p; /^wrap() {/,/^}/p' "$ROOT/tools/validate.sh")"
          { true && result PASS v || result FAIL v; } >/dev/null
          printf '%s\n' "${RESULTS[@]}" | tr "$US" '|')
    [ "$out" = "PASS|v|" ] || fail "validate's result() doesn't return 0: $(printf '%s' "$out" | tr '\n' ' ')"
    # validate's summary, from hwtest-results.txt's lines: a detail with a "|" in it, failed and skipped; and a step's
    # detail longer than a line, wrapped onto an indented line, not cut.
    printf '%s\n' "FAIL|check while unplugged|./flash --check | grep 'not found': exit 1|debug build, 48000 Hz" \
        "SKIP|a skipped test|a | b|debug build, 48000 Hz" > "$tmp/hwtest-results.txt"
    # shellcheck disable=SC2034,SC2016  # the names are for validate's summary code eval'd here; the sed range is text
    out=$(RUN=$tmp; US=$'\x1f'; fail=1; SERATO=Serato
          RESULTS=("PASS${US}tools built${US}" "FAIL${US}a long step${US}$(printf 'word%02d ' $(seq 1 24))/Applications/_A Long Name.app")
          eval "$(sed -n '/^no_home() {/,/^}/p; /^wrap() {/,/^}/p' "$ROOT/tools/validate.sh")"
          eval "$(sed -n '/^H="\$RUN\/hwtest-results.txt"$/,/^\[ -n "\$nt" \]/p' "$ROOT/tools/validate.sh")")
    want=$'Failed:\n  a long step: word01 word02 word03 word04 word05 word06 word07 word08 word09 word10 word11 word12 word13 word14 word15\n      word16 word17 word18 word19 word20 word21 word22 word23 word24 /Applications/_A Long Name.app\n  hwtest (debug build, 48000 Hz), check while unplugged: ./flash --check | grep \'not found\': exit 1\nNot tested:\n  a skipped test: a | b'
    [ "$out" = "$want" ] || fail "validate's summary doesn't print a hwtest detail with a '|' whole, or a long detail wrapped whole: $(printf '%s' "$out" | tr '\n' '/')"
    rm -rf "$tmp"
    if [ "$FAILS" = "$mark" ]; then pass "hwtest's record()$kits and validate's result() return 0: 'cond && record PASS || record FAIL' records one result, a label open or not; validate's summary prints a hwtest detail with a '|' whole, and a long detail wrapped, not cut"; fi
}
check_recorders

# 12. The CHANGELOG: one line per entry and per sub-bullet, never hard-wrapped.
check_changelog() {
    local wrapped
    wrapped=$(grep -n '^  [^ -]' "$ROOT/CHANGELOG.md" || true)
    if [ -n "$wrapped" ]; then
        fail "CHANGELOG.md has hard-wrapped entries ($(printf '%s\n' "$wrapped" | wc -l | tr -d ' ') lines, each entry is one line): $(printf '%s\n' "$wrapped" | head -n 3 | cut -c1-60 | tr '\n' ' ')"
    else
        pass "CHANGELOG.md: every entry and sub-bullet one line ($(grep -cE '^ *- ' "$ROOT/CHANGELOG.md") of them)"
    fi
}
check_changelog

# 13. The launchers get past their screen clear with no screen to clear.
# launcher_prefix <launcher> <out>: the launcher's lines up to its one screen clear, then a marker, written to out,
# safe to run by itself whatever the launcher holds. The cut ends at the clear's own line number (head -n), whatever
# follows "clear" on it, so a bare clear can't stretch it to the end of the file. It refuses, saying why on stdout
# (status 1), if there isn't exactly one clear line, or if the cut runs anything that installs, removes or restarts
# (sudo, installer, pkgutil, rm, launchctl, killall), comments aside.
launcher_prefix() {
    local f=$1 out=$2 lines n bad
    lines=$(grep -nE '^[[:space:]]*clear([[:space:]]|$)' "$f" | cut -d: -f1)
    [ "$(printf '%s\n' "$lines" | grep -c .)" = 1 ] || { echo "it has $(printf '%s\n' "$lines" | grep -c .) screen clear lines, not one"; return 1; }
    n=$lines
    head -n "$n" "$f" > "$out"
    bad=$(grep -v '^[[:space:]]*#' "$out" | sed 's/[[:space:]]#.*//' | grep -nwE 'sudo|installer|pkgutil|rm|launchctl|killall' || true)
    [ -z "$bad" ] || { echo "its lines up to the clear would run: $(printf '%s' "$bad" | head -n 2 | tr '\n' ' ')"; return 1; }
    echo 'echo "PAST-CLEAR"' >> "$out"
}
check_launchers_clear() {
    local f name n=0 prefix why last
    LAUNCHERS_CHECKED=0
    prefix="$WORK/launcher-prefix.sh"
    for f in "$TOP"/*.command "$TOP/$ES"/*.command; do
        [ -f "$f" ] || continue
        n=$((n + 1)); name=${f#"$TOP"/}
        # Every bash it runs is macOS's own, /bin/bash, the one the checks here parse and run with.
        grep -v '^[[:space:]]*#' "$f" | grep -E '(^|[^/[:alnum:]_.-])bash([[:space:]]|$)' >/dev/null && fail "$name runs bash from PATH, not /bin/bash"
        # Its closing "Press Return" read: at the end of input (stdin closed, or run from a script) it still exits 0.
        last=$(grep -v '^[[:space:]]*$' "$f" | tail -n 1)
        case $last in (read\ *) case $last in (*'|| true') ;; (*) fail "$name: its closing read isn't followed by || true, so it exits 1 at the end of input" ;; esac ;; esac
        grep -qE '^[[:space:]]*clear([[:space:]]|$)' "$f" || continue   # no screen clear (the SL 2's and SL 3's firmware launchers): nothing to stop on
        LAUNCHERS_CHECKED=$((LAUNCHERS_CHECKED + 1))
        if [ "$(grep -cE '^[[:space:]]*clear([[:space:]]|$)' "$f")" != 1 ] || ! grep -qE '^[[:space:]]*clear 2>/dev/null \|\| true([[:space:]]|$)' "$f"; then
            fail "$name: its screen clear isn't the one line \`clear 2>/dev/null || true\`"
            continue
        fi
        # Its lines up to the clear, then a marker: nothing after the clear runs, and nothing is run if the cut would
        # do anything.
        why=$(launcher_prefix "$f" "$prefix") || { fail "$name: not run: $why"; continue; }
        [ "$(TERM=dumb /bin/bash "$prefix" 2>/dev/null </dev/null | tail -n 1)" = PAST-CLEAR ] || fail "$name stops at its screen clear with TERM=dumb"
        [ "$(env -u TERM /bin/bash "$prefix" 2>/dev/null </dev/null | tail -n 1)" = PAST-CLEAR ] || fail "$name stops at its screen clear with no TERM"
    done
    [ "$n" -gt 0 ] || fail "no .command in the zip's $ZIP_TOP folder"
}
# The cut on stand-ins, never run: a bare clear ends it at the clear (what follows isn't in it), two clears and a
# sudo before the clear are refused.
check_launcher_prefix_cut() {
    local d="$WORK/prefix-test" why
    mkdir -p "$d"
    printf '#!/bin/bash\nset -e\nclear\necho "RAN-PAST-CLEAR"\n' > "$d/bare.command"
    printf '#!/bin/bash\nclear\necho x\nclear 2>/dev/null || true\n' > "$d/two.command"
    printf '#!/bin/bash\n# sudo in a comment is fine\nsudo -n true\nclear 2>/dev/null || true\n' > "$d/sudo.command"
    if launcher_prefix "$d/bare.command" "$d/out" >/dev/null && ! grep -q RAN-PAST-CLEAR "$d/out" && [ "$(grep -c . "$d/out")" = 4 ]; then :; else
        fail "check 13's cut: a bare clear doesn't end it at the clear"; fi
    why=$(launcher_prefix "$d/two.command" "$d/out") && fail "check 13's cut: two screen clears aren't refused"
    why=$(launcher_prefix "$d/sudo.command" "$d/out") && fail "check 13's cut: a sudo before the clear isn't refused"
    case $why in *sudo*) ;; *) fail "check 13's cut: the refusal of a sudo before the clear doesn't name it ($why)" ;; esac
}
mark=$FAILS
check_launcher_prefix_cut
check_launchers_clear
[ "$FAILS" = "$mark" ] && pass "the $LAUNCHERS_CHECKED launchers with a screen clear get past it with TERM=dumb and with no TERM (the cut ends at the clear, and refuses anything that would act); every closing read exits 0 at the end of input, and every bash they run is /bin/bash"

# 14. The zip's layout, exactly, and the Español/ commands: each only sets the language and runs its English twin.
check_layout() {
    local mark=$FAILS want got es en d out t
    want=$( {
        printf '%s\n' Diagnostic-Capture.command README.md "$PKG_FILE"
        for es in "${ES_COMMANDS[@]}"; do printf '%s\n' "${es#*:}.command" "$ES/${es%%:*}.command"; done
        printf '%s\n' "${ZIP_FILES[@]}"
        for t in ${ZIP_TREES[@]+"${ZIP_TREES[@]}"}; do (cd "$ROOT" && git ls-files "$t"); done
    } | sed "s#^#$ZIP_TOP/#" | LC_ALL=C sort)
    got=$(zipinfo -1 "$ZIP" 2>/dev/null | grep -v '/$' | LC_ALL=C sort)
    [ "$got" = "$want" ] || fail "the zip's files aren't the layout (- expected, + in the zip): $(diff <(printf '%s\n' "$want") <(printf '%s\n' "$got") | grep '^[<>]' | sed 's/^</-/; s/^>/+/' | head -n 8 | tr '\n' ' ')"
    # Each wrapper: three lines, executable; run from a folder with a space in its path, beside a stand-in twin.
    d="$WORK/wrap test/$ZIP_TOP"
    mkdir -p "$d/$ES"
    for es in "${ES_COMMANDS[@]}"; do
        en=${es#*:}; es=${es%%:*}
        f="$TOP/$ES/$es.command"
        [ -f "$f" ] || continue
        [ -x "$f" ] || fail "$ES/$es.command isn't executable"
        [ "$(sed -n 1p "$f")" = '#!/bin/bash' ] && [ "$(wc -l < "$f" | tr -d ' ')" = 3 ] && sed -n 2p "$f" | grep '^# ' >/dev/null \
            && [ "$(sed -n 3p "$f")" = "UI_LANG=es exec /bin/bash \"\$(cd \"\$(dirname \"\$0\")/..\" && pwd)/$en.command\"" ] \
            || fail "$ES/$es.command isn't its shebang, one comment and UI_LANG=es exec /bin/bash on ../$en.command"
        cp "$f" "$d/$ES/"
        # shellcheck disable=SC2016  # the stand-in command's own line, not expanded
        printf '#!/bin/bash\necho "ran $0 UI_LANG=$UI_LANG"\n' > "$d/$en.command"
        out=$(cd / && env -u UI_LANG /bin/bash "$d/$ES/$es.command" 2>&1 </dev/null || true)
        [ "$out" = "ran $d/$en.command UI_LANG=es" ] || fail "$ES/$es.command, run, gives '$out', not 'ran $d/$en.command UI_LANG=es'"
    done
    if [ "$FAILS" = "$mark" ]; then pass "the zip is the layout ($(printf '%s\n' "$want" | wc -l | tr -d ' ') files in $ZIP_TOP, $ES in NFC), and each $ES command only runs its English twin with UI_LANG=es"; fi
}
if [ -f "$ZIP" ]; then check_layout; fi

# 15. The shared phrases: no tracked file holds a retired phrase (docs/PHRASES.md, its "retired:" list).
# PHRASES_WRAPPED: an awk program printing file:line for each retired phrase (the file PF, one a line) that
# starts on a line and ends on the next. The next line's indent and comment marker (#, //, *, <!--, >) are
# dropped and the two joined with a space, case ignored; a phrase whole on either line is left to grep.
# shellcheck disable=SC2016  # an awk program: its $ are awk's
PHRASES_WRAPPED='BEGIN { while ((getline l < PF) > 0) p[++n] = tolower(l) }
    FNR == 1 { prev = "" }
    { cur = tolower($0); sub(/^[ \t]*(#+|\/\/+|\*|<!--|>)?[ \t]*/, "", cur)
      if (prev != "" && cur != "") { j = prev " " cur
          for (i = 1; i <= n; i++) if (index(j, p[i]) && !index(prev, p[i]) && !index(cur, p[i])) print FILENAME ":" (FNR - 1) }
      prev = tolower($0); sub(/[ \t]+$/, "", prev) }'
check_phrases() {
    local list phrase hits args=() tmp out want
    if ! (cd "$ROOT" && git ls-files --error-unmatch docs/PHRASES.md >/dev/null 2>&1); then
        fail "docs/PHRASES.md isn't a file git tracks in $ROOT"; return
    fi
    # The retired list: each `- "<text>"` line after the "retired:" comment.
    list=$(sed -n '/^<!-- retired:/,$ s/^- "\(.*\)"$/\1/p' "$ROOT/docs/PHRASES.md")
    if [ -z "$list" ]; then fail "docs/PHRASES.md has no retired list (- \"<text>\" lines after its retired: comment)"; return; fi
    while IFS= read -r phrase; do args+=(-e "$phrase"); done <<< "$list"
    tmp=$(mktemp -d)
    printf '%s\n' "$list" > "$tmp/retired.txt"
    # The wrapped-phrase search, tried first on a stand-in: a phrase wrapped in a comment, in an indented
    # text, whole on a line (grep's), and two lines with none.
    printf '%s\n' 'x' '# It was a stand-in' '# PHRASE for the test, then' '    Never a stand-in phrase for the test.' 'a b' \
        '  a stand-in' '  phrase for the test' 'c' > "$tmp/stand-in.txt"
    out=$(cd "$tmp" && printf 'a stand-in phrase for the test\n' > one.txt && LC_ALL=en_US.UTF-8 awk -v PF=one.txt "$PHRASES_WRAPPED" stand-in.txt)
    want=$'stand-in.txt:2\nstand-in.txt:6'
    [ "$out" = "$want" ] || fail "check 15's wrapped-phrase search, on a stand-in, gave $(printf '%s' "$out" | tr '\n' ' '), not $(printf '%s' "$want" | tr '\n' ' ')"
    # Every tracked text file but those that quote history (UPSTREAM.md at the top or in docs/, wherever a
    # driver keeps it), searched for all of them at once.
    hits=$(cd "$ROOT" && git ls-files -z -- . ':(exclude)docs/PHRASES.md' ':(exclude)CHANGELOG.md' ':(exclude)UPSTREAM.md' \
        ':(exclude)docs/UPSTREAM.md' \
        | xargs -0 grep -HIinF "${args[@]}" -- 2>/dev/null | cut -d: -f1,2 || true)
    # The same files, text only, for a phrase wrapped onto the next line.
    hits=$(printf '%s\n' "$hits"
           cd "$ROOT" && git ls-files -z -- . ':(exclude)docs/PHRASES.md' ':(exclude)CHANGELOG.md' ':(exclude)UPSTREAM.md' \
               ':(exclude)docs/UPSTREAM.md' | xargs -0 grep -Il --null '' -- \
               | LC_ALL=en_US.UTF-8 xargs -0 awk -v PF="$tmp/retired.txt" "$PHRASES_WRAPPED" || true)
    hits=$(printf '%s\n' "$hits" | grep -v '^$' | sort -t: -k1,1 -k2,2n -u || true)
    rm -rf "$tmp"
    if [ -n "$hits" ]; then
        fail "a retired phrase (docs/PHRASES.md) at $(printf '%s\n' "$hits" | wc -l | tr -d ' ') places: $(printf '%s\n' "$hits" | tr '\n' ' ')"
    else
        pass "no tracked file holds a retired phrase ($(printf '%s\n' "$list" | wc -l | tr -d ' ') in docs/PHRASES.md)"
    fi
}
check_phrases

# 16. The shared files: tools/shared.txt's md5s, and the names each device block sets.
# shared_md5 <whole|body|ui-lang|marked> <file>: the md5 the manifest gives for that kind of line, or why there's none.
shared_md5() {
    local a b
    case $1 in
        whole) md5 -q "$2" ;;
        body)
            # Outside the device block: the file with the lines from its first `# =====` rule to its second removed.
            a=$(grep -n '^# =====' "$2" | sed -n 1p | cut -d: -f1 || true)
            b=$(grep -n '^# =====' "$2" | sed -n 2p | cut -d: -f1 || true)
            [ -n "$b" ] || { echo "no device block (two \`# =====\` rules)"; return 1; }
            sed "${a},${b}d" "$2" | md5 -q ;;
        ui-lang)
            grep -q '^# >>> ui-lang' "$2" || { echo "no ui-lang snippet"; return 1; }
            sed -n '/^# >>> ui-lang/,/^# <<< ui-lang/p' "$2" | md5 -q ;;
        marked)
            # A doc or plist shared but for its marked lines: each line that ends in `<!-- per-device: ... -->`, and each block from a
            # line with `<!-- per-device { -->` to one with `<!-- } -->`, left out. Blocks must close, and not nest.
            a=$(awk '/<!-- per-device \{ -->/ { if (o) { print NR ": a block opened inside another"; exit } o = NR }
                     /<!-- \} -->/ { if (!o) { print NR ": a block closed that wasn'"'"'t open"; exit } o = 0 }
                     END { if (o) print o ": a block not closed" }' "$2")
            [ -z "$a" ] || { echo "per-device markers: line $a"; return 1; }
            sed -e '/<!-- per-device { -->/,/<!-- } -->/d' -e '/<!-- per-device: .*-->[[:space:]]*$/d' "$2" | md5 -q ;;
        *) echo "an unknown kind, $1"; return 1 ;;
    esac
}
# for_us <drivers>: whether a line's driver list (all, or slugs with commas) includes this driver.
for_us() { case ",$1," in ,all, | *",$SLUG,"*) return 0 ;; *) return 1 ;; esac; }
# shared_mode: strict or contributor: STRICT (1 or 0) if it's set, else git's rane.maintainer, which every worktree
# of a clone has, and every clone on the Mac if it's set with --global.
shared_mode() {
    case ${STRICT:-} in
        1) echo strict ;;
        0) echo contributor ;;
        '') if [ "$(git -C "$ROOT" config --get --bool rane.maintainer 2>/dev/null || true)" = true ]; then echo strict; else echo contributor; fi ;;
        *) echo "STRICT is '$STRICT', not 1 or 0"; return 1 ;;
    esac
}
# DEVICE_LINE: a line tools/device.sh may have: blank, a comment, or NAME=value with nothing after it but a comment.
# A value is bare or in double quotes, of plain characters and $NAMEs: no $( or backquote, and no ; & | < > outside
# quotes.
DEVICE_LINE='^([[:space:]]*(#.*)?|[A-Z][A-Z0-9_]*=("([^"`$\]|\\\\|\$[A-Z][A-Z0-9_]*)*"|([A-Za-z0-9_./:,+-]|\$[A-Z][A-Z0-9_]*)*)([[:space:]]+#.*)?)$'
# check_device_sh <file> <its name>: the assignments-only rule; every value also set with nothing but the names above it.
check_device_sh() {
    local bad
    bad=$(grep -nvE "$DEVICE_LINE" "$1" | head -n 3 || true)
    if [ -n "$bad" ]; then fail "$2 may hold only comments and NAME=value lines, and has: $bad"; return; fi
    bad=$(env -i /bin/bash -uc '. "$1"' _ "$1" 2>&1) || fail "$2 uses a name it hasn't set yet: ${bad##*: line }"
}
# sets_device_name <file> <names, joined with |>: the lines, with their numbers, that assign one of the names.
sets_device_name() { grep -nE "(^|[[:space:];{(&|])($2)\+?=" "$1" | grep -vE '^[0-9]+:[[:space:]]*#' || true; }
check_shared() {
    local m=$ROOT/tools/shared.txt d=$ROOT/tools/device.sh t=$ROOT/tools/facts.sh mark=$FAILS nf=0 nk=0 path kind sum who names f got key blk mode changed="" facts="" table=""
    if ! mode=$(shared_mode); then fail "check 16: $mode"; return; fi
    [ -f "$m" ] || { fail "no tools/shared.txt"; return; }
    if [ -f "$d" ]; then check_device_sh "$d" tools/device.sh; facts=$(sed -nE 's/^([A-Z][A-Z0-9_]*)=.*/\1/p' "$d" | paste -sd '|' -); fi
    # facts.sh's names: set nowhere else, device.sh included.
    if [ -f "$t" ]; then
        check_device_sh "$t" tools/facts.sh; table=$(sed -nE 's/^([A-Z][A-Z0-9_]*)=.*/\1/p' "$t" | paste -sd '|' -)
        got=$(sets_device_name "$d" "$table" | head -n 3)
        [ -z "$got" ] || fail "tools/device.sh sets a name that tools/facts.sh sets: $got"
        facts="$facts${facts:+|}$table"
    else
        fail "no tools/facts.sh (make facts)"
    fi
    # Each file line: <path> <kind> <md5> <drivers>, BOX in a path standing for the driver's slug.
    while read -r path kind sum who; do
        case $path in '' | '#'* | keys) continue ;; esac
        # A line that isn't an entry fails, rather than being skipped as one for another driver.
        case $kind in whole | body | ui-lang | marked) ;; *) kind="" ;; esac
        if [ -z "$kind" ] || ! [[ $sum =~ ^[0-9a-f]{32}$ ]] || [ -z "$who" ]; then
            fail "tools/shared.txt: a line that is neither a comment nor an entry (<path> <kind> <md5> <drivers>): $path"; continue
        fi
        for_us "$who" || continue
        f=$ROOT/${path//BOX/$SLUG}
        if [ ! -f "$f" ]; then fail "tools/shared.txt lists ${path//BOX/$SLUG}, which isn't here"; continue; fi
        nf=$((nf + 1))
        case $kind:$path in
            whole:*.sh | body:*.sh | whole:*.command | body:*.command)
                if [ -n "$facts" ] && [ "$f" != "$d" ]; then
                    got=$(sets_device_name "$f" "$facts" | head -n 3)
                    [ -z "$got" ] || fail "${path//BOX/$SLUG} sets a name that tools/device.sh or tools/facts.sh sets: $got"
                fi ;;
        esac
        if ! got=$(shared_md5 "$kind" "$f"); then fail "tools/shared.txt: ${path//BOX/$SLUG}: $got"; continue; fi
        [ "$got" = "$sum" ] && continue
        if [ "$mode" = strict ]; then
            fail "tools/shared.txt: ${path//BOX/$SLUG} ($kind) is $got, not $sum (strict: docs/MAINTAINING.md, \"Change a shared file\")"
        else
            changed="$changed${changed:+, }${path//BOX/$SLUG}"
        fi
    done < "$m"
    # Each keys line: keys <path> <drivers> <name>...: the names its device block sets, as NAME= (first on its line,
    # indented or not, or after a `;`) or as a function, name() {.
    while read -r key path who names; do
        [ "$key" = keys ] || continue
        for_us "$who" || continue
        f=$ROOT/${path//BOX/$SLUG}
        [ -f "$f" ] || { fail "tools/shared.txt's keys: ${path//BOX/$SLUG} isn't here"; continue; }
        blk=$(awk '/^# =====/ { n++; next } n == 1' "$f")
        for key in $names; do
            nk=$((nk + 1))
            case $key in
                *'()') grep -qE "^${key%()}\(\) *\{" <<< "$blk" ;;
                *) grep -qE "(^|;)[[:space:]]*$key=" <<< "$blk" ;;
            esac || fail "${path//BOX/$SLUG}'s device block doesn't set $key (tools/shared.txt's keys)"
        done
    done < "$m"
    # Stand-ins for the marked kind: two docs that differ only in their marked lines and blocks have one md5, one that
    # differs elsewhere another, and a block left open is refused.
    local sa sb sc
    printf '%s\n' 'Shared.' 'For the SL 2. <!-- per-device: the box -->' '<!-- per-device { -->' 'gh repo fork a/b' '<!-- } -->' 'Shared too.' > "$WORK/marked-a"
    printf '%s\n' 'Shared.' 'For the Sixty. <!-- per-device: the box -->' '<!-- per-device { -->' 'gh repo fork c/d' 'and more' '<!-- } -->' 'Shared too.' > "$WORK/marked-b"
    printf '%s\n' 'Shared, but other.' '<!-- per-device { -->' 'gh repo fork a/b' '<!-- } -->' 'Shared too.' > "$WORK/marked-c"
    sa=$(shared_md5 marked "$WORK/marked-a"); sb=$(shared_md5 marked "$WORK/marked-b"); sc=$(shared_md5 marked "$WORK/marked-c")
    printf '%s\n' 'Shared.' '<!-- per-device { -->' 'never closed' > "$WORK/marked-d"
    if ! { [ "$sa" = "$sb" ] && [ "$sa" != "$sc" ] && ! shared_md5 marked "$WORK/marked-d" >/dev/null; }; then
        fail "check 16's marked kind gets its stand-ins wrong: $sa, $sb, $sc"
    fi
    # The sections a hardware run can be narrowed to: docs/TEST-DESIGN.md has the list as tools/sections.sh prints it.
    cmp -s <(bash "$ROOT/tools/sections.sh") <(sed -n '/^<!-- sections -->$/,/^<!-- \/sections -->$/p' "$ROOT/docs/TEST-DESIGN.md" | sed '1d;$d') ||
        fail "docs/TEST-DESIGN.md's table of sections isn't what tools/sections.sh prints"
    if [ -n "$changed" ]; then
        echo "NOTE: other Rane drivers use these files too, and they aren't as tools/shared.txt lists them: $changed."
        echo "      If you changed them, say so in your pull request: the maintainers carry the change to the other"
        echo "      drivers. There's nothing more to do, here or in any other repository."
    fi
    if [ "$FAILS" = "$mark" ]; then pass "the shared files ($mode): $nf checked$([ -n "$changed" ] && echo ", some changed (the NOTE above)" || echo ", all as tools/shared.txt gives them"), and $nk device-block keys set; tools/device.sh only assigns, and no shared script sets its names; the marked kind's stand-ins right"; fi
}
check_shared

# 17. No tracked file cites a source or doc file by line number.
# LINE_CITE_RE: a file name with a source or doc extension (or Makefile) then :N or #LN; the name then ", line N";
# "line(s) N of/in" then the name; or "(:N)". Case ignored.
LINE_CITE_EXT='(m|mm|h|c|cc|cpp|swift|s|sh|command|py|md|txt|strings|plist|html|json|ya?ml|mk)'
LINE_CITE_NAME="([A-Za-z0-9_][A-Za-z0-9_./-]*\.$LINE_CITE_EXT|Makefile)"
LINE_CITE_RE="$LINE_CITE_NAME(:[0-9]+|#L[0-9]+)|${LINE_CITE_NAME}[\`\"')]*,? lines? [0-9]|lines? [0-9]+((-|–)[0-9]+)? (of|in) [\`\"]*$LINE_CITE_NAME|\(:[0-9]+\)"
# LINE_CITE_ALLOW: <path> <text>, one a line: a line of that file holding that text is test data, not a citation.
LINE_CITE_ALLOW='tools/check-package.sh (stand-in)
tools/check-package.sh stand-in.txt:'
# line_cites <file>...: each line citing a file by line number, as path:line:text.
line_cites() { LC_ALL=en_US.UTF-8 grep -HInEi "$LINE_CITE_RE" "$@" 2>/dev/null || true; }
check_line_cites() {
    local tmp got want raw hits mark=$FAILS
    # The stand-in: each F line must be found, and no N line.
    tmp=$(mktemp -d)
    cat > "$tmp/stand-in.txt" <<'EOF'
F see plugin/Device.m:687 (stand-in)
F (`docs/AUDIO-ENGINE.md:1055-1056`) (stand-in)
F https://github.com/o/r/blob/main/tools/hwtest.sh#L45 (stand-in)
F in `tools/panel.m`, line 121 (stand-in)
F lines 4–6 of `docs/COMMANDS.md` (stand-in)
F Makefile:2 and `usb_open_hid()` (:1951) (stand-in)
N `plugin/Device.m`, `usb_open_hid()`, "g_bootstrap_open" (stand-in)
N `docs/AUDIO-ENGINE.md`, entry 82; frames 5–14 (stand-in)
N firmware 1.10 `0x2EE`; `04b4:8613`; 10:00:05.000; port 8080:80 (stand-in)
N lines 2, 3 and 9 must be found; a line 10 of its kit; the line count 3 of 4 (stand-in)
EOF
    got=$(line_cites "$tmp/stand-in.txt" | cut -d: -f2 | tr '\n' ' ')
    want=$(grep -n '^F ' "$tmp/stand-in.txt" | cut -d: -f1 | tr '\n' ' ')
    rm -rf "$tmp"
    [ "$got" = "$want" ] || fail "check 17's line-number search finds lines '$got' of its stand-in, not '$want'"
    # Every tracked text file, but those that quote history (grep finding none is no error).
    raw=$(cd "$ROOT" && git ls-files -z -- . ':(exclude)UPSTREAM.md' ':(exclude)docs/UPSTREAM.md' | xargs -0 grep -Il --null '' -- |
        xargs -0 grep -HInEi "$LINE_CITE_RE" -- 2>/dev/null || true)
    # Less the allowed test data. The list goes through the environment: awk -v refuses a value with a newline.
    if ! hits=$(printf '%s\n' "$raw" | LINE_CITE_ALLOW="$LINE_CITE_ALLOW" awk 'BEGIN { n = split(ENVIRON["LINE_CITE_ALLOW"], a, "\n")
                for (i = 1; i <= n; i++) { p[i] = substr(a[i], 1, index(a[i], " ") - 1); t[i] = substr(a[i], index(a[i], " ") + 1) } }
            $0 == "" { next } { f = $0; sub(/:.*/, "", f); for (i = 1; i <= n; i++) if (f == p[i] && index($0, t[i])) next; print }' |
            cut -d: -f1,2); then
        fail "check 17's allowlist filter failed"; return
    fi
    # The search must have found the stand-in's own lines here, for the allowlist to take out: a search that
    # finds nothing would pass every file.
    printf '%s\n' "$raw" | grep -F '(stand-in)' >/dev/null || fail "check 17's search didn't find its own stand-in lines in tools/check-package.sh"
    [ -z "$hits" ] || fail "a file cited by line number at $(printf '%s\n' "$hits" | wc -l | tr -d ' ') places (cite a heading, entry, function, key or quoted string instead): $(printf '%s\n' "$hits" | tr '\n' ' ')"
    if [ "$FAILS" = "$mark" ]; then pass "no tracked file cites a file by line number; a stand-in's $(printf '%s' "$want" | wc -w | tr -d ' ') are found"; fi
}
check_line_cites

# 17, the markers: each one cited after its file is in that file.
# dead_markers <folder> <file>...: each marker that isn't in the file it's cited from, as path:line:file, "marker";
# then the number of markers read. Python, as a citation may wrap onto the next line, comment sign included.
dead_markers() {
    /usr/bin/python3 -I - "$@" <<'EOF'
import os, re, sys
root, files = sys.argv[1], sys.argv[2:]
# A file, then its markers in turn: "a heading", "a phrase under it", `a_function()`. WRAP is what is between two, or
# a new line. A name in code marks counts only after a comma: "`file.h`'s `old_name()`" tells of the code's history.
WRAP = r"(?:[ ]|[ ]?\n\s*(?://|\*|\#|>)?[ ]*)\(?"
MARKER = r"""(?:"[^"$]{4,160}"|`[A-Za-z_]\w{3,}(?:\(\))?`)"""
CITE = re.compile(r"`?((?:[\w.-]+/)*[\w.-]+\.(?:md|m|h|c|swift|sh|py))`?((?:(?:'s)?,?" + WRAP + '(?=")' + MARKER +
                  "|," + WRAP + MARKER + ")+)")
def text(f):
    with open(os.path.join(root, f), encoding="utf-8", errors="replace") as h: return h.read()
def flat(t):  # one line, without comment signs at line starts, code marks and bold; case ignored
    return re.sub(r"[\s`*]+", " ", re.sub(r"\n\s*(//|\*|#(?!#)|>)?\s*", " ", t)).strip().lower()
named, flats, read = {}, {}, 0
for f in files: named.setdefault(os.path.basename(f), []).append(f)
for f in files:
    if os.path.basename(f) in ("CHANGELOG.md", "UPSTREAM.md"): continue
    t = text(f)
    for m in CITE.finditer(t):
        cited, chain = m.groups()
        # A name with no folder is the file at the top, or else any file of that name.
        there = [cited] if cited in files else named.get(cited, [])
        if not there: continue
        for c in there: flats.setdefault(c, flat(text(c)))
        for marker in re.findall(MARKER, chain):
            read += 1
            if not any(flat(marker.strip('"`').rstrip(".,()")) in flats[c] for c in there):
                print("%s:%d:%s, %s" % (f, t.count("\n", 0, m.start()) + 1, cited, " ".join(marker.split())))
print(read)
EOF
}
check_markers() {
    local tmp got want out n hits f files=() mark=$FAILS
    # The stand-in: each citation on an F line must be found, and none on an N line.
    tmp=$(mktemp -d)
    cat > "$tmp/cited-stand-in.md" <<'EOF'
# The first heading
Text with `code` in it, and a_name(void).
## A heading that wraps
EOF
    cat > "$tmp/stand-in.txt" <<'EOF'
F `cited-stand-in.md`, "A heading since renamed"
F // cited-stand-in.md's "The second
  // heading"
F | `cited-stand-in.md`, "The first heading", "a phrase since gone" |
F `cited-stand-in.md`, `old_name()`, "The first heading"
F # as `cited-stand-in.md`,
  # "Another heading gone"
N `cited-stand-in.md`, "The first heading"; cited-stand-in.md ("text with code in it")
N # `cited-stand-in.md`, "A heading
  # that wraps", `a_name()`; cited-stand-in.md's `old_name()`
N cp cited-stand-in.md "$OUT/a-folder"; `docs/another-drivers.md`, "A heading not here"
EOF
    if ! out=$(dead_markers "$tmp" stand-in.txt cited-stand-in.md); then fail "check 17's marker search didn't run"; rm -rf "$tmp"; return; fi
    got=$(sed '$d' <<< "$out" | cut -d: -f2 | tr '\n' ' ')
    want=$(grep -n '^F ' "$tmp/stand-in.txt" | cut -d: -f1 | tr '\n' ' ')
    rm -rf "$tmp"
    [ "$got" = "$want" ] || fail "check 17's marker search finds lines '$got' of its stand-in, not '$want'"
    # Every tracked text file.
    while IFS= read -r -d '' f; do files+=("$f"); done < <(cd "$ROOT" && git ls-files -z | xargs -0 grep -Il --null '' --)
    if ! out=$(dead_markers "$ROOT" "${files[@]}"); then fail "check 17's marker search didn't run"; return; fi
    n=$(tail -n 1 <<< "$out"); hits=$(sed '$d' <<< "$out")
    [ "$n" -gt 0 ] || fail "check 17's marker search read no marker"
    [ -z "$hits" ] || fail "$(wc -l <<< "$hits" | tr -d ' ') markers cited aren't in the file named (renamed or gone? cite what is there now): $(tr '\n' ' ' <<< "$hits")"
    if [ "$FAILS" = "$mark" ]; then pass "each marker cited after a file is found in it, $n of them; a stand-in's $(wc -w <<< "$want" | tr -d ' ') that aren't there are found"; fi
}
check_markers

# 18. No evidence tag in the text owners read.
# EVIDENCE_TAG_RE: a tag, alone or with a note after a colon or semicolon ("[read: the code]"). Case ignored.
EVIDENCE_TAG_RE='\[(read|inferred|measured|reported|estimate|untested|unknown|evidence)[]:;,]'
# user_text: the files owners read, as tracked paths, one a line.
user_text() {
    (cd "$ROOT" && git ls-files -- README.md 'Installer/*.html' 'Installer/*.command' '.github/ISSUE_TEMPLATE/*')
}
# panel_strings <swift file>...: each string literal on a line that isn't a comment, as path:line:literal.
panel_strings() {
    awk '{ l = $0; sub(/^[ \t]+/, "", l); if (l ~ /^\/\//) next
           while (match(l, /"([^"\\]|\\.)*"/)) { print FILENAME ":" FNR ":" substr(l, RSTART, RLENGTH); l = substr(l, RSTART + RLENGTH) } }' "$@"
}
check_evidence_tags() {
    local tmp got want files hits mark=$FAILS
    # The stand-in: each F line must be found, and no N line; and in a panel, only a literal outside a comment.
    tmp=$(mktemp -d)
    cat > "$tmp/stand-in.txt" <<'TAGS'
F Latency about 9 ms [measured].
F It works on 1.10 too [inferred: the firmware].
F Few have one [reported; #12]
N if [ -n "$x" ]; then read -r a; fi
N [Open Anyway] and the [Read Me] file; [Measured times] as a heading
TAGS
    printf '%s\n' '        Text("Lost input [measured]")   // F' '        // a comment [read]' \
        '        let x = 1   // [inferred] a trailing comment' > "$tmp/StandinControlPanel.swift"
    got=$(LC_ALL=en_US.UTF-8 grep -nEi "$EVIDENCE_TAG_RE" "$tmp/stand-in.txt" | cut -d: -f1 | tr '\n' ' ')
    want=$(grep -n '^F ' "$tmp/stand-in.txt" | cut -d: -f1 | tr '\n' ' ')
    [ "$got" = "$want" ] || fail "check 18's tag search finds lines '$got' of its stand-in, not '$want'"
    got=$(panel_strings "$tmp/StandinControlPanel.swift" | LC_ALL=en_US.UTF-8 grep -Ei "$EVIDENCE_TAG_RE" | cut -d: -f2 | tr '\n' ' ')
    [ "$got" = "1 " ] || fail "check 18's panel strings find the tag on lines '$got' of its stand-in, not '1 '"
    rm -rf "$tmp"
    # The owners' files, and the Control Panel's literals (grep finding none is no error).
    files=$(user_text) || { fail "check 18 can't list the user text with git"; return; }
    [ -n "$files" ] || { fail "check 18 found no user text to check"; return; }
    hits=$( (cd "$ROOT" && { printf '%s\n' "$files" | tr '\n' '\0' | xargs -0 grep -HInEi "$EVIDENCE_TAG_RE" -- 2>/dev/null || true
             panel_strings tools/controlpanel/*Panel.swift | LC_ALL=en_US.UTF-8 grep -Ei "$EVIDENCE_TAG_RE" || true; }) | cut -d: -f1,2)
    [ -z "$hits" ] || fail "an evidence tag in the text owners read, at $(printf '%s\n' "$hits" | wc -l | tr -d ' ') places (state it plainly; tags go in the developer docs): $(printf '%s\n' "$hits" | tr '\n' ' ')"
    if [ "$FAILS" = "$mark" ]; then pass "no evidence tag in the $(printf '%s\n' "$files" | wc -l | tr -d ' ') files owners read or the Control Panel's strings; a stand-in's $(printf '%s' "$want" | wc -w | tr -d ' ') are found"; fi
}
check_evidence_tags

# 19. The shared engine files name no box.
# BOX_NAME_RE: a box's name or prefix, as code or text.
BOX_NAME_RE='(SL ?[234]|Sl3|SIXTY|[Ss]ixty|sl[234])'
check_engine_neutral() {
    local tmp got want files hits mark=$FAILS
    # The stand-in: each F line must be found, and no N line.
    tmp=$(mktemp -d)
    cat > "$tmp/stand-in.inc.m" <<'NAMES'
F #if SL2_DEBUG
F     AudioObjectPropertyAddress a = { kSL4PropHIDCommand };
F /* as the Sixty sizes it */
F     case 'sl3h':
F /* the SL 2 sends note 0x00 */
F #ifdef SIXTY_DEBUG
N #if ENGINE_DEBUG
N /* plugin/<BOX>Device.m includes it */
N static int g_dp_slots;   /* slot count; DP_SLOTS */
NAMES
    got=$(grep -nE "$BOX_NAME_RE" "$tmp/stand-in.inc.m" | cut -d: -f1 | tr '\n' ' ')
    want=$(grep -n '^F ' "$tmp/stand-in.inc.m" | cut -d: -f1 | tr '\n' ' ')
    [ "$got" = "$want" ] || fail "check 19's box-name search finds lines '$got' of its stand-in, not '$want'"
    rm -rf "$tmp"
    # Every engine file, committed or not yet, so a new one is checked before its commit (grep finding none is no error).
    files=$(cd "$ROOT" && git ls-files --cached --others --exclude-standard -- 'plugin/engine/*.inc.m' 'plugin/engine/*.h')
    [ -n "$files" ] || { pass "no shared engine file yet"; return; }
    hits=$( (cd "$ROOT" && printf '%s\n' "$files" | tr '\n' '\0' | xargs -0 grep -HnE "$BOX_NAME_RE" -- 2>/dev/null || true) | cut -d: -f1,2)
    [ -z "$hits" ] || fail "a shared engine file names a box, at $(printf '%s\n' "$hits" | wc -l | tr -d ' ') places (use a neutral name the driver defines): $(printf '%s\n' "$hits" | tr '\n' ' ')"
    if [ "$FAILS" = "$mark" ]; then pass "the $(printf '%s\n' "$files" | wc -l | tr -d ' ') shared engine files name no box; a stand-in's $(printf '%s' "$want" | wc -w | tr -d ' ') are found"; fi
}
check_engine_neutral

# 20. No file names the private working folder, a working session or a row of the working list.
PRIVATE_NAME_RE='SL-ALIGNMENT|sl-(unified|orchestrator)([^a-z]|$)|([Ll]edger|LEDGER) [A-Z][0-9]'
check_private_names() {
    local tmp got want hits mark=$FAILS
    # The stand-in: each F line must be found, and no N line.
    tmp=$(mktemp -d)
    cat > "$tmp/stand-in.md" <<'NAMES'
F Design: `SL-ALIGNMENT/api-events-design.md`.
F (the Api frameworks' events, SL-ALIGNMENT's design)
F as sl-unified found
F the sl-orchestrator's ruling
F took 256 with no refusal, ledger I11]
N the SL 3's alignment with the SL 2
N sl-united, sl-orchestration
N tools/sl2panel.m
N a ledger of 64 entries
NAMES
    got=$(grep -nE "$PRIVATE_NAME_RE" "$tmp/stand-in.md" | cut -d: -f1 | tr '\n' ' ')
    want=$(grep -n '^F ' "$tmp/stand-in.md" | cut -d: -f1 | tr '\n' ' ')
    [ "$got" = "$want" ] || fail "check 20's search finds lines '$got' of its stand-in, not '$want'"
    rm -rf "$tmp"
    # Every file, committed or not yet, so a new one is checked before its commit; binary files left out (grep finding none
    # is no error).
    hits=$( (cd "$ROOT" && git ls-files -z --cached --others --exclude-standard -- . ':(exclude)tools/check-package.sh' |
             xargs -0 grep -HInE "$PRIVATE_NAME_RE" -- 2>/dev/null || true) | cut -d: -f1,2)
    [ -z "$hits" ] || fail "a file names the private working folder, a working session or a row of the working list, at $(printf '%s\n' "$hits" | wc -l | tr -d ' ') places (state what it showed instead): $(printf '%s\n' "$hits" | tr '\n' ' ')"
    if [ "$FAILS" = "$mark" ]; then pass "no file names the private working folder, sessions or list; a stand-in's $(printf '%s' "$want" | wc -w | tr -d ' ') are found"; fi
}
check_private_names

# 21. The static analyzer.
check_analyze() {
    local out
    if out=$(make -s -C "$ROOT" analyze 2>&1); then pass "the static analyzer finds nothing (make analyze); a stand-in's leak is found"
    else fail "make analyze: $(printf '%s\n' "$out" | grep -E ' (error|warning):|^analyze:' | head -n 10 | tr '\n' ' ')"; fi
}
check_analyze

# 22. shellcheck.
SHELLCHECK=(shellcheck -x --source-path=SCRIPTDIR --source-path=. --source-path=tools -f gcc)
check_shellcheck() {
    local scripts=() f out tmp
    command -v shellcheck >/dev/null || { fail "shellcheck isn't installed: brew install shellcheck (https://www.shellcheck.net)"; return; }
    while IFS= read -r -d '' f; do
        case $f in *.sh) scripts+=("$f"); continue ;; esac
        head -n 1 "$ROOT/$f" 2>/dev/null | grep -E '^#!.*[/ ](ba)?sh( |$)' >/dev/null && scripts+=("$f")
    done < <(cd "$ROOT" && git ls-files -z)
    # The stand-in: an unquoted expansion.
    tmp=$(mktemp -d)
    # shellcheck disable=SC2016  # the stand-in's own line, not expanded
    printf '#!/bin/bash\necho $1\n' > "$tmp/standin.sh"
    # (Its finding makes shellcheck exit 1: the output is taken whole, then searched.)
    out=$(cd "$tmp" && "${SHELLCHECK[@]}" standin.sh 2>&1 || true)
    case $out in *SC2086*) ;; *) fail "check 22's shellcheck doesn't find a stand-in's unquoted expansion" ;; esac
    rm -rf "$tmp"
    if out=$(cd "$ROOT" && "${SHELLCHECK[@]}" "${scripts[@]}" 2>&1); then
        pass "shellcheck finds nothing in the ${#scripts[@]} tracked shell scripts; a stand-in's unquoted expansion is found"
    else
        fail "shellcheck, $(printf '%s\n' "$out" | grep -c ': ') findings: $(printf '%s\n' "$out" | head -n 10 | tr '\n' ' ')"
    fi
}
check_shellcheck

# 23. The Swift's layout.
FORMAT_NOT_RUN=""
check_format() {
    local out rc=0 tmp a b
    out=$("$ROOT/tools/format.sh" --check 2>&1) || rc=$?
    if [ "$rc" = 2 ]; then echo "SKIP: check 23: $out"; FORMAT_NOT_RUN="check 23, $out"; return; fi
    # The stand-ins: a line badly laid out, and two statements on one, well laid out.
    tmp=$(mktemp -d)
    printf 'let a  =  1\n' > "$tmp/bad.swift"
    printf 'let a = 1; let b = 2\n' > "$tmp/good.swift"
    a=0; "$ROOT/tools/format.sh" --check "$tmp/bad.swift" >/dev/null 2>&1 || a=$?
    b=0; "$ROOT/tools/format.sh" --check "$tmp/good.swift" >/dev/null 2>&1 || b=$?
    rm -rf "$tmp"
    if [ "$a$b" != 10 ]; then fail "check 23 gets its stand-ins wrong: exit $a for a line badly laid out (1), $b for one well laid out (0)"; return; fi
    if [ "$rc" = 0 ]; then
        pass "the Swift is laid out as make format does it; a stand-in badly laid out is found"
    else
        fail "the Swift isn't as make format lays it out (run make format): $(printf '%s\n' "$out" | head -n 10 | tr '\n' ' ')"
    fi
}
check_format

# 24. The credits.
check_credits() {
    local mark=$FAILS owners names n lp page
    owners=$(sed -nE 's/^\*\*[^*]+:\*\* (.+), \[@.*/\1/p' "$ROOT/CREDITS.md")
    names=$(sed -nE 's/^- \[(@[^]]+)\].*/\1/p' "$ROOT/CREDITS.md")
    if [ -z "$owners" ] || [ -z "$names" ]; then fail "CREDITS.md: no owners, or no names in its list"; return; fi
    for lp in en es; do
        page=$(cat "$WORK/x/Resources/$lp.lproj/Conclusion.html" 2>/dev/null || true)
        while IFS= read -r n; do
            # A whole name: @ann isn't found in @ann-b.
            [[ $page =~ "$n"([^A-Za-z0-9-]|$) ]] || fail "$lp.lproj/Conclusion.html doesn't name $n, who is in CREDITS.md"
        done <<< "$owners"$'\n'"$names"
    done
    if [ "$FAILS" = "$mark" ]; then pass "the installer's last page names everyone in CREDITS.md, in each language ($(wc -l <<< "$names" | tr -d ' ') contributors and testers)"; fi
}
check_credits

# The device's own checks.
dev_checks

# What didn't run here is named, never a plain PASS without it: a host test that refused (not_run_here,
# tools/firmware/rane-attached.sh), and check 23 without its swift-format.
NOT_RUN=$( { cat "$ROOT/build/hosttests-not-run.txt" 2>/dev/null || true; [ -z "$FORMAT_NOT_RUN" ] || echo "$FORMAT_NOT_RUN"; } | paste -sd';' - | sed 's/;/; /g')
[ -z "$NOT_RUN" ] || NOT_RUN=" (not run: $NOT_RUN)"
if [ "$FAILS" = 0 ]; then echo "check-package: PASS$NOT_RUN"; else echo "check-package: FAIL ($FAILS)$NOT_RUN"; exit 1; fi
