#include "flow.h"
#include "records.h"

static const char usage[] =
    "usage: dust-clouds <scene folder> --myr 395:410 | --frames 63,64 | --all [--lace-from FRAME]\n"
    "\n"
    "Writes what a take's gas says about its dust clouds for look.dustClouds to draw, one file a stored frame:\n"
    "<scene folder>/clouds/frame-NNNN.clouds (docs/notes/dust-clouds.md).\n"
    "\n"
    "  --myr first:last    the stored frames round these megayears of the take\n"
    "  --frames a,b,...    these stored frames\n"
    "  --all               every stored frame\n"
    "  --lace-from FRAME   the stored frame the lace is drawn at, the same for every frame of one film;\n"
    "                      by default 8 before the first frame asked for\n";

constexpr uint32_t EVERY = 3;                      // one gas particle in three bears a cloud
constexpr size_t K_LOCAL = 32;                     // neighbours a particle's gas density is read on
constexpr size_t K_WIDE = 64;                      // and those of the density round it, among one particle in WIDE_EVERY
constexpr size_t WIDE_EVERY = 16;
constexpr double LIFE_LEAST = 25, LIFE_MOST = 50;  // Myr, drawn once a particle
constexpr double SETTLE = 0.4;                     // the dust's height above the mid-plane against the gas's own
constexpr double GATHER_MOST = 4;                  // or the nuclei would hold a third of the dust
constexpr double YOUNG_MOST = 25, YOUNG_FADE = 5, YOUNG_REACH = 0.08;   // Myr, Myr, kpc
constexpr size_t YOUNG_COUNT = 24;
constexpr int LACE_BACK = 8;

struct Wave {
    double along[3], phase;
};
// Twelve waves for each scale of the lace, 2.4, 1 and 0.4 kpc long: numpy's default_rng(583), kept so that a take
// keeps its lace.
constexpr Wave WAVES[3][12] = {
    {
        {{1.8072940907591428, 1.1935096440270099, -1.7501808080374643}, 1.3629340363838998},
        {{-1.073576834895813, 1.1379439558447262, 2.5498487019768588}, 0.752384829755758},
        {{0.9184672438806011, -0.7139059983654643, 2.9576774234106167}, 5.7118537403975855},
        {{-0.27181101602615604, 1.6255471868939801, 1.9546631450426846}, 3.351957864646981},
        {{-0.48196474264025446, -0.5444817332844811, -2.7312048990653683}, 2.544071476602601},
        {{-0.638073137313788, -0.879974108562665, -2.9806736230365116}, 0.6456788353514454},
        {{0.5984650920013767, -1.1272142064672375, 1.3997140737837392}, 1.0915087940859531},
        {{-3.3700121859992693, 0.25303806801862466, 0.21728121696843652}, 0.9873217717681366},
        {{-0.22536343407696446, -1.8370723635226467, -0.1571152633659793}, 1.4654246384022411},
        {{-0.20715734691137122, -0.7675673953417047, -2.1574929167423025}, 1.8845898569321637},
        {{-0.7898738464937345, 1.7486870608822713, -0.27986538097290914}, 5.830848251997175},
        {{-1.7159769399756, 1.8298257260193576, 2.5504608682619034}, 4.692127892381785},
    },
    {
        {{4.887622820161733, -4.114812069151986, 1.1631035553929305}, 3.9696223326302844},
        {{5.049173278963522, 2.5720513620683985, 1.5262503634760916}, 2.3962877892074594},
        {{4.417190075486396, -6.011900367409082, -1.418842135587578}, 4.041842791477633},
        {{-6.66044253016878, -2.613869358311388, 0.7462867202289947}, 3.5632368960770306},
        {{2.718295652447298, -6.778168779667218, 0.8960393229961106}, 5.943473521415075},
        {{-1.7306095860846176, -2.0688101961272265, -6.786721634367667}, 0.14038955228036976},
        {{-4.831595152635004, 1.0818733422941451, -2.395215695191046}, 4.84756090095993},
        {{2.0291905787090396, -7.231247952364386, 3.4801539180641745}, 0.23980811674936933},
        {{-3.5553958517602777, 1.9925193675661768, 5.980228241002404}, 4.60387622366703},
        {{6.585678497910501, -5.1012908538788375, -0.371195633764851}, 3.8368474030994677},
        {{3.4905183264849597, 3.2460346619216827, 1.734663412918355}, 0.12140943912233282},
        {{-2.4304601720570482, -3.17246991628262, 2.316661849581603}, 2.583906169640726},
    },
    {
        {{4.890744463828098, 16.381015282313744, -13.301394150273405}, 6.0841295307512135},
        {{-3.296397670907152, -6.485785820857713, -12.878772580867388}, 1.8393725477878893},
        {{10.69042667695079, -8.467037763171078, -6.178722604563284}, 5.253953981487897},
        {{-7.018306845631732, 4.951624658109093, 11.282854747984768}, 3.2900042010889368},
        {{1.222807235820199, 5.775951442763212, 9.33036260056971}, 2.269038147459295},
        {{17.52550014029033, 11.746732228589941, 4.158599907949506}, 4.802536430118792},
        {{-8.811368285954705, -11.015412716715348, 7.978103554994554}, 3.690547370085619},
        {{-6.606555018235298, 7.828343388429435, 13.744163366817315}, 0.4891493368499107},
        {{11.962904734619265, -8.25661607716008, 10.637991187937383}, 2.633689880776071},
        {{-16.046991111832778, 10.213744806419646, 5.553491730458579}, 5.752003071588352},
        {{11.006188613038798, 5.284984622246009, -14.684967286059537}, 2.93260277520747},
        {{9.290022311345423, -12.281856512407003, 8.514145802818259}, 2.1573461899178614},
    },
};
constexpr double LACE_WEIGHT[3] = {1.0, 0.7, 0.5};

