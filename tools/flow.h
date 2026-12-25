#ifndef SILLAGE_FLOW_H
#define SILLAGE_FLOW_H

#include <array>
#include <memory>

#include "neighbours.h"
#include "take.h"

constexpr size_t ANCHOR_EVERY = 8;    // one gas particle in eight is an anchor of the flow
constexpr size_t K_VELOCITY = 256;    // gas particles the mean velocity and its gradient are read on
constexpr size_t K_PLANE = 1024;      // anchors the layer's mid-plane is read on, about a kiloparsec round
constexpr int SUBSTEPS = 3;           // midpoint steps a stored frame
constexpr double STRETCH = 4;         // the most the flow may stretch or squeeze a blob along one axis

struct Anchor {
    std::array<float, 3> place, velocity, middle, normal;
    std::array<float, 9> gradient;
    float sheet;    // 1 where the gas is a sheet, 0 where it is a heap
};

inline std::array<float, 3> single(Vec v) { return {float(v.x), float(v.y), float(v.z)}; }
inline Vec wide(const std::array<float, 3> &v) { return {v[0], v[1], v[2]}; }

// The gas's mean flow at a stored frame: a tree and its anchors, in its order, for each galaxy.
struct Flow {
    struct Layer {
        Tree tree;
        std::vector<Anchor> anchors;
    };
    double time;
    std::vector<std::unique_ptr<Layer>> layers;
};

// Sums over the points `near` found, from the place they were looked for.
struct Moments {
    double count = 0;
    Vec mean;
    Mat spread;    // about the mean, summed
};
template <class Also> Moments moments(Vec at, const Tree &tree, const Near &near, double last, Also also) {
    Lanes x, y, z, xx, xy, xz, yy, yz, zz;
    Mask held;
    for (size_t j = 0; j < near.leaves.size(); ++j) {
        Mask in = Lanes::load(&near.squared[j * LANES]) <= last;
        if (!bits(in)) { continue; }
        const Eight &leaf = tree.leaves[near.leaves[j]];
        Lanes dx = (leaf.x - at.x) & in, dy = (leaf.y - at.y) & in, dz = (leaf.z - at.z) & in;
        held = held - in;
        x += dx, y += dy, z += dz;
        xx += dx * dx, xy += dx * dy, xz += dx * dz, yy += dy * dy, yz += dy * dz, zz += dz * dz;
        also(near.leaves[j], in, dx, dy, dz);
    }
    double n = double(sum(held));
    Vec total = {sum(x), sum(y), sum(z)}, mean = 1 / n * total;
    double sxy = sum(xy) - total.x * mean.y, sxz = sum(xz) - total.x * mean.z, syz = sum(yz) - total.y * mean.z;
    return {n, mean, {{{sum(xx) - total.x * mean.x, sxy, sxz}, {sxy, sum(yy) - total.y * mean.y, syz},
                       {sxz, syz, sum(zz) - total.z * mean.z}}}};
}

// The mid-plane of the gas layer round an anchor. A plane has two normals: this one is on the side the gas round it
// turns about, which is the same from one stored frame to the next.
inline void readPlane(Vec at, const Tree &tree, const std::vector<Eight> &velocity, const Near &near, double last,
                      Anchor &anchor) {
    Lanes u, v, w, turnX, turnY, turnZ;
    Moments m = moments(at, tree, near, last, [&](uint32_t leaf, const Mask &in, const Lanes &dx, const Lanes &dy, const Lanes &dz) {
        const Eight &moving = velocity[leaf];
        u += moving.x & in, v += moving.y & in, w += moving.z & in;
        turnX += dy * moving.z - dz * moving.y, turnY += dz * moving.x - dx * moving.z, turnZ += dx * moving.y - dy * moving.x;
    });
    Vec turn = Vec{sum(turnX), sum(turnY), sum(turnZ)} - cross(m.mean, {sum(u), sum(v), sum(w)});
    Mat axes;
    singular(m.spread, axes);
    double thickness = std::sqrt(length(m.spread.row[2]) / length(m.spread.row[1])), side = dot(axes.row[2], turn);
    anchor.place = single(at);
    anchor.middle = single(at + m.mean);
    anchor.normal = single((side < 0 || (side == 0 && axes.row[2].x > 0) ? -1.0 : 1.0) * axes.row[2]);
    anchor.sheet = float(std::min(std::max((0.9 - thickness) / 0.4, 0.0), 1.0));
}

