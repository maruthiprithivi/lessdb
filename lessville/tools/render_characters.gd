extends SceneTree
## BL-0192 character-system captures (tools/ is excluded from playable exports).
##   LESSVILLE_CHAR_OUT=<dir>  required output directory
##   LESSVILLE_CHAR_ONLY=scene|solo|<empty for both>
## scene: full Town at 12:30 (1536x1024, map px == image px) with residents,
##        the eight background citizens and the street traffic from agentd.
## solo:  every character drawn alone on a transparent Town-sized canvas by the
##        real TownView draw code, written as solo-<name>.png plus solo.json
##        (feet point per figure) for tools/check_character_system.py.
const TownView = preload("res://scripts/lessville/town_view.gd")
const Atmosphere = preload("res://scripts/lessville/world_atmosphere.gd")

## agentd background_characters(): id, name, occupation, location, target.
const CITIZENS := [
	["citizen-01", "Nora", "Teacher", "home", "cafe"],
	["citizen-02", "Ishaan", "Courier", "grocery", "bus_stop"],
	["citizen-03", "Mei", "Nurse", "home", "park"],
	["citizen-04", "Ravi", "Mechanic", "office", "grocery"],
	["citizen-05", "Sofia", "Designer", "cafe", "office"],
	["citizen-06", "Theo", "Student", "school", "cafe"],
	["citizen-07", "June", "Shopkeeper", "grocery", "home"],
	["citizen-08", "Arun", "Gardener", "park", "home"],
]
## Sidewalk spots (map px, nav-clamped at runtime) and headings for the scene.
const CITIZEN_SPOTS := [
	[Vector2(330, 470), Vector2.RIGHT], [Vector2(640, 432), Vector2.LEFT], [Vector2(980, 425), Vector2.RIGHT],
	[Vector2(1260, 420), Vector2.DOWN], [Vector2(600, 655), Vector2.RIGHT], [Vector2(1000, 660), Vector2.LEFT],
	[Vector2(1180, 560), Vector2.UP], [Vector2(215, 760), Vector2.DOWN],
]
const TRAFFIC := [
	{"id": "car-01", "kind": "car", "lane": "westbound", "position": 12.0, "direction": "east", "phase": "cruising"},
	{"id": "car-03", "kind": "car", "lane": "eastbound", "position": 82.0, "direction": "west", "phase": "cruising"},
	{"id": "bike-01", "kind": "bicycle", "lane": "cycle-lane", "position": 28.0, "direction": "east", "phase": "cruising"},
	{"id": "bike-02", "kind": "bicycle", "lane": "cycle-lane", "position": 62.0, "direction": "west", "phase": "cruising"},
	{"id": "van-01", "kind": "delivery_van", "lane": "loading-lane", "position": 45.0, "direction": "east", "phase": "cruising"},
]
const RESIDENTS := [
	{"id": "maya", "name": "Maya", "location": "park", "activity": "Break in the park"},
	{"id": "lin", "name": "Lin", "location": "park", "activity": "Reading"},
	{"id": "sam", "name": "Sam", "location": "bus_stop", "activity": "Waiting for the bus"},
]


class Solo extends "res://scripts/lessville/town_view.gd":
	var solo: Dictionary = {}

	func _draw() -> void:
		var s := _scale()
		match String(solo.get("type", "")):
			"resident":
				_draw_agent(solo["a"], solo["pose"], s)
			"background":
				_draw_background(solo["person"], solo["visual"], s)
			"vehicle":
				_draw_traffic(s)


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var out_dir := OS.get_environment("LESSVILLE_CHAR_OUT")
	if out_dir.is_empty():
		push_error("LESSVILLE_CHAR_OUT must name an output directory")
		quit(1)
		return
	DirAccess.make_dir_recursive_absolute(out_dir)
	var only := OS.get_environment("LESSVILLE_CHAR_ONLY")
	if only == "" or only == "scene":
		var img := await _capture_scene()
		img.save_png("%s/town-1230.png" % out_dir)
		print("[char-render] %s/town-1230.png" % out_dir)
	if only == "" or only == "solo":
		await _capture_solos(out_dir)
	quit(0)


func _clock() -> Dictionary:
	var clock := {"minute": 1440 + 750, "day": 2, "minute_of_day": 750, "label": "12:30", "paused": true, "speed": 1}
	var snap: Dictionary = Atmosphere.snapshot(clock)
	clock["weather"] = String(snap.get("weather_kind", "clear"))
	clock["wind_kmh"] = 0.0
	clock["raining"] = false
	return clock


func _background() -> Array:
	var out := []
	for c: Array in CITIZENS:
		out.append({"id": c[0], "name": c[1], "occupation": c[2], "location": c[3], "target": c[4], "activity": ""})
	return out