// Thin sheets where a smooth random field crosses zero, 0 to 1.
static double lace(Vec at) {
    double total = 0, weights = 0;
    for (int scale = 0; scale < 3; ++scale) {
        double height = 0;
        for (const Wave &wave : WAVES[scale]) {
            height += std::cos(at.x * wave.along[0] + at.y * wave.along[1] + at.z * wave.along[2] + wave.phase);
        }
        double off = height / std::sqrt(6.0) / 0.45;
        total += LACE_WEIGHT[scale] * std::exp(-0.5 * off * off);
        weights += LACE_WEIGHT[scale];
    }
    return total / weights;
}

struct Cloud {
    Blob blob;
    int64_t cycle = -1;
    double birth = 0, life = 0;
    int at = -1;    // the stored frame `blob` stands at
};

// The gas that still bears dust at a stored frame.
struct Carriers {
    std::vector<uint32_t> which;
    std::vector<double> share, density;
    std::vector<std::vector<uint32_t>> of;      // by galaxy, positions in `which`
    std::vector<std::unique_ptr<Tree>> trees;
};

static Carriers readCarriers(const Take &take, int frame, const std::vector<uint32_t> &gas) {
    Carriers carriers;
    double time = take.times[size_t(frame)];
    for (uint32_t particle : gas) {
        if (double(take.formation[particle]) > time) { carriers.which.push_back(particle); }
    }
    size_t count = carriers.which.size();
    std::vector<Vec> places = take.places(frame, carriers.which);
    std::vector<double> local(count);
    carriers.share.resize(count);
    carriers.density.resize(count);
    for (int galaxy = 0; galaxy < take.galaxies; ++galaxy) {
        std::vector<uint32_t> mine;
        std::vector<Vec> here, thin;
        for (size_t i = 0; i < count; ++i) {
            if (take.galaxy[carriers.which[i]] != uint32_t(galaxy)) { continue; }
            if (mine.size() % WIDE_EVERY == 0) { thin.push_back(places[i]); }
            mine.push_back(uint32_t(i));
            here.push_back(places[i]);
        }
        auto tree = std::make_unique<Tree>(here);
        if (mine.size() > 1) {
            Tree sparse(thin);
            size_t k = std::min(K_LOCAL, mine.size() - 1), wide = std::min(K_WIDE, thin.size());
            auto density = [](size_t count, double squared) {
                double radius = std::max(std::sqrt(squared), 1e-6);
                return double(count) / (radius * radius * radius);
            };
            parallel(tree->size(), 128 * LANES, [&](size_t begin, size_t end) {
                Near close(*tree), far(sparse);
                for (size_t first = begin; first < end; first += LANES) {
                    Vec group[LANES];
                    size_t held = std::min(LANES, end - first);
                    for (size_t i = 0; i < held; ++i) { group[i] = tree->point(first + i); }
                    close.each(group, held, k + 1, [&](size_t i, double last) {
                        local[mine[tree->at[first + i]]] = density(k, last);
                    });
                    far.each(group, held, wide, [&](size_t i, double last) {
                        size_t whose = mine[tree->at[first + i]];
                        carriers.share[whose] = local[whose] / density(wide * WIDE_EVERY, last);
                    });
                }
            });
        }
        carriers.of.push_back(std::move(mine));
        carriers.trees.push_back(std::move(tree));
    }
    double mean = 0, middle = median(local);
    for (double &share : carriers.share) {
        share = std::min(std::max(share, 0.05), GATHER_MOST);
        mean += share / double(count);
    }
    for (size_t i = 0; i < count; ++i) {
        carriers.share[i] /= mean;
        carriers.density[i] = std::log(local[i] / middle);
    }
    return carriers;
}