// The mean velocity of the gas round an anchor and its gradient, by least squares.
inline void readMotion(Vec at, const Tree &tree, const std::vector<Eight> &velocity, const Near &near, double last,
                       Anchor &anchor) {
    Lanes u, v, w, flux[9];
    Moments m = moments(at, tree, near, last, [&](uint32_t leaf, const Mask &in, const Lanes &dx, const Lanes &dy, const Lanes &dz) {
        const Eight &moving = velocity[leaf];
        u += moving.x & in, v += moving.y & in, w += moving.z & in;
        flux[0] += moving.x * dx, flux[1] += moving.x * dy, flux[2] += moving.x * dz;
        flux[3] += moving.y * dx, flux[4] += moving.y * dy, flux[5] += moving.y * dz;
        flux[6] += moving.z * dx, flux[7] += moving.z * dy, flux[8] += moving.z * dz;
    });
    Vec total = {sum(u), sum(v), sum(w)};
    Mat lean = {{{sum(flux[0]), sum(flux[1]), sum(flux[2])}, {sum(flux[3]), sum(flux[4]), sum(flux[5])},
                 {sum(flux[6]), sum(flux[7]), sum(flux[8])}}};
    lean = lean + Mat{{-total.x * m.mean, -total.y * m.mean, -total.z * m.mean}};
    double ridge = 1e-3 * (m.spread.row[0].x + m.spread.row[1].y + m.spread.row[2].z);
    Mat gradient = lean * inverse(m.spread + ridge * identity());
    anchor.velocity = single(1 / m.count * total - gradient * m.mean);
    for (size_t row = 0; row < 3; ++row) {
        std::array<float, 3> g = single(gradient.row[row]);
        std::copy(g.begin(), g.end(), &anchor.gradient[row * 3]);
    }
}

// The velocity of each particle of a tree, in its order, from the stored frames either side.
inline std::vector<Eight> velocities(const Take &take, int before, int after, const Tree &tree,
                                     const std::vector<uint32_t> &particles) {
    std::vector<Eight> velocity(tree.leaves.size());
    double span = take.times[size_t(after)] - take.times[size_t(before)];
    parallel(tree.size(), 1 << 13, [&](size_t begin, size_t end) {
        for (size_t place = begin; place < end; ++place) {
            uint32_t particle = particles[tree.at[place]];
            Vec moved = take.place(after, particle) - take.place(before, particle);
            velocity[place / LANES].set(place % LANES, {moved.x / span, moved.y / span, moved.z / span});
        }
    });
    return velocity;
}

inline Flow readFlow(const Take &take, int frame, const std::vector<uint32_t> &gas) {
    int before = std::max(frame - 1, 0), after = std::min(frame + 1, take.frames - 1);
    Flow flow{take.times[size_t(frame)], {}};
    for (int galaxy = 0; galaxy < take.galaxies; ++galaxy) {
        std::vector<uint32_t> mine, chosen;
        for (size_t i = 0; i < gas.size(); ++i) {
            if (take.galaxy[gas[i]] != uint32_t(galaxy)) { continue; }
            mine.push_back(gas[i]);
            if (i % ANCHOR_EVERY == 0) { chosen.push_back(gas[i]); }
        }
        flow.layers.push_back(nullptr);
        if (chosen.empty()) { continue; }
        Tree gases(take.places(frame, mine));
        std::vector<Eight> velocity = velocities(take, before, after, gases, mine);
        auto layer = std::make_unique<Flow::Layer>(Flow::Layer{Tree(take.places(frame, chosen)), {}});
        const Tree &anchors = layer->tree;
        std::vector<Eight> anchorVelocity = velocities(take, before, after, anchors, chosen);
        layer->anchors.resize(anchors.size());
        parallel(anchors.size(), 64 * LANES, [&](size_t begin, size_t end) {
            Near plane(anchors), around(gases);
            for (size_t first = begin; first < end; first += LANES) {
                Vec places[LANES];
                size_t count = std::min(LANES, end - first);
                for (size_t i = 0; i < count; ++i) { places[i] = anchors.point(first + i); }
                plane.each(places, count, K_PLANE, [&](size_t i, double last) {
                    readPlane(places[i], anchors, anchorVelocity, plane, last, layer->anchors[first + i]);
                });
                around.each(places, count, K_VELOCITY, [&](size_t i, double last) {
                    readMotion(places[i], gases, velocity, around, last, layer->anchors[first + i]);
                });
            }
        });
        for (size_t place = 0; place < anchors.size(); ++place) {
            layer->tree.leaves[place / LANES].set(place % LANES, wide(layer->anchors[place].place));
        }
        layer->tree.fit();
        flow.layers.back() = std::move(layer);
    }
    return flow;
}

// The flow of the stored frames as they are asked for.
class Flows {
  public:
    Flows(const Take &take, const std::vector<uint32_t> &gas) : take(take), gas(gas) {
        if (take.frames < 2) { fail(1, "%s: a single stored frame, in which nothing moves", take.path.c_str()); }
    }

    const Flow &operator[](int frame) {
        auto found = held.find(frame);
        if (found == held.end()) {
            Clock clock;
            found = held.emplace(frame, readFlow(take, frame, gas)).first;
            say("  flow at frame %d: %zu anchors, %.1f s", frame, (gas.size() + ANCHOR_EVERY - 1) / ANCHOR_EVERY,
                clock.seconds());
        }
        return found->second;
    }
    void forget(int before) { held.erase(held.begin(), held.lower_bound(before)); }

  private:
    const Take &take;
    const std::vector<uint32_t> &gas;
    std::map<int, Flow> held;
};

