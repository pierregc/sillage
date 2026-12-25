#ifndef SILLAGE_NEIGHBOURS_H
#define SILLAGE_NEIGHBOURS_H

#include <cstdint>
#include <cstring>
#include <limits>
#include <vector>
#if defined(__SSE2__)
#include <immintrin.h>
#endif

#include "linear.h"
#include "parallel.h"

#if defined(__AVX512DQ__)
constexpr size_t WIDTH = 8;
#elif defined(__AVX__)
constexpr size_t WIDTH = 4;
#else
constexpr size_t WIDTH = 2;
#endif

// Eight numbers side by side, in as many of the machine's vectors as they take.
constexpr size_t LANES = 8, PARTS = LANES / WIDTH;
typedef double Doubles __attribute__((vector_size(WIDTH * sizeof(double))));
typedef int64_t Longs __attribute__((vector_size(WIDTH * sizeof(int64_t))));

struct Mask {
    Longs part[PARTS] = {};
};
struct Lanes {
    Doubles part[PARTS] = {};

    static Lanes load(const double *from) {
        Lanes v;
        std::memcpy(v.part, from, sizeof v.part);
        return v;
    }
    void store(double *to) const { std::memcpy(to, part, sizeof part); }
    double operator[](size_t lane) const { return part[lane / WIDTH][lane % WIDTH]; }
    void set(size_t lane, double value) { part[lane / WIDTH][lane % WIDTH] = value; }
};

#define EACH_PART(result, expression) \
    result out; \
    for (size_t i = 0; i < PARTS; ++i) { out.part[i] = expression; } \
    return out
inline Lanes operator+(const Lanes &a, const Lanes &b) { EACH_PART(Lanes, a.part[i] + b.part[i]); }
inline Lanes operator-(const Lanes &a, const Lanes &b) { EACH_PART(Lanes, a.part[i] - b.part[i]); }
inline Lanes operator-(const Lanes &a, double b) { EACH_PART(Lanes, a.part[i] - b); }
inline Lanes operator-(double a, const Lanes &b) { EACH_PART(Lanes, a - b.part[i]); }
inline Lanes operator*(const Lanes &a, const Lanes &b) { EACH_PART(Lanes, a.part[i] * b.part[i]); }
inline Lanes larger(const Lanes &a, const Lanes &b) { EACH_PART(Lanes, a.part[i] > b.part[i] ? a.part[i] : b.part[i]); }
inline Mask operator<=(const Lanes &a, double b) { EACH_PART(Mask, a.part[i] <= b); }
inline Mask operator>(const Lanes &a, double b) { EACH_PART(Mask, a.part[i] > b); }
inline Mask operator-(const Mask &a, const Mask &b) { EACH_PART(Mask, a.part[i] - b.part[i]); }
inline Mask operator&(const Mask &a, const Mask &b) { EACH_PART(Mask, a.part[i] & b.part[i]); }
inline Lanes operator&(const Lanes &a, const Mask &b) { EACH_PART(Lanes, (Doubles)((Longs)a.part[i] & b.part[i])); }
#undef EACH_PART
inline void operator+=(Lanes &a, const Lanes &b) { a = a + b; }

inline double sum(const Lanes &v) { return ((v[0] + v[1]) + (v[2] + v[3])) + ((v[4] + v[5]) + (v[6] + v[7])); }
inline int64_t sum(const Mask &m) {
    int64_t total = 0;
    for (size_t lane = 0; lane < LANES; ++lane) { total += m.part[lane / WIDTH][lane % WIDTH]; }
    return total;
}
// A bit for each lane that holds.
inline unsigned bits(const Mask &m) {
#if defined(__AVX512DQ__)
    return _mm512_movepi64_mask((__m512i)m.part[0]);
#elif defined(__AVX__)
    return unsigned(_mm256_movemask_pd((__m256d)m.part[0]) | _mm256_movemask_pd((__m256d)m.part[1]) << 4);
#else
    unsigned out = 0;
    for (size_t lane = 0; lane < LANES; ++lane) { out |= unsigned(m.part[lane / WIDTH][lane % WIDTH] & 1) << lane; }
    return out;
#endif
}

struct alignas(64) Eight {
    Lanes x, y, z;

    void set(size_t lane, Vec v) { x.set(lane, v.x), y.set(lane, v.y), z.set(lane, v.z); }
    Vec get(size_t lane) const { return {x[lane], y[lane], z[lane]}; }
    Lanes squared(Vec from) const {
        Lanes dx = x - from.x, dy = y - from.y, dz = z - from.z;
        return dx * dx + dy * dy + dz * dz;
    }
};

struct Box {
    Vec low{1e100, 1e100, 1e100}, high{-1e100, -1e100, -1e100};

