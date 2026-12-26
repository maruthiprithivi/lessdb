#!/usr/bin/env bash
set -eu
root=$(cd -- "$(dirname -- "$0")/../.." && pwd)
source "$root/tools/gates/common.sh"
if [ "$#" -ne 0 ]; then
    printf '%s\n' 'Usage: tools/gates/crossings.sh' >&2
    exit 2
fi
init_gate "$root"
out=$(new_gate_run crossings)
printf 'Crossing logs: %s\n' "$out"
# Check the cache without clearing it; other read-only gate commands may use it.
run_godot import --import --quit
exec "$LESSVILLE_PYTHON" tools/gates/crossings.py "$godot" "$out"
