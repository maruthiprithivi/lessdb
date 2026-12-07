extends SceneTree
## Render each catalog seat through the real TownView / InteriorView draw path and
## capture the sprite-only reference the seat check compares against. tools/ is
## excluded from playable exports. Reads <LESSVILLE_OUT>/seat-geometry.json and
## writes <LESSVILLE_OUT>/seat-render.json, <id>.png and <id>.sprite.png.
##
## xvfb-run godot --path . --display-driver x11 --rendering-driver opengl3 \
##   -s res://tools/render_seats.gd
##
## The scene crop is the actual view draw (background, character, furniture
## overlay and draw order). The .sprite.png crop re-renders the texture and rect
## the real draw reported, so the Python check can tell a visible body from one
## covered by furniture without predicting the scene.

const TownView = preload("res://scripts/lessville/town_view.gd")
const InteriorView = preload("res://scripts/lessville/interior_view.gd")
const Atmosphere = preload("res://scripts/lessville/world_atmosphere.gd")
const SeatCatalog = preload("res://scripts/lessville/seat_catalog.gd")

const PAD := 24
const REF_AGENT := "sam"
const SETTLE_FRAMES := 6


class RefDraw extends Control:
	var tex: Texture2D
	var tex_rect := Rect2()
	var flip := false
	var alpha := 1.0

	func _draw() -> void:
		if tex == null:
			return
		var sz := tex_rect.size
		var anchor := tex_rect.position + Vector2(sz.x * 0.5, sz.y)
		var tint := Color(1, 1, 1, alpha)
		if flip:
			draw_set_transform(anchor, 0.0, Vector2(-1, 1))
			draw_texture_rect(tex, Rect2(Vector2(-sz.x * 0.5, -sz.y), sz), false, tint)
			draw_set_transform(Vector2.ZERO)
		else:
			draw_texture_rect(tex, Rect2(anchor - Vector2(sz.x * 0.5, sz.y), sz), false, tint)


var _out := ""
var _seats := {}
var _views := {}


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	_out = OS.get_environment("LESSVILLE_OUT")
	if _out.is_empty():
		_out = ProjectSettings.globalize_path("res://out/seats")
	DirAccess.make_dir_recursive_absolute(_out)
	var geo_path := _out.path_join("seat-geometry.json")
	if not FileAccess.file_exists(geo_path):
		push_error("render_seats: %s is missing; run tools/export_seat_geometry.gd first" % geo_path)
		quit(1)
		return
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(geo_path))
	if not (parsed is Dictionary) or not ((parsed as Dictionary).get("seats") is Dictionary):
		push_error("render_seats: %s has no seats object" % geo_path)
		quit(1)
		return
	_seats = (parsed as Dictionary)["seats"]
	var only := OS.get_environment("LESSVILLE_SEAT_ONLY")
	var records := {}
	var errors := 0
	var ids: Array = _seats.keys()
	ids.sort()
	for sid: String in ids:
		if not only.is_empty() and only != sid:
			continue
		var rec := await _render_seat(sid, _seats[sid])
		records[sid] = rec
		if rec.has("error"):
			errors += 1
	var f := FileAccess.open(_out.path_join("seat-render.json"), FileAccess.WRITE)
	if f == null:
		push_error("render_seats: cannot write seat-render.json")
		quit(1)
		return
	f.store_string(JSON.stringify({"version": 1, "seats": records}, "\t"))
	f.close()
	print("[seat-render] wrote %s (%d seats, %d errors)" % [_out, records.size(), errors])
	quit(1 if errors > 0 else 0)


