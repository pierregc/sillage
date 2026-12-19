#!/usr/bin/env bash
# The whole skies of #588, drawn again in one line:
#
#   references/milky-way/inside/draw.sh <calm scene> <NGC 2207 scene> <out dir> [extra wholesky.py draw options]
#
# <calm scene> holds the 8 M take of NGC 2207 alone (calm.scene.json, see the note); <NGC 2207 scene>
# the 8 M take of the film (on Pierre's Mac, ~/claude-workspace/ngc2207/c562/G8M). Writes, in <out dir>,
# <place>-<look>.png (the sky, equirectangular 4000 x 2000), .json (the place) and -faces/ (the six
# views and the flight), then figures.json and the sheets. Each sky takes the GPU lock for its six faces.
#
# With everything on (#593): SKY_LOOKS=-proof takes visible-proof and stars-proof (the dust's volume and
# clouds), and the extra options carry the flight's inside block; both scenes then need their groups and
# clouds (scripts/star-groups.py, scripts/dust-clouds.py):
#
#   SKY_LOOKS=-proof references/milky-way/inside/draw.sh <calm> <NGC 2207> <out dir> \
#     --inside '{"starField": true, "starGroups": true, "globulars": 300, "openClusters": 0.5}'
#
# SKY_LOOKS=-volume takes the same looks without the clouds, which a whole sky cannot hold yet: each face
# draws its own (docs/notes/inside-proof.md).
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
CALM="${1:?calm scene}"; PAIR="${2:?NGC 2207 scene}"; OUT="${3:?out dir}"; shift 3
P=(uv run --with numpy --with scipy --with pillow "$HERE/../tools/wholesky.py")
mkdir -p "$OUT"

# place: label, scene, moment, galaxy, radius, azimuth, words
places=(
  "calm-arm|$CALM|329.9|0|16.4|191|the calm disk, in an arm"
  "calm-between|$CALM|329.9|0|16.4|286|the calm disk, between two arms"
  "calm-third|$CALM|329.9|0|16.4|0|the calm disk, on the edge of another arm"
  "calm-inner|$CALM|329.9|0|8.2|150|the calm disk at the Milky Way's own 8.2 kpc, between two arms"
  "ngc2207-arm|$PAIR|400.75|0|10|285|NGC 2207 at the frozen moment, in its western arm"
)
for place in "${places[@]}"; do
  IFS='|' read -r name scene myr galaxy radius azimuth what <<<"$place"
  for look in visible stars; do
    # SKY_RESUME=1 keeps the skies a stopped run already finished.
    if [ -n "${SKY_RESUME:-}" ] && [ -f "$OUT/$name-$look.png" ]; then continue; fi
    "${P[@]}" draw "$scene" --myr "$myr" --galaxy "$galaxy" --radius "$radius" --azimuth "$azimuth" \
      --look "$HERE/$look${SKY_LOOKS:-}.look.json" --label "$name, $look" --what "$what;" --out "$OUT/$name-$look.png" "$@"
  done
done
V=("$OUT/calm-inner-visible.png" "$OUT/calm-arm-visible.png" "$OUT/calm-between-visible.png"
   "$OUT/calm-third-visible.png" "$OUT/ngc2207-arm-visible.png")
S=("${V[@]/-visible/-stars}")
"${P[@]}" figures "$OUT/figures.json" "${V[@]}" "${S[@]}"
"${P[@]}" sheet "$OUT/sheet.jpg" "${V[@]}"
"${P[@]}" sheet "$OUT/sheet-stars.jpg" "${S[@]}"
"${P[@]}" sheet --crop "$OUT/sheet-centre.jpg" "${V[@]}"
"${P[@]}" dark "$OUT/dark.jpg" "${V[@]}"
