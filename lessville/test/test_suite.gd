extends Node
## Lessville source checks: drive the real main scene with a recorded service snapshot,
## and, when the native LessDB service is reachable locally, read its live state.

const TownView = preload("res://scripts/lessville/town_view.gd")
const InteriorView = preload("res://scripts/lessville/interior_view.gd")
const SeatCatalog = preload("res://scripts/lessville/seat_catalog.gd")
const CrossingSim = preload("res://test/crossing_sim.gd")
const Api = preload("res://scripts/lessville/api_client.gd")
const SecurityModel = preload("res://scripts/lessville/security_lab_model.gd")
const SECURITY_FIXTURE := "res://test/fixtures/security_state.json"
const EXPECTED_FAILURES := 6
const WALKER_LIMITATION := "BL-0148 H/C-D-F single-lane wait, pending owner decision; see docs/MAINLINE-MERGE-NOTES.md"

var _failures := PackedStringArray()
var _checks := 0
var _expected_failures := 0


func _ready() -> void:
	call_deferred("_run")


func _run() -> void:
	_test_assets()
	_test_routing()
	_test_realism()
	_test_seating()
	await _test_main_scene()
	_test_security_model_and_projection()
	_test_security_observer_routes()
	if OS.get_environment("LESSVILLE_CHECK_OFFLINE") == "1":
		print("[lessville-tests] live service probe not run in offline check")
	else:
		await _test_live_service()
	_test_facing_matches_heading()
	_test_pedestrians_stay_on_nav()
	_test_bus_route_and_dwell()
	_test_crossing_overlap_and_progress()
	_test_atmosphere()
	_test_attire()
	_test_mutation_seat_geometry()
	_test_mutation_attire_layers()
	_test_mutation_atmosphere_frame()
	_test_security_render()
	_test_terrace_visible()
	_test_lin_profile_hair()
	_test_terrace_sitter_layers()
	_test_character_system()
	_test_office_bed()
	_test_office_bed_patch()
	_test_office_bed_a3()
	_test_office_bed_known_limitations()
	if not _failures.is_empty():
		for f in _failures:
			push_error("[lessville-tests] " + f)
		print("[lessville-tests] FAIL: %d of %d (%d expected failures)" % [_failures.size(), _checks, _expected_failures])
		get_tree().quit(1)
	elif _expected_failures != EXPECTED_FAILURES:
		print("[lessville-tests] FAIL: expected exactly %d known-limitation failures, got %d of %d" % [EXPECTED_FAILURES, _expected_failures, _checks])
		get_tree().quit(1)
	else:
		print("[lessville-tests] PASS: %d checks (%d expected failures)" % [_checks, _expected_failures])
		get_tree().quit(0)


func _check(cond: bool, what: String) -> void:
	_checks += 1
	if not cond:
		_failures.append(what)


## ---- per-test case reporting -------------------------------------------------
## The suite keeps its aggregate PASS/FAIL summary, and each BL-0148
## case also prints its own result line. Known limitations are strict xfails.
func _begin_case(name: String) -> Dictionary:
	return {"name": name, "fails": []}


func _expect(case: Dictionary, cond: bool, what: String) -> void:
	_checks += 1
	if not cond:
		(case["fails"] as Array).append(what)
		_failures.append("%s: %s" % [case["name"], what])


func _expect_xfail(case: Dictionary, cond: bool, what: String, reference: String) -> void:
	if cond:
		_expect(case, false, "XPASS %s; remove the expected failure (%s)" % [what, reference])
	else:
		_checks += 1
		_expected_failures += 1
		case["xfail"] = "%s; %s" % [what, reference]


func _end_case(case: Dictionary) -> void:
	var fails: Array = case["fails"]
	if not fails.is_empty():
		print("[lessville-tests] FAIL: %s — %s" % [case["name"], fails[0]])
	elif case.has("xfail"):
		print("[lessville-tests] XFAIL: %s — %s" % [case["name"], case["xfail"]])
	else:
		print("[lessville-tests] PASS: %s" % case["name"])


func _test_assets() -> void:
	for id in ["maya", "sam", "lin", "ama", "bo", "mochi"]:
		for i in 4:
			_check(load("res://assets/game/characters/%s_%d.png" % [id, i]) is Texture2D, "frame %s_%d" % [id, i])
	for loc in ["town", "home", "office", "cafe", "grocery", "school", "gym", "trail"]:
		_check(load("res://assets/game/locations/%s.png" % loc) is Texture2D, "location " + loc)
	_check(load("res://assets/game/props/bus.png") is Texture2D, "bus sprite")
	var cfg: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://config/lessville.json"))
	_check(cfg is Dictionary and String(cfg.get("api_base", "")).begins_with("http"), "api base configured")


func _test_routing() -> void:
	var tv: Control = TownView.new()
	tv.size = Vector2(1024, 683)
	add_child(tv)
	var p: Array = tv._path("A", "J")
	_check(p.size() >= 3, "home→café route follows sidewalks")
	_check(not p.is_empty() and (p[0] as Vector2) == TownView.NODES["A"] and (p[-1] as Vector2) == TownView.NODES["J"], "route endpoints")
	var walker := {"id": "lin", "location": "transit", "travel": {"from": "home", "to": "cafe", "depart": 100, "arrive": 108, "mode": "walk"}}
	var mid: Dictionary = tv.agent_pose(walker, 0, 104.0)
	_check(not mid.is_empty() and bool(mid.get("moving", false)), "walking agent is drawn and moving")
	var end: Dictionary = tv.agent_pose(walker, 0, 200.0)
	_check(not end.is_empty() and (end["pos"] as Vector2).distance_to(TownView.NODES["J"]) < 1.0, "walk ends at café door")
	_check(tv.agent_pose({"id": "sam", "location": "office"}, 1, 0.0).is_empty(), "indoor agent hidden on map")
	_check(tv.agent_pose({"id": "lin", "location": "transit", "travel": {"from": "bus_stop", "to": "school", "depart": 0, "arrive": 15, "mode": "bus"}}, 0, 5.0).is_empty(), "bus rider hidden")
	_check(not tv.agent_pose({"id": "ama", "location": "park"}, 3, 0.0).is_empty(), "outdoor agent drawn")
	# Smoothed walker: starts hidden at home, fades in at the door, walks the sidewalk, fades into the café.
	var st := {"clock": {"minute": 100, "paused": false, "speed": 1}, "agents": [{"id": "lin", "location": "home", "travel": null}]}
	tv.set_state(st)
	tv._update_walkers(0.016)
	_check(tv.visual_pose("lin").is_empty(), "indoor walker starts hidden")
	st["agents"] = [walker]
	tv.set_state(st)
	var last := Vector2(TownView.NODES["A"])
	var max_step := 0.0
	var saw_visible := false
	for f in 900:
		tv._update_walkers(1.0 / 60.0)
		var vp: Dictionary = tv.visual_pose("lin")
		if not vp.is_empty():
			saw_visible = true
			max_step = maxf(max_step, (vp["pos"] as Vector2).distance_to(last))
			last = vp["pos"]
	_check(saw_visible and max_step < 8.0, "walker moves continuously (max %.1f px/frame)" % max_step)
	st["agents"] = [{"id": "lin", "location": "cafe", "travel": null}]
	tv.set_state(st)
	for f in 600:
		tv._update_walkers(1.0 / 60.0)
	_check(tv.visual_pose("lin").is_empty() and last.distance_to(TownView.NODES["J"]) < 2.0, "walker reaches café door then fades inside")
	tv.queue_free()