func _render_seat(sid: String, geo: Dictionary) -> Dictionary:
	var loc := String(geo.get("location", ""))
	var map := String(geo.get("map", ""))
	var entry := await _view_for(loc, map)
	var view: Control = entry["view"]
	var vp: SubViewport = entry["vp"]
	var ref_vp: SubViewport = entry["ref_vp"]
	var ref: RefDraw = entry["ref"]
	var image_size: Array = geo.get("image", [768, 512])
	var size := Vector2(float(image_size[0]), float(image_size[1]))
	var feet_data: Array = geo.get("feet", [0, 0])
	var feet := Vector2(float(feet_data[0]), float(feet_data[1]))
	var facing := String(geo.get("facing", "s"))
	var pose := String(geo.get("pose", "seat"))
	var fg_v: Variant = geo.get("fg")
	var fg_name := "" if fg_v == null else str(fg_v)
	var fg_front := -1.0
	if geo.get("fg_front_y") != null:
		fg_front = float(geo["fg_front_y"])
	# Clear midday (day 7, 12:30): darkness 0 and no rain, so the town grade is
	# the sky band above every seat (y < 56) and the lamp-head caps, none of which
	# intersect a seat rect. The guard below fails loudly if the schedule changes.
	var clock := {
		"minute": 6 * 1440 + 750,
		"day": 7,
		"minute_of_day": 750,
		"label": "12:30",
		"paused": true,
		"speed": 1,
	}
	var agent := {
		"id": REF_AGENT,
		"name": "Sam",
		"location": loc,
		"station": String(geo.get("station", "")),
		"activity": "",
		"pose": pose,
		"travel": null,
	}
	# InteriorView.present() only counts bus riders whose travel record says
	# mode=bus; without one the view paints the empty-bus notice over the legs
	# of middle seats. Keep the pinned seat pose and give the fixture a real,
	# clock-straddling bus window instead of changing runtime.
	if loc == "bus":
		var minute := int(clock["minute"])
		agent["travel"] = {
			"mode": "bus",
			"from": "bus_stop",
			"to": "school",
			"depart": minute - 2,
			"arrive": minute + 2,
		}
	var st := {"clock": clock, "agents": [agent], "background": [], "bus": {}}
	var snap: Dictionary = Atmosphere.snapshot(clock)
	if float(snap.get("darkness", 0.0)) > 0.0 or bool(snap.get("raining", false)) or String(snap.get("phase", "")) != "day":
		push_error("render_seats: clock is not a clear day; seat crops would include an unmodelled grade")
		return {"error": "clock grade"}
	var slot := _slot_for(sid, loc, String(geo.get("station", "")))
	if slot < 0:
		push_error("render_seats: %s is not in SeatCatalog.seats_at(%s, %s)" % [sid, loc, String(geo.get("station", ""))])
		return {"error": "seat not in station list"}
	view.capture_character = REF_AGENT
	if map == "town":
		var tv: Control = view
		tv.state = st
		tv.reduced_motion = true
		tv.selected = ""
		# Resolve through the same placement API the game uses. `index` is the
		# agent's station slot; it must select this seat without any filler actor.
		var placed: Dictionary = tv.agent_pose(agent, slot, float(clock["minute"]))
		if placed.is_empty() or not bool(placed.get("seated", false)):
			push_error("render_seats: %s could not be placed by TownView.agent_pose" % sid)
			return {"error": "town placement failed"}
		var placed_feet: Vector2 = placed.get("pos", Vector2.ZERO)
		if placed_feet.distance_to(feet) > 0.5:
			push_error("render_seats: %s placement feet %s != exported %s" % [sid, str(placed_feet), str(feet)])
			return {"error": "town placement differs from exported geometry"}
		tv._vis = {
			REF_AGENT: {
				"pos": placed_feet,
				"path": [],
				"dir": placed.get("dir", Vector2.DOWN),
				"moving": false,
				"alpha": 1.0,
				"phase": 0.0,
				"seated": true,
				"facing": String(placed.get("facing", facing)),
			}
		}
		tv.queue_redraw()
	else:
		var iv: Control = view
		iv.state = st
		iv.open(loc)
		# Preseed the station slot so station_spot resolves this exact seat.
		var taken := {}
		taken[String(geo.get("station", ""))] = slot
		var spot: Array = iv.station_spot(agent, taken)
		if spot.size() < 2:
			push_error("render_seats: %s could not be placed by InteriorView.station_spot" % sid)
			return {"error": "interior placement failed"}
		var placed_feet: Vector2 = spot[1]
		if placed_feet.distance_to(feet) > 0.5:
			push_error("render_seats: %s placement feet %s != exported %s" % [sid, str(placed_feet), str(feet)])
			return {"error": "interior placement differs from exported geometry"}
		var meta: Dictionary = spot[2] if spot.size() >= 3 and spot[2] is Dictionary else {}
		var placed_seat: Dictionary = meta.get("seat", {}) if meta.get("seat") is Dictionary else {}
		var seat_fg_v: Variant = placed_seat.get("fg")
		var seat_fg := "" if seat_fg_v == null else str(seat_fg_v)
		var seat_front := fg_front
		if placed_seat.get("fg_front_y") != null:
			seat_front = float(placed_seat["fg_front_y"])
		iv._iv = {
			REF_AGENT: {
				"pos": placed_feet,
				"target": placed_feet,
				"dir": Vector2.UP,
				"alpha": 1.0,
				"leaving": false,
				"moving": false,
				"pose": String(spot[0]),
				"facing": String(meta.get("facing", placed_seat.get("facing", facing))),
				"seat_id": String(placed_seat.get("id", sid)),
				"fg": seat_fg,
				"fg_front_y": seat_front,
			}
		}
		iv.queue_redraw()
	for _i in SETTLE_FRAMES:
		await process_frame
	var img: Image = vp.get_texture().get_image()
	var cap: Dictionary = view.captured_character
	if img == null or img.get_width() != int(size.x) or img.get_height() != int(size.y):
		var got := "null" if img == null else "%dx%d" % [img.get_width(), img.get_height()]
		push_error("render_seats: %s scene image %s != %dx%d" % [sid, got, int(size.x), int(size.y)])
		return {"error": "bad scene image"}
	if cap.is_empty():
		push_error("render_seats: %s was not captured by the real draw" % sid)
		return {"error": "no captured character"}
	var tex: Texture2D = cap.get("texture")
	if tex == null:
		push_error("render_seats: %s captured no texture" % sid)
		return {"error": "no captured texture"}
	ref.tex = tex
	ref.tex_rect = cap.get("rect", Rect2())
	ref.flip = bool(cap.get("flip", false))
	ref.alpha = float(cap.get("alpha", 1.0))
	ref.queue_redraw()
	for _i in 3:
		await process_frame
	var ref_img: Image = ref_vp.get_texture().get_image()
	if ref_img == null:
		push_error("render_seats: %s reference image missing" % sid)
		return {"error": "no reference image"}
	var rect: Rect2 = cap.get("rect", Rect2())
	var box := Rect2i(
		maxi(0, int(round(rect.position.x)) - PAD),
		maxi(0, int(round(rect.position.y)) - PAD),
		mini(img.get_width(), int(round(rect.end.x)) + PAD) - maxi(0, int(round(rect.position.x)) - PAD),
		mini(img.get_height(), int(round(rect.end.y)) + PAD) - maxi(0, int(round(rect.position.y)) - PAD)
	)
	if box.size.x <= 0 or box.size.y <= 0:
		push_error("render_seats: %s empty crop %s" % [sid, str(box)])
		return {"error": "empty crop"}
	var scene_path := _out.path_join("%s.png" % sid)
	var sprite_path := _out.path_join("%s.sprite.png" % sid)
	var scene_err := img.get_region(box).save_png(scene_path)
	var sprite_err := ref_img.get_region(box).save_png(sprite_path)
	if scene_err != OK or sprite_err != OK:
		push_error(
			"render_seats: %s save failed scene=%s sprite=%s"
			% [sid, error_string(scene_err), error_string(sprite_err)]
		)
		return {"error": "crop save failed"}
	var rec := {
		"id": sid,
		"frame": String(cap.get("frame", "")),
		"base_frame": String(cap.get("base_frame", "")),
		"texture_path": tex.resource_path,
		"rect": [rect.position.x, rect.position.y, rect.size.x, rect.size.y],
		"crop": [box.position.x, box.position.y, box.size.x, box.size.y],
		"flip": bool(cap.get("flip", false)),
		"alpha": float(cap.get("alpha", 1.0)),
		"layers": cap.get("layers", {}),
		"image": [img.get_width(), img.get_height()],
	}
	print("[seat-render] %s frame=%s flip=%s rect=%s" % [sid, rec["frame"], str(rec["flip"]), str(rect)])
	return rec


