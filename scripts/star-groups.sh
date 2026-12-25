#!/usr/bin/env bash
# The groups a take's young stars are born in, for a flight's "starGroups": true:
# scripts/star-groups.sh <scene folder> --myr 395:410
# tools/star-groups.cpp, built first if need be. --help gives the options.
set -euo pipefail
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
"$root/tools/build.sh"
exec "${TOOLS_OUT:-$root/.build/tools}/star-groups" "$@"
