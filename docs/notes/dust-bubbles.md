# Bubbles around young clusters

In [NGC 2207 seen by Webb and Hubble](https://esahubble.org/images/heic2414a/) look for the
blue groups in gaps between bright, broken ridges of dust. The comparison for #585 is the
shape and the relative positions of stars and dust. The composite combines different bands
and the colours in Sillage are a rendering choice.

UV from massive stars heats ionised hydrogen. The overpressure drives an expanding front.
[Winds also excavate cavities](https://esawebb.org/news/weic2407/). Radiation pressure can
move grains relative to the gas, with [grain charge affecting drag](https://arxiv.org/abs/1502.06865).
Sillage approximates the visible clearing at export by fading dust in place. The take
stays unchanged. There is no gas dynamics, ray transport or grain simulation in this step.

## What comes from the take

- The recorded formation time sets the age. Positions come from the interpolated particles,
  including the same displacement as the [young stars](star-groups.md) in a flight. Coeval
  members of one complex share a source at their mass-weighted centre. Without groups each
  young particle is a source.
- The recording omits individual masses. We estimate the mass represented by each birth
  from the disk mass and particle count in the take's scene, using the gas and stellar
  sampling fractions of `DiskSampler`. The birth weights in a source add up. This is a
  population estimate, particularly uncertain for a take with tracers.
- The [clouds](dust-clouds.md) give the 3D positions, deformed axes and weights.
  The fade uses distances to the cloud centres in three dimensions. A cloud that only
  overlaps a group in projection keeps its full weight.

## The birth cloud

The gas files drop a carrier when it forms stars. Without residual gas a cluster can
light up in an empty lane. The [PHANGS observations of NGC 628](https://iopscience.iop.org/article/10.3847/2041-8213/aca90a)
show a progression from embedded star formation through partially exposed regions to
visible clusters that have cleared their molecular clouds.

On export, each gas particle with a recorded birth gathers a dusty envelope as it
approaches the birth site. From 10 to 1 Myr before birth its weight rises to twelve
gas particles' worth at full strength. All cloud weights are then normalised within
each galaxy to preserve its dust budget before clearing. The extra weight represents
unresolved dense gas. A fragment's half-length (45–100 pc), orientation and clumps
stay tied to its particle. Over the first 3 Myr it follows the transition from the
gas position to the drawn group. The envelope fades over the first 10 Myr.

## Clearing around the stars

Each source has a fixed reach of `360 pc × (mass / 10⁶ solar masses)^0.22`, limited to
80–420 pc. The clearing strength rises smoothly from birth to 9 Myr, holds until 16 Myr
and returns to zero by 40 Myr as the surrounding clouds continue to evolve. The full
effect applies within 40% of the radius and falls smoothly to zero at the edge.
Both transitions use cubic smoothstep. The distances, weights and times are rendering choices.

For each cloud use the largest product of age strength and distance weight among nearby
sources. Multiply both the clump and haze weights by `1 − dustBubbles × product`. This
reduces the dark silhouette and the red emission together. The cloud keeps its motion,
shape and internal structure. No dust accumulates at the edges. Each moment can be drawn
independently, and the visible dust mass need not stay constant.

At full strength the separate HII puffs are off. The examples keep `dustGlow` and set
`nebulae` and `nebulaWeb` to zero. The young groups start at `groupTight` 0.32 and
loosen slowly (`groupLoosen` 420 Myr).

## Watching one generation form

The run can assign one birth time to dozens of particles. The flight spreads the onset
of visible light over `birthMyr` (10 Myr here, one second in the arm flight). Each point star
starts in the first half of the interval, at a repeatable offset from its particle
index and rank, and brightens smoothly over half the interval. This acts after the
brightness cap, including on the halo. Unresolved light follows the mean of these
curves. Recorded ages, the stellar evolution table and the dust fade keep their own clock.

Some [young groups remain bound](https://arxiv.org/abs/1812.01615) while others disperse.
The run cannot resolve their internal gravity. Here `groupHold` keeps each generation
of two or more particles in a complex together for 100 Myr. Its centre rides the flow.
The offsets at birth follow the group's mean deformation, with their lengths limited
to 75–125% of the original. A later birth has its own centre. After the hold, the
group blends back into the ordinary particle motion by the last age in the file
(150 Myr here). These times and bounds are drawing choices.

The camera follows the generation born near 345.6 Myr in complex 11419 at a fixed
orientation. For its 38 particles the rms distance to their mean drawn position
at 347.4 and 442.8 Myr went from 101 and 877 pc with the old motion to 106 and
120 pc with the hold. This measures the centres of the populations. Their stars
still age and dust can obscure them.

## Five views of the same take

The 2 M particle trial of #570 uses [the three-arm scene](../../references/ngc2207/take/r3-561-three-arms/scene.json)
with `starFormationRule.gasCell` 256, `cluster` 0.5, `clusterStars` 48 and `stickyGas.cellGas` 16.
Use its scene folder for S. The first two commands prepare the stored frames once.

```sh
S=path/to/scene
R=references/ngc2207/bubbles
uv run --with numpy --with scipy scripts/dust-clouds.py "$S" --myr 345:445
uv run --with numpy --with scipy scripts/star-groups.py "$S" --myr 345:445

scripts/gpu-lock.sh run outer ./scripts/dev.sh render export "$S" --look "$R/outer.look.json" \
    --flight "$R/outer.flight.json" --preset 4k --flight-keys out/outer
scripts/gpu-lock.sh run inside ./scripts/dev.sh render export "$S" --look "$R/inside.look.json" \
    --flight "$R/inside.flight.json" --width 1280 --height 720 --flight-keys out/inside
scripts/gpu-lock.sh run arm ./scripts/dev.sh render export "$S" --look "$R/inside.look.json" \
    --flight "$R/arm.flight.json" --width 1280 --height 720 --fps 24 --codec h264 --bitrate 28 --out out/arm.mp4
scripts/gpu-lock.sh run birth ./scripts/dev.sh render export "$S" --look "$R/outer.look.json" \
    --flight "$R/birth.flight.json" --width 1280 --height 720 --fps 24 --codec h264 --bitrate 28 --out out/birth.mp4
scripts/gpu-lock.sh run wide ./scripts/dev.sh render export "$S" --look "$R/outer.look.json" \
    --flight "$R/wide.flight.json" --width 1920 --height 1080 --fps 24 --codec h264 --bitrate 48 --out out/wide.mp4
uv run --with numpy references/ngc2207/baseline/steadiness.py out/arm.mp4 out/birth.mp4 out/wide.mp4
```

The outer keys are separate fields at 356 and 408 Myr. The inside keys look out from
a gap in the clouds at 356 Myr. The arm and wide flights follow the same generation from
345 to 445 Myr. The wide view includes neighbouring groups as they light up along the arm.
The birth flight follows 59 particles in complex 59004 for 26 Myr, beginning 6 Myr
before they form stars near 405.45 Myr. Watch the centre of the frame as the dark
cloud opens. The frame difference check can miss changes confined to a few pixels.
