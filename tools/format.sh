#!/bin/bash
# Formats the Swift in this repository (make format), or says which files aren't formatted (check-package, check 23).
# Only their layout changes, and the comma after the last element of an array over several lines: .swift-format has the
# settings, each with its reason.
#
# Usage: tools/format.sh [--check] [<file.swift>...]     no files: every Swift file git tracks or would add
#   --check   change nothing: name each file that isn't formatted
# Exits 0 when they are all formatted, 1 when one isn't (or can't be read as Swift), and 2 when this Mac doesn't have
# the version of swift-format below, with nothing changed or checked.
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)

# The one version used, from Xcode or the Command Line Tools: another can lay the same code out differently, and the
# files would change back and forth with whoever ran it last. docs/MAINTAINING.md, "Format the Swift", has how to move on.
WANT=6.4.4

CHECK=""
if [ "${1:-}" = --check ]; then CHECK=1; shift; fi
case ${1:-} in -*) echo "usage: tools/format.sh [--check] [<file.swift>...]" >&2; exit 1 ;; esac

TOOL=$(xcrun --find swift-format 2>/dev/null || true)
HAVE=$([ -z "$TOOL" ] || "$TOOL" --version 2>/dev/null || true)
if [ "$HAVE" != "$WANT" ]; then
    echo "the Swift's formatting needs swift-format $WANT, and this Mac has ${HAVE:-none}"
    exit 2
fi

FILES=("$@")
if [ $# = 0 ]; then
    while IFS= read -r -d '' f; do [ ! -f "$ROOT/$f" ] || FILES+=("$ROOT/$f"); done \
        < <(git -C "$ROOT" ls-files -z --cached --others --exclude-standard '*.swift')
fi
OUT=$(mktemp)
trap 'rm -f "$OUT"' EXIT
BAD=0
for f in ${FILES[@]+"${FILES[@]}"}; do
    if ! "$TOOL" format --configuration "$ROOT/.swift-format" "$f" > "$OUT"; then
        echo "not Swift that swift-format can read: ${f#"$ROOT"/}"; BAD=1
    elif cmp -s "$OUT" "$f"; then
        :
    elif [ -n "$CHECK" ]; then
        echo "not formatted: ${f#"$ROOT"/}"; BAD=1
    else
        cat "$OUT" > "$f"; echo "formatted: ${f#"$ROOT"/}"
    fi
done
exit "$BAD"
