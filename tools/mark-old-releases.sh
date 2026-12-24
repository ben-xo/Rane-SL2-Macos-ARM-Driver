#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# mark-old-releases.sh NEW_TAG [--dry-run]: after a release is published, put a banner at the top of every older
# release's notes saying there is a newer version and where to find it (docs/RELEASING.md, section 5). Old
# comments and posts link to /releases/tag/vX, so the release pages themselves say where the latest is (Ben,
# 2026-12-07; for every driver, 2026-12-08). The new release (NEW_TAG) is never touched; a release whose notes already
# start with a banner (any wording: notes starting "> **There's a newer ") is skipped, so running it again changes
# nothing. Each older release's notes are otherwise kept exactly: the banner and a blank line go before them, and the
# edit is read back and compared. The repository is tools/device.sh's REPO.
# Prints each release's action, then PASS or FAIL.
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
. "$ROOT/tools/device.sh"
R=$REPO
BANNER="> **There's a newer version: this one is out of date.** Get the latest from the top of https://github.com/$R/releases"
NEW=${1:?usage: mark-old-releases.sh NEW_TAG [--dry-run]}
DRY=${2:-}
[ -z "$DRY" ] || [ "$DRY" = --dry-run ] || { echo "usage: mark-old-releases.sh NEW_TAG [--dry-run]" >&2; exit 2; }
D=$(mktemp -d)
trap 'rm -rf "$D"' EXIT

# The new release must exist: marking the others before it is published would send people nowhere.
gh release view "$NEW" -R "$R" --json tagName >/dev/null
fail=0
for t in $(gh release list -R "$R" --limit 200 --json tagName -q '.[].tagName'); do
    [ "$t" = "$NEW" ] && { echo "skip  $t (the new release)"; continue; }
    # The notes exactly as GitHub holds them, and whether they already start with the banner.
    gh api "repos/$R/releases/tags/$t" > "$D/$t.json"
    state=$(python3 -I - "$D/$t.json" "$D/$t.new.md" "$BANNER" <<'EOF'
import json, sys
body = json.load(open(sys.argv[1]))["body"] or ""
if body.startswith("> **There's a newer "):
    print("marked")
else:
    open(sys.argv[2], "w").write(sys.argv[3] + "\n\n" + body)
    print("todo")
EOF
)
    if [ "$state" = marked ]; then echo "skip  $t (already says there is a newer build)"; continue; fi
    if [ -n "$DRY" ]; then echo "would mark  $t"; continue; fi
    # The edit, read back: the banner, a blank line, then the notes as they were.
    gh release edit "$t" -R "$R" --notes-file "$D/$t.new.md" >/dev/null
    gh api "repos/$R/releases/tags/$t" > "$D/$t.after.json"
    if python3 -I - "$D/$t.after.json" "$D/$t.new.md" <<'EOF'
import json, sys
sys.exit(0 if (json.load(open(sys.argv[1]))["body"] or "") == open(sys.argv[2]).read() else 1)
EOF
    then echo "mark  $t"; else echo "FAIL: $t's notes didn't read back as written"; fail=1; fi
done
if [ $fail = 0 ]; then echo "mark-old-releases: PASS"; else echo "mark-old-releases: FAIL"; exit 1; fi
