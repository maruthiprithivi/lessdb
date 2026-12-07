extends RefCounted
## Explicit walkable polygons for the Lessville town map (1536 x 1024, map px).
##
## The town is drawn in the existing top-down / three-quarter projection, so
## "where a pedestrian may stand" is a flat polygon set rather than a physics
## world.  The set is a union of:
##
##   * SIDEWALK corridors - one quad per edge of the street graph in
##     town_view.gd (NODES / EDGES).  The graph already traces the paved walks,
##     so a corridor of HALF px either side of an edge covers the pavement
##     without reaching the roadway, the grass beds or the building interiors.
##   * SIDEWALK plazas - paved areas wider than one edge.  Today that is the
##     covered waiting area under and in front of the bus shelter.
##   * CROSSINGS - the two painted zebra crossings plus the bus boarding apron
##     at the shelter door, where a rider steps off the curb into the bus.
##
## Both routing (town_view._path) and containment use this same set: every
## pedestrian sample can be tested with contains() and the routing polyline is
## built from the corridor centre lines, so a route can never leave the union.
##
## All coordinates are map pixels.  contains() allows a small epsilon so a point
## sitting exactly on a polygon edge still counts as inside.

const EPS := 2.0

## Street-graph edge + half width of its sidewalk corridor (map px).
const CORRIDORS := [
	["A", "B", 22.0],   # home front path
	# B-C painted continuous band 77 px (D: p75 lows+2 / p25 highs-2),
	# A4c (review 3 Dec 23:25): [-20, 57] = y 465..542 on the node line y=485.
	# South edge would cover a planter (foliage top y=531, x=308..348) and a
	# bollard (cap top y=539, x=388..400); those are cut out in HOLES, 2 px
	# clear.  The C-junction bollard at ~(505,516) sits on C-K (pre-existing)
	# and is not holed here.
	["B", "C", -20.0, 57.0],
	["B", "W", 16.0],   # west exit
	["C", "D", 20.0],   # plaza -> office front
	["D", "F", 16.0],   # office frontage
	# Wide streets (BL-0148 D/A, 30 Nov): [a, b, lo, hi] = the continuous painted
	# band measured from town.png (tools/pavement/retrace.py: p75 of run lows + 2,
	# p25 of run highs - 2, never narrower than the old corridor), as signed
	# distances along n = (-d.y, d.x) for d = unit(b - a).  Only streets whose
	# painted band is >= 84 px (two named walkers side by side) are re-traced.
	["F", "E", -57.75, 56.0],  # office door plaza
	["F", "G", 14.0],   # office -> east plaza
	["G", "H", 16.0],   # east plaza corner
	["H", "T", -23.5, 68.0],   # terrace south edge (painted band 92 px)
	["T", "I", 12.0],   # terrace east edge -> cafe door
	["I", "J", 22.0],   # cafe door
	["T", "X", 16.0],   # east exit (was H-X; H-X ran along H-T's pavement, within 4 px of it)
	["C", "K", -22.0, 68.0],   # plaza -> shelter (painted band 90 px)
	["K", "N", 22.0],   # shelter front -> bench
	["K", "L", -29.75, 58.0],  # fountain promenade west (painted band 88 px)
	["L", "M", 26.0],   # fountain promenade (east)
	["M", "H", 22.0],   # east promenade
	# K-SW (through the bus shelter) removed (review 30 Nov): the west crossing is
	# reached from B across the painted west plaza (measured 117-121 px wide).
	["SW", "SWN", -52.0, 60.0],
	# West edge at -47 (was -52): clears the base of the bollard at map
	# (166..184, 533..583) by 2 px (A attempt 4, review 30 Nov 11:53).
	["SWN", "B", -47.0, 60.0],
	["SW", "S", 24.0],  # west crossing -> trail gate (zebra only)
]

## Paved sidewalk areas that are not a single graph edge.
const PLAZAS := [
	{
		"name": "bus_shelter",
		# Covered waiting area: the shelter footprint plus the pavement in front
		# of it, stopping at the yellow curb (y = 734).
		"poly": [Vector2(350, 592), Vector2(565, 592), Vector2(565, 732), Vector2(350, 732)],
	},
]

## Marked crossings and the bus boarding apron.
const CROSSINGS := [
	{
		"name": "crossing_west",
		# Painted zebra across the road at x ~ 172..266, joined to both curbs.
		"poly": [Vector2(158, 726), Vector2(278, 726), Vector2(278, 912), Vector2(158, 912)],
	},
	{
		"name": "crossing_east",
		# Painted zebra by the cafe corner at x ~ 1249..1337.
		"poly": [Vector2(1238, 726), Vector2(1348, 726), Vector2(1348, 912), Vector2(1238, 912)],
	},
	{
		"name": "bus_boarding",
		# Curb -> bus door (BUS_DOOR 545,772).  Boarding is the one place a
		# pedestrian may stand on the roadway without a zebra.
		"poly": [Vector2(478, 726), Vector2(606, 726), Vector2(606, 806), Vector2(478, 806)],
	},
]


