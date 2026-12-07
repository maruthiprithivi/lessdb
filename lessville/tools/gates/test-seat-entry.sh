#!/usr/bin/env bash
set -eu
root=$(cd -- "$(dirname -- "$0")/../.." && pwd)
source "$root/tools/gates/common.sh"
source "$root/tools/gates/seats.sh"
init_gate "$root"
unset LESSVILLE_SEAT_ONLY
out=$(new_gate_run seat-entry-test)
trap 'rm -rf -- "$out"' EXIT
run_godot import --import --quit
seat_entry "$out/complete"

# Remove only the crop render step. The exporter and the checker still run.
render_seat_crops() { :; }
if seat_entry "$out/geometry-only" >"$out/without-crops.log" 2>&1; then
    printf '%s\n' 'FAIL: seat entry accepted geometry without Godot-rendered crops' >&2
    exit 1
fi
test -s "$out/geometry-only/seat-geometry.json"
test ! -e "$out/geometry-only/seat-render.json"
grep -q '^FAIL: .*seat captures are missing$' "$out/without-crops.log"
printf '%s\n' 'PASS: seat entry accepts fresh captures and rejects geometry without rendered crops'
