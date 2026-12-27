extends SceneTree
## BL-0167 job 1a behaviour pre-gate (harness, runs in seconds before the suite; run 20261117-1939 root cause:
## a model follower hung the suite for 600 s).  Usage:
##   godot --headless --path . -s res://tools/advance_walker_check.gd
## LESSVILLE_WALKER_SCRIPT may point at another town_view script (absolute path) for harness unit tests.
## Contract = current behaviour, which an arc-length follower must keep: each call moves exactly `budget` along the
## polyline [pos] + path (corners included, budget carried across them); budget 0 does not move; waypoints whose arc
## position <= the distance travelled are popped IN PLACE (same Array); on arrival the path is empty and pos is the
## last point; a NEW path Array restarts from the current position; an empty path never moves.
## Every scenario has a tick cap, so a follower that stops making progress FAILS instead of looping; a follower that
## never returns from one call is killed by the harness deadline (behaviour_timeout_s) and reported as a hang.

var fails: Array = []


func _init() -> void:
	var path := OS.get_environment("LESSVILLE_WALKER_SCRIPT")
	var script = load(path if path != "" else "res://scripts/lessville/town_view.gd")
	var tv = script.new()
	_follow(tv, "agent L-path", Vector2(0, 0), [Vector2(100, 0), Vector2(100, 100), Vector2(200, 100)], 7.0, 0.0)
	_follow(tv, "background min_dist 0.1", Vector2(10, 10), [Vector2(10, 60), Vector2(70, 60)], 3.3, 0.1)
	_follow(tv, "single segment", Vector2(5, 5), [Vector2(55, 5)], 9.0, 0.0)
	_follow(tv, "big step over corners", Vector2(0, 0), [Vector2(10, 0), Vector2(10, 10), Vector2(30, 10)], 25.0, 0.0)
	_still(tv)
	_repath(tv)
	tv.free()
	if fails.is_empty():
		print("ADVANCE_WALKER_CHECK PASS: 6 scenarios")
		quit(0)
	else:
		for f in fails:
			print("ADVANCE_WALKER_CHECK FAIL: " + str(f))
		quit(1)


static func _cum(start: Vector2, path: Array) -> Array:
	var out: Array = []
	var prev := start
	var acc := 0.0
	for p: Vector2 in path:
		acc += prev.distance_to(p)
		out.append(acc)
		prev = p
	return out


static func _at(start: Vector2, path: Array, dist: float) -> Vector2:
	var prev := start
	var left := dist
	for p: Vector2 in path:
		var l := prev.distance_to(p)
		if left <= l:
			return prev + (p - prev) * (left / maxf(l, 0.000001))
		left -= l
		prev = p
	return path[-1] if not path.is_empty() else start


func _walker(start: Vector2, path: Array) -> Dictionary:
	return {"pos": start, "path": path, "dir": Vector2.RIGHT, "moving": false, "phase": 0.0, "alpha": 1.0, "hidden": false}


func _follow(tv, name: String, start: Vector2, pts: Array, budget: float, min_dist: float) -> void:
	var path: Array = pts.duplicate()
	var v := _walker(start, path)
	var cum := _cum(start, pts)
	var total: float = cum[-1]
	var cap := int(ceil(total / budget)) + 3
	for k in range(1, cap + 1):
		tv._advance_walker(v, budget, min_dist)
		var dist := minf(k * budget, total)
		var want := _at(start, pts, dist)
		var got: Vector2 = v["pos"]
		if got.distance_to(want) > 0.01:
			fails.append("%s: tick %d pos %s, expected %s (%.2f along the polyline)" % [name, k, str(got), str(want), dist])
			return
		if not is_same(v["path"], path):
			fails.append("%s: tick %d v[\"path\"] was replaced; pop waypoints in place (same Array)" % [name, k])
			return
		var left := 0
		var unsure := 0
		for c in cum:
			if float(c) > dist + 0.001:
				left += 1
			elif absf(float(c) - dist) <= 0.001:
				unsure += 1
		var n: int = (v["path"] as Array).size()
		if n < left or n > left + unsure:
			fails.append("%s: tick %d path has %d waypoints left, expected %d (waypoints at arc <= %.2f must be popped)" % [name, k, n, left, dist])
			return
		if dist >= total:
			if n != 0:
				fails.append("%s: arrived but path not empty (%d left)" % [name, n])
			return
	fails.append("%s: did not arrive within %d ticks (tick cap)" % [name, cap])


func _still(tv) -> void:
	var v := _walker(Vector2(3, 4), [Vector2(50, 4)])
	tv._advance_walker(v, 0.0, 0.0)
	if (v["pos"] as Vector2).distance_to(Vector2(3, 4)) > 0.001 or (v["path"] as Array).size() != 1:
		fails.append("budget 0 moved the walker or popped a waypoint")
	var e := _walker(Vector2(8, 9), [])
	for k in 3:
		tv._advance_walker(e, 10.0, 0.0)
	if (e["pos"] as Vector2).distance_to(Vector2(8, 9)) > 0.001:
		fails.append("empty path moved the walker to %s" % str(e["pos"]))


func _repath(tv) -> void:
	var v := _walker(Vector2(0, 0), [Vector2(100, 0)])
	tv._advance_walker(v, 30.0, 0.0)
	var here: Vector2 = v["pos"]
	var p2: Array = [Vector2(30, 40), Vector2(60, 40)]
	v["path"] = p2
	tv._advance_walker(v, 20.0, 0.0)
	var want := _at(here, [Vector2(30, 40), Vector2(60, 40)], 20.0)
	if (v["pos"] as Vector2).distance_to(want) > 0.01:
		fails.append("new path Array: pos %s, expected %s (restart from the current position)" % [str(v["pos"]), str(want)])
		return
	for k in 10:
		tv._advance_walker(v, 20.0, 0.0)
	if (v["pos"] as Vector2).distance_to(Vector2(60, 40)) > 0.01 or not p2.is_empty():
		fails.append("new path: did not arrive at (60, 40) with an empty path (pos %s, %d left)" % [str(v["pos"]), p2.size()])
