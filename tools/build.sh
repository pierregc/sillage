#!/usr/bin/env bash
# Builds the C++ tools that prepare a take (dust-clouds, star-groups) for the processor of this
# machine, into .build/tools (TOOLS_OUT). A tool is built again only when a source, the compiler
# or the machine changed.
#
#   tools/build.sh [test|fixtures]     test also holds them to tools/tests
#                                      fixtures writes the clouds and the groups of Tests/Fixtures
#
# CXX chooses the compiler: any C++20 one, g++, clang++ or Apple's.
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
out="${TOOLS_OUT:-$here/../.build/tools}"
cxx="${CXX:-c++}"

case "$(uname -m)" in
    arm64|aarch64) processor=-mcpu=native ;;
    *) processor=-march=native ;;
esac
# No contraction: a sum gives the same bits on every processor.
flags=(-std=c++20 -O3 "$processor" -ffp-contract=off -fno-math-errno -pthread -Wall -Wextra -Werror -Wno-psabi)

build() {
    local name="$1" source="$2" key
    key="$({ "$cxx" --version; uname -nm; cat "$source" "$here"/*.h "${BASH_SOURCE[0]}"; } | cksum)"
    if [[ -x "$out/$name" && -f "$out/$name.key" && "$(cat "$out/$name.key")" == "$key" ]]; then return; fi
    echo "building $name" >&2
    mkdir -p "$out"
    "$cxx" "${flags[@]}" "$source" -o "$out/$name"
    echo "$key" > "$out/$name.key"
}

run_tests() {
    local frame=0013 before=0012 scene
    "$out/check" neighbours
    scene="$(mktemp -d)"
    trap "rm -rf '$scene'" EXIT
    "$out/check" take "$scene"
    "$out/dust-clouds" "$scene" --all --lace-from 5 > "$scene/log"
    "$out/check" same "$scene/clouds/frame-$frame.clouds" "$here/tests/frame-$frame.clouds"
    "$out/check" steady "$scene/clouds/frame-$before.clouds" "$scene/clouds/frame-$frame.clouds"
    # A frame asked for alone is the one a whole film gets.
    mv "$scene/clouds" "$scene/all"
    "$out/dust-clouds" "$scene" --frames 13 > "$scene/log"
    cmp "$scene/clouds/frame-$frame.clouds" "$scene/all/frame-$frame.clouds"
    "$out/star-groups" "$scene" --frames 12,13 --oldest 40 --reach 1.5,0.6 > "$scene/log"
    "$out/check" same "$scene/groups/frame-$frame.groups" "$here/tests/frame-$frame.groups"
    echo "tools: every test passed with $("$cxx" --version | head -1)"
}

write_fixtures() {
    local fixtures="$here/../Tests/Fixtures" scratch
    scratch="$(mktemp -d)"
    trap "rm -rf '$scratch'" EXIT
    build make_clouds "$fixtures/dust-volume/make_clouds.cpp"
    build make_groups "$fixtures/galaxy-inside/make_groups.cpp"
    "$out/make_clouds" "$fixtures" "$out/dust-clouds" "$scratch"
    "$out/make_groups" "$fixtures"
}

case "${1:-}" in
    ''|test|fixtures) ;;
    *) echo "usage: tools/build.sh [test|fixtures]" >&2; exit 2 ;;
esac
pids=()
build dust-clouds "$here/dust-clouds.cpp" & pids+=($!)
build star-groups "$here/star-groups.cpp" & pids+=($!)
if [[ "${1:-}" == test ]]; then build check "$here/tests/check.cpp" & pids+=($!); fi
for pid in "${pids[@]}"; do wait "$pid"; done
case "${1:-}" in
    test) run_tests ;;
    fixtures) write_fixtures ;;
esac
