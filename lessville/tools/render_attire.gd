extends SceneTree
## Headless Town / interior captures for BL-0148 step 3 attire cases.
##
## For each case Godot draws the real scene and exports what that draw used:
## the resolved frame, the Texture2D, its layers, rect and flip. A second
## transparent SubViewport renders that exact texture unflipped at native
## size, so the Python pixel check measures Godot output rather than a source
## PNG or a resized scene crop. Missing metadata or images fail the render.
const TownView = preload("res://scripts/lessville/town_view.gd")
const InteriorView = preload("res://scripts/lessville/interior_view.gd")
const Atmosphere = preload("res://scripts/lessville/world_atmosphere.gd")
const Attire = preload("res://scripts/lessville/attire.gd")


## Draws one texture at native size into a transparent viewport pass.
class CharPass extends Control:
	var tex: Texture2D

	func _draw() -> void:
		if tex == null:
			return
		draw_texture_rect(tex, Rect2(Vector2.ZERO, tex.get_size()), false)


var _cases: Array = []
var _out := ""
var _failures := 0


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	_out = OS.get_environment("LESSVILLE_ATTIRE_OUT")
	if _out.is_empty():
		push_error("LESSVILLE_ATTIRE_OUT must name an output directory")
		quit(1)
		return
	DirAccess.make_dir_recursive_absolute(_out)
	var mdl := Attire.model()
	_cases = mdl.get("cases", [])
	var only := OS.get_environment("LESSVILLE_ATTIRE_ONLY")
	var state_out := {}
	for c: Variant in _cases:
		var spec: Dictionary = c
		var cid := String(spec.get("id"))
		if only != "" and only != cid:
			continue
		var rec := await _capture_case(spec)
		state_out[cid] = rec
	var f := FileAccess.open("%s/outfit-state.json" % _out, FileAccess.WRITE)
	f.store_string(JSON.stringify({"cases": state_out}, "\t"))
	f.close()
	print("[attire-render] wrote %s (%d cases)" % [_out, state_out.size()])
	quit(1 if _failures > 0 else 0)


