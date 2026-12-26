extends SceneTree
## Scan for junction holding spots: points on nav (holes excluded) near a junction,
## ranked by clearance to every keep-left walking polyline through it
## (all node-pair routes, named r=20 and background r=7).  Scratch tool.
const TownView = preload("res://scripts/lessville/town_view.gd")
func _init() -> void:
	var tv: Control = TownView.new()
	root.add_child(tv)
	if tv._adj.is_empty():
		tv._ready()
	var segs: Array = []
	var names: Array = tv.NODES.keys()
	for a: String in names:
		for g: String in names:
			if a == g or a == "S" or g == "S" or a == "W" or g == "W":
				continue
			var path: Array = tv._path(a, g)
			if path.size() < 2:
				continue
			for r in [20.0, 7.0]:
				var off_ok: Array = [0.0]
				for j in range(1, path.size()):
					var o := 0.0
					if (path[j - 1] as Vector2).distance_to(path[j]) > 1.0 and tv._leg_offsettable(path[j - 1], path[j]):
						o = tv._leg_off(path[j - 1], path[j], r)
					off_ok.append(o)
				var built: Array = []
				for _t in 8:
					built = tv._offset_poly(path[0], path, off_ok)
					if int(built[2]) < 0:
						break
					off_ok[int(built[2])] = 0.0
				var poly: Array = built[0]
				for k in range(1, poly.size()):
					segs.append([poly[k - 1], poly[k], r])
	for jn: String in OS.get_environment("JS_NODES").split(","):
		var J: Vector2 = tv.NODES[jn]
		var cands: Array = []
		for dx in range(-110, 111, 2):
			for dy in range(-110, 111, 2):
				var p := J + Vector2(dx, dy)
				if not tv.nav_contains(p, 0.0):
					continue
				var clr := INF  # min over polylines of (distance - passer r)
				for sg: Array in segs:
					var q := Geometry2D.get_closest_point_to_segment(p, sg[0], sg[1])
					clr = minf(clr, p.distance_to(q) - float(sg[2]))
				# room from the nav edge: distance to nearest non-nav sample
				var edge := 0.0
				for rr in range(1, 30):
					var ok := true
					for ang in 16:
						if not tv.nav_contains(p + Vector2.from_angle(TAU * ang / 16.0) * rr, 0.0):
							ok = false
							break
					if not ok:
						break
					edge = rr
				cands.append([clr, edge, p])
		cands.sort_custom(func(x, y): return minf(x[0], x[1] + 4.0) > minf(y[0], y[1] + 4.0))
		var out := []
		for c: Array in cands.slice(0, 12):
			out.append("(%d,%d) clr%.1f edge%d" % [int(c[2].x), int(c[2].y), c[0], int(c[1])])
		print("[jspots] ", jn, " d<=110: ", ", ".join(PackedStringArray(out)))
	quit(0)
