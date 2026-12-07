func _update_walkers(delta: float) -> void:
	var agents: Array = state.get("agents", [])
	var c: Dictionary = state.get("clock", {})
	var paused := bool(c.get("paused", true))
	var speed := 0.0 if paused else WALK_SPEED * sqrt(clampf(float(c.get("speed", 1)), 1.0, 8.0))
	for i in agents.size():
		var a: Dictionary = agents[i]
		var id := String(a.get("id"))
		var g := _goal_for(a, i)
		if not _vis.has(id):
			var start: Vector2 = g["point"]
			var start_dir := Vector2.RIGHT
			var start_alpha := 0.0 if bool(g["hidden"]) else 1.0
			var sp := agent_pose(a, i, sim_time() if not state.is_empty() else 0.0)
			if not sp.is_empty():
				start = sp["pos"]
				start_dir = sp["dir"]
				start_alpha = 1.0
			_vis[id] = {"pos": start, "path": [], "goal": String(g["node"]) + str(g["point"]),
				"alpha": start_alpha, "dir": start_dir, "hidden": bool(g["hidden"]),
				"seated": bool(sp.get("seated", false)) if not sp.is_empty() else bool(g.get("seated", false)),
				"facing": String(sp.get("facing", g.get("facing", "s"))) if not sp.is_empty() else String(g.get("facing", "s")),
				"moving": false, "phase": 0.0, "vel": Vector2.ZERO, "poly": [], "s": 0.0}
			continue
		var v: Dictionary = _vis[id]
		var key := String(g["node"]) + str(g["point"])
		if key != String(v["goal"]):
			v["goal"] = key
			var pts: Array = _path(_best_start(v["pos"], String(g["node"])), String(g["node"]))
			var path: Array = []
			for p: Vector2 in pts:
				if path.is_empty() and (v["pos"] as Vector2).distance_to(p) < 6.0:
					continue
				path.append(p)
			if path.is_empty() or (path[-1] as Vector2).distance_to(g["point"]) > 1.0:
				path.append(g["point"])
			v["path"] = path
			v["poly"] = [(v["pos"] as Vector2)] + path
			v["s"] = 0.0
			v["wait"] = 0.0
		v["hidden"] = bool(g["hidden"]) or (bool(g.get("arrive_hidden", false)))
		if bool(g["hidden"]) and float(v["alpha"]) <= 0.01:
			# Already out of sight (indoors / on the bus): relocate silently, no ghost walk.
			v["pos"] = g["point"]
			v["path"] = []
			v["poly"] = []
			v["s"] = 0.0
			v["moving"] = false
			v["vel"] = Vector2.ZERO
			continue
		var path_now: Array = v["path"]
		var budget := speed * delta
		var start_pos: Vector2 = v["pos"]
		# Hidden agents leaving a building first fade in at the door, then walk.
		var fading_in: bool = float(v["alpha"]) < 1.0 and not path_now.is_empty()
		if fading_in:
			v["alpha"] = minf(1.0, float(v["alpha"]) + delta * FADE_RATE)
			budget *= float(v["alpha"])
		
		if not (v["poly"] as Array).is_empty():
			var poly: Array = v["poly"]
			var total_len := 0.0
			for i in range(1, poly.size()):
				total_len += (poly[i] as Vector2).distance_to(poly[i - 1])
			
			var new_s := float(v["s"]) + budget
			if new_s > total_len:
				new_s = total_len
			v["s"] = new_s
			v["pos"] = _poly_point(poly, new_s)
			
			# Update path by popping points that are behind current s
			var acc := 0.0
			while not path_now.is_empty():
				var next_pt: Vector2 = path_now[0]
				var prev_pt: Vector2 = poly[0] if path_now.size() == poly.size() - 1 else poly[poly.size() - path_now.size()]
				# Actually, simpler: iterate poly segments
				# We need to know which segment we are in.
				# Let's just re-calculate remaining path based on s.
				# The spec says: "Keep v["path"] as the REMAINING waypoints (pop the points whose arc position is <= s)"
				# So we iterate through the original path points (which are poly[1:])
				# and remove them if their cumulative distance from start is <= s.
				break # We'll do this in a separate loop below to avoid confusion
			# Properly update path
			var remaining: Array = []
			var cum := 0.0
			for i in range(1, poly.size()):
				var seg_len := (poly[i] as Vector2).distance_to(poly[i - 1])
				cum += seg_len
				if cum > new_s:
					remaining.append(poly[i])
			v["path"] = remaining
			
			# Facing
			if new_s > 0.0 and new_s < total_len:
				var seg_idx := 0
				var acc2 := 0.0
				for i in range(1, poly.size()):
					var sl := (poly[i] as Vector2).distance_to(poly[i - 1])
					if new_s <= acc2 + sl:
						seg_idx = i
						break
				 acc2 += sl
				if seg_idx > 0:
					var a: Vector2 = poly[seg_idx - 1]
					var b: Vector2 = poly[seg_idx]
					if a.distance_to(b) > 0.01:
						v["dir"] = (b - a).normalized()
		else:
			v["path"] = []
			v["s"] = 0.0

		var moved: Vector2 = (v["pos"] as Vector2) - start_pos
		v["vel"] = moved / maxf(delta, 0.0001)
		v["moving"] = moved.length() > 0.02
		if bool(v["moving"]):
			v["phase"] = float(v["phase"]) + moved.length() / WALK_STRIDE
		if (v["path"] as Array).is_empty():
			v["wait"] = float(v.get("wait", 0.0)) + delta
			if bool(v["hidden"]) and float(v["wait"]) > DOOR_PAUSE:
				v["alpha"] = maxf(0.0, float(v["alpha"]) - delta * FADE_RATE)
			elif bool(v["hidden"]):
				pass
			else:
				v["alpha"] = minf(1.0, float(v["alpha"]) + delta * FADE_RATE)
		if bool(g.get("seated", false)) and (v["path"] as Array).is_empty():
			v["seated"] = true
			v["moving"] = false
			v["vel"] = Vector2.ZERO
			v["facing"] = String(g.get("facing", "s"))
			var f := String(v["facing"])
			if f == "e":
				v["dir"] = Vector2.RIGHT
			elif f == "w":
				v["dir"] = Vector2.LEFT
			elif f == "n":
				v["dir"] = Vector2.UP
			else:
				v["dir"] = Vector2.DOWN
		else:
			v["seated"] = false