class Clouds {
  public:
    Clouds(const Take &take, int laceFrom) : take(take), gas(take.gas()), flows(take, gas) {
        for (uint32_t particle : gas) {
            if (mix(particle + 977) % EVERY == 0) { bearers.push_back(particle); }
        }
        clouds.resize(bearers.size());
        laces.resize(bearers.size());
        parallel(bearers.size(), 1 << 12, [&](size_t begin, size_t end) {
            for (size_t i = begin; i < end; ++i) {
                laces[i] = uint8_t(1 + int(std::nearbyint(254 * lace(take.place(laceFrom, bearers[i])))));
            }
        });
        say("%s: %d stored frames, %zu gas particles, %zu bear a cloud", take.path.c_str(), take.frames, gas.size(),
            bearers.size());
    }

    void prepare(int frame, const std::string &path) {
        Clock clock;
        double time = take.times[size_t(frame)];
        std::vector<uint32_t> alive = bring(frame);
        Carriers carriers = readCarriers(take, frame, gas);
        std::vector<CloudRecord> records(alive.size());
        std::vector<double> gather(alive.size()), lit(alive.size()), longest(alive.size()), shortest(alive.size());
        for (int galaxy = 0; galaxy < take.galaxies; ++galaxy) {
            draw(frame, galaxy, alive, carriers, records, gather, lit, longest, shortest);
        }
        double mean = 0;
        size_t shone = 0;
        for (double share : gather) { mean += share / double(gather.size()); }
        for (size_t i = 0; i < records.size(); ++i) {
            records[i].gather = half(gather[i] / mean);
            shone += lit[i] > 0.05;
        }
        std::string head = packed("SILLAGEC", RECORD_VERSION, uint32_t(records.size()), uint32_t(frame), float(time),
                                  float(MYR), EVERY);
        write(path, head, records.data(), records.size() * sizeof(CloudRecord));
        say("frame %d at %.2f Myr: %zu clouds, stretched %.2f and squeezed %.2f (median), %.1f%% lit by young stars, "
            "%.1f s", frame, time * MYR, records.size(), median(longest), median(shortest),
            100.0 * double(shone) / double(std::max<size_t>(records.size(), 1)), clock.seconds());
    }

