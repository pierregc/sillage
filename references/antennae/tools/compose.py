"""compose.py <master video> <out.mp4> <pictures dir> [wide hold] [hubble hold] [crf]: the Antennae film (#528,
#545), picture-film.py film twice over the flight's master: the Kitt Peak picture beside the freeze with the
title (the frame shrunk into the left half, the picture as wide), then Hubble's beside the heart, each with
its telescope named. The first pass goes through a near-lossless intermediate. The holds are flights.py's
(32:10 and 48:8); the pictures dir holds kitt-peak.jpg and heic0615a-large.jpg (tools/fetch.sh)."""
import os, subprocess, sys, tempfile

master, out, pictures = sys.argv[1:4]
wide = sys.argv[4] if len(sys.argv) > 4 else "32:10"
hubble = sys.argv[5] if len(sys.argv) > 5 else "48:8"
crf = sys.argv[6] if len(sys.argv) > 6 else "14"
preset = os.environ.get("X265_PRESET", "medium")
film = os.path.join(os.path.dirname(os.path.abspath(__file__)), "../../../scripts/picture-film.py")
with tempfile.TemporaryDirectory() as work:
    first = f"{work}/wide.mp4"
    subprocess.run(["python3", film, "film", master, first, "--picture", f"{pictures}/kitt-peak.jpg",
                    "--hold", wide, "--layout", "shrink", "--crf", "4", "--x265-preset", "veryfast",
                    "--title", "The Antennae", "--subtitle", "NGC 4038 and NGC 4039",
                    "--left", "Simulation  ·  Sillage", "--right", "Kitt Peak National Observatory, from the ground",
                    "--credit", "Image: KPNO/NOIRLab/NSF/AURA/Bob and Bill Twardy/Adam Block, CC BY 4.0"], check=True)
    subprocess.run(["python3", film, "film", first, out, "--picture", f"{pictures}/heic0615a-large.jpg",
                    "--hold", hubble, "--layout", "slide", "--crf", crf, "--x265-preset", preset,
                    "--left", "Simulation  ·  Sillage", "--right", "Hubble Space Telescope, ACS",
                    "--credit", "Image: NASA, ESA, Hubble Heritage Team (STScI/AURA)-ESA/Hubble Collaboration"],
                   check=True)
