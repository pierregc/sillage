// The sticky gas's passes (#447) through sc_solver_sticky_gas, on the CPU target, over the massive tree
// of Tests/Fixtures/engines/walk laid out by sc_tree_upload. Metal wrote no reference for them, so each
// gas particle's velocity is held to the rule worked out another way: the cell found by climbing from
// the particle's leaf, its gas added in double one particle at a time.
#include "cuda_cpu.h"

#include <algorithm>
#include <cmath>
#include <cstdio>
#include <cstring>
#include <string>
#include <vector>

#include "sillage_cuda.h"
#include "BarnesHutShaders.h"

#if defined(SILLAGE_CPU)

namespace metal {
namespace BarnesHutShaders {

static int failures = 0;

static void expect(bool condition, const char *what) {
    if (condition) { return; }
    failures += 1;
    std::printf("cuda/tests/gas_passes.cu: %s\n", what);
}

static void ok(sc_status status, const char *what) {
    if (status == SC_OK) { return; }
    std::printf("cuda/tests/gas_passes.cu: %s: %s\n", what, sc_last_error());
    failures += 1;
}

template <class T>
static std::vector<T> load(const std::string &path) {
    std::vector<T> items;
    std::FILE *file = std::fopen(path.c_str(), "rb");
    if (!file) {
        expect(false, ("cannot open " + path).c_str());
        return items;
    }
    std::fseek(file, 0, SEEK_END);
    items.resize(size_t(std::ftell(file)) / sizeof(T));
    std::fseek(file, 0, SEEK_SET);
    size_t read = std::fread(items.data(), sizeof(T), items.size(), file);
    std::fclose(file);
    expect(read == items.size(), ("a short read of " + path).c_str());
    return items;
}

template <class T>
static sc_buffer *made(sc_context *context, const std::vector<T> &items) {
    sc_buffer *buffer = nullptr;
    ok(sc_buffer_create(context, items.size() * sizeof(T), &buffer), "a buffer");
    if (buffer) { ok(sc_buffer_upload(buffer, 0, items.data(), items.size() * sizeof(T)), "an upload"); }
    return buffer;
}

struct Rule {
    const char *name;
    StickyParams params;
};

static int run(const std::string &root) {
    const std::string walk = root + "/walk/";
    std::vector<BHNode> nodes = load<BHNode>(walk + "nodes.bin");
    std::vector<float4> massive = load<float4>(walk + "sorted.bin");
    std::vector<float> frame = load<float>(walk + "frame.bin");
    if (failures != 0) { return 1; }
    const uint32_t count = uint32_t(massive.size()), nodeCount = uint32_t(nodes.size()), depth = 20;

    // The levels, and each node's parent.
    std::vector<uint32_t> parent(nodeCount, 0u), starts(depth + 2u, nodeCount);
    uint32_t begin = 0, end = 1;
    for (uint32_t level = 0; level < starts.size(); ++level) {
        starts[level] = begin;
        uint32_t next = end;
        for (uint32_t n = begin; n < end; ++n) {
            int children = bhSignedCount(nodes[n]);
            for (int c = 0; c < children; ++c) { parent[uint32_t(bhRange(nodes[n])) + uint32_t(c)] = n; }
            if (children > 0) { next += uint32_t(children); }
        }
        begin = end;
        end = next;
    }

    // The fixture's particles in their tree's order, but for a shuffle, so that `order` counts. A
    // third is unformed gas, a sixth gas that has formed, and the first few carry no particle of it.
    const uint32_t first = 7;
    std::vector<uint> order(count);
    for (uint32_t slot = 0; slot < count; ++slot) { order[slot] = uint((uint64_t(slot) * 1201u) % count); }
    std::vector<float4> positions(first + count, float4(0.0f)), velocities(first + count, float4(0.0f));
    std::vector<float> mass(count), formation(count);
    std::vector<uint> component(count);
    uint32_t state = 12345u;
    auto random = [&]() {
        state = state * 1664525u + 1013904223u;
        return float(state >> 8) / 16777216.0f - 0.5f;
    };
    for (uint32_t slot = 0; slot < count; ++slot) {
        uint i = order[slot];
        positions[first + i] = float4(massive[slot].xyz, 0.0f);
        for (int a = 0; a < 3; ++a) { velocities[first + i][a] = random(); }
        mass[i] = 0.001f * (1.5f + random());
        bool gas = slot % 2u == 0u;
        component[i] = gas ? 2u : slot % 3u == 0u ? 3u : 0u;
        formation[i] = gas && slot % 3u != 0u ? 1e9f : 0.0f;
    }
    expect([&] {
        std::vector<uint> sorted(order);
        std::sort(sorted.begin(), sorted.end());
        for (uint32_t i = 0; i < count; ++i) { if (sorted[i] != i) { return false; } }
        return true;
    }(), "the shuffle is not one");

    sc_context *context = nullptr;
    ok(sc_context_create(0, &context), "a context");
    sc_tree_config treeConfig = {count, first, 16u, depth, nodeCount, 0, 1};
    sc_tree *tree = nullptr;
    ok(sc_tree_create(context, &treeConfig, &tree), "a tree");
    if (failures != 0) { return 1; }
    ok(sc_tree_upload(tree, nodes.data(), nodeCount, nullptr, order.data(), starts.data(), frame.data()),
       "the fixture's tree");
    std::vector<float> zeros(count, 0.0f);
    sc_buffer *positionBuffer = made(context, positions), *velocityBuffer = made(context, velocities);
    sc_buffer *accelerations = made(context, std::vector<float4>(count)), *massBuffer = made(context, mass);
    sc_buffer *sortedBuffer = made(context, massive), *formationBuffer = made(context, formation);
    sc_buffer *componentBuffer = made(context, component), *cost = made(context, zeros);
    std::vector<uint> walkOrder(first, 0u);
    sc_buffer *tracerOrder = made(context, walkOrder);
    sc_solver_config config = {count, first, 0, 1, 0};
    sc_solver_buffers buffers = {positionBuffer, velocityBuffer,  accelerations, massBuffer, sortedBuffer,
                                 formationBuffer, componentBuffer, nullptr,       cost,       nullptr,
                                 tracerOrder};
    sc_solver *solver = nullptr;
    ok(sc_solver_create(context, &config, &buffers, &solver), "a solver of the fixture");
    if (failures != 0) { return 1; }

    // Every particle's leaf, and how much gas each node holds.
    std::vector<uint32_t> leaf(count, 0u), held(nodeCount, 0u);
    for (uint32_t n = 0; n < nodeCount; ++n) {
        int signedCount = bhSignedCount(nodes[n]);
        if (signedCount > 0) { continue; }
        for (int k = 0; k < -signedCount; ++k) {
            uint i = order[uint32_t(bhRange(nodes[n])) + uint32_t(k)];
            leaf[i] = n;
            if (component[i] != 2u || formation[i] < 1e8f) { continue; }
            for (uint32_t up = n;; up = parent[up]) {
                held[up] += 1u;
                if (up == 0u) { break; }
            }
        }
    }

    // Soundspeed, rate, crossing, reach squared, step, jeans, minimum.
    const float far = 1e12f;
    std::vector<float> widths;
    for (uint32_t n = 0; n < nodeCount; ++n) { if (held[n] >= 16u) { widths.push_back(nodes[n].packed.x); } }
    std::sort(widths.begin(), widths.end());
    const float middle = widths[widths.size() / 2u];
    const Rule rules[] = {
        {"the cells of 16, no floor", {0.0f, 3.0f, 0.0f, far, 0.05f, 0.0f, 16u, 0u, 0u}},
        {"the cells of 64, a floor and a crossing", {0.02f, 3.0f, 0.5f, far, 0.05f, 0.05f, 64u, 0u, 0u}},
        {"a reach that bars the wide cells", {0.0f, 3.0f, 0.0f, middle, 0.05f, 0.0f, 16u, 0u, 0u}},
        {"a count no cell but the root holds", {0.0f, 3.0f, 0.0f, far, 0.05f, 0.0f, 1000000u, 0u, 0u}},
    };
    std::printf("the sticky gas through sc_solver_sticky_gas, %u particles in %u nodes, %u of them unformed gas\n",
                count, nodeCount, held[0]);
    for (const Rule &rule : rules) {
        const StickyParams &s = rule.params;
        ok(sc_buffer_upload(velocityBuffer, 0, velocities.data(), velocities.size() * 16u), "the velocities");
        ok(sc_solver_sticky_gas(solver, tree, &s, sizeof s), "sc_solver_sticky_gas");
        std::vector<float4> after(first + count);
        ok(sc_buffer_download(velocityBuffer, 0, after.data(), after.size() * 16u), "a download");

        // The gas of a cell, added once for all the particles that read it.
        struct Sum { bool made; double m, p[3], x[3]; };
        std::vector<Sum> sums(nodeCount, Sum{});
        size_t slowed = 0, expected = 0, touched = 0;
        double worst = 0.0;
        for (uint32_t i = 0; i < count; ++i) {
            const float4 &was = velocities[first + i], &is = after[first + i];
            if (component[i] != 2u || formation[i] < 1e8f) {
                touched += std::memcmp(&was, &is, 16) == 0 ? 0 : 1;
                continue;
            }
            uint32_t cell = leaf[i];
            while (cell != 0u && held[cell] < s.minimum) { cell = parent[cell]; }
            Sum &sum = sums[cell];
            if (!sum.made) {
                sum.made = true;
                for (uint32_t j = 0; j < count; ++j) {
                    if (component[j] != 2u || formation[j] < 1e8f) { continue; }
                    uint32_t up = leaf[j];
                    while (up != cell && up != 0u) { up = parent[up]; }
                    if (up != cell) { continue; }
                    double m = mass[j];
                    sum.m += m;
                    for (int a = 0; a < 3; ++a) {
                        sum.p[a] += m * double(velocities[first + j][a]);
                        sum.x[a] += m * double(positions[first + j][a]);
                    }
                }
            }
            double wanted[3] = {was.x, was.y, was.z};
            double squared = nodes[cell].packed.x, width = std::sqrt(squared), m = mass[i], others = sum.m - m;
            if (squared <= double(s.reachSquared) && others >= 0.5 * m) {
                double line[3], away = 0.0, closing = 0.0;
                for (int a = 0; a < 3; ++a) {
                    double x = positions[first + i][a];
                    line[a] = x - (sum.x[a] - m * x) / others;
                    away += line[a] * line[a];
                }
                away = std::sqrt(away);
                for (int a = 0; a < 3; ++a) {
                    line[a] /= away;
                    closing -= (wanted[a] - (sum.p[a] - m * wanted[a]) / others) * line[a];
                }
                double sound = std::max(double(s.soundSpeed), double(s.jeans) * std::sqrt(sum.m / (width * squared)));
                if (closing > sound) {
                    double lost = 1.0 - std::exp(-(double(s.rate) + double(s.crossing) * closing / width) *
                                                 double(s.timeStep));
                    for (int a = 0; a < 3; ++a) { wanted[a] += line[a] * (closing - sound) * lost; }
                    expected += 1;
                }
            }
            slowed += std::memcmp(&was, &is, 12) == 0 ? 0 : 1;
            for (int a = 0; a < 3; ++a) { worst = std::max(worst, std::fabs(double(is[a]) - wanted[a])); }
        }
        std::printf("  %s: %zu slowed, %zu by the rule, the largest gap %.2e of speeds up to 0.5\n", rule.name, slowed,
                    expected, worst);
        expect(touched == 0, "a particle that is not unformed gas was moved");
        expect(expected > 0 && worst < 1e-5, "a gas particle's velocity is not the rule's");
        bool tracers = std::memcmp(after.data(), velocities.data(), first * 16u) == 0;
        expect(tracers, "the pass wrote in front of the massive particles");
    }

    StickyParams wrong = rules[0].params;
    expect(sc_solver_sticky_gas(solver, tree, &wrong, sizeof wrong - 4u) == SC_INVALID_ARGUMENT,
           "parameters of another size were taken");
    SFParams forming = {};
    forming.nodeCount = nodeCount;
    forming.gasCell = 16u;
    expect(sc_solver_form_stars(solver, tree, &forming, sizeof forming, nullptr, 0u) == SC_INVALID_ARGUMENT,
           "a gas cell without its parameters was taken");

    sc_solver_destroy(solver);
    for (sc_buffer *buffer : {positionBuffer, velocityBuffer, accelerations, massBuffer, sortedBuffer, formationBuffer,
                              componentBuffer, cost, tracerOrder}) {
        sc_buffer_destroy(buffer);
    }
    sc_tree_destroy(tree);
    sc_context_destroy(context);
    return failures == 0 ? 0 : 1;
}

}  // namespace BarnesHutShaders
}  // namespace metal

int main(int argc, char **argv) {
    return metal::BarnesHutShaders::run(argc > 1 ? argv[1] : "Tests/Fixtures/engines");
}

#endif