func _capture_case(spec: Dictionary) -> Dictionary:
	var cid := String(spec.get("id"))
	var view := String(spec.get("view", "interior"))
	var agent := _agent(spec)
	var clock := _clock(spec)
	var st := {"clock": clock, "agents": [agent], "background": [], "bus": {}}
	# Companion characters so home/cafe scenes feel inhabited for the gallery.
	if view == "interior" and String(agent.get("location")) == "home":
		if String(agent.get("id")) != "ama":
			st["agents"].append(_extra("ama", "home", "living", "Winding down", int(spec.get("minute", 0))))
		if String(agent.get("id")) != "sam":
			st["agents"].append(_extra("sam", "home", "dining", "Late dinner", int(spec.get("minute", 0))))
	if view == "interior" and String(agent.get("location")) == "cafe":
		if String(agent.get("id")) == "maya":
			st["agents"].append(_extra("bo", "cafe", "espresso", "Pulling espresso shots", int(spec.get("minute", 0)), "serving"))
		elif String(agent.get("id")) == "lin":
			st["agents"].append(_extra("maya", "cafe", "till", "Running the counter", int(spec.get("minute", 0))))
			st["agents"].append(_extra("bo", "cafe", "espresso", "Pulling espresso shots", int(spec.get("minute", 0)), "serving"))
	var rec := {"id": cid, "view": view, "character": String(agent.get("id"))}
	var captured: Dictionary
	if view == "town":
		captured = await _capture_town(st, agent)
	else:
		captured = await _capture_interior(String(agent.get("location")), st, agent)
	# The seat InteriorView bound the captured agent to on this draw, read from
	# its live placement table. The render checks require the pinned seat ids
	# instead of rebuilding the draw rect from the catalog.
	rec["seat_id"] = String(captured.get("seat_id", ""))
	var img: Image = captured.get("img")
	var meta: Dictionary = captured.get("character", {})
	var case_dir := "%s/%s" % [_out, cid]
	DirAccess.make_dir_recursive_absolute(case_dir)
	if img == null:
		_fail(cid, "no image (need an X11/OpenGL driver, not dummy headless)")
		return rec
	var view_rel := "%s/view.png" % cid
	var err := img.save_png("%s/%s" % [_out, view_rel])
	if err != OK:
		_fail(cid, "save_png %s -> %s" % [view_rel, error_string(err)])
	rec["view_png"] = view_rel
	# What the draw actually used. These are the layers and frame the checks
	# compare against the pinned config expectations.
	var layers: Variant = meta.get("layers")
	if not (layers is Dictionary):
		_fail(cid, "captured_character missing layers")
		layers = {}
	rec["layers"] = layers
	rec["frame"] = String(meta.get("frame", ""))
	rec["base_frame"] = String(meta.get("base_frame", ""))
	rec["flip"] = bool(meta.get("flip", false))
	if String(rec["frame"]) == "":
		_fail(cid, "captured_character missing drawn frame")
	var r: Rect2 = meta.get("rect", Rect2())
	rec["rect"] = [r.position.x, r.position.y, r.size.x, r.size.y]
	if r.size.x > 4.0 and r.size.y > 4.0:
		var pad := 20.0
		var cr := Rect2(r.position - Vector2(pad, pad), r.size + Vector2(pad, pad) * 2.0)
		cr = cr.intersection(Rect2(Vector2.ZERO, Vector2(img.get_width(), img.get_height())))
		if cr.size.x > 4.0 and cr.size.y > 4.0:
			var cropped := img.get_region(Rect2i(Vector2i(cr.position), Vector2i(cr.size)))
			cropped.resize(maxi(cropped.get_width() * 4, 8), maxi(cropped.get_height() * 4, 8), Image.INTERPOLATE_NEAREST)
			var crop_rel := "%s/crop@4x.png" % cid
			cropped.save_png("%s/%s" % [_out, crop_rel])
			rec["crop"] = crop_rel
	# The exact texture the draw selected, unflipped at native size before any
	# scene grade. The classifiers assume authored orientation; `flip` is
	# recorded above for review.
	var tex: Texture2D = meta.get("texture") as Texture2D
	if tex == null:
		_fail(cid, "captured_character missing texture for frame %s" % rec["frame"])
		return rec
	var pass_img: Image = await _character_pass(tex)
	if pass_img == null or pass_img.get_used_rect().size.x <= 0 or pass_img.get_used_rect().size.y <= 0:
		_fail(cid, "character pass is empty for frame %s" % rec["frame"])
		return rec
	var pass_rel := "%s/character.png" % cid
	var perr := pass_img.save_png("%s/%s" % [_out, pass_rel])
	if perr != OK:
		_fail(cid, "save_png %s -> %s" % [pass_rel, error_string(perr)])
	rec["character_png"] = pass_rel
	print("[attire-render] %s frame=%s flip=%s layers=%s" % [cid, rec.get("frame"), rec.get("flip"), rec.get("layers")])
	return rec


func _fail(cid: String, why: String) -> void:
	_failures += 1
	push_error("attire-render: %s %s" % [cid, why])
	print("[attire-render] %s FAILED %s" % [cid, why])


func _agent(spec: Dictionary) -> Dictionary:
	var a := Attire.agent_from_case(spec)
	var station := String(a.get("station"))
	a["pose"] = "seat" if station.contains("bench") or station.contains("table") or station == "dining" or station == "living" else "stand"
	# Town seating: park/bus_stop locations sit the agent.
	if station == "park_bench":
		a["location"] = "park"
		a["pose"] = "seat"
	elif station == "bus_bench":
		a["location"] = "bus_stop"
		a["pose"] = "seat"
	elif String(a.get("location")) == "town" and a.get("travel") is Dictionary:
		var tr: Dictionary = (a["travel"] as Dictionary).duplicate()
		# Travel windows must use the same absolute clock as state.clock.minute (day 2).
		var md := int(spec.get("minute", 0))
		var abs_min := 1440 + md
		if not tr.has("depart"):
			tr["depart"] = abs_min - 6
		if not tr.has("arrive"):
			tr["arrive"] = abs_min + 6
		a["travel"] = tr
		a["location"] = "transit"
	return a


