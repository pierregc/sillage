#include <tuple>

#include "flow.h"
#include "records.h"

static const char usage[] =
    "usage: star-groups <scene folder> --myr 395:410 | --frames 63,64 | --all [options]\n"
    "\n"
    "Writes the groups a take's young stars are born in, for a flight's \"starGroups\": true to draw, one file a\n"
    "stored frame: <scene folder>/groups/frame-NNNN.groups (docs/notes/star-groups.md).\n"
    "\n"
    "  --myr first:last    the stored frames round these megayears of the take\n"
    "  --frames a,b,...    these stored frames\n"
    "  --all               every stored frame\n"
    "  --oldest MYR        the oldest young star written (150)\n"
    "  --reach a,b         the complexes' and the associations' radii, kpc (0.4,0.1)\n"
    "  --out FOLDER        the folder written, <scene folder>/groups by default\n";

// What a star joins: a complex, then one of its associations.
struct Level {
    double radius;          // kpc, that a founder gathers its members within, log-normal by founder
    double spread = 0.4;
    uint64_t salt;

    // Megayears of births one group takes: Efremov and Elmegreen's 3.3 S^0.33, at its diameter in parsecs.
    double span() const { return 3.3 * std::pow(2000 * radius, 0.33); }
};
constexpr double PHASE = 0.37;    // between the levels' spans, so that they do not end together

struct Star {
    Blob blob;
    double formed;
    uint32_t particle;
    int galaxy;
    Vec offset[2];    // its founders against its birth place, where it was born
    uint32_t founders[2];
    uint8_t founder = 0;
};

struct Group {
    uint32_t particle;    // its founder
    Vec place, velocity;
    double at, radius;    // the time place and velocity are for
};

class Groups {
  public:
    Groups(const Take &take, const std::vector<Level> &levels, double oldest, const std::vector<int> &frames)
        : take(take), levels(levels), oldest(oldest), frames(frames), gas(take.gas()), flows(take, gas),
          joined(levels.size()) {
        for (size_t i = 0; i < take.count; ++i) {
            bool formed = take.formation[i] > -1e8f && take.formation[i] < 1e8f;
            if (formed && (take.component[i] == GAS || take.component[i] == KNOT)) { young.push_back(uint32_t(i)); }
        }
        std::stable_sort(young.begin(), young.end(),
                         [&](uint32_t a, uint32_t b) { return take.formation[a] < take.formation[b]; });
    }

    void prepare(const std::string &out) {
        // The first birth that matters is the start of the span before the oldest star written.
        double span = levels[0].span();
        double birth = (std::floor((take.times[size_t(frames.front())] * MYR - oldest) / span) - 1) * span;
        int begin = 0, last = frames.back();
        while (begin + 1 < take.frames && take.times[size_t(begin) + 1] * MYR <= birth) { ++begin; }
        say("%s: %d stored frames; %zu particles ever young; carrying from stored frame %d (%.2f Myr) to %d (%.2f Myr)",
            take.path.c_str(), take.frames, young.size(), begin, take.times[size_t(begin)] * MYR, last,
            take.times[size_t(last)] * MYR);
        size_t next = 0;
        while (next < young.size() && double(take.formation[young[next]]) <= birth / MYR - 1e-9) { ++next; }
        for (int frame = begin; ; ++frame) {
            if (frame == begin) { next = born(next, frame, frame); }
            if (std::binary_search(frames.begin(), frames.end(), frame)) { write(frame, out); }
            if (frame == last) { break; }
            size_t first = stars.size();
            next = born(next, frame, frame + 1);
            move(frame, first);
            follow(frame + 1);
            flows.forget(frame + 1);
        }
    }

  private:
    const Take &take;
    const std::vector<Level> levels;
    const double oldest;
    const std::vector<int> frames;
    const std::vector<uint32_t> gas;
    Flows flows;
    std::vector<uint32_t> young;    // in order of birth
    std::vector<Star> stars;
    std::vector<std::map<std::tuple<int, int64_t, uint32_t>, std::vector<Group>>> joined;    // by galaxy, span and parent

    int64_t span(double time, size_t level) const {
        return int64_t(std::floor(time * MYR / levels[level].span() + PHASE * double(level)));
    }

