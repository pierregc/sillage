#!/usr/bin/env bash
# gpu.sh <label> <command...>: the command once the machine's GPU is free
exec "$(cd -P "$(dirname "$0")" && pwd)/../../../scripts/gpu-lock.sh" run "$@"
