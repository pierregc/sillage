#!/usr/bin/env bash
# hubble.sh <work dir> <scene folder>: the take scored Hubble first (#541), from 10 to 45 Myr after the second
# passage (or to the merger), round the wide match's view, into <scene>/match/hubble-first.json
T="$(cd "$(dirname "$0")" && pwd)"; W="$(cd "$1" && pwd)"; s="$(cd "$2" && pwd)"
read lo hi < <(python3 - "$s" "$T" <<'PY'
import sys
sys.path.insert(0, sys.argv[2]); from clock import clock
c = clock(sys.argv[1]); p = c["pericentres"]
if len(p) < 2:
    print("0 0")
else:
    second = p[1]["myr"]; end = c["merger_myr"] or c["end_myr"]
    print(f"{second + 10:.1f} {min(second + 45, end):.1f}")
PY
)
[ "$lo" = "0" ] && { echo "no second passage"; exit 0; }
python3 "$T/hubble_score.py" "$s" "$W/ref" --match "$s/match/antennae.json" --from "$lo" --to "$hi" --every 1 \
    --out "$s/match/hubble-first.json"