// The flow at a few places that stand close together, from the anchor nearest each.
class Stream {
  public:
    const Anchor *nearest[LANES];
    Vec velocity[LANES];

    explicit Stream(const Flow::Layer &layer) : layer(layer), near(layer.tree) {}

    void read(const Vec *places, size_t count) {
        size_t found[LANES];
        near.nearest(places, count, found);
        for (size_t i = 0; i < count; ++i) {
            const Anchor &anchor = layer.anchors[found[i]];
            nearest[i] = &anchor;
            velocity[i] = wide(anchor.velocity) + gradient(i) * (places[i] - wide(anchor.place));
        }
    }
    Mat gradient(size_t i) const {
        const std::array<float, 9> &g = nearest[i]->gradient;
        return {{{g[0], g[1], g[2]}, {g[3], g[4], g[5]}, {g[6], g[7], g[8]}}};
    }

  private:
    const Flow::Layer &layer;
    Near near;
};

// A blob carried by the flow: where it is, and how the flow has turned and stretched it.
struct Blob {
    Vec place;
    Mat shape = identity();
};

// Splits places into groups that stand close together. body() makes what one core works with, which is then
// called on each group: its places, how many, and where each is in `places`.
template <class Body> void grouped(const std::vector<Vec> &places, Body body) {
    Tree tree(places);
    parallel(tree.size(), 64 * LANES, [&](size_t begin, size_t end) {
        auto each = body();
        for (size_t first = begin; first < end; first += LANES) {
            Vec group[LANES];
            size_t count = std::min(LANES, end - first);
            for (size_t i = 0; i < count; ++i) { group[i] = places[tree.at[first + i]]; }
            each(group, count, &tree.at[first]);
        }
    });
}

// Carries blobs of one galaxy from the later of stored frame `a` and their own `since` to stored frame `b`.
inline void carry(const Flow &a, const Flow &b, int galaxy, const std::vector<Blob *> &blobs,
                  const std::vector<double> &since = {}) {
    if (blobs.empty() || !a.layers[size_t(galaxy)] || !b.layers[size_t(galaxy)]) { return; }
    std::vector<Vec> places(blobs.size());
    for (size_t i = 0; i < blobs.size(); ++i) { places[i] = blobs[i]->place; }
    grouped(places, [&] {
        return [&, first = Stream(*a.layers[size_t(galaxy)]), second = Stream(*b.layers[size_t(galaxy)])](
                   const Vec *, size_t count, const uint32_t *whose) mutable {
            Vec at[LANES], middle[LANES];
            Mat shape[LANES];
            double begin[LANES], step[LANES];
            double span = b.time - a.time;
            for (size_t i = 0; i < count; ++i) {
                at[i] = blobs[whose[i]]->place;
                shape[i] = blobs[whose[i]]->shape;
                begin[i] = since.empty() ? 0.0 : std::min(std::max((since[whose[i]] - a.time) / span, 0.0), 1.0);
                step[i] = (1 - begin[i]) / SUBSTEPS;
            }
            for (int s = 0; s < SUBSTEPS; ++s) {
                first.read(at, count);
                second.read(at, count);
                for (size_t i = 0; i < count; ++i) {
                    double w = begin[i] + step[i] * s;
                    middle[i] = at[i] + 0.5 * step[i] * span * ((1 - w) * first.velocity[i] + w * second.velocity[i]);
                }
                first.read(middle, count);
                second.read(middle, count);
                for (size_t i = 0; i < count; ++i) {
                    double w = begin[i] + step[i] * (s + 0.5), dt = step[i] * span;
                    at[i] = at[i] + dt * ((1 - w) * first.velocity[i] + w * second.velocity[i]);
                    Mat turn = dt * ((1 - w) * first.gradient(i) + w * second.gradient(i));
                    shape[i] = (identity() + turn + 0.5 * (turn * turn)) * shape[i];
                }
            }
            for (size_t i = 0; i < count; ++i) { *blobs[whose[i]] = {at[i], shape[i]}; }
        };
    });
}

// A blob's shape with its stretches held within [1 / STRETCH, STRETCH], and no mirror.
inline Mat tame(const Mat &shape, double *longest = nullptr, double *shortest = nullptr) {
    Mat rows = shape, axes;
    singular(rows, axes);
    bool mirrored = determinant(shape) < 0, within = !mirrored;
    Mat out = {};
    for (int i = 0; i < 3; ++i) {
        double size = length(rows.row[i]), held = std::min(std::max(size, 1 / STRETCH), STRETCH);
        within = within && held == size;
        if (i == 0 && longest) { *longest = held; }
        if (i == 2 && shortest) { *shortest = held; }
        Vec along = i == 2 && size < 1e-9 * length(rows.row[0]) ? Vec{} : 1 / size * rows.row[i];
        Vec r = (i == 2 && mirrored ? -held : held) * along, t = axes.row[i];
        out = out + Mat{{t.x * r, t.y * r, t.z * r}};
    }
    return within ? shape : out;
}

#endif
