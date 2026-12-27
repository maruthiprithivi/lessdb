# Sourced by the render gate and its regression test.
render_seat_crops() {
    LESSVILLE_OUT=$1 run_render seat-render res://tools/render_seats.gd
}

capture_seats() {
    LESSVILLE_OUT=$1 run_godot seat-geometry --script res://tools/export_seat_geometry.gd &&
        render_seat_crops "$1"
}

seat_entry() {
    capture_seats "$1" &&
        run_stage check-seats "$LESSVILLE_PYTHON" tools/check_seat_render.py --dir "$1"
}
