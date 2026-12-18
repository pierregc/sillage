# Dust clouds drawn by the engine (#583)

Frames and sheets of `docs/notes/dust-clouds.md`. NGC 2207's 8 M take at 400.75 Myr, Metal, 4K.

- `sheets/nuages.jpg`: six views, one a row: before, the volume and the star field (16 December), the clouds too.
  Drawn with `sheets/all.look.json` (the "dust times 3" look with `dustClouds` 1) along the flight of that
  sheet, `--flight-at 0,3,5,12,13,15`; `sheets/sheet.py` lays it out.
- `sheets/plus-tard.jpg`: the same crop at 400.75 and 405.75 Myr (`sheets/later.flight.json`, `sheets/later.py`).
- `stills/sheet/`, `stills/later/`: the frames of both, as drawn.
- `pictures/clouds-583/`: the two frames measured as `engine-583-*` in `references/dust/targets.json`
  (looks `lanes-clouds` and `visible-clouds` at the cloud spike's near views).
- `sheets/film-corrige.jpg`, `sheets/visible-corrige.jpg`: after the correction, four columns (before, the first frames, corrected, a real picture), under the film look and the visible one (`sheets/sheet4.py`); frames in `stills/fix/`.
- `sheets/film-passe3.jpg`, `sheets/visible-passe3.jpg`: the last pass (lace, hue, bubbles, lighter cores) beside the one before (`sheets/sheet5.py`); frames in `stills/last/`.
