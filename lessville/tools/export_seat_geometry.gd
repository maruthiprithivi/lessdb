extends SceneTree
## Export the resolved seat geometry from SeatCatalog for the seat render checks.
## tools/ is excluded from playable exports. Writes <LESSVILLE_OUT>/seat-geometry.json.
##
## LESSVILLE_OUT=<dir> godot --headless --path . --no-header -s res://tools/export_seat_geometry.gd

const SeatCatalog = preload("res://scripts/lessville/seat_catalog.gd")
const OPP_DIR := {"n": "s", "s": "n", "e": "w", "w": "e"}


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var out_dir := OS.get_environment("LESSVILLE_OUT")
	if out_dir.is_empty():
		out_dir = ProjectSettings.globalize_path("res://out/seats")
	DirAccess.make_dir_recursive_absolute(out_dir)
	SeatCatalog.reload()
	var data: Dictionary = SeatCatalog.data()
	var overlays: Dictionary = {}
	if data.get("overlays") is Dictionary:
		overlays = data["overlays"]
	var seats := {}
	var duplicates := false
	for raw: Variant in SeatCatalog.seats():
		if not (raw is Dictionary):
			continue
		var seat: Dictionary = raw
		var sid := String(seat.get("id", ""))
		if sid.is_empty():
			continue
		var map := String(seat.get("map", ""))
		var view_size := Vector2i(1536, 1024) if map == "town" else Vector2i(768, 512)
		var hip: Vector2 = SeatCatalog.hip_of(seat)
		var feet: Vector2 = SeatCatalog.feet_from_hip(hip, seat)
		var rect: Rect2 = SeatCatalog.sprite_rect(seat)
		var facing := _derived_facing(seat, overlays)
		var rec := {
			"id": sid,
			"location": String(seat.get("location", "")),
			"map": map,
			"station": String(seat.get("station", "")),
			"index": int(seat.get("index", 0)),
			"pose": String(seat.get("pose", "seat")),
			"facing": String(seat.get("facing", "s")),
			"hip": [hip.x, hip.y],
			"feet": [feet.x, feet.y],
			"scale": SeatCatalog.draw_scale(seat),
			"sprite": [SeatCatalog.SPRITE.x, SeatCatalog.SPRITE.y],
			"rect": [rect.position.x, rect.position.y, rect.size.x, rect.size.y],
			"image": [view_size.x, view_size.y],
			"seat_surface": seat.get("seat_surface", {}),
			"legs_hidden": bool(seat.get("legs_hidden", false)),
			"fg": seat.get("fg"),
			"fg_front_y": seat.get("fg_front_y"),
			"expected_facing": facing.get("facing"),
			"facing_source": facing.get("source", ""),
			"facing_errors": facing.get("errors", []),
		}
		var fg_v: Variant = seat.get("fg")
		var fg_name := "" if fg_v == null else str(fg_v)
		var fg_path := "res://assets/game/seats/fg/%s.png" % fg_name
		var fg_exists := not fg_name.is_empty() and FileAccess.file_exists(fg_path)
		rec["fg_exists"] = fg_exists
		if fg_exists:
			var img := Image.load_from_file(ProjectSettings.globalize_path(fg_path))
			if img != null and not img.is_empty():
				rec["fg_size"] = [img.get_width(), img.get_height()]
			else:
				rec["fg_size"] = []
		else:
			rec["fg_size"] = []
		if seats.has(sid):
			push_error("export_seat_geometry: duplicate seat id %s" % sid)
			duplicates = true
			continue
		seats[sid] = rec
	if duplicates:
		quit(1)
		return
	var path := out_dir.path_join("seat-geometry.json")
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		push_error("export_seat_geometry: cannot write %s" % path)
		quit(1)
		return
	f.store_string(JSON.stringify({"version": 1, "seats": seats}, "\t"))
	f.close()
	print("[seat-geometry] wrote %s (%d seats)" % [path, seats.size()])
	quit(0)


