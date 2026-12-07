#!/usr/bin/env bash
set -eu

godot=${GODOT:-godot}
case "$godot" in
    /*) ;;
    */*) godot=$PWD/$godot ;;
esac
if [ -n "${LESSVILLE_PYTHON:-}" ]; then
    case "$LESSVILLE_PYTHON" in
        /*) ;;
        */*) LESSVILLE_PYTHON=$PWD/$LESSVILLE_PYTHON ;;
    esac
    export LESSVILLE_PYTHON
fi
if ! "${LESSVILLE_PYTHON:-/usr/bin/python3}" -c 'import PIL, numpy' >/dev/null 2>&1; then
    printf '%s\n' 'Godot check: Python cannot import Pillow (PIL) and NumPy; set LESSVILLE_PYTHON to a working interpreter with both installed.' >&2
    exit 1
fi
cd "$(dirname -- "$0")/.."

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
export LESSVILLE_CHECK_OFFLINE=1 LESSVILLE_CHECK_ARTIFACTS="$scratch" PYTHONDONTWRITEBYTECODE=1

log=$scratch/godot.log
escape=$(printf '\033')
diagnostics="SCRIPT ERROR|Parse Error|(^|[[:space:]]|${escape}\[[0-9;]*m)ERROR([[:space:]:]|$|${escape}\[)"
run_godot() {
    local stage=$1 status=0
    shift
    "$godot" --headless --path . --no-header "$@" >"$log" 2>&1 || status=$?
    if [ "$status" -ne 0 ] || grep -Eq "$diagnostics" "$log"; then
        printf 'Godot check failed: %s (exit %d)\n' "$stage" "$status" >&2
        cat "$log" >&2
        exit 1
    fi
}

printf '%s\n' 'Godot check: clear imported textures and re-import'
rm -rf -- .godot/imported
find . -path './.git' -prune -o -name '*.ctex' \( -type f -o -type l \) -exec rm -f -- {} +
run_godot 'clean import' --import --quit

printf '%s\n' 'Godot check: parse scripts'
find scripts -type f -name '*.gd' -print0 >"$scratch/scripts"
while IFS= read -r -d '' script; do
    run_godot "$script" --check-only -s "res://$script"
done <"$scratch/scripts"

printf '%s\n' 'Godot check: run test suite (offline)'
run_godot 'test suite' res://test/test_suite.tscn
if ! grep -E '^\[lessville-tests\] PASS: [0-9]+ checks( \([0-9]+ expected failures\))?$' "$log"; then
    printf '%s\n' 'Godot check failed: test suite did not report aggregate PASS' >&2
    cat "$log" >&2
    exit 1
fi