func _test_realism() -> void:
	# Office: only Sam is in the served state; he sits on the center stool, not mid-room.
	var iv := InteriorView.new()
	iv.size = Vector2(768, 512)
	add_child(iv)
	iv.state = {
		"clock": {"minute": 1072, "day": 110, "minute_of_day": 1072, "label": "17:52", "paused": true, "speed": 1},
		"agents": [
			{"id": "maya", "location": "cafe", "station": "till", "travel": null},
			{"id": "sam", "name": "Sam", "location": "office", "station": "desk", "pose": "type", "activity_kind": "typing", "activity": "Working on the quarterly report", "travel": null},
			{"id": "lin", "location": "gym", "station": "workout", "travel": null},
			{"id": "ama", "location": "home", "station": "kitchen", "travel": null},
			{"id": "bo", "location": "away", "station": "offmap", "travel": null},
		],
	}
	iv.open("office")
	iv._update(0.0)
	var office_here: Array = iv.present()
	_check(office_here.size() == 1 and String(office_here[0].get("id")) == "sam", "office draws only Sam from state")
	_check(iv._iv.keys().size() == 1 and bool(iv._iv.has("sam")), "office has no phantom bodies")
	var desk: Array = iv.station_spot(office_here[0], {})
	var center: Dictionary = SeatCatalog.seat_by_id("office.desk.center")
	var center_feet: Vector2 = SeatCatalog.feet_from_hip(SeatCatalog.hip_of(center), center)
	_check(String(desk[0]) == "type" and (desk[1] as Vector2).distance_to(center_feet) < 8.0, "Sam is seated on the center office stool")
	var sam_hip: Vector2 = SeatCatalog.hip_from_feet(iv._iv["sam"]["pos"] as Vector2, center)
	_check(SeatCatalog.hip_in_seat(sam_hip, center), "Sam's hip anchor falls inside the center stool mask")
	# Missing frame holds the last real sprite instead of going blank.
	_check(iv._resolve_frame("sam", "sam_typing_0") == "sam_typing_0", "known frame is used")
	var held: String = iv._resolve_frame("sam", "sam_does_not_exist")
	_check(held == "sam_typing_0", "missing frame holds the last real pose")

	# Cafe: on first open, Maya and Bo start at their stations (not mid-floor from the door).
	# Baristas stay behind the counter; customers stay in the queue.
	iv.state = {
		"clock": {"minute": 464, "day": 111, "minute_of_day": 464, "label": "07:44", "paused": true, "speed": 1},
		"agents": [
			{"id": "maya", "name": "Maya", "title": "Owner", "location": "cafe", "station": "till", "pose": "talk", "activity_kind": "serving", "activity": "Running the counter", "travel": null},
			{"id": "sam", "location": "home", "station": "living", "travel": null},
			{"id": "lin", "location": "transit", "station": "street", "travel": null},
			{"id": "ama", "location": "park", "station": "fountain", "travel": null},
			{"id": "bo", "name": "Bo", "title": "Barista", "location": "cafe", "station": "espresso", "pose": "cook", "activity_kind": "serving", "activity": "Pulling espresso shots", "travel": null},
		],
	}
	iv.open("cafe")
	iv._update(0.0)
	_check(iv.present().size() == 2, "cafe present is Maya and Bo")
	_check((iv._iv["maya"]["pos"] as Vector2).distance_to(Vector2(610, 152)) < 1.0, "Maya starts at the till, behind the counter")
	_check((iv._iv["bo"]["pos"] as Vector2).distance_to(Vector2(520, 148)) < 1.0, "Bo starts at the espresso machine, not on the floor")
	var qtaken := {}
	var queued: Array = iv.station_spot({"id": "sam", "title": "Analyst", "location": "cafe", "station": "queue"}, qtaken)
	_check(String(queued[0]) == "stand" and (queued[1] as Vector2).y >= 280.0, "customers queue in front of the counter")
	var misplaced: Array = iv.station_spot({"id": "bo", "title": "Barista", "location": "cafe", "station": "queue", "activity": "Pulling espresso shots", "activity_kind": "cook"}, {})
	_check((misplaced[1] as Vector2).y < 200.0, "barista assigned to the queue is kept behind the counter")
	iv.queue_free()

	# Transit without a travel record (v47 patched shape) is visible on the street.
	var tv := TownView.new()
	tv.size = Vector2(1024, 683)
	add_child(tv)
	var commuter := {"id": "lin", "name": "Lin", "location": "transit", "station": "street", "pose": "walk_side", "activity_kind": "commuting", "activity": "Walking to the dorm bus stop"}
	var street: Dictionary = tv.agent_pose(commuter, 2, 464.0)
	_check(not street.is_empty() and bool(street.get("moving", false)), "transit agent without travel is drawn on the street")
	var at_home: Dictionary = tv.agent_pose({"id": "sam", "location": "home", "station": "living"}, 1, 464.0)
	_check(at_home.is_empty(), "indoor agent still hidden on the map")
	tv.set_state({"clock": {"minute": 464, "paused": false, "speed": 1}, "agents": [commuter]})
	tv._update_walkers(0.016)
	var vis: Dictionary = tv.visual_pose("lin")
	_check(not vis.is_empty() and float(vis.get("alpha", 0.0)) > 0.5, "transit walker is visible after update")
	# Held pose: a missing walk frame falls back to a real standing sprite, never a null texture.
	var held_key: String = tv._hands_key("lin", "lin_missing_frame", "free", "")
	_check(held_key == "lin_missing_frame" or tv._tex.has(held_key), "hands-key does not invent a blank frame")
	# Mid-travel snapshot: agent is still location=transit, so they stay visible even if close to arrival.
	var mid_travel := {"id": "lin", "name": "Lin", "location": "transit", "station": "street", "pose": "walk_side", "activity_kind": "commuting", "activity": "Heading to Less Café", "travel": {"from": "bus_stop", "to": "cafe", "depart": 157440, "arrive": 157444, "mode": "walk"}}
	var midp: Dictionary = tv.agent_pose(mid_travel, 2, 157443.0)
	_check(not midp.is_empty() and bool(midp.get("moving", false)), "mid-travel commuter has a street pose")
	tv.set_state({"clock": {"minute": 157443, "paused": true, "speed": 1}, "agents": [mid_travel]})
	tv._update_walkers(0.016)
	tv._update_walkers(1.0)
	var midv: Dictionary = tv.visual_pose("lin")
	_check(not midv.is_empty() and float(midv.get("alpha", 0.0)) > 0.5, "mid-travel commuter stays visible while state says transit")
	tv.queue_free()


func _test_seating() -> void:
	SeatCatalog.reload()
	var all: Array = SeatCatalog.seats()
	_check(all.size() >= 20, "seat catalog lists every scene's seats")
	var locs := {}
	var seen := {}
	for s: Dictionary in all:
		var id := String(s.get("id"))
		_check(not seen.has(id), "unique seat id " + id)
		seen[id] = true
		var loc := String(s.get("location"))
		locs[loc] = true
		_check(SeatCatalog.hip_in_seat(SeatCatalog.hip_of(s), s), "hip is inside the mask for " + id)
		var feet := SeatCatalog.feet_from_hip(SeatCatalog.hip_of(s), s)
		_check(SeatCatalog.hip_from_feet(feet, s).distance_to(SeatCatalog.hip_of(s)) < 0.01, "feet/hip convert for " + id)
	for loc: String in ["office", "home", "cafe", "school", "bus", "gym", "trail", "town"]:
		_check(bool(locs.get(loc, false)), "catalog includes seats for " + loc)
	# InteriorView assigns feet that put the hip on the mask, for every office desk.
	var iv := InteriorView.new()
	iv.size = Vector2(768, 512)
	add_child(iv)
	iv.open("office")
	var taken := {}
	for i in 3:
		var spot: Array = iv.station_spot({"id": "sam", "location": "office", "station": "desk"}, taken)
		_check(String(spot[0]) == "type", "office desk slot %d is a type seat" % i)
		var meta: Dictionary = spot[2] if spot.size() >= 3 and spot[2] is Dictionary else {}
		var seat: Dictionary = meta.get("seat", {})
		_check(not seat.is_empty() and SeatCatalog.hip_in_seat(SeatCatalog.hip_from_feet(spot[1], seat), seat), "office desk slot %d hip is on the chair" % i)
	# Rendered-crop check on the Godot-exported geometry and fresh captures.
	var py := _python()
	var script := ProjectSettings.globalize_path("res://tools/check_seat_render.py")
	var out := []
	var code := OS.execute(py, PackedStringArray([script, "--dir", _artifact_path("seats")]), out, true, true)
	for line: String in out:
		print(line)
	_check(code == 0, "headless seat render check exits 0")
	iv.queue_free()


func _fixture() -> Dictionary:
	return {
		"generation": 1,
		"clock": {"minute": 499, "day": 1, "minute_of_day": 499, "label": "08:19", "paused": false, "speed": 2, "raining": true},
		"agents": [
			{"id": "maya", "name": "Maya", "title": "Owner", "location": "cafe", "place": "Less Café", "activity": "Counter", "travel": null, "bubble": {"text": "Want us to remember your usual?", "kind": "say", "until": 510}},
			{"id": "sam", "name": "Sam", "title": "Analyst", "location": "office", "place": "Office", "activity": "Report", "travel": null},
			{"id": "lin", "name": "Lin", "title": "Student", "location": "transit", "place": "On the way", "activity": "Walking", "travel": {"from": "bus_stop", "to": "cafe", "depart": 495, "arrive": 503, "mode": "walk"}},
			{"id": "ama", "name": "Ama", "title": "Parent", "location": "grocery", "place": "FreshMart", "activity": "Shopping", "travel": null},
			{"id": "bo", "name": "Bo", "title": "Barista", "location": "cafe", "place": "Less Café", "activity": "Espresso", "travel": null},
		],
		"bus": {"arrived": {"scheduled": 480, "at": 495}, "next": {"scheduled": 500, "delay": 0}},
		"feed": [
			{"seq": 2, "minute": 499, "kind": "memory", "actor": "lin", "title": "Lin remembers", "detail": "Usual order: oat latte.", "refs": ["mem:12"], "scope": "cafe-regulars"},
			{"seq": 1, "minute": 495, "kind": "message", "actor": "lin", "title": "Lin → #neighborhood", "detail": "Bus is late.", "refs": ["msg:4"], "scope": "neighborhood"},
		],
		"sql": [{"id": 9, "sim_minute": 499, "actor": "lin", "purpose": "store memory", "sql": "INSERT INTO lv_memories VALUES (12)", "rows": 1, "micros": 120, "ok": true}],
		"statements": 99,
	}