func _derived_facing(seat: Dictionary, overlays: Dictionary) -> Dictionary:
	var sid := String(seat.get("id", ""))
	var errors: Array = []
	var derived := ""
	var source := ""
	var back_v: Variant = seat.get("chair_back")
	var faces_v: Variant = seat.get("faces_furniture")
	var open_v: Variant = seat.get("open_side")
	if back_v != null:
		var back := str(back_v)
		if not OPP_DIR.has(back):
			errors.append("%s: chair_back=%s is not n/e/s/w" % [sid, back])
			return {"facing": null, "source": "invalid chair_back", "errors": errors}
		derived = String(OPP_DIR[back])
		source = "opposite chair_back=%s" % back
	if faces_v != null:
		var fc := _furniture_centroid(faces_v, overlays)
		if not bool(fc.get("ok", false)):
			errors.append("%s: cannot derive facing from faces_furniture=%s: %s" % [sid, str(faces_v), String(fc.get("error", ""))])
			return {
				"facing": (null if derived.is_empty() else derived),
				"source": (source if not source.is_empty() else "faces_furniture error"),
				"errors": errors,
			}
		var centroid: Vector2 = fc["centroid"]
		var hip: Vector2 = SeatCatalog.hip_of(seat)
		var toward := _cardinal_toward(hip, centroid)
		if toward.is_empty():
			errors.append("%s: cannot derive facing from faces_furniture=%s: hip coincides with furniture centroid" % [sid, str(faces_v)])
			return {
				"facing": (null if derived.is_empty() else derived),
				"source": (source if not source.is_empty() else "faces_furniture error"),
				"errors": errors,
			}
		if not derived.is_empty() and toward != derived:
			errors.append(
				"%s: chair_back implies facing=%s but faces_furniture=%s (centroid %.1f,%.1f) implies %s"
				% [sid, derived, str(faces_v), centroid.x, centroid.y, toward]
			)
		if derived.is_empty():
			derived = toward
			source = "toward faces_furniture=%s centroid=(%.1f,%.1f)" % [str(faces_v), centroid.x, centroid.y]
		else:
			source = "opposite chair_back=%s, agrees with faces_furniture=%s" % [str(back_v), str(faces_v)]
	if derived.is_empty() and open_v != null:
		var open_side := str(open_v)
		if not OPP_DIR.has(open_side):
			errors.append("%s: open_side=%s is not n/e/s/w" % [sid, open_side])
			return {"facing": null, "source": "invalid open_side", "errors": errors}
		derived = open_side
		source = "open_side=%s (backless furniture)" % open_side
	if derived.is_empty():
		errors.append("%s: no facing derivation (need chair_back, faces_furniture, or open_side)" % sid)
		return {"facing": null, "source": "missing derivation", "errors": errors}
	return {"facing": derived, "source": source, "errors": errors}


func _furniture_centroid(ref: Variant, overlays: Dictionary) -> Dictionary:
	if ref is String:
		var name := String(ref)
		if not overlays.has(name):
			return {"ok": false, "error": "faces_furniture overlay %s is not in the catalog" % name}
		return _overlay_centroid(overlays[name])
	if ref is Dictionary:
		var geometry: Dictionary = ref
		if geometry.get("centroid") is Array:
			var c: Array = geometry["centroid"]
			if c.size() >= 2:
				return {"ok": true, "centroid": Vector2(float(c[0]), float(c[1]))}
		return _overlay_centroid(geometry)
	return {"ok": false, "error": "faces_furniture must be an overlay id or geometry"}


func _overlay_centroid(overlay: Dictionary) -> Dictionary:
	if overlay.get("ellipse") is Array:
		var e: Array = overlay["ellipse"]
		if e.size() >= 2:
			return {"ok": true, "centroid": Vector2(float(e[0]), float(e[1]))}
	var xs: Array = []
	var ys: Array = []
	var polys: Variant = overlay.get("polygons")
	if polys is Array:
		for poly: Variant in polys:
			if not (poly is Array):
				continue
			var poly_points: Array = poly
			for point: Variant in poly_points:
				if point is Array and (point as Array).size() >= 2:
					xs.append(float(point[0]))
					ys.append(float(point[1]))
	if xs.is_empty():
		return {"ok": false, "error": "overlay has no ellipse or polygons"}
	var sx := 0.0
	for v: Variant in xs:
		sx += float(v)
	var sy := 0.0
	for v: Variant in ys:
		sy += float(v)
	return {"ok": true, "centroid": Vector2(sx / xs.size(), sy / ys.size())}


func _cardinal_toward(hip: Vector2, dest: Vector2) -> String:
	var dx := dest.x - hip.x
	var dy := dest.y - hip.y
	if dx == 0.0 and dy == 0.0:
		return ""
	if absf(dx) >= absf(dy):
		return "e" if dx > 0.0 else "w"
	return "s" if dy > 0.0 else "n"