    void hold(const Box &b) {
        low = {std::min(low.x, b.low.x), std::min(low.y, b.low.y), std::min(low.z, b.low.z)};
        high = {std::max(high.x, b.high.x), std::max(high.y, b.high.y), std::max(high.z, b.high.z)};
    }
};

// Points in leaves of eight and boxes in nodes of eight, cut in halves along the widest side. `at` gives the
// point each place of the tree holds, place / LANES its leaf.
class Tree {
  public:
    struct Node {
        Eight low, high;

        Lanes squared(const Box &from) const {
            Lanes none;
            Lanes x = larger(larger(low.x - from.high.x, from.low.x - high.x), none);
            Lanes y = larger(larger(low.y - from.high.y, from.low.y - high.y), none);
            Lanes z = larger(larger(low.z - from.high.z, from.low.z - high.z), none);
            return x * x + y * y + z * z;
        }
    };
    std::vector<uint32_t> at;
    std::vector<Eight> leaves;
    std::vector<std::vector<Node>> levels;   // the first over the leaves, the last a single node
    Box box;

    size_t size() const { return at.size(); }
    Vec point(size_t place) const { return leaves[place / LANES].get(place % LANES); }

    explicit Tree(const std::vector<Vec> &points) : at(points.size()), leaves((points.size() + LANES - 1) / LANES) {
        std::vector<Item> items(points.size());
        for (size_t i = 0; i < points.size(); ++i) { items[i] = {{points[i].x, points[i].y, points[i].z}, uint32_t(i)}; }
        if (!items.empty()) { split(items.data(), 0, items.size(), 5); }
        fit();
    }

    // The boxes, from the points: called again when these have been changed in place.
    void fit() {
        levels.clear();
        std::vector<Box> boxes(leaves.size());
        for (size_t place = 0; place < at.size(); ++place) { boxes[place / LANES].hold({point(place), point(place)}); }
        while (!boxes.empty()) {
            std::vector<Node> nodes((boxes.size() + LANES - 1) / LANES);
            std::vector<Box> above(nodes.size());
            for (size_t i = 0; i < nodes.size() * LANES; ++i) {
                Box child = i < boxes.size() ? boxes[i] : Box();
                nodes[i / LANES].low.set(i % LANES, child.low);
                nodes[i / LANES].high.set(i % LANES, child.high);
                above[i / LANES].hold(child);
            }
            levels.push_back(std::move(nodes));
            box = above[0];
            if (above.size() == 1) { break; }
            boxes = std::move(above);
        }
    }

  private:
    struct Item {
        double p[3];
        uint32_t at;
    };

    void split(Item *items, size_t begin, size_t end, int threads) {
        size_t count = (end - begin + LANES - 1) / LANES;
        if (count == 1) {
            for (size_t lane = 0; lane < LANES; ++lane) {
                bool held = begin + lane < end;
                const Item &item = items[held ? begin + lane : begin];
                leaves[begin / LANES].set(lane, held ? Vec{item.p[0], item.p[1], item.p[2]} : Vec{1e100, 1e100, 1e100});
                if (held) { at[begin + lane] = item.at; }
            }
            return;
        }
        double low[3], high[3];
        std::copy(items[begin].p, items[begin].p + 3, low);
        std::copy(items[begin].p, items[begin].p + 3, high);
        for (size_t i = begin + 1; i < end; ++i) {
            for (int k = 0; k < 3; ++k) {
                low[k] = std::min(low[k], items[i].p[k]);
                high[k] = std::max(high[k], items[i].p[k]);
            }
        }
        int axis = 0;
        for (int k = 1; k < 3; ++k) {
            if (high[k] - low[k] > high[axis] - low[axis]) { axis = k; }
        }
        // Halves of whole nodes, so that eight of a level stand together.
        size_t block = 1;
        while (block * LANES < count) { block *= LANES; }
        size_t middle = begin + std::max<size_t>((count / 2 + block / 2) / block, 1) * block * LANES;
        std::nth_element(items + begin, items + middle, items + end,
                         [axis](const Item &a, const Item &b) { return a.p[axis] < b.p[axis]; });
        if (threads > 0 && end - begin > 20000) {
            std::thread other([=, this] { split(items, begin, middle, threads - 1); });
            split(items, middle, end, threads - 1);
            other.join();
        } else {
            split(items, begin, middle, 0);
            split(items, middle, end, 0);
        }
    }
};

// The nearest points of a tree to each of a few places that stand close together. The leaves round them are
// found once, as far as the last group had to look, and again from farther if that was not enough.
class Near {
  public:
    std::vector<uint32_t> leaves;
    std::vector<double> squared;   // of each point of `leaves`, for the place in hand

    explicit Near(const Tree &tree) : tree(tree) {}

