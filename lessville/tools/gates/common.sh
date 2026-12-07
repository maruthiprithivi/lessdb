# Sourced by the gate entry points.
init_gate() {
    local root=$1
    godot=${GODOT:-godot}
    LESSVILLE_PYTHON=${LESSVILLE_PYTHON:-/usr/bin/python3}
    case "$godot" in /*) ;; */*) godot=$PWD/$godot ;; esac
    case "$LESSVILLE_PYTHON" in /*) ;; */*) LESSVILLE_PYTHON=$PWD/$LESSVILLE_PYTHON ;; esac
    output_base=${LESSVILLE_OUT:-$root/out}
    case "$output_base" in /*) ;; *) output_base=$PWD/$output_base ;; esac
    export LESSVILLE_PYTHON PYTHONDONTWRITEBYTECODE=1 LESSVILLE_CHECK_OFFLINE=1
    cd "$root"
}

new_gate_run() {
    mkdir -p -- "$output_base"
    mktemp -d "$output_base/$1.XXXXXXXX"
}

run_stage() {
    local stage=$1 status=0 escape
    local logfile=${stage_log:-"$out/$stage.log"}
    shift
    "$@" >"$logfile" 2>&1 || status=$?
    escape=$(printf '\033')
    if [ "$status" -ne 0 ] || grep -Eq "SCRIPT ERROR|Parse Error|(^|[[:space:]]|${escape}\[[0-9;]*m)ERROR([[:space:]:]|$|${escape}\[)" "$logfile"; then
        printf 'FAIL: %s (exit %d)\n' "$stage" "$status" >&2
        cat "$logfile" >&2
        return 1
    fi
}

run_godot() {
    local stage=$1
    shift
    run_stage "$stage" "$godot" --headless --path . --no-header "$@"
}

run_render() {
    run_stage "$1" xvfb-run -a "$godot" --path . --no-header --audio-driver Dummy \
        --display-driver x11 --rendering-driver opengl3 --script "$2"
}

clean_import() {
    if [ -L .godot ]; then
        printf '%s\n' 'Refusing to clear a symlinked .godot cache' >&2
        return 1
    fi
    rm -rf -- .godot/imported
    find . -path './.git' -prune -o -name '*.ctex' \( -type f -o -type l \) -exec rm -f -- {} +
    run_godot clean-import --import --quit
    "$LESSVILLE_PYTHON" tools/gates/verify-import-md5.py
}
