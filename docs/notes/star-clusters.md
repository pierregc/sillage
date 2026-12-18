# Globular clusters round a galaxy, open clusters in its disk (#591)

Part of #578 (the inside of a galaxy), after #589 ([star-groups.md](star-groups.md)) and #590
([star-field.md](star-field.md)). A real spiral carries clusters one can point at: open clusters in its disk, a
few parsecs across with hundreds to thousands of young stars, and globular clusters round it, about a hundred and
fifty for the Milky Way, each some hundred thousand old stars in a ball a few parsecs wide. Sillage cannot
simulate either: a particle of an 8 M take weighs about as much as a whole cluster, and the run softens gravity
over tens of parsecs. So they are a drawing, driven by the run and said to be one. This note says what a flight's
`openClusters` and `globulars` draw, what the stills, the fly-by and the view from inside an arm show, and what
it costs. The pictures and a 1080p fly-by are on branch `assets/591-star-clusters`.

**In short.**

- **Two settings in a flight's `inside` block, off by default.** Off, every frame is drawn as before, to the bit
  (a test holds it).
- **Globular clusters** (`"globulars": 300`): old particles of each galaxy's bulge and outskirts, chosen once for
  the take so that they stand from the galaxy's centre as the Milky Way's clusters do, scaled by the disk, and as
  high over the disk as a sphere's. Each is drawn as its particle, its kernel a few parsecs long and its light a
  share of the galaxy's, and it moves as its particle moves: NGC 2207's 486 stand in the remnant's halo 1 150 Myr
  on, where the collision took their particles.
- **From far a globular is a faint point; near, it resolves into thousands of stars.** It draws the stars of as
  many particles as its light holds (400 for the median one), each particle's own, at random in its ball. On a
  20 s fly-by at 4K from 4 kpc to 35 pc no frame changes more against the ones round it than 1.34 times.
- **Open clusters** (`"openClusters": 0.5`, with `starGroups`): the associations of #589 that their young stars
  crowd, the share picked, drawn bound: all their stars gathered at their founder's place in a ball of
  `openClusterSize` parsecs (4) until the founder's groups let it go. From inside NGC 2207's arm they stand out
  as knots of stars where the field without them is even.
- **It costs** nothing measurable on this Mac: a 4K frame of the fly-by, or of the arm with its 3 994 clusters,
  takes as long with them as without, within the noise of two runs.

## Globular clusters

The Milky Way's globular clusters stand from its centre as Harris's catalogue (2010 edition) gives: one in
twenty within 0.5 kpc, half within 5 kpc, one in ten past 20 kpc, a few past 40. Their system is round, not flat.
`Globulars.choose` draws, for each cluster, a distance from that spread scaled by the galaxy's disk scale length
against the Milky Way's 2.6 kpc, and a height over the disk as a share of that distance, uniform as a sphere's.
The galaxy's bulge and outskirt particle that stands nearest both, where the take starts, carries it; none
carries two. The galaxy with the most light gets `globulars` clusters and the others as many for their light.

Each cluster's kernel is `globularSize` parsecs long (6), spread by a quarter of a dex as real clusters' sizes are
(Harris 2010), and their light is `globularShare` of their galaxy's together (0.001, a Milky Way's share: its
clusters hold about 3 × 10⁷ of its 5 × 10¹⁰ suns), each its part spread as the clusters' luminosity function is,
a Gaussian of 1.2 magnitudes. The brightest of 300 then holds 3 × 10⁻⁵ of its galaxy's light, ω Centauri's
share of the Milky Way's. The light is the engine's, at the take's start, so that an old particle, whose light
per unit of mass is a few times less than a young one's, is given what the share asks for.

On the calm take (one disk, 8 M, disk scale 5.2 kpc), the 300 stand at a median 8.1 kpc from the centre in three
dimensions, a tenth within 1.5 and a tenth past 41, against 10, 1.6 and 44 for the Milky Way's spread scaled; their
median height over the disk is 2.9 kpc. Their median kernel is 6.5 pc, a tenth under 2.8 and a tenth over 13.

In the frame they go through the gather pass of #589: the drawn particle's place is its own, its kernel the
cluster's, its light its particle's times the cluster's. Every pass reads the copies, so its glow and its stars
go together at every distance.

### Its stars

A particle stands for a given number of point stars (`stars`, more as its kernel grows on the screen past
`nearFrom`), shared among them by rank, the brightest first. A cluster drawn as one particle with 400 times the
light would put that light into the same 128 stars: seen from 40 pc each one is as bright as hundreds of a field
particle's, every one of them in spikes, and the sequence that scatters a particle's stars over its kernel shows
its rows. So a cluster draws the stars of as many particles as its light holds, `Globulars.standsFor`, each
particle's own as a particle of its size on the screen draws them, in turn: its star `rank` is the `rank / n`th
of the `rank % n`th, so the brightest of all of them come first as the cluster turns to stars, and the light each
carries is a particle's. They stand at random in the cluster's Plummer sphere, as a cluster's stars do, and not
along the sequence. The share of its light the cluster's glow gives up is the same as a particle's, since each of
the particles it stands for gives up its own. The list of stars to draw carries the count with each entry; a
cluster draws at most 65 536 stars, and the 24 of 300 whose light is over 4 095 particles' draw each brighter.
Nothing changes for a particle that stands for itself, which is every particle of a frame without globulars.

Seen from 186 pc the median cluster is a ball with its outer stars resolved; from 60 pc thousands of faint stars
over a bright core with a few giants; inside its outskirts, a sea of stars.

## Open clusters

