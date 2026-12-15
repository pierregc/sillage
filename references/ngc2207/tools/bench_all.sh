#!/usr/bin/env bash
# bench_all.sh <work dir>   (#559) the whole bench in one detached script, resuming where it stopped:
#   round 1   250 scenes, 200 k, a Latin hypercube (plan1.csv, seed 559)
#   round 2    60 scenes, 200 k, packed round the best five families of round 1 (shrink 0.5)
#   round 3    the best 30 of both at 500 k with another seed (KEEP_TAKES: the takes stay for the sheet)
# Start it:  nohup uv run --with numpy --with pillow env PYTHON=python3 bench_all.sh <work> > <work>/all.log 2>&1 &
# Stop it between scenes: touch <work>/STOP. <work>/progress.txt says where it is.
set -uo pipefail
W="$(cd "$1" && pwd)"; T="$(cd -P "$(dirname "$0")" && pwd)"; PY="${PYTHON:-python3}"
say() { echo "$(date '+%F %T') $*" >> "$W/progress.txt"; }
[ -f "$W/plan1.csv" ] || "$PY" "$T/bench_plan.py" "$W/plan1.csv" 250 559
say "round 1 start"; "$T/bench.sh" "$W" "$W/plan1.csv" 200000 1; say "round 1 end"
[ -e "$W/STOP" ] && exit 0
[ -f "$W/plan2.csv" ] || "$PY" "$T/bench_plan.py" "$W/plan2.csv" 60 5592 --around "$W/sweep.csv" 5 0.5
say "round 2 start"; "$T/bench.sh" "$W" "$W/plan2.csv" 200000 2; say "round 2 end"
[ -e "$W/STOP" ] && exit 0
[ -f "$W/plan3.csv" ] || "$PY" "$T/bench_pick.py" top "$W/sweep.csv" 30 "$W/plan3.csv"
say "round 3 start"; KEEP_TAKES=1 "$T/bench.sh" "$W" "$W/plan3.csv" 500000 3 2; say "round 3 end"
say "done"
