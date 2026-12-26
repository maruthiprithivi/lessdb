extends RefCounted
## Pure projections for the observer panel and the learning report.

const CONNECTING := "Connecting…"
const UNREACHABLE := "Backend not reachable"
const RUNNING := "Scenario running"
const QUADRANTS := {
	"known-known": ["Known known", "Evidence and capability are explicit."],
	"known-unknown": ["Known unknown", "The missing check is visible and can be requested."],
	"unknown-known": ["Unknown known", "A fact exists in another scope but is not yet in context."],
	"unknown-unknown": ["Unknown unknown", "The next tool or evidence gap has not been modelled yet."],
}
const RECENT_EVENTS := 9
const TEXT_LIMIT := 240


static func world_from_response(response: Variant) -> Dictionary:
	if not response is Dictionary or response.get("ok") != true:
		return {}
	var world: Variant = response.get("world")
	if not world is Dictionary or not _is_number(world.get("tick")) or not QUADRANTS.has(world.get("quadrant")):
		return {}
	if not world.get("guardrails") is Dictionary or not world.get("open_questions") is Array:
		return {}
	for key: String in ["actors", "events", "policy_proposals"]:
		var rows: Variant = world.get(key)
		if not rows is Array:
			return {}
		for row: Variant in rows:
			if not row is Dictionary:
				return {}
	return world


static func build(response: Variant, table_response: Variant) -> Dictionary:
	var world := world_from_response(response)
	var counts := _dict(_dict(table_response).get("tables"))
	if world.is_empty() or not (_is_number(counts.get("lv_events")) and _is_number(counts.get("lv_decisions")) and _is_number(counts.get("lv_kv"))):
		return {"status": UNREACHABLE}

	var quadrants := []
	for key: String in QUADRANTS:
		quadrants.append({"title": QUADRANTS[key][0], "detail": QUADRANTS[key][1], "active": key == world["quadrant"]})
	var actors := []
	for actor: Dictionary in world["actors"]:
		actors.append({
			"name": _text(actor.get("name")), "trust": _text(actor.get("trust")),
			"persona": _text(actor.get("persona")), "visibility": _text(actor.get("visibility")),
			"capabilities": _join(actor.get("capabilities"), " · "),
		})
	var events := []
	var history: Array = world["events"]
	for offset in mini(history.size(), RECENT_EVENTS):
		var event: Dictionary = history[-1 - offset]
		var verdict := _text(event.get("verdict"))
		var assessment := _dict(event.get("assessment"))
		events.append({
			"heading": "%s · %s" % [_text(event.get("kind")), _text(event.get("actor"))],
			"detail": _text(event.get("detail")), "verdict": verdict, "verdict_class": verdict_class(verdict),
			"evidence": "quadrant=%s · evidence=%s" % [_text(event.get("quadrant")), _join(event.get("evidence"), ", ")],
			"assessment": "typed=%s · policy=%s · factors=%s" % [
				_text(assessment.get("schema"), "legacy"), _text(assessment.get("policy_version")), _join(assessment.get("risk_factors"), ", ")],
		})
	var guardrails := []
	for key: String in world["guardrails"]:
		guardrails.append({"label": _text(key.replace("_", " ")), "enabled": world["guardrails"][key] == true})
	var questions := PackedStringArray()
	for question: Variant in world["open_questions"]:
		questions.append(_text(question))
	var proposals := []
	for proposal: Dictionary in world["policy_proposals"]:
		var refs := PackedStringArray()
		for item: Variant in _array(proposal.get("based_on")):
			refs.append(_text(_dict(item).get("id")))
		proposals.append({
			"id": _text(proposal.get("proposal_id")), "version": _text(proposal.get("policy_version")),
			"state": _text(proposal.get("state")), "schema": _text(proposal.get("schema")),
			"approval": _text(proposal.get("requires_approval")), "auto_apply": _text(proposal.get("auto_apply")),
			"pattern": _text(proposal.get("pattern")), "change": _text(proposal.get("proposed_change")),
			"reason": _text(proposal.get("reason")), "created_at": _text(proposal.get("created_at")),
			"evidence": _text(", ".join(refs)),
		})
	return {
		"status": RUNNING, "tick": int(world["tick"]), "quadrant": world["quadrant"],
		"quadrants": quadrants, "actors": actors, "events": events, "guardrails": guardrails,
		"questions": questions, "proposals": proposals, "boundary": _text(response.get("boundary"), ""),
		"counts": {"events": int(counts["lv_events"]), "decisions": int(counts["lv_decisions"]), "state_rows": int(counts["lv_kv"])},
	}


static func verdict_class(verdict: String) -> String:
	if verdict.begins_with("danger"):
		return "danger"
	if verdict.begins_with("blocked"):
		return "blocked"
	return "held"


static func projection(world: Dictionary) -> Dictionary:
	var trust := {}
	for actor: Dictionary in world.get("actors", []):
		var score: Variant = actor.get("trust")
		trust[actor.get("id", "")] = int(score) if _is_number(score) else score
	var events: Array = world.get("events", [])
	var proposals: Array = world.get("policy_proposals", [])
	var last_event: Dictionary = events.back() if not events.is_empty() else {}
	var last_proposal: Dictionary = proposals.back() if not proposals.is_empty() else {}
	return {
		"tick": int(world["tick"]) if world.has("tick") else null, "quadrant": world.get("quadrant"), "trust": trust,
		"open_questions": (world.get("open_questions", []) as Array).size(), "events": events.size(),
		"last_verdict": last_event.get("verdict"), "last_assessment_schema": _dict(last_event.get("assessment")).get("schema"),
		"policy_proposals": proposals.size(),
		"last_policy_proposal": null if last_proposal.is_empty() else {
			"proposal_id": last_proposal.get("proposal_id"), "policy_version": last_proposal.get("policy_version"),
			"state": last_proposal.get("state"), "requires_approval": last_proposal.get("requires_approval"),
			"auto_apply": last_proposal.get("auto_apply"),
		},
	}


static func _text(value: Variant, fallback := "—") -> String:
	if value == null:
		return fallback
	var raw := str(int(value)) if _is_number(value) else str(value)
	if raw.is_empty():
		return fallback
	# Plain Labels render markup literally. Flatten control characters and discard
	# direction overrides so untrusted text cannot masquerade as adjacent fields.
	var text := ""
	for i in mini(raw.length(), TEXT_LIMIT):
		var code := raw.unicode_at(i)
		if code < 32 or (code >= 127 and code <= 159):
			text += " "
		elif not ((code >= 0x202a and code <= 0x202e) or (code >= 0x2066 and code <= 0x2069)):
			text += raw[i]
	return text + ("…" if raw.length() > TEXT_LIMIT else "")


static func _join(value: Variant, separator: String) -> String:
	var text := ""
	for item: Variant in _array(value):
		if not text.is_empty():
			text += separator
		text += _text(item)
		if text.length() > TEXT_LIMIT:
			return text.left(TEXT_LIMIT) + "…"
	return text if not text.is_empty() else "—"


static func _array(value: Variant) -> Array:
	return value if value is Array else []


static func _dict(value: Variant) -> Dictionary:
	return value if value is Dictionary else {}


static func _is_number(value: Variant) -> bool:
	return value is int or (value is float and is_finite(value) and value == floor(value))