## Position of this seat in the catalog's own station order (seats_at sorts).
func _slot_for(sid: String, loc: String, station: String) -> int:
	var list: Array = SeatCatalog.seats_at(loc, station)
	for i in list.size():
		if String((list[i] as Dictionary).get("id", "")) == sid:
			return i
	return -1


func _view_for(loc: String, map: String) -> Dictionary:
	if _views.has(loc):
		return _views[loc]
	var size := Vector2i(1536, 1024) if map == "town" else Vector2i(768, 512)
	var vp := _make_vp(size, false)
	var view: Control
	if map == "town":
		view = TownView.new()
	else:
		view = InteriorView.new()
	view.size = Vector2(size)
	vp.add_child(view)
	view.set_process(false)
	await process_frame
	var ref_vp := _make_vp(size, true)
	var ref := RefDraw.new()
	ref.size = Vector2(size)
	# Same texture filter as the real view (both inherit the project default).
	ref.texture_filter = view.texture_filter
	ref_vp.add_child(ref)
	await process_frame
	var entry := {"view": view, "vp": vp, "ref_vp": ref_vp, "ref": ref}
	_views[loc] = entry
	return entry


func _make_vp(sz: Vector2i, transparent: bool) -> SubViewport:
	var vp := SubViewport.new()
	vp.size = sz
	vp.transparent_bg = transparent
	vp.disable_3d = true
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	vp.render_target_clear_mode = SubViewport.CLEAR_MODE_ALWAYS
	root.add_child(vp)
	return vp
