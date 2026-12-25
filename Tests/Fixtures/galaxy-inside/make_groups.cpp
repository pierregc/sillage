// The young stars' groups of the engines' small take, for the galaxy-inside fixture (#592):
//
//     tools/build.sh fixtures
//
// scripts/star-groups.sh carries a young star's place along the gas's flow between two stored frames, and the
// small take holds one moment. This writes its records by the same rules at a scale its 81 young particles reach,
// over a disk a few kiloparsecs across: in the order of their births each joins the complex, then the association,
// of the nearest star born before it within the radius and the span of birth times, or founds one, anchored where
// it stands, with no flow (velocity 0, its map the identity).
#include "../../../tools/records.h"
#include "../../../tools/take.h"

constexpr double OLDEST = 150;            // Myr, which is also the span of births a group takes
constexpr double REACH[2] = {5, 2.5};     // kpc: the take's young particles stand a few kiloparsecs apart

int main(int count, char **words) {
    if (count != 2) { fail(2, "usage: make_groups <Tests/Fixtures>"); }
    std::string fixtures = words[1], out = fixtures + "/galaxy-inside/groups";
    Take take(fixtures + "/engines/frames");
    double now = take.times[0];
    std::vector<uint32_t> young;
    for (uint32_t i = 0; i < take.count; ++i) {
        double age = (now - double(take.formation[i])) * MYR;
        if (std::fabs(take.formation[i]) < 1e8f && age >= 0 && age < OLDEST) { young.push_back(i); }
    }
    std::stable_sort(young.begin(), young.end(), [&](uint32_t a, uint32_t b) { return take.formation[a] < take.formation[b]; });
    std::vector<Vec> place = take.places(0, young);
    std::vector<GroupRecord> records;
    for (size_t k = 0; k < young.size(); ++k) {
        GroupRecord record = {};
        for (size_t axis = 0; axis < 3; ++axis) {
            record.anchor[axis] = float(axis == 0 ? place[k].x : axis == 1 ? place[k].y : place[k].z);
            record.deformation[4 * axis] = half(1);
        }
        for (size_t level = 0; level < 2; ++level) {
            size_t best = k;
            double nearest = REACH[level];
            for (size_t j = 0; j < k; ++j) {
                double between = double(take.formation[young[k]] - take.formation[young[j]]) * MYR;
                double away = length(place[k] - place[j]);
                if (records[j].founders[level] == young[j] && between <= OLDEST && away < nearest) { best = j, nearest = away; }
            }
            Vec off = place[best] - place[k];
            record.offset[level][0] = half(off.x), record.offset[level][1] = half(off.y), record.offset[level][2] = half(off.z);
            record.founders[level] = young[best];
            record.founder |= uint8_t((best == k) << level);
        }
        record.formed = take.formation[young[k]];
        record.particle = young[k];
        record.galaxy = uint8_t(take.galaxy[young[k]]);
        records.push_back(record);
    }
    std::sort(records.begin(), records.end(), [](const GroupRecord &a, const GroupRecord &b) { return a.particle < b.particle; });
    folder(out);
    write(out + "/frame-0000.groups",
          packed("SILLAGEG", RECORD_VERSION, uint32_t(records.size()), uint32_t(0), float(now), float(MYR), float(OLDEST)),
          records.data(), records.size() * sizeof(GroupRecord));
    say("%s: %zu young stars", out.c_str(), records.size());
}