    // Every leaf within `far` of the places.
    void gather(const Vec *places, size_t count, double far) {
        around = Box();
        for (size_t i = 0; i < count; ++i) { around.hold({places[i], places[i]}); }
        reach = far;
        leaves.clear();
        if (!tree.levels.empty()) { visit(tree.levels.size() - 1, 0); }
    }

    // use(i, last) for each place, whose k nearest are the points whose `squared` is at most `last`.
    template <class Use> void each(const Vec *places, size_t count, size_t k, Use use) {
        k = std::min(k, tree.size());
        search(places, count, k, [&](size_t i) { return select(places[i], k); }, use);
    }

    // The place in the tree of the point nearest each place.
    void nearest(const Vec *places, size_t count, size_t *found) {
        size_t at = 0;
        search(places, count, 1, [&](size_t i) { return closest(places[i], at); }, [&](size_t i, double) { found[i] = at; });
    }

  private:
    const Tree &tree;
    double reach = 0, guess = 0;
    Box around;
    std::vector<double> shell;

    void visit(size_t level, size_t index) {
        unsigned in = bits(tree.levels[level][index].squared(around) <= reach * reach);
        for (; in; in &= in - 1) {
            size_t child = index * LANES + size_t(__builtin_ctz(in));
            if (level == 0) { leaves.push_back(uint32_t(child)); } else { visit(level - 1, child); }
        }
    }

    template <class Find, class Use> void search(const Vec *places, size_t count, size_t k, Find find, Use use) {
        if (reach == 0) { reach = 1e-3 * length(tree.box.high - tree.box.low) + 1e-9; }
        gather(places, count, reach);
        while (leaves.size() < std::min(k / LANES + 1, tree.leaves.size())) { gather(places, count, 1.5 * reach); }
        double farthest = 0;
        for (size_t i = 0; i < count; ++i) {
            double last = find(i);
            if (last > reach * reach) {
                gather(places, count, std::sqrt(last) * (1 + 1e-12));
                last = find(i);
            }
            farthest = std::max(farthest, last);
            use(i, last);
        }
        reach = 1.1 * std::sqrt(farthest) + 1e-9;
    }

    double closest(Vec place, size_t &at) const {
        double best = std::numeric_limits<double>::infinity();
        for (uint32_t leaf : leaves) {
            Lanes d = tree.leaves[leaf].squared(place);
            for (unsigned in = bits(d <= best); in; in &= in - 1) {
                size_t lane = size_t(__builtin_ctz(in));
                if (d[lane] < best) {
                    best = d[lane];
                    at = leaf * LANES + lane;
                }
            }
        }
        return best;
    }

    size_t count(double most) const {
        Mask held;
        for (size_t i = 0; i < squared.size(); i += LANES) { held = held - (Lanes::load(&squared[i]) <= most); }
        return size_t(sum(held));
    }

    // Fills `squared` and gives its k-th smallest: a bracket narrowed by counting, then sorted out.
    double select(Vec place, size_t k) {
        squared.resize(leaves.size() * LANES);
        for (size_t j = 0; j < leaves.size(); ++j) { tree.leaves[leaves[j]].squared(place).store(&squared[j * LANES]); }
        double least = -1, most = reach * reach;
        size_t under = 0, upto = count(most);
        if (upto < k) {
            most = *std::max_element(squared.begin(), squared.end());
            upto = squared.size();
        }
        for (int turn = 0; turn < 8 && upto - under > 32; ++turn) {
            double aim = double(k) + (turn % 2 ? -0.4 : 0.4) * std::sqrt(double(k));
            double share = (aim - double(under)) / double(upto - under), from = std::max(least, 0.0);
            double middle = from + (most - from) * std::min(std::max(share, 0.02), 0.98);
            if (turn == 0 && guess > least && guess < most) { middle = guess; }
            size_t held = count(middle);
            if (held >= k) { most = middle, upto = held; } else { least = middle, under = held; }
        }
        shell.resize(upto - under);
        size_t kept = 0;
        for (size_t i = 0; i < squared.size(); i += LANES) {
            Lanes d = Lanes::load(&squared[i]);
            for (unsigned in = bits((d <= most) & (d > least)); in; in &= in - 1) {
                shell[kept++] = squared[i + size_t(__builtin_ctz(in))];
            }
        }
        auto wanted = shell.begin() + long(k - under) - 1;
        std::nth_element(shell.begin(), wanted, shell.end());
        double last = guess = *wanted;
        size_t extra = size_t(std::count(wanted + 1, shell.end(), last));
        for (size_t i = squared.size(); extra > 0 && i-- > 0;) {
            if (squared[i] == last) {
                squared[i] = std::numeric_limits<double>::infinity();
                --extra;
            }
        }
        return last;
    }
};

#endif