## Painted objects standing inside a corridor band: never walkable (holes cut out
## of the union by contains_any).  Map px, measured on town.png.
const HOLES := [
	{
		"name": "kl_planter",
		# Flower planter south of K-L (foliage 573..612 x 705..757); the K-L
		# band's south edge (y ~720 here) cut across its top (A attempt 4).
		"poly": [Vector2(571, 703), Vector2(613, 703), Vector2(613, 760), Vector2(571, 760)],
	},
	{
		"name": "bc_planter",
		# Shrub south of B-C (foliage 308..348 x 531..~565).  The 77 px band's
		# south edge (y=542) cut its top; 2 px clear of the measured top (y=531).
		"poly": [Vector2(306, 529), Vector2(350, 529), Vector2(350, 565), Vector2(306, 565)],
	},
	{
		"name": "bc_bollard",
		# Bollard south of B-C, cap top y=539 at x=388..400; 2 px clear.
		"poly": [Vector2(385, 537), Vector2(403, 537), Vector2(403, 575), Vector2(385, 575)],
	},
]


static func in_hole(p: Vector2) -> bool:
	for h: Dictionary in HOLES:
		if Geometry2D.is_point_in_polygon(p, PackedVector2Array(h["poly"])):
			return true
	return false


## Build the polygon list from the street-graph nodes.
## Returns [{kind: "sidewalk"|"crossing", name: String, poly: PackedVector2Array}].
static func build(nodes: Dictionary) -> Array:
	var out: Array = []
	for c: Array in CORRIDORS:
		var a: Vector2 = nodes[c[0]]
		var b: Vector2 = nodes[c[1]]
		out.append({
			"kind": "sidewalk",
			"name": "walk_%s_%s" % [c[0], c[1]],
			"poly": corridor(a, b, float(c[2])) if c.size() == 3 else corridor_lr(a, b, float(c[2]), float(c[3])),
		})
	for p: Dictionary in PLAZAS:
		out.append({"kind": "sidewalk", "name": String(p["name"]), "poly": PackedVector2Array(p["poly"])})
	for p: Dictionary in CROSSINGS:
		out.append({"kind": "crossing", "name": String(p["name"]), "poly": PackedVector2Array(p["poly"])})
	return out


## A rectangle of `half` px either side of the segment a-b.
static func corridor(a: Vector2, b: Vector2, half: float) -> PackedVector2Array:
	var n := (b - a).normalized().orthogonal() * half
	return PackedVector2Array([a + n, b + n, b - n, a - n])


## Quad from lo to hi px along n = (-d.y, d.x) of the segment a-b (d = unit(b - a)).
static func corridor_lr(a: Vector2, b: Vector2, lo: float, hi: float) -> PackedVector2Array:
	var d := (b - a).normalized()
	var n := Vector2(-d.y, d.x)
	return PackedVector2Array([a + n * lo, b + n * lo, b + n * hi, a + n * hi])


## [lo, hi] band of edge a->b (signed along n = (-d.y, d.x)), or [] when the
## edge has no corridor.  Symmetric corridors give [-half, half].
static func band(na: String, nb: String) -> Array:
	for c: Array in CORRIDORS:
		var lo := -float(c[2]) if c.size() == 3 else float(c[2])
		var hi := float(c[2]) if c.size() == 3 else float(c[3])
		if c[0] == na and c[1] == nb:
			return [lo, hi]
		if c[0] == nb and c[1] == na:
			return [-hi, -lo]
	return []


## True when p is inside `poly`, or within `eps` of one of its edges.
static func contains(poly: PackedVector2Array, p: Vector2, eps: float = EPS) -> bool:
	if Geometry2D.is_point_in_polygon(p, poly):
		return true
	var n := poly.size()
	for i in n:
		var a := poly[i]
		var b := poly[(i + 1) % n]
		if p.distance_to(Geometry2D.get_closest_point_to_segment(p, a, b)) <= eps:
			return true
	return false


## True when any polygon in `polys` (as returned by build) contains p.
static func contains_any(polys: Array, p: Vector2, eps: float = EPS) -> bool:
	if in_hole(p):
		return false
	for entry: Dictionary in polys:
		if contains(entry["poly"], p, eps):
			return true
	return false


## Nearest point inside the union of `polys`, used to keep cosmetic offsets on
## the pavement.  Returns p unchanged when it is already walkable.
static func clamp_inside(polys: Array, p: Vector2) -> Vector2:
	if contains_any(polys, p):
		return p
	var best := p
	var best_d := INF
	for entry: Dictionary in polys:
		var poly: PackedVector2Array = entry["poly"]
		var centre := Vector2.ZERO
		for v: Vector2 in poly:
			centre += v
		centre /= maxf(float(poly.size()), 1.0)
		var n := poly.size()
		for i in n:
			var a := poly[i]
			var b := poly[(i + 1) % n]
			var q := Geometry2D.get_closest_point_to_segment(p, a, b)
			var d := p.distance_to(q)
			if d < best_d:
				best_d = d
				# Nudge a little toward the polygon centre so the result is not
				# exactly on the boundary.
				best = q.lerp(centre, 0.02)
	if in_hole(best):
		best = _out_of_hole(best)
	return best


## Nearest point just outside the hole containing p (1 px clear of its edge).
static func _out_of_hole(p: Vector2) -> Vector2:
	for h: Dictionary in HOLES:
		var poly := PackedVector2Array(h["poly"])
		if not Geometry2D.is_point_in_polygon(p, poly):
			continue
		var best := p
		var best_d := INF
		var n := poly.size()
		for i in n:
			var q := Geometry2D.get_closest_point_to_segment(p, poly[i], poly[(i + 1) % n])
			if p.distance_to(q) < best_d:
				best_d = p.distance_to(q)
				var e := poly[(i + 1) % n] - poly[i]
				best = q + Vector2(e.y, -e.x).normalized()  # outward for a clockwise-in-screen ring
		return best
	return p
