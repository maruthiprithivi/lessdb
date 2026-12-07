extends SceneTree
## CLI: one Lessville day replayed from service-state snapshots through the real
## TownView walker code, measured by test/crossing_sim.gd -> JSON on stdout
## (one line prefixed "[daily-sim] ").  Env: DAY_TIMELINE (JSON from
## tools/daily_timeline.py), SIM_SETTLE (s, default 240).
const TownView = preload("res://scripts/lessville/town_view.gd")
const Sim = preload("res://test/crossing_sim.gd")


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var tl: Variant = JSON.parse_string(FileAccess.get_file_as_string(OS.get_environment("DAY_TIMELINE")))
	if not (tl is Array) or (tl as Array).is_empty():
		push_error("DAY_TIMELINE missing or empty")
		quit(2)
		return
	var tv: Control = TownView.new()
	tv.size = Vector2(1024, 683)
	root.add_child(tv)
	await process_frame
	tv.set_process(false)
	var first := float(tl[0]["minute"])
	var last := float(tl[-1]["minute"])
	var cfg := {
		"timeline": tl,
		"minute": first,
		# x1 clock: 2 sim-minutes per second; run to the last snapshot + 2 sim-min.
		"seconds": (last - first) / 2.0 + 1.0,
		"settle": float(OS.get_environment("SIM_SETTLE") if OS.get_environment("SIM_SETTLE") != "" else "240"),
		"background": (tl[0]["background"] as Array).size(),
	}
	var r: Dictionary = Sim.run(tv, cfg)
	r["timeline_first_minute"] = first
	r["timeline_last_minute"] = last
	r["timeline_snapshots"] = (tl as Array).size()
	print("[daily-sim] " + JSON.stringify(r))
	# Off-screen waits at the trail end S, reported on their own line (review 30 Nov):
	# not part of the visible-wait measure above, and not dropped.
	print("[s-wait] " + JSON.stringify(tv.trail_wait_stats()))
	quit(0)
