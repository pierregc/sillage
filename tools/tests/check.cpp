// What tools/build.sh test holds the tools to:
//   check neighbours               the neighbour search against a plain one
//   check take <folder>            writes a small take of two turning disks, the same to the bit on every machine
//   check same <file> <reference>  the records of two .clouds or .groups files, up to a normal's sign
//   check steady <file> <next>     no cloud's normal turns over between two stored frames
#include <functional>
#include <numeric>

#include "../flow.h"
#include "../records.h"

static void require(bool held, const char *what) {
    if (!held) { fail(1, "failed: %s", what); }
}

static std::vector<Vec> scattered(size_t count, uint64_t salt) {
    std::vector<Vec> places(count);
    for (size_t i = 0; i < count; ++i) {
        double size = std::pow(unit(i, salt), 3) * 20;
        places[i] = {size * (unit(i, salt + 1) - 0.5), size * (unit(i, salt + 2) - 0.5), 0.1 * (unit(i, salt + 3) - 0.5)};
        if (i % 50 == 1) { places[i] = places[i - 1]; }
    }
    return places;
}

static void neighbours() {
    for (size_t count : {1, 7, 8, 9, 65, 700, 5000}) {
        std::vector<Vec> places = scattered(count, 10 * count), from = scattered(200, 3);
        Tree tree(places);
        std::vector<size_t> seen(count);
        for (uint32_t at : tree.at) { ++seen[at]; }
        require(std::all_of(seen.begin(), seen.end(), [](size_t times) { return times == 1; }), "every point is in the tree once");
        Near near(tree);
        for (size_t first = 0; first < from.size(); first += LANES) {
            size_t held = std::min(LANES, from.size() - first);
            std::vector<std::vector<double>> squared(held);
            for (size_t i = 0; i < held; ++i) {
                for (Vec place : places) {
                    Vec off = place - from[first + i];
                    squared[i].push_back(dot(off, off));
                }
                std::sort(squared[i].begin(), squared[i].end());
            }
            size_t found[LANES];
            near.nearest(&from[first], held, found);
            for (size_t i = 0; i < held; ++i) {
                Vec off = tree.point(found[i]) - from[first + i];
                require(dot(off, off) == squared[i][0], "the nearest point");
            }
            for (size_t k : {size_t(1), size_t(33), size_t(256), count}) {
                k = std::min(k, count);
                size_t asked = 0;
                near.each(&from[first], held, k, [&](size_t i, double last) {
                    double nearest = 0, wanted = std::accumulate(squared[i].begin(), squared[i].begin() + long(k), 0.0);
                    size_t in = 0;
                    for (size_t j = 0; j < near.squared.size(); ++j) {
                        if (near.squared[j] <= last) { nearest += near.squared[j], ++in; }
                    }
                    require(in == k && std::fabs(nearest - wanted) <= 1e-9 * wanted, "the nearest points");
                    ++asked;
                });
                require(asked == held, "every place is answered");
            }
        }
    }
    say("neighbours: as a plain search finds them");
}

