#!/usr/bin/env bash
# clock.sh <folder> <struck|poitras> <particles> <span Myr> [key=value ...]
# One scene of the clock grid (#558): the paper's scene with the keys, explored from its first instant
# (--settle 0), the take kept from 0 to <span> Myr (explore follows the story, which starts 150 Myr before
# the first dip of the separation and would drop the passage), hires at the same count, then judged from
# the scene's own view (--span 0) over 0 to <span>. Needs numpy and Pillow: run it under `uv run --with`.
# Writes <folder>/row.json and <folder>/along.csv. Steps are skipped when their output is there.
set -euo pipefail
S="$1"; MODEL="$2"; N="$3"; SPAN="$4"; shift 4
T="$(cd -P "$(dirname "$0")" && pwd)"; ROOT="$T/../../.."
SR="$ROOT/.build/dev/sillage-render"
PY="${PYTHON:-python3}"
[ -f "$S/scene.json" ] || "$PY" "$T/paper_scene.py" "$S" "$MODEL" "$@" > /dev/null
if [ ! -f "$S/curves.csv" ]; then
  "$T/gpu.sh" "explore $S" "$SR" explore "$S" --particles "$N" --settle 0 --span "$SPAN" --no-video > "$S/explore.log" 2>&1
  "$PY" - "$S" "$SPAN" <<'P'
import json, sys, csv
s, span = sys.argv[1], float(sys.argv[2])
rows = list(csv.DictReader(open(f"{s}/curves.csv")))
end = max(i for i, r in enumerate(rows) if float(r["time_myr"]) <= span)
c = json.load(open(f"{s}/clip.json"))
c["story"].update(startFrame=0, startMyr=float(rows[0]["time_myr"]), endFrame=end, endMyr=float(rows[end]["time_myr"]))
json.dump(c, open(f"{s}/clip.json", "w"), indent=2)
P
fi
if [ ! -f "$S/take.sillage" ]; then
  "$T/gpu.sh" "hires $S" "$SR" hires "$S" --particles "$N" --no-video > "$S/hires.log" 2>&1
fi
"$PY" "$T/judge.py" "$S" --span 0 --view "$S/view.json" --jobs 8 --from 0 --to "$SPAN" --out "$S/row.json" --along "$S/along.csv" > "$S/judge.txt" 2>&1 || true
