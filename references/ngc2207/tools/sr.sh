#!/usr/bin/env bash
# sr.sh <args>: sillage-render of this checkout, built if needed
exec "$(cd -P "$(dirname "$0")" && pwd)/../../../scripts/dev.sh" render "$@"