    // The mean flow at places of several galaxies.
    std::vector<Vec> drift(int frame, const std::vector<Vec> &places, const std::vector<int> &galaxies) {
        std::vector<Vec> moving(places.size());
        const Flow &flow = flows[frame];
        for (int galaxy = 0; galaxy < take.galaxies; ++galaxy) {
            if (!flow.layers[size_t(galaxy)]) { continue; }
            std::vector<uint32_t> mine;
            std::vector<Vec> here;
            for (size_t i = 0; i < places.size(); ++i) {
                if (galaxies[i] == galaxy) { mine.push_back(uint32_t(i)), here.push_back(places[i]); }
            }
            if (mine.empty()) { continue; }
            grouped(here, [&] {
                return [&, stream = Stream(*flow.layers[size_t(galaxy)])](const Vec *group, size_t count,
                                                                         const uint32_t *whose) mutable {
                    stream.read(group, count);
                    for (size_t i = 0; i < count; ++i) { moving[mine[whose[i]]] = stream.velocity[i]; }
                };
            });
        }
        return moving;
    }

    // Adds the stars born up to stored frame `until`, where they stood between it and `frame`.
    size_t born(size_t next, int frame, int until) {
        double t0 = take.times[size_t(frame)], t1 = take.times[size_t(until)];
        std::vector<Vec> places;
        std::vector<int> galaxies;
        size_t first = stars.size();
        for (; next < young.size() && double(take.formation[young[next]]) <= t1; ++next) {
            uint32_t particle = young[next];
            double formed = double(take.formation[particle]);
            Vec place = take.place(frame, particle);
            if (until > frame) {
                double w = std::min(std::max((formed - t0) / (t1 - t0), 0.0), 1.0);
                place = place + w * (take.place(until, particle) - place);
            }
            places.push_back(place);
            galaxies.push_back(int(take.galaxy[particle]));
            stars.push_back({{place, identity()}, formed, particle, galaxies.back(), {}, {}, 0});
        }
        std::vector<Vec> velocity = drift(frame, places, galaxies);
        for (size_t i = first; i < stars.size(); ++i) { join(stars[i], velocity[i - first]); }
        return next;
    }

    // In order of birth, a star joins the group it stands deepest in, or founds one.
    void join(Star &star, Vec velocity) {
        uint32_t parent = 0;
        for (size_t k = 0; k < levels.size(); ++k) {
            std::vector<Group> &groups = joined[k][{star.galaxy, span(star.formed, k), parent}];
            double nearest = 1;
            const Group *chosen = nullptr;
            for (const Group &group : groups) {
                Vec off = group.place + (star.formed - group.at) * group.velocity - star.blob.place;
                double reach = length(off) / group.radius;
                if (reach < nearest) { nearest = reach, chosen = &group, star.offset[k] = off; }
            }
            if (!chosen) {
                const Level &level = levels[k];
                double u = unit(star.particle, level.salt), v = unit(star.particle, level.salt + 1);
                double normal = std::sqrt(-2 * std::log(std::max(u, 1e-12))) * std::cos(2 * M_PI * v);
                groups.push_back({star.particle, star.blob.place, velocity, star.formed,
                                  level.radius * std::exp(level.spread * normal)});
                chosen = &groups.back();
                star.founder |= uint8_t(1 << k);
            }
            star.founders[k] = parent = chosen->particle;
        }
    }

    // Carries every star to the next stored frame, those from `first` on since their birth.
    void move(int frame, size_t first) {
        for (int galaxy = 0; galaxy < take.galaxies; ++galaxy) {
            std::vector<Blob *> riding;
            std::vector<double> since;
            for (size_t i = 0; i < stars.size(); ++i) {
                if (stars[i].galaxy != galaxy) { continue; }
                riding.push_back(&stars[i].blob);
                since.push_back(i < first ? take.times[size_t(frame)] : stars[i].formed);
            }
            carry(flows[frame], flows[frame + 1], galaxy, riding, since);
        }
    }

