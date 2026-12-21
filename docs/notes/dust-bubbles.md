# Bubbles around young clusters

In [NGC 2207 seen by Webb and Hubble](https://esahubble.org/images/heic2414a/) look for the
blue groups in gaps between bright, broken ridges of dust. The comparison for #585 is the
shape and the relative positions of stars and dust. The composite combines different bands
and the colours in Sillage are a rendering choice.

UV from massive stars heats ionised hydrogen. The overpressure drives an expanding front.
[Winds also excavate cavities](https://esawebb.org/news/weic2407/). Radiation pressure can
move grains relative to the gas, with [grain charge affecting drag](https://arxiv.org/abs/1502.06865).
Here the dust follows pressure and wind fronts estimated at export. The take stays unchanged.
Supernovae, individual grain dynamics and hydrodynamic feedback are outside this model.

## What comes from the take

- The recorded formation time sets the age. Positions come from the interpolated particles,
  including the same displacement as the [young stars](star-groups.md) in a flight. Coeval
  members of one complex share a source at their mass-weighted centre. Without groups each
  young particle is a source.
- The recording omits individual masses. We estimate the mass represented by each birth
  from the disk mass and particle count in the take's scene, using the gas and stellar
  sampling fractions of `DiskSampler`. The birth weights in a source add up. This is a
  population estimate, particularly uncertain for a take with tracers.
- The [clouds](dust-clouds.md) give the 3D positions, deformed axes and weights. Removing
  the overall dust multiplier and scaling by the gas sampling mass gives an estimate of
  ambient density. The clouds' life cycle and substructure still affect it.

## The birth cloud

The gas files drop a carrier when it forms stars. Without residual gas a cluster can
light up in an empty lane. The [PHANGS observations of NGC 628](https://iopscience.iop.org/article/10.3847/2041-8213/aca90a)
show a progression from embedded star formation through partially exposed regions to
visible clusters that have cleared their molecular clouds.

On export, each gas particle with a recorded birth gathers a dusty envelope as it
approaches the birth site. From 10 to 1 Myr before birth its weight rises to twelve
gas particles' worth at full strength. All cloud weights are then normalised within
each galaxy to preserve its dust budget before the sweep. The extra weight represents
unresolved dense gas. A fragment's half-length (45–100 pc), orientation and clumps
stay tied to its particle. Over the first 3 Myr it follows the transition from the
gas position to the drawn group. These fragments contribute to the 3D density that
the front encounters, so dense gas can slow the clearing.

Once a front reaches a fragment, the larger of the remaining sound travel and the
distance to the wind front sets the outward displacement. Overlapping sources contribute
vectors. As a fragment travels its first 75 pc the cloud progressively flattens along
the wall, to a quarter of its radial thickness and 1.4 times its tangential extent.
A moving fragment carries up to 85% of its swept dust, with the balance available to the
neighbouring walls. A fragment right on a source has no preferred direction and
contributes its entire swept share to the walls. The residual envelope fades from
14 to 24 Myr. The weights, sizes and times are rendering choices. This uses the
births already in the take and does not change the star formation rule.

## What the drawing supplies

For each source, deposit the clouds on a local 21³ lattice spaced by 50 pc, 40% at the
centre of each cloud and 10% at each end of its three axes. Use trilinear weights and
29 H nuclei per cubic centimetre per solar mass per cubic parsec. Sample towards each
nearby cloud in steps of at most 25 pc, with a floor of 0.1 H per cubic centimetre.

The adopted young population emits about 5 × 10⁴⁶ ionising photons per second per solar
mass, scaled from [Ploeckinger et al., table 1](https://doi.org/10.1093/mnras/stz173).
We assume 30% reach the resolved gas. For that rate Q, set
`B = Q / (4π α_B / 3)` with α_B = 2.6 × 10⁻¹³ cm³/s at 10⁴ K, converting radii to pc.
Along each ray, subtract `n² (r₂³ − r₁³)` from B until the photons run out. Dense knots
shield clouds behind them while the front breaks through along less dense paths.

Beyond that point integrate `(n² r³ / B)^(1/4) dr` using the original B and local density.
Compare the result to the distance sound travels at 10.2 pc/Myr weighted by
`(Q(t)/Q(0))^(1/4)`. We keep Q steady for 3 Myr then let it fall exponentially on 1.5 Myr.
In uniform gas at constant Q this gives the [Spitzer expansion law](https://academic.oup.com/mnras/article/453/2/1324/1135077).
The independent rays in a varying medium are an approximation. For scale, the 88 clear
superbubbles in [Watkins et al.](https://arxiv.org/abs/2302.03699) average 134 pc in radius
and 9.8 km/s in expansion speed. Those structures also include later stellar feedback.

The [wind bubble scaling in uniform gas](https://academic.oup.com/mnras/article/530/1/539/7635677)
gives `n R⁵ = 27⁵ L₃₆ t³` for R in pc, mechanical power in units of 10³⁶ erg/s
and time in Myr. Along each ray replace n by the volume-weighted mean out to R,
integrating `n d(r³)` until that integral times R² reaches the right hand side.
Dense material shortens the reach of the wind. For this rendering we assume an
effective 2 × 10³³ erg/s per solar mass, use `12 (1 − exp(−age / 12))` Myr for t
to slow the expansion, and limit its radius to 350 pc.

Clearing rises over 3 Myr, fades from 16 to 40 Myr and tapers between 300 and 400 pc.
These are drawing limits. All sources see the same initial gas. Overlap splits the loss
of a cloud between sources and suppresses internal walls. Surviving clouds near each front
pick up a share of the swept dust, capped at twice their initial weight in added material.
Escaping dust is untracked. The calculation reconstructs each moment independently and
does not conserve the dust mass over time.

The same clouds obscure and emit light, including when the eye is inside. Incident light
fades on `nebulaMyr`. With `dustBubbles` at 1 the separate HII puffs and web give way to
the rims. The examples keep `dustGlow` and set `nebulae` and `nebulaWeb` to zero. The
young groups start at `groupTight` 0.32 and loosen slowly (`groupLoosen` 420 Myr).

## Watching one generation form

The run can assign one birth time to dozens of particles. The flight spreads the onset
of visible light over `birthMyr` (10 Myr here, one second in the arm flight). Each point star
starts in the first half of the interval, at a repeatable offset from its particle
index and rank, and brightens smoothly over half the interval. This acts after the
brightness cap, including on the halo. Unresolved light follows the mean of these
curves. Recorded ages, the stellar evolution table and the UV front keep their own clock.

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

## Four views of the same take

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
uv run --with numpy references/ngc2207/baseline/steadiness.py out/arm.mp4 out/birth.mp4
```

The outer keys are separate fields at 356 and 408 Myr. The inside keys look out from
a cavity and through its rim at 356 Myr. The flight follows the arm from 345 to 445 Myr.
The birth flight follows 59 particles in complex 59004 for 26 Myr, beginning 6 Myr
before they form stars near 405.45 Myr. Watch the centre of the frame as the dark
cloud opens. The frame difference check can miss changes confined to a few pixels.
