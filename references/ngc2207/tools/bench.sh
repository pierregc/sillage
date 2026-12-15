#!/usr/bin/env bash
# bench.sh <work dir> <plan.csv> <particles> <round> [seed]   (#559)
# Every scene of a plan (bench_plan.py) at that size, one after another: bench_scene.py, clock.sh (explore, hires,
# judge, each behind the GPU lock), one row in <work>/sweep.csv, then the take is deleted (the folder keeps scene,
# view, curves, row.json, along.csv). A scene with its row in sweep.csv is skipped, so it resumes where it stopped;
# <work>/STOP stops it between scenes; a scene that fails is noted in <work>/failed.txt and not retried.
# Run it detached (bench_all.sh does). Needs numpy and Pillow: uv run --with numpy --with pillow.
set -uo pipefail
W="$(cd "$1" && pwd)"; PLAN="$2"; N="$3"; ROUND="$4"; SEED="${5:-}"
T="$(cd -P "$(dirname "$0")" && pwd)"; PY="${PYTHON:-python3}"
SPAN=480
python3 - "$PLAN" <<'P' | while IFS='|' read -r name args; do
import csv, sys
for r in csv.DictReader(open(sys.argv[1])):
    n = r.pop("name"); print(n + "|" + " ".join(f"{k}={v}" for k, v in r.items() if v != ""))
P
  [ -e "$W/STOP" ] && break
  tag="$name"; [ -n "$SEED" ] && tag="$name-n$N-s$SEED"
  grep -q "^$tag," "$W/sweep.csv" 2>/dev/null && continue
  grep -qx "$tag" "$W/failed.txt" 2>/dev/null && continue
  S="$W/scenes/$tag"; mkdir -p "$S"
  echo "$(date +%T) $tag" >> "$W/queue.log"
  # shellcheck disable=SC2086
  if [ ! -f "$S/scene.json" ]; then
    "$PY" "$T/bench_scene.py" "$S" $args ${SEED:+seed=$SEED} >> "$W/queue.log" 2>&1 || { echo "$tag" >> "$W/failed.txt"; continue; }
  fi
  if PYTHON="$PY" "$T/clock.sh" "$S" struck "$N" "$SPAN" >> "$W/queue.log" 2>&1 && [ -f "$S/along.csv" ] && [ -f "$S/row.json" ]; then
    "$PY" "$T/bench_row.py" "$W/sweep.csv" "$S" --size "$N" --round "$ROUND" ${SEED:+--seed $SEED} >> "$W/queue.log" 2>&1 \
      || echo "$tag" >> "$W/failed.txt"
    [ "${KEEP_TAKES:-0}" = 1 ] || rm -f "$S/take.sillage" "$S/thumbnail.png"
  else
    echo "$tag" >> "$W/failed.txt"
    rm -f "$S/take.sillage"
  fi
done
echo "$(date +%T) done $(basename "$PLAN") $N" >> "$W/queue.log"
