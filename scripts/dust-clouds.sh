#!/usr/bin/env bash
# The dust clouds of a take, for look.dustClouds: scripts/dust-clouds.sh <scene folder> --myr 395:410
# tools/dust-clouds.cpp, built first if need be. --help gives the options.
set -euo pipefail
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
"$root/tools/build.sh"
exec "${TOOLS_OUT:-$root/.build/tools}/dust-clouds" "$@"