// Two disks whose gas turns, breathes and rises, by products and roots alone: libraries disagree on a cosine's last bit.
static void take(const std::string &scene) {
    constexpr size_t COUNT = 4000;
    constexpr int FRAMES = 14, SMALLER = 1400;
    constexpr double START = 80, STEP = 0.62, SIDE = 60;
    struct Turning { double c, s; };
    auto turn = [](double tangent) { return Turning{(1 - tangent * tangent) / (1 + tangent * tangent), 2 * tangent / (1 + tangent * tangent)}; };
    auto on = [](Turning a, Turning b) { return Turning{a.c * b.c - a.s * b.s, a.s * b.c + a.c * b.s}; };
    auto around = [&](uint64_t i, uint64_t salt) {
        double u = 2 * unit(i, salt) - 1, v = unit(i, salt + 1);
        Turning quarter = turn(u);
        return v < 0.5 ? quarter : Turning{-quarter.c, -quarter.s};
    };
    std::vector<float> ones(COUNT, 1), formation(COUNT, 1e9f), radius(COUNT);
    std::vector<uint32_t> component(COUNT), galaxy(COUNT);
    std::vector<Turning> angle(COUNT), phase(COUNT);
    for (size_t i = 0; i < COUNT; ++i) {
        double kind = unit(i, 21), born = unit(i, 22);
        component[i] = kind < 0.75 ? GAS : kind < 0.8 ? KNOT : 0;
        galaxy[i] = i < SMALLER;
        radius[i] = float(0.3 + (galaxy[i] ? 5 : 9) * unit(i, 23));
        angle[i] = around(i, 24), phase[i] = around(i, 26);
        if (component[i] == KNOT || (component[i] == GAS && born < 0.4)) {
            formation[i] = float(START + 12 * unit(i, 28) - (component[i] == KNOT ? 12 : 4));
        }
    }
    folder(scene);
    std::string header = "{\"scene\": {\"frameCount\": 1, \"name\": \"a \\\"small\\\" {take\"}, \"particleCount\": "
        + std::to_string(COUNT) + ", \"galaxyCount\": 2, \"frameCount\": " + std::to_string(FRAMES) + "}";
    std::string file = "SILLAGE\n";
    auto put = [&](const auto &value) { file.append(reinterpret_cast<const char *>(&value), sizeof value); };
    put(uint64_t(7)), put(uint64_t(header.size()));
    file += header;
    for (const auto &column : {ones, ones, formation, ones, radius}) { for (float value : column) { put(value); } }
    for (const auto &column : {component, galaxy}) { for (uint32_t value : column) { put(value); } }
    for (int frame = 0; frame < FRAMES; ++frame) {
        for (double value : {START + STEP * frame, -SIDE / 2, -SIDE / 2, -SIDE / 2, SIDE, 0.0, 0.0, 0.0}) { put(float(value)); }
    }
    file.append(size_t(FRAMES) * (12 + 2 * 16), '\0');
    for (int frame = 0; frame < FRAMES; ++frame) {
        for (size_t i = 0; i < COUNT; ++i) {
            double r = double(radius[i]), breath = 0.1 / std::sqrt(1 + r), pace = (galaxy[i] ? 0.8 : -1.0) / std::sqrt(1 + r * r);
            if (frame > 0) { angle[i] = on(angle[i], turn(0.5 * STEP * pace)), phase[i] = on(phase[i], turn(0.8 * STEP * pace)); }
            double out = r * (1 + breath * phase[i].c), x = out * angle[i].c, y = out * angle[i].s;
            double z = (0.1 + 0.02 * r) * 2 * (unit(i, 29) - 0.5) * phase[i].s;
            Turning lean = turn(galaxy[i] ? 0.6 : 0.25);
            Vec place = {x, y * lean.c - z * lean.s, y * lean.s + z * lean.c};
            place = place + (galaxy[i] ? Vec{9 - 0.3 * frame, 4, 2} : Vec{-4 + 0.2 * frame, 0, 0});
            uint64_t word = 0;
            for (double axis : {place.z, place.y, place.x}) {
                word = word << 21 | uint64_t(std::floor((axis / SIDE + 0.5) * ((1 << 21) - 1) + 0.5));
            }
            put(word);
        }
    }
    write(scene + "/take.sillage", file, nullptr, 0);
}

// A record is made of fields of one kind each; what two machines may differ by, in each.
struct Field {
    const char *name;
    char kind;    // f float32, h float16, i uint32, s uint16, b uint8
    size_t count;
    double off;    // absolute, against numbers of about one
};
static const std::vector<Field> CLOUD = {
    {"centre", 'f', 3, 1e-4}, {"velocity", 'f', 3, 1e-4}, {"deformation", 'h', 9, 4e-3}, {"normal", 'h', 3, 2e-3},
    {"gather", 'h', 1, 4e-3}, {"density", 'h', 1, 4e-3}, {"birth", 'f', 1, 1e-4}, {"life", 'f', 1, 1e-4},
    {"particle", 'i', 1, 0}, {"cycle", 's', 1, 0}, {"lit", 'h', 1, 1e-2}, {"rise", 'h', 1, 2e-3}, {"galaxy", 'b', 1, 0},
    {"lace", 'b', 1, 1}};
static const std::vector<Field> GROUP = {
    {"anchor", 'f', 3, 1e-4}, {"velocity", 'f', 3, 1e-4}, {"deformation", 'h', 9, 4e-3}, {"complex", 'h', 3, 2e-3},
    {"association", 'h', 3, 2e-3}, {"formed", 'f', 1, 1e-4}, {"particle", 'i', 1, 0}, {"founders", 'i', 2, 0},
    {"galaxy", 'b', 1, 0}, {"founder", 'b', 1, 0}};
