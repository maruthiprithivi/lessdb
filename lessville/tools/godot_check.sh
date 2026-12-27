#!/usr/bin/env bash
set -eu

root=$(cd -- "$(dirname -- "$0")/.." && pwd)
source "$root/tools/gates/common.sh"
init_gate "$root"
if ! "$LESSVILLE_PYTHON" -c 'import PIL, numpy' >/dev/null 2>&1; then
    printf '%s\n' 'Godot check: Python cannot import Pillow (PIL) and NumPy; set LESSVILLE_PYTHON to a working interpreter with both installed.' >&2
    exit 1
fi

"$LESSVILLE_PYTHON" tools/gates/check_asset_provenance.py
"$LESSVILLE_PYTHON" tools/gates/test_asset_provenance.py

# The gate always renders its own artifacts; drop selectors that could make an
# inherited shell pick review copies or shadow/base frames instead.
unset LESSVILLE_ATMOS_OUT LESSVILLE_ATMOS_DIR LESSVILLE_ATMOS_DAY LESSVILLE_ATMOS_ONLY \
    LESSVILLE_ATMOS_ANIM LESSVILLE_ATMOS_TIMES LESSVILLE_ATMOS_LIGHTING_ONLY \
    LESSVILLE_ATTIRE_OUT LESSVILLE_ATTIRE_DIR LESSVILLE_ATTIRE_ONLY LESSVILLE_ATTIRE_FORCE_BASE \
    LESSVILLE_LIN_HAIR_RENDERS LESSVILLE_OUT LESSVILLE_SEAT_ONLY

if [ -L .godot ]; then
    printf '%s\n' 'Refusing to clear a symlinked .godot cache' >&2
    exit 1
fi
mkdir -p .godot
scratch=$(mktemp -d "$PWD/.godot/mainline-check.XXXXXXXX")
trap 'rm -rf -- "$scratch"' EXIT
trap 'exit 1' HUP INT TERM
export TMPDIR="$scratch"
export XDG_CACHE_HOME="$scratch/cache" XDG_CONFIG_HOME="$scratch/config" XDG_DATA_HOME="$scratch/data"
export LESSVILLE_CHECK_ARTIFACTS="$scratch"

log=$scratch/godot.log
stage_log=$log
printf '%s\n' 'Godot check: clear imported textures and re-import'
clean_import

printf '%s\n' 'Godot check: parse scripts'
find scripts -type f -name '*.gd' -print0 >"$scratch/scripts"
while IFS= read -r -d '' script; do
    run_godot "$script" --check-only -s "res://$script"
done <"$scratch/scripts"

printf '%s\n' 'Godot check: render fresh seat, attire, atmosphere and Security Lab artifacts'
GODOT="$godot" LESSVILLE_OUT="$scratch" tools/gates/render-checks.sh suite-captures

printf '%s\n' 'Godot check: run test suite (offline)'
run_godot 'test suite' res://test/test_suite.tscn
if ! grep -E '^\[lessville-tests\] PASS: [0-9]+ checks( \([0-9]+ expected failures\))?$' "$log"; then
    printf '%s\n' 'Godot check failed: test suite did not report aggregate PASS' >&2
    cat "$log" >&2
    exit 1
fi
# Keep the evidence the run is judged on: all six strict xfails (two suite
# cases and four office scorer lines), the render mutation proofs and the
# aggregate summary.
grep -E '^\[lessville-tests\] (XFAIL: |PASS: [0-9]+ checks)' "$log"
grep -E '^XFAIL ' "$log" || true
grep -E '^\[lessville-tests\] PASS: mutation: ' "$log" || true