func _test_main_scene() -> void:
	var main: Control = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	if OS.get_environment("LESSVILLE_CHECK_OFFLINE") == "1":
		main.api = Api.new()
		main.api.requests_enabled = false
	add_child(main)
	await get_tree().process_frame
	main.api.stop_polling()
	_check(bool(main.title_layer.visible) and not bool(main.game_layer.visible), "boots to title")
	main.start_btn.emit_signal("pressed")
	_check(bool(main.game_layer.visible), "Enter shows the town")
	main._on_state(_fixture())
	_check(main.clock_lbl.text == "08:19" and main.day_lbl.text == "Day 1", "clock from service state")
	_check("Rain" in String(main.weather_lbl.text), "weather shown")
	_check(String(main.place_cards["grocery"].text) == "Ama", "off-map place lists occupants")
	_check(bool(main.speed_btns[2].button_pressed) and not bool(main.speed_btns[1].button_pressed), "speed reflects service")
	_check(main.content.get_child_count() >= 3, "story feed rendered")
	_check(not main.town.agent_pose(main._agent("lin"), 2, 499.0).is_empty(), "Lin walking on map")
	main._select_agent("bo")
	_check(main.tab == "mind" and main.selected == "bo" and main.town.selected == "bo", "selecting agent opens Mind")
	main._on_reply("agent", true, {"agent": "bo", "visible": [{"id": 8, "owner": "bo", "kind": "contextual", "scope": "cafe-staff", "content": "Oat milk is out", "sim_minute": 450, "expires_at": -1}], "hidden": 3, "decisions": [], "conversation": [], "scopes": [{"scope": "cafe-staff"}]})
	var text := _collect_text(main.content)
	_check("Oat milk is out" in text and "3 other rows" in text, "Mind shows recall and hidden count")
	main._open_place("cafe")
	_check(bool(main.interior_layer.visible) and main.interior.present().size() == 2, "café close-up shows Maya and Bo")
	main._open_memory(12)
	_check(bool(main.modal_layer.visible), "provenance modal opens")
	main._on_reply("memory", true, {"memory": {"id": 12, "owner": "lin", "kind": "permanent", "scope": "cafe-regulars", "content": "Usual order: oat latte, less sweet.", "sim_minute": 499, "expires_at": -1, "source_kind": "message", "source_id": 5},
		"source": [{"id": 5, "sender": "maya", "body": "Want us to remember your usual?"}], "readers": [{"agent": "bo"}, {"agent": "maya"}],
		"used_by": [{"sim_minute": 1924, "agent": "bo", "action": "Serve the usual", "explanation": "Recalled memory #12", "policy": "bo.usual v1"}]})
	var mt := _collect_text(main.modal_body)
	_check("Usual order" in mt and "Serve the usual" in mt and "Bo" in mt, "provenance lists source, readers and effect")
	main.modal_layer.visible = false
	main._set_tab("db")
	_check("INSERT INTO lv_memories" in _collect_text(main.content), "LessDB live lists SQL")
	main._on_reply("boundaries", true, {"native": [["Persistent rows", "x"]], "application": [["Scopes", "y"]], "open": ["Native tenant isolation"]})
	main._set_tab("truth")
	var tt := _collect_text(main.content)
	_check("Persistent rows" in tt and "Native tenant isolation" in tt, "Truth separates native/app/open")
	_test_security_tab(main)
	main.queue_free()
	await get_tree().process_frame


func _test_security_tab(main: Control) -> void:
	var case := _begin_case("Security tab displays observer state")
	var fixture: Variant = JSON.parse_string(FileAccess.get_file_as_string(SECURITY_FIXTURE))
	if not fixture is Dictionary:
		_expect(case, false, "Security Lab fixture loads")
		_end_case(case)
		return
	var responses: Dictionary = fixture["fixture"]
	(main.tab_btns["security"] as Button).pressed.emit()
	if OS.get_environment("LESSVILLE_CHECK_OFFLINE") == "1":
		_expect(case, "Backend not reachable" in _collect_text(main.content), "offline tab reports unreachable without fixture data")
	main.api.security_snapshot_received.emit(fixture, responses["tables"])
	var text := _collect_text(main.content)
	_expect(case, "four kinds of not-knowing" in text and "Unknown unknown · current" in text, "header and active knowledge quadrant")
	_expect(case, "Fixture actor A · Trust: 73" in text and "fixture:review" in text, "actor trust and visibility")
	_expect(case, "Tick 8" in text and "danger:fixture" in text and "fixture:row-d" in text and "typed=lessdb-security-assessment/v1" in text, "threat path, evidence and typed assessment")
	_expect(case, "content taint: ON" in text and "least privilege: OFF" in text, "both guardrail states")
	_expect(case, "LessDB events: 27 · LessDB decisions: 13 · State rows: 16" in text and "Fixture boundary: application evidence only." in text, "actual counts and backend boundary")
	_expect(case, "Which fixture check is missing?" in text and "fixture-proposal" in text and "Requires approval: true · Auto-apply: false" in text, "questions and approval-gated proposal")
	_expect(case, "Literal <sample> & [b]not markup[/b]." in text and "not mutation controls" in text, "plain evidence text and observer boundary")
	main.api.security_snapshot_received.emit(responses["empty"], responses["empty_tables"])
	var empty := _collect_text(main.content)
	_expect(case, "Waiting for the first scenario step" in empty and "No policy proposals yet" in empty and "LessDB events: 0" in empty, "valid empty state renders without stale values")
	main.api.security_snapshot_received.emit(responses["error"], responses["tables"])
	var offline := _collect_text(main.content)
	_expect(case, "Backend not reachable" in offline and not ("LessDB events:" in offline or "Fixture actor A" in offline), "error clears scenario data rather than fabricating rows")
	_end_case(case)


func _test_security_model_and_projection() -> void:
	var case := _begin_case("Security Lab view model and capture projection")
	var fixture: Variant = JSON.parse_string(FileAccess.get_file_as_string(SECURITY_FIXTURE))
	if not fixture is Dictionary:
		_expect(case, false, "Security Lab fixture loads")
		_end_case(case)
		return
	var responses: Dictionary = fixture["fixture"]
	var view := SecurityModel.build(fixture, responses["tables"])
	_expect(case, view.get("status") == SecurityModel.RUNNING and view.get("tick") == 8, "reads the endpoint response")
	var events: Array = view.get("events", [])
	_expect(case, events.map(func(event: Dictionary) -> Variant: return event["verdict_class"]) == ["danger", "blocked", "held", "held"], "events newest first with verdict colour classes")
	_expect(case, view.get("counts") == {"events": 27, "decisions": 13, "state_rows": 16}, "persisted counts come from table totals, not scenario history length")
	_expect(case, SecurityModel.build(fixture, {}).get("status") == SecurityModel.UNREACHABLE, "missing table data is not zero counts")
	_expect(case, SecurityModel.build(responses["error"], responses["tables"]) == {"status": SecurityModel.UNREACHABLE}, "error has no scenario data")
	var world := SecurityModel.world_from_response(fixture)
	var projection := SecurityModel.projection(world)
	_expect(case, projection == {
		"tick": 8, "quadrant": "unknown-unknown", "trust": {"fixture-a": 73, "fixture-b": 41},
		"open_questions": 1, "events": 4, "last_verdict": "danger:fixture",
		"last_assessment_schema": "lessdb-security-assessment/v1", "policy_proposals": 1,
		"last_policy_proposal": {"proposal_id": "fixture-proposal", "policy_version": "fixture-v2", "state": "Candidate", "requires_approval": true, "auto_apply": false},
	}, "capture preserves legacy projection keys, counts, trust and proposal flags")
	var empty := SecurityModel.projection(SecurityModel.world_from_response(responses["empty"]))
	_expect(case, empty["events"] == 0 and empty["last_verdict"] == null and empty["last_policy_proposal"] == null, "empty projection has null last records")
	var quadrants: Array = ["Known known", "Known unknown", "Unknown known", "Unknown unknown"]
	for event: Dictionary in fixture["world"]["events"]:
		var next: Dictionary = fixture.duplicate()
		var next_world: Dictionary = world.duplicate()
		next_world["quadrant"] = event["quadrant"]
		next["world"] = next_world
		var next_view := SecurityModel.build(next, responses["tables"])
		var cards: Array = next_view.get("quadrants", [])
		var active := cards.filter(func(card: Dictionary) -> bool: return card["active"])
		var title: String = quadrants.pop_front()
		_expect(case, cards.size() == 4 and active.size() == 1 and active[0]["title"] == title, "only %s is the active quadrant" % title)
	var long_fixture: Dictionary = fixture.duplicate(true)
	var history: Array = long_fixture["world"]["events"]
	for i in 8:
		history.push_front(history.front())
	var direction_override := String.chr(0x202e)
	history.back()["detail"] = "<sample> " + direction_override + "long ".repeat(100)
	var recent: Array = SecurityModel.build(long_fixture, responses["tables"]).get("events", [])
	_expect(case, recent.size() == 9, "only nine most recent decisions are shown")
	var detail: String = recent[0]["detail"] if not recent.is_empty() else ""
	_expect(case, detail.begins_with("<sample>") and not detail.contains(direction_override) and detail.ends_with("…") and detail.length() <= 241, "plain text strips direction overrides and clips long input")
	_end_case(case)


func _test_security_observer_routes() -> void:
	var case := _begin_case("client sources have no Security Lab mutation endpoints")
	var paths := _security_mutation_routes("res://scripts")
	paths.append_array(_security_mutation_routes("res://autoload"))
	_expect(case, paths.is_empty(), "unexpected Security Lab mutation path in: %s" % ", ".join(paths))
	_end_case(case)


func _security_mutation_routes(dir: String) -> PackedStringArray:
	var matches := PackedStringArray()
	for file: String in DirAccess.get_files_at(dir):
		if file.get_extension() != "gd":
			continue
		var path := dir.path_join(file)
		var source := FileAccess.get_file_as_string(path)
		if source.contains("/api/security/step") or source.contains("/api/security/reset"):
			matches.append(path)
	for subdir: String in DirAccess.get_directories_at(dir):
		matches.append_array(_security_mutation_routes(dir.path_join(subdir)))
	return matches


func _test_live_service() -> void:
	var req := HTTPRequest.new()
	req.timeout = 3.0
	add_child(req)
	if req.request("http://127.0.0.1:8790/api/state") != OK:
		print("[lessville-tests] live service: request not started")
		return
	var res: Array = await req.request_completed
	if int(res[0]) != HTTPRequest.RESULT_SUCCESS or int(res[1]) != 200:
		print("[lessville-tests] live service not reachable on 127.0.0.1:8790; live checks skipped")
		return
	var s: Variant = JSON.parse_string((res[3] as PackedByteArray).get_string_from_utf8())
	_check(s is Dictionary and (s.get("agents", []) as Array).size() == 5, "live service returns five agents")
	_check(s is Dictionary and int(s.get("statements", 0)) > 0, "live service has executed LessDB statements")
	if s is Dictionary:
		print("[lessville-tests] live service: %d statements, clock %s" % [int(s.get("statements", 0)), s.get("clock", {}).get("label", "?")])


