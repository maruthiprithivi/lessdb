#!/usr/bin/env bash
# Launch one local, isolated worktree job; the coordinator owns acceptance and commits.
set -eu
umask 077
script=$(cd -- "$(dirname -- "$0")" && pwd)/run-job.sh

progress() { printf '%s %s\n' "$(date -u +%FT%TZ)" "$*" >>"$job/progress.log"; }

stop_on_request() {
    if [ -e "$job/STOP" ]; then
        progress 'STOPPED: operator requested stop'
        exit 1
    fi
}

run_step() {
    local step=$1 status=0
    shift
    stop_on_request
    progress "START $step"
    "$@" >"$job/$step.log" 2>&1 || status=$?
    progress "EXIT $step $status"
    return "$status"
}

omp_step() {
    local step=$1 model=$2 tools=$3
    shift 3
    run_step "$step" timeout "${LESSVILLE_OMP_TIMEOUT:-30m}" "$omp_bin" -p --no-session \
        --no-tools --tools "$tools" --model "$model" "$@"
}

run_job() {
    local write_tools=read,grep,glob,edit,write read_tools=read,grep,glob
    local writer_rule='Implement the attached task in this worktree only. Follow its allowed paths. Do not commit, push, change the gate to obtain a pass, or access network or secrets.'
    omp_step writer "$LESSVILLE_WRITER_MODEL" "$write_tools" "@$job/writer.md" "$writer_rule" || return
    if ! run_step gate nice -n 10 timeout 40m tools/godot_check.sh; then
        omp_step retry "$LESSVILLE_WRITER_MODEL" "$write_tools" "@$job/writer.md" "@$job/gate.log" \
            "$writer_rule Repair the cause shown by the first gate failure; this is the only repair pass." || return
        run_step gate-retry nice -n 10 timeout 40m tools/godot_check.sh || return
    fi
    git diff --no-ext-diff --no-textconv "$(<"$job/base")" -- >"$job/changes.diff" || return
    git ls-files --others --exclude-standard >"$job/added-files" || return
    omp_step reviewer "$LESSVILLE_REVIEWER_MODEL" "$read_tools" "@$job/writer.md" "@$job/reviewer.md" \
        "@$job/changes.diff" "@$job/added-files" \
        'Independently review this worktree, including added files, against the task and base revision. Do not edit. End with exactly APPROVE or REJECT on its own line.' || return
    stop_on_request
    if [ "$(awk 'NF { last=$0 } END { print last }' "$job/reviewer.log")" != APPROVE ]; then
        progress 'REJECTED: reviewer did not approve'
        return 1
    fi
    progress 'READY: gate and reviewer passed; coordinator readback required'
}

if [ "${1:-}" = --worker ]; then
    job=$2
    omp_bin=$3
    cd "$4"
    if ! run_job; then
        progress 'FAILED: job stopped without acceptance'
        exit 1
    fi
    exit 0
fi

if [ "$#" -ne 0 ]; then
    printf '%s\n' 'Usage: tools/omp/run-job.sh (see docs/OMP-JOBS.md for environment)' >&2
    exit 2
fi
: "${LESSVILLE_WRITER_PROMPT:?set the writer prompt path}"
: "${LESSVILLE_REVIEWER_PROMPT:?set the reviewer checklist path}"
: "${LESSVILLE_WRITER_MODEL:?set the writer model}"
: "${LESSVILLE_REVIEWER_MODEL:?set the reviewer model}"
omp_bin=${LESSVILLE_OMP:-omp}
case "$omp_bin" in /*) ;; */*) omp_bin=$PWD/$omp_bin ;; esac
for executable in "$omp_bin" nohup setsid timeout; do
    command -v "$executable" >/dev/null
done
repo=$(git -C "${LESSVILLE_WORKTREE:-.}" rev-parse --show-toplevel)
if [ -n "$(git -C "$repo" status --porcelain)" ]; then
    printf '%s\n' 'ERROR: use a clean, dedicated worktree and keep prompts outside tracked paths' >&2
    exit 1
fi
output=${LESSVILLE_JOB_OUT:-$repo/out/jobs}
mkdir -p -- "$output"
job=$(mktemp -d "$(cd -- "$output" && pwd)/job.XXXXXXXX")
cp -- "$LESSVILLE_WRITER_PROMPT" "$job/writer.md"
cp -- "$LESSVILLE_REVIEWER_PROMPT" "$job/reviewer.md"
git -C "$repo" rev-parse HEAD >"$job/base"
printf '\nBase revision: %s\n' "$(<"$job/base")" >>"$job/writer.md"
progress 'QUEUED: detached local job'
# Resolve executable overrides before the worker changes directory.
case "${GODOT:-}" in /*) ;; */*) export GODOT=$PWD/$GODOT ;; esac
case "${LESSVILLE_PYTHON:-}" in /*) ;; */*) export LESSVILLE_PYTHON=$PWD/$LESSVILLE_PYTHON ;; esac
nohup setsid --wait "$script" --worker "$job" "$omp_bin" "$repo" >"$job/worker.log" 2>&1 </dev/null &
printf 'Progress: %s/progress.log\n' "$job"
