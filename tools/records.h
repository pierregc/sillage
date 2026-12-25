#ifndef SILLAGE_RECORDS_H
#define SILLAGE_RECORDS_H

#include <cstdint>
#include <cstring>
#include <string>

// What is written beside a take, for DustClouds.swift and StarGroups.swift to read: a header of 32 bytes, then
// records of 72. docs/notes/dust-clouds.md and star-groups.md say what each field is.
#pragma pack(push, 1)
struct CloudRecord {
    float centre[3], velocity[3];
    uint16_t deformation[9], normal[3], gather, density;
    float birth, life;
    uint32_t particle;
    uint16_t cycle, lit, rise;
    uint8_t galaxy, lace;
};
struct GroupRecord {
    float anchor[3], velocity[3];
    uint16_t deformation[9], offset[2][3];
    float formed;
    uint32_t particle, founders[2];
    uint8_t galaxy, founder;
};
#pragma pack(pop)
static_assert(sizeof(CloudRecord) == 72 && sizeof(GroupRecord) == 72);

constexpr size_t RECORD_HEAD = 32;
constexpr uint32_t RECORD_VERSION = 1;

template <class... Values> std::string packed(const char *magic, Values... values) {
    std::string head = magic;
    (head.append(reinterpret_cast<const char *>(&values), sizeof values), ...);
    return head;
}

#endif