## BL-0148 (a): the drawn sprite must face the way the walker is moving in this
## top-down / three-quarter projection.  Every cardinal and diagonal heading is
## checked through the same facing_for()/sprite_key() pair _draw_agent uses, then
## a real walker is driven through the junction network and sampled every frame so a
## one-frame lag (or the old -0.6 rad back threshold) fails.
func _test_facing_matches_heading() -> void:
	var case := _begin_case("facing matches heading")
	var tv: Control = TownView.new()
	tv.size = Vector2(1024, 683)
	add_child(tv)

	var headings := [
		Vector2(1, 0), Vector2(-1, 0), Vector2(0, 1), Vector2(0, -1),
		Vector2(1, 1).normalized(), Vector2(-1, 1).normalized(),
		Vector2(1, -1).normalized(), Vector2(-1, -1).normalized(),
		Vector2(1, -0.25).normalized(), Vector2(-1, -0.25).normalized(),
	]
	for h: Vector2 in headings:
		var face: Dictionary = tv.facing_for(h)
		_expect(case, bool(face["back"]) == (h.y < 0.0), "back/front for heading %s" % str(h))
		_expect(case, bool(face["flip"]) == (h.x < -0.2), "flip for heading %s" % str(h))
		var key: String = tv.sprite_key("lin", h, true, 0.0)
		if h.y < -0.05:
			_expect(case, key.begins_with("lin_back_"), "up heading uses back frame (%s for %s)" % [key, str(h)])
		elif h.y > 0.05:
			_expect(case, key == "lin_1" or key == "lin_2", "down/lateral heading uses front walk frame (%s for %s)" % [key, str(h)])
		_expect(case, tv.sprite_key("lin", h, false, 0.0) == "lin_0", "idle uses idle frame (%s)" % str(h))
	# The two-frame cycle must alternate with the phase, and only while moving.
	var east := Vector2(1, 0)
	var north := Vector2(0, -1)
	_expect(case, tv.sprite_key("lin", east, true, 0.0) == "lin_1", "walk phase 0 is the first front frame")
	_expect(case, tv.sprite_key("lin", east, true, 1.0) == "lin_2", "walk phase 1 is the second front frame")
	_expect(case, tv.sprite_key("lin", north, true, 0.0) == "lin_back_0", "walk phase 0 is the first back frame")
	_expect(case, tv.sprite_key("lin", north, true, 1.0) == "lin_back_1", "walk phase 1 is the second back frame")
	_expect(case, tv.sprite_key("lin", east, false, 7.0) == "lin_0", "idle never animates the walk cycle")

	# Seed the walker indoors at home, then send it across the map to the cafe.
	var st := {"clock": {"minute": 600, "paused": false, "speed": 1}, "agents": [
		{"id": "lin", "name": "Lin", "location": "home", "travel": null},
	]}
	tv.set_state(st)
	tv._update_walkers(1.0 / 60.0)
	st["agents"] = [{"id": "lin", "name": "Lin", "location": "transit",
		"travel": {"from": "home", "to": "cafe", "depart": 600, "arrive": 620, "mode": "walk"}}]
	tv.set_state(st)

	var prev: Vector2 = (tv._vis["lin"]["pos"] as Vector2)
	var prev_leg := Vector2.ZERO
	var lag_frames := 0
	var sign_frames := 0
	var turns := 0
	var frames := 0
	while frames < 900:
		tv._update_walkers(1.0 / 60.0)
		frames += 1
		if frames == 20:
			# Paused clock: a walker with a live path must stand in the idle pose.
			st["clock"]["paused"] = true
			tv._update_walkers(1.0 / 60.0)
			var frozen: Dictionary = tv.walker_sprite("lin")
			_expect(case, not bool(frozen["moving"]) and String(frozen["key"]) == "lin_0",
				"paused walker stands idle instead of sliding (%s)" % String(frozen.get("key", "")))
			st["clock"]["paused"] = false
		var pose: Dictionary = tv.visual_pose("lin")
		if pose.is_empty():
			break
		var pos: Vector2 = pose["pos"]
		var vel: Vector2 = pos - prev
		prev = pos
		if vel.length() < 0.25:
			continue
		var vd := vel.normalized()
		var sprite: Dictionary = tv.walker_sprite("lin")
		if (sprite["dir"] as Vector2).dot(vd) < 0.98:
			lag_frames += 1
		if absf(vd.y) > 0.05 and bool(sprite["back"]) != (vd.y < 0.0):
			sign_frames += 1
		if absf(vd.x) > 0.2 and bool(sprite["flip"]) != (vd.x < 0.0):
			sign_frames += 1
		if prev_leg != Vector2.ZERO and vd.dot(prev_leg) < 0.94:
			turns += 1
			if (sprite["dir"] as Vector2).dot(vd) < 0.98:
				lag_frames += 1
		prev_leg = vd
	_expect(case, frames > 60, "walker crossed the map (%d frames)" % frames)
	_expect(case, turns >= 4, "path turned at junctions (%d turns)" % turns)
	_expect(case, lag_frames == 0, "%d frames drew a stale or opposite heading" % lag_frames)
	_expect(case, sign_frames == 0, "%d frames flipped against the velocity sign" % sign_frames)
	print("[lessville-tests]   facing: %d frames, %d junction turns, %d lag frames, %d sign mismatches" % [frames, turns, lag_frames, sign_frames])
	tv.queue_free()
	_end_case(case)


## BL-0148 (b): ten minutes of simulated walking, with several named agents and
## six background pedestrians continuously re-routed.  Every sampled position must
## be inside a sidewalk or crossing nav polygon (2 px epsilon).  The first
## off-polygon sample is reported with id, time and position.
func _test_pedestrians_stay_on_nav() -> void:
	var case := _begin_case("pedestrians stay on sidewalk/crossing")
	var tv: Control = TownView.new()
	tv.size = Vector2(1024, 683)
	add_child(tv)
	var polys: Array = tv.nav_polygons()
	_expect(case, polys.size() >= 20, "nav polygon set built (%d polygons)" % polys.size())
	# The polygon set must exclude the road, the grass and the buildings, and
	# include the crossings and the shelter pavement.
	_expect(case, not tv.nav_contains(Vector2(800, 810)), "roadway is not walkable")
	_expect(case, not tv.nav_contains(Vector2(120, 400)), "grass/garden is not walkable")
	_expect(case, not tv.nav_contains(Vector2(700, 200)), "building interior is not walkable")
	_expect(case, tv.nav_contains(Vector2(215, 820)), "west crossing is walkable")
	_expect(case, tv.nav_contains(Vector2(545, 772)), "bus boarding apron is walkable")
	_expect(case, tv.nav_contains(Vector2(470, 700)), "shelter pavement is walkable")

	var places := ["park", "bus_stop", "cafe", "home", "office", "grocery", "trail", "transit"]
	var ids := ["maya", "sam", "lin", "ama", "bo"]
	var agents: Array = []
	for i in ids.size():
		agents.append({"id": ids[i], "name": ids[i], "location": places[i], "travel": null})
	var people: Array = []
	for i in 6:
		people.append({"id": "bg%d" % i, "location": places[i % places.size()], "target": places[(i + 3) % places.size()]})
	var minute := 480.0
	var st := {"clock": {"minute": minute, "paused": false, "speed": 1}, "agents": agents, "background": people}
	tv.set_state(st)

	var dt := 1.0 / 60.0
	var frames := 60 * 60 * 10  # ten minutes of simulated walking at 60 fps
	var bad_id := ""
	var bad_t := 0.0
	var bad_pos := Vector2.ZERO
	var samples := 0
	var moving_samples := 0
	var bg_lag := 0
	var prev_bg := {}
	var next_goal := 25.0
	var round := 0
	for f in frames:
		tv._update_walkers(dt)
		tv._update_background(dt)
		var sim_s := float(f) * dt
		if sim_s >= next_goal:
			next_goal += 25.0
			round += 1
			var ags: Array = []
			for i in ids.size():
				var to: String = places[(round + i * 2) % places.size()]
				ags.append({"id": ids[i], "name": ids[i], "location": "transit",
					"travel": {"from": String(agents[i]["location"]), "to": to,
						"depart": minute + sim_s * 2.0, "arrive": minute + sim_s * 2.0 + 10.0, "mode": "walk"}})
			var ppl: Array = []
			for i in people.size():
				ppl.append({"id": "bg%d" % i, "location": String(people[i]["target"]),
					"target": places[(round * 3 + i) % places.size()]})
			agents = ags
			people = ppl
			st["agents"] = agents
			st["background"] = people
			st["clock"]["minute"] = minute + sim_s * 2.0
			tv.set_state(st)
		# Facing is checked every frame so a junction blend cannot hide a lag.
		for id: String in tv._bg_vis:
			var pf: Vector2 = tv._bg_vis[id]["pos"]
			var step: Vector2 = pf - Vector2(prev_bg.get(id, pf))
			if step.length() > 0.05 and (tv._bg_vis[id]["dir"] as Vector2).dot(step.normalized()) < 0.98:
				bg_lag += 1
			prev_bg[id] = pf
		if f % 6 != 0:
			continue
		for id: String in tv._vis:
			var v: Dictionary = tv._vis[id]
			if float(v["alpha"]) <= 0.01:
				continue
			var p: Vector2 = v["pos"]
			samples += 1
			if bool(v.get("moving", false)):
				moving_samples += 1
			if not tv.nav_contains(p):
				bad_id = id
				bad_t = sim_s
				bad_pos = p
				break
		if bad_id != "":
			break
		for id: String in tv._bg_vis:
			var p2: Vector2 = tv._bg_vis[id]["pos"]
			samples += 1
			if bool(tv._bg_vis[id].get("moving", false)):
				moving_samples += 1
			if not tv.nav_contains(p2):
				bad_id = id
				bad_t = sim_s
				bad_pos = p2
				break
		if bad_id != "":
			break
	_expect(case, bad_id == "", "off-nav sample %s at t=%.1fs pos=%s" % [bad_id, bad_t, str(bad_pos)])
	_expect(case, samples > 2000, "sampled %d pedestrian positions over 10 minutes" % samples)
	_expect(case, moving_samples > 1000, "pedestrians were walking for %d of %d samples" % [moving_samples, samples])
	_expect(case, bg_lag == 0, "%d background frames faced against their velocity" % bg_lag)
	print("[lessville-tests]   sidewalk: %d frames, %d samples (%d moving), %d nav polygons" % [frames, samples, moving_samples, polys.size()])
	tv.queue_free()
	_end_case(case)


