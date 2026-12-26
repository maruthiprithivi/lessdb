#!/usr/bin/env bash
set -eu
root=$(cd -- "$(dirname -- "$0")/../.." && pwd)
source "$root/tools/gates/common.sh"
source "$root/tools/gates/seats.sh"

capture_attire() {
    LESSVILLE_ATTIRE_OUT=$1 run_render attire-render res://tools/render_attire.gd
}

capture_atmosphere() {
    LESSVILLE_ATMOS_OUT=$1 LESSVILLE_ATMOS_DAY=2 LESSVILLE_ATMOS_ANIM=0 \
        LESSVILLE_ATMOS_LIGHTING_ONLY=$2 LESSVILLE_ATMOS_TIMES=$3 \
        run_render "$4" res://tools/render_atmosphere.gd
}

require_file() {
    if [ ! -s "$1" ]; then
        printf 'ERROR: missing render artifact %s\n' "$1" >&2
        return 1
    fi
}

require_pngs() {
    if [ -z "$(find "$1" -type f -name '*.png' -size +0c -print -quit)" ]; then
        printf 'ERROR: no PNG files for %s\n' "$1" >&2
        return 1
    fi
}

review_entries() {
    local times=0530,0800,1230,1830,2200,0230 time
    seat_entry "$out/seats"
    capture_atmosphere "$out/atmosphere" 0 "$times" atmosphere-review
    for time in ${times//,/ }; do require_file "$out/atmosphere/town-$time.png"; done
    # Review frames include residents; isolate lights exactly as in the main gate.
    capture_atmosphere "$out/atmosphere-lighting" 1 '' atmosphere-lighting
    run_stage check-atmosphere "$LESSVILLE_PYTHON" tools/check_atmosphere.py --dir "$out/atmosphere-lighting"
    capture_attire "$out/attire"
    run_stage check-attire "$LESSVILLE_PYTHON" tools/check_attire.py --dir "$out/attire"
    run_stage check-lin-hair "$LESSVILLE_PYTHON" tools/check_lin_profile_hair.py \
        --renders "$out/attire" --scratch "$out/lin-heads"
    LESSVILLE_TERRACE_OUT=$out/terrace run_render terrace-render res://tools/render_terrace.gd
    for time in 1230 1830; do
        require_file "$out/terrace/maya-terrace-$time-view.png"
        require_file "$out/terrace/maya-terrace-$time@4x.png"
        require_file "$out/terrace/maya-terrace-$time-tables@4x.png"
    done
    run_stage check-terrace-layers "$LESSVILLE_PYTHON" tools/check_terrace_sitter_layers.py --dir "$out/seats"
    LESSVILLE_OFFICE_OUT=$out/office_step4 run_render office-render res://tools/render_office_step4.gd
    require_file "$out/office_step4/office-1230.png"
    require_file "$out/office_step4/office-2200.png"
    run_stage check-office "$LESSVILLE_PYTHON" tools/score_office_bed_known_limitations.py --dir "$out/office_step4"
    grep -E '^(XFAIL|SUMMARY:) ' "$out/check-office.log"
    LESSVILLE_MOTION_OUT=$out/step2_motion run_render motion-render res://tools/render_step2_motion.gd
    require_pngs "$out/step2_motion"
    require_file "$out/step2_motion/motion-meta.json"
    CROSS_OUT=$out/crossings CROSS_SEED=1 CROSS_SCAN=240 CROSS_SKIP=30 \
        run_render crossings-render res://tools/render_crossings.gd
    require_pngs "$out/crossings"
    require_file "$out/crossings/crossings-meta.json"
}

mode=${1:-review}
if [ "$#" -gt 1 ] || [[ $mode != review && $mode != seats && $mode != suite-captures ]]; then
    printf '%s\n' 'Usage: tools/gates/render-checks.sh [review|seats|suite-captures]' >&2
    exit 2
fi
init_gate "$root"
unset LESSVILLE_ATMOS_ONLY LESSVILLE_ATTIRE_ONLY LESSVILLE_ATTIRE_FORCE_BASE LESSVILLE_SEAT_ONLY \
    CROSS_TIMES CROSS_STRIP CROSS_MOMENTS CROSS_MINUTE
if [ "$mode" = suite-captures ]; then
    # The Godot suite owns the checks and xfail accounting for this profile.
    out=$output_base
    stage_log=$out/captures.log
    mkdir -p -- "$out"
    capture_seats "$out/seats"
    capture_attire "$out/attire"
    capture_atmosphere "$out/atmosphere" 1 '' atmosphere-render
    LESSVILLE_SECURITY_OUT=$out/security run_render security-render res://tools/render_security_lab.gd
else
    out=$(new_gate_run "$mode")
    printf 'Render artifacts: %s\n' "$out"
    clean_import
    if [ "$mode" = seats ]; then
        seat_entry "$out/seats"
    else
        review_entries
    fi
    printf 'PASS: %s render checks\n' "$mode"
fi