  private:
    const Take &take;
    std::vector<uint32_t> gas, bearers;
    std::vector<uint8_t> laces;
    std::vector<Cloud> clouds;
    Flows flows;

    int nearestFrame(double time) const {
        int after = int(std::lower_bound(take.times.begin(), take.times.end(), time) - take.times.begin());
        if (after == 0) { return 0; }
        if (after == take.frames) { return after - 1; }
        return time - take.times[size_t(after) - 1] <= take.times[size_t(after)] - time ? after - 1 : after;
    }

    // Carries the clouds alive at a stored frame there, each from where it stood last or from its birth.
    std::vector<uint32_t> bring(int frame) {
        double time = take.times[size_t(frame)];
        std::vector<uint32_t> alive;
        int first = frame;
        for (size_t i = 0; i < bearers.size(); ++i) {
            uint32_t particle = bearers[i];
            if (!(double(take.formation[particle]) > time)) { continue; }
            alive.push_back(uint32_t(i));
            double life = (LIFE_LEAST + (LIFE_MOST - LIFE_LEAST) * unit(particle, 1)) / MYR;
            double phase = life * unit(particle, 2);
            double cycle = std::floor((time + phase) / life);
            Cloud &cloud = clouds[i];
            if (cloud.cycle != int64_t(cycle) || cloud.at < 0) {
                double birth = cycle * life - phase;
                int born = std::min(nearestFrame(birth), frame);
                cloud = {{take.place(born, particle), identity()}, int64_t(cycle), birth, life, born};
            }
            first = std::min(first, cloud.at);
        }
        flows.forget(first);
        for (int at = first; at < frame; ++at) {
            const Flow &a = flows[at], &b = flows[at + 1];
            for (int galaxy = 0; galaxy < take.galaxies; ++galaxy) {
                std::vector<Blob *> riding;
                for (uint32_t i : alive) {
                    if (clouds[i].at == at && take.galaxy[bearers[i]] == uint32_t(galaxy)) {
                        riding.push_back(&clouds[i].blob);
                    }
                }
                carry(a, b, galaxy, riding);
            }
            for (uint32_t i : alive) { clouds[i].at = std::max(clouds[i].at, at + 1); }
        }
        return alive;
    }

