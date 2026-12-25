// The dust clouds of the engines' small take, for the dust-volume fixture (#586):
//
//     tools/build.sh fixtures
//
// scripts/dust-clouds.sh reads the gas's mean flow between stored frames, and the small take holds one moment.
// This shows it that moment twice, a time unit apart, so that its gas stands still: each cloud is where its
// particle is, neither turned nor stretched. The take's particles stand a kiloparsec apart, too far for a young
// star to reach a cloud, so the three clouds nearest each star of the last 40 Myr are moved to 0.1, 0.2 and 0.3 kpc
// from it, where its bubble fades them (#585), and are lit by it. laws.json, written by hand, gives these few clouds
// a size of 0.15 kpc and three levels of clumps, enough to be seen at 128x72.
//
// The clouds committed come from the Python this replaced: 10 of the 245 differ from these by the last bit of a place.
#include "../../../tools/records.h"
#include "../../../tools/take.h"

static std::string text(const std::string &path) {
    std::string held;
    FILE *file = fopen(path.c_str(), "rb");
    if (!file) { fail(1, "%s: cannot be read", path.c_str()); }
    char block[1 << 14];
    for (size_t got; (got = fread(block, 1, sizeof block, file)) > 0;) { held.append(block, got); }
    fclose(file);
    return held;
}

int main(int count, char **words) {
    if (count != 4) { fail(2, "usage: make_clouds <Tests/Fixtures> <dust-clouds> <scratch folder>"); }
    std::string fixtures = words[1], tool = words[2], still = words[3], out = fixtures + "/dust-volume/clouds";
    Take take(fixtures + "/engines/frames");
    if (take.frames != 1) { fail(1, "%s: more than a moment", take.path.c_str()); }
    std::string one = text(take.path), header = "{\"particleCount\": " + std::to_string(take.count) + ", \"galaxyCount\": "
        + std::to_string(take.galaxies) + ", \"frameCount\": 2}";
    uint64_t head;
    std::memcpy(&head, &one[16], sizeof head);
    size_t at = 24 + head;
    std::string two = packed("SILLAGE\n", uint64_t(7), uint64_t(header.size())) + header + one.substr(at, 28 * take.count);
    at += 28 * take.count;
    size_t galaxies = size_t(take.galaxies);
    for (size_t size : {size_t(32), (galaxies - 1) * 12, galaxies * 16, take.count * 8}) {
        std::string before = one.substr(at, size);
        if (size == 32) {
            float earlier = float(take.times[0] - 1);
            std::memcpy(&before[0], &earlier, sizeof earlier);
        }
        two += before + one.substr(at, size);
        at += size;
    }
    write(still + "/take.sillage", two, nullptr, 0);
    if (system(("'" + tool + "' '" + still + "' --frames 1 --lace-from 0").c_str()) != 0) { fail(1, "%s failed", tool.c_str()); }

    std::string clouds = text(still + "/clouds/frame-0001.clouds");
    std::memset(&clouds[16], 0, 4);
    std::vector<CloudRecord> records((clouds.size() - RECORD_HEAD) / sizeof(CloudRecord));
    std::memcpy(records.data(), &clouds[RECORD_HEAD], records.size() * sizeof(CloudRecord));
    std::vector<bool> moved(records.size());
    size_t stars = 0;
    for (uint32_t star = 0; star < take.count; ++star) {
        double age = (take.times[0] - double(take.formation[star])) * MYR;
        if ((take.component[star] != KNOT && take.component[star] != GAS) || !(age > 0 && age < 40)) { continue; }
        ++stars;
        Vec place = take.place(0, star);
        std::vector<std::pair<double, size_t>> near;
        for (size_t i = 0; i < records.size(); ++i) {
            const float *c = records[i].centre;
            if (!moved[i]) { near.push_back({length(Vec{c[0], c[1], c[2]} - place), i}); }
        }
        std::sort(near.begin(), near.end());
        for (size_t k = 0; k < 3; ++k) {
            CloudRecord &record = records[near[k].second];
            float *c = record.centre;
            Vec there = place + (0.1 * double(k + 1) / near[k].first) * (Vec{c[0], c[1], c[2]} - place);
            c[0] = float(there.x), c[1] = float(there.y), c[2] = float(there.z);
            record.lit = half(3);
            moved[near[k].second] = true;
        }
    }
    write(out + "/frame-0000.clouds", clouds.substr(0, RECORD_HEAD), records.data(), records.size() * sizeof(CloudRecord));
    say("%s: %zu clouds, %zu young stars", out.c_str(), records.size(), stars);
}