func _extra(id: String, loc: String, station: String, act: String, minute: int, kind: String = "") -> Dictionary:
	return {"id": id, "name": id.capitalize(), "location": loc, "station": station, "activity": act, "activity_kind": kind, "travel": null, "minute": minute}


func _clock(spec: Dictionary) -> Dictionary:
	var clock := Attire.clock_from_case(spec)
	var snap: Dictionary = Atmosphere.snapshot(clock)
	if bool(snap.get("raining", false)):
		clock["raining"] = true
	clock["weather"] = String(snap.get("weather_kind", "clear"))
	return clock


func _capture_town(st: Dictionary, agent: Dictionary) -> Dictionary:
	var vp := _make_vp(Vector2i(1536, 1024))
	var tv: Control = TownView.new()
	tv.size = Vector2(1536, 1024)
	tv.reduced_motion = false
	tv.capture_character = String(agent.get("id"))
	vp.add_child(tv)
	await process_frame
	tv.set_state(st)
	if tv.has_method("set_debug_anim"):
		tv.call("set_debug_anim", 0.35)
	tv.queue_redraw()
	var meta: Dictionary = {}
	for _i in 10:
		await process_frame
		meta = tv.captured_character
	# Entering agents start transparent; give the draw time to show them.
	if meta.is_empty():
		for _i in 20:
			await process_frame
			meta = tv.captured_character
			if not meta.is_empty():
				break
	var img: Image = vp.get_texture().get_image()
	vp.queue_free()
	await process_frame
	return {"img": img, "character": meta}


func _capture_interior(loc: String, st: Dictionary, agent: Dictionary) -> Dictionary:
	var vp := _make_vp(Vector2i(768, 512))
	var iv: Control = InteriorView.new()
	iv.size = Vector2(768, 512)
	iv.capture_character = String(agent.get("id"))
	vp.add_child(iv)
	await process_frame
	iv.state = st
	iv.open(loc)
	iv.queue_redraw()
	var meta: Dictionary = {}
	for _i in 24:
		await process_frame
		meta = iv.captured_character
	# Entering agents start transparent; give the draw time to show them.
	if meta.is_empty():
		for _i in 36:
			await process_frame
			meta = iv.captured_character
			if not meta.is_empty():
				break
	var img: Image = vp.get_texture().get_image()
	# The seat the captured agent was placed on at capture time.
	var seat_id := ""
	var live: Variant = iv.get("_iv")
	if live is Dictionary:
		var stored: Variant = (live as Dictionary).get(String(agent.get("id")), null)
		if stored is Dictionary:
			seat_id = String((stored as Dictionary).get("seat_id", ""))
	vp.queue_free()
	await process_frame
	return {"img": img, "character": meta, "seat_id": seat_id}


## Render one texture into a transparent SubViewport at its native size.
## Integer 1:1 drawing (no scene tint, no flip) preserves the authored
## pixels the detectors expect.
func _character_pass(tex: Texture2D) -> Image:
	var sz := tex.get_size()
	var vp := SubViewport.new()
	vp.size = Vector2i(maxi(int(sz.x), 1), maxi(int(sz.y), 1))
	vp.transparent_bg = true
	vp.disable_3d = true
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	vp.render_target_clear_mode = SubViewport.CLEAR_MODE_ALWAYS
	root.add_child(vp)
	var drawer := CharPass.new()
	drawer.size = Vector2(vp.size)
	drawer.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	drawer.tex = tex
	vp.add_child(drawer)
	drawer.queue_redraw()
	for _i in 3:
		await process_frame
	var img: Image = vp.get_texture().get_image()
	vp.queue_free()
	await process_frame
	return img


func _make_vp(sz: Vector2i) -> SubViewport:
	var vp := SubViewport.new()
	vp.size = sz
	vp.transparent_bg = false
	vp.disable_3d = true
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	vp.render_target_clear_mode = SubViewport.CLEAR_MODE_ALWAYS
	root.add_child(vp)
	return vp
