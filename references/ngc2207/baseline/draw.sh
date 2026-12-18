#!/usr/bin/env bash
# The baseline views of the dust in volume (#580), drawn again in one line:
#
#   references/ngc2207/baseline/draw.sh <scene folder> <out dir> [stills|turn|all] [extra export options]
#
# <scene folder> holds the 8 M take of the NGC 2207 film (on Pierre's Mac,
# ~/claude-workspace/ngc2207/c562/G8M). It writes, in <out dir>:
#   lanes/<key>.png, visible/<key>.png   the 16 views at 4K under each look (views.json names them)
#   turn-lanes.mp4                       the whole turn at 1080p, time frozen (with `turn` or `all`)
# Each heavy step takes the GPU lock (scripts/gpu-lock.sh). Options after the third word go to
# every export, e.g. --preset 1080p for a quick check. SILLAGE_RENDER picks another binary.
# VOLUME=1 draws the same views with the dust's volume along the view (#582): the two looks with
# `dustVolume` beside this script.
# CLOUDS=1 draws them with the dust clouds as well (#583): the two `-clouds` looks, and the scene's
# `clouds/` written first by scripts/dust-clouds.py.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../../.." && pwd)"
S="${1:?scene folder}"; OUT="${2:?out dir}"; WHAT="${3:-all}"; shift $(( $# < 3 ? $# : 3 ))
R="${SILLAGE_RENDER:-$ROOT/.build/dev/sillage-render}"
[ -x "$R" ] || "$ROOT/scripts/dev.sh" build >/dev/null
LOCK="$ROOT/scripts/gpu-lock.sh"
LANES="$ROOT/references/ngc2207/ngc2207-webb-lanes.look.json"
VISIBLE="$HERE/visible.look.json"
if [ -n "${VOLUME:-}" ]; then
    LANES="$HERE/lanes-volume.look.json"
    VISIBLE="$HERE/visible-volume.look.json"
fi
if [ -n "${CLOUDS:-}" ]; then
    LANES="$HERE/lanes-clouds.look.json"
    VISIBLE="$HERE/visible-clouds.look.json"
fi
mkdir -p "$OUT"

if [ "$WHAT" = stills ] || [ "$WHAT" = all ]; then
    for name in lanes visible; do
        look="$LANES"; [ "$name" = visible ] && look="$VISIBLE"
        "$LOCK" run "580 baseline stills $name" "$R" export "$S" --look "$look" \
            --flight "$HERE/views.flight.json" --preset 4k --flight-keys "$OUT/$name" "$@"
    done
fi
if [ "$WHAT" = turn ] || [ "$WHAT" = all ]; then
    "$LOCK" run "580 baseline turn" "$R" export "$S" --look "$LANES" \
        --flight "$HERE/turn.flight.json" --preset 1080p --out "$OUT/turn-lanes.mp4" "$@"
fi