constexpr size_t HEAD = RECORD_HEAD, RECORD = sizeof(CloudRecord);

static double value(const char *at, char kind) {
    float f;
    uint32_t i;
    uint16_t s;
    switch (kind) {
        case 'f': std::memcpy(&f, at, 4); return double(f);
        case 'i': std::memcpy(&i, at, 4); return i;
        case 'b': return uint8_t(*at);
        case 's': std::memcpy(&s, at, 2); return s;
    }
    std::memcpy(&s, at, 2);
    int exponent = s >> 10 & 31, digits = s & 1023;
    double size = exponent ? std::ldexp(1024 + digits, exponent - 25) : std::ldexp(digits, -24);
    return s >> 15 ? -size : size;
}

static std::string read(const std::string &path) {
    std::string text;
    FILE *file = fopen(path.c_str(), "rb");
    if (!file) { fail(1, "%s: cannot be read", path.c_str()); }
    char block[1 << 14];
    for (size_t held; (held = fread(block, 1, sizeof block, file)) > 0;) { text.append(block, held); }
    fclose(file);
    if (text.size() < HEAD || (text.size() - HEAD) % RECORD != 0) { fail(1, "%s: not whole records", path.c_str()); }
    return text;
}
static Vec normal(const char *record) { return {value(record + 42, 'h'), value(record + 44, 'h'), value(record + 46, 'h')}; }

static void same(const std::string &path, const std::string &reference) {
    std::string a = read(path), b = read(reference);
    if (a.size() != b.size() || a.compare(0, HEAD, b, 0, HEAD) != 0) { fail(1, "%s: other records than %s", path.c_str(), reference.c_str()); }
    bool clouds = a.compare(0, 8, "SILLAGEC") == 0;
    for (size_t at = HEAD; at < a.size(); at += RECORD) {
        bool turned = clouds && dot(normal(&a[at]), normal(&b[at])) < 0;
        size_t place = at;
        for (const Field &field : clouds ? CLOUD : GROUP) {
            bool flips = turned && (field.name == std::string("normal") || field.name == std::string("rise"));
            for (size_t i = 0; i < field.count; ++i) {
                double x = value(&a[place], field.kind), y = (flips ? -1 : 1) * value(&b[place], field.kind);
                if (!(std::fabs(x - y) <= field.off * std::max(1.0, std::fabs(y)))) {
                    fail(1, "%s: record %zu, %s is %g, %g in %s", path.c_str(), (at - HEAD) / RECORD, field.name, x, y,
                         reference.c_str());
                }
                place += field.kind == 'b' ? 1 : field.kind == 'f' || field.kind == 'i' ? 4 : 2;
            }
        }
    }
    say("%s: the %zu records of %s", path.c_str(), (a.size() - HEAD) / RECORD, reference.c_str());
}

static void steady(const std::string &path, const std::string &next) {
    std::string a = read(path), b = read(next);
    std::map<std::pair<double, double>, Vec> normals;
    auto whose = [](const char *record) { return std::pair{value(record + 60, 'i'), value(record + 64, 's')}; };
    for (size_t at = HEAD; at < a.size(); at += RECORD) { normals[whose(&a[at])] = normal(&a[at]); }
    size_t both = 0;
    for (size_t at = HEAD; at < b.size(); at += RECORD) {
        auto held = normals.find(whose(&b[at]));
        if (held == normals.end()) { continue; }
        ++both;
        require(dot(held->second, normal(&b[at])) > 0, "a cloud's normal stays on its side of the plane");
    }
    require(both > 0, "two stored frames share clouds");
    say("%s: the normals of %zu clouds stay on their side", next.c_str(), both);
}

int main(int count, char **words) {
    std::string what = count > 1 ? words[1] : "";
    if (what == "neighbours" && count == 2) { neighbours(); }
    else if (what == "take" && count == 3) { take(words[2]); }
    else if (what == "same" && count == 4) { same(words[2], words[3]); }
    else if (what == "steady" && count == 4) { steady(words[2], words[3]); }
    else { fail(2, "usage: check neighbours | take <folder> | same <file> <reference> | steady <file> <next>"); }
}
