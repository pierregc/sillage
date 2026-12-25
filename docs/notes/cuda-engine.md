# The CUDA engine (#273)

The hires engine's CUDA twin for rented NVIDIA GPUs (#269), written and tested without one in
phase 1. #273 laid the frame the next steps build in: the C API, the Swift module over it, the
build for the GPU and for the CPU target, and the tree builder, the first engine in it. #274
added the solver of the massive particles, #275 its light tracers, #276 the renderer's particle
passes, #277 its post-processing and a first command that draws frames of a take, and #278 the
full pass of a hires on Linux, #336 the black hole close up, and #378 the pass that writes a
take, so a scene runs whole on Linux, which have sections of their own
([the massive particles](#the-massive-particles-solver-274),
[the light tracers](#the-light-tracers-275), [the particle passes](#the-renderers-particle-passes-276),
[the post-processing and the stills](#the-post-processing-and-the-stills-277),
[the full pass](#the-full-pass-278), [the pass that writes a take](#the-pass-that-writes-a-take-378),
[the black hole close up](#the-black-hole-close-up-336)). [Every test that waits for a GPU](#what-waits-for-a-gpu-283)
is listed at the end, for #283.
How a kernel's text is shared with Metal is in [one-kernel-source.md](one-kernel-source.md); this
note is how the CUDA side around it is built, run and tested.

## Layout

| where | what |
| --- | --- |
| `cuda/include/sillage_cuda.h` | the C API: statuses and errors, contexts, buffers, pinned memory; includes one header a domain at its end |
| `cuda/include/sillage_cuda_tree.h` | the tree builder's calls |
| `cuda/include/module.modulemap` | the C API as the Swift module `CSillageCUDA` |
| `cuda/src/engine.h` | what the files of `cuda/src` share behind the API: `sc_context`, `sc_buffer`, `fail`, `check`, `allocate`, `pointer` |
| `cuda/src/context.cu` | errors, contexts, buffers and pinned memory |
| `cuda/src/tree.cu` | the 20 tree entry points, their launches and the tree's calls |
| `cuda/include/sillage_cuda_solver.h`, `cuda/src/solver.cu` | the solver's calls, its 15 entry points and their launches: the massive particles' 8 (#274), the light tracers' 3 (#275), the sticky gas's 4 (#447) |
| `cuda/include/sillage_cuda_render.h`, `cuda/src/render.cu` | the renderer's calls, the 13 entry points of its particle passes and their launches (#276) |
| `cuda/include/sillage_cuda_post.h`, `cuda/src/post.cu` | the post-processing's calls, the 8 entry points of its kernels and the pack into 8-bit bytes (#277) |
| `cuda/src/kernels.cu` | every library's MSL in one unit, for the checks (#281) |
| `cuda/tests/*.cu` | the C tests of the CPU target (`compat`, `tree_fixture`, `tree_entries`, `solver_fixture`, `render_passes`, `raster_probe`, `post_passes`) |
| `Sources/SillageCUDA/` | the Swift: `CUDAContext` and `CUDAError`, `CUDABuffer` and `CUDAHostMemory`, `CUDATreeBuilder`, `CUDABarnesHutSolver` and `CUDALightTracerStore`, `CUDARenderer`, `CUDAPost`, `CUDATakeStills`, `PNG`, `CUDAStillChecks` |
| `Sources/sillage-cuda/` | the command on Linux (#277) |
| `Tests/SillageCUDATests/` | the Swift tests, run on Linux |

**A new domain** (#274's solver, #276's renderer) takes files of its own, so that two tickets
working at once meet on one line each: `cuda/include/sillage_cuda_<domain>.h`, included at the
end of `sillage_cuda.h`; `cuda/src/<domain>.cu`; `Sources/SillageCUDA/CUDA<Domain>.swift`;
`Tests/SillageCUDATests/CUDA<Domain>Tests.swift`; its lines in `cuda/kernels.txt`, which are
already apart by library. Nothing else needs to change: `cuda/build.sh` and `scripts/linux.sh`
take every `cuda/src/*.cu` and every Swift file of the module and its tests.

## The C API

- **Plain C**, so that Swift imports it as it is and no C++ type crosses it. Handles are opaque
  (`sc_context`, `sc_buffer`, `sc_tree`); every call is `sc_<domain>_<verb>`.
- **Nothing is thrown.** A call returns an `sc_status`: `SC_OK`, `SC_INVALID_ARGUMENT`,
  `SC_OUT_OF_MEMORY`, `SC_NO_DEVICE`, `SC_CUDA_ERROR` (the runtime's error, named in the
  message) or `SC_GPU_ONLY` (the CPU target cannot run it). The message of the last failure on
  the calling thread is `sc_last_error()`. In Swift every failure is a `CUDAError` with a
  `code` and that message.
- **A context a device.** Work goes to the device's default stream, in the order it is asked;
  a call returns once its work is queued, and a download waits for it.
  `sc_context_synchronize` (`CUDAContext.synchronize()`) waits for everything and reports an
  error a kernel left behind. Several streams can come with several GPUs (#280).
- **Buffers** are device memory, zeroed when made as Metal's are, never empty underneath (a
  kernel may be handed one it does not read), with lengths and offsets in bytes. Uploads,
  downloads, fills and copies check their range and refuse what does not fit. A buffer an engine
  owns, such as the tree's nodes, reaches Swift as a borrowed `CUDABuffer` its owner frees.
- **Pinned host memory** (`CUDAHostMemory`) for the large transfers of the next steps.
- **Swift sees no C type.** `SillageCUDA` imports `CSillageCUDA` with `internal import`, so the
  command and the next modules use Swift types only.

## What an entry point does, and what the shared MSL does

The shared MSL does the work, all of it: the arithmetic, the loops over a level or a node, the
barriers, the warp functions, the atomics. A CUDA entry point, of the Metal kernel's name, only
gives the shared function what Metal's attributes give it:

| Metal | CUDA entry point |
| --- | --- |
| `thread_position_in_grid` | `blockIdx.x * blockDim.x + threadIdx.x` |
| `threads_per_grid` | `gridDim.x * blockDim.x` |
| `threadgroup_position_in_grid` | `blockIdx.x` |
| `thread_index_in_threadgroup` | `threadIdx.x` |
| `simdgroup_index_in_threadgroup`, `thread_index_in_simdgroup` | `threadIdx.x / 32`, `threadIdx.x % 32`: a warp is a SIMD group of 32 lanes |
| `simdgroups_per_threadgroup` | `blockDim.x / 32` |
| `threadgroup T name[n]` | `__shared__ T name[n]`, declared in the entry point |
| `constant T &p [[buffer(k)]]` | `T p`, by value |
| `device T *x [[buffer(k)]]` | `T *x` |

A launch goes through `SILLAGE_LAUNCH` and is checked with `cudaGetLastError` (`LAUNCH` in
`tree.cu`). `dispatchThreadgroups(groups, width)` is `<<<groups, width>>>`;
`dispatchThreads(count)` is `<<<ceil(count / width), width>>>`, and the shared function's own
`if (i >= p.count) return;` stops the threads a whole block adds past the count. The tree's
shapes are `GPUTreeBuilder.swift`'s:

| kernels | grid | block |
| --- | ---: | ---: |
| `gtReset`, `gtRoot`, `gtCloseLevel` | 1 | 32 |
| `gtBounds` | 512 | 256 |
| `gtMorton`, `gtGather` | count / 256 | 256 |
| `gtRadixCount`, `gtRadixScatter` | tiles of 2,048 keys | 256 |
| `gtScanReduce`, `gtScanDown` | blocks of 1,024 table entries | 256 |
| `gtScanTop` | 1 | 1,024 |
| `gtSplit`, `gtLeafSums`, `gtFold`, `gtNormalize`, `gtFoldMoments`, `gtSmoothing`, `gtSpacing*` | 1,024 | 256 |

Eight radix passes of eight bits, ping-ponging between the codes and a spare; one split and one
level closed a depth; the folds from the deepest level up. A tree that runs out of nodes raises
its flag, the mass passes stop, `sc_tree_grow` doubles the node buffers and the build runs
again, as on Metal.

**No FMA contraction** anywhere in `cuda/src`: `--fmad=false` for `nvcc`, `-ffp-contract=off` for
the CPU target, as Metal builds the tree with `mathMode = .safe`. The tree's PTX holds no fused
multiply-add but the ones inside CUDA's own `powf`, which the smoothing lengths call and which
the tolerance on lengths already covers. A later file whose Metal twin contracts would say so in
its own flags.

## Building

```
cuda/build.sh [gpu] [cpu] [libs]
```

- `gpu`: every file of `cuda/src` and `cuda/tests` with `nvcc` for sm_120, compile only, and
  no double precision instruction in the PTX (#281).
- `cpu`: `cuda/src` with a host compiler through `cuda_cpu.h` (`-O2 -ffp-contract=off -fPIC
  -Wall -Wextra -Werror`) into `.build/cuda/lib/libsillagecuda_cpu.a`, then every C test linked
  against it and run.
- `libs`: the two libraries the Swift links, in `.build/cuda/lib`, from every file of `cuda/src`
  but `kernels.cu`, which defines nothing: `libsillagecuda_cpu.a`, and,
  where `nvcc` is, `libsillagecuda.a` for sm_86 (RTX 30 series, A40), sm_89 (RTX 4090, L40S)
  and sm_120 (RTX 5090) with PTX for what comes after (`-std=c++17 -O3 --fmad=false`). CUDA 12.8
  or later, for sm_120; the build refuses an older one. An A100 (8.0) would need sm_80 added,
  which nothing plans ([gpu-rental.md](gpu-rental.md)).

`NVCC`, `CXX` and `CUDA_OUT` choose the compilers and the output. Installing `nvcc` is in
[one-kernel-source.md](one-kernel-source.md); this ticket's session ran it unpacked from the
packages, as that note describes for a session that may not install them.

`scripts/linux.sh` runs `cuda/build.sh libs`, builds `SillageCUDA` (`libSillageCUDA.so`) over
`SillageCore` and, since the solver shares its step with Metal's (#274), `SillageRender`, and adds `Tests/SillageCUDATests` to the tests (`scripts/linux.sh test-cuda` runs
them alone). It links the GPU library when it
was built and `nvidia-smi` lists a GPU, the CPU one otherwise, and says which;
`SILLAGE_CUDA_TARGET=gpu` or `cpu` chooses. The CUDA runtime goes in statically
(`cudart_static`), so a box needs only its driver.

On the Mac, `./scripts/dev.sh check` (also `./scripts/dev.sh cuda`) typechecks `SillageCUDA`,
strict concurrency included, and its tests against `sillage_cuda.h`, plain C, with no CUDA and
no library; `scripts/kernel-check.sh` compiles every file of `cuda/src` against the shared MSL.
A shared function whose signature changes, or a C call the Swift no longer matches, fails there.

The GitHub workflow runs `cuda/build.sh gpu libs` with `nvcc` 13.5 in its `cuda` job, and the
CPU target's C tests with `g++` and `clang++`; its `swift-cuda` job runs the Swift tests of the
CPU target (`scripts/linux.sh tool test-cuda`), where there is no `nvcc` and the CPU library is
linked, with ffmpeg and `sillage-cuda check` since #278 ([no-ci.md](no-ci.md)).

## The CPU target

The same files built by a host compiler, through `cuda_cpu.h`: a launch is a loop over the blocks
and their threads, one thread after another, so it is exact on small inputs and never fast. Its
launch keeps the thread's position in `thread_local` variables, so the Swift tests, which run in
parallel, can launch from several threads at once.

**What it cannot run**: block barriers and warp functions. Of the tree's 20 kernels, 7 use them
and are `cuda gpu-only` in `cuda/kernels.txt`: `gtBounds`, the radix sort's five
(`gtRadixCount`, `gtScanReduce`, `gtScanTop`, `gtScanDown`, `gtRadixScatter`) and `gtSplit`.
They sit under `#if !defined(SILLAGE_CPU)`, and the phases that need them (bounds, sort, nodes)
return `SC_GPU_ONLY` there. The 13 others are `cuda`: they run on both.

**Its tree.** In place of those seven, `CUDATreeBuilder` builds the CPU's own `BarnesHutTree`
over the positions and lays it out with `sc_tree_upload`, as the cells phases leave a GPU build:
its cells in the level order (`BarnesHutTree.levelOrdered`) with no mass yet, their level starts
(`BarnesHutTree.levelStarts`), its order, and the frame its codes were taken in
(`BarnesHutTree.frame`), the counters set as a build sets them. The masses, the moments, the
smoothing lengths and the spacing records then come from the CUDA entry points, the shared MSL
run on the CPU, so the next steps can run their own kernels over a real tree. A tree of more
nodes than the capacity raises the overflow flag, and the grow-and-build-again loop is the GPU's.
`sortOrder` (the light tracers' walk order) takes a stable sort of the same Morton codes on the
CPU target (#275).

## Tests

**Now, in every Linux check and on every push**, on the CPU target:

The solver's settings (`BarnesHutHost.treeReuse`, `forceChunk`, the tracers' sort) are global.
The suites that move them or run a solver (`CUDA solver`, `CUDA full pass`, `CUDA take pass`,
`CUDA explore`) carry the `.solverSettings` trait, which holds those settings for one test at a
time across them: without it, a test of the solver's suite moved the tree's reuse under a full
pass running beside it, which then drifted from its massive pass or resumed to other bytes
(#441).

- `cuda/tests/tree_entries.cu`, with `g++` and `clang++`: on the fixture tree of 20,000
  particles, `gtReset`, `gtRoot`, `gtMorton` and `gtCloseLevel` launched one by one (the frame
  and the order to the bit); through the C API over the fixture's cells, the masses, moments and
  levels to the bit, the lengths within 1e-6 and the spacing links to the bit, with a node
  capacity that fits and with one of 1,000 that has to grow twice; a build that needs the
  barriers refused with `SC_GPU_ONLY`, a second device refused, an upload past a buffer's end
  refused.
- `CUDA context` (5 tests): the target and its device, a device that is not there, buffers
  zeroed, uploaded, downloaded, filled and copied, ranges refused with their message, an empty
  buffer, pinned memory both ways.
- `CUDA tree` (13 tests run here): the tree equal to `BarnesHutTree` through
  `BarnesHutTree.compare` (the comparison `GPUTreeBuilder` now reads its Metal buffers through)
  on `GPUTreeTests`' sets, 200 k disk and merged core, duplicates, 1, 17 and 2,049 particles,
  with and without quadrupoles; the merged core at the depth ceiling; the overflow path; a tree
  laid out with its masses by `sc_tree_upload`; the fixture tree (order, cells, masses, moments,
  frame and levels to the bit, lengths to 1e-6, spacing links to the bit), and the same lengths
  from the cells alone; the lengths and spacing records the CPU works out from its own tree, at
  100 k; a chunk's Morton order; the phases the CPU target leaves to a GPU, and its Morton codes.

**Written now, run on a GPU in #283**, each skipped on the CPU target with "needs an NVIDIA GPU
and libsillagecuda.a: #283 runs it":

- `aMergerAtTheStart`: a 500 k merger at t = 0, sampled on the box (`RestrictedSolver`): the
  tree to the bit, and the lengths and spacing records against the CPU's.
- `aMergerAfter200Steps`: the same merger 200 steps in, read from a take of a Metal run named
  by `SILLAGE_CUDA_TREE_TAKE` (its last frame, so no CUDA solver is needed); written on the Mac
  and shipped with the box's data.
- `theMassiveParticlesOfADump`: the 5 M massive particles of #283's 8 M walk dump,
  `massive.bin` of the folder named by `SILLAGE_CUDA_TREE_DUMP`
  ([cuda-walk-spike.md](cuda-walk-spike.md)).
- `theBuildIsTimed`: the build at 2 M and 5 M, the median of ten after a first one, printed on a
  `CUDATREE` line against 11 ms on the M4 Max at 5 M ([gpu-tree.md](gpu-tree.md)); positions from
  the dump when it holds enough, sampled otherwise.

And on a GPU, the tests of the first list run through the real kernels: the 20 entry points,
the radix sort and the split, on the same sets, the fixture tree and the overflow path. #283
runs `scripts/linux.sh check` on the box first, with both variables set.

## What #273 measured

- **`nvcc` 13.5 compiles it all at once**: the 20 entry points and the C API, for sm_120 with no
  double precision instruction, and the library for sm_86, sm_89 and sm_120 with PTX, about 20
  seconds of compiling here. The PTX has the barriers, shuffles, ballots and atomics where Metal
  has its barriers, SIMD functions and atomics (`gtScanTop` 9 barriers and 30 shuffles,
  `gtRadixCount` 2 barriers and 18 ballots, `gtSplit` 12 shuffles and 17 atomics).
- **No line of the tree's MSL changed**, and nothing went into `msl_compat.h`: the entry points
  compile against the shared functions as #281 left them.
- **On the CPU target the 13 kernels give Metal's bits** on the fixture tree, lengths aside
  (none past 1e-6), with `g++` 13.3 and `clang++` 18.1.
- **The Swift tests of the CPU target take about two seconds.** With the GPU library and no
  driver, every call returns `SC_NO_DEVICE` or `SC_CUDA_ERROR` with the runtime's message, and
  nothing crashes.

## The massive particles' solver (#274)

`MetalBarnesHutSolver` on CUDA, first without its light tracers: a scene's massive particles stepped as
the Mac steps them, with the analytic or live halos, the black holes, star formation, the cooling
disks and dissipation, saved and resumed to the bit. Nothing of it is a copy. The kernels are the
shared MSL of `BarnesHutShaders`; the order of a step and the CPU work around it are portable
Swift that both solvers run. #275 adds the light tracers to it, #278 steps it in the full pass.

| where | what |
| --- | --- |
| `Sources/SillageRender/BarnesHutShaders.swift` | the eight massive kernels' work in shared functions, and the three tracer kernels' since #275 |
| `Sources/SillageRender/BarnesHutRecords.swift` | the Swift mirrors of the structs those kernels read |
| `Sources/SillageRender/BarnesHutHost.swift` | the solver's CPU side: counts, masses, black holes, centres, disk frames, cooling disks, pass parameters, settings, a checkpoint's state |
| `Sources/SillageRender/BarnesHutStep.swift` | the step, the seed of a new solver and the restart of a restored one; `BarnesHutPass`, `BarnesHutPasses` |
| `cuda/include/sillage_cuda_solver.h`, `cuda/src/solver.cu` | the eight CUDA entry points and a C call a pass |
| `Sources/SillageCUDA/CUDABarnesHutSolver.swift` | the CUDA solver: its buffers, and each pass run |
| `Sources/SillageRender/SolverCheck.swift`, `scripts/solver-compare.py` | the run two engines are compared by, and its scoring |

### One step, two engines

- **`BarnesHutPass`** is one pass of a step: `starFormation`, `tracerStarFormation`, `drift`,
  `gather`, `accelerations(slots)`, `holes`, `kick`, `dissipation(disks)`,
  `tracerStep(mode, pieces, disks)`. An engine runs a pass by switching over it with no
  `default`. **A pass added for Metal is a new case, and `CUDABarnesHutSolver` stops compiling
  until it runs it**, on the Mac too, where `./scripts/dev.sh check` typechecks `SillageCUDA`.
- **`BarnesHutStep`** holds the order, and nothing else decides it: `run` (formation, drift, the
  tree build with the CPU work it leaves room for, the cooling disks, the forces a piece of
  `forceChunk` slots at a time, then the holes, the kick and the dissipation with the last
  piece, then the tracers), `seed` (what a new solver starts from) and `restored` (what a
  solver read back from a checkpoint starts from). When a reused tree gathers, when the tracers
  sort and how the force pass is cut are decided there. **A pass moved in `BarnesHutStep` moves
  for both engines.**
- **`BarnesHutPasses`** is what an engine gives the step: `run(passes)` as one submission,
  `profile(phase, passes)` for the same timed, `buildTree(sortingTracers:meanwhile:profiled:)`,
  and where the CPU reads the massive positions and velocities. Metal encodes `run`'s passes
  into one command buffer, commits and waits, as it did; CUDA queues their launches.
- **`BarnesHutHost`** is the CPU side, moved out of `MetalBarnesHutSolver` as it was: the halo
  centres summed in double a block at a time (`updateHaloCenters`), the disk frames
  (`updateDiskFrames`, `tidalStress`), the cooling disks, the halo list, each pass's parameters,
  star formation's parameters and its draw, the black holes' bookkeeping, the momentum, and
  `SolverState`. It reads the positions through a pointer: Metal's unified memory, or CUDA's
  copy in pinned host memory. The solver's settings (`forceChunk`, `treeReuse`, `leafCapacity`,
  `maximumTreeDepth`, `quadrupole`, `frameSample`, the tidal bounds, the tracers' sort) are its
  statics, which `MetalBarnesHutSolver` forwards under the names they had.

On the Mac nothing changed: the same passes go into the same command buffers in the same order,
profiled or not, and the CPU work still runs between the tree build's commit and its wait.

### The kernels

`bhKickDrift`, `bhKick`, `bhDissipate`, `bhFormStars`, `bhGather`, `bhHolePull`, `bhHoleSettle`
and `bhAcceleration` are `cuda` in `cuda/kernels.txt`: none needs a block barrier or a warp
function, so all eight run on the CPU target. Their work is in `massiveKickDrift`,
`massiveKick`, `massiveDissipate`, `massiveFormStars`, `massiveGather`, `holePull`,
`holeSettle` and `massiveAcceleration`, with `bhWalk`, `halos`, `bhCool`, `hashUnit` and
`bhWriteChances` beside them.

- **The function constants** stay in the Metal part and reach the shared functions as
  arguments: `leafChances` for `massiveFormStars`, `quadrupole` and `opensHoldingCells` for
  `bhWalk` and `massiveAcceleration`. On CUDA they are template parameters of the entry points,
  `bhFormStars<leafChances>` and `bhAcceleration<quadrupole, opensHoldingCells>`: six
  instantiations, each specialised as Metal specialises a pipeline, launched through a function
  pointer the solver picks once.
- **The black holes' pull is the one kernel CUDA runs another way.** On Metal a thread takes a
  particle, sums the reactions over its SIMD group and then over its threadgroup behind a
  barrier (`holePull`). On CUDA a thread takes a block of 256 particles and adds their reactions
  in the particles' order (`holePullBlock`): no barrier, so it runs on the CPU target, and a
  fixed order, so a run repeats. Both call `holePair` for a hole's pull on a particle and its
  reaction, so the arithmetic is written once; both leave four sums a block in `partial`, which
  `holeSettle` adds in the blocks' order on one thread, on both engines.
- **Launches**: blocks of 256 threads over the massive particles or the tree's nodes, blocks of
  64 for the walk as on Metal (#283 times other widths), one thread for `bhHoleSettle`. The
  lists Metal binds as bytes (halos, holes, disks) are staged in small device buffers.
- **Built like the tree**, without FMA contraction or fast math (`--fmad=false`,
  `-ffp-contract=off`), where Metal builds this library with its default fast math. #283 can
  time what contraction buys the walk; a checkpoint written on one NVIDIA model resumes the
  same on another either way, since contraction is the compiler's choice and not the GPU's. The
  PTX holds 12 entry points, no barrier and no double precision instruction.

### The C API and `CUDABarnesHutSolver`

`sillage_cuda_solver.h` is a call a pass (`sc_solver_form_stars`, `_kick_drift`, `_gather`,
`_accelerations`, `_holes`, `_kick`, `_dissipate`) over buffers the caller owns. A pass takes
its parameters as the bytes of the struct the MSL reads (`BHParams`, `SFParams`) and its lists
as the bytes of their elements (`HaloGPU`, `HoleGPU`, `DiskCooling`), which Swift fills as it
fills Metal's; a size other than the MSL's is refused, and `KernelSourceTests` holds the Swift
mirrors to the sizes `cuda/src/kernels.cu` asserts.

`CUDABarnesHutSolver` conforms to `Solver` and `BarnesHutPasses`. What the hires loop reads of
it: `positions` and `formation` (device buffers), `centers`, `diskFrames`, `time`, and
`writeSmoothing(into:drawn:)` from its own tree.

- **The CPU work overlaps the build.** `buildTree` copies the massive positions, and the
  velocities when a disk cools, to pinned host memory once the drift has landed, queues the tree
  build, and runs the shared CPU work on the copy while the device builds.
- **Errors.** A pass cannot throw through the shared step, so the solver keeps the first
  `CUDAError` in `failure` and runs nothing after it; `advance(steps:)` steps and throws it.
- **Checkpoints** are the Metal solver's files (#240): `state` is the host's `SolverState`,
  `writeParticles(to:)` downloads and writes the positions, the velocities and the formation
  times 256 MB at a time, `restore(_:from:)` reads them back, takes the counters and runs
  `BarnesHutStep.restored`.
- **Deterministic.** No float atomic feeds the motion: the only sums over particles on the
  device are the holes' reactions, added a block at a time and the blocks in a fixed order. The
  halo centres are summed in double in fixed blocks on the CPU. No fast math.
- **The massive set.** A sample drawn on Linux is the Mac's to rounding and not to the bit
  ([linux-build.md](linux-build.md)), so a run compared with Metal, and the full pass (#278),
  read the massive particles the Mac sampled, `massive.bin` (`RunCheckpoint.massiveSet()`).
  `init(context:scene:)` samples here, for tests and timings.
- **The light tracers** come in front of the massive particles in `positions` and
  `velocities`, as on Metal: `sc_solver_config.first` and `leaf_chances` are there for them.
  #275 runs their three passes ([below](#the-light-tracers-275)).

### On the CPU target

The whole step runs, slowly: the tree is the CPU's `BarnesHutTree` laid out by `sc_tree_upload`,
now with its sorted Morton codes, which the walk reads to open the cells around a particle. A
tree kernel that strides over the nodes gives each node to one thread whatever the grid, so the
CPU target launches one block of them where a GPU launches 1,024: the same nodes to the bit, and
a step of 20,000 particles went from 168 ms to 52.
A step of scene-0031 at 20 k, 49,999 particles with their live halos, takes 0.21 s there: 2,000
steps in seven minutes.

### Tests

**Now, in every Linux check and on every push**, on the CPU target (16 s for the three CUDA
suites):

- `cuda/tests/solver_fixture.cu`, with `g++` and `clang++`: `bhWalk` and `halos` from the MSL
  text over the walk fixture of #281, 1,000 tracers through a tree of 5,012 massive particles.
  No acceleration past 1e-5 of Metal's, the furthest 1.63e-6 away, 42 with Metal's bits.
- `CUDA solver` (7 tests run here): accelerations against direct summation at 2,000, 3,000 and
  20,000 to the tolerance `accelerationMatchesDirectSummation` holds the Metal solver to (mean
  under 2 %, worst under 15 % at an opening angle of 0.4); a black hole's pull on every particle
  and its reaction, as `aBlackHolePullsDirectlyAndTakesTheReaction`; 200 steps of a merger of
  20,000 with star formation, two cooling disks and dissipation, twice, the same bits, and
  stopped at step 100, saved and resumed in a solver that samples nothing, the same bits at
  step 200; the force pass in pieces of 700 slots, and every pass profiled, the same bits, over
  live halos; a tree reused for two steps, gathered in between, within 0.05 kpc after 20 steps;
  the smoothing lengths from the solver's own tree; a checkpoint of another size or cut short
  refused; a solver check's run written and read back.

**Written now, run on a GPU in #283**, each skipped on the CPU target with "needs an NVIDIA GPU
and libsillagecuda.a: #283 runs it":

- `accelerationMatchesDirectSummationAt500k`: direct summation at 500 k, over the tree its own
  kernels build.
- `aMergerOf500kRepeatsToTheBitAndResumesFromItsCheckpoint`: 200 k drawn and 300 k of live
  halos, 200 steps twice and resumed from step 100.
- `aStepIsTimed` at 2 M and 5 M massive particles: the mean of ten steps, phase by phase, on a
  `CUDASOLVER` line, to set against the M4 Max.

And on a GPU the tests of the first list run through the real tree, the radix sort and the split
among them. One test waits for data instead of a GPU: `aRunStaysWithinWhatChaosPartsTwoMetalRunsBy`
is skipped without the Metal runs of branch `assets/cuda-checks` (below), and #283 runs it on
its box with them, at 20 k and at 500 k.

### Against Metal

Two float machines do not follow a chaotic system to the bit, so the CUDA solver is held to
rounding on one force evaluation, and along a run to how far Metal parts from itself when a
position differs by its last bit.

**The run.** Scene-0031 of 2026-10-30-b at 20 k as a hires steps it: 49,999 particles, 20,000
drawn and 29,999 of the two live halos, step 0.042 (0.198 Myr), opening angle 0.9, quadrupole
on, two cooling disks, 2,000 steps to 395.6 Myr, through the first pericentre (308.6 Myr). The
Mac sampled it once, `massive.bin`, and both engines read that file. Linux builds the same
`SceneConfig` from `scene.json`, with the Mac's step, softening and opening angle to the bit.
The Mac ran Metal over it (identical to the byte twice over), then four more times from positions
a last bit away: one particle moved, three times over (the first drawn, the last drawn, the last
of the halo), and every particle moved. Its runs are on `assets/cuda-checks` (6c74570),
`docs/spikes/cuda-checks/solver/`, with their formats. The CUDA run is the CPU target's.

**One force evaluation**, on the positions of `massive.bin`: the accelerations are within
7.7e-8 of Metal's in the median, 2.4e-7 at the 99th percentile and 2.7e-6 at most, 4.7 % of them
with the same bits. Metal moved by one bit everywhere is 2e-7, 2.4e-6 and 2.1e-5 from itself.

**Particle by particle**, the distance between the two runs' positions of the drawn particles,
in kpc (median, 99th percentile, largest):

| step | CUDA against Metal | Metal, one particle a bit away | Metal, every particle a bit away |
| ---: | --- | --- | --- |
| 1 | 0, 1.5e-8, 3.8e-6 | 0, 0, 9.5e-7 | 1.9e-6, 3.8e-6, 7.6e-6 |
| 10 | 0, 1.9e-6, 5.4e-6 | 0, 0, 9.5e-7 | 1.9e-6, 4.3e-6, 2.4e-5 |
| 100 | 2.4e-7, 7.6e-6, 1.5e-4 | 0, 0, 9.5e-7 | 4.3e-6, 7.3e-5, 5.6e-4 |
| 1,000 | 3.3e-4, 3.2e-3, 0.021 | 1.5e-4, 1.3e-3, 6.9e-3 | 6.3e-4, 5.5e-3, 0.022 |
| 2,000 | 8.1e-3, 0.17, 1.41 | 4.7e-3, 0.086, 0.69 | 0.014, 0.28, 1.45 |

After one step more than half the particles still sit where Metal put them, to the bit. From
there the CUDA run parts from Metal as a Metal run does: further than one particle moved by a
bit, which stays alone for a hundred steps, and less far than every particle moved by a bit.

**Along the run**, the most each measure reaches over the 2,000 steps:

| measure | CUDA against Metal | Metal against itself, the widest of the four |
| --- | ---: | ---: |
| centre of galaxy 0, kpc | 0.0184 | 0.0206 |
| centre of galaxy 1, kpc | 0.0187 | 0.0147 |
| thickness of disk 0 | 1.04e-4 | 9.5e-5 |
| thickness of disk 1 | 1.23e-4 | 9.3e-5 |
| axis of disk 0, degrees | 0.0189 | 0.0188 |
| axis of disk 1, degrees | 0.0182 | 0.0251 |
| momentum | 7.8e-4 | 8.3e-4 |
| centre of mass, kpc | 9.8e-5 | 1.4e-4 |
| stars formed | 3 (141 against 138) | 3 |
| density maps, chi-square a cell, 4 x 4 | 0.0057 | 0.0122 |
| density maps, chi-square a cell, 8 x 8 | 0.0018 | 0.0033 |
| stars elsewhere, % | 1.75 | 2.94 |

The centres travel 50 and 63 kpc, the thickness goes from 0.02 to 0.28 and the momentum from
2.1 to 2.7 in those units, and a chi-square of 1 is two independent draws of one distribution.
**The CUDA run stays within what chaos alone gives.** Four measures pass the widest of four
Metal runs, by 0.3 % to 32 % (a centre, both thicknesses, an axis): four draws do not bound a
fifth, and the test allows three times the widest.

**To run it again**, on Linux, with the Mac's folder checked out from `assets/cuda-checks`:

```
SILLAGE_CUDA_CHECKS=<folder> SILLAGE_CUDA_CHECKS_OUT=<out> scripts/linux.sh test-cuda \
    --filter aRunStaysWithinWhatChaosPartsTwoMetalRunsBy
cd <folder> && python3 <repository>/scripts/solver-compare.py metal \
    --scale metal-bit-a metal-bit-b metal-bit-c metal-bit-all --test <out>/cuda-cpu
```

The test writes the CUDA run in the Mac's format (`SolverCheck`), holds the accelerations of step
0 to rounding and the measures above to three times the widest Metal run, and prints them on
`CUDASOLVER` lines; the script prints every measure along the run. The Metal side is written by
`SILLAGE_SOLVER_CHECK_OUT=<folder> ./scripts/dev.sh test --filter SolverCheckTests` on the Mac,
at `SILLAGE_SOLVER_CHECK_PARTICLES` drawn (20,000) for `SILLAGE_SOLVER_CHECK_STEPS` (2,000).

### What #274 measured

- **Metal is the same to the bit.** After the kernels were shared, and again after the step and
  the CPU work moved out of `MetalBarnesHutSolver`, the Mac's check passed with the same 605
  tests, a short hires of scene-0031 (200 k drawn from 50 k massive) gave its 26 files to the
  byte, and so did a Metal run of 2,000 steps at 20 k with its checkpoints and accelerations.
  Scene-0031 has no black hole, and `holePair` rewrote the one place a hole pulls: a black hole
  pass at 12,000, alone and with light tracers, gave main's particles, state and accelerations
  to the byte at seven steps up to 1,200. `aBlackHolePassKeepsItsBits` now holds that run to
  its digests in every check on the Mac, on the GPU they were taken on.
- **The massive kernels compile for CUDA as they are**: 12 entry points for sm_120, no barrier,
  no double precision instruction.
- **The CPU target repeats itself and resumes to the bit** over 200 steps of a merger of 20,000.
- **A scene built on Linux has the Mac's step, softening and opening angle to the bit** at 20 k,
  though its sample does not (#272).

## The sticky gas (#447)

`stickyGas` ([Sticky gas on the tree's cells](sticky-gas.md)) and star formation on the gas's own
density, `starFormationRule.gasCell` (#561), on CUDA as on Metal. The solver refused a scene that
asked for either; NGC 2207's asks for both.

- **Four entry points** in `cuda/src/solver.cu`: `bhGasLeaves`, `bhGasFold` a level at a time from
  the deepest up, `bhGasChoose` a level at a time from the root down, `bhGasStick`. Each calls the
  shared MSL of `BarnesHutShaders`, unchanged; none has a barrier, so all four run on the CPU target.
- **Two calls.** `sc_solver_sticky_gas` runs the four. `sc_solver_form_stars` takes a second record,
  the cells' `StickyParams`, when the rule has a gas cell, and runs the first three before
  `bhFormStars`.
- **36 bytes a node**, for the gas's momentum and mass, its place, and each node's cell, made at the
  first pass that needs them: `footprint(gas: true)` counts them. Each use of the cells reads the
  tree's level starts back once.

**Checked on the CPU target only.** `cuda/tests/gas_passes.cu` holds one pass over the massive tree of
`Tests/Fixtures/engines/walk` to the rule worked out another way, each particle's cell found by
climbing from its leaf and its gas added in double: the largest gap is 6.3e-7 for speeds up to 0.5,
with g++ and with clang++, and nothing but unformed gas moves. `CUDAStickyGasTests` holds the solver to
the bounds `StickyGasTests` sets for Metal: two streams at 100 km/s leave the gas at 45.9 km/s and the
stars at 100.0. A merger with both options repeats and resumes to the bit. NGC 2207's scene
(`references/ngc2207/take/r3-561-three-arms`) runs as written through `sillage-cuda explore`, then
`hires --pass massive` over 190 Myr at 8,000 visible massive particles and 4,000 tracers: a check that it
runs, far too few to look at.

**On an RTX 5090** (2026-12-25, `gpu.yml` run 51773517907, South Korea, 64 cores): the engine check
passed, and NGC 2207's scene at 8 M visible on 12 M of dark matter ran its first 38 Myr, 528 steps of
0.072 Myr.

| a step, ms | |
| --- | ---: |
| step | 125 (124 to 131) |
| force | 64 |
| halo centres and disk frames (CPU) | 23 |
| star formation, the gas's cells among it | 2.3 |
| sticky gas | 2.0 |

The scene's 1,150 Myr are 16,000 steps, so about 35 to 40 min if a step costs no more once the galaxies
meet, which was not measured. `scripts/dust-clouds.sh` took 1.7 s a stored frame for 516,000 clouds. Drawn
wide (90 kpc away, `baseline/lanes-clouds.look.json`, the clouds in 128 slices), a 4K frame took 2.4 s,
1.14 s of it the stars' pass, and a 1080p frame 1.1 s; the exposure's pre-pass 2.1 s a moment at 4K.

**Not done**: no Metal run to compare with (the references are written on the Mac), and
`CUDAStickyGasTests` has not run on a card: its build did not end within the time given to it.

## The light tracers (#275)

198 M of a 200 M run are light tracers (#187, #238): 32 bytes each in the solver's buffers and 4
of walk order, walked through the massive tree once a step and weighing nothing. #275 puts them
in `CUDABarnesHutSolver` as `MetalBarnesHutSolver` holds and steps them
([light-tracers.md](light-tracers.md#compact-tracers-238)), from the same source and on the same
step.

| where | what |
| --- | --- |
| `Sources/SillageRender/BarnesHutShaders.swift` | `tracerStep`, `tracerDrift` and `tracerFormStars`, the work of `bhTracerStep`, `bhTracerDrift` and `bhTracerFormStars`, with `TracerStepParams` |
| `cuda/src/solver.cu`, `cuda/include/sillage_cuda_solver.h` | their entry points, `sc_solver_tracer_step`, `_tracer_drift` and `_tracer_form_stars` |
| `Sources/SillageCUDA/CUDABarnesHutSolver.swift` | `CUDALightTracerStore`, the tracers in the solver, `lightTracers(context:drawn:massive:)`, `footprint` |
| `Sources/SillageCore/BarnesHutTree.swift` | `mortonOrder(of:)`, the walk order on the CPU target |
| `Sources/SillageRender/TracerCheck.swift`, `Tests/SillageRenderTests/TracerCheckTests.swift` | the run both engines make to check the light stays on the mass, and the Mac's side of it |
| `Tests/SillageCUDATests/CUDALightTracerTests.swift` | the tests, part of the solver's serialized suite |

### The kernels

The three bodies moved into shared functions line for line, the two function constants of
`bhTracerStep` (`bhQuadrupole`, `bhOpensHoldingCells`) reaching `tracerStep` as arguments and on
CUDA as the template parameters of `bhTracerStep<quadrupole, opensHoldingCells>`, launched through
a function pointer as `bhAcceleration` is. None needs a block barrier or a warp function, so all
three are `cuda` in `cuda/kernels.txt` and run on the CPU target. With #276's passes the list
holds 37 `cuda`, 7 `cuda gpu-only`, 6 inside a kernel, 4 Metal only, and 8 pending, the
post-processing kernels of #277. Each `bhTracerStep` instantiation takes 40 registers for sm_120, as #271's spike did,
with no double precision instruction; the solver's PTX now holds 18 entry points and no barrier.

**A piece of a pass is its slots, not a whole number of blocks.** Metal's `dispatchThreads`
dispatches exactly the slots of a piece of the force pass; a CUDA grid is whole blocks, and the
shared function only stops at the whole count, so the last block of a piece ran the first slots of
the next piece too. For a massive particle that wrote the same acceleration twice; for a tracer,
whose pass kicks it, it was a second kick, which the test of the pass in pieces of 700 found. The
entry points of `bhTracerStep` and `bhAcceleration` now take the piece's `slots` and stop the
threads past it ([one-kernel-source.md](one-kernel-source.md#the-cpu-target)).

The tracers' passes are where `BarnesHutStep` puts them since #274: their star formation right
after the massive one, at the chances its leaves just wrote (`leaf_chances`, the slot chances);
their drift in `drift`; their fused pass after the massive pieces, a launch for each `forceChunk`
of the walk order, blocks of 64 as on Metal. A pass reads the lists it needs as the massive passes
do (the analytic halos, the black holes, the cooling disks), staged in the same small buffers.

### The buffers

As on Metal: `[tracers | massive visible | massive halo]` in the position and velocity buffers, a
tracer's formation time in the w of its position and its `TracerWord` in the w of its velocity,
everything else the massive particles' alone, the massive passes bound past the tracers
(`sc_solver_config.first`), the tree built over the massive particles (`CUDATreeBuilder(first:)`),
the halo centres, disk frames and holes' reactions summed over the massive particles from the
first of them. `particles` and `accelerations` give the tracers first, as Metal's do, the
tracers' accelerations walked again in mode 2 from the same tree.

- **Sampling by chunks straight into the GPU.** `CUDABarnesHutSolver.lightTracers(context:drawn:
  massive:)` samples through `ParticleSystem.streamingLightTracers`, which hands the tracers on a
  million at a time, packed: each chunk is uploaded into a `CUDALightTracerStore` as it comes,
  so the drawn count is never held on the host. The store's buffers become the solver's.
- **A resumed run** reads its tracers from the checkpoint and gives them no first half kick:
  `CUDALightTracerStore(context:capacity:awaiting:)` leaves them to `restore`, whose files are
  the Metal solver's (#240), 32 bytes a particle and 4 a massive particle, tracers first.
- **The walk order** is sorted a chunk at a time, 4 M a chunk every 10 steps
  (`BarnesHutHost.tracerSortChunk` and `tracerSortInterval`, which `--tracer-sort` and
  `--tracer-sort-chunk` set for both engines), each chunk counted from its start, 4 bytes a tracer.
  On a GPU it is the tree's radix sort, run by a second `CUDATreeBuilder` that only sorts
  (`sortOrder`, `gpu-only` kernels); on the CPU target a stable sort of the same Morton codes by
  the standard library (`BarnesHutTree.mortonOrder`), which gives the radix sort's order and the
  tree's (`aChunkSortsIntoMortonOrder` holds it to `BarnesHutTree.order`). The order only decides
  which thread walks which tracer: a tracer's result does not depend on it, so a run resumed with
  a freshly sorted order gives the same bits.

### The renderer's side

`writeSmoothing(into:drawn:)` writes what Metal's does: with tracers each massive visible particle
stands for (tracers + massive visible) / massive visible drawn particles, in the smoothing lengths
and in the spacing records a tracer's kernel reads (`buildSpacing`, #273). `tracerSpacing` gives
the renderer those records, the frame the codes are taken in and the depth, as `TracerDrawing`
does on Metal, for #276 and #278 to bind.

### Memory

The context counts the device bytes its buffers hold and the most they have held, from the
allocations (`sc_context_memory`, `CUDAContext.memoryHeld`). `CUDABarnesHutSolver.footprint`
works out the same total from the counts with the sizes the allocations take, and
`theMemoryIsWhatTheAllocationsHold` holds the two equal on a run of 80,072 tracers and 49,928
massive particles: 12,014,244 bytes. On paper, for scene-0031 drawn from 2 M massive (5 M with
the halos, the tree at its first node capacity of 2.5 M nodes, two disks cooled):

| drawn | tracers | the tracers | the massive particles | their tree | the sort | in all | a tracer |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 8 M | 6 M | 0.22 GB | 0.44 GB | 0.30 GB | 0.09 GB | 1.05 GB | |
| 50 M | 48 M | 1.73 | 0.44 | 0.30 | 0.09 | 2.56 | 53 bytes |
| 100 M | 98 M | 3.53 | 0.44 | 0.30 | 0.09 | 4.36 | 44 |
| 200 M | 198 M | 7.13 | 0.44 | 0.30 | 0.09 | 7.96 | 40 |
| 1 G | 998 M | 35.93 | 0.44 | 0.30 | 0.09 | 36.76 | 37 |

- **The tracers are 36 bytes each and nothing else grows with them.** A massive particle holds 92
  bytes (its position and velocity, acceleration, gathered copy, mass, formation time, kind,
  galaxy, cost, slot chance and since #570 the level of its leaf's clusters; 88 when measured), the tree 64 a node with the quadrupole and 24 a massive particle of
  codes and orders, the sort 86 MB at any count, as on Metal (light-tracers.md).
- **200 M fits a 32 GB card with room for the renderer.** The solver holds 8.0 GB; with about
  4 GB for the renderer's targets at 4K with supersampling 2 and the CUDA context's own few
  hundred megabytes, a run needs about 12.5 GB, which also fits a 24 GB RTX 4090. A tree that
  outgrows its first capacity doubles it, 160 MB more at 5 M massive. A billion needs about 41 GB
  with the renderer: one 48 GB card, or the tracers spread over several (#280).
- **On the host**, pinned copies of the massive positions and velocities (160 MB at 5 M), the
  massive set as sampled (320 MB) and one chunk of sampled tracers at a time (32 MB).

#283 measures the peak on a GPU (`aStepWithTracersIsTimed` prints it beside the footprint).

### Tests

**Now, in every Linux check and on every push**, on the CPU target:

- `cuda/tests/solver_fixture.cu`, with `g++` and `clang++`: `bhTracerStep` through
  `sc_solver_tracer_step` over the walk fixture's tree laid out by `sc_tree_upload`, 1,000 tracers
  over 5,012 massive particles in blocks of 64. In mode 2 no acceleration past 1e-5 of Metal's,
  the furthest 1.63e-6 away, 42 with Metal's bits; in mode 1 no velocity past 1e-5 of Metal's,
  the furthest 1.73e-7 away, every packed word unchanged and the same bits twice; mode 2 moves
  nothing, and a pass without its probe or with a walk order sorted 0 at a time is refused.
  `bhTracerFormStars` through `sc_solver_tracer_form_stars` over the tree's codes: at a chance of
  1 each of the 246 gas tracers whose stars had not formed forms them at this step's time, at -1
  none does, and no other tracer changes.
- `CUDA solver`, 7 more tests run here (55 s for the suite, 16 s before):
  `theMassiveParticlesRepeatTheRunWithoutTracersToTheBit`, 20 k massive and 80 k tracers for 20
  steps, then a black hole pass of 3 k massive and 9 k tracers for 40, side by side with the same
  massive particles alone: their positions, velocities, formation times, centres and disks to the
  bit, as `LightTracerTests` holds Metal; `aRunWithTracersRepeatsAndResumesFromItsCheckpoint`, a
  merger of 10 k massive and 20 k tracers with star formation, rigid halos and two cooling disks,
  200 steps twice and resumed from step 100 in a solver that samples nothing, the same bits,
  tracers and accelerations included; the tracers' pass in pieces of 700 and every pass profiled,
  the same bits, with the tracers' phases timed; a tracer's acceleration against direct summation
  (mean under 2 %, worst under 15 %); the streamed draw equal to the split one, and a run over it
  the same run; the spacing records and lengths a builder writes over the same positions; the
  memory held equal to the footprint.

**Written now, run on a GPU in #283**, each skipped on the CPU target with "needs an NVIDIA GPU
and libsillagecuda.a: #283 runs it":

- `theTracersOf8MRepeatAndResume`: scene-0031 drawn at 8 M from 2 M massive with the radix sort,
  the massive part against the run without tracers to the bit after 20 steps, then stopped,
  saved, resumed and stepped 20 more, the same bits.
- `aStepWithTracersIsTimed` at 8 M, 50 M and 200 M drawn from 2 M massive: sampled on the box
  (about five minutes at 200 M), ten steps profiled after two, on a `CUDATRACERS` line: a step,
  the walk in ns a tracer a step, against 21.0 on the M4 Max at 100 M (#238) and #283's own
  timing of the walk, the sort a step, and the device memory at its peak, held and on paper.

And on a GPU the tests of the first list run through the radix sort. One test waits for data
instead of a GPU: `theLightStaysOnTheMassAsOnMetal` is skipped without the Mac's draw and runs
of branch `assets/cuda-checks` (below); #283 runs it at 8 M with the Mac's runs at that size.

### Whether the light stays on the mass, against Metal

**The run.** Scene-0031 of 2026-10-30-b drawn at 200 k from 50 k massive as a hires draws it
(`TracerCheck.scenes`: the draw's disks held at the massive softening): 150,207 tracers and
124,793 massive particles with their live halos, step 0.042 (0.198 Myr), softening 0.3455 kpc,
opening angle 0.9 for both sets, 1,560 steps to 308.6 Myr, the first pericentre. The Mac drew it
once, `massive.bin` and `tracers.bin` (the tracers as drawn, before any kick), and both engines
step that draw: the Mac on Metal, twice to the byte, then once more with every position a last
bit away (`metal-bit-all`); Linux on the CPU target. Each writes nine density maps of the tracers
and of the massive visible particles (256 x 256 over 120 kpc, at steps 0, 195, ..., 1,560) with
the lines `scripts/tracer-drift.py` reads, and the accelerations at step 0.

The Mac's folder is on `assets/cuda-checks` (e11a3d9), `docs/spikes/cuda-checks/tracers/`, with
its formats and what it found; the CUDA run is the CPU target's, 1,560 steps in 38 minutes.

**One force evaluation**, on the drawn positions: the tracers' accelerations are within 8.4e-8 of
Metal's in the median, 2.6e-7 at the 99th percentile and 6.2e-6 at most, none past 1e-4 and 3.6 %
with Metal's bits; the massive particles' within 7.7e-8, 2.3e-7 and 2.5e-6, as in #274. After one
step 98 % of the positions are Metal's to the bit, and every tracer's packed word.

**The light stays on the mass**, the tracers against the massive visible particles of the same
run, as `tracer-drift.py` scores them:

| Myr | CUDA: chi2 a cell | binned 4x4 | light elsewhere | noise alone | Metal: binned 4x4 | light elsewhere |
| ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 0 | 1.039 | 0.995 | 5.52 % | 5.40 % | 0.995 | 5.52 % |
| 39 | 0.980 | 0.960 | 5.29 % | 5.51 % | 0.960 | 5.29 % |
| 77 | 0.978 | 0.993 | 5.57 % | 5.54 % | 0.993 | 5.57 % |
| 116 | 0.995 | 0.889 | 5.25 % | 5.56 % | 0.889 | 5.26 % |
| 154 | 1.009 | 0.966 | 5.73 % | 5.63 % | 0.967 | 5.73 % |
| 193 | 1.056 | 0.913 | 5.51 % | 5.65 % | 0.913 | 5.51 % |
| 231 | 0.997 | 0.970 | 5.57 % | 5.51 % | 0.972 | 5.55 % |
| 270 | 0.993 | 1.043 | 5.38 % | 5.17 % | 1.053 | 5.42 % |
| 309 | 1.012 | 0.977 | 4.85 % | 4.75 % | 0.969 | 4.86 % |

Chi-square near 1 at every instant and the light elsewhere within 0.25 points of the noise, as on
Metal; 50 k massive particles make that noise about six times #238's at 2 M.

**Against Metal**, each set's maps against the same set's on Metal, chi-square a cell binned 4 x 4,
beside Metal against itself with every position a last bit away:

| Myr | tracers, CUDA against Metal | Metal a bit away | massive, CUDA against Metal | Metal a bit away |
| ---: | ---: | ---: | ---: | ---: |
| 116 | 0.0001 | 0.0001 | 0.0002 | 0.0001 |
| 193 | 0.0002 | 0.0003 | 0.0002 | 0.0005 |
| 231 | 0.0006 | 0.0009 | 0.0007 | 0.0010 |
| 270 | 0.0012 | 0.0019 | 0.0025 | 0.0041 |
| 309 | 0.0031 | 0.0045 | 0.0038 | 0.0092 |

Along the run the most the centres part is 4.3 and 4.0 pc (Metal a bit away: 6.2 and 4.7), the
disks' thicknesses 1.6e-5 and 1.8e-5 (2.6e-5, 3.1e-5), the momentum 4.5e-4 (4.8e-4), and 1,177
stars form against Metal's 1,176 (1,169), tracers and massive particles together. At the
pericentre the tracers are 5.1 pc from Metal's in the median, 0.11 kpc at the 99th percentile,
exactly as far as the massive visible particles are. **The light stays on the mass on CUDA as on
Metal, and the CUDA run parts from Metal less than Metal parts from itself after a one-bit change.**
The test holds each instant to a chi-square under 1.3 and the light elsewhere under 1.25 times the
noise, and each set to three times what Metal a bit away gives.

**To run it again**, on Linux, with the Mac's folder checked out from `assets/cuda-checks`:

```
SILLAGE_CUDA_TRACER_CHECKS=<folder> SILLAGE_CUDA_CHECKS_OUT=<out> scripts/linux.sh test-cuda \
    --filter theLightStaysOnTheMassAsOnMetal
python3 scripts/tracer-drift.py <out>/cuda-cpu/run.log <out>/cuda-cpu/density.npy
```

The test scores each instant as `tracer-drift.py` does (chi-square a cell binned 4 x 4 against the
Poisson noise of both maps, the light elsewhere against the noise alone), for each engine's
tracers against its massive particles and for each set against Metal's, beside Metal against
itself a last bit away, and prints it all on `CUDATRACERS` lines. The Metal side is written by
`SILLAGE_TRACER_CHECK_OUT=<folder> ./scripts/dev.sh test --filter TracerCheckTests` on the Mac;
`SILLAGE_TRACER_CHECK_DRAWN`, `_MASSIVE` and `_STEPS` change the run, for #283's at 8 M.

### What #275 measured

- **Metal is the same to the bit.** After the kernels were shared and after the CUDA side was
  added, the Mac's check passed (608 tests, main's 607 and the comparison's, skipped without its
  folder), with `theMassiveParticlesRepeatTheRunWithoutTracersToTheBit` and
  `aBlackHolePassKeepsItsBits`, and a short hires of scene-0031 at 200 k drawn from 50 k massive,
  its tracers sorted, forming stars and checkpointed, gave main's 26 files to the byte.
- **The tracers' kernels compile for CUDA as they are**: no line of their MSL written for it,
  nothing added to `msl_compat.h`.
- **On the CPU target** the fixture's walk is Metal's to 1.63e-6, its velocities after a step to
  1.73e-7, and a run with tracers repeats and resumes to the bit. A step of scene-0031 at 200 k
  drawn from 50 k massive, 150,207 tracers and 124,793 massive particles, takes 1.46 s there.
- **One bug**, the double kick at the edge of a piece, which only CUDA's whole blocks can make.
- **The workflow** stays at 6 min 46 s, its longest job `swift-core`; the CUDA suites take 55 s
  of the `swift-checks` job, 39 more than before.

### For #278

The full pass on Linux takes from here what the Mac's takes from `MetalBarnesHutSolver`:
`CUDABarnesHutSolver.lightTracers(context:drawn:massive:)` to sample, `CUDALightTracerStore(
context:capacity:awaiting:)` and `restore(_:from:)` to resume, `positions`, `velocities` and
`formation` for the renderer and the take, `writeSmoothing(into:drawn:)` and `tracerSpacing` for
the kernels' sizes, `tracerWord(_:)`. What the Mac's full pass also reads in place on unified
memory, `drawnAttributes()`, `formed(after:until:)` and `radii(every:)`, has no CUDA twin yet:
on a GPU they become downloads of the tracers' words and formation times, or small kernels, as
#278 finds cheapest at 200 M (the words alone are 0.8 GB).

## The renderer's particle passes (#276)

What `Renderer` draws with Metal's rasteriser into its supersampled light and dust, before any
post-processing, drawn by compute kernels. #277 turns the two targets into a picture; #278
draws a full pass with it.

| where | what |
| --- | --- |
| `Sources/SillageRender/Shaders.swift` | the shared per-particle and per-pixel functions, and Metal's thin `vertex` and `fragment` functions |
| `Sources/SillageRender/FramePlan.swift` | `FramePlan`, the passes of a frame and their uniforms, for both renderers; `SplatUniforms` |
| `Sources/SillageRender/ParticleAttributes.swift` | the 28 bytes a massive particle carries, and the field stars |
| `Sources/SillageRender/ParticleTargets.swift` | what Metal's particle passes left and drew from, as `export --dump-targets` writes it and the comparison reads it |
| `cuda/include/sillage_cuda_render.h` | the renderer's calls |
| `cuda/include/msl_texture.h` | a texture read by hand: `texels2d` and its filters |
| `cuda/src/render.cu` | the 13 entry points of the passes, the walk over a point's pixels, the accumulation, the launches |
| `cuda/src/raster.h` | the pixels a point covers and `point_coord` at each, by Metal's rules |
| `cuda/tests/render_passes.cu`, `raster_probe.cu` | the C tests of the CPU target |
| `Tests/Fixtures/engines/raster/probe.txt` | what Metal's rasteriser did with 131 points |
| `Sources/SillageCUDA/CUDARenderer.swift` | the Swift renderer, which executes the frame plan |
| `Sources/SillageCUDA/CUDARenderChecks.swift` | the comparison with Metal's dumped frames, and the measures #283 makes on a box |
| `Tests/SillageCUDATests/CUDARenderTests.swift` | the Swift tests |

### What is shared, and what a kernel does

Metal draws a particle as a point: a vertex function says where it lands, how wide, and what
it carries; the rasteriser covers the pixels of its square; a fragment function says what each
pixel takes; the target blends it in. CUDA has no rasteriser, so a kernel does a pass, a thread
a particle:

1. it calls the **shared per-particle function** (`massiveSplat`, `tracerSplat`,
   `starfieldSplat`, `massiveDustWeb`, `massiveWebCarrier`, `countPoint`, `plainPoint` and
   their tracer twins), which returns a plain struct (`Splat`, `WebCarrier`, `CountPoint`,
   `PlainPoint`): the clip position, the point size, and what the pixels read;
2. it works out the point's square as the rasteriser does (`pointSquare`, below) and walks its
   pixels;
3. for each it calls `splatRadius2(coord)` and leaves the pixel alone past one, where Metal's
   fragment calls `discard_fragment`, then the **shared per-pixel function** (`dustPixel`,
   `lightPixel`, `starfieldPixel`, `webCarrierPixel` with `webTagPixel`, `countPixel`,
   `plainPixel`) and adds its value to the target.

The arithmetic of a splat is in `Shaders` alone. Metal's `vertex` functions copy the plain
struct into a stage struct that carries `[[position]]` and `[[point_size]]`; its `fragment`
functions take `point_coord`, discard, and call the same per-pixel function. `webResolveFragment`
is a thread a pixel of the frame, where Metal draws one triangle over it, and `bakeLace` a
thread a texel.

**A fragment discards first.** Metal compiles `Shaders` with fast math, and a fragment whose
shared function returned early with its value written through a reference gave other bytes
than main (up to 38 half float steps in the light of a star behind dust). The form that keeps
them: in the Metal fragment, the test and `discard_fragment()` first, then the shared function,
its value returned. The CUDA kernel makes the same test in the same place.

**A texture read in the middle of a shared function** goes through a type and a one-line
function each engine defines, side by side in the MSL: `ColumnDensity` with `columnRead`, and
`Lace` with `laceRead`. On Metal they are a `texture2d` and a `sample` with the sampler; on
CUDA a `texels2d` (float texels in device memory) and a filter of `msl_texture.h` written by
hand: `sample_bilinear` (linear, clamp to edge) for the column density, the carrier and, with
`sample_nearest`, the tags; `sample_anisotropic` (trilinear over the lace's levels, up to
eight taps along the footprint's long axis, repeat) for the lace. Metal's own filters are its
GPU's; how far the hand-written ones land from them is in the comparison below.

### The rasteriser's rules

A point's pixels are covered by hand, so the rules are Metal's own, read off its rasteriser.
The Mac drew one point at 131 clip positions and sizes into a 64 by 64 float target, its
fragment writing `point_coord` (`raster-probe.swift`, with its pictures on the
`assets/cuda-checks` branch). What the M4 Max does with a point of size `s` at clip position
`(x, y, z, w)` in a frame of `W` by `H` pixels, and `pointSquare` in `cuda/src/raster.h` after
it:

1. the point is dropped when `z < 0` or `z > w`, when `|x| > 1.5 w` or `|y| > 1.5 w` (its
   centre more than a quarter of the frame outside it), or when `s <= 0`. A centre outside the
   frame by less still draws the part of its square that is inside;
2. its size is capped at 511 pixels (512 and 1,200 draw as 511), and a size under 1 is not
   raised;
3. it stands at `c = ((x / w + 1) W / 2, (1 - y / w) H / 2)`, pixel centres at half integers
   and y down, and its square runs from `c - s / 2` to `c + s / 2` with **each edge rounded to
   1/256 of a pixel**;
4. it covers the pixels whose centre is in that square, the first edge included and the last
   not;
5. `point_coord` at a pixel is `(its centre - the first edge) / span`, where the span is the
   square's side with its two edges **rounded to a sixteenth of a pixel** instead. At a size of
   1.3 the span is 1.25 or 1.3125 according to where the centre falls.

`Tests/Fixtures/engines/raster/probe.txt` holds the probe's 131 cases, and
`cuda/tests/raster_probe.cu` holds `pointSquare` to each on every push: how many pixels, which
columns and rows, and `point_coord` at the first and the last, within 1.2e-6. Another GPU's
rasteriser rounds otherwise; these rules are the M4 Max's, and the CUDA renderer follows them
on every machine so that its picture is Metal's.

### The frame plan

`FramePlan(settings:camera:time:drawnCount:tracerCount:luminosityNormalisation:mapped:laceScale:stages:first:)`
gives a frame's passes in order and their uniforms, from the look's settings and the camera,
with the expressions `Renderer.encodeSplat` had:

| pass | when | CUDA entry points |
| --- | --- | --- |
| `column` | `columnSmoothing > 0`, first part of the frame | `countVertex`, `countTracerVertex` |
| `webCarrier` | the web is drawn | `webCarrierVertex`, `webCarrierTracerVertex` |
| `starfield` | `starCount > 0` or `galaxyCount > 0`, first part | `galaxyFieldVertex`, then `starfieldVertex` |
| `dust` or `paintedDust` | stage 0, without or with the web | `splatVertex` and `splatTracerVertex`, or `dustWebVertex` and `dustWebTracerVertex`; with `dustGlow`, the same vertex functions of the massive particles again into the light (`SC_RENDER_DUST_GLOW`, `SC_RENDER_PAINTED_GLOW`, #456) |
| `volume` | the dust is ordered along the view (`dustVolume`, #582), before what reads it | `volumeDustVertex`, `volumeWebVertex` or, for the clouds, `cloudVolumeVertex`; then `volumeFill` |
| `clouds` | `dustClouds` (#583), in place of the dust and of the web | `cloudVertex` a level, then `cloudGlowVertex` a level into the light |
| `webResolve` | after `paintedDust` | `webResolveFragment`; with `dustGlow`, `webGlowFragment` into the light (`SC_RENDER_WEB_GLOW`) |
| `stars` | stage 1 | `splatVertex`, `splatTracerVertex` |
| `plain` | the raw look, alone | `plainVertex`, `plainTracerVertex` |

`Renderer` and `CUDARenderer` both execute `plan.passes` through a `switch` with no `default`:
a pass added to `FramePlan.Pass` stops both from compiling until they draw it, and the Mac's
typecheck of `SillageCUDA` says so there. `plan.uniforms(for:)` sets `SplatUniforms.pass`.
`stages` and `first` draw part of a frame into what earlier parts left, as
`Renderer.render(camera:slice:)` does.

The dust's glow is not a pass of the plan: Metal draws it in the encoder of the pass it glows
from, and `CUDARenderer` after it, with that pass's uniforms. From inside a galaxy the grains'
glow is drawn with `SplatUniforms.pass` at 2, which can spread a near grain into a haze, as
Metal's inside library does.

`ParticleAttributes(particles)` makes what a renderer holds of each massive particle
(population, luminosity, component, galaxy, the two traits, the ramp key: 28 bytes), each
galaxy's scale length for the tracers, and the luminosity normalisation; `BackgroundStar.field`
the field stars; `GalaxyRamp.ramps(for:slots:)` the ramps of a palette; `RenderSettings.apply`
a look; `TakeFraming.moment` what `FramePreparing.prepare` sets. Both renderers call them, so
only the buffers are CUDA's.

### Accumulation

- **64-bit fixed point, 2^40 a unit.** A pixel of the light, the dust or the carrier is four
  unsigned 64-bit values. A value a pixel takes is rounded to the nearest 2^-40 (9e-13) and
  added with a compare-and-swap that stops at the ceiling rather than wrap. The sum of what
  every thread adds is the same in any order, so **a frame drawn twice is the same to the
  bit**, on a GPU as on the CPU target, whatever the number of threads. A pixel holds up to
  2^24 = 16.8 million, 256 times the 65,504 of Metal's half float target.
- **The scale, from the largest values measured.** On the frames below, at 200 k drawn in 960
  by 540, the largest value a pixel holds on any channel is 2,980 in the light of a splat look
  (the core of a run's frame whose camera holds the whole scene; 909 on a take's wide shot),
  24 in the dust, and 11,570 in the raw look, whose alpha counts the points on a pixel and
  stops at 2,048 on Metal. The exposure divides the colours by the count, so they stay there
  at any count; the alpha grows with it, to about two hundred thousand a pixel for the raw
  look in a 4K frame at 200 M. The ceiling is 90 times that. #283's faint light measure prints
  the largest value it meets at 200 M.
- **What is not laid**: a negative value and a value that is not a number add nothing. Every
  per-pixel function of `Shaders` gives non-negative values today.
- **The column pass counts**: one a particle, in 64-bit integers. Metal counts in a 32-bit
  float, which stops at 2^24 a cell; no cell is near it at 200 M drawn.
- **The tags** of the web's carrier take the largest value, as Metal's `max` blend, held as
  Metal's 8-bit target holds them.
- **Floats for the next pass.** A star reads the finished dust, a splat the column's cells, the
  resolve the carrier: `sc_render_begin` converts the fixed point a pass reads into floats
  once, after the passes that wrote it. `sc_render_finish` does it for the light and the dust,
  which is what #277 reads (`SC_RENDER_LIGHT`, `SC_RENDER_DUST_TARGET`: four floats a pixel,
  rows from the top).
- **Memory**: 96 bytes a supersampled pixel (the light and the dust as fixed point and as
  floats), 3.2 GB at 4K with supersampling 2, plus 85 MB for a lace of 4,096 texels. Metal
  holds 16. #283 measures whether the float copies should go.
- **Half floats, for the measure.** `CUDARenderer.halfFloats` accumulates as Metal's
  `rgba16Float` targets do, a half float a value blended one fragment after another. It
  depends on the order, and is there to measure what half floats lose (below).

### Large splats, two ways

- **The first way**: a particle's thread walks every pixel of its square. Most splats cover a
  few pixels; a close-up gives some hundreds, and their threads hold their whole warp back.
- **The second way** (`CUDARenderer.largeSplatPixels`, `sc_render_set_large`): a splat whose
  square covers more pixels than the threshold is set aside in a list (an atomic counter, the
  struct the shared function returned), and a second kernel (`largeSplats`, `largeCarriers`)
  draws the list a block a splat, its 256 threads sharing the pixels. A list that is full
  leaves the splat to its particle's thread. No block barrier and no shared memory, so it runs
  on the CPU target, and it lays the same bits as the first way: integer sums do not care
  which thread adds.

#283 times both on a wide shot and on a close one and keeps the faster.

### Tests

**Now, on the CPU target**, in every Linux check and on every push:

- `cuda/tests/render_passes.cu`, with `g++` and `clang++`: a star lays its whole kernel (its
  coverage against the kernel's integral over the point's disc, within 1 %); a frame of 6,000
  stars and grains drawn twice gives the same bits; the second way gives the first way's bits
  with room for its splats and with a list that fills; the calls the renderer refuses; the
  lace's last level is its mean.
- `cuda/tests/raster_probe.cu`, with both compilers: the 131 points of Metal's probe, pixel
  for pixel.
- `CUDA renderer` (15 tests run here): a frame drawn twice, by another renderer, from five
  threads at once, in slices as `render(camera:slice:)` cuts it, and the second way at three
  thresholds: the same bits each time; a star's kernel; dust dims a star behind it and not one
  in front; the plain points; a palette's ramp; the web moves only the dust; the column counts
  what emits; light tracers draw like the particles they stand for; the passes of each kind of
  frame; a pixel saturates rather than wrap; half floats hold 11 bits and lose what falls under
  their smallest value; the two measures of #283 run small.
- `theParticlePassesAgreeWithMetal`, a sixteenth, when `SILLAGE_CUDA_RENDER_TARGETS` names the
  Mac's folder: the comparison below. The folder is 156 MB on an assets branch, so the push
  workflow does not fetch it; #277's reference frames bring the comparison into every check.

**Written now, run on a GPU in #283**, each skipped on the CPU target with "needs an NVIDIA GPU
and libsillagecuda.a: #283 runs it":

- `theParticlePassesAgreeWithMetalAt4K`: the comparison below at 4K with supersampling 2, from
  a take at 8 M drawn from 2 M massive. The Mac fills the folder with `export --dump-targets`
  at 3840 by 2160; it ships with the box's data and `SILLAGE_CUDA_RENDER_4K` names it.
- `theFaintLightAt200MSurvivesTheAccumulation`: the sampler's starting positions at 200 M drawn
  from 50 M massive (`SILLAGE_CUDA_RENDER_COUNT` for another count), at 4K with supersampling 2,
  wide and close, accumulated in half floats and in fixed point: the light each keeps, decade by
  decade of pixel value, on `CUDARENDER` lines.
- `theParticlePassesAreTimed`: the particle passes at 4K at 8 M, 50 M and 200 M drawn, wide and
  close, both ways for large splats, the median of five frames after a first, against the line
  Metal's follow on the M4 Max (40 ms + 7.6 ns a particle a 4K frame, #239).

### Against Metal

**Metal's side.** `sillage-render export <scene> --look <look> --width 480 --height 270
--dump-targets <dir> --dump-targets-frames 12:wide,19:pericentre,4:close` writes, for the
frames named, what the particle passes left in their targets before any post-processing and
everything they drew from, byte for byte as the GPU holds it (`Renderer.particleTargets`,
`RenderTargetManifest` in `ParticleTargets.swift`). An export draws the same frames with and
without the option. `hires` takes the same two options and writes a frame of the run itself,
drawn with its light tracers, which a take's export never draws. The folder, little endian,
rows from the top:

| where | what |
| --- | --- |
| `manifest.json` | `sillage-render-targets`, version 1: the commit, the device, the take, then every file with its type, stride, count and, for a texture, width and height. A reader goes by it |
| `particles/` | one value a drawn particle, as the renderer binds them: `population.f32`, `formation.f32`, `luminosity.f32`, `component.u32`, `galaxy.u32`, `traits.f32x2`, `rampKeys.f32`; and `stellar.f32x2` |
| `frames/<name>/` | `positions.f32x4` (16 bytes a position) and `smoothing.f32`; for a run's frame, `states.f32x4` (a tracer's position, its formation time in w), `words.u32x4` (its velocity, its `TracerWord` last) and `scales.f32` (each galaxy's scale length, 16 floats) |
| `targets/<look>/<name>/` | `splat-uniforms.bin` (176 bytes, `pass` 1), `web-uniforms.bin`, `disk-frames.bin`, `ramps.bin`, `starfield.bin`; `light.f16` and `dust.f16` (rgba16Float, a half's bits a value), `column.f32`, `carrier.f16`, `tags.u8`; with tracers, `cells.u32x2` and `treeFrame.f32`, the massive tree's spacing records as bound and the frame its codes are taken in |
| `lace/` | 256 by 256 texels of the baked lace's first level and the whole of its fifth |

A target also lists its look, its frame, the director's shot, the camera, `supersample`,
`plain`, `starCount`, `dustWeb`, `columnSmoothing`, `holeShadow`, `mapped`, the luminosity
normalisation, the lace's mean and, for a run's frame, `tracers` and `tracerDepth`: how many
light tracers it draws after its `drawn` massive particles and the depth of their tree.

**The frames compared.** On the `assets/cuda-checks` branch, under
`docs/spikes/cuda-checks/render/`: a take of scene-0031 of 2026-10-30-b at 200 k drawn from
50 k massive, 30 captured frames through the first pericentre, drawn at 480 by 270 on an M4
Max in five looks with the scene's director camera: `hubble` (the dust web, 1,500 field stars),
`hubble-noweb` (the same with `dustWeb` 0: the dust in its four slabs), `red-vs-cyan` (no dust),
`raw` (plain points, supersampling 1) and `red-vs-cyan` with `columnSmoothing` 8 for the column
pass, each on a close shot of a disk (frame 4), a wide shot (frame 12) and the pericentre
(frame 19). And under `tracers/`, one frame of a run of the same scene, drawn as a full pass
draws it: 49,793 massive particles and 150,207 light tracers, through the director's live
camera, which holds the whole scene, in `hubble`, `raw` and `red-vs-cyan` with the column.

**The CUDA side**, on the CPU target in a cloud session (`CUDARenderChecks.compare`):

```
git worktree add ../checks origin/assets/cuda-checks
SILLAGE_CUDA_RENDER_TARGETS=../checks/docs/spikes/cuda-checks/render \
    SILLAGE_CUDA_RENDER_MAPS=/tmp/maps scripts/linux.sh test-cuda --filter theParticlePassesAgreeWithMetal
```

draws each frame from Metal's own bytes (its attribute buffers, positions, smoothing lengths,
disk frames, field stars, stellar table, and its uniforms laid over the plan's), once in fixed
point and once in half floats with one thread, which blends the fragments as Metal does and in
its order. Three minutes for the eighteen frames, both ways, and again from the take alone. The
relative difference of a pixel is `|CUDA - Metal| / max(CUDA, Metal)` of the sum of its red,
green and blue, over the pixels where either holds something.

| look | frame | fixed point: total | median | 90 % | 99 % | half floats: total | median | 90 % | 99 % |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| `hubble` | close | 1.0017 | 0.66 % | 4.3 % | 10.6 % | 1.00009 | 0.18 % | 1.5 % | 4.1 % |
| `hubble` | wide | 1.0017 | 57 % | 100 % | 100 % | 0.99992 | 11 % | 67 % | 100 % |
| `hubble` | pericentre | 1.0024 | 0.76 % | 3.5 % | 8.9 % | 1.00003 | 0.16 % | 1.2 % | 3.3 % |
| `hubble-noweb` | close | 1.0016 | 0.61 % | 4.3 % | 10.6 % | 1.00000 | 0.12 % | 1.5 % | 4.1 % |
| `hubble-noweb` | wide | 1.0031 | 57 % | 100 % | 100 % | 0.99998 | 11 % | 67 % | 100 % |
| `hubble-noweb` | pericentre | 1.0024 | 0.76 % | 3.5 % | 8.9 % | 1.00002 | 0.15 % | 1.2 % | 3.3 % |
| `raw` | close | 1.0001 | 0.02 % | 0.04 % | 0.20 % | 1.00000 | 0 | 0 | 0 |
| `raw` | wide | 1.0282 | 0.02 % | 0.21 % | 3.7 % | 1.00001 | 0 | 0 | 0 |
| `raw` | pericentre | 1.0004 | 0.02 % | 0.04 % | 0.28 % | 1.00002 | 0 | 0 | 0 |
| `red-vs-cyan` | close | 1.0014 | 0.36 % | 2.8 % | 8.5 % | 0.99993 | 0.06 % | 1.3 % | 4.2 % |
| `red-vs-cyan` | wide | 1.0060 | 30 % | 100 % | 100 % | 0.99985 | 5.3 % | 50 % | 100 % |
| `red-vs-cyan` | pericentre | 1.0028 | 0.36 % | 2.0 % | 6.1 % | 0.99991 | 0.07 % | 0.91 % | 2.9 % |
| with the column | close | 1.0014 | 0.38 % | 2.8 % | 8.5 % | 0.99992 | 0.09 % | 1.3 % | 4.3 % |
| with the column | wide | 1.0060 | 30 % | 100 % | 100 % | 0.99985 | 5.3 % | 50 % | 100 % |
| with the column | pericentre | 1.0028 | 0.37 % | 2.0 % | 6.1 % | 0.99991 | 0.10 % | 0.92 % | 2.9 % |
| `hubble`, with tracers | the run's | 1.0059 | 100 % | 100 % | 100 % | 0.99983 | 6.5 % | 50 % | 100 % |
| `raw`, with tracers | the run's | 1.1640 | 0.005 % | 0.55 % | 9.8 % | 1.00000 | 0 | 0 | 0 |
| with the column and tracers | the run's | 1.0246 | 100 % | 100 % | 100 % | 0.99987 | 4.7 % | 50 % | 100 % |

- **The same picture.** Blending as Metal does, the whole light of a frame is Metal's within
  0.02 %, and in the raw look more than 99 pixels in 100 hold Metal's value exactly. In fixed
  point the CUDA renderer holds 0.01 to 0.6 % more light than Metal on the take's frames, what
  half floats round away, and 2.8 % more in the raw wide shot, whose core Metal stops counting.
- **The coverage**, the alpha of the light, where the kernels of a pixel add up and which no
  colour and no dust touches. In the splat looks its total is Metal's within 0.03 %, its
  median difference 0.03 to 0.07 %, its 99th percentile 0.3 to 0.4 %. That is the rasteriser's
  rules and the kernel, held.
- **By what Metal holds on a pixel**, in fixed point, in the splat looks: where it holds over
  1e-4 the median difference is 0.1 to 0.8 % and the 99th percentile 0.5 to 2 %; from 1e-5 to
  1e-4 the median is 1 to 6 %; from 1e-6 to 1e-5, 2 to 20 %; from 1e-7 to 1e-6, 10 to 38 %;
  and on 104,000 to 148,000 pixels of a wide shot, a third to a half of those the CUDA
  renderer lights, Metal holds nothing at all. A half float has 11 bits down to 6e-5 and loses
  one with each halving under it, to nothing under 3e-8: the faint outskirts are where the two
  engines part, and the CUDA one is the one that keeps the light.
- **The dust** (`hubble`, through the web): its total within 0.006 % in half floats, its
  median difference 0.3 % at most; the web's carrier within 0.006 % in total on the close
  shots, 0.3 % over on the wide one, its median 0.04 to 0.08 %; the tags the same on all but
  4 values of 1.5 million.
- **The dust without the web** (`hubble-noweb`, the `dust` pass in its four slabs): its total
  within 0.02 % in half floats, where more than half of its pixels hold Metal's value exactly
  and the 99th percentile is 0.2 to 0.7 %; in fixed point its median difference is 0.03 to
  0.05 %.
- **The light tracers** (the run's frame, where they are three quarters of what is drawn): in
  half floats the light's total is Metal's within 0.017 %, the raw look holds Metal's value on
  99 pixels in 100, the column counts the same 151,878 particles with the same count in 8,038
  cells of 8,040, and the web's tags are the same on every pixel. The live camera holds the
  whole scene in a small part of the frame, so most of its lit pixels are faint and its cores
  dense: a half float stops at 2,048 on a pixel in all three looks, where the fixed point
  counts to 2,664, 2,980 and 11,570 and holds 0.6, 2.5 and 16 % more light.
- **The column**: the same count in the frame (144,260, 152,165 and 146,273 particles), and in
  8,034, 8,040 and 8,036 cells of 8,040: a particle on a cell's edge falls on the other side.
- **The lace**: the first level baked here is Metal's within the rounding of its half floats
  (4.9e-4 of the value at most), its mean 0.54517 against 0.54492 from Metal's own levels.

**Where the large differences are.**

1. *The faint outskirts*, above: half floats, and the reason for the fixed point.
2. *The densest pixels.* In the core of a wide shot a pixel reaches 785 and 909 here where
   Metal holds 728 and 854, 6 to 7 % under, and in the raw look 5,586 against 2,048: past
   2,048 a half float no longer takes a one, and it rounds smaller additions away long before.
3. *Single pixels under a bright compact star*, up to 29 % in the close shot of `hubble` and
   66 % at the pericentre of `red-vs-cyan`: 132 pixels of the 207,870 where Metal holds more
   than 1e-3 are over 5 % in the first, 26 of 188,700 in the second, alone among neighbours
   that agree, and their coverage is Metal's. It reads as a tie in the sixteenths of rule 5:
   Metal's vertex arithmetic differs from this one's in its last bits, a point two pixels
   wide has its span rounded to the other sixteenth, its kernel is stretched by 3 %, and a
   star bright enough to be most of its pixel shows it. Read from the maps, not traced a
   particle at a time.
4. *Along the web's lanes* in `hubble`: the lace read with a hand-written anisotropic filter
   where Metal has its GPU's. The dust is 0.1 to 0.4 % apart in the median and the light
   behind it follows.

**What these frames do not draw**: a palette with a ramp (`mapped`), which no look of the
catalogue has. A test of the CPU target holds that a ramp paints its galaxy's stars and moves
no kernel; it is in no comparison with Metal yet.

**The pictures**, on `assets/cuda-checks` under `docs/spikes/cuda-checks/render/compare/`, with
every number of the run in `comparison.txt` and the script that draws them from the maps the
test writes. Each has four panels: Metal's light and the CUDA light above, their relative
difference in fixed point and in half floats below, on a log scale from 1e-4 (black) through
0.2 % (red) and 5 % (yellow) to 1 (white).

| look | | | |
| --- | --- | --- | --- |
| `hubble` | [close](https://raw.githubusercontent.com/pierregc/sillage/assets/cuda-checks/docs/spikes/cuda-checks/render/compare/hubble-close.png) | [wide](https://raw.githubusercontent.com/pierregc/sillage/assets/cuda-checks/docs/spikes/cuda-checks/render/compare/hubble-wide.png) | [pericentre](https://raw.githubusercontent.com/pierregc/sillage/assets/cuda-checks/docs/spikes/cuda-checks/render/compare/hubble-pericentre.png) |
| `raw` | [close](https://raw.githubusercontent.com/pierregc/sillage/assets/cuda-checks/docs/spikes/cuda-checks/render/compare/raw-close.png) | [wide](https://raw.githubusercontent.com/pierregc/sillage/assets/cuda-checks/docs/spikes/cuda-checks/render/compare/raw-wide.png) | [pericentre](https://raw.githubusercontent.com/pierregc/sillage/assets/cuda-checks/docs/spikes/cuda-checks/render/compare/raw-pericentre.png) |
| `red-vs-cyan` | [close](https://raw.githubusercontent.com/pierregc/sillage/assets/cuda-checks/docs/spikes/cuda-checks/render/compare/red-vs-cyan-close.png) | [wide](https://raw.githubusercontent.com/pierregc/sillage/assets/cuda-checks/docs/spikes/cuda-checks/render/compare/red-vs-cyan-wide.png) | [pericentre](https://raw.githubusercontent.com/pierregc/sillage/assets/cuda-checks/docs/spikes/cuda-checks/render/compare/red-vs-cyan-pericentre.png) |
| `red-vs-cyan-column` | [close](https://raw.githubusercontent.com/pierregc/sillage/assets/cuda-checks/docs/spikes/cuda-checks/render/compare/red-vs-cyan-column-close.png) | [wide](https://raw.githubusercontent.com/pierregc/sillage/assets/cuda-checks/docs/spikes/cuda-checks/render/compare/red-vs-cyan-column-wide.png) | [pericentre](https://raw.githubusercontent.com/pierregc/sillage/assets/cuda-checks/docs/spikes/cuda-checks/render/compare/red-vs-cyan-column-pericentre.png) |
| `hubble-noweb` | [close](https://raw.githubusercontent.com/pierregc/sillage/assets/cuda-checks/docs/spikes/cuda-checks/render/compare/hubble-noweb-close.png) | [wide](https://raw.githubusercontent.com/pierregc/sillage/assets/cuda-checks/docs/spikes/cuda-checks/render/compare/hubble-noweb-wide.png) | [pericentre](https://raw.githubusercontent.com/pierregc/sillage/assets/cuda-checks/docs/spikes/cuda-checks/render/compare/hubble-noweb-pericentre.png) |
| the run's frame, with tracers | [`hubble`](https://raw.githubusercontent.com/pierregc/sillage/assets/cuda-checks/docs/spikes/cuda-checks/render/compare/tracers/hubble-early.png) | [`raw`](https://raw.githubusercontent.com/pierregc/sillage/assets/cuda-checks/docs/spikes/cuda-checks/render/compare/tracers/raw-early.png) | [with the column](https://raw.githubusercontent.com/pierregc/sillage/assets/cuda-checks/docs/spikes/cuda-checks/render/compare/tracers/red-vs-cyan-column-early.png) |

**From the take alone**, as #278 will draw (`CUDARenderChecks.compareFromTake`): every input
made on Linux in place of Metal's bytes.

| input | against Metal's |
| --- | --- |
| population, formation, luminosity, ramp keys, component, galaxy, stellar table | the same bits |
| traits | 1,055 of 400,000 values differ, by 1.2e-7 at most (`exp` and `pow` of the two math libraries) |
| positions decoded from the take | two thirds differ in their last bits, by 7.6e-6 kpc at most on two frames and 3.1e-5 on the third: the decode's multiply and add, fused on Metal |
| smoothing lengths of the CUDA tree | half to all differ in their last bits (`pow`); 90 to 205 of 200,000 by more than 1e-5, a particle in another leaf, up to 63 % |
| uniforms from `TakeFraming` and `FramePlan` | 10 to 16 of 42 values differ, by 2e-5 at most |

The picture drawn from them is as close to Metal's as the one drawn from Metal's own bytes: the
same table within a unit of its last digit (the light's total within 0.015 % in half floats).

**What the test holds**, when `SILLAGE_CUDA_RENDER_TARGETS` names the folder: in half floats
the light's and the dust's totals within 0.1 %, the median difference of the light under 0.5 %
in each decade of Metal's value from 1e-4 up, of the dust under 1 %; in fixed point the
coverage's 90th percentile under 0.5 %; from the take alone the light's total within 0.2 %.
About twice what was measured. The run's frame under `tracers/` is held to the same.

### What #277 and #278 can rely on

- After `CUDARenderer.render(camera:)`, or `draw` then `finish`, `SC_RENDER_LIGHT` and
  `SC_RENDER_DUST_TARGET` hold four floats a supersampled pixel, rows from the top, on the
  device: `resolve` reads the light's red, green and blue as Metal's does. `target(.light)`
  downloads them.
- `CUDARenderer` conforms to `FrameStyling` (and so to `FramePreparing`): `TakeFraming.prepare`
  gives it the look, the palette, the time and the painted arms of a moment of a take, as it
  gives `Renderer`.
- A full pass hands it the solver's own buffers: `externalPositions` with their offset,
  `externalFormation`, `setSmoothing`, and `setTracers` with the tracers' states, their motions
  and the massive tree's spacing records.
- The post-processing kernels of `Shaders` are shared and on CUDA since #277
  ([below](#the-post-processing-and-the-stills-277)), and the three reference frames of
  `Tests/Fixtures/engines/frames` are in every Linux check, within a tolerance.

## The post-processing and the stills (#277)

What turns the supersampled light into a frame, with the arithmetic Metal does it with, and a
first command on Linux that draws chosen frames of a take, so that the two engines can be
compared picture against picture. #278 draws a full pass with it.

| where | what |
| --- | --- |
| `Sources/SillageRender/Shaders.swift` | the work of the eight kernels as shared functions (`resolvePixel`, `plainCompositePixel`, `brightPixel`, `downsamplePixel`, `upsamplePixel`, `compactPixel`, `spikesPixel`, `compositePixel`); a Metal kernel only reads its textures, calls one and writes what it returns |
| `Sources/SillageRender/PostPlan.swift` | `PostPlan`: the passes of a frame's post-processing and the size of every image, for both renderers; `FrameGrain`; `BloomParams`, `CompositeParams`, `SpikeParams` |
| `Sources/SillageRender/FrameStyling.swift` | `FrameStyling`, which gives `apply(look)`, `apply(file)` and `prepare` to any renderer, and `GalaxyPalette` |
| `cuda/include/sillage_cuda_post.h`, `cuda/src/post.cu` | nine calls (the eight passes and the pack), the 8 entry points and their launches |
| `Sources/SillageCUDA/CUDAPost.swift` | executes a `PostPlan` over fp32 images, packs the picture |
| `Sources/SillageCUDA/CUDATakeStills.swift` | what `TakeExport` does for Metal: a frame of a take as an export draws it |
| `Sources/SillageCUDA/PNG.swift` | 8-bit PNGs, read and written |
| `Sources/SillageCUDA/CUDAStillChecks.swift` | the measures, and the comparison with Metal's stills |
| `Sources/sillage-cuda/main.swift`, `scripts/linux.sh tool` | the command |
| `scripts/still-pairs.py` | the pairs side by side |
| `cuda/tests/post_passes.cu`, `Tests/SillageRenderTests/PostPlanTests.swift`, `Tests/SillageCUDATests/CUDAPostTests.swift` | the tests |

### The kernels

`resolve`, `plainComposite`, `brightPass`, `downsample`, `upsampleAdd`, `compactLight`,
`diffractionSpikes` and `composite` are `cuda` in `cuda/kernels.txt`. Each is a thread a pixel
of the image it writes and none needs a block barrier, so all eight run on the CPU target. The
shared function is the Metal kernel's body, line for line, with its texture reads in
`postRead`, `postSample` and `postExtent` ([one-kernel-source.md](one-kernel-source.md)) and
the float4 it writes as its result. A CUDA entry point is a 16 by 16 block over the image,
the bounds test and a `put`; its images are four floats a texel, where Metal's are
`rgba16Float` textures, and its bilinear filter is `msl_texture.h`'s, where Metal's is its
GPU's. The pack (`packPixels`) is the one kernel without a Metal twin: it writes the picture as
bytes the way Metal's `rgba8Unorm` write does, rounded to nearest even, clamped, a number that
is not one read as 0.

The shared text was also where the grain could not be shared as it stood. `hash2` takes the
sine of `dot(v, (127.1, 311.7))`, of the order of 1e5 where a float's last bit is 0.008, and
keeps the fraction of 43,758 times it: the last bit of that argument decides the hash. Two
places let the two engines round it alike or not, and the Hubble look held 33 to 35 dB against
Metal's frame for them and for nothing else:

- **The fused multiply-add.** Metal fuses the dot product; CUDA, built without contraction as
  the tree and the solver are, did not, and the two grains agreed on 52 to 55 % of the pixels
  (`cuda/tests/post_passes.cu` counts 20 % of a frame's hashes changing with the rounding
  alone). `hash2` now says `sin(fma(v.y, 311.7f, v.x * 127.1f))`, the fused form written out:
  46 to 48 dB.
- **The offset of the shot noise.** `composite` took `hash2(cell + 17.3f)` of the cell
  `float2(gid) + p.seed`. Metal's fast math adds the two uniform constants first and the pixel
  to their sum, which rounds elsewhere on a third of the pixels; the correlation of Metal's
  grain over the bright pixels, where the shot noise matters, was 0.48 with that order and 0.27
  with the one written. It is now `hash2(float2(gid) + (p.seed + 17.3f))`: 49 to 53 dB.

Both are changes of shared arithmetic meant to leave Metal's bytes as they are (the order and
the fusing Metal's compiler chose), each in a commit of its own, `git revert`able. They do: the
Mac drew 30 frames at 480 by 270 in each of the five looks of #276, `hubble` and `hubble-noweb`
with their grain among them, on main before this ticket and on this branch, twice each, and
the 150 PNGs are the same to the byte. They were found by correlating Metal's grain with the hash in each
form, on the dark pixels where the other noise term vanishes and the bright ones where it does
not.

### The plan

`PostPlan(settings:fade:grain:)` gives a frame's passes in order and the size of every image it
runs on, with the expressions `Renderer.encodePost` had: the raw look's one `plainComposite`;
otherwise `resolve`, the bright pass and the levels down while the bloom or the sharp spikes
need them, the levels back up, the spikes, and the composite with its bloom and spikes
images. The renderers execute it through a switch with no default, so **a pass added to
`PostPlan.Pass` stops both from compiling until they run it**, as for `FramePlan` and
`BarnesHutPass`. `PostPlan.Image` names what a pass reads and writes (`light`, `resolved`,
`down(n)`, `up(n)`, `sharpSource`, `sharpSpikes`, `spikes`, `output`); the Metal renderer maps
them to its textures, CUDA to its fp32 buffers, and both allocate from `PostPlan.sizes(for:)`:
the levels halve from half the picture's size while they stay at 8 by 8 or more. On Metal the
same pipelines, textures and bindings are encoded in the same order as before, which the Mac
checks by byte.

### The frame's settings

- **`FrameStyling`** gives `apply(look)`, `apply(file)` and `prepare` to a renderer that gives
  `restyle`, `setGalaxyColours` and `setDiskFrames`, the three that fill its own buffers.
  `Renderer` and `CUDARenderer` conform; the copies each had are gone.
- **`GalaxyPalette`** holds the palette, its ramps and whether any galaxy has one.
- **`FrameGrain`** is the grain's place in a run: `advance()` on every frame drawn that is not
  the raw look's, `skip(_:)` for the frames a resumed run did not draw (`skipFrames`). A still
  from the middle of a video sets it where that frame finds it (`setGrain(frame:)`), which is
  what an `export` of the whole video does by drawing the frames before it.

### The picture out

`CUDARenderer.picture(camera:format:)` draws the particle passes, runs the plan over the light
they left and returns the picture as 8-bit `rgb`, `rgba` or `bgra` bytes in pinned host
memory, valid until the next frame (`CUDAPost`). `develop(light:)` runs the post-processing over
a light of another engine's, with this renderer's look and grain. At 4K with supersampling 2
the light holds 0.53 GB in fp32 and the post-processing's images 0.4 GB, with 66 MB of bytes on the device and as much in pinned memory.

### `sillage-cuda still`

```
scripts/linux.sh tool
.build/linux/sillage-cuda still <take> --look <look> [--framing <massive take>] \
    --preset 4k --frames 0,200,900 --out <dir>
```

Frame N is the Nth frame of a video of the take at `--fps` (the captured rate by default),
drawn as `sillage-render export --stills` draws it: the camera `TakeFraming.replay` gives it,
the positions the take holds there, the smoothing lengths of the tree built over them, the
look, and the grain after N frames. PNGs go to `<dir>/<preset>-NNNN.png`, as an export names
them. `--look` is a look file or the name of one in `looks/` beside the take; the captured rate
comes from `hires.json` or `clip.json` beside it, or `--rate`; `--width` and `--height` set
another size. It runs on the GPU library or on the CPU target, whichever `scripts/linux.sh`
linked. On the CPU target a 480 by 270 frame of 200 k takes 0.2 to 1.6 s without the web, and
the first frame of a look with the web 35 s, the lace's bake; a frame of the fixture take's
3,013 particles takes 41 s at 1080p and 63 s at 4K.

With `--flight <file> --seconds 0,2.5,9` the frames are moments of a flight (#347), inside a
galaxy when it goes there: see [inside a galaxy](inside-a-galaxy.md).

### Tests

**Now, on the CPU target**, in every Linux check and on every push:

- `cuda/tests/post_passes.cu`, with `g++` and `clang++`: each pass on a small image against its
  arithmetic worked out by hand (the box average, the exposure curve, the bright pass's knee,
  the flat image kept flat by the two filters, the spikes' falloff, the composite's fade, sky
  and grain), the calls it refuses, the pack's rounding and its three layouts, and the hash.
- `PostPlanTests` (14 tests, also on the Mac): the passes of each kind of look, the levels'
  sizes, the grain's seed and what skipping does to it.
- `CUDA post-processing` (10 tests run here, of 13): the three reference frames of
  `Tests/Fixtures/engines/frames`, drawn from their take and held to Metal's (below); the three
  formats of one picture; a frame drawn twice, by another renderer and from three threads, the
  same bytes; the grain moving with the frame of a video; the raw look's exposure curve; a plan
  for other sizes and a light too small refused; a star's bloom; the PNG writer and reader, with
  and without zlib.
- `theStillsAgreeWithMetal`, an eleventh, when `SILLAGE_CUDA_RENDER_TARGETS` names the render
  folder of `assets/cuda-checks`: the comparison below.

**Written now, run on a GPU in #283**, each skipped on the CPU target with "needs an NVIDIA GPU
and libsillagecuda.a: #283 runs it":

- `theStillsAgreeWithMetalAt4K`: the comparison below at 3840 by 2160 with supersampling 2,
  from the folder `SILLAGE_CUDA_RENDER_4K` names (the Mac's `export --dump-targets` of #276's
  4K take, with `--stills <folder>/stills` of the same frames).
- `thePostProcessingOfA4KFrameIsTimed`: the passes of a look with bloom, sharp spikes and grain
  at 4K, the median of five frames after a first, on a `CUDAPOST4K` line.

### Against Metal

**The frames compared.** The take of #276 (scene-0031 at 200 k drawn from 50 k massive, 480 by
270) in its five looks, on its three shots (`close`, `wide`, `pericentre`: frames 4, 12 and 19
of a video at the captured 3 a second), against the PNGs `sillage-render export --stills`
drew on the M4 Max (`render/stills/` of `assets/cuda-checks`). Each is drawn three ways on the
CPU target:

- **drawn**: the CUDA engine as it is, the particle passes in fixed point;
- **half floats**: the particle passes blending in half floats as Metal's targets do, one
  thread, in Metal's order;
- **Metal's light developed here**: Metal's own accumulation (`light.f16`, #276) through the
  CUDA post-processing alone.

PSNR against Metal's frame over the red, green and blue of every pixel, and the mean absolute difference in levels of 255.

| look | shot | drawn | half floats | Metal's light developed here |
| --- | --- | --- | --- | --- |
| `hubble` | close | 52.4 dB, 0.065 | 52.6 dB, 0.047 | 52.7 dB, 0.040 |
| `hubble` | wide | 49.4 dB, 0.073 | 49.5 dB, 0.056 | 49.5 dB, 0.056 |
| `hubble` | pericentre | 50.5 dB, 0.075 | 50.7 dB, 0.051 | 50.7 dB, 0.048 |
| `hubble-noweb` | close | 52.5 dB, 0.062 | 52.7 dB, 0.043 | 52.8 dB, 0.040 |
| `hubble-noweb` | wide | 49.4 dB, 0.075 | 49.5 dB, 0.056 | 49.5 dB, 0.056 |
| `hubble-noweb` | pericentre | 50.5 dB, 0.075 | 50.7 dB, 0.050 | 50.7 dB, 0.048 |
| `red-vs-cyan` | close | 62.3 dB, 0.038 | 65.4 dB, 0.019 | 66.7 dB, 0.014 |
| `red-vs-cyan` | wide | 60.4 dB, 0.051 | 66.3 dB, 0.015 | 68.5 dB, 0.009 |
| `red-vs-cyan` | pericentre | 60.5 dB, 0.055 | 64.1 dB, 0.025 | 65.6 dB, 0.017 |
| `red-vs-cyan-column` | close | 62.1 dB, 0.039 | 64.9 dB, 0.020 | 66.7 dB, 0.014 |
| `red-vs-cyan-column` | wide | 60.4 dB, 0.051 | 66.3 dB, 0.015 | 68.5 dB, 0.009 |
| `red-vs-cyan-column` | pericentre | 60.3 dB, 0.056 | 63.7 dB, 0.027 | 65.5 dB, 0.018 |
| `raw` | close | 52.2 dB, 0.007 | 52.3 dB, 0.004 | exact |
| `raw` | wide | 55.6 dB, 0.002 | 55.6 dB, 0.001 | exact |
| `raw` | pericentre | 55.3 dB, 0.004 | 55.3 dB, 0.002 | exact |

- **The post-processing is Metal's.** Developed from Metal's own light, the raw look's three
  frames are Metal's to the byte, and `red-vs-cyan`, which runs `resolve`, the bright pass, the
  levels down and up, and `composite` with the sky, is 65.5 to 68.5 dB from it with the largest
  difference 3 to 9 levels and at most 0.002 % of the pixels over 8: the rounding of Metal's
  half float images and of its GPU's bilinear filter, which `msl_texture.h` writes at full
  precision.
- **What the fixed point costs is the accumulation, and nothing else.** In `red-vs-cyan` the
  frame as CUDA draws it is 60.3 to 62.3 dB from Metal's, and 63.7 to 66.3 when the particle
  passes blend in half floats as Metal's targets do: the 3 to 6 dB between them are the faint
  light that half floats round away and the fixed point keeps (#276 measured 0.01 to 0.6 %
  more light in these frames). The 1 to 2 dB from there to Metal's own light developed here
  are the particle passes' remaining differences with Metal's targets (#276: the lace's
  hand-written filter, the ties of the rasteriser). All 15 frames are 45.9 dB or more, the aim
  being 40.
- **The raw look's largest differences are single points a pixel apart.** Of its 129,600 pixels
  13, 2 and 5 are over 8 levels, up to 178, and the half float run has the same ones. The
  ones looked at are a point on one pixel in Metal's frame and on its neighbour in CUDA's,
  which reads as the ties of the rasteriser's sixteenths (#276, rule 5), not as light.
- **The grain is where `hubble` stands**, 49.4 to 52.8 dB, 0.06 to 0.10 % of its pixels over 8
  levels and none by more than 32, the film grain's amplitude. Before the two changes above
  they were 32.9 to 35.6 dB, 6 to 11 % over 8, and the same whether the particle passes or
  Metal's own light fed the post-processing: the grain alone. What remains are single pixels
  scattered over the frame (about a hundred of 130,000), which reads as the sine itself landing
  the other side: Metal's `sin` is its GPU's, CUDA's `sinf` is not. It was not traced further.
- **`hubble` with and without the web are within 0.1 dB of each other**: the grain sets both.

**The pairs**, on `assets/cuda-checks` under `docs/spikes/cuda-checks/stills/compare/`, with
`comparison.md` and the script that draws them (`scripts/still-pairs.py`): Metal's frame, the
CUDA frame and their difference side by side, white at 32 levels of 255.

| look | | | |
| --- | --- | --- | --- |
| `hubble` | [close](https://raw.githubusercontent.com/pierregc/sillage/assets/cuda-checks/docs/spikes/cuda-checks/stills/compare/pairs/hubble-close.png) | [wide](https://raw.githubusercontent.com/pierregc/sillage/assets/cuda-checks/docs/spikes/cuda-checks/stills/compare/pairs/hubble-wide.png) | [pericentre](https://raw.githubusercontent.com/pierregc/sillage/assets/cuda-checks/docs/spikes/cuda-checks/stills/compare/pairs/hubble-pericentre.png) |
| `hubble-noweb` | [close](https://raw.githubusercontent.com/pierregc/sillage/assets/cuda-checks/docs/spikes/cuda-checks/stills/compare/pairs/hubble-noweb-close.png) | [wide](https://raw.githubusercontent.com/pierregc/sillage/assets/cuda-checks/docs/spikes/cuda-checks/stills/compare/pairs/hubble-noweb-wide.png) | [pericentre](https://raw.githubusercontent.com/pierregc/sillage/assets/cuda-checks/docs/spikes/cuda-checks/stills/compare/pairs/hubble-noweb-pericentre.png) |
| `red-vs-cyan` | [close](https://raw.githubusercontent.com/pierregc/sillage/assets/cuda-checks/docs/spikes/cuda-checks/stills/compare/pairs/red-vs-cyan-close.png) | [wide](https://raw.githubusercontent.com/pierregc/sillage/assets/cuda-checks/docs/spikes/cuda-checks/stills/compare/pairs/red-vs-cyan-wide.png) | [pericentre](https://raw.githubusercontent.com/pierregc/sillage/assets/cuda-checks/docs/spikes/cuda-checks/stills/compare/pairs/red-vs-cyan-pericentre.png) |
| `red-vs-cyan-column` | [close](https://raw.githubusercontent.com/pierregc/sillage/assets/cuda-checks/docs/spikes/cuda-checks/stills/compare/pairs/red-vs-cyan-column-close.png) | [wide](https://raw.githubusercontent.com/pierregc/sillage/assets/cuda-checks/docs/spikes/cuda-checks/stills/compare/pairs/red-vs-cyan-column-wide.png) | [pericentre](https://raw.githubusercontent.com/pierregc/sillage/assets/cuda-checks/docs/spikes/cuda-checks/stills/compare/pairs/red-vs-cyan-column-pericentre.png) |
| `raw` | [close](https://raw.githubusercontent.com/pierregc/sillage/assets/cuda-checks/docs/spikes/cuda-checks/stills/compare/pairs/raw-close.png) | [wide](https://raw.githubusercontent.com/pierregc/sillage/assets/cuda-checks/docs/spikes/cuda-checks/stills/compare/pairs/raw-wide.png) | [pericentre](https://raw.githubusercontent.com/pierregc/sillage/assets/cuda-checks/docs/spikes/cuda-checks/stills/compare/pairs/raw-pericentre.png) |

**The three reference frames of the repository**
(`Tests/Fixtures/engines/frames`, 256 by 144, one frame of a 3,013 particle take), drawn from
their take: `red-vs-cyan` 68.0 dB, `ember` 53.2 dB and `webb` 50.8 dB, the largest difference 2,
31 and 30 levels. The test holds the first to 60 dB and the two with grain to 48, and the share
of pixels over 8 levels to 0.01 %, 0.3 % and 0.3 %.

### What waits for #283

- The comparison at 4K, and every number of the post-processing's time: on the CPU target
  neither means anything. The test and its line are written.
- The post-processing's passes on a GPU at all: they have been compiled for sm_86, sm_89 and
  sm_120 and are in the PTX with no double precision instruction, but the CPU target is the
  only place they have run.
- Whether the float copies of the light and the dust (96 bytes a supersampled pixel) are worth
  their memory, now that the post-processing reads the light as floats.

### What #278 can rely on

- `CUDARenderer.picture(camera:format:)`, or `draw`, `finish` then `develop(format:)`, gives
  the frame as bytes in pinned host memory: `.bgra` for an encoder, `.rgb` for a PNG.
  `CUDATakeStills` draws a take's frames as `TakeExport` does, positions and smoothing lengths
  included, and is the model for a full pass that draws from a solver's buffers instead.
- `fade` and `skipFrames` are the Metal renderer's: a run that resumes moves the grain on by
  the frames it did not draw, and a crossfade goes through `fade`.
- `sillage-cuda` has one command, `still`; a full pass is `sillage-cuda`'s next.

## The full pass (#278)

The second pass of a hires (#239) on Linux: the run with its light tracers, each frame drawn in
every preset asked straight into its encoder, the key frames kept, a checkpoint about every hour
(#240) and `--resume`. The style stays on the Mac; the massive pass runs on either since #378
([below](#the-pass-that-writes-a-take-378)), and the videos come back. In phase 1 it runs end to end on the CPU target, at a
small scale; on a GPU it runs first in #283.

| where | what |
| --- | --- |
| `Sources/SillageRender/FullPass.swift` | `FullPassRun`, the flow both engines run; `FullPassEngine` and `FullPassEngineMaker`, what an engine gives it; `ProcessMemory` |
| `Sources/SillageRender/FullPassMetal.swift` | `MetalFullPassEngine`, what `sillage-render` runs a full pass on |
| `Sources/SillageRender/RunVideos.swift`, `RunVideos+Metal.swift` | the videos of a run: the shots, segments and drift, portable; the Metal drawing and the AVFoundation join |
| `Sources/SillageRender/KeyFrameTake.swift` | the key frames of a full pass, portable |
| `Sources/SillageCUDA/CUDAFullPass.swift` | `CUDAFullPassEngine` and `CUDAFullPassMaker`, the drawing of a preset |
| `Sources/SillageCUDA/FFmpegVideo.swift` | the encoders, the join and the frame count, through ffmpeg |
| `Sources/SillageCUDA/CUDAEngineCheck.swift` | the engine held to the reference outputs, and its record |
| `Sources/sillage-cuda/main.swift` | `sillage-cuda hires`, `check` and `status` |
| `Tests/SillageCUDATests/CUDAFullPassTests.swift` | the tests |

### One flow for both commands

`main.swift` held the full pass among the branches of its one loop. It now hands any run with
`--draw` to `FullPassRun`, portable, which `sillage-cuda hires` runs too, from the same command
line (`SceneFolder.hiresArguments`). What it holds, in the order `main.swift` ran it:

- the scenes, built from `scene.json` with the options a hires gives (`--dt`, `--dt-scale`,
  `--massive` and the rest) as `sillage-render` builds a run's, the drawn count's and the massive
  count's, its disks solved at the massive softening;
- the checkpoint's identity and `--resume`, which refuses a checkpoint of another run: its
  command line, scene, look, massive take, counts, step, presets and now its engine;
- the massive set and the tracers, drawn, or read back from the checkpoint;
- the settle, in chunks cut at the checkpoints' steps, and the frames: each stepped, the
  smoothing read off the solver's tree, then drawn in every preset with the massive take's
  cameras (`TakeFraming.replay`, the director's `ShotPlan` once for every preset) and looks
  (`TakeFraming.prepare`, the arms from `DiskFrame`), `--draw-stills` written as the encoders
  take them;
- the key frames of the massive pass's curves (`KeyFrames.pick`), every drawn particle at each;
- the checkpoints (`RunCheckpoint`, its files written aside and renamed, the videos cut into
  segments), and the end: the segments joined, the key frames written, `--state-out`, the
  videos put in place and the `full` section of `hires.json` with the events.

A full pass has no curves, so the story never runs on past its frames there (`storyGoesOn`
stays in `main.swift`, for the runs that keep curves).

**The engine behind a protocol.** `FullPassEngine` is what changes from one engine to the other:
the solver, the smoothing, a preset's drawing (`RunVideoDrawing`: a renderer to prepare each
frame on, and an encoder a video or a segment at a time), the join of the segments, the positions
for the key frames, what a take keeps of the drawn particles, the solver's state, its profile,
and its memory at the peak. `MetalFullPassEngine` is the code `main.swift` ran, moved: the same
passes on the same buffers in the same order, `Renderer(sharing:)` for each preset over the run
renderer, VideoToolbox and the AVFoundation join. `CUDAFullPassEngine` is the same over
`CUDABarnesHutSolver`, a `CUDARenderer` a preset and ffmpeg. **A change to the full pass is made
in `FullPassRun`, and it is a change on both engines.** The run renderer's own camera, director
and disk frames, which `main.swift` set every frame and no preset read, are not kept.

**The Mac keeps its bits.** The session on the Mac checked each step of the move on its own:
`./scripts/dev.sh check` (623 tests in 71 suites), and a 30 frame full pass of scene-0031 at 200 k
drawn from 50 k massive in 4K and vertical, with checkpoints, stills and the particles at the end,
run twice and once killed after a checkpoint and resumed: the takes, key frames, curves, end
state, `hires.json` and `keyframes.json` but for their durations, and the ten PNGs, the same to
the byte as on main (7bfae60), 19 digests of 19. `hires.json` gains `engine`, `gaps` and
`driftBound` in its `full` section, and a checkpoint's JSON `identity.engine` and `videos.gaps`;
a checkpoint written before, without an engine, is Metal's and resumes.

### The massive particles

A sample drawn on Linux is the Mac's to rounding, not to the bit (#272). So the Mac's massive
pass now writes the massive set it sampled to `massive.bin` in the scene folder, in the format a
checkpoint keeps it (`RunCheckpoint.writeMassiveSet`, 64 bytes a particle), byte for byte the
`massive.bin` the Mac's own full pass writes into its checkpoint. `CUDAFullPassEngine` reads it,
samples the draw here for its light tracers, which carry no mass, and holds what it sampled of
the massive particles to the file: the same counts, galaxies and components, the masses within
1e-5 and every position within 0.01 kpc, or it refuses ("massive.bin is not this draw's massive
set"). A full pass whose massive pass is older than this, and wrote no `massive.bin`, runs on the
Mac only.

### Only a checked engine runs

`sillage-cuda check` builds the reference tree of `Tests/Fixtures/engines/tree` and draws the
three reference frames of `Tests/Fixtures/engines/frames` with the libraries the command was
linked with, and holds them to what #281 holds the CPU target to: the tree's order, cells,
masses, moments, frame and levels to the bit, its lengths within 1e-6 and its spacing links to
the bit; the frames to 60 dB (`red-vs-cyan`) and 48 dB (`ember`, `webb`) of Metal's, and two frames of a
flight from inside the take's disk to 48 dB as well (#369,
[one-kernel-source.md](one-kernel-source.md#the-frames-from-inside-a-galaxy-369)). It writes
the outcome to `engine-check.json` beside the libraries, with the engine (`cuda-cpu` or
`cuda-gpu`), the device and a digest of `libSillageCore.so`, `libSillageRender.so` and
`libSillageCUDA.so`. **`sillage-cuda hires` refuses to start** without a record that passed, or
with one of another engine, device or build. `scripts/linux.sh engine-check` runs the C tests of
the CPU target first, `cuda/tests/solver_fixture.cu` and its walk fixture among them, then the
check. On a GPU the tree is built by the real kernels and the frames drawn by them; #283's
`scripts/gpu-box.sh setup` runs it first thing on every box. On the CPU target here:

```
check      tree: passed, 20000 particles, 3890 cells, as the fixture
check      frame red-vs-cyan: passed, PSNR 68.03 dB, mean difference 0.010, largest 2, 0.000 % of the pixels over 8
check      frame ember: passed, PSNR 53.17 dB, mean difference 0.043, largest 31, 0.095 % of the pixels over 8
check      frame webb: passed, PSNR 50.79 dB, mean difference 0.051, largest 30, 0.114 % of the pixels over 8
```

in 73 s.

### Drift

A CUDA full pass does not repeat a Metal massive pass to the bit (#274). On every frame the
massive take stored, `RunVideos` compares the solver's centres with the take's and keeps the
largest gap of a galaxy's centre (`gaps` in `hires.json`, a frame and a gap in kpc each, with
`drift` their largest and `checkedFrames` how many). Past `FullPassRun.driftBound`, 0.062 kpc,
the run prints a warning on the first frame and the summary says so, without stopping: over
2,000 steps of scene-0031 through its first pericentre the CUDA solver's centres parted from
Metal's by 0.019 kpc and Metal's from themselves after a one-bit change by 0.021 at most, and the
bound is three times the widest, as #274's test allows. On Metal, and on CUDA after a CUDA massive
pass, every gap is 0.

### Encoding

ffmpeg, the frames piped in raw (8-bit RGB): HEVC with libx265 and H.264 with libx264 at the
presets' rates (`VideoPreset.bitRate`, the codec's default for the size otherwise), tagged
`hvc1` as the Mac's are, ProRes 422 HQ with prores_ks (`-profile:v 3`, 10-bit 4:2:2), all in
BT.709, with the scene, author and licence in the file's metadata. A segment a checkpoint
interval, closed whole at each checkpoint; at the end the segments are joined with the concat
demuxer and `-c copy`, without encoding them again, and the video is checked by `ffprobe` to hold
as many frames as the segments, as many as were drawn. A video written whole has its frames
counted too. `SILLAGE_FFMPEG` and `SILLAGE_FFPROBE` name other binaries. NVENC is not used:
rented containers often do not expose it, and at 200 M a frame comes every 30 s or so, which
libx265 keeps up with; #283 can add it if it times otherwise.

Here: ffmpeg 6.1.1 of Ubuntu 24.04 (`apt-get install ffmpeg`), with libx264, libx265 and
prores_ks. libx265 and libx264 give the same bytes from the same frames run after run, which the
resume test relies on.

### How to run a full pass with `sillage-cuda`

**What it reads**: a scene folder as the Mac leaves it after `hires --pass massive` and the
style, or as `sillage-cuda hires --pass massive` leaves it ([below](#the-pass-that-writes-a-take-378)): `scene.json`, `clip.json`, `look.json`, `take.sillage` (the massive take, which frames
the videos), `curves-hires.csv` (for the key frames), `hires.json` (the massive pass's record)
and `massive.bin`. The folder sits in a batch folder in a library, as on the Mac
(`<library>/<batch>/<scene>`), since the status file goes to the library.

**The command**, once the engine is checked:

```
scripts/linux.sh tool engine-check
.build/linux/sillage-cuda hires <scene folder> --particles <drawn> --massive <massive> \
    --pass full --export 4k,vertical
```

with the options of the Mac's full pass that matter on Linux: `--checkpoint-every <minutes>` (60
by default, 0 for none), `--checkpoint-frames N` and `--checkpoint-steps N` (the interval
exactly), `--resume`, `--tracer-sort N` and `--tracer-sort-chunk N`, `--draw-stills 0,12`
(`--draw-stills-dir <dir>`), `--draw-divisor N` (every preset N times smaller on each side, for
checks), `--profile`, and `--threads N` for the CPU target's drawing. The draw and the clip's
options (`--particles`, `--massive`, `--frames`, `--dt-scale`) are the massive pass's, which a
full pass must lead on from. `SILLAGE_MAX_PARTICLES` caps the draw, two billion by default here.

**Following it**: every line goes to standard output, flushed a frame at a time (the settle by
fiftieths, then `frame NNNN  t=...  sim ...  smoothing ...  draw 4k ... ms, vertical ... ms
NN %, NNN s left`, the checkpoints as they are written), and the status file
`<library>/activity.json` says the stage, the progress, the detail and the estimated end, as the
Mac's does, and the events go to `<batch>/events.jsonl`. `sillage-cuda status <scene folder>`
prints them in a line. In a rented box the run goes in `tmux` or under `nohup`, its output in a
log ([gpu-rental.md](gpu-rental.md)).

**What it writes**, in the scene folder, as `sillage-render hires --pass full` does:
`exports/<preset>.<ext>` (`4k.mp4`, `vertical.mp4`), `keyframes.sillage` and `keyframes.json`,
the `full` section of `hires.json` (presets, frames, seconds, drawing seconds a preset, the
process's peak memory and the device's, the key frames, the drift and its gaps, the engine,
the resumes), and until the run ends `.checkpoint/` with its particles, state, `massive.bin`,
video segments and key frame blocks. A run that ends removes it. #283 adds how to do it on a
rented box.

### Tests

**Now, on the CPU target**, in every Linux check and on every push (`CUDA full pass`, about 90 s,
70 of them the engine check the suite runs once):

- `aFullPassWritesWhatTheMacsWritesAndRepeatsItsMassivePass`: a scene folder whose massive pass
  `sillage-cuda hires --pass massive` makes (`CUDAHires.run`, since #378; scene-0031 of the
  fixtures at 3,000 drawn from 1,500 massive, a look with the director), then `FullPassRun` from
  the command line `hiresArguments` gives `sillage-cuda hires --pass full`: both videos
  with every frame, the key frames, the `full` section with the engine, the memory, and a drift of
  0 on every stored frame: the full pass repeats its massive pass to the bit, on one engine as on
  Metal.
- `aRunStoppedAfterACheckpointAndResumedDrawsTheSameFrames`: #240's test. A run checkpointed every
  3 frames and 5 settle steps, stopped a frame after its checkpoint at frame 3 (its next segment
  open, its encoders stopped as a kill leaves them) and resumed, against one never stopped: every
  frame of both videos, decoded, the same; the particles and the solver's state at the end and
  the key frames the same; `resumes` 1.
- `segmentsJoinIntoOneVideoOfEveryFrame`, for HEVC, H.264 and ProRes: three segments encoded by
  ffmpeg, joined without encoding them again, nine frames in the video and within 30 dB of what
  went in, and a join that counts the frames otherwise refused.
- `aFullPassRefusesAnUncheckedEngineAndAnotherDraw`: no record, a record of other libraries, a
  record that failed, and a `massive.bin` one position of which moved by 1 kpc.

**With the Mac's full pass**, `theFullPassAgreesWithTheMacs`, when `SILLAGE_CUDA_FULL_PASS` names
the folder of branch `assets/cuda-checks` ([below](#against-the-macs-full-pass)): 57 minutes on
the CPU target here.

**Written now, run on a GPU in #283**, each skipped on the CPU target with "needs an NVIDIA GPU
and libsillagecuda.a: #283 runs it":

- `theFullPassAt8MAgreesWithTheMacs`: the comparison at 8 M drawn from 2 M massive, with the 13
  stills of [render-during-hires.md](render-during-hires.md) (frames 0, 50, 120, 200, 260, 330,
  400, 480, 560, 650, 750, 850 and 922), from the Mac's full pass at that size, whose folder
  `SILLAGE_CUDA_FULL_PASS_8M` names (`scene/` and `full/` as for the comparison below).
- `aRunOnTheGPUStoppedAndResumedDrawsTheSameFrames`: the resume test at 2 M drawn from 500 k.
- `aFrameOfTheFullPassIsTimed`: 20 frames at 8 M drawn from 2 M massive in 4K and vertical, a
  frame of the run and of each preset and the peak host and device memory on a `CUDAFULLPASS`
  line, against the Mac's full pass (#239: 2.0 s a frame, 101 ms 4K, 50 ms vertical, 12.1 GB).

### Against the Mac's full pass

**The run.** Scene-0031 of 2026-10-30-b drawn at 200 k from 50 k massive (150,207 light tracers,
49,793 massive visible, 75,000 halo), the scene's Webb look with the director, a clip at 3 frames
a second of 40 steps of 0.042 (0.19782 Myr) after a settle of 750 steps. The Mac ran the massive
pass, then the full pass over 24 frames, 156.3 to 338.3 Myr, through the first pericentre (frame
19, 306.6 Myr, the centres 6.59 kpc apart), in both presets at an eighth of their size
(`--draw-divisor 8`: 4K at 480 by 270, vertical at 134 by 240) with five stills of each:

```
sillage-render hires <scene> --particles 200000 --massive 50000 --dt-scale 3.5 --frames 24 \
    --take-interval 1 --pass massive
sillage-render hires <scene> --particles 200000 --massive 50000 --dt-scale 3.5 --frames 24 \
    --take-interval 1 --pass full --export 4k,vertical --draw-divisor 8 \
    --draw-stills 0,4,12,19,23 --draw-stills-dir <scene>/stills --checkpoint-every 0
```

The CUDA engine ran the same full pass on the CPU target from the Mac's scene folder after its
massive pass (`sillage-cuda hires`, the same options): the Mac's massive particles, its own
tracers, the Mac's massive take for the cameras and the drift. Both sides are on
`assets/cuda-checks` under `docs/spikes/cuda-checks/full-pass/`, `mac/` (a321df9) and `cuda/`
(994a15f), with their READMEs, logs, videos and stills. Both take the same shots (disk 0 frames 0
to 7, wide 8 to 16, pericentre 17 to 23) and the same key frames (0, 11, 19, 23).

**The stills**, PSNR against the Mac's, mean difference in levels of 255, share of the pixels
over 8 levels:

| frame | Myr | 4K | vertical |
| ---: | ---: | --- | --- |
| 0 | 156.3 | 50.9 dB, 0.076, 0.09 % | 50.1 dB, 0.069, 0.11 % |
| 4 | 188.0 | 51.9 dB, 0.097, 0.07 % | 50.6 dB, 0.083, 0.08 % |
| 12 | 251.2 | 50.1 dB, 0.066, 0.10 % | 48.4 dB, 0.095, 0.13 % |
| 19 | 306.6 | 43.3 dB, 0.485, 0.93 % | 45.4 dB, 0.375, 0.59 % |
| 23 | 338.3 | 40.9 dB, 0.738, 1.80 % | 42.4 dB, 0.593, 1.12 % |

Up to frame 12 the frames are as close as the renderer alone makes them: drawn from the same
positions, the looks with film grain came within 49 to 53 dB of Metal's (#277). From the
pericentre on, the dynamics parting shows on top: the same picture, its stars a fraction of a
pixel to a few pixels elsewhere ([frame 19 in 4K](https://raw.githubusercontent.com/pierregc/sillage/assets/cuda-checks/docs/spikes/cuda-checks/full-pass/cuda/pairs/4k-0019.png),
[frame 23](https://raw.githubusercontent.com/pierregc/sillage/assets/cuda-checks/docs/spikes/cuda-checks/full-pass/cuda/pairs/4k-0023.png):
Metal's frame, the CUDA frame, their difference white at 32 levels).

**The drift**, the largest gap of a galaxy's centre from the Mac's massive take on each of its 24
stored frames: 0.02 to 0.7 pc on frames 0 to 3, 0.6 to 1.9 pc on 4 to 13, 4.2 and 3.4 pc on 14
and 15, 0.8 to 2.3 pc on 16 to 22, then 19.6 pc on frame 23, 32 Myr past the pericentre, under
the 62 pc bound (`drift.csv`). #274's run of 2,000 steps at 20 k parted the centres by 18 pc.

**Particle by particle**, every drawn particle of the CUDA key frames against the Mac's, in the
takes' 21 bits an axis:

| key frame | Myr | tracers: median, 99 %, largest | massive visible |
| --- | ---: | --- | --- |
| start, 0 | 156.3 | 0.2 pc, 2.9 pc, 0.036 kpc | 0.2 pc, 3.0 pc, 0.029 kpc |
| approach, 11 | 243.3 | 1.4 pc, 24 pc, 0.29 kpc | 1.4 pc, 24 pc, 0.13 kpc |
| pericentre, 19 | 306.6 | 4.9 pc, 0.107 kpc, 0.88 kpc | 4.9 pc, 0.106 kpc, 1.27 kpc |
| end, 23 | 338.3 | 9.7 pc, 0.25 kpc, 2.4 kpc | 9.6 pc, 0.24 kpc, 5.5 kpc |

**The two full passes differ by the dynamics parting, and by as much as #275 measured.** The
tracers part from the Mac's exactly as the massive particles do, so the light stays on the mass;
and at the pericentre they are as far from Metal's as in #275's run (5.1 pc in the median, 0.11
kpc at the 99th percentile), where both engines stepped the same draw of tracers. Here the tracers
were drawn on each machine, a last bit apart (#272), and that adds nothing visible.

**To run it again**, on Linux, with the Mac's folder checked out from `assets/cuda-checks`:

```
git worktree add ../checks origin/assets/cuda-checks
SILLAGE_CUDA_FULL_PASS=../checks/docs/spikes/cuda-checks/full-pass/mac SILLAGE_CUDA_CHECKS_OUT=<out> \
    scripts/linux.sh test-cuda --filter theFullPassAgreesWithTheMacs
python3 scripts/still-pairs.py ../checks/docs/spikes/cuda-checks/full-pass/mac/full/stills \
    <out>/stills --out <out>/pairs --looks 4k,vertical
```

The test copies the Mac's scene folder to `<out>/library/2026-10-30-b/scene-0031`, runs the full
pass with the Mac's options (read from its `hires.json` and stills), or measures the one
`sillage-cuda hires` already ran there, and writes `stills.csv` and `drift.csv`; it holds each
still above 25 dB and the drift under the bound.

### What #278 measured

- **The Mac keeps its bits** through every step of the move (above), its check at 623 tests.
- **The CPU target runs the comparison in 57 minutes** here: the settle's 750 steps in 26
  minutes, then 1.8 to 2.1 s a step (1.46 in #275's session) and 1 to 3 s a frame for both
  presets at an eighth of their size, the first frame 38 s. The full pass peaked at 0.38 GB on the
  host and 0.29 GB held on the "device", the CPU target's buffers.
- **ffmpeg 6.1.1** of Ubuntu 24.04 has libx264, libx265 and prores_ks, and libx265 and libx264
  give the same bytes from the same frames run after run.
- **The workflow**: installing ffmpeg in the `swift:6.2-noble` container takes 18 to 20 s, the
  full pass's tests about 90 s (70 of them the engine check) and `sillage-cuda check` 32 to 45 s.
  With them the job of the formatter, the typecheck and the CUDA tests took 5 min 30 s on one run
  (the workflow 7 min 06 s) and 8 min 47 s on the next, the runners' own speed (its tests' step 3
  min 45 s, then 6 min 45 s): too near the ten minutes. So the CUDA engine's tests and command
  have a job of their own, `swift-cuda`, beside `swift-checks` (the formatter and the typecheck).
- **`scripts/linux.sh check`** passes with 490 tests in 53 suites, in 16 minutes on four cores.

## The pass that writes a take (#378)

The pass of a hires that writes the take, on Linux: one pass of every particle, which is all a
scene of today is (8 M visible on 12 M of dark matter, every particle massive), or `--pass
massive`, the massive particles of a draw with light tracers alone. With it a scene folder
explored on the Mac is computed whole on a machine with an NVIDIA GPU and goes back to the Mac
as a hires made there ([scenes-on-rented-gpus.md](scenes-on-rented-gpus.md)). No kernel is
added: every kernel the pass runs was `cuda` in `cuda/kernels.txt` already. In phase 1 it runs
end to end on the CPU target, at a small scale; on a GPU it runs first in #283 and the first
rented scene (#380).

| where | what |
| --- | --- |
| `Sources/SillageRender/TakePass.swift` | `TakePassRun`, the flow both engines run since #376, with its checkpoints since #377 |
| `Sources/SillageCUDA/CUDATakePass.swift` | `CUDATakePassEngine` and `CUDATakePassMaker` |
| `Sources/SillageCUDA/CUDAHires.swift` | `CUDAHires.run`, what `sillage-cuda hires` runs: the take pass, or `--pass full` |
| `Sources/SillageCUDA/CUDAFullPass.swift` | `CUDARunVideoDrawing`, a run's video through ffmpeg, the full pass's presets and the take pass's own |
| `Sources/sillage-cuda/main.swift` | the command |
| `Tests/SillageCUDATests/CUDATakePassTests.swift` | the tests |

### The engine

`CUDATakePassEngine` is `MetalTakePassEngine` over `CUDABarnesHutSolver`, and gives
`TakePassRun` what Metal's gives it:

- **The scene sampled here.** One pass of every particle samples the draw
  (`RestrictedSolver.sampleParticles`, as `CUDABarnesHutSolver.init(context:scene:)` does); a
  draw with tracers samples them into the solver's buffers as they come
  (`CUDABarnesHutSolver.lightTracers`); `--pass massive` draws the tracers to pick the same
  massive particles and drops them (`ParticleSystem.streamingLightTracers`, as `--massive-only`
  does on Metal). A sample drawn on Linux is the Mac's to rounding, not to the bit (#272): the
  scene is this machine's own, and `hires.json` says which engine ran it (`engine`, `cuda-gpu`
  or `cuda-cpu`, beside `peakDeviceBytes`). A full pass on the same machine reads the
  `massive.bin` this pass wrote and repeats it with a drift of 0.
- **The solver**: stepping, the step schedule's changes (`StepChangingSolver`), the centres and
  disk frames, the stars formed, the profile with `--profile`, its state, its particles written
  and restored for a checkpoint. The Barnes-Hut solver alone: a scene on the restricted solver,
  or `--solver` another, is refused.
- **The positions as the CPU reads them**, for the take and the curves: every held particle,
  tracers first, downloaded into pinned host memory once a step, with the massive visible
  particles' formation times for the stars formed. On the CPU target a download is a copy.
- **The smoothing lengths** written from the solver's tree, and **`hires.mov`** drawn by one
  `CUDARenderer` over the solver's buffers, at the clip's size, encoded by ffmpeg in H.264
  (`FFmpegVideo`), in segments when the run checkpoints, joined without encoding them again.
  `--no-video` draws none, for a run that only wants its take.
- **What a take keeps** of the drawn particles: the massive set with the formation times the run
  ended on, or with tracers what `drawnAttributes` gives, as Metal's.
- **`check()`**: a CUDA solver that fails stops stepping and keeps the failure; the flow asks
  after every stretch it steps and every frame, and stops with the failure rather than writing a
  take of frozen frames. Metal's has nothing to say.

`TakePassEngineMaker.refuseUnchecked` refuses a build whose `sillage-cuda check` did not pass, as
the full pass does, before anything is sampled or cleared.

### How to run it

**What it reads**: a scene folder as exploration leaves it on the Mac: `scene.json`, `clip.json`
and `look.json`, a few kilobytes, in a batch folder of a library (`<library>/<batch>/<scene>`),
since the status file goes to the library. Nothing large goes up.

**The command**, once the engine is checked:

```
scripts/linux.sh tool engine-check
.build/linux/sillage-cuda hires <scene folder> --particles 8000000
.build/linux/sillage-cuda hires <scene folder> --particles 8000000 --massive 2000000 --pass massive
```

with the options of the Mac's take pass that matter on Linux: `--particles`, `--massive`,
`--frames`, `--dt-scale`, `--dt-schedule off|story|<entries>` (the standard schedule by
default, as on the Mac), `--take-interval N`, `--checkpoint-every <minutes>` (60 by default, 0
for none), `--checkpoint-frames N` and `--checkpoint-steps N`, `--resume`, `--no-video`,
`--profile`, and `--threads N` for the CPU target's drawing. Without `--particles` it draws what
a night draws (8 M from 2 M). `SILLAGE_MAX_PARTICLES` caps the draw, two billion by default here.
Run again with `--resume` after an interruption, it picks up its own checkpoint, or starts over
when there is none.

**Following it**: as the full pass, every line on standard output (the settle by fiftieths,
then `frame NNNN  t=...  sim ...  smoothing ...  render ...` and the checkpoints as they are
written), `<library>/activity.json` and `<batch>/events.jsonl` as on the Mac, and `sillage-cuda
status <scene folder>`.

**What it writes**, in the scene folder, as `sillage-render hires` does: `take.sillage`,
`curves-hires.csv`, `hires.mov`, `hires.json` and, for `--pass massive`, `massive.bin`; until the
run ends `.checkpoint/` with its particles, state, massive set, the take's positions so far, the
curves and the video's segments. A run that ends removes it.

**Back on the Mac.** The folder is copied back into the library in its batch (the take, 15 to
25 GB for a scene of today, by `rsync`), and `look`, `export`, a full pass and the app read it as
a hires made there: the files and their formats are the same, and `SceneLibrary` shows it as a
hires from `hires.json` and the take. Nothing else has to be done. The cost model leaves out the
runs of another engine (`CostHistory.ranOnTheMac`): a scene computed on a 5090 would otherwise
teach the Mac it is several times faster than it is. The library has no index of hires runs to
refresh; `index.csv` is exploration's.

### Tests

**Now, on the CPU target**, in every Linux check and on every push (`CUDA take pass`), at the size
of the full pass's tests (scene-0031 of the fixtures at 3,000 particles, a look with the
director, 12 frames), every run through `CUDAHires.run`, what the command runs:

- `aOnePassHiresWritesWhatTheMacsWritesTheSameTwice`: a take the portable reader opens with its
  12 frames, its curves, `hires.json` with the engine and the device's memory, `hires.mov` with
  12 frames, no checkpoint left; run twice, the same take past its header, curves and end state,
  and the same video once decoded.
- `aTakePassKilledTwiceAndResumedWritesTheSameFiles`, for one pass of every particle, one with
  light tracers and a massive pass, each with the standard step schedule judged on the run's
  centres: #377's test. Stopped right after its first checkpoint in the settle, resumed, stopped
  two frames after the checkpoint before frame 5 (a segment open), refused when resumed with
  another command line or with a take cut short, and resumed to the end: the same take, curves,
  solver state, step switches, the same 12 frames handed to the encoder as PNGs, the same video
  decoded, `resumes` 2. After the massive pass, `--pass full` through the same command repeats
  it with a drift of 0 on its four stored frames.
- `aRunWithoutItsVideoLeavesNone`: `--no-video` writes the take and the curves, no video and no
  PNG, and takes away the `hires.mov` of an earlier run.
- `aTakePassRefusesAnUncheckedEngineAndAnotherSolver`: no engine check, before anything is
  written; the restricted solver.

The full pass's tests now make their massive pass through the same command
(`CUDAFullPassTests.massivePass`, `--pass massive --no-video`), rather than a loop of their own:
`aFullPassWritesWhatTheMacsWritesAndRepeatsItsMassivePass` holds the drift of 0 across the two
commands.

**With the Mac's massive pass**, `theTakePassAgreesWithTheMacs`, when `SILLAGE_CUDA_FULL_PASS`
names the folder of branch `assets/cuda-checks` the full pass's comparison reads
([above](#against-the-macs-full-pass)): its scene, clip and look, run again here with its
options (`--particles 200000 --massive 50000 --dt-scale 3.5 --frames 24 --take-interval 1 --pass
massive`, and `--dt-schedule off`, since the Mac's ran before step schedules), against its take
and its curves.

**Written now, run on a GPU in #283 and the first rented scene**, skipped on the CPU target:

- `aTakePassOnTheGPUKilledTwiceAndResumedWritesTheSameFiles`: the resume test at 2 M visible on
  3 M of dark matter.
- `aTakePassIsTimed`: a scene of today's size, 8 M visible on 12 M of dark matter, 20 frames at
  1080p with `--profile` (a step phase by phase on each `profile` line), a frame with its take
  and its video, the host's and the device's peak memory on a `CUDATAKEPASS` line, against the
  Mac's (#377: 0.45 s a step on the M4 Max, a peak of 6.5 GB with checkpoints).

### Against the Mac's massive pass

**The run.** The Mac's massive pass of the full pass's comparison ([above](#against-the-macs-full-pass)),
run again on the CPU target from its scene folder's `scene.json`, `clip.json` and `look.json`:
scene-0031 at 200 k from 50 k massive (150,207 light tracers drawn and dropped, 49,793 massive
visible, 75,000 halo), a settle of 750 steps, then 24 frames of 40 steps, 156.3 to 338.3 Myr,
through the first pericentre at frame 19:

```
sillage-cuda hires <scene> --particles 200000 --massive 50000 --dt-scale 3.5 --frames 24 \
    --take-interval 1 --pass massive --dt-schedule off --checkpoint-every 0
```

The sample is drawn here, the Mac's to rounding (#272): the same 49,793 massive visible
particles, the same 75,000 of the halo.

**The centres**, the largest gap of a galaxy's centre from the Mac's massive take on each of its
24 frames: 0.06 to 2 pc on frames 0 to 13, 0.7 to 3.5 pc on 14 to 21, 5.1 pc on frame 22, then
22.4 pc on frame 23, 32 Myr past the pericentre, under the 62 pc bound. The full pass's
comparison, which read the Mac's massive particles, measured 19.6 pc on the same frame against
the same take: drawing the scene here adds nothing that shows.

**The curves**: the separation of the two centres within 3.2 pc of the Mac's up to frame 22,
19.9 pc on frame 23; the extent within 0.005 % of the Mac's on every frame.

**Three frames of each take**, drawn by the same renderer (`CUDATakeStills`, the scene's look, 240
by 136), PSNR, mean difference in levels of 255, share of the pixels over 8 levels:

| frame | Myr | the two takes |
| ---: | ---: | --- |
| 0 | 156.3 | 51.4 dB, 0.117, 0.04 % |
| 12 | 251.2 | 71.5 dB, 0.004, 0 |
| 19 | 306.6 | 44.5 dB, 0.570, 0.72 % |

Frame 0 differs by a few stars a pixel apart, frame 12 by nothing visible, and frame 19 by the
dynamics parting at the pericentre, as the full passes did there (43.3 and 45.4 dB).

**The two massive passes are the same run, to the dynamics parting.** A scene folder explored on
the Mac and computed here gives the Mac the take it would have computed itself.

**To run it again**, on Linux, with the Mac's folder of `assets/cuda-checks` as for the full pass:

```
SILLAGE_CUDA_FULL_PASS=../checks/docs/spikes/cuda-checks/full-pass/mac SILLAGE_CUDA_CHECKS_OUT=<out> \
    scripts/linux.sh test-cuda --filter theTakePassAgreesWithTheMacs
```

The test copies the Mac's three files to `<out>/library/2026-10-30-b/scene-0031`, runs the
massive pass there (or measures the one `sillage-cuda hires` already ran), and writes
`take-pass.csv` and the stills, `stills/cuda-NNNN.png` and `stills/mac-NNNN.png`. It holds the
centres under the bound on every frame, the separation within twice the bound, the extent within
a percent, and each still above 25 dB.

### What #378 measured

- **The CPU target ran the comparison's massive pass in 19 minutes** (1,154 s): the settle's 750
  steps in 8 minutes, then 0.62 to 0.67 s a step and 0.3 s a frame of `hires.mov` at 480 by 270,
  the first frame 28 s; a peak of 0.25 GB. The M4 Max ran it in 10 s (6 ms a step). The checks of
  the branch ran on the same four cores during part of it, so these are upper bounds.
- **At the size of the tests** (3,000 visible on 4,500 of dark matter, 256 by 144): about 30 ms a
  step and 40 ms a frame drawn; 24 frames with their checkpoints, a `kill -9` and a resume in
  6.4 s, as the workflow's new step runs them.
- **The tests here**: `CUDA take pass`, 7 tests in 145 s, 123 of them the first, which waits for
  the engine check of the suite (about 70 s); `CUDA full pass`, 10 tests in 142 s, its massive
  pass now through `CUDAHires.run`; SillageRender's 441 tests in 68 s; the formatter and the
  strict concurrency typecheck.
- **`cuda/kernels.txt` is unchanged**: the pass runs no kernel that was not ported already.
- **Left for a Mac session**: opening once, in `export` and in the app, a take the CPU target
  wrote, as the ticket asks. The files are the Mac's formats, written by the same code
  (`Recording`, `RecordingFile`), and the portable reader opens them in the tests; the Mac's
  readers are not run here.

## The black hole close up (#336)

The close up of #314 (a star torn by a black hole, [black-hole-close-up.md](black-hole-close-up.md))
on CUDA: its run, the gas's grid, the lens and the splat, through the one kernel source.

| where | what |
| --- | --- |
| `Sources/SillageRender/HoleShaders.swift` | the work of the seven functions as shared functions: `holeClearCell`, `holeDepositTracer`, `holeResolveCell`, `holeColumnSum`, `holeStepTracer`, `holeSplat`, `holeSplatPixel` |
| `Sources/SillageRender/HoleSplats.swift` | what both engines compute on the CPU: `HoleStepParams`, `GasGrid`, `HoleSplatUniforms`, `HoleLook`, `HoleExposure`, `HoleSplats` (the draws of a frame and their uniforms), the field stars, `TidalStepping` and a take's `seek` |
| `cuda/include/sillage_cuda_hole.h`, `cuda/src/hole.cu` | three calls (`sc_hole_step`, `sc_hole_splat`, `sc_hole_finish`), the six entry points and their launches |
| `cuda/src/fixed.h` | the 64-bit fixed point the renderer's light accumulates in, now shared with the splat |
| `Sources/SillageCUDA/CUDAHole.swift` | `CUDATidalRun`, `CUDAHoleRenderer`, `CUDAHoleStill`, and `CUDAHoleCheck`, the comparison with `Tests/Fixtures/hole` that `sillage-cuda check` records |
| `Sources/sillage-cuda/main.swift` | `sillage-cuda black-hole still` |
| `Tests/Fixtures/hole/` | Metal's reference: a moment, the run 40 steps on, three stills |
| `cuda/tests/hole_passes.cu`, `Tests/SillageCUDATests/CUDAHoleTests.swift` | the tests |

- **The step** is `TidalRun.step` call for call: the grid emptied, each tracer deposited on the
  eight cells round it, the sums resolved to floats and summed by column, then each tracer
  stepped. The grid's sums were already 64-bit fixed point in the MSL itself (#332), two 32-bit
  atomics a value with the carry: integers add the same in any order, so a run repeats to the bit
  on a GPU as on the CPU target, whatever the threads.
- **The splat** is Metal's point done by hand, as the galaxies' passes are (#276): a thread a
  tracer calls `holeSplat` (the vertex function's work, the lens tables read and blended as
  `HoleLensSet` blends them), covers the point's square by the rasteriser's rules of `raster.h`,
  leaves a pixel alone where Metal's fragment discards, and adds `holeSplatPixel`'s value into
  the light in the renderer's fixed point. The draws (the tracers once an image, then the field
  stars once an image) and their uniforms are `HoleSplats`', which `HoleRenderer` and
  `CUDAHoleRenderer` both execute; the post-processing is `PostPlan`'s over that light.
- **`HoleShaders` reads `Shaders`**: Metal compiles it after `Shaders`, whose `blackbody` it
  calls, so its header includes `Shaders.h` and reads its names
  (`// kernel-sources: after Shaders`, [one-kernel-source.md](one-kernel-source.md)).
- **The lens tables are built on the CPU** (`HoleLensSet`, #333) for both engines and uploaded:
  half a second each in an optimised build, many seconds in a test build, which is why the
  fixture's views sit on a table's own distance.

### `sillage-cuda black-hole still`

```
scripts/linux.sh tool
.build/linux/sillage-cuda black-hole still <folder> out.png --at 2979 [--look film] [--width 1920 --height 1080]
```

One moment of the take of a scene folder made on the Mac (`black-hole run`, then `hires`), with
the view's options of `sillage-render black-hole still`: the run resumes from the frame the take
kept before `--at` and steps to it on CUDA, the exposure is the look's (`exposureAt`) or the
frame's own, and the picture goes to a PNG.

### Against Metal

`Tests/Fixtures/hole` holds a close up of 4,000 tracers (seed 336, the default scene otherwise,
on a grid of 64 by 128 by 16 cells so that the CPU target steps it in seconds), 6,000 steps after
the release, past the stream's first return; Metal's run 40 steps on; and three stills of that
later moment at 256 by 144: the physics look with three images, the photon ring at 19 r_s with a
thin disk's temperatures, and the hole drawn straight. Metal gives them again to the bit
(`TidalRunTests`). The CPU target is held to them in the workflow by `CUDAHoleTests` (the run)
and by `sillage-cuda check` (`CUDAHoleCheck`: the run, each still drawn twice, and the command
from a take of the two moments), which a GPU box runs first too:

| | measured | held to |
| --- | --- | --- |
| positions after 40 steps | 5.5e-7 of their distance, at most | 1e-5 |
| velocities | 4.7e-6 of their speed, at most | 1e-4 |
| the light a tracer gives | 1.2 % of the brightest at most, 2.9 % of the light on the mean | 5 % and 10 % |
| tracers swallowed | the same (none) | the same |
| still, physics | 55.0 dB, the largest difference 31 levels, 0.084 % of the pixels over 8 | 50 dB, 48, 0.2 % |
| still, ring | 55.2 dB, 17 levels, 0.084 % | the same |
| still, straight | 54.7 dB, 17 levels, 0.084 % | the same |

- **The light is the run's one loose number, and the MSL's arithmetic is why.** The viscosity
  takes `1 - keep` of a tracer's turning and gives `1 - keep²` of its energy to heat, with
  `keep = exp(-dt / (viscousOrbits · orbit))`: about `1 - 1e-6`. That difference of two floats
  near one keeps a bit or two of `exp`'s result, which Metal's fast maths and the C library round
  apart, so the heat of a tracer differs by a few percent from one engine to the other while its
  position agrees to 5e-7. Written with `expm1` the two would agree; Metal's bytes would change,
  so it is left to a ticket of the gas's own.
- **The stills are where #277's are.** About 0.08 % of the pixels are more than 8 levels off, by
  up to 17 to 31, the share #277 found in its looks with grain and traced to the grain's hash
  landing the other side of a rounding; here it was not traced further. Metal also blends in half
  floats where CUDA accumulates in fixed point.
- **The stills are not in the Swift tests.** A lens table takes most of a minute on the CPU of a
  test build (half a second optimised), with every core, and while the stills ran there the CUDA
  full pass's tests failed to repeat their massive pass in 4 runs of 7 (never without them, nor
  on main). The cause was not found: neither poisoned pinned memory nor `MALLOC_PERTURB_` made
  them fail alone. In `sillage-cuda check`, an optimised process of its own, the stills cost
  seconds and run beside nothing.
- **Metal's own bytes did not move.** A close up of 200 k tracers run and stilled eight ways
  (`physics` and `film` at three moments, `--straight --temperature radius`, three images
  without thinning) gives the same take and PNGs, to the byte, before the change, with the MSL
  shared, and with the Swift moved into `HoleSplats`.

## A flight's video (#382)

`sillage-cuda export <scene folder | take> --flight <file>`:
[flights.md](flights.md#the-export-on-cuda) says what it draws, its segments, `--resume` and
`--part`. Here, the engine's side of it.

### The stage of a flight's frames

`FlightFrames`, portable, decides a frame; `CUDATakeStills` is its `FrameStage`:

- **The take's positions at a moment.** `Recording.positions(at:into:)` decodes the four stored
  frames around the moment and weighs them, every core taking a share, straight into pinned host
  memory (`CUDAHostMemory`) the device reads from; a take read from a file is decoded from its
  mapping, with no copy. The bits are those of one particle at a time (`TakeDecodeTests`).
  Before, the decode built an array a particle and ran three to six times a still: seconds of
  one core at 8 M.
- **A moment staged once.** While a flight freezes time, or a still solves its exposure, the
  place in the take does not move: the positions, their tree and their lengths stay on the
  device and nothing is decoded again (`stagings` counts, for the tests).
- **The kernel lengths**, eased between the two captured frames around the moment as before
  (#347), the trees built at the take's own frames alone.
- **A render read back** for the exposure's measures, and the grain put where frame N of a video
  finds it. A still solves its trim with the grain where it stands once the target is measured,
  so that it is the same still whatever the run drew before it; drawn alone, it is the still it
  was, to the byte.

### Where a frame's time goes

`--profile` hands a `PhaseTimes` to the stage and to the renderer. Each phase (the take's
decode, the tree and the kernel lengths, the upload, the clear, each particle pass, the point
stars, the finish, the inside's resolve, the post-processing, the frame's set up, the exposure's
read back, the encoder) waits for the device before its time is read; a phase timed inside
another is taken off the outer one; and the export prints two tables, the exposure's pre-pass and
the frames, each ending on the rest no phase counted. The waits slow the run a little: it is for
measuring.

On the host, a frame of N particles costs the decode above, one pass over the positions each for
`Nearness.distance` and `MatterDepth.knots`, and the blend of the lengths. No step of the point
stars runs on the host with the GPU library: the listing, the read back of its count and the
draw are kernels. #283 saw one core busy for the whole of a still from inside an arm, user time
equal to wall time, and read it as point star work on the CPU. It is what the CUDA driver's wait
looks like, which spins a core while a kernel runs, with the old decode on top. That is read from
the code, not measured: #424 measures it, and whether the 50 to 110 s of such a still are the
GPU's own, in the up to eleven full-size renders a still from inside takes.

On the CPU target the fixture's flight (4 s, nine frames at two a second) at 96 by 54 takes
about a minute on four cores, 44 s of it the exposure's pre-pass: 25 draws over 17 moments.

### Large splats in a flight

From inside a disk the near kernels cover 10^4 to 10^5 supersampled pixels each. With the GPU
library a flight's frames set aside the splats past `CUDATakeStills.flightLargeSplatPixels`
(1,024 pixels) for the second way ("Large splats, two ways", above), in a list of a quarter of
the drawn particles at most, between 1,024 and 2^20 entries; a list that is full leaves the splat
to its own thread. The CPU target, which draws a pass from several host threads, keeps the first
way. `--large-splats <pixels>|off` chooses. Both ways lay the same bits
(`bothWaysForLargeSplatsDrawTheSameFrames`), so the choice is one of time alone, and it was made
without a GPU: #424 times both and sets the default, and #425 goes further if the profile says
so.

### Memory

`sc_context_free_memory` (`cudaMemGetInfo`) gives what the device has free, whichever process
holds the rest; `CUDAContext.freeMemory` is nil on the CPU target. After its first segment the
export prints the most it held, what is free and how many more of it would fit, and it turns an
out of memory error into a sentence with those numbers and what to do. A frame from inside
allocates its targets at twice the size (7680 by 4320 for 4K) and its list of stars: two or three
exports are what a 24 GB card holds (#283), and they slow one another. One export a GPU is the
rule, and `--part k/n` with `--device` the way to more GPUs.

### Tests

`CUDA flight export` (`CUDAFlightExportTests`), on the CPU target in every check, at 64 by 36 and
two frames a second:

| test | what |
| --- | --- |
| `theFixturesFlightExportsWithEveryFrame` | `inside.flight.json` whole: nine frames in three segments joined, the folder of segments gone, the eye inside the disk, the trims solved at 17 moments, and the frame at the look key equal to the still `sillage-cuda still --flight` draws there |
| `anExportStoppedResumedOrSplitIsTheSameVideo` | drawn in one go, stopped after a segment and resumed, split in `--part 1/2` and `2/2`: the same frames as drawn and the same file; a resume draws the missing segments alone, refuses another export's and leaves a whole video alone; without `--resume` it starts again |
| `withoutTheAutomaticExposureEveryFrameIsItsStill` | every frame of the video, at the keys and between them, equal to its still, and a frozen moment decoded once |
| `bothWaysForLargeSplatsDrawTheSameFrames` | a frame from inside, both ways, the same bits |
| `anOverlayIsRefusedOrLeftOut` | the words over a video refused, left out with `--no-overlay` |
| `theKeysOfAFlightAreDrawnAsStills` | `--flight-keys` and `--flight-at`, each still the one drawn alone |
| `aFlightIsDrawnFromTheFramesATakeHolds` | with `--framing`, from extracts of a run (#379): a moment the take holds is the picture the whole run gives, time flows through a span, a flight that leaves the frames held is refused before anything is drawn |
| `aPacedFlightSaysItsPace` | a stretch paced by the nearness (#406) |
| `thePlanKeepsTheExposureToTheBit` | `plan.json` read back to the bit, and what differs between two exports |

With the automatic exposure on, a still takes the trim of its moment alone and the video eases
the trims along the flight, so a frame of the video is its still only on a look key: #382 asked
for the frames at the keys equal to the stills, and that is the part of it that can hold.
`TakeDecodeTests`, portable, holds the decode to the bits of one particle at a time, at 16 and
21 bits an axis, in memory and from a file.

The workflow also runs the command: the fixture's flight exported, killed after its first
segments and resumed.

Skipped without a GPU, for #424: `aFlightInsideAnArmIsTimedIn4K`, a second of a flight inside an
arm of a take of millions of particles in 4K (`SILLAGE_CUDA_FLIGHT=<take>,<look>,<flight>`),
both ways for large splats to the same bits, with the profile and the peak device memory, on
`CUDAFLIGHT` lines beside the M4 Max's 94 to 360 ms a render.

### A film over several boxes (#513)

A long flight goes in contiguous pieces, one box each, every piece its own export:

```
.build/linux/sillage-cuda export take.sillage --look film.look.json --flight film.flight.json \
    --rate 30 --preset 4k --start 36 --duration 18 --out piece-03.mp4 --resume
```

Piece k starts at `--start k*D` and draws `D*fps` frames; the last one leaves `--duration` out
and runs to the end. Take D a whole number of frames, so the pieces abut. Every piece measures
the exposure of the whole flight before its first frame, whatever part it draws, so the pieces
agree and each box pays that pre-pass once (`plan.json` keeps it for `--resume`). The grain
starts again at each piece's first frame, so the joined film matches the one-box video up to the
grain. Join the pieces with ffmpeg's concat demuxer and `-c copy`. `--part k/n` is the other
way: one plan, the segments brought together on one box and joined there with `--resume`.

What goes up with the take: the look and the flight, read by path, and every file the flight
names by path, which is the dust screen's tile (`inside.dustScreen.tile`, its json and the two
`.f32` files beside it). The tile is read before the first frame, so a flight whose tile is
missing is refused then rather than drawn without it.

## The Sombrero film (#513)

What the film's look and flight add on Metal, drawn by the CUDA engine on one kernel text:

- **The deep sky (#512).** `skyFragment` is a kernel of a pixel over the light target, where
  Metal's triangle covers the frame: once the dust is finished, before the stars, or last when the
  bloom sees the sky apart (the sums are fixed point, so only that split cares). Its arithmetic
  is the shared `skyPixel` (the sky's light through the dust's column with the frame's reddening);
  `SkyParams`, portable, is built from the look's `sky` and the frame's camera as on Metal, and
  `FlightFrames` sets the sky's turn over the shutter as `TakeExport` does.
- **The bloom's shares (#509, #510).** With `inside.starBloom` or `sky.bloom` under one, the light
  laid before the point stars and before the sky is kept apart as the bloom's source, resolved
  with the frame and weighted as Metal weighs it; the bright pass reads it.
- **The look's dust reddening and dither.** `RenderSettings.reddening` gives the light passes
  their extinction; the composite applies the shared `ditherPixel`.
- **Held kernel lengths (#510).** `CUDATakeStills` eases every frame's lengths at the captured
  frame nearest `inside.heldLengths`.
- **The dust screen (#506, #508, #511).** Its functions are shared text, from the tile's
  realization to the dabs, their rings, volume, fade, grazing band, soft slabs, hole and slant:
  the resolve kernel calls `screenResolved` where Metal's inside library does, and the light and
  point star kernels `screenLightPixel` and `screenStarPixel` when the screen has a colour law
  (Metal's function constant 21). The carrier is drawn at the frame's own resolution, as Metal
  draws it under a screen (`CUDARenderer(screened:)`). `DustScreenTexels` reads the tile and its
  lut as Metal's loader does, rounds them to half floats as its r16Float textures hold them, and
  makes the tile's levels as `generateMipmaps` does, each texel the mean of the two by two above;
  `ScreenUniforms` comes from the same lines as `Renderer.encodeSplat`'s. The two textures are
  read through `ScreenTexture`, Metal's sampler on Metal and `msl_texture.h` on CUDA: the lut
  bilinear, the tile anisotropic over its levels, repeating across and held at its first and last
  radius (`clampsDown`). The filters are the textbook ones, not Metal's GPU's, which is why the
  screen's frame is held to the inside tolerance like the others. A tile CUDA cannot read, or
  dabs on a tile without a lut (which Metal draws without its dabs, with a line on stderr), are
  refused by name before the first frame.

The rest of #513's list already arrives through shared code: `starOldK` / `starYoungK`,
`starFrom` / `starFull`, `slabsWithin`, `slabsLog` (`InsideFrame`, `InsideUniforms`), `dustSlabs`
and the exposure's pre-pass (`FlightFrames`), `dustWidth` (`FramePlan`), and the renders a
shutter passes (`FlightFile.cameras`, `InsideBlur.subframes`, as `TakeExport` takes them).

`Tests/Fixtures/sombrero/recipe.json` lists four frames of the film's look over the engines'
small take: wide, from inside the dust layer, with the sky turning, and the dust layer again
through the dust screen with its dabs and colour law (`screen.flight.json`, a synthetic 64 by 16
tile from `make_tile.py`). The look's sky is the
film's at six times its brightness: at 128 by 72 the film's own changes a few pixels by a level or
two, which would hide an error in its port. `CUDASombreroTests`
draws them on the CPU target and holds them to Metal's at the inside tolerance once the Mac has
written them (`FlightFixture.command("sombrero")`); until then it says it waits.

## The inside of a galaxy (#592)

What #589, #590 and #591 add to a flight inside a disk, drawn by the CUDA engine on the same text:

- **The young stars' groups and the open clusters (#589, #591).** Metal draws them from copies of
  the particles' positions, kernel lengths and light, each young or clustered particle moved to its
  groups' place and its kernel tightened by the shared `gatherOne`. On CUDA `gatherDrawn`
  (`cuda/src/groups.cu`, `sc_gather_drawn`) runs it over the same entries, which `DrawnParticles`
  (portable, in `StarGroups.swift`) makes for both engines from the moment's groups and the
  globulars not grouped. `CUDARenderer` copies the three buffers once a frame that asks, gathers
  into them and draws from them; a frame without changes nothing. The entries are kept a moment.
- **The globulars' stars (#591).** `Globulars.choose` picks the clusters' particles for both
  engines and `Globulars.standing` writes how many particles each stands for, which
  `sc_render_massive.many` takes and `insideCount` / `insideFill` read when
  `InsideUniforms.manyStars` is set. A frame that asks for them without that buffer is refused.
- **The real field (#590).** Its arithmetic was shared already; the halo of a star past its cap is
  laid now too: `layStar` adds `starHaloShare` as `pointStarFragment` does, and the band a star is
  walked along reaches as far as the halo (`starRadius`, `band.h`), which
  `cuda/tests/star_band.cu` holds to `starHaloShare` over a third of its stars.
- **The take's groups.** `sillage-cuda export` and `still` load the scene's `groups` folder when the
  flight's `inside.starGroups` asks (`CUDATakeStills.groups`), and refuse a flight that asks
  without them, as the Mac's export does.

`Tests/Fixtures/galaxy-inside/recipe.json` lists three frames of a flight over the engines' small
take, at 128 by 72: from inside galaxy 0's disk looking at a young cluster of six (the groups and
an open cluster), across the disk (the field's bright stars and their halos), and 40 pc from a
globular that stands for 42 particles. The take has no groups of its own: `make_groups.cpp` groups
its 81 young particles by `scripts/star-groups.sh`'s rules, each joining the nearest star born before
it, into 34 complexes and 55 associations, the radii grown to the small take's spacing (5 and
2.5 kpc where the script's are 0.4 and 0.1). `FlightFixture` holds this fixture and the
Sombrero's; `SILLAGE_WRITE_FIXTURE=galaxy-inside ./scripts/dev.sh test --filter
FlightFixtureTests` writes Metal's frames, and `sillage-cuda check` holds the CUDA engine's to
them at the inside tolerance, as `CUDAGalaxyInsideTests` does on the CPU target:

| test | what |
|---|---|
| `theFramesAreDrawn` | each of the three frames neither black nor white |
| `theGroupsAndTheOpenClustersMoveTheYoungParticles` | groups and open clusters drawn, the frame another without the groups, and another without the clusters |
| `aGlobularsStarsStandForItsParticles` | close to a globular, at least an entry of eight point stars more for each of the 41 particles it adds, and the frame another |
| `theFieldsBrightStarsChangeTheFrame` | the field off changes the frame |
| `withThemOffTheFrameIsAsBefore` | the three switched off draw the frame of a flight that does not name them, to the bit |
| `aFlightThatAsksForGroupsWithoutThemIsRefused` | `starGroups` with no groups for the take is refused by name |
| `theFramesAreMetalsWithinTheTolerance` | the three frames against Metal's, at the inside tolerance and at Metal's exposure |

**At Metal's exposure.** The flight's automatic exposure solves each still's trim until its mean is
within `InsideExposure.tolerance` (5 %) of the target, and the two engines' renders, a little apart,
can end that solve at two points of the band. On the arm and the globular frames CUDA's ends 0.04
and 0.03 stops short of Metal's: a level of mean, 46 and 47 dB. `CUDAEngineCheck.atReferenceExposure`,
which `sillage-cuda check` and the test use for the flight fixtures, draws a frame that misses the
tolerance again at the trim, within `trimSlack` (0.2 stops) of the one solved, that gives Metal's
mean: 61 and 52 dB there. A frame that passes at its own trim, as every Sombrero frame does, is
drawn once.

Still Metal only: a particle's `neighbours` (#459), which the CUDA engine ignores. Not timed on a
GPU (none was rented for #592): the gather is up to three copies and a thread an entry.

## The dust in volume (#586)

The volume along the view (#582), the clouds (#583) and the bubbles round young clusters (#585),
drawn from the text Metal compiles, so that a scene drawn on a rented card has the Mac's dust.

**What was ported**

| kernel | what it does on CUDA |
|---|---|
| `volumeDustVertex`, `volumeWebVertex` | the massive particles' dust, plain or painted by the web, laid over the volume's coarse grid, a thread a grain that walks its layers and its square |
| `cloudVolumeVertex` | the clouds' clumps laid the same way, a thread a clump |
| `volumeFill` | a thread a column of the grid: eases each layer into its neighbours and sums them front to back, a face more than there are layers |
| `cloudVertex` | the clumps' columns into the frame's dust, over the rectangle Metal draws |
| `cloudGlowVertex` | their glow, and the HII light of the lit ones, into the light |

- **The read of the volume.** `volumeBehind`, which dims a star, an HII region or a field star by the
  dust in front of it, is one text over `VolumeTexture` and `volumeRead`: a `texture3d` and its sampler
  on Metal, `texels3d` and `sample_volume` (`msl_texture.h`, trilinear, clamp to edge) on CUDA.
- **The clouds' text.** `cloudDrawn` and `cloudGlowing`, which were in Metal's vertex functions,
  are shared too.
- **The host's part.** `DustClouds` and `DustBubbles` make the moment's clouds, their order from the
  camera and the bubbles' fade for both engines; `CUDARenderer.clouds` and `.bubbles` take them.
  `sillage-cuda export` and `still` load the scene's `clouds` folder when the look asks.
- **The order of the passes** is Metal's: the volume before all that reads it, no second stack of slabs
  to cross-fade, the glow after the dust is finished, no volume beside light tracers.
- **Large splats** (above) go for a grain in the volume, a clump and a clump's glow too, to the same bits.
- **Refused by name**: `dustClouds` without a `dustVolume` or without clouds for the take, and
  `dustBubbles` without both.

**What still differs from Metal**

- The volume is held in fixed point, 2^40 a unit, and read as 32-bit floats, where Metal's is half floats.
  A faint grain in a thick layer is kept here and rounded there.
- The filter between cells and layers is computed in 32-bit floats, where Metal's is its GPU's own.
- Memory: 8 bytes a cell of a layer and 4 a cell of a face. A 4K frame supersampled 2 with 128 layers
  takes about 0.8 GB for the volume, beside the 3.2 GB of the light and the dust.
- The web torn into clumps and spurs (`dustClumps`, `dustSpurs`, #571) and the HII regions drawn in the
  web (`nebulaWeb`, #543) are Metal's alone. Under `dustClouds` neither is drawn, the clouds standing in
  the web's place.
- Not timed on a GPU: none was rented for #586. The check on a card joins the next rented run.

`Tests/Fixtures/dust-volume/recipe.json` lists five frames over the engines' small take, at 128 by 72:
the clouds with their bubbles from above, edge on and from inside galaxy 0's disk, the web's dust in the
volume from above, and the grains' edge on. The take has no clouds of its own: `make_clouds.cpp` writes them
with `scripts/dust-clouds.sh`, its gas standing still, and moves three to each star of the last 40 Myr so
that a bubble fades them. `SILLAGE_WRITE_FIXTURE=dust-volume ./scripts/dev.sh test --filter
FlightFixtureTests` writes Metal's frames, and `sillage-cuda check` holds the CUDA engine's to them at the
inside tolerance, as `CUDADustVolumeTests` does on the CPU target:

| test | what |
|---|---|
| `theFramesAreDrawn` | each of the five frames through the volume, neither black nor white, the clouds in the first three |
| `eachPartChangesTheFrame` | the bubbles, the clouds and the volume each change the frame, from the three views |
| `bothWaysAndAnyThreadsGiveTheSameBits` | large splats set aside, and passes cut between threads, give the same bits |
| `cloudsTheLookDoesNotAskForAreLeft` | clouds given for a look without `dustClouds` change nothing |
| `aLookTheEngineCannotDrawIsRefused` | the three refusals, by name |
| `theFramesAreMetalsWithinTheTolerance` | the five frames against Metal's, at the inside tolerance and at Metal's exposure |

On the CPU target, against the frames the MacBook M6 wrote:

| frame | PSNR | mean apart | largest | pixels over 8 |
|---|---|---|---|---|
| clouds and bubbles, from above | 61.7 dB | 0.030 | 10 | 0.022 % |
| clouds and bubbles, edge on | 55.0 dB | 0.056 | 28 | 0.065 % |
| clouds and bubbles, from inside | 57.3 dB | 0.097 | 10 | 0.011 % |
| web in the volume, from above | 62.0 dB | 0.033 | 10 | 0.011 % |
| grains in the volume, edge on | 56.0 dB | 0.057 | 25 | 0.043 % |

## A take's video (#429)

`sillage-cuda export <scene folder | take>` without `--flight`: the video the Mac's `export`
draws with the look's camera, through the same segments, plan, `--resume` and `--part` as a
flight's (`CUDAExport`, which #382 named `CUDAFlightExport`).

- **`TakeFrames`**, portable, beside `FlightFrames`: the time track (`--speed` as a number, a
  `.time.json` or the story pace held with `--slow`), the camera of the look's plan along it
  (`TakeFraming.replay` with the track), the look, the time and the painted arms of each moment,
  and the exposure of a look that measures its own (#340), solved on up to seven of the frames
  drawn and held for the whole video, as `TakeExport.write` does without a flight. The plan
  keeps that scale to the bit; there is no target and no trim.
- **The stage** is the flight's (`FrameStage`), told not to ease: a moment's kernel lengths come
  from the tree built over its own positions, as the Mac's `SmoothingField` builds them every
  frame, and as `CUDATakeStills.still` always did.
- **Not here.** The visual pace draws the take small with Metal before the export: the track it
  writes beside the Mac's video is given as a file. A take of some moments of a run (key frames,
  extracts) is drawn along a flight only, as on the Mac. `TakeExport` is not moved onto
  `TakeFrames`: a Mac session does that with #426, Metal's bytes kept.

`CUDA take export` (`CUDATakeExportTests`), on the CPU target in every check, at 64 by 36 and two
frames a second, with the fixture's look on the director's plan:

| test | what |
| --- | --- |
| `everyFrameOfATakesVideoIsItsStill` | every frame of the take's video equal to `sillage-cuda still --frames` at that frame |
| `aTakesVideoStoppedResumedOrSplitIsTheSameVideo` | a look that measures its exposure: drawn in one go, stopped and resumed, split in two parts, the same frames and the same file under the same scale |
| `aSpeedDrawsTheVideoAlongItsTrack` | `--speed 2` and the track it writes, given back as a file, the same frames; `--speed` with a flight, `--slow` without the story pace, the visual pace and `--flight-keys` without a flight refused |

## A scene's preview (#430)

`sillage-cuda explore <scene folder> [options]` is `sillage-render explore` on the CUDA engine:
`SceneFolder.explorePlan`, portable and now what the Mac calls too, writes `clip.json` as the run
starts and gives the take pass its arguments (the preview's video, the curves, the thumbnail,
`--scene-out`, `--look-out`, `--story-cap`, the scene or a free draw); `TakePassRun` runs them on
`CUDATakePassMaker` with the folder as `explore`, so the clip gets the story the run followed, as
on the Mac. A generated scene that would show nothing exits 3, as there. The folder it leaves is
the one `hires` reads, here or on the Mac: a scene goes from an empty folder to its take and its
exports on Linux alone.

Not here: `look`, `style`, `palettes` and the grids, which draw sheets with Core Graphics and are
a person's choice made on the Mac. What a preview costs on a box beside the Mac waits for #424's
timings: a preview is a take pass at the preview's count, so its cost follows the take pass's.

`CUDA explore` (`CUDAExploreTests`), on the CPU target in every check, scene-0031 of the
fixtures at 3,000 particles:

| test | what |
| --- | --- |
| `anExploredSceneLeavesTheMacsFilesAndGoesOnToItsHires` | `clip.json`, `scene.json`, `look.json`, `preview.mov`, `curves.csv` and `thumbnail.png` written, the curves a row a frame of the preview, then `sillage-cuda hires` on that folder writes a take of the story's frames |
| `anEmptyFolderStartsAFreeDrawAtTheBatchsDefaults` | an empty folder with `--seed` and `--index` draws a generated scene, or refuses one that shows nothing |

## What waits for a GPU (#283)

Phase 1 ends with every CUDA entry point written and compiled by `nvcc`, and run on the CPU
target where it can. What only a GPU can run is written and skipped with "needs an NVIDIA GPU and
libsillagecuda.a: #283 runs it". #283 runs `scripts/linux.sh check` and
`scripts/linux.sh engine-check` on its box first, with the GPU library linked, so that:

- **every test of the CPU target runs again through the real kernels**, the seven `cuda gpu-only`
  ones of the tree among them (`gtBounds`, the radix sort's five, `gtSplit`), which the CPU target
  replaces with the CPU's own tree;
- **`sillage-cuda check` holds the GPU to the reference outputs** before anything long runs.

And these 19 tests, which skip without a GPU:

| suite | test | what |
| --- | --- | --- |
| `CUDA tree` | `aMergerAtTheStart` | a 500 k merger at t = 0: the tree to the bit, the lengths and spacing records against the CPU's |
| `CUDA tree` | `aMergerAfter200Steps` | the same 200 steps in, from a Metal take (`SILLAGE_CUDA_TREE_TAKE`) |
| `CUDA tree` | `theMassiveParticlesOfADump` | the 5 M massive particles of #283's 8 M walk dump (`SILLAGE_CUDA_TREE_DUMP`) |
| `CUDA tree` | `theBuildIsTimed` | the build at 2 M and 5 M, on a `CUDATREE` line |
| `CUDA solver` | `accelerationMatchesDirectSummationAt500k` | direct summation at 500 k over the tree its own kernels build |
| `CUDA solver` | `aMergerOf500kRepeatsToTheBitAndResumesFromItsCheckpoint` | 200 k drawn and 300 k of live halos, 200 steps twice and resumed from step 100 |
| `CUDA solver` | `aStepIsTimed` | a step at 2 M and 5 M massive, phase by phase, on a `CUDASOLVER` line |
| `CUDA solver` | `theTracersOf8MRepeatAndResume` | scene-0031 drawn at 8 M from 2 M with the radix sort, repeated and resumed to the bit |
| `CUDA solver` | `aStepWithTracersIsTimed` | 8 M, 50 M and 200 M drawn from 2 M massive, on a `CUDATRACERS` line with the peak memory |
| `CUDA renderer` | `theParticlePassesAgreeWithMetalAt4K` | the comparison of #276 at 4K from a take at 8 M (`SILLAGE_CUDA_RENDER_4K`) |
| `CUDA renderer` | `theFaintLightAt200MSurvivesTheAccumulation` | half floats against fixed point at 200 M, decade by decade, on `CUDARENDER` lines |
| `CUDA renderer` | `theParticlePassesAreTimed` | the particle passes at 4K at 8 M, 50 M and 200 M, wide and close, both ways for large splats |
| `CUDA post-processing` | `theStillsAgreeWithMetalAt4K` | the comparison of #277 at 3840 by 2160 (`SILLAGE_CUDA_RENDER_4K`) |
| `CUDA post-processing` | `thePostProcessingOfA4KFrameIsTimed` | the post-processing of a 4K frame, on a `CUDAPOST4K` line |
| `CUDA full pass` | `theFullPassAt8MAgreesWithTheMacs` | the full pass at 8 M against the Mac's, 13 stills (`SILLAGE_CUDA_FULL_PASS_8M`) |
| `CUDA full pass` | `aRunOnTheGPUStoppedAndResumedDrawsTheSameFrames` | #240's resume test at 2 M drawn from 500 k |
| `CUDA full pass` | `aFrameOfTheFullPassIsTimed` | a frame of the run and of each preset at 8 M, with the peak host and device memory |
| `CUDA take pass` | `aTakePassOnTheGPUKilledTwiceAndResumedWritesTheSameFiles` | #377's resume test at 2 M visible on 3 M of dark matter |
| `CUDA take pass` | `aTakePassIsTimed` | a scene of today's size, 8 M on 12 M: a step phase by phase, a frame with its take and its video, the peak host and device memory |

One more waits for #424's session rather than #283's: `aFlightInsideAnArmIsTimedIn4K`
(`CUDA flight export`, above).

Six more wait for data rather than a GPU, and run on the CPU target when their folder of branch
`assets/cuda-checks` is named; #283 runs them on its box too, at the sizes it names:
`aRunStaysWithinWhatChaosPartsTwoMetalRunsBy` (`SILLAGE_CUDA_CHECKS`),
`theLightStaysOnTheMassAsOnMetal` (`SILLAGE_CUDA_TRACER_CHECKS`), `theParticlePassesAgreeWithMetal`
and `theStillsAgreeWithMetal` (`SILLAGE_CUDA_RENDER_TARGETS`), and `theFullPassAgreesWithTheMacs`
and `theTakePassAgreesWithTheMacs` (`SILLAGE_CUDA_FULL_PASS`).

## Timed on an RTX 5090 (#424)

2026-11-21, rented on Vast.ai through `scripts/gpu-box.sh` (docs/notes/gpu-ledger.md). Scene-0031
of the fixtures at 8 M visible on 12 M of dark matter, the settle and 24 frames through the first
pericentre, then flights drawn from its take with `sillage-cuda export --profile`, frozen at
300 Myr, 13 frames of 4 s at 3 frames a second. `--profile` waits for the device after each phase.

**A massive step**, phase by phase (ms):

| | RTX 5090 | RTX 3090 | M4 Max |
| --- | ---: | ---: | ---: |
| step | 128 | 430 to 470 | 450 |
| force | 91 | 230 to 270 | |
| tree (bounds, Morton, sort, nodes, masses) | 10.5 | 33 | |
| halo centres and disk frames (CPU) | 11 | 35 | |

The whole run, 4,606 steps: 11.5 min on a 5090 behind a fast host (Norway, 64 cores), about 25
on another behind 16 slower cores, the GPU there busy half the time: the CPU work of a step (halo
centres, disk frames) is the host's. A box for scenes is chosen on its CPU too.

**A flight's frame on the 5090**, the default large splats:

| | 1080p | 4K |
| --- | ---: | ---: |
| wide, about 23 kpc from matter, 1 render, 1 M point stars | 1.5 s | 3.3 s |
| inside an arm, 0.7 to 0.2 kpc from matter, 4 renders, 26 to 49 M point stars | 9.4 s | 24 s (9 to 40) |

The device is busy the whole time (`nvidia-smi` at 100 %): #382's reading holds, the time is the
GPU's, not a CPU core's. An export from inside at 4K holds 5.3 GB of the device at most, 2.2 GB at
1080p.

**Where the 4K frames from inside an arm go** (13 frames, 52 renders, 310 s):

| phase | share | each |
| --- | ---: | ---: |
| pass pointStars | 76 % | 4.5 s a render |
| pass stars | 11 % | 0.63 s a render |
| paintedDust, webResolve, webCarrier | 3 % | |
| encode, set up, post-processing, decode | under 1 % | |
| the rest (host, waits) | 10 % | |

**The exposure's pre-pass**: 17 moments in 42 s for that flight, against 310 s for its frames: it
does not cost more than the video.

**Large splats**, 1 s of the same flight at 4K (3 frames): `off` 40.4 s a frame, `256` 10.3 s,
`1024` 9.2 s, `4096` 11.4 s, the four videos the same to the byte. `flightLargeSplatPixels`
stays at 1024.

**For #425**: a frame from inside is the point stars' pass, 4.5 s a render for 26 to 49 M stars
at 4K; the particle passes are a tenth of it. That pass is the one to make fast.

**Not measured**: the flight export's tests on the GPU (`CUDAFlightExportTests`), the resume and
the parts among them, and `aFlightInsideAnArmIsTimedIn4K`. They ran, but the box reached its
deadline and deleted itself before their output was fetched. A short session runs them again.

## Point stars along their streaks (#425)

**Why the pass was slow.** While the shutter is open a point star is the streak it leaves from
one camera to the next (#297): its point grows to hold the streak, `drawn + 2 size + 1.5` pixels
wide, and `starShare` lights only the thin box along it. Metal's rasteriser runs the fragment
over the whole square and discards the rest at no cost worth naming. The CUDA kernel walked that
whole square too, a thread a star: a streak of 300 pixels walked 90,000 pixels to light about
1,000. From inside an arm, with the camera moving, the near stars are such streaks.

**What changed.** A star's rows are walked only where its box crosses them (`cuda/src/band.h`):
the box in point coordinates, half its length along the streak and half its width across, two
pixels to spare on each side, and for each row the span of columns inside both. The set-aside
test of the second way counts the band's pixels, not the square's, and a block shares the rows
the band crosses, each as wide as the widest. Only which pixels are visited changed: every pixel
`starShare` gives light to is still laid, through the same shared functions, so the bits are the
same. `--whole-squares` (export) and `CUDARenderer.wholeSquares` walk the whole square again,
for the measure's before.

**Held on the CPU target.** `cuda/tests/star_band.cu`: 4,000 random streaks on a 1920 x 1080
frame, up to 480 pixels long, straight across, up, slanted by 1e-4, none at all, every pixel of
each square against `starShare`: none lit outside its band, and the bands walk 3.8 M pixels of
the squares' 69 M for 1.6 M lit. `CUDAInsideTests.aStreaksBandLaysTheBitsOfItsWholeSquare`: the
fixed-point light of streaks across, up, slanted and towards the stars, both ways for large
splats, the same bits with and without the band.

**Timed on an RTX 5090** (2026-11-26, `gpu.yml` run 45862075598, Vast.ai in Serbia,
0.56 $/h, 11 minutes, `scripts/spikes/point-stars-timing.sh`): a take of the fixture's scene-0031
at 8 M on 12 M (two frames at 13 Myr), then two frames of a video at 3 a second from inside its
disk in 4K, the eye 171 pc from matter and moving up to 660 pc a frame, each frame four renders
over its shutter, up to 21.4 M point stars a render (19.8 M in the last). Before is
`--whole-squares`, in the same build, on the same box:

| | before | after |
| --- | ---: | ---: |
| pass pointStars, a render | 10.17 s | 0.90 s |
| pass stars, a render | 0.27 s | 0.27 s |
| a frame | 44.5 s | 7.4 s |
| its point stars' share | 91 % | 49 % |

The PNGs of both are the same bytes. The exposure's pre-pass (25 moments, renders with no shutter
and so no streaks) is the same both ways: 34 ms of point stars a render. What is left of a frame
is half point stars and a third "the rest" (host and waits, 5 s of 15 for two frames): the next
gain is there or in the accumulation's atomics, not in the walk. A still has no shutter and so no
streaks: `--flight-keys` would time nothing.

**On the CPU target**, the script at 1080p and 20,000 particles (`PARTICLES=20000 PRESET=1080p`),
two frames 3.8 s into its flight, the eye moving up to 660 pc a frame within 1 kpc of matter, 8
renders: the frames' point stars took 18.2 s a render walking whole squares, 4.0 s along the
bands, the same bytes. The exposure's pre-pass, whose renders have no shutter, did not change
(0.80 and 0.79 s a render). A GPU's share is still to measure.

**Next if the pass stays long.** The light's accumulation through the compare and swap of
`addFixed`: a native 64-bit `atomicAdd` with the ceiling at 2^63, or screen tiles, as #425 lists.
