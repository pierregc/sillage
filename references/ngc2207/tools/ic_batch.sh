#!/usr/bin/env bash
# ic_batch.sh <work dir> <plan.txt> <particles> [span Myr]   (#572)
# Every line of the plan, "<name> key=value ..." (ic_scene.py's keys): the scene, an explore at 200 k for the
# clock and the story, hires at the count, then eye_along.py and the judge. The counts of particles the gas rules read
# in a cell (gasCell, cellGas) are the 8 M scene's, brought to this count unless a key sets them. A line whose folder
# has its eye.txt is skipped; <work>/STOP stops it between lines. The GPU is taken one command at a time.
set -uo pipefail
W="$(cd "$1" && pwd)"; PLAN="$2"; N="$3"; SPAN="${4:-440}"
T="$(cd -P "$(dirname "$0")" && pwd)"; SR="$T/../../../.build/dev/sillage-render"; PY="${PYTHON:-python3}"
CELL=$((1024 * N / 8000000)); STICKY=$((64 * N / 8000000)); [ $STICKY -ge 8 ] || STICKY=8
while read -r name keys <&3; do
  [ -n "$name" ] && [ "${name#\#}" = "$name" ] || continue
  [ -e "$W/STOP" ] && break
  S="$W/$name"; [ -f "$S/eye.txt" ] && continue
  mkdir -p "$S"; echo "$(date +%T) start $name" >> "$W/progress.txt"
  # shellcheck disable=SC2086
  "$PY" "$T/ic_scene.py" "$S" rule.gasCell=$CELL sticky.cellGas=$STICKY $keys || { echo "$name scene" >> "$W/failed.txt"; continue; }
  span=$(sed -n 's/.*SPAN=\([0-9]*\).*/\1/p' <<< "$keys"); span="${span:-$SPAN}"
  if [ ! -f "$S/curves.csv" ]; then
    "$T/gpu.sh" "572 explore $name" "$SR" explore "$S" --particles 200000 --settle 0 --span "$span" --no-video > "$S/explore.log" 2>&1
    "$PY" - "$S" "$span" <<'P' || { echo "$name explore" >> "$W/failed.txt"; continue; }
import csv, json, sys
s, span = sys.argv[1], float(sys.argv[2])
rows = list(csv.DictReader(open(f"{s}/curves.csv")))
end = max(i for i, r in enumerate(rows) if float(r["time_myr"]) <= span)
c = json.load(open(f"{s}/clip.json"))
c["story"].update(startFrame=0, startMyr=float(rows[0]["time_myr"]), endFrame=end, endMyr=float(rows[end]["time_myr"]))
json.dump(c, open(f"{s}/clip.json", "w"), indent=2)
P
  fi
  [ -f "$S/hires.json" ] || "$T/gpu.sh" "572 hires $name" "$SR" hires "$S" --particles "$N" --no-video > "$S/hires.log" 2>&1
  if "$PY" "$T/eye_along.py" "$S" > "$S/eye.tmp" 2>&1; then mv "$S/eye.tmp" "$S/eye.txt"; else echo "$name eye" >> "$W/failed.txt"; fi
  echo "$(date +%T) end $name" >> "$W/progress.txt"
done 3< "$PLAN"
echo "$(date +%T) done $(basename "$PLAN") $N" >> "$W/progress.txt"
