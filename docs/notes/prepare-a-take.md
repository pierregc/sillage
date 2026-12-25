# The tools that prepare a take, in C++

`look.dustClouds` and a flight's `starGroups` draw from files written beside a take:
[dust clouds](dust-clouds.md) carried by the gas's mean flow, and the
[groups young stars are born in](star-groups.md). Two Python scripts wrote them, at one to two minutes a stored
frame for a full take on four cloud cores, and a film crosses tens of stored frames. They are C++ since 2026-12-25:

```bash
scripts/dust-clouds.sh <scene folder> --all          # or --myr 395:410, --frames 63,64
scripts/star-groups.sh <scene folder> --all
```

The first run builds them, in ten seconds, with whatever C++20 compiler the machine has (`CXX`), for that
machine's processor. They need nothing else: no Python, no package. The files are the ones the scripts wrote,
byte layout included, and the clouds already prepared stay good.

## What is in `tools/`

| file | what |
| --- | --- |
| `take.h` | a take mapped in memory, the options and the files both tools share |
| `neighbours.h` | the nearest points to a place, eight at a time |
| `flow.h` | the gas's mean flow at a stored frame, and what rides it |
| `linear.h`, `parallel.h` | 3 by 3 matrices, and a loop over every core |
| `records.h` | the two records, as `DustClouds.swift` and `StarGroups.swift` read them |
| `dust-clouds.cpp`, `star-groups.cpp` | the tools |
| `build.sh` | builds them when a source, the compiler or the machine changed; `test`, and `fixtures` for `Tests/Fixtures` |

## Where the time went

On four cores of a cloud machine, a take of 1.53 M gas particles stored every 2.9 Myr (two turning disks
made for the measure, the size of an 8 M take's gas):

| | Python | C++ |
| --- | ---: | ---: |
| the mean flow at a stored frame | 68 to 71 s | 1.6 s |
| one more stored frame of clouds, its flow included | 112 s | 4.0 to 4.6 s |
| the first two frames asked for, from nothing | 351 s | 12 s |

The first frame of a run also needs the flow over the 50 Myr before it, 38 s in all. Star groups take 66 s for
four stored frames, nearly all of it the flows of the 23 before.

- **A cloud is carried once.** The script took every cloud from its birth to each stored frame it wrote, up to 18
  stored frames back. The tool keeps where each one is and carries it one stored frame further, which gives the
  same place: the steps are the same ones.
- **Neighbours by groups of eight.** The mean flow asks for the 1024 anchors and the 256 gas particles nearest each
  anchor. Eight anchors that stand together share one walk of the tree, over boxes tested eight at a time, and the
  distance that keeps the nearest is found by counting rather than by sorting.
- **The sums where the points are.** The script wrote the neighbours' numbers out, 1024 for each of 190 000 anchors,
  then read them back to sum them. The tool sums them as it reads them.
- **Flows stay in memory.** They were kept on disk, 17 MB a stored frame, so that another run would not build them
  again. Building one is now faster than keeping it, and `--work` is gone.

## The same results

On the take above, both write the same 391 545 clouds at the last frame compared. Every field has the same bits
but for what the plane's eigenvectors enter: 94 % of the places have the same bits and the farthest is 0.04 pc off.
On a smaller one, of 60 000, the star groups are the same byte for byte. The NGC 2207 scene, run on the CPU target
at 60 000 particles to 366 Myr, says the same: 3 862 clouds in both, places within 0.004 pc, groups byte for byte.

The sums are written so that they give the same bits whatever the width of the processor's vectors: the same take
prepared with g++ and clang++ on x86, with 2, 4 and 8 numbers a vector, with libc++, on an emulated ARM and on one
core or four, gives the same files. Only `exp`, `log` and `cos` belong to the machine's own library.

## One thing is not the script's

A plane has two normals, and the script kept the one its library happened to give: on that take 16 % of the clouds
of one galaxy and 3 % of the other's had it turned over from one stored frame to the next. The engine blends the two
frames' normals, so in the middle of the interval such a cloud's clumps swept through their plane and its height over
the lane went through zero, one more way for a red cloud to flicker when time runs. The tool takes the side the gas
turns about, over the kiloparsec the plane is read on: 0.8 % and 1.4 % are left, near the centres, where the gas is
as thick as it is wide and has no plane. In a still, the clumps of a cloud whose side changed are mirrored through
its plane. The NGC 2207 run above has too little gas to tell, one plane a galaxy, and no cloud turned over with either;
how many do on its 8 M take has not been counted.

`tools/build.sh test` holds all this on a small take it makes, against files the two scripts wrote before they were
deleted, and the neighbour search against a plain one. The Linux workflow runs it with both compilers and
`./scripts/dev.sh check` on the Mac.