    // The groups that still take stars go where their founders are, and the other old stars are let go of.
    void follow(int frame) {
        double time = take.times[size_t(frame)];
        std::vector<std::pair<uint32_t, uint32_t>> rows;
        for (size_t i = 0; i < stars.size(); ++i) { rows.push_back({stars[i].particle, uint32_t(i)}); }
        std::sort(rows.begin(), rows.end());
        std::vector<char> kept(stars.size());
        for (size_t i = 0; i < stars.size(); ++i) { kept[i] = (time - stars[i].formed) * MYR <= oldest + 1e-6; }
        for (size_t k = 0; k < levels.size(); ++k) {
            std::vector<Group *> open;
            std::vector<Vec> places;
            std::vector<int> galaxies;
            for (auto at = joined[k].begin(); at != joined[k].end();) {
                if (std::get<1>(at->first) < span(time, k) - 1) {
                    at = joined[k].erase(at);
                    continue;
                }
                for (Group &group : at->second) {
                    uint32_t row = std::lower_bound(rows.begin(), rows.end(), std::pair{group.particle, 0u})->second;
                    kept[row] = 1;
                    open.push_back(&group);
                    places.push_back(stars[row].blob.place);
                    galaxies.push_back(stars[row].galaxy);
                }
                ++at;
            }
            std::vector<Vec> velocity = drift(frame, places, galaxies);
            for (size_t i = 0; i < open.size(); ++i) {
                open[i]->place = places[i], open[i]->velocity = velocity[i], open[i]->at = time;
            }
        }
        size_t held = 0;
        for (size_t i = 0; i < stars.size(); ++i) {
            if (kept[i]) { stars[held++] = stars[i]; }
        }
        stars.resize(held);
    }

    void write(int frame, const std::string &out) {
        double time = take.times[size_t(frame)];
        std::vector<const Star *> shown;
        for (const Star &star : stars) {
            double age = (time - star.formed) * MYR;
            if (age >= 0 && age <= oldest) { shown.push_back(&star); }
        }
        std::sort(shown.begin(), shown.end(), [](const Star *a, const Star *b) { return a->particle < b->particle; });
        std::vector<Vec> places;
        std::vector<int> galaxies;
        for (const Star *star : shown) { places.push_back(star->blob.place), galaxies.push_back(star->galaxy); }
        std::vector<Vec> velocity = drift(frame, places, galaxies);
        std::vector<GroupRecord> records(shown.size());
        parallel(shown.size(), 1 << 12, [&](size_t begin, size_t end) {
            for (size_t i = begin; i < end; ++i) {
                const Star &star = *shown[i];
                GroupRecord &record = records[i];
                Mat shape = tame(star.blob.shape);
                for (size_t k = 0; k < 3; ++k) {
                    record.anchor[k] = single(star.blob.place)[k];
                    record.velocity[k] = single(velocity[i])[k];
                    record.deformation[3 * k] = half(shape.row[k].x);
                    record.deformation[3 * k + 1] = half(shape.row[k].y);
                    record.deformation[3 * k + 2] = half(shape.row[k].z);
                }
                for (size_t k = 0; k < 2; ++k) {
                    record.offset[k][0] = half(star.offset[k].x);
                    record.offset[k][1] = half(star.offset[k].y);
                    record.offset[k][2] = half(star.offset[k].z);
                    record.founders[k] = star.founders[k];
                }
                record.formed = float(star.formed);
                record.particle = star.particle;
                record.galaxy = uint8_t(star.galaxy);
                record.founder = star.founder;
            }
        });
        std::string head = packed("SILLAGEG", RECORD_VERSION, uint32_t(records.size()), uint32_t(frame), float(time),
                                  float(MYR), float(oldest));
        char name[32];
        snprintf(name, sizeof name, "/frame-%04d.groups", frame);
        ::write(out + name, head, records.data(), records.size() * sizeof(GroupRecord));
        size_t founded[2];
        for (size_t k = 0; k < 2; ++k) {
            std::vector<uint32_t> which;
            for (const GroupRecord &record : records) { which.push_back(record.founders[k]); }
            std::sort(which.begin(), which.end());
            founded[k] = size_t(std::unique(which.begin(), which.end()) - which.begin());
        }
        say("frame %d at %.2f Myr: %zu young stars in %zu complexes and %zu associations", frame, time * MYR,
            records.size(), founded[0], founded[1]);
    }
};

int main(int count, char **words) {
    Options options(count, words, {"myr", "frames", "oldest", "reach", "out"}, usage);
    Clock clock;
    std::vector<double> reach = options.has("reach") ? options.numbers("reach", ',') : std::vector{0.4, 0.1};
    double oldest = options.has("oldest") ? options.numbers("oldest", 0)[0] : 150;
    if (reach.size() != 2 || !(std::min(reach[0], reach[1]) > 0)) { fail(2, "--reach takes two radii"); }
    Take take(options.scene);
    std::vector<int> frames = options.frames(take);
    std::string out = options.has("out") ? options.given["out"] : options.scene + "/groups";
    Groups groups(take, {{reach[0], 0.4, 589}, {reach[1], 0.4, 5890}}, oldest, frames);
    folder(out);
    groups.prepare(out);
    say("done in %.0f s", clock.seconds());
    summary("groups", out, frames);
}