## BL-0148 (c): the bus must follow the fixed route polyline, stop at each defined
## stop and dwell there.  The authoritative service record (state.bus.next/active)
## drives arrival and the 3 s minimum dwell; the test also checks that the bus
## never overshoots a stop, never reverses and leaves the 16 px corridor.
func _test_bus_route_and_dwell() -> void:
	var case := _begin_case("bus follows route, stops and dwells")
	var tv: Control = TownView.new()
	tv.size = Vector2(1024, 683)
	add_child(tv)
	var route: Array = tv.bus_route_points()
	var stops: Array = tv.bus_stops()
	_expect(case, route.size() >= 2, "fixed route polyline has %d points" % route.size())
	_expect(case, stops.size() >= 1, "%d stops defined" % stops.size())
	_expect(case, (stops[0]["pos"] as Vector2).distance_to(Vector2(TownView.BUS_STOP_X, TownView.BUS_Y)) < 0.01,
		"Lessville shelter is a stop on the route")

	var st := {"clock": {"minute": 480, "paused": false, "speed": 1}, "agents": [], "background": [],
		"bus": {"next": {"scheduled": 492, "delay": 0}, "active": null}}
	tv.set_state(st)

	var dt := 1.0 / 60.0
	var t := 480.0
	var max_dev := 0.0
	var visited := {}
	var dwells := {}
	var dwell_start := -1.0
	var dwell_stop := -1
	var overshoot := 0
	var backtrack := 0
	var prev_s := 0.0
	var prev_phase := "idle"
	var reached_idle_after := false
	var was_active := false
	for f in 60 * 30:
		t += dt * 2.0  # clock x1: two sim minutes per real second
		var age := t - 492.0
		if age >= 0.0 and age <= 4.0:
			st["bus"]["active"] = {"id": "day1-0820-inbound",
				"phase": "dwell" if age <= 2.0 else "depart", "scheduled": 492, "at": 492}
			was_active = true
		else:
			st["bus"]["active"] = null
		tv._update_bus(dt, t)
		var pos: Vector2 = tv.bus_position()
		var s: float = tv.bus_s()
		var phase: String = tv.bus_phase()
		var stop_i: int = tv.bus_stop_index()
		max_dev = maxf(max_dev, _dist_to_polyline(pos, route))
		if phase != "idle" and prev_phase != "idle" and s < prev_s - 0.5:
			backtrack += 1
		if phase == "depart" and stop_i >= 0 and stop_i < stops.size():
			if s > float(stops[stop_i]["s"]) + 0.5:
				overshoot += 1
		if phase == "dwell":
			if dwell_start < 0.0:
				dwell_start = float(f) * dt
				dwell_stop = stop_i
			visited[stop_i] = true
			if pos.distance_to(stops[clampi(stop_i, 0, stops.size() - 1)]["pos"]) > 1.0:
				_expect(case, false, "dwell at stop %d but bus is at %s" % [stop_i, str(pos)])
		elif dwell_start >= 0.0:
			var dur := float(f) * dt - dwell_start
			dwells[dwell_stop] = maxf(float(dwells.get(dwell_stop, 0.0)), dur)
			dwell_start = -1.0
		if was_active and phase == "idle" and float(f) * dt > 8.0:
			reached_idle_after = true
		prev_s = s
		prev_phase = phase
		if reached_idle_after:
			break
	if dwell_start >= 0.0:
		dwells[dwell_stop] = maxf(float(dwells.get(dwell_stop, 0.0)), 30.0 - dwell_start)
	_expect(case, max_dev <= 16.0, "bus stayed within 16 px of the route (max %.1f)" % max_dev)
	_expect(case, overshoot == 0, "bus overshot a stop on %d frames" % overshoot)
	_expect(case, backtrack == 0, "bus reversed along the route on %d frames" % backtrack)
	for i in stops.size():
		_expect(case, bool(visited.get(i, false)), "bus visited stop %d (%s)" % [i, stops[i]["id"]])
		_expect(case, float(dwells.get(i, 0.0)) >= 2.9, "stop %d dwell %.2fs >= 3s" % [i, float(dwells.get(i, 0.0))])
	_expect(case, reached_idle_after, "bus completed approach -> dwell -> depart -> idle")
	print("[lessville-tests]   bus: max deviation %.2f px, dwell %s, visited %s" % [max_dev, str(dwells), str(visited.keys())])
	tv.queue_free()

	# A poll gap that first sees a trip already departing must not replay the
	# approach from off-map: the bus starts at the shelter and leaves.
	var tv2: Control = TownView.new()
	tv2.size = Vector2(1024, 683)
	add_child(tv2)
	var st2 := {"clock": {"minute": 600, "paused": false, "speed": 1}, "agents": [], "background": [],
		"bus": {"next": {"scheduled": 610, "delay": 0},
			"active": {"id": "gap-trip", "phase": "depart", "scheduled": 600, "at": 600}}}
	tv2.set_state(st2)
	tv2._update_bus(1.0 / 60.0, 600.0)
	_expect(case, tv2.bus_phase() == "depart", "first-seen depart starts a departure (%s)" % tv2.bus_phase())
	_expect(case, tv2.bus_position().distance_to(Vector2(TownView.BUS_STOP_X, TownView.BUS_Y)) < 0.01,
		"first-seen depart starts at the shelter")
	tv2.queue_free()
	_end_case(case)


## BL-0148 step 2b (G12, BL-0167 job 1): seeded dense-crossing sim with
## mid-route destination flips (test/crossing_sim.gd).  Two cases:
##  * crossing overlap: no two walker footprints (named r=20, background r=7
##    map px) intersect at a zebra crossing or within 24 px of its entry;
##    drawn heading within 11.48 deg (dot 0.98) of the tick step and of the
##    path tangent; zero off-nav feet.
##  * walker progress: every walker reaches its last goal after the settle
##    phase and no visible walker with a path waits more than 10 s.
func _test_crossing_overlap_and_progress() -> void:
	var tv: Control = TownView.new()
	tv.size = Vector2(1024, 683)
	add_child(tv)
	var r: Dictionary = CrossingSim.run(tv, {"seed": 7, "seconds": 600.0, "settle": 180.0, "background": 10})
	tv.queue_free()
	var pc: Dictionary = r["per_crossing"]
	var zebra_overlap := int(pc["crossing_west"]["overlap_ticks"]) + int(pc["crossing_east"]["overlap_ticks"])
	var zebra_margin := minf(float(pc["crossing_west"]["min_margin"]), float(pc["crossing_east"]["min_margin"]))
	var case := _begin_case("crossing overlap (dense seeded sim)")
	_expect(case, int(pc["crossing_west"]["visits"]) >= 50, "dense traffic: %d west-zebra visits" % int(pc["crossing_west"]["visits"]))
	_expect(case, int(r["flips"]) >= 100, "destination flips exercised (%d)" % int(r["flips"]))
	_expect(case, zebra_overlap == 0, "%d zebra overlap pair-ticks, min footprint margin %.1f px (%s at %s)" % [zebra_overlap, zebra_margin, String(r["min_sep_pair"]), String(r["min_sep_at"])])
	_expect(case, int(r["facing_bad_ticks"]) == 0, "%d ticks faced off the step (max %.1f deg)" % [int(r["facing_bad_ticks"]), float(r["max_facing_err_deg"])])
	_expect(case, float(r["max_tangent_err_deg"]) <= 11.48, "facing vs path tangent max %.1f deg" % float(r["max_tangent_err_deg"]))
	_expect(case, int(r["off_nav"]) == 0, "%d off-nav samples (first %s)" % [int(r["off_nav"]), String(r["first_off_nav"])])
	print("[lessville-tests]   crossings: seed %d, %d ticks, %d walkers, %d flips, west visits %d, zebra overlap %d, min margin %.1f px, facing max %.2f deg, tangent max %.2f deg, off-nav %d, boarding-apron overlap %d (info)" % [int(r["seed"]), int(r["ticks"]), int(r["walkers"]), int(r["flips"]), int(pc["crossing_west"]["visits"]), zebra_overlap, zebra_margin, float(r["max_facing_err_deg"]), float(r["max_tangent_err_deg"]), int(r["off_nav"]), int(pc["bus_boarding"]["overlap_ticks"])])
	_end_case(case)
	var case2 := _begin_case("walkers progress (no stall, max wait 10 s)")
	_expect(case2, (r["unreached"] as Array).is_empty(), "unreached after settle: %s" % str(r["unreached"]))
	_expect_xfail(case2, float(r["max_wait_s"]) <= 10.0, "max wait %.1f s (%s)" % [float(r["max_wait_s"]), String(r["max_wait_id"])], WALKER_LIMITATION)
	print("[lessville-tests]   progress: max wait %.2f s, unreached %d" % [float(r["max_wait_s"]), (r["unreached"] as Array).size()])
	_end_case(case2)
	# BL-0148 G14: nobody is locked by another walker.
	var case2b := _begin_case("no walker locked by another (every hold within its traversal bound, all trips complete)")
	var lk: Dictionary = r["lock"]
	_expect(case2b, not bool(lk["locked"]), "locked: %s" % str(lk))
	print("[lessville-tests]   lock check: %s" % str(lk))
	_end_case(case2b)
	# BL-0167 job 1a: walkers carry arc-length state on their path polyline.
	var case3 := _begin_case("walkers follow arc-length path (job 1a)")
	_expect(case3, int(r["arc_checked"]) >= 1000, "arc samples measured (%d)" % int(r["arc_checked"]))
	_expect(case3, int(r["arc_missing_ticks"]) == 0 and int(r["arc_bad_ticks"]) == 0 and int(r["arc_s_back"]) == 0,
		"arc state: %d missing, %d feet != P(s) (max %.2f px), %d s went back; first: %s" % [int(r["arc_missing_ticks"]), int(r["arc_bad_ticks"]), float(r["arc_max_err_px"]), int(r["arc_s_back"]), String(r["first_arc_bad"])])
	_end_case(case3)
	# BL-0167 job 1b: same-direction followers keep a gap on shared segments.
	var case4 := _begin_case("same-direction followers keep a gap (job 1b)")
	_expect(case4, int(r["follow_pairs"]) >= 100, "shared-segment follower samples (%d)" % int(r["follow_pairs"]))
	_expect(case4, int(r["follow_overlap_ticks"]) == 0, "%d follower overlap ticks, min margin %.1f px (%s)" % [int(r["follow_overlap_ticks"]), float(r["min_follow_margin"]), String(r["follow_pair_at"])])
	print("[lessville-tests]   follow: %d shared-segment samples, %d overlap ticks, min margin %.1f px" % [int(r["follow_pairs"]), int(r["follow_overlap_ticks"]), float(r["min_follow_margin"])])
	_end_case(case4)
	# BL-0148: no two walkers' bodies overlap anywhere.
	var case5 := _begin_case("no body overlap between any two walkers")
	_expect_xfail(case5, int(r["body_overlap_pairs"]) == 0, "%d body-overlap pair-ticks %s, min margin %.1f px (%s); first per class %s" % [int(r["body_overlap_pairs"]), str(r["body_cases"]), float(r["body_min_margin"]), String(r["body_min_at"]), str(r["body_first"])], WALKER_LIMITATION)
	print("[lessville-tests]   body: %d overlap pair-ticks %s, min margin %.1f px" % [int(r["body_overlap_pairs"]), str(r["body_cases"]), float(r["body_min_margin"])])
	_end_case(case5)
	_test_scenario_corner_follow()
	_test_scenario_flip_on_zebra()
	for unit in ["C-D-F", "F-G-H"]:
		for k in [2, 3]:
			_test_scenario_oncoming(unit, k)


