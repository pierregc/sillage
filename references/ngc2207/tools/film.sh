#!/usr/bin/env bash
# The NGC 2207 film: from an 8 M take (hires --particles 8000000 --take-interval 2) of film/scene.json to the montage.
# usage: film.sh <take folder> <picture: heic2414a.jpg> <master.mov> <film.mp4>
# Python needs numpy and Pillow; run it under scripts/gpu-lock.sh when the GPU is shared.
set -euo pipefail
here="$(cd -P "$(dirname "$0")" && pwd)"; root="$here/../../.."; take="$1"; picture="$2"; master="$3"; out="$4"
python "$here/judge.py" "$take" --span 0 --view "$take/view.json" --jobs 8 --from 300 --to 480 --out "$take/row.json" --along "$take/along.csv"
"$root/scripts/star-groups.sh" "$take" --myr 45:895
python "$here/film_earth.py" "$take"
python "$here/film_clusters.py" "$take" "$(python -c 'import json,sys; print(json.load(open(sys.argv[1]))["myr"])' "$take/row.json")"
python "$here/film.py" "$take" "$take/flights/earth.flight.json"
python "$here/film_overlay.py" "$take/flights/film.shots.json" "$take/film.overlay.json"
"$root/scripts/dev.sh" export "$take" --look "$here/../film/film.look.json" --flight film --preset 4k --fps 30 --codec prores \
  --overlay "$take/film.overlay.json" --out "$master"
hold="$(python -c 'import json,sys; s = json.load(open(sys.argv[1])); print("%g:%g" % (s["picture"], s["hold"]))' "$take/flights/film.shots.json")"
python "$root/scripts/picture-film.py" film "$master" "$out" --picture "$picture" --hold "$hold" --layout shrink --crf 16 \
  --title "NGC 2207  &  IC 2163" \
  --subtitle "115 million light-years away  ·  IC 2163 grazes NGC 2207 and is drawn out into an eye" \
  --left "Simulation  ·  Sillage" --right "James Webb and Hubble Space Telescopes" --credit "Image: NASA, ESA, CSA, STScI (CC BY 4.0)"
