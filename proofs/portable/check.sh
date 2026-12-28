#!/usr/bin/env bash
# Run inside the portable package. Set LAW_BUILD to keep separate toolchain outputs.
set -euo pipefail
cd "$(dirname "$0")"
export LEAN_PATH="${LAW_BUILD:-$PWD/build}"
mkdir -p "$LEAN_PATH/XuastcLaws"
lean --version
jobsList=()
for file in XuastcLaws/*.lean; do
  lean -DwarningAsError=true -R . -o "$LEAN_PATH/${file%.lean}.olean" "$file" &
  jobsList+=("$!")
done
status=0
for pid in "${jobsList[@]}"; do wait "$pid" || status=1; done
((status == 0)) || exit 1
lean -DwarningAsError=true -R . -o "$LEAN_PATH/XuastcLaws.olean" XuastcLaws.lean
lean -DwarningAsError=true -R . -o "$LEAN_PATH/Examples.olean" Examples.lean
python3 -B -X utf8 audit.py