## ---- BL-0148 step 2b pre-gate scenarios (hand-code plan, 29 Nov 2026) ----------
## Small deterministic scenes that pin the two cases the loop attempts missed:
##  * corner follow: a fast named walker behind a slow background walker on the
##    shelter frontage, both turning the SW corner (215,665) onto the west
##    crossing.  The follower must not run into the leader after the turn
##    (run 20261123-1151: 4 of 4 first overlaps were 10-22 px past a corner).
##  * flip on the zebra: a walker on the zebra changes its destination back the
##    way it came while a same-direction follower is behind it and a walker in
##    the opposite direction is waiting at the far curb (a3 root cause: mid-route
##    flips).
## Gates for both: zero footprint overlap (named r 20, background r 7) for any
## pair with a foot within ENTRY px of a zebra, and for any two en-route walkers
## heading the same way anywhere (head-on passes away from the zebra are not
## gated here, as in the dense sim), zero off-nav samples, facing within 11.48 deg of
## the step, every walker reaches its goal, and no walker waits more than 10 s.
func _scenario_tv(agents: Array, people: Array) -> Control:
	var tv: Control = TownView.new()
	tv.size = Vector2(1024, 683)
	add_child(tv)
	tv.set_process(false)
	tv.set_state({"clock": {"minute": 600.0, "paused": false, "speed": 1}, "agents": agents, "background": people})
	tv._update_walkers(1.0 / 30.0)
	tv._update_background(1.0 / 30.0)
	return tv


func _place(entry: Dictionary, pos: Vector2) -> void:
	entry["pos"] = pos
	entry["path"] = []
	entry["goal"] = ""
	entry["alpha"] = 1.0
	entry.erase("poly")
	entry.erase("poly_src")


func _scenario_run(tv: Control, seconds: float, flip_at: float, flip: Callable, all_pairs: bool = false, arrive: bool = false) -> Dictionary:
	var dt := 1.0 / 30.0
	var res := {"overlap_ticks": 0, "min_margin": 9999.0, "min_at": "", "off_nav": 0, "first_off_nav": "",
		"facing_bad": 0, "max_wait": 0.0, "max_wait_id": "", "unreached": []}
	var prev := {}
	var wait := {}
	var flipped := false
	var crossings: Array = []
	for e0: Dictionary in tv.nav_polygons():
		if String(e0["kind"]) == "crossing" and String(e0["name"]) != "bus_boarding":
			crossings.append(e0)
	for f in int(seconds / dt):
		var t := float(f) * dt
		if not flipped and t >= flip_at:
			flipped = true
			flip.call()
		tv._update_walkers(dt)
		tv._update_background(dt)
		if arrive:
			# Trips end like in the live service: a named walker standing at its
			# trip's destination is then at that place (indoors / off-map: out of
			# sight), so it does not stand in the street for the rest of the run.
			var st0: Dictionary = tv.state
			var changed := false
			for ag: Dictionary in st0["agents"]:
				var tr: Variant = ag.get("travel")
				var vv: Dictionary = tv._vis.get(String(ag["id"]), {})
				if tr is Dictionary and not vv.is_empty() and (vv["path"] as Array).is_empty() \
						and (vv["pos"] as Vector2).distance_to(tv.NODES[tv.LOC_NODE[String(tr["to"])]]) < 1.0:
					ag["location"] = String(tr["to"])
					ag["station"] = ""
					ag["travel"] = null
					changed = true
			if changed:
				tv.set_state(st0)
		var w: Array = []
		for id: String in tv._vis:
			var v: Dictionary = tv._vis[id]
			if float(v["alpha"]) >= 0.5:
				w.append({"id": id, "pos": v["pos"], "dir": v["dir"], "path": v["path"], "r": 20.0})
		for id: String in tv._bg_vis:
			var b: Dictionary = tv._bg_vis[id]
			w.append({"id": id, "pos": b["pos"], "dir": b["dir"], "path": b["path"], "r": 7.0})
		for e: Dictionary in w:
			var id := String(e["id"])
			var p: Vector2 = e["pos"]
			var step: Vector2 = p - Vector2(prev.get(id, p))
			prev[id] = p
			if not tv.nav_contains(p):
				res["off_nav"] += 1
				if String(res["first_off_nav"]) == "":
					res["first_off_nav"] = "%s t=%.2fs %s" % [id, t, str(p)]
			if step.length() > 0.05:
				wait[id] = 0.0
				if (e["dir"] as Vector2).normalized().dot(step.normalized()) < 0.98:
					res["facing_bad"] += 1
			elif not (e["path"] as Array).is_empty():
				wait[id] = float(wait.get(id, 0.0)) + dt
				if float(wait[id]) > float(res["max_wait"]):
					res["max_wait"] = float(wait[id])
					res["max_wait_id"] = "%s t=%.1fs %s" % [id, t, str(p)]
		var tick := false
		for a in w.size():
			for b2 in range(a + 1, w.size()):
				# Gated pairs: either foot within ENTRY px of a zebra (same rule as the
				# dense sim), or two en-route walkers heading the same way anywhere.
				var near := CrossingSim._crossing_of(crossings, w[a]["pos"], CrossingSim.ENTRY) != "" or CrossingSim._crossing_of(crossings, w[b2]["pos"], CrossingSim.ENTRY) != ""
				var same_dir := not (w[a]["path"] as Array).is_empty() and not (w[b2]["path"] as Array).is_empty() and (w[a]["dir"] as Vector2).normalized().dot((w[b2]["dir"] as Vector2).normalized()) > 0.7
				if not near and not same_dir and not all_pairs:
					continue
				var margin := (w[a]["pos"] as Vector2).distance_to(w[b2]["pos"]) - (float(w[a]["r"]) + float(w[b2]["r"]))
				if margin < float(res["min_margin"]):
					res["min_margin"] = margin
					res["min_at"] = "%s-%s t=%.2fs %s/%s" % [w[a]["id"], w[b2]["id"], t, str(w[a]["pos"]), str(w[b2]["pos"])]
				if margin < 0.0:
					tick = true
		if tick:
			res["overlap_ticks"] += 1
	for id: String in tv._vis:
		if not (tv._vis[id]["path"] as Array).is_empty():
			(res["unreached"] as Array).append("%s at %s" % [id, str(tv._vis[id]["pos"])])
	for id: String in tv._bg_vis:
		if not (tv._bg_vis[id]["path"] as Array).is_empty():
			(res["unreached"] as Array).append("%s at %s" % [id, str(tv._bg_vis[id]["pos"])])
	return res


func _scenario_expect(case: Dictionary, r: Dictionary) -> void:
	_expect(case, int(r["overlap_ticks"]) == 0, "%d overlap ticks, min margin %.1f px (%s)" % [int(r["overlap_ticks"]), float(r["min_margin"]), String(r["min_at"])])
	_expect(case, int(r["off_nav"]) == 0, "%d off-nav samples (first %s)" % [int(r["off_nav"]), String(r["first_off_nav"])])
	_expect(case, int(r["facing_bad"]) == 0, "%d ticks faced off the step" % int(r["facing_bad"]))
	_expect(case, (r["unreached"] as Array).is_empty(), "unreached: %s" % str(r["unreached"]))
	_expect(case, float(r["max_wait"]) <= 10.0, "max wait %.1f s (%s)" % [float(r["max_wait"]), String(r["max_wait_id"])])
	print("[lessville-tests]   %s: overlap ticks %d, min margin %.1f px, off-nav %d, max wait %.2f s, unreached %d" % [case["name"], int(r["overlap_ticks"]), float(r["min_margin"]), int(r["off_nav"]), float(r["max_wait"]), (r["unreached"] as Array).size()])


