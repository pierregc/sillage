#ifndef SILLAGE_PARALLEL_H
#define SILLAGE_PARALLEL_H

#include <algorithm>
#include <atomic>
#include <cstddef>
#include <thread>
#include <vector>

// body(begin, end) over [0, count), in pieces of `grain` taken by every core.
template <class Body> void parallel(size_t count, size_t grain, Body body) {
    size_t pieces = (count + grain - 1) / grain;
    size_t workers = std::min<size_t>(std::max(1u, std::thread::hardware_concurrency()), pieces);
    std::atomic<size_t> next{0};
    auto work = [&] {
        for (size_t piece; (piece = next++) < pieces;) {
            body(piece * grain, std::min(count, (piece + 1) * grain));
        }
    };
    std::vector<std::thread> threads;
    for (size_t i = 1; i < workers; ++i) { threads.emplace_back(work); }
    work();
    for (auto &thread : threads) { thread.join(); }
}

#endif