Real young stars are born in clusters, but most of those come apart within ten million years; the few that stay
bound hold a few hundred to a few thousand suns within a few parsecs (Lada and Lada 2003). The groups of #589
already gather a young particle round the place where its association was born; an open cluster holds one
association's stars there, bound. The founder of an association is picked if a number of its index alone is under
`openClusters`, the same at every moment, and its association is held as much as its stars crowd it: not at all
for a founder alone, wholly from five stars (a smoothstep from 1.5 to 4.5 members). As its members are born
between two stored frames it becomes a cluster by degrees.

All of a held association's particles are drawn at its founder's groups' place, whole (the `groupRide` mix goes
to 1), with the kernel `openClusterSize` parsecs long in place of their own. A member joins over its first four
megayears, gliding in from where it was born. The founder's groups let go of it over the last quarter of the ages
written (112 to 150 Myr), and the cluster with them: its stars go back to where the groups draw them, then to their
particles, with nothing that jumps.

On NGC 2207 at 400.4 Myr, with `openClusters` 0.5, 3 994 associations are held at least in part across both
galaxies, 386 of them of five stars or more; in galaxy 0's disk between 4 and 14 kpc, 111 younger than 60 Myr, a
few for each kiloparsec of arm.

## The pictures

### Round a quiet spiral, and round NGC 2207's remnant

The calm take seen from 110 kpc at 28 degrees, 300 clusters, and NGC 2207's take at 1 150 Myr from the film's
last key, 486. The rings mark where the frame with the clusters differs from the frame without by more than 12
levels in 255 (172 and 253 places: the rest are fainter, or in front of the bright disk). A cluster is a point of
one or two pixels; the brightest two take the look's spikes. In the remnant they stand round the merged galaxy as
far out as its halo goes.

![The calm spiral with its 300 globular clusters ringed](https://raw.githubusercontent.com/pierregc/sillage/assets/591-star-clusters/wide-ringed.jpg)

![NGC 2207's remnant at 1 150 Myr with its 486 globular clusters ringed](https://raw.githubusercontent.com/pierregc/sillage/assets/591-star-clusters/remnant-ringed.jpg)

### A fly-by of one

`flyby`, 20 s at 30 frames a second in 4K on the calm take: from 4 kpc to 40 pc of a cluster 19 kpc from the
centre and 5 pc long, in 12 s, then 60 degrees round it while the eye comes to 35 pc. The disk stands behind it.
Its light is a point at the start, a soft ball at 400 pc, a ball with its stars resolved at its edge at 186 pc,
thousands of stars over a bright core at 60 pc. Measured on the frames at 480 by 270, the mean level moves by at
most 0.34 levels a frame and no frame changes more than 1.34 times the frames round it; the frames that do are
those where a render of the frame's two moves on, as on any flight of two renders a frame.

![The fly-by at 0, 6, 9, 11, 13, 15, 17.5 and 20 s](https://raw.githubusercontent.com/pierregc/sillage/assets/591-star-clusters/flyby.jpg)

![At 60 pc, at 1:1](https://raw.githubusercontent.com/pierregc/sillage/assets/591-star-clusters/flyby-60pc.jpg)

The fly-by at 1080p: `flyby-1080.mp4` on the same branch.

### From inside an arm

NGC 2207's take at 400.41 Myr, the groups on, from inside its arm 12.5 kpc from its centre, the eye 12 pc over the
disk, looking along it, without and with the open clusters. Several clusters stand in the frame as knots of stars,
the nearest right of the middle and below; without them the young stars there are spread over their
associations.

![From inside the arm, without (above) and with the open clusters](https://raw.githubusercontent.com/pierregc/sillage/assets/591-star-clusters/arm.jpg)

![The nearest cluster at 1:1, without (above) and with](https://raw.githubusercontent.com/pierregc/sillage/assets/591-star-clusters/arm-crop.jpg)

| field | default | what it does |
| --- | ---: | --- |
| `globulars` | 0 | globular clusters for the galaxy with the most light, the others in proportion; 0 to 2 000 |
| `globularSize` | 6 | their median kernel, parsecs |
| `globularShare` | 0.001 | the share of their galaxy's light they carry together |
| `openClusters` | 0 | the share of the associations drawn as open clusters; needs `starGroups` |
| `openClusterSize` | 4 | their kernel, parsecs |

## What a frame costs

On this Mac (Apple Silicon), 4K, 180 frames each, run twice:

| | without | with |
| --- | ---: | ---: |
| the fly-by from 10 to 16 s, 300 globulars, two renders a frame | 74.9 and 72.5 s | 74.3 and 74.7 s |
| the arm at 400.4 Myr with the groups, 3 994 open clusters | 98.5 and 98.1 s | 98.2 and 98.4 s |

The globulars go through the gather pass of #589, which a frame with the groups runs anyway, with a copy of the
light besides (32 MB at 8 M particles), and the buffer of how many particles each stands for (32 MB, made once
for the take). A cluster seen close draws tens of thousands of stars, a few percent of what a frame inside a disk
draws. The open clusters cost the groups' CPU work at a moment twice over, a few milliseconds when the take's
time moves.

## What is left

- **CUDA** (#592): the gather pass, the many stars of a globular and the open clusters' members. The CUDA engine
  refuses the clusters until then.
- **The open clusters are of the take's associations**: a take whose stored frames are far apart has fewer young
  stars written between them, and its clusters become clusters as its members are born, by degrees.
- **A globular's stars are one population's**: old, from its particle's age. Real clusters have their own red
  giants and horizontal branch, bluer and redder than a field of the same age.
- **Inside a globular's core** the glow is even: past 2.2 kernel lengths its stars stop, and the core is the
  glow's.