func _test_scenario_corner_follow() -> void:
	var case := _begin_case("scenario: named follower behind a background walker round the SW corner")
	var walk := {"from": "bus_stop", "to": "trail", "depart": 600.0, "arrive": 640.0, "mode": "walk"}
	var agents := [{"id": "sam", "name": "sam", "location": "transit", "station": "street", "travel": walk}]
	var people := [{"id": "bg0", "location": "bus_stop", "target": "trail"}]
	var tv := _scenario_tv(agents, people)
	# K-SW (shelter frontage) is gone (review 30 Nov): the corner is now SWN-B ->
	# SW -> SW-S, from the west plaza onto the west crossing.
	_place(tv._bg_vis["bg0"], Vector2(225.75, 620))
	_place(tv._vis["sam"], Vector2(240.6, 558))
	var r := _scenario_run(tv, 40.0, 9999.0, func() -> void: pass)
	tv.queue_free()
	_scenario_expect(case, r)
	_end_case(case)


func _test_scenario_flip_on_zebra() -> void:
	var case := _begin_case("scenario: destination flip on the west zebra with a follower and an opposite walker")
	var walk := {"from": "home", "to": "trail", "depart": 600.0, "arrive": 640.0, "mode": "walk"}
	var agents := [{"id": "lin", "name": "lin", "location": "transit", "station": "street", "travel": walk}]
	var people := [{"id": "bg0", "location": "bus_stop", "target": "trail"},
		{"id": "bg1", "location": "trail", "target": "park"}]
	var tv := _scenario_tv(agents, people)
	_place(tv._vis["lin"], Vector2(215, 790))
	_place(tv._bg_vis["bg0"], Vector2(215, 700))
	# Far side: the zone now runs to the map edge and the off-map stub to S is
	# single file (SW-S is crossing only, review 30 Nov), so the opposite walker
	# waits at the trail end S until the stub and the zone are its turn.
	_place(tv._bg_vis["bg1"], Vector2(215, 1080))
	var st: Dictionary = tv.state
	var flip := func() -> void:
		var back := {"from": "trail", "to": "home", "depart": 601.0, "arrive": 641.0, "mode": "walk"}
		st["agents"] = [{"id": "lin", "name": "lin", "location": "transit", "station": "street", "travel": back}]
		tv.set_state(st)
	var r := _scenario_run(tv, 60.0, 0.3, flip)
	tv.queue_free()
	_scenario_expect(case, r)
	_end_case(case)


## BL-0148 A (review 30 Nov, condition 2): two-in-a-row on a single-lane street.
## A named walker reaches the passing place at one end of C-D-F (from C-K) or
## F-G-H (from H-T) while k = 2 or 3 named walkers are already coming the other
## way through it, one behind another (bound for the bus stop down C-K / the
## east exit along H-T, so they pass the waiting walker on the two-way street).  It must queue at the passing place
## until they have all cleared, then go.  Gates: zero body overlap between ANY
## two walkers (every pair, not only zebra / same-way pairs), zero off-nav,
## facing, every walker arrives, and no walker waits 10 s or more.
func _test_scenario_oncoming(unit: String, k: int) -> void:
	var case := _begin_case("scenario: %d oncoming in a row on single-lane %s" % [k, unit])
	var ids := ["sam", "lin", "ama"]
	var agents: Array = []
	var me_walk: Dictionary
	var on_walk: Dictionary
	var me_pos: Vector2
	var on_pos: Array
	if unit == "C-D-F":
		me_walk = {"from": "transit", "to": "office", "depart": 600.0, "arrive": 640.0, "mode": "walk"}
		on_walk = {"from": "office", "to": "bus_stop", "depart": 600.0, "arrive": 640.0, "mode": "walk"}
		me_pos = Vector2(500, 600)  # on C-K (two-way), heading for C
		on_pos = [Vector2(660, 420), Vector2(720, 420), Vector2(780, 420)]  # on D-F, heading west
	else:
		me_walk = {"from": "cafe", "to": "office", "depart": 600.0, "arrive": 640.0, "mode": "walk"}
		on_walk = {"from": "office", "to": "grocery", "depart": 600.0, "arrive": 640.0, "mode": "walk"}
		me_pos = Vector2(1300, 521.15)  # on H-T (two-way), heading for H
		on_pos = [Vector2(1000, 414), Vector2(940, 416), Vector2(880, 418)]  # on F-G, heading east
	agents.append({"id": "maya", "name": "maya", "location": "transit", "station": "street", "travel": me_walk})
	for i in k:
		agents.append({"id": ids[i], "name": ids[i], "location": "transit", "station": "street", "travel": on_walk})
	var tv := _scenario_tv(agents, [])
	_place(tv._vis["maya"], me_pos)
	for i in k:
		_place(tv._vis[ids[i]], on_pos[i])
	var r := _scenario_run(tv, 45.0, 9999.0, func() -> void: pass, true, true)
	tv.queue_free()
	_scenario_expect(case, r)
	_expect(case, float(r["max_wait"]) < 10.0, "max wait %.2f s < 10 s" % float(r["max_wait"]))
	_end_case(case)


func _dist_to_polyline(p: Vector2, pts: Array) -> float:
	var best := INF
	for i in range(1, pts.size()):
		var q := Geometry2D.get_closest_point_to_segment(p, pts[i - 1], pts[i])
		best = minf(best, p.distance_to(q))
	return best


func _collect_text(n: Node) -> String:
	var out := ""
	if n is Label:
		out += (n as Label).text + "\n"
	elif n is Button:
		out += (n as Button).text + "\n"
	for c in n.get_children():
		out += _collect_text(c)
	return out

func _test_atmosphere() -> void:
	var case := _begin_case("atmosphere follows the clock")
	var Atmos = preload("res://scripts/lessville/world_atmosphere.gd")
	var night: Dictionary = Atmos.snapshot({"day": 2, "minute_of_day": 1320, "minute": 2760, "label": "22:00", "paused": true})
	_expect(case, String(night.get("phase")) == "night", "22:00 is night")
	_expect(case, float(night.get("darkness")) >= 0.65, "22:00 darkness is night-strength")
	var noon: Dictionary = Atmos.snapshot({"day": 2, "minute_of_day": 750, "minute": 2190, "label": "12:30", "paused": true})
	_expect(case, String(noon.get("phase")) == "day", "12:30 is day")
	_expect(case, float(noon.get("darkness")) <= 0.02, "12:30 has no night overlay")
	_expect(case, float(Atmos.wind_kmh({"day": 2, "minute_of_day": 750, "minute": 2190})) > 0.0, "day 2 12:30 scheduled wind is > 0")
	var dawn: Dictionary = Atmos.snapshot({"day": 2, "minute_of_day": 450, "minute": 1890, "label": "07:30", "paused": true})
	_expect(case, String(dawn.get("phase")) == "dawn", "07:30 is dawn")
	# Measure the gate's fresh clock, wind and lighting captures (G12).
	var frames := _artifact_path("atmosphere")
	var script := ProjectSettings.globalize_path("res://tools/check_atmosphere.py")
	var out := []
	var code := OS.execute(_python(), PackedStringArray([script, "--dir", frames]), out, true, true)
	for line: String in out:
		print(line)
	_expect(case, code == 0, "atmosphere pixel check on review frames exits 0")
	_end_case(case)




func _test_attire() -> void:
	var case := _begin_case("attire follows role and place")
	var Attire = preload("res://scripts/lessville/attire.gd")
	Attire.reload()
	var mdl: Dictionary = Attire.model()
	_expect(case, not mdl.is_empty() and (mdl.get("cases", []) as Array).size() >= 8, "attire model loads with cases")
	for c: Variant in mdl.get("cases", []):
		var spec: Dictionary = c
		var inputs: Dictionary = Attire.case_inputs(spec)
		var agent: Dictionary = inputs["agent"]
		var clock: Dictionary = inputs["clock"]
		var got: Dictionary = Attire.layers_for(agent, clock)
		var expected: Dictionary = spec.get("expected", {})
		for k: String in expected:
			_expect(case, bool(got.get(k, false)) == bool(expected[k]), "%s %s" % [String(spec.get("id")), k])
	# The retired --apply-model path duplicated this scene-state check with the
	# Python rule model and a default sprite; the fresh captures are authority.
	var py := _python()
	var script := ProjectSettings.globalize_path("res://tools/check_attire.py")
	var out := []
	var code := OS.execute(py, PackedStringArray([script, "--dir", _artifact_path("attire")]), out, true, true)
	for line: String in out:
		print(line)
	_expect(case, code == 0, "attire pixel check on review frames exits 0")
	_end_case(case)


## Mutation proofs: edit a temporary copy of one artifact and require the
## checker to reject it with its own diagnostic. A checker that always exits 0
## fails these three cases.
func _test_mutation_seat_geometry() -> void:
	var case := _begin_case("mutation: seat-geometry.json office.desk.center hip moved 24 px off the seat surface")
	_run_mutation(case, "seat", "seats")
	_end_case(case)


func _test_mutation_attire_layers() -> void:
	var case := _begin_case("mutation: outfit-state.json maya-cafe-1230 apron flipped")
	_run_mutation(case, "attire", "attire")
	_end_case(case)


func _test_mutation_atmosphere_frame() -> void:
	var case := _begin_case("mutation: atmosphere town-2200.png replaced with the lamp-free reference")
	_run_mutation(case, "atmosphere", "atmosphere")
	_end_case(case)