    void draw(int frame, int galaxy, const std::vector<uint32_t> &alive, const Carriers &carriers,
              std::vector<CloudRecord> &records, std::vector<double> &gather, std::vector<double> &lit,
              std::vector<double> &longest, std::vector<double> &shortest) {
        double time = take.times[size_t(frame)];
        std::vector<uint32_t> mine;
        std::vector<Vec> places;
        for (size_t i = 0; i < alive.size(); ++i) {
            if (take.galaxy[bearers[alive[i]]] != uint32_t(galaxy)) { continue; }
            mine.push_back(uint32_t(i));
            places.push_back(clouds[alive[i]].blob.place);
        }
        if (mine.empty()) { return; }
        std::vector<uint32_t> stars;
        for (uint32_t particle : gas) {
            double age = (time - double(take.formation[particle])) * MYR;
            if (age >= 0 && age < YOUNG_MOST && take.galaxy[particle] == uint32_t(galaxy)) { stars.push_back(particle); }
        }
        Tree young(take.places(frame, stars));
        const Flow::Layer &layer = *flows[frame].layers[size_t(galaxy)];
        const Tree &gasTree = *carriers.trees[size_t(galaxy)];
        const std::vector<uint32_t> &gasOf = carriers.of[size_t(galaxy)];
        grouped(places, [&] {
            return [&, stream = Stream(layer), around = Near(gasTree), lights = Near(young),
                    near = std::vector<std::pair<double, size_t>>()](const Vec *group, size_t count,
                                                                     const uint32_t *whose) mutable {
                Vec settled[LANES];
                size_t found[LANES];
                stream.read(group, count);
                around.nearest(group, count, found);
                for (size_t i = 0; i < count; ++i) {
                    size_t row = mine[whose[i]];
                    const Cloud &cloud = clouds[alive[row]];
                    const Anchor &anchor = *stream.nearest[i];
                    Vec normal = wide(anchor.normal);
                    double height = dot(group[i] - wide(anchor.middle), normal);
                    double keep = SETTLE + (1 - SETTLE) * (1 - double(anchor.sheet));
                    settled[i] = group[i] - (1 - keep) * height * normal;
                    size_t gasAt = gasOf[gasTree.at[found[i]]];
                    gather[row] = carriers.share[gasAt];

                    CloudRecord &record = records[row];
                    Mat shape = tame(cloud.blob.shape, &longest[row], &shortest[row]);
                    for (int k = 0; k < 3; ++k) {
                        record.deformation[3 * k] = half(shape.row[k].x);
                        record.deformation[3 * k + 1] = half(shape.row[k].y);
                        record.deformation[3 * k + 2] = half(shape.row[k].z);
                        record.centre[k] = single(settled[i])[size_t(k)];
                        record.velocity[k] = single(stream.velocity[i])[size_t(k)];
                        record.normal[k] = half(anchor.normal[size_t(k)]);
                    }
                    record.density = half(carriers.density[gasAt]);
                    record.birth = float(cloud.birth);
                    record.life = float(cloud.life);
                    record.particle = bearers[alive[row]];
                    record.cycle = uint16_t(cloud.cycle);
                    record.rise = half(std::min(std::max((1 - keep) * height, -30.0), 30.0));
                    record.galaxy = uint8_t(galaxy);
                    record.lace = laces[alive[row]];
                }
                if (young.size() > 0) {
                    double reach = 3 * YOUNG_REACH;
                    lights.gather(settled, count, reach);
                    for (size_t i = 0; i < count; ++i) {
                        near.clear();
                        for (uint32_t leaf : lights.leaves) {
                            Lanes squared = young.leaves[leaf].squared(settled[i]);
                            for (unsigned in = bits(squared <= reach * reach); in; in &= in - 1) {
                                size_t lane = size_t(__builtin_ctz(in));
                                near.push_back({squared[lane], leaf * LANES + lane});
                            }
                        }
                        if (near.size() > YOUNG_COUNT) {
                            std::nth_element(near.begin(), near.begin() + YOUNG_COUNT, near.end());
                            near.resize(YOUNG_COUNT);
                        }
                        double light = 0;
                        for (auto [squared, place] : near) {
                            double age = (time - double(take.formation[stars[young.at[place]]])) * MYR;
                            light += std::exp(-age / YOUNG_FADE) * std::exp(-0.5 * squared / (YOUNG_REACH * YOUNG_REACH));
                        }
                        lit[mine[whose[i]]] = light;
                    }
                }
                for (size_t i = 0; i < count; ++i) {
                    records[mine[whose[i]]].lit = half(std::min(lit[mine[whose[i]]], 1000.0));
                }
            };
        });
    }
};

int main(int count, char **words) {
    Options options(count, words, {"myr", "frames", "lace-from"}, usage);
    Take take(options.scene);
    std::vector<int> frames = options.frames(take);
    int laceFrom = std::max(frames.front() - LACE_BACK, 0);
    if (options.has("lace-from")) { laceFrom = int(options.numbers("lace-from", ',').front()); }
    if (laceFrom < 0 || laceFrom >= take.frames) { fail(1, "--lace-from %d: the take has %d stored frames", laceFrom, take.frames); }
    std::string out = options.scene + "/clouds";
    Clouds clouds(take, laceFrom);
    folder(out);
    for (int frame : frames) {
        char name[40];
        snprintf(name, sizeof name, "/frame-%04d.clouds", frame);
        clouds.prepare(frame, out + name);
    }
    summary("clouds", out, frames);
}
