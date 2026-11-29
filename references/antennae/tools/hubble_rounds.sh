#!/usr/bin/env bash
# hubble_rounds.sh <work dir> [round 1 count]: the Hubble-first sweep of #546, one round after the other. Round 1: a
# Latin hypercube over plan.py's Hubble-first ranges at 200 k; round 2: 50 scenes round the best 5 families; then
# the best 20 again at 1 M with another seed (takes kept), and the 10 kept in <work>/final10.csv. Every scene with
# the star formation rule $RULE (#542) and scored Hubble first (#541). Needs $SR built with the rule; <work>/ref
# holds the pictures and their maps. Run it detached; <work>/STOP stops it between scenes.
T="$(cd "$(dirname "$0")" && pwd)"; W="$(cd "$1" && pwd)"; n1="${2:-240}"
DEFAULT_RULE='{"densityShare":0,"compressionBoost":20,"compressionFloor":20}'
export RANK=hubble_total HUBBLE=1 RULE="${RULE:-$DEFAULT_RULE}"
log() { echo "$(date -u +%T) $*" >> "$W/logs/rounds.log"; }
mkdir -p "$W/logs"
[ -f "$W/plan-h1.csv" ] || python3 "$T/plan.py" "$W/plan-h1.csv" "$n1" 546
SIZE=200000 "$T/sweep.sh" "$W" "$W/plan-h1.csv"; wait; log "round 1: $(grep -c ',ok,' "$W/sweep.csv") rows"
[ -e "$W/STOP" ] && exit 0
python3 "$T/plan.py" "$W/plan-h2.csv" 50 547 --around "$W/sweep.csv" 5 0.3
SIZE=200000 "$T/sweep.sh" "$W" "$W/plan-h2.csv"; wait; log "round 2 done"
[ -e "$W/STOP" ] && exit 0
python3 "$T/pick.py" "$W" finalists 20 "$W/plan-hf.csv"
SIZE=1000000 KEEP_TAKE=1 "$T/sweep.sh" "$W" "$W/plan-hf.csv"; wait
python3 "$T/pick.py" "$W" keep 10 "$W/final10.csv" >> "$W/logs/rounds.log"; log "finalists done"
