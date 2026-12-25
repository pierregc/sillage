#ifndef SILLAGE_TAKE_H
#define SILLAGE_TAKE_H

#include <fcntl.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>

#include <chrono>
#include <cstdarg>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <map>
#include <string>
#include <vector>

#include "linear.h"
#include "parallel.h"

constexpr double MYR = 4.71;     // megayears in a time unit of the solver (Physics.megayearsPerTimeUnit)
constexpr uint32_t GAS = 2;      // the component drawn as dust
constexpr uint32_t KNOT = 1;     // the young stars a scene starts with

[[noreturn]] inline void fail(int status, const char *format, ...) {
    va_list arguments;
    va_start(arguments, format);
    vfprintf(stderr, format, arguments);
    va_end(arguments);
    fputc('\n', stderr);
    exit(status);
}

inline void say(const char *format, ...) {
    va_list arguments;
    va_start(arguments, format);
    vprintf(format, arguments);
    va_end(arguments);
    putchar('\n');
    fflush(stdout);
}

struct Clock {
    std::chrono::steady_clock::time_point start = std::chrono::steady_clock::now();
    double seconds() const { return std::chrono::duration<double>(std::chrono::steady_clock::now() - start).count(); }
};

// A take's stored frames, mapped (RecordingFile.swift, version 7).
class Take {
  public:
    std::string path;
    size_t count = 0;
    int galaxies = 0, frames = 0;
    std::vector<float> formation;             // when a gas particle forms its star
    std::vector<uint32_t> component, galaxy;
    std::vector<double> times;

    explicit Take(const std::string &scene) : path(scene + "/take.sillage") {
        int file = open(path.c_str(), O_RDONLY);
        struct stat info;
        if (file < 0 || fstat(file, &info) != 0) { fail(1, "%s: cannot be read", path.c_str()); }
        size_t size = size_t(info.st_size);
        data = static_cast<const char *>(mmap(nullptr, std::max<size_t>(size, 1), PROT_READ, MAP_SHARED, file, 0));
        close(file);
        if (data == MAP_FAILED || size < 24 || std::memcmp(data, "SILLAGE\n", 8) != 0 || read<uint64_t>(8) != 7) {
            fail(1, "%s: not a version 7 take", path.c_str());
        }
        size_t head = read<uint64_t>(16);
        if (head > size - 24) { fail(1, "%s: cut short", path.c_str()); }
        std::string header(data + 24, head);
        count = size_t(number(header, "particleCount"));
        galaxies = int(number(header, "galaxyCount"));
        frames = int(number(header, "frameCount"));
        size_t base = 24 + head;
        fields = base + 28 * count;
        positions = fields + size_t(frames) * 32 + size_t(frames) * size_t(galaxies - 1) * 12
            + size_t(frames) * size_t(galaxies) * 16;
        if (positions + size_t(frames) * count * 8 > size) { fail(1, "%s: cut short", path.c_str()); }
        formation = column<float>(base + 8 * count);
        component = column<uint32_t>(base + 20 * count);
        galaxy = column<uint32_t>(base + 24 * count);
        for (int frame = 0; frame < frames; ++frame) { times.push_back(read<float>(fields + size_t(frame) * 32)); }
    }
    Take(const Take &) = delete;

    Vec place(int frame, uint32_t particle) const {
        size_t at = fields + size_t(frame) * 32;
        double scale = double(read<float>(at + 16)) / double((1 << 21) - 1);
        uint64_t word = read<uint64_t>(positions + (size_t(frame) * count + particle) * 8);
        auto axis = [&](int shift, size_t origin) {
            return double((word >> shift) & 0x1FFFFF) * scale + double(read<float>(at + origin));
        };
        return {axis(0, 4), axis(21, 8), axis(42, 12)};
    }

    std::vector<Vec> places(int frame, const std::vector<uint32_t> &which) const {
        std::vector<Vec> out(which.size());
        parallel(which.size(), 1 << 16, [&](size_t begin, size_t end) {
            for (size_t i = begin; i < end; ++i) { out[i] = place(frame, which[i]); }
        });
        return out;
    }

    std::vector<uint32_t> gas() const {
        std::vector<uint32_t> which;
        for (size_t i = 0; i < count; ++i) {
            if (component[i] == GAS) { which.push_back(uint32_t(i)); }
        }
        return which;
    }

  private:
    const char *data = nullptr;
    size_t fields = 0, positions = 0;

    template <class T> T read(size_t at) const {
        T value;
        std::memcpy(&value, data + at, sizeof value);
        return value;
    }
    template <class T> std::vector<T> column(size_t at) const {
        std::vector<T> values(count);
        std::memcpy(values.data(), data + at, count * sizeof(T));
        return values;
    }

    // A number of the header's outermost object.
    double number(const std::string &json, const std::string &key) const {
        int depth = 0;
        for (size_t i = 0; i < json.size(); ++i) {
            char c = json[i];
            if (c == '{' || c == '[') { ++depth; }
            if (c == '}' || c == ']') { --depth; }
            if (c != '"') { continue; }
            size_t end = i + 1;
            while (end < json.size() && json[end] != '"') { end += json[end] == '\\' ? 2 : 1; }
            if (depth == 1 && json.compare(i + 1, end - i - 1, key) == 0) {
                size_t colon = json.find_first_not_of(" \t\r\n", end + 1);
                if (colon != std::string::npos && json[colon] == ':') { return strtod(json.c_str() + colon + 1, nullptr); }
            }
            i = end;
        }
        fail(1, "%s: no %s in its header", path.c_str(), key.c_str());
    }
};

