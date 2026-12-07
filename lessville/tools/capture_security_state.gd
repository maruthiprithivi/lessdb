extends SceneTree
## Sample security state through the same GET client as the observer, or project a saved response.

const Api = preload("res://scripts/lessville/api_client.gd")
const Model = preload("res://scripts/lessville/security_lab_model.gd")
const BOUNDARY := "Observed score changes and policy proposals are deterministic application evidence; proposals require approval and never auto-apply, and this is not model self-awareness or a security certification."
const USAGE := "capture_security_state.gd [--url BASE_URL | --state FILE] [--seconds 15] [--interval 1] [--out FILE]"


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args == PackedStringArray(["--help"]):
		print(USAGE)
		quit()
		return
	var options := _options(args)
	if options.is_empty():
		_fail("Invalid arguments. " + USAGE)
		return

	var samples: Array[Dictionary] = []
	if options.has("--state"):
		var state := FileAccess.open(options["--state"], FileAccess.READ)
		if state == null:
			_fail("Could not read the security state file")
			return
		var world := Model.world_from_response(JSON.parse_string(state.get_as_text()))
		if world.is_empty():
			_fail("Invalid security state response in the input file")
			return
		samples.append(Model.projection(world))
	else:
		var api := Api.new()
		root.add_child(api)
		if not api.requests_enabled:
			_fail("Backend not reachable (offline check)")
			return
		if options.has("--url"):
			api.base_url = String(options["--url"]).rstrip("/")
		var end := Time.get_ticks_msec() + int(options["--seconds"] * 1000.0)
		var interval: float = options["--interval"]
		while samples.is_empty() or Time.get_ticks_msec() < end:
			api.read_security_state.call_deferred()
			var response: Array = await api.reply
			var world := Model.world_from_response(response[2]) if response[1] else {}
			if world.is_empty():
				_fail("Backend not reachable or returned invalid security state")
				return
			samples.append(Model.projection(world))
			if Time.get_ticks_msec() + interval * 1000.0 >= end:
				break
			await create_timer(interval).timeout

	var report := _report(samples)
	var out := FileAccess.open(options["--out"], FileAccess.WRITE)
	if out == null:
		_fail("Could not open the learning report for writing")
		return
	out.store_string(JSON.stringify(report, "  ") + "\n")
	out.flush()
	if out.get_error() != OK:
		_fail("Could not write the learning report")
		return
	var summary := {}
	for key: String in ["ok", "sample_count", "tick_start", "tick_end", "quadrants_seen", "event_count_end",
			"last_verdict", "assessment_schema", "policy_proposal_count_end", "policy_proposals"]:
		summary[key] = report[key]
	print(JSON.stringify(summary))
	quit()


static func _options(args: PackedStringArray) -> Dictionary:
	var options := {}
	var allowed := ["--url", "--state", "--seconds", "--interval", "--out"]
	if args.size() % 2 != 0:
		return {}
	for i in range(0, args.size(), 2):
		var key := args[i]
		var value := args[i + 1]
		if key not in allowed or options.has(key) or value.is_empty() or value.begins_with("--"):
			return {}
		options[key] = value
	if options.has("--url"):
		var url: String = options["--url"]
		if options.has("--state") or not (url.begins_with("http://") or url.begins_with("https://")):
			return {}
	for key: String in ["--seconds", "--interval"]:
		var value: String = options.get(key, "15" if key == "--seconds" else "1")
		if not value.is_valid_float() or not is_finite(value.to_float()):
			return {}
		options[key] = maxf(1.0 if key == "--seconds" else 0.2, value.to_float())
	if not options.has("--out"):
		options["--out"] = "security-learning-capture.json"
	return options


static func _report(samples: Array[Dictionary]) -> Dictionary:
	var first: Dictionary = samples.front()
	var last: Dictionary = samples.back()
	var quadrants := []
	for sample: Dictionary in samples:
		if sample["quadrant"] not in quadrants:
			quadrants.append(sample["quadrant"])
	quadrants.sort()
	return {
		"ok": true, "source": "observer-only security lab state feed", "deterministic_policy_boundary": true,
		"sample_count": samples.size(), "tick_start": first["tick"], "tick_end": last["tick"],
		"quadrants_seen": quadrants, "trust_start": first["trust"], "trust_end": last["trust"],
		"event_count_start": first["events"], "event_count_end": last["events"], "last_verdict": last["last_verdict"],
		"assessment_schema": last["last_assessment_schema"], "policy_proposal_count_end": last["policy_proposals"],
		"policy_proposals": last["last_policy_proposal"], "samples": samples, "boundary": BOUNDARY,
	}


func _fail(message: String) -> void:
	printerr("ERROR: ", message)
	quit(1)
