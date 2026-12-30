#!/bin/bash
# Copies the folder of build.mjs to a server: publish.sh <folder> <place>
# <place>: a folder for rsync, like server:/srv/rifecpp with a name that ssh knows, or `server:` with a key that opens only that folder (docs/release.md)
#   files/              packages, models, and their lists; but for the lists a file that is there never changes and is never deleted
#   versions/<time>/    the pages, the last five
#   current             a link to the one that is shown: changed at the very end, in one step
# Back to an earlier one: ln -sfn versions/<time> current, on the server
set -euo pipefail
from=$(realpath "$1") to=$2 version=$(date -u +%Y%m%d-%H%M%S)
[[ $to == *[:/] ]] || to+=/
work=$(mktemp -d) && trap 'rm -rf "$work"' EXIT
rsync=(rsync --chmod=D755,F644)
lists=(models.json engines.json) # these change

"${rsync[@]}" -rc --existing --dry-run --out-format=%n "${lists[@]/#/--exclude=/}" "$from/files/" "${to}files/" > "$work/changed"
if grep -v '/$' "$work/changed" > "$work/names"; then
  echo "other files with these names are on the server, so nothing was copied: $(cat "$work/names")" >&2
  exit 1
fi

"${rsync[@]}" -rt --ignore-existing "${lists[@]/#/--exclude=/}" "$from/files/" "${to}files/"
mkdir -p "$work/versions" && ln -s "$from" "$work/versions/$version"
"${rsync[@]}" -rtR --exclude=/versions/*/files "$work/./versions/$version/" "$to"
for list in "${lists[@]}"; do [ ! -e "$from/files/$list" ] || "${rsync[@]}" -t "$from/files/$list" "${to}files/"; done
ln -s "versions/$version" "$work/current"
"${rsync[@]}" -l "$work/current" "$to"

old=$("${rsync[@]}" --list-only "${to}versions/" | awk '$NF ~ /^[0-9]+-[0-9]+$/ {print $NF}' | sort | head -n -5)
mkdir "$work/none"
[ -z "$old" ] || "${rsync[@]}" -r --delete $(printf -- '--include=/%s/*** ' $old) --exclude='*' "$work/none/" "${to}versions/"
echo "$version is shown"
