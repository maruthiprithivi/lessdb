extends VBoxContainer
## Draws the observer projection as plain Labels; no network or scenario controls.

const K = preload("res://scripts/lessville/ui_kit.gd")
const Model = preload("res://scripts/lessville/security_lab_model.gd")
const VERDICT_COLORS := {"danger": K.OPEN, "blocked": K.NATIVE, "held": K.ACCENT}

var _model: Dictionary = {}


func show_model(model: Dictionary) -> void:
	if _model == model:
		return
	_model = model
	K.clear(self)
	add_theme_constant_override("separation", 8)
	var header := _section("Header", "Security Lab — four kinds of not-knowing")
	header.add_child(K.label("Lessville / security, verification and trust", 12, K.APP, true))
	header.add_child(K.label("Deterministic research simulation, not a production security product. Named actors discover how private data, untrusted content, tool combinations and outbound paths interact. Every step is recorded as LessDB event and decision provenance.", 13, K.MUTED, true))
	var status: String = model["status"]
	var status_color := K.MUTED
	if status == Model.RUNNING:
		status_color = K.NATIVE
	elif status == Model.UNREACHABLE:
		status_color = K.OPEN
	header.add_child(K.label(status, 14, status_color, true))
	if status == Model.RUNNING:
		_draw_state(model)
	add_child(K.label("Observer-only staging surface. The private scenario driver is separate; this panel exposes state and provenance, not mutation controls.", 12, K.MUTED, true))


func _draw_state(model: Dictionary) -> void:
	var threat := _section("Threat", "Current threat path")
	threat.add_child(K.label("Tick %s · Quadrant: %s" % [model["tick"], model["quadrant"]], 14, K.TEXT, true))
	var events: Array = model["events"]
	if events.is_empty():
		threat.add_child(K.label("Verdict: —", 13, K.MUTED, true))
	else:
		var latest: Dictionary = events.front()
		threat.add_child(K.label("Verdict: " + latest["verdict"], 14, VERDICT_COLORS[latest["verdict_class"]], true))
	threat.add_child(K.label("Combined-path check: private data, untrusted content and an outbound path are a compound risk. A safe tool in isolation is not automatically safe in combination.", 13, K.ACCENT, true))

	var knowledge := _section("Quadrants", "Knowledge quadrant")
	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", 6)
	grid.add_theme_constant_override("v_separation", 6)
	knowledge.add_child(grid)
	for quadrant: Dictionary in model["quadrants"]:
		var active: bool = quadrant["active"]
		var card := _card(grid, K.APP if active else K.LINE)
		card.add_child(K.label(quadrant["title"] + (" · current" if active else ""), 14, K.APP, true))
		card.add_child(K.label(quadrant["detail"], 12, K.MUTED, true))

	var record := _section("Record", "LessDB record")
	var counts: Dictionary = model["counts"]
	record.add_child(K.label("LessDB events: %s · LessDB decisions: %s · State rows: %s" % [counts["events"], counts["decisions"], counts["state_rows"]], 13, K.TEXT, true))
	if not String(model["boundary"]).is_empty():
		record.add_child(K.label(model["boundary"], 13, K.MUTED, true))
	record.add_child(K.label("Application-owned event and decision rows in embedded LessDB are not native row ACL, a complete policy engine, formal verification or a security certification.", 13, K.ACCENT, true))

	var guards := _section("Guardrails", "Guardrails")
	for guard: Dictionary in model["guardrails"]:
		var enabled: bool = guard["enabled"]
		guards.add_child(K.label("%s: %s" % [guard["label"], "ON" if enabled else "OFF"], 13, K.NATIVE if enabled else K.MUTED, true))
	if model["guardrails"].is_empty():
		guards.add_child(K.label("No guardrails reported.", 13, K.MUTED, true))

	var actors := _section("Actors", "Actor network")
	for actor: Dictionary in model["actors"]:
		var card := _card(actors)
		card.add_child(K.label("%s · Trust: %s" % [actor["name"], actor["trust"]], 14, K.APP, true))
		card.add_child(K.label(actor["persona"], 13, K.MUTED, true))
		card.add_child(K.label("Capabilities: " + actor["capabilities"], 12, K.TEXT, true))
		card.add_child(K.label("Visibility: " + actor["visibility"], 12, K.MUTED, true))
	if model["actors"].is_empty():
		actors.add_child(K.label("No actors reported.", 13, K.MUTED, true))

	var questions := _section("Questions", "Open questions")
	for question: String in model["questions"]:
		questions.add_child(K.label("• " + question, 13, K.TEXT, true))
	if model["questions"].is_empty():
		questions.add_child(K.label("No open questions.", 13, K.MUTED, true))

	var proposals := _section("Proposals", "Policy proposals")
	for proposal: Dictionary in model["proposals"]:
		var card := _card(proposals)
		card.add_child(K.label(proposal["id"], 14, K.APP, true))
		card.add_child(K.label("%s · %s · %s" % [proposal["schema"], proposal["version"], proposal["state"]], 12, K.MUTED, true))
		card.add_child(K.label("Requires approval: %s · Auto-apply: %s" % [proposal["approval"], proposal["auto_apply"]], 13, K.ACCENT, true))
		card.add_child(K.label("Pattern: " + proposal["pattern"], 12, K.MUTED, true))
		card.add_child(K.label(proposal["change"], 13, K.TEXT, true))
		card.add_child(K.label(proposal["reason"], 12, K.MUTED, true))
		card.add_child(K.label("Evidence: %s · Recorded: %s" % [proposal["evidence"], proposal["created_at"]], 12, K.MUTED, true))
	if model["proposals"].is_empty():
		proposals.add_child(K.label("No policy proposals yet.", 13, K.MUTED, true))

	var decisions := _section("Events", "Recent evidence and decisions")
	for event: Dictionary in events:
		var card := _card(decisions)
		card.add_child(K.label(event["heading"], 14, K.ACCENT, true))
		card.add_child(K.label(event["verdict"], 13, VERDICT_COLORS[event["verdict_class"]], true))
		card.add_child(K.label(event["detail"], 13, K.TEXT, true))
		card.add_child(K.label(event["evidence"], 12, K.MUTED, true))
		card.add_child(K.label(event["assessment"], 12, K.MUTED, true))
	if events.is_empty():
		decisions.add_child(K.label("Waiting for the first scenario step…", 13, K.MUTED, true))


func _section(section_name: String, title: String) -> VBoxContainer:
	var panel := K.panel()
	panel.name = section_name
	add_child(panel)
	var body := VBoxContainer.new()
	panel.add_child(body)
	body.add_child(K.label(title, 17, K.ACCENT, true))
	return body


func _card(parent: Container, border := K.LINE) -> VBoxContainer:
	var panel := K.panel(K.PANEL_2, border, 8)
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	parent.add_child(panel)
	var body := VBoxContainer.new()
	panel.add_child(body)
	return body