// splitmix64's finaliser.
inline uint64_t mix(uint64_t x) {
    x ^= x >> 30;
    x *= 0xBF58476D1CE4E5B9;
    x ^= x >> 27;
    x *= 0x94D049BB133111EB;
    x ^= x >> 31;
    return x;
}
inline double unit(uint64_t particle, uint64_t salt) {
    return double(mix(particle * 0x9E3779B97F4A7C15 + salt) >> 11) * 0x1p-53;
}

inline uint16_t half(double value) {
    uint16_t sign = std::signbit(value) ? 0x8000 : 0;
    double size = std::fabs(value);
    if (!(size < 65520)) { return sign | (size != size ? 0x7E00 : 0x7C00); }
    int exponent = size < 0x1p-14 ? -14 : std::ilogb(size);
    int digits = int(std::nearbyint(std::ldexp(size, 10 - exponent)));
    return sign | uint16_t(digits + ((exponent + 14) << 10));
}

inline double median(std::vector<double> values) {
    if (values.empty()) { return std::nan(""); }
    auto middle = values.begin() + long(values.size() / 2);
    std::nth_element(values.begin(), middle, values.end());
    return values.size() % 2 ? *middle : 0.5 * (*middle + *std::max_element(values.begin(), middle));
}

// The command line of the tools that write a file a stored frame beside a take.
struct Options {
    std::string scene;
    std::map<std::string, std::string> given;

    Options(int count, char **words, const std::vector<std::string> &named, const char *usage) {
        for (int i = 1; i < count; ++i) {
            std::string word = words[i];
            if (word == "-h" || word == "--help") {
                fputs(usage, stdout);
                exit(0);
            }
            if (word.rfind("--", 0) != 0) {
                if (!scene.empty()) { fail(2, "%sone scene folder at a time: %s", usage, word.c_str()); }
                scene = word;
                continue;
            }
            size_t equals = word.find('=');
            std::string name = word.substr(2, equals == std::string::npos ? equals : equals - 2);
            if (name == "all" && equals == std::string::npos) {
                given[name] = "";
                continue;
            }
            if (std::find(named.begin(), named.end(), name) == named.end()) {
                fail(2, "%sno such option: %s", usage, word.c_str());
            }
            if (equals == std::string::npos && i + 1 == count) { fail(2, "%s%s takes a value", usage, word.c_str()); }
            given[name] = equals == std::string::npos ? words[++i] : word.substr(equals + 1);
        }
        if (scene.empty()) { fail(2, "%sa scene folder is needed", usage); }
        while (scene.size() > 1 && scene.back() == '/') { scene.pop_back(); }
    }

    bool has(const std::string &name) const { return given.count(name) > 0; }

    std::vector<double> numbers(const std::string &name, char between) const {
        std::vector<double> values;
        const char *at = given.at(name).c_str();
        while (true) {
            char *end;
            values.push_back(strtod(at, &end));
            if (end == at || (*end && *end != between)) { fail(2, "--%s %s: not numbers", name.c_str(), given.at(name).c_str()); }
            if (!*end) { return values; }
            at = end + 1;
        }
    }

    // The stored frames --all, --frames or --myr ask for, the ones either side of every moment for the last.
    std::vector<int> frames(const Take &take) const {
        std::vector<int> asked;
        if (has("all")) {
            for (int frame = 0; frame < take.frames; ++frame) { asked.push_back(frame); }
        } else if (has("frames")) {
            for (double frame : numbers("frames", ',')) {
                if (frame >= 0 && frame < take.frames) { asked.push_back(int(frame)); }
            }
        } else if (has("myr")) {
            std::vector<double> range = numbers("myr", ':');
            double first = take.times.front() * MYR, last = take.times.back() * MYR;
            if (range.size() != 2 || !(first <= range[0] && range[0] <= range[1] && range[1] <= last)) {
                fail(1, "--myr %s: the take runs from %.2f to %.2f Myr", given.at("myr").c_str(), first, last);
            }
            for (int frame = 0; frame < take.frames; ++frame) {
                bool before = frame + 1 < take.frames && take.times[size_t(frame) + 1] * MYR <= range[0];
                bool after = frame > 0 && take.times[size_t(frame) - 1] * MYR >= range[1];
                if (!before && !after) { asked.push_back(frame); }
            }
        } else {
            fail(2, "one of --myr, --frames, --all");
        }
        std::sort(asked.begin(), asked.end());
        asked.erase(std::unique(asked.begin(), asked.end()), asked.end());
        if (asked.empty()) { fail(1, "no stored frame asked for"); }
        return asked;
    }
};

// Writes beside and renames, so a file is whole or not there.
inline void write(const std::string &path, const std::string &head, const void *records, size_t bytes) {
    std::string part = path + ".part";
    FILE *file = fopen(part.c_str(), "wb");
    bool written = file && fwrite(head.data(), 1, head.size(), file) == head.size()
        && (bytes == 0 || fwrite(records, 1, bytes, file) == bytes);
    if (file && fclose(file) != 0) { written = false; }
    if (!written || rename(part.c_str(), path.c_str()) != 0) { fail(1, "%s: cannot be written", path.c_str()); }
}

inline void folder(const std::string &path) {
    for (size_t at = path.find('/', 1); ; at = path.find('/', at + 1)) {
        mkdir(path.substr(0, at).c_str(), 0777);
        if (at == std::string::npos) { break; }
    }
}

inline void summary(const char *name, const std::string &folder, const std::vector<int> &frames) {
    std::string quoted, list;
    for (char c : folder) { quoted += c == '"' || c == '\\' ? std::string{'\\', c} : std::string{c}; }
    for (int frame : frames) { list += (list.empty() ? "" : ", ") + std::to_string(frame); }
    say("{\"%s\": \"%s\", \"frames\": [%s]}", name, quoted.c_str(), list.c_str());
}

#endif