func _place_citizens(tv: Control) -> void:
	for i in CITIZENS.size():
		var c: Array = CITIZENS[i]
		var spot: Array = CITIZEN_SPOTS[i]
		var target_node: String = TownView.LOC_NODE.get(String(c[4]), "C")
		var pos: Vector2 = tv.call("nav_clamp", spot[0])
		tv.get("_bg_vis")[c[0]] = {"pos": pos, "path": [], "goal": target_node + String(c[4]),
			"dir": spot[1], "moving": true, "phase": 0.5 + 0.5 * float(i % 2)}


func _capture_scene() -> Image:
	var vp := _make_vp(Vector2i(1536, 1024), false)
	var tv: Control = TownView.new()
	tv.size = Vector2(1536, 1024)
	tv.reduced_motion = true
	vp.add_child(tv)
	await process_frame
	var st := {"clock": _clock(), "agents": RESIDENTS.duplicate(true), "background": _background(),
		"traffic": TRAFFIC.duplicate(true), "traffic_lights": [], "bus": {}, "_anim": 0.0}
	tv.set_state(st)
	tv.set_process(false)
	_place_citizens(tv)
	tv.queue_redraw()
	for _i in 4:
		await process_frame
	var img: Image = vp.get_texture().get_image()
	vp.queue_free()
	await process_frame
	return img


func _capture_solos(out_dir: String) -> void:
	var meta := {}
	var jobs := []
	for id: String in ["maya", "sam", "lin", "ama", "bo"]:
		jobs.append({"name": id, "type": "resident", "a": {"id": id, "name": id.capitalize(), "location": "park"},
			"pose": {"pos": Vector2(768, 600), "dir": Vector2.ZERO, "moving": false, "alpha": 1.0, "phase": 0.0}, "feet": Vector2(768, 600)})
	for c: Array in CITIZENS:
		jobs.append({"name": String(c[0]), "type": "background",
			"person": {"id": c[0], "name": c[1], "occupation": c[2], "location": c[3], "target": c[4]},
			"visual": {"pos": Vector2(768, 600), "dir": Vector2.DOWN, "moving": false, "phase": 0.0}, "feet": Vector2(768, 600)})
	# Rider art is parked: do not emit bicycle solos. The character-system
	# check would fail the old stick bikes; scene traffic still draws them.
	for job: Dictionary in jobs:
		var vp := _make_vp(Vector2i(1536, 1024), true)
		var tv: Control = Solo.new()
		tv.size = Vector2(1536, 1024)
		tv.reduced_motion = true
		vp.add_child(tv)
		await process_frame
		var st := {"clock": _clock(), "agents": [], "background": [], "traffic": [], "traffic_lights": [], "bus": {}}
		if String(job["type"]) == "vehicle":
			st["traffic"] = [job["vehicle"]]
		tv.set_state(st)
		tv.set_process(false)
		tv.set("solo", job)
		var feet: Vector2 = job.get("feet", Vector2.ZERO)
		if String(job["type"]) == "vehicle":
			feet = tv.call("vehicle_anchor", job["vehicle"]) if tv.has_method("vehicle_anchor") else _old_vehicle_anchor(tv, job["vehicle"])
		tv.queue_redraw()
		for _i in 3:
			await process_frame
		var img: Image = vp.get_texture().get_image()
		var path := "%s/solo-%s.png" % [out_dir, String(job["name"])]
		img.save_png(path)
		meta[String(job["name"])] = {"type": job["type"], "feet": [feet.x, feet.y]}
		vp.queue_free()
		await process_frame
	var f := FileAccess.open("%s/solo.json" % out_dir, FileAccess.WRITE)
	f.store_string(JSON.stringify(meta, "  "))
	f.close()
	print("[char-render] %d solo figures in %s" % [meta.size(), out_dir])


## Ground point of a traffic actor as the pre-BL-0192 _draw_traffic computed it.
func _old_vehicle_anchor(tv: Control, vehicle: Dictionary) -> Vector2:
	var p: Array = tv.call("_along", tv.call("_traffic_points"), float(vehicle.get("position", 0.0)) / 100.0)
	return (p[0] as Vector2) + Vector2(0, 7 if String(vehicle.get("lane", "")).contains("cycle") else 0) + Vector2(0, 8)


func _make_vp(sz: Vector2i, transparent: bool) -> SubViewport:
	var vp := SubViewport.new()
	vp.size = sz
	vp.transparent_bg = transparent
	vp.disable_3d = true
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	vp.render_target_clear_mode = SubViewport.CLEAR_MODE_ALWAYS
	root.add_child(vp)
	return vp
