/// Barnes-Hut traversal and integration in Metal Shading Language.
enum BarnesHutShaders {
    static let source = """
        #include <metal_stdlib>
        using namespace metal;

        // What is outside `#if defined(__METAL_VERSION__)` is shared with the CUDA engine, which
        // compiles it through cuda/include/msl_compat.h (docs/notes/one-kernel-source.md): the
        // massive particles' kernels (#274) and the light tracers' (#275).
        #if defined(__METAL_VERSION__)
        #define SHARED static
        #define SHARED_CONSTANT constant
        #endif

        struct BHNode {
            float4 comMass;
            // Width squared, then the range start and the signed count carried as bit
            // patterns rather than as values: a float cannot count past 16 777 216, and a
            // tree over more particles than that rounded its leaf starts and read past the
            // end of `order`. Positive is a child count, negative a leaf's particle count.
            float4 packed;
        };

        SHARED int bhRange(BHNode node) { return as_type<int>(node.packed.y); }
        SHARED int bhSignedCount(BHNode node) { return as_type<int>(node.packed.z); }

        struct HaloGPU {
            float4 centerBefore;
            float4 centerAfter;
            float4 shape;
        };

        struct BHParams {
            uint particleCount;
            uint haloCount;
            float timeStep;
            float openingAngleSquared;
            float softeningSquared;
            float gravitationalConstant;
            /// First particle of the piece being dispatched.
            uint chunkStart;
            float _pad1;
        };

        // profile 0 is Plummer, 1 is Hernquist. Mass already carries the gravitational constant.
        SHARED float3 haloAcceleration(float3 offset, float mass, float scale, uint profile) {
            if (profile == 0u) {
                float d2 = dot(offset, offset) + scale * scale;
                return -mass * offset / (d2 * sqrt(d2));
            }
            float r = max(length(offset), 1e-6f);
            float s = r + scale;
            return -mass * offset / (r * s * s);
        }

        SHARED float3 halos(float3 position, constant HaloGPU *list, uint count, bool after) {
            float3 total = float3(0.0f);
            for (uint h = 0; h < count; ++h) {
                float3 center = after ? list[h].centerAfter.xyz : list[h].centerBefore.xyz;
                total += haloAcceleration(
                    position - center, list[h].shape.x, list[h].shape.y, uint(list[h].shape.z));
            }
            return total;
        }

        // Half kick with the acceleration left over from the previous step, then drift. The tree
        // is rebuilt from the drifted positions before the second half kick.
        SHARED void massiveKickDrift(device float3 *positions, device float3 *velocities,
                                     device const float3 *accelerations, constant BHParams &p,
                                     uint i) {
            if (i >= p.particleCount) { return; }
            float3 v = velocities[i] + accelerations[i] * (p.timeStep * 0.5f);
            velocities[i] = v;
            positions[i] += v * p.timeStep;
        }

        SHARED void massiveKick(device float3 *velocities, device const float3 *accelerations,
                                constant BHParams &p, uint i) {
            if (i >= p.particleCount) { return; }
            velocities[i] += accelerations[i] * (p.timeStep * 0.5f);
        }

        struct DiskCooling {
            // xyz centre of the disk, w the dispersion it may not be cooled below, as a
            // fraction of the local circular speed.
            float4 center;
            // xyz how fast the whole galaxy is moving, w the share of the gap closed per step.
            float4 motion;
            // xyz the axis the disk turns about, measured from the disk itself every time
            // the tree is rebuilt. It carries the sense of rotation in its direction, so
            // there is no separate spin sign; w is unused.
            float4 axis;
            // Radial and vertical reach, beyond which the material is no longer disk.
            float4 reach;
        };

        // Sheds the random motion a disk picks up, which is the one thing that keeps its arms.
        //
        // A disk of stars alone can only heat. Each spiral it raises stirs it further, the
        // Toomre parameter climbs past the point where anything can be amplified, and within a
        // gigayear the galaxy is a smooth spheroid. Real disks escape that because their gas
        // radiates the motion away and forms new stars on circular orbits faster than the
        // spirals heat them. There is no gas here, so the effect goes in directly: pull each
        // particle a little towards the circular orbit it would be on.
        //
        // The speed of that orbit is not tabulated. The solver has just worked out the force
        // on this particle, and a circular orbit is what balances it, so v = sqrt(|a_r| r)
        // reads straight out of the field, self-consistent with whatever mass is really there.
        //
        // Only material still in the disk is touched. A tidal tail is gas and stars thrown
        // clear, on no circular orbit at all, and cooling it would quietly erase the very
        // thing an encounter is watched for.
        SHARED float3 bhCool(float3 position, float3 velocity, float3 acceleration,
                             DiskCooling disk) {
            float damping = disk.motion.w;
            if (damping <= 0.0f) { return velocity; }

            float3 axis = disk.axis.xyz;
            float3 offset = position - disk.center.xyz;
            float height = dot(offset, axis);
            float3 inPlane = offset - axis * height;
            float radius = length(inPlane);
            if (radius < 1e-3f) { return velocity; }

            // Fades out rather than stopping at an edge, or the disk would gain a ring where
            // the cooling ends.
            float radial = 1.0f - smoothstep(disk.reach.x, disk.reach.y, radius);
            float vertical = 1.0f - smoothstep(disk.reach.z, disk.reach.w, abs(height));
            float weight = damping * radial * vertical;
            if (weight <= 0.0f) { return velocity; }

            float3 outward = inPlane / radius;
            float inward = -dot(acceleration, outward);
            if (inward <= 0.0f) { return velocity; }
            float speed = sqrt(inward * radius);

            float3 along = cross(axis, outward);
            float3 target = disk.motion.xyz + along * speed;

            // Cooling all the way to a circular orbit is not what gas does and not what a
            // disk survives: below a Toomre parameter of one it fragments into clumps, which
            // is exactly what happened when this pulled the whole way. The random motion
            // decays towards the dispersion the disk is meant to hold and stops there.
            float3 peculiar = velocity - target;
            float random = length(peculiar);
            float floorSpeed = disk.center.w * speed;
            if (random <= floorSpeed || random < 1e-6f) { return velocity; }
            float cooled = max(random * (1.0f - weight), floorSpeed);
            return target + peculiar * (cooled / random);
        }

        SHARED void massiveDissipate(device const float3 *positions, device float3 *velocities,
                                     device const float3 *accelerations,
                                     device const uint *component, device const uint *galaxy,
                                     constant DiskCooling *disks, constant BHParams &p, uint i) {
            if (i >= p.particleCount) { return; }
            uint kind = component[i];
            // Dark matter has no gas in it; a bulge is held up by the very motion this takes
            // away; and the thick disk is old enough that there is no gas left in it to cool
            // through. Measured on the last of those: cooled along with the thin disk, its
            // median height fell from 0.91 kpc to 0.32 and its outer radius from 25 kpc to 17
            // over three hundred megayears, so the galaxy's soft edge lasted about as long as
            // it took to look away.
            if (kind >= 3u) { return; }
            DiskCooling disk = disks[galaxy[i]];
            if (disk.motion.w <= 0.0f) { return; }
            velocities[i] = bhCool(positions[i], velocities[i], accelerations[i], disk);
        }

        struct SFParams {
            float efficiency;
            float threshold;
            float timeStep;
            float time;
            float gravitationalConstant;
            float compressionBoost;
            float compressionFloor;
            uint seed;
            uint nodeCount;
            float densityShare;
            // Gas particles a cell holds when the density is the gas's own (#561); 0 the leaf's.
            uint gasCell;
            // The width of a cluster of stars born together (#570); 0 one particle at a time.
            float cluster;
            // The most particles a cluster forms, the cubes halved in denser gas; 0 any number.
            float clusterStars;
            // The massive particles: the tracers' chances are followed by as many cube levels.
            uint slots;
        };

        // A unit float from two integers. Per particle and per step, so a knot forming is an
        // independent draw rather than the same particles winning every time.
        SHARED float hashUnit(uint a, uint b) {
            uint h = a * 747796405u + b * 2891336453u;
            h = (h ^ (h >> 16u)) * 2246822519u;
            h = (h ^ (h >> 13u)) * 3266489917u;
            h ^= h >> 16u;
            return float(h) * (1.0f / 4294967296.0f);
        }

        // Whether a gas particle whose chance of forming this step is `chance` stays gas.
        //
        // Each particle on its own draw forms an arm's stars one by one, evenly along the lane,
        // where a real arm carries them in clusters (#570). A rule that sets a cluster's width
        // draws a place first: space is cut into cubes that wide, on a grid moved at random each
        // step, and each cube draws whether a cluster forms in it. In a cube that forms one, a
        // particle forms with a share that falls from one at the cube's centre to nothing at the
        // ball the cube holds; in every other cube nothing forms. The cube's chance is the
        // particle's over the mean of that share over a cube, pi over 15, and the grid's move
        // puts every particle anywhere in its cube with equal odds: a particle's chance of
        // forming is the one it was given, and the rate is the rule's, only gathered. `level`
        // halves the cubes that many times, where the gas is dense enough for a cube to hold
        // more than a cluster's worth. A tracer reads the same cubes, so it joins the cluster of
        // the massive gas around it.
        SHARED bool bhStaysGas(float3 position, uint draw, float chance, float level,
                               constant SFParams &s) {
            if (s.cluster <= 0.0f) { return hashUnit(draw, s.seed) >= chance; }
            float3 moved = float3(hashUnit(0x51ed270bu, s.seed), hashUnit(0x2545f491u, s.seed),
                                  hashUnit(0x7f4a7c15u, s.seed));
            float3 place = position * (exp2(level) / s.cluster) + moved;
            float3 cube = float3(floor(place.x), floor(place.y), floor(place.z));
            float3 off = place - cube - float3(0.5f);
            float share = 1.0f - 4.0f * dot(off, off);
            if (share <= 0.0f) { return true; }
            uint key = uint(int(cube.x)) * 73856093u ^ uint(int(cube.y)) * 19349663u
                     ^ uint(int(cube.z)) * 83492791u ^ uint(level) * 2654435761u;
            float forms = chance * (15.0f / M_PI_F);
            if (hashUnit(key, s.seed ^ 0x85ebca6bu) >= forms) { return true; }
            // A chance past the mean share has its cube form every step: the rest goes to the
            // particles' own.
            return hashUnit(draw, s.seed) >= share * max(forms, 1.0f);
        }

        // How many times a cluster's cube is halved around gas of this density, whose
        // particles weigh `grain` each: until the cluster it forms, a fifth of the cube's gas,
        // is no more than the rule's count. Without it a nucleus, where a cube holds thousands,
        // forms in bursts of hundreds with nothing between them.
        SHARED float bhClusterLevel(float density, float grain, constant SFParams &s) {
            if (s.cluster <= 0.0f || s.clusterStars <= 0.0f || grain <= 0.0f) { return 0.0f; }
            float held = density * s.cluster * s.cluster * s.cluster / grain * (M_PI_F / 15.0f);
            float level = 0.0f;
            while (held > s.clusterStars && level < 6.0f) {
                held *= 0.125f;
                level += 1.0f;
            }
            return level;
        }

        // Light tracers (#187) are not in the tree, so their gas reads the chance of a massive
        // gas particle's leaf: each leaf writes its chance into its gas slots, and -1 into the
        // others. A rule that forms clusters writes the level of the leaf's cubes `slots`
        // further on (#570).
        SHARED void bhWriteChances(device float *slotChances, device const uint *order,
                                   device const uint *component, uint start, uint count,
                                   float chance, float level, constant SFParams &s) {
            for (uint k = 0u; k < count; ++k) {
                slotChances[start + k] = component[order[start + k]] == 2u ? chance : -1.0f;
                if (s.cluster > 0.0f) { slotChances[s.slots + start + k] = level; }
            }
        }

        // Turns gas into stars where it has been compressed, one thread per tree node.
        //
        // The tree already holds the only thing this needs. A leaf is a cell of known width
        // holding known mass, which is a density estimate for free — no neighbour search, no
        // second tree, and it is the same estimator everywhere so a nucleus and a tail are
        // being compared on the same footing.
        //
        // The mass counted is the visible material only. Dark matter is three particles in
        // five and most of a leaf's weight, and none of it is gas: including it would make the
        // rate follow the halo rather than the disk, and would light up the middle of every
        // galaxy from the first step.
        //
        // The rule is Schmidt's. A fixed efficiency per free-fall time, with
        // t_ff = sqrt(3 pi / 32 G rho), so the chance a given gas particle makes its stars in
        // one step goes as the square root of the density around it. Below a threshold nothing
        // forms at all, which is what keeps the outskirts dark: without one the whole disk
        // slowly turns into knots, evenly, which is the opposite of what an encounter shows.
        SHARED void massiveFormStars(device float *formation, device const uint *component,
                                     device const float *mass, device const BHNode *nodes,
                                     device const uint *order, constant SFParams &s,
                                     device const float3 *positions,
                                     device const float3 *velocities, device float *slotChances,
                                     device const float4 *flow, device const uint *cells,
                                     bool leafChances, uint n) {
            if (n >= s.nodeCount) { return; }
            BHNode node = nodes[n];
            // A positive count is a branch; a leaf carries minus the particles it holds.
            if (bhSignedCount(node) > 0) { return; }
            uint count = uint(-bhSignedCount(node));
            if (count == 0u) { return; }
            uint start = uint(bhRange(node));
            if (leafChances) {
                bhWriteChances(slotChances, order, component, start, count, 0.0f, 0.0f, s);
            }
            float width = sqrt(max(node.packed.x, 1e-12f));

            float baryons = 0.0f;
            for (uint k = 0u; k < count; ++k) {
                uint i = order[start + k];
                if (component[i] != 3u) { baryons += mass[i]; }
            }
            float density = baryons / (width * width * width);
            // A leaf is as small as its particles make it, and most of them are stars: its
            // density follows the stellar disk, so a wide disk forms its stars at the nucleus
            // and none along the arms its gas has gathered in (#561). A rule that sets a gas
            // cell reads the unformed gas alone, over the smallest cell around the leaf that
            // holds that many gas particles, summed by the sticky gas's passes before this one:
            // `flow` holds each cell's gas mass and `cells` the cell each node reads.
            if (s.gasCell != 0u) {
                uint cell = cells[n];
                float cellWidthSquared = nodes[cell].packed.x;
                density = flow[cell].w / (sqrt(max(cellWidthSquared, 1e-12f)) * cellWidthSquared);
            }
            if (density < s.threshold) { return; }

            // Density alone gives no burst, and finding that out is the point of the term
            // below. Star formation eats the densest gas first, so by the time an encounter
            // arrives the nucleus has none left and the rate only ever falls — measured on a
            // merger, 40 knots a megayear at the start and 9 at coalescence, with nothing at
            // pericentre. Real mergers burst because tidal torques drive *fresh* gas inward
            // and shock it, and none of that inflow exists here.
            //
            // What can be seen is the shock itself: the convergence of the flow, which is a
            // least-squares trace of the velocity gradient over the leaf's own particles and
            // is what a compression looks like from inside. Made dimensionless against the
            // free-fall rate, so it says how hard the material is being squeezed compared with
            // how hard its own gravity is squeezing it.
            float3 meanPosition = float3(0.0f);
            float3 meanVelocity = float3(0.0f);
            uint baryonCount = 0u;
            for (uint k = 0u; k < count; ++k) {
                uint i = order[start + k];
                if (component[i] == 3u) { continue; }
                meanPosition += positions[i];
                meanVelocity += velocities[i];
                baryonCount += 1u;
            }
            float freeFall = sqrt(s.gravitationalConstant * density);
            float compression = 0.0f;
            if (baryonCount >= 4u && freeFall > 1e-12f) {
                float inv = 1.0f / float(baryonCount);
                meanPosition *= inv;
                meanVelocity *= inv;
                float flux = 0.0f;
                float spread = 0.0f;
                for (uint k = 0u; k < count; ++k) {
                    uint i = order[start + k];
                    if (component[i] == 3u) { continue; }
                    float3 dr = positions[i] - meanPosition;
                    flux += dot(velocities[i] - meanVelocity, dr);
                    spread += dot(dr, dr);
                }
                if (spread > 1e-12f) {
                    // Trace of the velocity gradient. Negative is converging.
                    float divergence = 3.0f * flux / spread;
                    // Above the floor only. Taking the converging half of a noisy estimator
                    // turns its noise into a rate everywhere, which burned a quiescent disk's
                    // whole gas reservoir before its encounter arrived.
                    compression = max(-divergence / freeFall - s.compressionFloor, 0.0f);
                }
            }

            float rate = s.efficiency
                * sqrt(32.0f * s.gravitationalConstant * density / (3.0f * M_PI_F))
                * (s.densityShare + s.compressionBoost * compression);
            float chance = 1.0f - exp(-rate * s.timeStep);
            // The cubes a cluster forms in (#570), halved where this leaf's gas is dense: the
            // gas's own density under a gas cell, the leaf's unformed gas over its volume
            // otherwise.
            float level = 0.0f;
            if (s.cluster > 0.0f && s.clusterStars > 0.0f && chance > 0.0f) {
                float gas = 0.0f;
                float grains = 0.0f;
                for (uint k = 0u; k < count; ++k) {
                    uint i = order[start + k];
                    if (component[i] != 2u || formation[i] < 1e8f) { continue; }
                    gas += mass[i];
                    grains += 1.0f;
                }
                if (grains > 0.0f) {
                    level = bhClusterLevel(s.gasCell != 0u ? density : gas / (width * width * width),
                                           gas / grains, s);
                }
            }
            if (leafChances) {
                bhWriteChances(slotChances, order, component, start, count, max(chance, 0.0f),
                               level, s);
            }
            if (chance <= 0.0f) { return; }

            for (uint k = 0u; k < count; ++k) {
                uint i = order[start + k];
                // Gas only, and only gas that has not already made its stars. Written once
                // and never unwritten, which is what lets one static array replay the whole
                // history of a run.
                if (component[i] != 2u) { continue; }
                if (formation[i] < 1e8f) { continue; }
                if (bhStaysGas(positions[i], i, chance, level, s)) { continue; }
                formation[i] = s.time;
            }
        }

        struct StickyParams {
            // Random motion the gas keeps, the e-foldings a unit of time it loses the rest at,
            // and those it adds each crossing of its cell.
            float soundSpeed;
            float rate;
            float crossing;
            // The widest cell that is a neighbourhood, squared.
            float reachSquared;
            float timeStep;
            // The sound speed that holds a cell of unit gas density up over the length the scene
            // asks: it grows as the density's square root.
            float jeans;
            // Gas particles a cell must hold.
            uint minimum;
            // The nodes a dispatch runs over: every node, or one level of the tree.
            uint first;
            uint end;
        };

        SHARED bool bhUnformedGas(device const uint *component, device const float *formation,
                                  uint i) {
            return component[i] == 2u && formation[i] >= 1e8f;
        }

        // Sticky gas (#401, docs/notes/gas-that-dissipates.md). Real gas cannot pass through
        // itself: where two streams meet they shock and the energy is radiated at once. Gas
        // particles here moved as stars do, so a disk's lanes came apart after an encounter
        // where real ones sharpen. Each cell of the tree is given the mass and the momentum of
        // the unformed gas it holds and where that gas is, leaves first, a thread a node.
        SHARED void gasLeaves(device float4 *flow, device float4 *places, device uint *cells,
                              device const BHNode *nodes, device const uint *order,
                              device const uint *component, device const float *formation,
                              device const float *mass, device const float3 *positions,
                              device const float3 *velocities, constant StickyParams &s,
                              uint gid) {
            uint n = s.first + gid;
            if (n >= s.end) { return; }
            BHNode node = nodes[n];
            if (bhSignedCount(node) > 0) { return; }
            uint count = uint(-bhSignedCount(node));
            uint start = uint(bhRange(node));
            float3 momentum = float3(0.0f);
            float3 weighted = float3(0.0f);
            float total = 0.0f;
            uint gas = 0u;
            for (uint k = 0u; k < count; ++k) {
                uint i = order[start + k];
                if (!bhUnformedGas(component, formation, i)) { continue; }
                float3 moved = velocities[i] * mass[i];
                momentum += moved;
                float3 placed = positions[i] * mass[i];
                weighted += placed;
                total += mass[i];
                gas += 1u;
            }
            flow[n] = float4(momentum, total);
            places[n] = float4(weighted, 0.0f);
            cells[n] = gas;
        }

        // One level of branches, each the sum of its children: dispatched from the deepest up.
        SHARED void gasFold(device float4 *flow, device float4 *places, device uint *cells,
                            device const BHNode *nodes, constant StickyParams &s, uint gid) {
            uint n = s.first + gid;
            if (n >= s.end) { return; }
            int children = bhSignedCount(nodes[n]);
            if (children <= 0) { return; }
            uint first = uint(bhRange(nodes[n]));
            float4 sum = float4(0.0f);
            float4 placed = float4(0.0f);
            uint gas = 0u;
            for (int c = children - 1; c >= 0; --c) {
                sum += flow[first + uint(c)];
                placed += places[first + uint(c)];
                gas += cells[first + uint(c)];
            }
            flow[n] = sum;
            places[n] = placed;
            cells[n] = gas;
        }

        // One level of branches, from the root down: each child's count becomes the cell its
        // gas is held against, itself if it holds enough gas and its parent's otherwise. No
        // leaf has to climb the tree, which keeps no way up.
        SHARED void gasChoose(device uint *cells, device const BHNode *nodes,
                              constant StickyParams &s, uint gid) {
            uint n = s.first + gid;
            if (n >= s.end) { return; }
            uint own = n == 0u ? 0u : cells[n];
            if (n == 0u) { cells[0] = 0u; }
            int children = bhSignedCount(nodes[n]);
            if (children <= 0) { return; }
            uint first = uint(bhRange(nodes[n]));
            for (int c = 0; c < children; ++c) {
                uint child = first + uint(c);
                cells[child] = cells[child] >= s.minimum ? child : own;
            }
        }

        // A thread a leaf. A gas particle meets the *other* gas of its cell as one body, at
        // that gas's centre and mean velocity, and loses the speed it closes on it with beyond
        // the sound speed: an inelastic collision, the black hole's gas's line (holeStepTracer,
        // #334) kept to the line between the two. Held against the mean on every axis, as the
        // hole's is, a disk's own shear across the cell counted as a collision: the layer
        // went flat and the gas drained to the centre (docs/notes/sticky-gas.md). What moves
        // across that line or away is left alone, so a cell that turns loses nothing. Below
        // the sound speed nothing happens, which is all the pressure this gas has. A decay,
        // so it is stable at any step.
        SHARED void gasStick(device float3 *velocities, device const float3 *positions,
                             device const float4 *flow, device const float4 *places,
                             device const uint *cells, device const BHNode *nodes,
                             device const uint *order, device const uint *component,
                             device const float *formation, device const float *mass,
                             constant StickyParams &s, uint gid) {
            uint n = s.first + gid;
            if (n >= s.end) { return; }
            BHNode node = nodes[n];
            if (bhSignedCount(node) > 0) { return; }
            uint count = uint(-bhSignedCount(node));
            uint start = uint(bhRange(node));
            uint cell = cells[n];
            float widthSquared = nodes[cell].packed.x;
            if (widthSquared > s.reachSquared) { return; }
            float4 around = flow[cell];
            float3 placed = places[cell].xyz;
            float width = sqrt(max(widthSquared, 1e-12f));
            // Cold gas that may lose all its motion knots down to the softening, and a string of
            // knots is not a lane. Dense gas keeps the motion that holds it up over a length,
            // the pressure floor the literature gives gas whose clouds it cannot resolve.
            float sound = max(s.soundSpeed, s.jeans * sqrt(around.w / (width * widthSquared)));
            for (uint k = 0u; k < count; ++k) {
                uint i = order[start + k];
                if (!bhUnformedGas(component, formation, i)) { continue; }
                float m = mass[i];
                float3 v = velocities[i];
                float3 x = positions[i];
                float others = around.w - m;
                if (others < 0.5f * m) { continue; }
                float3 apart = x - (placed - x * m) / others;
                float distance = length(apart);
                if (distance < 1e-6f) { continue; }
                float3 line = apart / distance;
                float3 w = v - (around.xyz - v * m) / others;
                float closing = -dot(w, line);
                if (closing <= sound) { continue; }
                float lost = 1.0f - exp(-(s.rate + s.crossing * closing / width) * s.timeStep);
                velocities[i] = v + line * ((closing - sound) * lost);
            }
        }

        SHARED ulong bhSpread(uint value) {
            ulong x = ulong(value) & 0x1FFFFFul;
            x = (x | (x << 32)) & 0x001F00000000FFFFul;
            x = (x | (x << 16)) & 0x001F0000FF0000FFul;
            x = (x | (x << 8)) & 0x100F00F00F00F00Ful;
            x = (x | (x << 4)) & 0x10C30C30C30C30C3ul;
            x = (x | (x << 2)) & 0x1249249249249249ul;
            return x;
        }

        // The particles in Morton order with their mass beside them, so a leaf's direct sum
        // reads one contiguous run rather than two scattered reads per neighbour. Gathered
        // before every force pass rather than once per build: a tree may be reused or built
        // a step behind, and the sum has to see where the particles are now.
        SHARED void massiveGather(device float4 *sorted, device const float3 *positions,
                                  device const float *mass, device const uint *order,
                                  constant BHParams &p, uint slot) {
            if (slot >= p.particleCount) { return; }
            uint i = order[slot];
            sorted[slot] = float4(positions[i], mass[i]);
        }

        // Black holes pull outside the tree. A hole is one particle up to a hundred thousand
        // times heavier than a star; summed through the tree it would be softened at the
        // stars' length and fold into every cell it sits in. Here it pulls on every particle
        // directly at a softening of its own, and takes the exact reaction back, so the pair
        // forces stay equal and opposite. The tree sees it with no mass.
        struct HoleGPU {
            // xyz unused, w the mass times the gravitational constant.
            float4 massG;
            // x the softening squared, y the particle's index as a bit pattern.
            float4 shape;
        };

        SHARED_CONSTANT uint bhHoleLimit = 4;

        // A hole's pull on a particle `d` away from it, and in `back` the particle's on the hole,
        // `weight` being the particle's mass times the gravitational constant.
        SHARED float3 holePair(float3 d, float softeningSquared, float holeMassG, float weight,
                               thread float3 &back) {
            float r2 = dot(d, d) + softeningSquared;
            float inverse = 1.0f / (r2 * sqrt(r2));
            back = d * (weight * inverse);
            return d * (holeMassG * inverse);
        }

        // A thread a particle: the reactions are summed over each SIMD group, then over the
        // threadgroup behind a barrier. `sums` holds bhHoleLimit rows of 32.
        SHARED void holePull(device const float3 *positions, device float3 *accelerations,
                             device const float *mass, device const uint *component,
                             constant HoleGPU *holes, uint holeCount, constant BHParams &p,
                             device float4 *partial, uint i, uint lane, uint group, uint width,
                             uint simdLane, uint simdGroup, threadgroup float3 *sums) {
            bool counted = i < p.particleCount && component[i] != 6u;
            float3 position = counted ? positions[i] : float3(0.0f);
            float3 pulled = float3(0.0f);
            for (uint h = 0; h < holeCount; ++h) {
                float3 back = float3(0.0f);
                if (counted) {
                    float3 d = position - positions[as_type<uint>(holes[h].shape.y)];
                    pulled -= holePair(d, holes[h].shape.x, holes[h].massG.w,
                                       p.gravitationalConstant * mass[i], back);
                }
                back = simd_sum(back);
                if (simdLane == 0) { sums[h * 32u + simdGroup] = back; }
            }
            if (counted) { accelerations[i] += pulled; }
            threadgroup_barrier(mem_flags::mem_threadgroup);
            if (lane != 0) { return; }
            uint groups = (width + 31) / 32;
            for (uint h = 0; h < holeCount; ++h) {
                float3 total = float3(0.0f);
                for (uint g = 0; g < groups; ++g) { total += sums[h * 32u + g]; }
                partial[group * bhHoleLimit + h] = float4(total, 0.0f);
            }
        }

        // The same pull with a thread a block of `width` particles, which adds its block's
        // reactions in the particles' order and needs no barrier: the CUDA engine's, which the
        // CPU target runs too. `partial` holds the same sums a block as above, for holeSettle.
        SHARED void holePullBlock(device const float3 *positions, device float3 *accelerations,
                                  device const float *mass, device const uint *component,
                                  constant HoleGPU *holes, uint holeCount, constant BHParams &p,
                                  device float4 *partial, uint block, uint width) {
            if (block * width >= p.particleCount) { return; }
            uint end = min((block + 1u) * width, p.particleCount);
            float3 sums[bhHoleLimit];
            for (uint h = 0; h < bhHoleLimit; ++h) { sums[h] = float3(0.0f); }
            for (uint i = block * width; i < end; ++i) {
                if (component[i] == 6u) { continue; }
                float3 position = positions[i];
                float3 pulled = float3(0.0f);
                for (uint h = 0; h < holeCount; ++h) {
                    float3 back = float3(0.0f);
                    float3 d = position - positions[as_type<uint>(holes[h].shape.y)];
                    pulled -= holePair(d, holes[h].shape.x, holes[h].massG.w,
                                       p.gravitationalConstant * mass[i], back);
                    sums[h] += back;
                }
                accelerations[i] += pulled;
            }
            for (uint h = 0; h < holeCount; ++h) {
                partial[block * bhHoleLimit + h] = float4(sums[h], 0.0f);
            }
        }

        // One thread: the reactions added up in a fixed order, so a run repeats exactly, and
        // the holes' pull on each other. The analytic halos the tree added are kept.
        SHARED void holeSettle(device const float3 *positions, device float3 *accelerations,
                               constant HoleGPU *holes, uint holeCount, uint groups,
                               device const float4 *partial, constant HaloGPU *haloList,
                               constant BHParams &p, uint gid) {
            if (gid != 0) { return; }
            for (uint h = 0; h < holeCount; ++h) {
                uint index = as_type<uint>(holes[h].shape.y);
                float3 position = positions[index];
                float3 total = float3(0.0f);
                for (uint g = 0; g < groups; ++g) { total += partial[g * bhHoleLimit + h].xyz; }
                for (uint o = 0; o < holeCount; ++o) {
                    if (o == h) { continue; }
                    float3 d = positions[as_type<uint>(holes[o].shape.y)] - position;
                    float r2 = dot(d, d) + max(holes[o].shape.x, holes[h].shape.x);
                    total += d * (holes[o].massG.w / (r2 * sqrt(r2)));
                }
                accelerations[index] = total + halos(position, haloList, p.haloCount, true);
            }
        }

        // One traversal from `position`. A cell is accepted whole when its width subtends less
        // than the opening angle, and opened otherwise; leaves fall back to direct summation.
        //
        // A cell that holds the particle is always opened. Inside a cube the centre of mass can
        // be up to 1.7 widths away, past the 1.11 the angle asks at 0.9, and a particle in the
        // far corner of a lopsided cell took it as one point: a dwarf took the whole root, its
        // own stars with it, and lost its own gravity (#221). A cell holds the particle when its
        // parent does and the particle's Morton `code` has the cell's digit at the cell's level;
        // the stack carries the first half down with each range of siblings. `own` is the
        // walker's Morton slot, which its own leaf's sum skips; a light tracer is in no leaf and
        // passes 0xFFFFFFFF.
        //
        // `quadrupole` adds an accepted cell's quadrupole to its monopole, and `opensHoldingCells`
        // is off only to measure the walk of before #221: function constants on Metal, template
        // parameters on CUDA.
        SHARED float3 bhWalk(float3 position, ulong code, bool inRoot, uint own,
                             device const float4 *sorted, device const BHNode *nodes,
                             device const float4 *moments, float openingAngleSquared,
                             float softeningSquared, float gravitationalConstant,
                             bool quadrupole, bool opensHoldingCells, thread uint &work) {
            float3 total = float3(0.0f);
            // Sibling cells are contiguous, so the stack holds ranges rather than single
            // nodes: one entry per level of the tree instead of one per pending sibling.
            // The old form could hold seven entries per level, so sixty-four slots were
            // already not enough at ten levels — and running out meant silently dropping
            // whole cells, and their mass, out of the sum. An entry packs the next node of
            // the range in the high bits, which leaves room for 2^27 nodes, then whether their
            // parent holds the particle, then how many siblings follow it in the low three.
            int stack[32];
            int top = 0;
            stack[top++] = inRoot ? 8 : 0;

            while (top > 0) {
                int entry = stack[--top];
                int index = entry >> 4;
                int around = entry & 8;
                int following = entry & 7;
                if (following > 0) { stack[top++] = ((index + 1) << 4) | around | (following - 1); }
                BHNode node = nodes[index];
                if (node.comMass.w <= 0.0f) { continue; }
                work += 1;

                float3 offset = node.comMass.xyz - position;
                float distanceSquared = dot(offset, offset) + softeningSquared;
                bool leaf = bhSignedCount(node) <= 0;
                int start = bhRange(node);
                int span = -bhSignedCount(node);
                // Whether this node holds the particle. For a leaf of massive particles it is
                // the leaf whose run of the Morton order holds this slot, so a node may never
                // stand in for itself.
                uint digit = as_type<uint>(node.packed.w);
                bool holdsMe = opensHoldingCells
                    ? around != 0 && uint((code >> (digit >> 3)) & 7ul) == (digit & 7u)
                    : leaf && own >= uint(start) && own < uint(start + span);

                if (!holdsMe && node.packed.x <= openingAngleSquared * distanceSquared) {
                    // Far enough that the centre of mass stands in — for a leaf as much as
                    // for a branch. Summing a distant leaf particle by particle was the
                    // single largest cost in an evolved scene: as the disk concentrates,
                    // leaves at the depth limit grow to hundreds of particles, and every one
                    // of them was being summed in full by every particle that reached it.
                    total += offset
                           * (gravitationalConstant * node.comMass.w
                              / (distanceSquared * sqrt(distanceSquared)));
                    if (quadrupole) {
                        // The next term of the softened potential about the centre of mass.
                        // With softening the trace no longer drops out, so all six are kept.
                        float4 qa = moments[2 * index];
                        float4 qb = moments[2 * index + 1];
                        float3 qr = float3(qa.x * offset.x + qa.w * offset.y + qb.x * offset.z,
                                           qa.w * offset.x + qa.y * offset.y + qb.y * offset.z,
                                           qb.x * offset.x + qb.y * offset.y + qa.z * offset.z);
                        float inverse = 1.0f / distanceSquared;
                        float fifth = inverse * inverse / sqrt(distanceSquared);
                        float radial = 7.5f * dot(offset, qr) * inverse - 1.5f * (qa.x + qa.y + qa.z);
                        total += (offset * radial - 3.0f * qr) * (gravitationalConstant * fifth);
                    }
                } else if (leaf) {
                    work += uint(span);
                    for (int k = start; k < start + span; ++k) {
                        if (uint(k) == own) { continue; }
                        float4 other = sorted[k];
                        float3 d = other.xyz - position;
                        float r2 = dot(d, d) + softeningSquared;
                        total += d * (gravitationalConstant * other.w / (r2 * sqrt(r2)));
                    }
                } else {
                    int first = bhRange(node);
                    int children = bhSignedCount(node);
                    if (children > 0) {
                        stack[top++] = (first << 4) | (holdsMe ? 8 : 0) | (children - 1);
                    }
                }
            }
            return total;
        }

        // One traversal per massive particle, its own pieces of the force pass.
        SHARED void massiveAcceleration(device const float4 *sorted, device float3 *accelerations,
                                        device const BHNode *nodes, device const uint *order,
                                        constant HaloGPU *haloList, constant BHParams &p,
                                        device uint *cost, device const float4 *moments,
                                        device const ulong *codes, bool quadrupole,
                                        bool opensHoldingCells, uint gid) {
            // Dispatched in pieces, so the display has somewhere to get in. One kernel over
            // seven million particles keeps the GPU to itself for the best part of a second
            // and the whole machine feels it.
            uint slot = gid + p.chunkStart;
            if (slot >= p.particleCount) { return; }
            // Threads walk the tree in Morton order, so neighbours in a SIMD group are also
            // neighbours in space and take almost the same path. Traversing in sampling order
            // leaves every lane on a different branch and the divergence dominates the cost.
            uint i = order[slot];
            float3 position = sorted[slot].xyz;
            // The code the tree sorted this particle by.
            ulong code = opensHoldingCells ? codes[slot] : 0ul;
            // What this lane actually does. Divergence inside a SIMD group is the whole
            // question for a cooperative traversal, and it cannot be reasoned about: the
            // group already executes the union of its lanes' paths with the idle ones masked
            // off, so what a shared traversal would buy back is exactly the masking.
            uint work = 0;
            float3 total = bhWalk(position, code, true, slot, sorted, nodes, moments,
                                  p.openingAngleSquared, p.softeningSquared,
                                  p.gravitationalConstant, quadrupole, opensHoldingCells, work);
            accelerations[i] = total + halos(position, haloList, p.haloCount, true);
            cost[slot] = work;
        }

        // A tracer's gas forms its stars at the chance of the massive gas particle just before
        // it in Morton order, almost always in its own cell or the next one. Drawn from the
        // same distribution, tracer gas is equally likely to follow any massive gas particle,
        // so the chances it reads are distributed as theirs are. A tracer's formation time is
        // the w of its position, its kind in the word in the w of its velocity (#238).
        SHARED void tracerFormStars(device float4 *states, device const uint4 *motions,
                                    device const ulong *codes, device const float *frame,
                                    device const float *slotChances, constant SFParams &s,
                                    uint2 counts, uint i) {
            if (i >= counts.x || counts.y == 0u || s.nodeCount == 0u) { return; }
            if (((motions[i].w >> 4) & 7u) != 2u) { return; }
            float4 state = states[i];
            if (state.w < 1e8f) { return; }
            const float resolution = 2097151.0f;
            float3 local = (state.xyz - float3(frame[0], frame[1], frame[2])) * frame[3];
            local = clamp(local, 0.0f, resolution);
            ulong code = (bhSpread(uint(local.x)) << 2) | (bhSpread(uint(local.y)) << 1)
                       | bhSpread(uint(local.z));
            uint low = 0u;
            uint high = counts.y;
            while (low < high) {
                uint middle = (low + high) / 2u;
                if (codes[middle] < code) { low = middle + 1u; } else { high = middle; }
            }
            // Gas is a minority of the tree, dark matter included, so it may be a few slots
            // back. Far from any, there is none to read.
            float chance = -1.0f;
            uint read = 0u;
            for (uint back = 0u; back < 256u && back < low && chance < 0.0f; ++back) {
                read = low - 1u - back;
                chance = slotChances[read];
            }
            for (uint ahead = low; ahead < min(low + 256u, counts.y) && chance < 0.0f; ++ahead) {
                read = ahead;
                chance = slotChances[read];
            }
            if (chance <= 0.0f) { return; }
            // The cubes of the leaf it read, so that it forms in that leaf's clusters (#570).
            float level = s.cluster > 0.0f ? slotChances[s.slots + read] : 0.0f;
            if (bhStaysGas(state.xyz, i | 0x80000000u, chance, level, s)) { return; }
            state.w = s.time;
            states[i] = state;
        }

        // Light tracers (#238) hold a position with the time their stars formed in w, and a
        // velocity with a packed word in w: galaxy in bits 0 to 3, kind in 4 to 6.
        SHARED void tracerDrift(device float4 *states, device const uint4 *motions,
                                constant BHParams &p, uint i) {
            if (i >= p.particleCount) { return; }
            float4 state = states[i];
            state.xyz += as_type<float3>(motions[i].xyz) * p.timeStep;
            states[i] = state;
        }

        struct TracerStepParams {
            uint tracerCount;
            uint haloCount;
            float timeStep;
            float openingAngleSquared;
            float softeningSquared;
            float gravitationalConstant;
            uint chunkStart;
            /// The walk order is sorted a chunk at a time and counts from each chunk's start.
            uint sortChunk;
            uint holeCount;
            /// Zero when no disk is being cooled.
            uint diskCount;
            /// 0 opens the first step, 1 closes this one and opens the next, 2 only writes
            /// the acceleration.
            uint mode;
            uint _pad;
        };

        // A light tracer's whole force pass, fused so it keeps no acceleration of its own: the
        // walk through the massive tree, which no leaf of holds it, the analytic halos and the
        // black holes, then this step's closing half kick, the cooling and the next step's
        // opening half kick, which is what a massive particle gets from the kick, the cooling
        // and the next step's kick and drift. The drift alone is left for the next step.
        SHARED void tracerStep(device float4 *states, device uint4 *motions,
                               device const float4 *sorted, device const BHNode *nodes,
                               device const float4 *moments, device const uint *order,
                               device const float *frame, constant HaloGPU *haloList,
                               constant HoleGPU *holes, device const float3 *massive,
                               constant DiskCooling *disks, constant TracerStepParams &p,
                               device float3 *probe, bool quadrupole, bool opensHoldingCells,
                               uint gid) {
            uint slot = gid + p.chunkStart;
            if (slot >= p.tracerCount) { return; }
            uint i = slot - slot % p.sortChunk + order[slot];
            float3 position = states[i].xyz;
            uint4 motion = motions[i];
            // Placed by the rule the tree sorted by; outside the root it is in no cell at all.
            const float resolution = 2097151.0f;
            float3 local = (position - float3(frame[0], frame[1], frame[2])) * frame[3];
            bool inRoot = all(local >= 0.0f) && all(local <= resolution);
            local = clamp(local, 0.0f, resolution);
            ulong code = (bhSpread(uint(local.x)) << 2) | (bhSpread(uint(local.y)) << 1)
                       | bhSpread(uint(local.z));
            uint work = 0;
            float3 acceleration = bhWalk(position, code, inRoot, 0xFFFFFFFFu, sorted, nodes,
                                         moments, p.openingAngleSquared, p.softeningSquared,
                                         p.gravitationalConstant, quadrupole,
                                         opensHoldingCells, work)
                                + halos(position, haloList, p.haloCount, true);
            for (uint h = 0; h < p.holeCount; ++h) {
                float3 d = position - massive[as_type<uint>(holes[h].shape.y)];
                float r2 = dot(d, d) + holes[h].shape.x;
                float inverse = 1.0f / (r2 * sqrt(r2));
                acceleration -= d * (holes[h].massG.w * inverse);
            }
            if (p.mode == 2u) {
                probe[i] = acceleration;
                return;
            }
            float3 velocity = as_type<float3>(motion.xyz);
            float halfStep = p.timeStep * 0.5f;
            if (p.mode == 1u) {
                velocity += acceleration * halfStep;
                uint kind = (motion.w >> 4) & 7u;
                if (kind < 3u && p.diskCount > 0u) {
                    DiskCooling disk = disks[min(motion.w & 15u, p.diskCount - 1u)];
                    velocity = bhCool(position, velocity, acceleration, disk);
                }
            }
            velocity += acceleration * halfStep;
            motions[i] = uint4(as_type<uint3>(velocity), motion.w);
        }

        struct DrawnDriftParams {
            uint tracerCount;
            /// The massive particles drawn, the halo left out.
            uint massiveCount;
            /// The next step's, whose first half kick the massive particles' line starts with.
            float timeStep;
            float interval;
        };

        // A copy of the drawn particles `interval` past the last step, for a frame between two
        // steps (#310): the straight line the next step's drift takes, the next step's own
        // arithmetic, so a whole step lands on its positions. The solver's buffers are only read.
        SHARED void drawnDrift(device float4 *drawnStates, device float3 *drawnMassive,
                               device const float4 *states, device const uint4 *motions,
                               device const float3 *positions, device const float3 *velocities,
                               device const float3 *accelerations, constant DrawnDriftParams &p,
                               uint i) {
            if (i < p.tracerCount) {
                // A tracer's velocity is half a kick ahead already.
                float4 state = states[i];
                state.xyz += as_type<float3>(motions[i].xyz) * p.interval;
                drawnStates[i] = state;
                return;
            }
            uint j = i - p.tracerCount;
            if (j >= p.massiveCount) { return; }
            float3 v = velocities[j] + accelerations[j] * (p.timeStep * 0.5f);
            float3 position = positions[j];
            position += v * p.interval;
            drawnMassive[j] = position;
        }

        #if defined(__METAL_VERSION__)

        kernel void bhKickDrift(device float3 *positions [[buffer(0)]],
                                device float3 *velocities [[buffer(1)]],
                                device const float3 *accelerations [[buffer(2)]],
                                constant BHParams &p [[buffer(3)]],
                                uint i [[thread_position_in_grid]]) {
            massiveKickDrift(positions, velocities, accelerations, p, i);
        }

        kernel void bhKick(device float3 *velocities [[buffer(0)]],
                           device const float3 *accelerations [[buffer(1)]],
                           constant BHParams &p [[buffer(2)]],
                           uint i [[thread_position_in_grid]]) {
            massiveKick(velocities, accelerations, p, i);
        }

        kernel void bhDissipate(device const float3 *positions [[buffer(0)]],
                                device float3 *velocities [[buffer(1)]],
                                device const float3 *accelerations [[buffer(2)]],
                                device const uint *component [[buffer(3)]],
                                device const uint *galaxy [[buffer(4)]],
                                constant DiskCooling *disks [[buffer(5)]],
                                constant BHParams &p [[buffer(6)]],
                                uint i [[thread_position_in_grid]]) {
            massiveDissipate(positions, velocities, accelerations, component, galaxy, disks, p, i);
        }

        kernel void bhGasLeaves(device const float3 *velocities [[buffer(0)]],
                                device float4 *flow [[buffer(1)]],
                                device uint *cells [[buffer(2)]],
                                device const BHNode *nodes [[buffer(3)]],
                                device const uint *order [[buffer(4)]],
                                device const uint *component [[buffer(5)]],
                                device const float *formation [[buffer(6)]],
                                device const float *mass [[buffer(7)]],
                                constant StickyParams &s [[buffer(8)]],
                                device float4 *places [[buffer(9)]],
                                device const float3 *positions [[buffer(10)]],
                                uint gid [[thread_position_in_grid]]) {
            gasLeaves(flow, places, cells, nodes, order, component, formation, mass, positions,
                      velocities, s, gid);
        }

        kernel void bhGasFold(device float4 *flow [[buffer(0)]],
                              device uint *cells [[buffer(1)]],
                              device const BHNode *nodes [[buffer(2)]],
                              constant StickyParams &s [[buffer(3)]],
                              device float4 *places [[buffer(4)]],
                              uint gid [[thread_position_in_grid]]) {
            gasFold(flow, places, cells, nodes, s, gid);
        }

        kernel void bhGasChoose(device uint *cells [[buffer(1)]],
                                device const BHNode *nodes [[buffer(2)]],
                                constant StickyParams &s [[buffer(5)]],
                                uint gid [[thread_position_in_grid]]) {
            gasChoose(cells, nodes, s, gid);
        }

        kernel void bhGasStick(device float3 *velocities [[buffer(0)]],
                               device const float4 *flow [[buffer(1)]],
                               device const uint *cells [[buffer(2)]],
                               device const BHNode *nodes [[buffer(3)]],
                               device const uint *order [[buffer(4)]],
                               device const uint *component [[buffer(5)]],
                               device const float *formation [[buffer(6)]],
                               device const float *mass [[buffer(7)]],
                               constant StickyParams &s [[buffer(8)]],
                               device const float4 *places [[buffer(9)]],
                               device const float3 *positions [[buffer(10)]],
                               uint gid [[thread_position_in_grid]]) {
            gasStick(velocities, positions, flow, places, cells, nodes, order, component,
                     formation, mass, s, gid);
        }

        constant bool bhLeafChances [[function_constant(2)]];

        kernel void bhFormStars(device float *formation [[buffer(0)]],
                                device const uint *component [[buffer(1)]],
                                device const float *mass [[buffer(2)]],
                                device const BHNode *nodes [[buffer(3)]],
                                device const uint *order [[buffer(4)]],
                                constant SFParams &s [[buffer(5)]],
                                device const float3 *positions [[buffer(6)]],
                                device const float3 *velocities [[buffer(7)]],
                                device float *slotChances [[buffer(8)]],
                                device const float4 *flow [[buffer(9)]],
                                device const uint *cells [[buffer(10)]],
                                uint n [[thread_position_in_grid]]) {
            massiveFormStars(formation, component, mass, nodes, order, s, positions, velocities,
                             slotChances, flow, cells, bhLeafChances, n);
        }

        kernel void bhTracerFormStars(device float4 *states [[buffer(0)]],
                                      device const uint4 *motions [[buffer(1)]],
                                      device const ulong *codes [[buffer(3)]],
                                      device const float *frame [[buffer(4)]],
                                      device const float *slotChances [[buffer(5)]],
                                      constant SFParams &s [[buffer(6)]],
                                      constant uint2 &counts [[buffer(7)]],
                                      uint i [[thread_position_in_grid]]) {
            tracerFormStars(states, motions, codes, frame, slotChances, s, counts, i);
        }

        kernel void bhGather(device float4 *sorted [[buffer(0)]],
                             device const float3 *positions [[buffer(1)]],
                             device const float *mass [[buffer(2)]],
                             device const uint *order [[buffer(3)]],
                             constant BHParams &p [[buffer(4)]],
                             uint slot [[thread_position_in_grid]]) {
            massiveGather(sorted, positions, mass, order, p, slot);
        }

        kernel void bhHolePull(device const float3 *positions [[buffer(0)]],
                               device float3 *accelerations [[buffer(1)]],
                               device const float *mass [[buffer(2)]],
                               device const uint *component [[buffer(3)]],
                               constant HoleGPU *holes [[buffer(4)]],
                               constant uint &holeCount [[buffer(5)]],
                               constant BHParams &p [[buffer(6)]],
                               device float4 *partial [[buffer(7)]],
                               uint i [[thread_position_in_grid]],
                               uint lane [[thread_index_in_threadgroup]],
                               uint group [[threadgroup_position_in_grid]],
                               uint width [[threads_per_threadgroup]],
                               uint simdLane [[thread_index_in_simdgroup]],
                               uint simdGroup [[simdgroup_index_in_threadgroup]]) {
            threadgroup float3 sums[bhHoleLimit * 32];
            holePull(positions, accelerations, mass, component, holes, holeCount, p, partial, i,
                     lane, group, width, simdLane, simdGroup, sums);
        }

        kernel void bhHoleSettle(device const float3 *positions [[buffer(0)]],
                                 device float3 *accelerations [[buffer(1)]],
                                 constant HoleGPU *holes [[buffer(2)]],
                                 constant uint &holeCount [[buffer(3)]],
                                 constant uint &groups [[buffer(4)]],
                                 device const float4 *partial [[buffer(5)]],
                                 constant HaloGPU *haloList [[buffer(6)]],
                                 constant BHParams &p [[buffer(7)]],
                                 uint gid [[thread_position_in_grid]]) {
            holeSettle(positions, accelerations, holes, holeCount, groups, partial, haloList, p, gid);
        }

        constant bool bhQuadrupole [[function_constant(0)]];
        // Off only to measure the walk that took a branch around the particle whole (#221).
        constant bool bhOpensHoldingCells [[function_constant(3)]];

        kernel void bhAcceleration(device const float4 *sorted [[buffer(0)]],
                                   device float3 *accelerations [[buffer(1)]],
                                   device const BHNode *nodes [[buffer(2)]],
                                   device const uint *order [[buffer(3)]],
                                   constant HaloGPU *haloList [[buffer(4)]],
                                   constant BHParams &p [[buffer(5)]],
                                   device uint *cost [[buffer(6)]],
                                   device const float4 *moments [[buffer(7)]],
                                   device const ulong *codes [[buffer(10)]],
                                   uint gid [[thread_position_in_grid]]) {
            massiveAcceleration(sorted, accelerations, nodes, order, haloList, p, cost, moments,
                                codes, bhQuadrupole, bhOpensHoldingCells, gid);
        }

        kernel void bhTracerDrift(device float4 *states [[buffer(0)]],
                                  device const uint4 *motions [[buffer(1)]],
                                  constant BHParams &p [[buffer(2)]],
                                  uint i [[thread_position_in_grid]]) {
            tracerDrift(states, motions, p, i);
        }

        kernel void bhTracerStep(device float4 *states [[buffer(0)]],
                                 device uint4 *motions [[buffer(1)]],
                                 device const float4 *sorted [[buffer(2)]],
                                 device const BHNode *nodes [[buffer(3)]],
                                 device const float4 *moments [[buffer(4)]],
                                 device const uint *order [[buffer(5)]],
                                 device const float *frame [[buffer(6)]],
                                 constant HaloGPU *haloList [[buffer(7)]],
                                 constant HoleGPU *holes [[buffer(8)]],
                                 device const float3 *massive [[buffer(9)]],
                                 constant DiskCooling *disks [[buffer(10)]],
                                 constant TracerStepParams &p [[buffer(11)]],
                                 device float3 *probe [[buffer(12)]],
                                 uint gid [[thread_position_in_grid]]) {
            tracerStep(states, motions, sorted, nodes, moments, order, frame, haloList, holes,
                       massive, disks, p, probe, bhQuadrupole, bhOpensHoldingCells, gid);
        }

        kernel void bhDrawnDrift(device float4 *drawnStates [[buffer(0)]],
                                 device float3 *drawnMassive [[buffer(1)]],
                                 device const float4 *states [[buffer(2)]],
                                 device const uint4 *motions [[buffer(3)]],
                                 device const float3 *positions [[buffer(4)]],
                                 device const float3 *velocities [[buffer(5)]],
                                 device const float3 *accelerations [[buffer(6)]],
                                 constant DrawnDriftParams &p [[buffer(7)]],
                                 uint i [[thread_position_in_grid]]) {
            drawnDrift(drawnStates, drawnMassive, states, motions, positions, velocities,
                       accelerations, p, i);
        }
        #endif
        """
}
