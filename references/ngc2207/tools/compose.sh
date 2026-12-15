#!/usr/bin/env bash
# The montage of the NGC 2207 film (#562): the flight's master with heic2414a, the title and the credit over the hold.
# usage: compose.sh <master.mov> <out.mp4> <picture.jpg> [hold start s] [hold length s]
# Run as: uv run --with pillow env bash references/ngc2207/tools/compose.sh ...
set -euo pipefail
here="$(cd -P "$(dirname "$0")" && pwd)"
master="$1"; out="$2"; picture="$3"; start="${4:-30}"; length="${5:-9}"
python "$here/../../../scripts/picture-film.py" film "$master" "$out" --picture "$picture" \
  --hold "$start:$length" --layout shrink \
  --title "NGC 2207  &  IC 2163" \
  --subtitle "115 million light-years away  ·  IC 2163 grazes NGC 2207 and is drawn out into an eye" \
  --left "Simulation  ·  Sillage" --right "James Webb and Hubble Space Telescopes" \
  --credit "Image: NASA, ESA, CSA, STScI (CC BY 4.0)"