func _test_security_render() -> void:
	var case := _begin_case("Security Lab fixture render")
	var dir := _artifact_path("security")
	var script := ProjectSettings.globalize_path("res://tools/check_security_lab_render.py")
	var args := PackedStringArray([script, "--dir", dir])
	var output := []
	var code := OS.execute(_python(), args, output, true, true)
	for line: String in output:
		print(line)
	_expect(case, code == 0, "fresh PNG has ink and visible surfaces in every Security Lab section")
	_end_case(case)
	if code != 0:
		return

	var mutation := _begin_case("mutation: Security Lab PNG replaced with a blank image")
	var image := Image.load_from_file(dir.path_join("panel.png"))
	var path := dir.path_join("blank.png")
	image.fill(Color.BLACK)
	var saved := image.save_png(path)
	_expect(mutation, saved == OK, "write blank mutation with original render dimensions")
	if saved == OK:
		output.clear()
		args.append_array(PackedStringArray(["--image", path]))
		code = OS.execute(_python(), args, output, true, true)
		DirAccess.remove_absolute(path)
		_expect(mutation, code == 1 and "missing drawing in section: Header" in "".join(output), "pixel checker rejects blank PNG, not merely a missing artifact")
	_end_case(mutation)


func _run_mutation(case: Dictionary, kind: String, artifact: String) -> void:
	var checkers := {
		"seat": "res://tools/check_seat_render.py",
		"attire": "res://tools/check_attire.py",
		"atmosphere": "res://tools/check_atmosphere.py",
	}
	var checker := String(checkers[kind])
	var py := _python()
	var script := ProjectSettings.globalize_path("res://tools/mutation_check.py")
	var out := []
	var code := OS.execute(py, PackedStringArray([
		script, kind, "--dir", _artifact_path(artifact),
		"--checker", ProjectSettings.globalize_path(checker),
	]), out, true, true)
	for line: String in out:
		print(line)
	_expect(case, code == 0, "checker rejects the %s mutation with its own diagnostic" % kind)


func _test_terrace_visible() -> void:
	var case := _begin_case("town seats are drawn at step-1 anchors")
	# The Godot check is a SceneTree script; invoke a nested headless run.
	var godot := OS.get_executable_path()
	var out := []
	var code := OS.execute(godot, PackedStringArray(["--headless", "--path", ".", "--no-header", "--script", "res://tools/check_terrace_visible.gd"]), out, true, true)
	for line: String in out:
		print(line)
	_expect(case, code == 0, "town-seat visibility check exits 0")
	_end_case(case)


func _python() -> String:
	var py := OS.get_environment("LESSVILLE_PYTHON")
	return "/usr/bin/python3" if py.is_empty() else py


func _artifact_path(name: String) -> String:
	var dir := OS.get_environment("LESSVILLE_CHECK_ARTIFACTS")
	if dir.is_empty():
		dir = ProjectSettings.globalize_path("res://.godot")
	return dir.path_join(name)


func _test_lin_profile_hair() -> void:
	var case := _begin_case("Lin profile hair covers the skull like the front frames")
	var py := _python()
	var script := ProjectSettings.globalize_path("res://tools/check_lin_profile_hair.py")
	var out := []
	var code := OS.execute(py, PackedStringArray([script]), out, true, true)
	for line: String in out:
		print(line)
	_expect(case, code == 0, "Lin profile hair-coverage check on sprite files exits 0")
	# The gate's attire captures include the rendered home 22:00 and café 18:30
	# scenes this check measures. A standalone run may still point
	# LESSVILLE_LIN_HAIR_RENDERS at its own render directory.
	var rend := OS.get_environment("LESSVILLE_LIN_HAIR_RENDERS")
	if rend.is_empty():
		rend = _artifact_path("attire")
	out = []
	code = OS.execute(py, PackedStringArray([script, "--renders-only", "--renders", rend,
		"--scratch", _artifact_path("lin-hair-render-heads")]), out, true, true)
	for line: String in out:
		print(line)
	_expect(case, code == 0, "Lin profile hair-coverage check on rendered home/café scenes exits 0")
	_end_case(case)


func _test_terrace_sitter_layers() -> void:
	var case := _begin_case("terrace FG and window-glass do not cover a sitter's head")
	var py := _python()
	var script := ProjectSettings.globalize_path("res://tools/check_terrace_sitter_layers.py")
	var out := []
	var code := OS.execute(py, PackedStringArray([script, "--dir", _artifact_path("seats")]), out, true, true)
	for line: String in out:
		print(line)
	_expect(case, code == 0, "terrace sitter-layer check exits 0")
	_end_case(case)


## BL-0192: one character system.  Residents, coworkers and townsfolk must
## match the spec in config/character_system.json on scale, bounding-box ratio,
## outline, palette distance and shading — on the sprite files and on what
## TownView actually draws (solo renders, xvfb/OpenGL).  Rider checks stay on
## the rider branch: old stick-bike cyclists would fail them (review 25 Nov 10:10).
func _test_character_system() -> void:
	var case := _begin_case("character system: every character on one spec (scale, outline, palette, bbox)")
	# Every agentd background citizen has a sprite set on the spec.
	_expect(case, TownView.TOWNSFOLK.size() == 8, "8 agentd background citizens mapped to townsfolk sprites")
	_expect(case, is_equal_approx(TownView.BG_STRIDE, TownView.WALK_STRIDE), "townsfolk walk cycle uses the resident stride")
	var py := _python()
	var script := ProjectSettings.globalize_path("res://tools/check_character_system.py")
	var rend := OS.get_environment("LESSVILLE_CHAR_RENDERS")
	if rend.is_empty():
		rend = _artifact_path("lessville-character-solos")
		var prev_out := OS.get_environment("LESSVILLE_CHAR_OUT")
		var prev_only := OS.get_environment("LESSVILLE_CHAR_ONLY")
		OS.set_environment("LESSVILLE_CHAR_OUT", rend)
		OS.set_environment("LESSVILLE_CHAR_ONLY", "solo")
		var args := PackedStringArray([
			"-a", OS.get_executable_path(), "--path", ".",
			"--no-header", "--audio-driver", "Dummy",
			"--display-driver", "x11", "--rendering-driver", "opengl3",
			"--script", "res://tools/render_characters.gd",
		])
		var rout: Array = []
		var rcode := OS.execute("xvfb-run", args, rout, true, true)
		OS.set_environment("LESSVILLE_CHAR_OUT", prev_out)
		OS.set_environment("LESSVILLE_CHAR_ONLY", prev_only)
		for line: String in rout:
			if "[char-render]" in line:
				print(line)
		_expect(case, rcode == 0, "solo character renders exit 0")
	var out := []
	var code := OS.execute(py, PackedStringArray([script, "--renders", rend]), out, true, true)
	for line: String in out:
		print(line)
	_expect(case, code == 0, "character-system check (sprites + TownView renders) exits 0")
	_end_case(case)


func _office_frame_dir() -> String:
	var frames := OS.get_environment("LESSVILLE_OFFICE_DIR")
	if frames.is_empty():
		frames = ProjectSettings.globalize_path("res://out/gallery-step4-a3/frames/after")
	if FileAccess.file_exists(frames + "/office-1230.png"):
		return frames
	return ""


func _run_office_checker(case: Dictionary, script_res: String, label: String) -> void:
	var py := _python()
	var script := ProjectSettings.globalize_path(script_res)
	var art := ProjectSettings.globalize_path("res://assets/game/locations/office.png")
	var args := PackedStringArray([script, "--art", art])
	var frames := _office_frame_dir()
	if not frames.is_empty():
		args.append("--dir")
		args.append(frames)
	var out := []
	var code := OS.execute(py, args, out, true, true)
	for line: String in out:
		print(line)
	# Overall exit is scored by _test_office_bed_known_limitations (four
	# documented xfails must still fail; every other property must pass).
	print("[lessville-tests] %s raw exit=%d (property scores follow)" % [label, code])


func _test_office_bed() -> void:
	var case := _begin_case("office has no baked bed")
	_run_office_checker(case, "res://tools/check_office_bed.py", "office-bed a1")
	_end_case(case)


func _test_office_bed_patch() -> void:
	var case := _begin_case("office bed patch matches neighbouring floor")
	_run_office_checker(case, "res://tools/check_office_bed_patch.py", "office-bed a2")
	_end_case(case)


func _test_office_bed_a3() -> void:
	var case := _begin_case("office bed a3 artefacts, stamps, and desk silhouette")
	_run_office_checker(case, "res://tools/check_office_bed_a3.py", "office-bed a3")
	_end_case(case)


func _test_office_bed_known_limitations() -> void:
	var case := _begin_case("office floor known limitations (strict xfail)")
	var py := _python()
	var script := ProjectSettings.globalize_path("res://tools/score_office_bed_known_limitations.py")
	var art := ProjectSettings.globalize_path("res://assets/game/locations/office.png")
	var args := PackedStringArray([script, "--art", art, "--quiet-raw"])
	var frames := _office_frame_dir()
	if not frames.is_empty():
		args.append("--dir")
		args.append(frames)
	var out := []
	var code := OS.execute(py, args, out, true, true)
	var saw_xfail := 0
	# OS.execute may return one chunk or line-split output; always split.
	var text := ""
	for chunk: String in out:
		text += chunk
		if not chunk.ends_with("\n"):
			text += "\n"
	for line: String in text.split("\n"):
		if not line.is_empty():
			print(line)
		var s := line.strip_edges()
		if s.begins_with("XFAIL "):
			_checks += 1
			_expected_failures += 1
			saw_xfail += 1
		elif s.begins_with("HARD_PASS "):
			_expect(case, true, s)
		elif s.begins_with("XPASS "):
			_expect(case, false, s)
		elif s.begins_with("UNEXPECTED_FAIL "):
			_expect(case, false, s)
	_expect(case, code == 0, "known-limitation scorer exits 0 (4 XFAIL, 0 XPASS, hard passes held)")
	_expect(case, saw_xfail == 4, "exactly 4 documented office-floor xfails still fail (got %d)" % saw_xfail)
	_end_case(case)

