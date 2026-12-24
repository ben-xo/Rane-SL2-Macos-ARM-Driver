#!/bin/sh
# check-api-exports.sh <framework binary> <export list>: the framework exports every name in the list
# (Rane's own framework's exports, tools/api-exports/), in every architecture slice, and nothing else
# beyond two names Rane's frameworks export too. Serato DJ Pro 2.5.5 and Rane's components look the
# names up by the framework's handle, so a missing one fails their load; an unexpected one would be
# a name another framework in the same process could also export.
# Exit 0 if every slice matches, 1 if not, 2 if the binary, the list or nm is missing.

bin=${1:?usage: check-api-exports.sh <framework binary> <export list>}
list=${2:?usage: check-api-exports.sh <framework binary> <export list>}
[ -f "$bin" ] || { echo "check-api-exports: no $bin"; exit 2; }
[ -f "$list" ] || { echo "check-api-exports: no $list"; exit 2; }
command -v nm >/dev/null 2>&1 || { echo "check-api-exports: nm not found (install the Xcode command line tools)"; exit 2; }

# Rane's frameworks also export these C++ functions, which nothing of Rane's or Serato's links
# [read: nm -gU of the Sixties' 2.0.0b3 frameworks and SL2Api 2.0.1f2; nm -u of the Sixties' clients]. They are
# allowed, not required.
also_rane="__Z8RaneOpenv __Z15RaneOpenPrivatei"

tmp=$(mktemp -d "${TMPDIR:-/tmp}/check-api-exports.XXXXXX") || exit 2
trap 'rm -rf "$tmp"' EXIT
grep -v '^#' "$list" | grep -v '^$' | sort -u > "$tmp/want"
# shellcheck disable=SC2086  # the names, one a line
printf '%s\n' $also_rane | sort -u > "$tmp/allowed"
cat "$tmp/want" "$tmp/allowed" | sort -u > "$tmp/ok"

status=0
archs=$(lipo -archs "$bin" 2>/dev/null)
[ -n "$archs" ] || { echo "check-api-exports: $bin is not a Mach-O binary"; exit 2; }
for arch in $archs; do
    nm -gU -arch "$arch" "$bin" 2>/dev/null | awk '{ print $3 }' | sort -u > "$tmp/have"
    missing=$(comm -23 "$tmp/want" "$tmp/have")
    extra=$(comm -13 "$tmp/ok" "$tmp/have")
    if [ -n "$missing" ]; then
        echo "check-api-exports: the $arch slice of $bin lacks:"; echo "$missing" | sed 's/^/  /'
        status=1
    fi
    if [ -n "$extra" ]; then
        echo "check-api-exports: the $arch slice of $bin also exports:"; echo "$extra" | sed 's/^/  /'
        status=1
    fi
done
[ $status = 0 ] && echo "check-api-exports: $(basename "$bin") exports Rane's $(wc -l < "$tmp/want" | tr -d ' ') names ($(echo "$archs" | tr ' ' ','))"
exit $status
