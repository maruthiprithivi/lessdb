extends Control
const SeatCatalog = preload("res://scripts/lessville/seat_catalog.gd")
const Atmosphere = preload("res://scripts/lessville/world_atmosphere.gd")
const Attire = preload("res://scripts/lessville/attire.gd")
## Renders the neighbourhood from the latest service snapshot. Purely presentational:
## positions are interpolated from LessDB-backed travel records, never decided here.

signal agent_clicked(id: String)
signal place_clicked(loc: String)

const Nav = preload("res://scripts/lessville/town_nav.gd")
const MAP_W := 1536.0
const MAP_H := 1024.0
const NODES := {
	"A": Vector2(258, 340), "B": Vector2(258, 485), "W": Vector2(-60, 485), "C": Vector2(500, 485),
	"D": Vector2(520, 420), "E": Vector2(820, 352), "F": Vector2(820, 420), "G": Vector2(1120, 410),
	"H": Vector2(1120, 530), "I": Vector2(1440, 410), "J": Vector2(1440, 352), "X": Vector2(1600, 500),
	"K": Vector2(500, 665), "L": Vector2(820, 655), "M": Vector2(1160, 665), "N": Vector2(470, 712),
	"SW": Vector2(215, 665), "S": Vector2(215, 1080),
	"T": Vector2(1425, 515), "SWN": Vector2(216.7, 658),
}
const EDGES := [["A", "B"], ["B", "C"], ["B", "W"], ["C", "D"], ["D", "F"], ["F", "E"], ["F", "G"], ["G", "H"],
	["H", "T"], ["T", "I"], ["I", "J"], ["T", "X"], ["C", "K"], ["K", "N"], ["K", "L"], ["L", "M"], ["M", "H"],
	["SW", "SWN"], ["SWN", "B"], ["SW", "S"]]
const LOC_NODE := {"home": "A", "office": "E", "cafe": "J", "park": "L", "bus_stop": "N", "grocery": "X",
	"gym": "X", "school": "X", "trail": "S", "away": "W", "transit": "C"}
const INDOOR := ["home", "office", "cafe"]
const HOTSPOTS := {
	"home": Rect2(90, 0, 340, 360), "office": Rect2(600, 20, 490, 370), "cafe": Rect2(1200, 100, 320, 290),
	"park": Rect2(700, 440, 250, 190), "bus_stop": Rect2(360, 600, 280, 160),
}
const TAGS := {"home": Vector2(258, 18), "office": Vector2(845, 20), "cafe": Vector2(1360, 92),
	"park": Vector2(825, 440), "bus_stop": Vector2(470, 598)}
## Street lamps, door lanterns and sconces are loaded from config/scene_lamps.json,
## which is derived from town.png (tools/art/derive_scene_lamps.py) — not a hand-drawn list.
## Tree-canopy regions (map pixels) that shear with the wind.
const FOLIAGE := [
	Rect2(0, 0, 170, 170), Rect2(360, 0, 230, 130), Rect2(1080, 0, 150, 150),
	Rect2(1450, 0, 86, 180), Rect2(700, 430, 90, 170), Rect2(900, 430, 90, 170),
	Rect2(0, 890, 1536, 134), Rect2(200, 600, 140, 90), Rect2(1280, 360, 80, 90),
]
## Window light is clipped to assets/game/locations/town_glass_mask.png, derived
## from the pane pixels of town.png — not from hand-drawn rectangles.
var debug_anim := -1.0
const OUTDOOR_OFFSETS := [Vector2(-34, 0), Vector2(30, 6), Vector2(-4, 18), Vector2(52, -4), Vector2(-60, 14)]
const AGENT_COLORS := {"maya": Color("e9a23b"), "sam": Color("5b8def"), "lin": Color("4fb38a"),
	"ama": Color("d0679a"), "bo": Color("b4805a")}

var state: Dictionary = {}
var selected := ""
var hover_place := ""
var reduced_motion := false
var _state_age := 0.0
var _anim_t := 0.0
var _tex := {}
var _glass_tex: Texture2D
## Gate-only: draw the sky/ambient grade without lamp halos or warm window
## wash so the atmosphere check can diff local light effects against it.
var _lighting_reference := false
var _scene_lamps: Array[Dictionary] = []  # {pos: Vector2, kind: String}
var _adj := {}
var _rain_seed: Array[Vector2] = []
var _drawn_agents := {}  # id -> screen rect for picking
## Visual walkers: id -> {pos, path, goal, alpha, dir, hidden}. Purely presentational smoothing so
## characters walk the street graph at a steady pace instead of jumping between polled snapshots.
var _vis := {}
var _bg_vis := {}
var _last_t := -1.0
var _last_tex := {}  # id -> last Texture2D that actually drew
## Debug capture for the seat render checks: set to an agent id before a draw and
## read captured_character after it. The real _draw_agent fills it with the texture
## and rect it actually used for that agent; every _draw starts by clearing it.
var capture_character := ""
var captured_character: Dictionary = {}
const WALK_SPEED := 190.0  # map px per real second at x1
const FADE_RATE := 3.5
const DOOR_PAUSE := 0.3
## Map px of travel per walk-cycle step.  Keeps the two-frame cycle in step with
## the distance actually covered, so walkers never slide or skate.
const WALK_STRIDE := 34.0
## BL-0192: townsfolk share the resident scale, so they share the resident stride.
const BG_STRIDE := WALK_STRIDE
## One character system (results/lessville/CHARACTER-SYSTEM.md): every person in
## Town is a 96x112 sprite frame drawn at SeatCatalog.TOWN_SCALE map px per
## sprite px, feet on the ground point.  Cyclist rider art is parked (review 25 Nov
## 10:10: do (c) now); bicycles stay the pre-BL-0192 stick bikes until plan (a).
const CHAR_FRAME := Vector2(96, 112)
## agentd background_characters() id -> townsfolk sprite set
## (assets/game/characters/townsfolk, derived by tools/derive_townsfolk_sprites.py).
const TOWNSFOLK := {"citizen-01": "nora", "citizen-02": "ishaan", "citizen-03": "mei", "citizen-04": "ravi",
	"citizen-05": "sofia", "citizen-06": "theo", "citizen-07": "june", "citizen-08": "arun"}
const TOWNSFOLK_FRAMES := ["0", "1", "2", "back_0", "back_1"]
const BUS_STOP_X := 470.0
const BUS_EAST_STOP_X := 1050.0
const BUS_Y := 805.0
const BUS_DOOR := Vector2(545, 772)
## Fixed service route along the road: off-map west -> Lessville stop -> east
## stop -> off-map east.  The bus is parameterised by arc length `s` on this
## polyline; it never free-slides across the map.
const BUS_ROUTE := [Vector2(-320, 805), Vector2(470, 805), Vector2(1050, 805), Vector2(1860, 805)]
const BUS_CRUISE := 320.0  # map px per second between stops
## Presentational bus: phase idle -> approach (eases in before the stored arrival)
## -> dwell (waits for boarders, at least 3 s) -> depart -> dwell -> leave.
## Arrival and dwell times come from the service's bus record.
var _bus := {"phase": "idle", "s": 0.0, "t": 0.0, "arr": -1.0, "trip_id": "", "stop": -1}
var _bus_stops: Array = [
	{"id": "lessville", "pos": Vector2(BUS_STOP_X, BUS_Y), "s": 0.0, "dwell_min": 3.0, "dwell_max": 8.0},
	{"id": "plaza", "pos": Vector2(BUS_EAST_STOP_X, BUS_Y), "s": 0.0, "dwell_min": 3.0, "dwell_max": 3.0},
]
var _bus_stops_ready := false
var _nav: Array = []
## ---- BL-0148 step 2b path follower (hand-coded, Maruthi 29 Nov 2026 10:48 SGT via review) ----
## Walkers stay on their path polyline (arc length `s`, see _advance_walker) and
## avoid each other by speed only, so feet never leave the corridor centre line:
##  * follow: a walker never closes to within r_me + r_other + FOLLOW_PAD of a
##    walker AHEAD of it.  "Ahead" is decided on the first directed path segment
##    both walkers will still travel (looking past the next corner, and across a
##    merge at a junction): whoever is nearer that segment's end is ahead; a tie
##    goes to the lower id.  The Euclidean gap is checked too, so a corner cannot
##    hide a leader that is close in straight-line distance.
##  * west zebra: the stretch of SW-S where the overlap check counts pairs (feet
##    within 24 px of the painted zebra) plus r_me + R_NAMED_W + FOLLOW_PAD around
##    it is one-direction-at-a-time.  A walker may enter only when no walker going
##    the other way is inside (each judged with its own radius) and it is its
##    side's turn (sides strictly alternate while both are waiting; the side
##    holding the turn keeps it for a platoon, see DRAIN_MAX).  Otherwise it
##    stops at the zone edge ON its own path.
##  * a destination change while inside the zone that would reverse the walker
##    is applied after it has left the zone (it finishes crossing first); a
##    turn-round elsewhere, or setting off from a standstill, waits until it
##    would not land on top of a walker already going that way.
##  * no shared segment (e.g. a walker just turned off at a junction): keep
##    clear of it only while it is in front (within 60 deg) walking away
##    (within 60 deg); that cannot hold both ways round, so no mutual wait.
const FOLLOW_PAD := 4.0
const R_NAMED_W := 20.0
const R_BG_W := 7.0
## Where walkers' feet can be while the overlap check counts them for the west
## zebra (town_nav.gd crossing_west, x 158-278, y 726-912, grown by the check's
## 24 px ENTRY band).  The only street-graph edge there is SW-S (x = 215); the
## rectangle allows 6 px either side for the short chords a mid-street reroute
## starts with.  The zone runs on to y = 1010 so walkers coming up from the
## trail wait for their turn off the map (SW-S is crossing only, not pavement).
const ZEBRA_CORE := Rect2(209, 702, 12, 308)
const ZONE_REQ_TTL := 0.1
## Turns: the side that holds the zone keeps admitting walkers (a platoon walks
## on behind its front) while the other side is not waiting.  Once it is, only a
## walker expected to be out again within DRAIN_MAX s of the turn's start may
## still go; then the zone drains and the other side takes its turn.  This keeps
## every wait at the edge under the 10 s progress gate (the other side's turn
## drains within DRAIN_MAX, then this side goes).  Expected exits use the pace
## of the slowest walker already crossing the same way (a named walker, 190
## px/s, cannot pass a background walker, 72 px/s).
const DRAIN_MAX := 5.0
## A turn taken by a walker that has not stepped in yet is held for it this long.
const TURN_RESERVE := 2.0
## North of the zebra a walker waits for its turn where its keep-left offset on
## SWN-B is full (SWN sits on a named walker's zone edge, 44 px from the counted
## stretch; the ramp is 55 px), so walkers leaving northward pass it on the
## other side.  Everyone between there and the zone counts as in the zone.
const ZONE_HOLD := 103.0
var _obstacles: Array = []
var _walk_clock := 0.0
var _zone_req := {}  # walker id -> {"t": first request time, "dir": +1 south / -1 north, "seen": clock}
var _token := ""  # give-way token holder (walker id) or ""
var _token_run := 0.0
var _wc := {}  # diagnostics: run-entry wait classes (always on, read-only)
var _wc_cur := {}  # wid -> [chain name, contiguous wait s]
var _wc_cmax := {}
var _trips_started := 0  # G14 lock check: trips begun / finished, longest hold
var _trips_done := 0
var _lock_worst := [0.0, "", ""]
var _lock_run_px := 0.0  # longest single-file run any held walker had ahead
var _wc_max := {}  # chain name -> [max contiguous wait s, wid, pos]
var _s_wait_count := 0  # off-screen waits at the trail end S (episodes)
var _s_wait_max := 0.0
var _s_wait_total := 0.0
var _s_wait_over10 := 0
var _zone_owner := 0  # side holding the zone turn: +1 south, -1 north, 0 none yet
var _zone_turn_start := 0.0
var _zone_entered := false
## Standing spots (BL-0148, review 13:08): every walker idling outdoors gets its
## own spot, named or background, so no two bodies share one.  Spots come from
## art-walkable space only: the bench seats (config/seats.json) and the bus
## shelter plaza (town_nav PLAZAS).  A plaza spot keeps r + 20 + 2 + 10 px from every
## street-graph walking line (a passer never brushes a stander) and from every
## other spot and its access leg; the access leg runs at right angles from the
## nearest walking line (the spot's "lane" point).  Park: the bench first, then
## the plaza (review 13:48: no new walkable area).  "Transit" (C) idlers use the
## plaza too: C itself is a junction with corridors too narrow to stand aside.
const SPOT_PLAZA := Rect2(352, 594, 211, 136)
## Named characters' plaza spots (6 >= 5 named): each keeps 42 px from every
## walking line incl. the boarding leg K -> BUS_DOOR, 42 px from the others and
## their legs.  Background residents never take or crowd them (they keep
## 29 px from these spots and legs too), so a named character always has one.
const NAMED_SPOTS := [Vector2(545, 600), Vector2(394, 613), Vector2(352, 613), Vector2(394, 717),
	Vector2(352, 717)]
## Spot access inside the shelter plaza (not a through street; K-SW is gone):
## spots west of K step out at right angles from this line.
const PLAZA_ACCESS := [Vector2(500, 665), Vector2(352, 665)]
## Keep-left lane offset (review 13:08): on each street leg a walker drifts up to
## LANE_OFF px to the left of its heading, ramping over LANE_RAMP px from 0 at
## both ends (junctions, turns, spots and doors stay on the centre line).  The
## offset is built into the walker's polyline, so feet == P(s) still holds.
## Spots keep LANE_OFF more clearance so an offset passer still clears them.
const LANE_OFF := 10.0
const LANE_RAMP := 55.0
## Steepest sideways drift onto a lane (22 px over the 55 px ramp).
const LANE_OFF_MAX_SLOPE := 0.4
## Extra gap (px) between a chain holder and the junction it waits at.
const HOLD_GAP := 6.0
## Edges inside the bus-shelter plaza: wide enough to pass, not single-lane.
## The zebra stub SW-S is run by the zone (one direction at a time).
const NO_LOCK_EDGES := {"K|N": true, "N|K": true, "SW|S": true, "S|SW": true}
## Painted width (px) from which a street is two-way (two named walkers side
## by side, 2 x (20 + 22)); narrower streets are single-lane runs.
const WIDE_MIN := 84.0
## A walker waiting for a single-lane run stands this far before its entry
## junction, where its lane offset is full (exiters pass it on the other side).
const RUN_HOLD := 59.0
## Runs are requested once the walker is this close to its hold point.
const RUN_LOOK := 40.0
## Junctions (nodes of degree >= 3): a walker steps onto the stretch of its
## path through one (see _junction_spans; JUNCTION_R px either side of the node
## on centre-line legs) only when that stretch keeps clear (r + r' + 4) of the
## rest of the stretch of every walker already on its own.
const JUNCTION_R := 45.0
## Queue room (sum of 2r + 4 over the walkers) on each lane of SWN-B between the
## zone hold point and the B junction / the B hold point and the zone ramp.
const SWN_CAP := 100.0
## Give-way fallback (review 30 Nov, attempt 3): a walker blocked this long
## (well inside the 10 s limit) may take the give-way token.
const GIVE_WAY_AFTER := 5.0
## The token holder keeps the token until it has walked this long.
const GIVE_WAY_RUN := 2.0
## G14 (blocking fix): a walker held at a run mouth whose body stops a walker
## coming out steps back by its own width (2r) along the trail it came by, and
## stays there until the spot is clear (at most BACK_MAX s), then returns.
const BACK_MAX := 8.0
const BACK_COOL := 3.0
## Park bench: not used for idling (review 30 Nov); park idlers use plaza spots.
const SPOT_BENCH := {"N": "bus_bench"}
const BUS_BENCH_FEET := Vector2(455, 755)
## Background residents go out of sight at indoor and off-map places, like the
## named characters do.
const BG_HIDE_NODES := ["A", "E", "J", "X", "S", "W"]
var _spots := {}
var _spot_retry := {}
## Single-lane chains (review 13:48 head-on decision).  Every street corridor is
## narrower than two named body widths (80 px), so two walkers that cannot pass
## side by side on the lane offset (any pair with a named walker) never meet
## head-on inside one: a chain is a run of street edges between junctions or
## dead ends (interior nodes of degree 2), and it runs one direction at a time
## for such pairs.  A walker enters a chain only when nobody conflicting is on
## it (or has claimed it) going the other way and no older request is waiting
## at the other end; otherwise it holds HOLD_GAP short of the entry point.
## When the walker it waits for will come out along the holder's own chain (a
## swap), the younger request steps into a pocket on a third branch of the
## junction, lets it pass, and goes on.  Deterministic priority: first claim,
## then oldest request (walk clock), ties by walker id.
var _chains: Array = []  # chain index -> node names in order
var _edge_chain := {}  # "U|V" -> [chain index, +1 along chain order / -1 against]
var _chain_claim := {}  # chain index -> {wid: sign}
var _chain_half := {}  # chain index -> narrowest corridor half width on it
var _junctions: Array = []  # node positions of degree >= 3
var _chain_req := {}  # chain index -> {wid: {"t": walk clock, "sign": int, "seen": walk clock}}
var _pocket := {}  # wid -> walk clock when the pocket detour started
## Junction holding spots (A attempt 4, review 30 Nov 11:53): where two single-lane
## runs meet at a junction, a walker may be granted the first run alone when it
## reserves a holding spot at that junction; there it waits off every walking
## line for the next run.  [spot, largest walker radius it clears]: the spot's
## clearance to every keep-left walking line through the junction minus the
## passer's radius, measured by tools/_jspots.gd over all node-pair routes
## (named r 20 and background r 7 lanes).  Inside the existing nav only.
## No spot at C or F clears a named walker (r 20): named walkers keep the
## whole-run grant.
const JHOLD := {
	"C": [[Vector2(436, 515), 9.0]],
	"F": [[Vector2(776, 364), 16.0], [Vector2(864, 366), 16.0]],
}
var _jhold_res := {}  # "J:i" -> walker id holding / walking to that spot
var _spot_leaving := {}  # walker id -> spot it is walking off (still blocked until it is clear)
var _named_lane := {}  # NAMED_SPOTS entry -> its lane point (cache)  # walker id -> walk clock before which a full place is not re-scanned  # walker id -> {"node": String, "pos": Vector2, "r": float}  # someone has stepped into the zone during this turn


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP
	clip_contents = true
	for a: Array in EDGES:
		_adj[a[0]] = _adj.get(a[0], []) + [a[1]]
		_adj[a[1]] = _adj.get(a[1], []) + [a[0]]
	_nav = Nav.build(NODES)
	_ensure_bus_stops()
	_tex["town"] = load("res://assets/game/locations/town.png")
	_glass_tex = load("res://assets/game/locations/town_glass_mask.png")
	_load_scene_lamps()
	_tex["bus"] = load("res://assets/game/props/bus.png")
	for id: String in ["maya", "sam", "lin", "ama", "bo", "mochi"]:
		for i in 4:
			_tex["%s_%d" % [id, i]] = load("res://assets/game/characters/%s_%d.png" % [id, i])
	for id: String in ["maya", "sam", "lin", "ama", "bo"]:
		for i in 2:
			_tex["%s_back_%d" % [id, i]] = load("res://assets/game/characters/%s_back_%d.png" % [id, i])
		for i in (4 if id == "lin" else 2):
			var sp := "res://assets/game/characters/%s_seat_%d.png" % [id, i]
			if ResourceLoader.exists(sp):
				_tex["%s_seat_%d" % [id, i]] = load(sp)
		for facing: String in ["e", "w"]:
			for kind: String in ["seat", "type", "typing"]:
				var sp2 := "res://assets/game/characters/%s_%s_%s.png" % [id, kind, facing]
				if ResourceLoader.exists(sp2):
					_tex["%s_%s_%s" % [id, kind, facing]] = load(sp2)
	for name: String in ["town.cafe_table_a", "town.cafe_table_b"]:
		var fp := "res://assets/game/seats/fg/%s.png" % name
		if ResourceLoader.exists(fp):
			_tex["fg:" + name] = load(fp)
	for p: String in ["coffee", "milk", "grocery_bag", "backpack"]:
		_tex[p] = load("res://assets/game/props/%s.png" % p)
	for name: String in TOWNSFOLK.values():
		for fr: String in TOWNSFOLK_FRAMES:
			var tp := "res://assets/game/characters/townsfolk/%s_%s.png" % [name, fr]
			if ResourceLoader.exists(tp):
				_tex["tf:%s_%s" % [name, fr]] = load(tp)
	# Hands-free variants of frames whose art bakes in a prop (leash, phone, cup).
	for key: String in ["ama_0", "ama_1", "ama_2", "ama_3", "sam_0", "sam_1", "sam_2", "sam_3", "bo_3"]:
		var path := "res://assets/game/characters/%s.png" % key.replace("_", "_free_")
		if ResourceLoader.exists(path):
			_tex[key.replace("_", "_free_")] = load(path)
	# Off-duty / at-home variants (apron, cap, backpack removed).
	var dir := DirAccess.open("res://assets/game/characters")
	if dir != null:
		dir.list_dir_begin()
		var fname := dir.get_next()
		while fname != "":
			if fname.ends_with(".png") and "_plain_" in fname:
				var key := fname.get_basename()
				_tex[key] = load("res://assets/game/characters/%s.png" % key)
			fname = dir.get_next()
		dir.list_dir_end()
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	for i in 140:
		_rain_seed.append(Vector2(rng.randf(), rng.randf()))


func set_state(s: Dictionary) -> void:
	state = s
	_state_age = 0.0
	queue_redraw()


func set_debug_anim(t: float) -> void:
	debug_anim = t
	_anim_t = t


func set_lighting_reference(enabled: bool) -> void:
	_lighting_reference = enabled


func _wind_phase() -> float:
	return debug_anim if debug_anim >= 0.0 else _anim_t


func _process(delta: float) -> void:
	_state_age += delta
	if debug_anim >= 0.0:
		_anim_t = debug_anim
	else:
		_anim_t += delta
	if not state.is_empty():
		_update_bus(delta)
		_update_walkers(delta)
		_update_background(delta)
		queue_redraw()


## Estimated fractional sim-minute between polls. The service advances 2 sim-minutes per real
## second at x1; the estimate is bounded and never runs backwards unless the clock really jumped.
func sim_time() -> float:
	var c: Dictionary = state.get("clock", {})
	var m := float(c.get("minute", 0))
	var t := m
	if not bool(c.get("paused", true)):
		t = m + minf(_state_age * 2.0 * float(c.get("speed", 1)), 6.0 * float(c.get("speed", 1)))
	if _last_t >= 0.0 and t < _last_t and _last_t - t < 30.0:
		t = _last_t
	_last_t = t
	return t


## Nearest point on the street-graph walking lines to p: [point, distance].
## With `boarding`, the K -> bus door leg counts as a walking line too (for
## clearance; it is never a spot's access lane).
## Returns [point, distance, edge end node].  K-N is clearance only, never an
## access lane: it ends at the dead-end N beside the bench.
func _nearest_lane(p: Vector2, boarding: bool = false, access: bool = false) -> Array:
	var best := Vector2.ZERO
	var bd := INF
	var bn := "K"
	var legs: Array = []
	for ed: Array in EDGES:
		if access and ((ed[0] == "K" and ed[1] == "N") or (ed[0] == "N" and ed[1] == "K")):
			continue
		legs.append([NODES[ed[0]], NODES[ed[1]], ed[0]])
	if boarding:
		legs.append([NODES["K"], BUS_DOOR, "K"])
	if access or boarding:
		legs.append([PLAZA_ACCESS[0], PLAZA_ACCESS[1], "K"])
	for lg: Array in legs:
		var q := Geometry2D.get_closest_point_to_segment(p, lg[0], lg[1])
		if q.distance_to(p) < bd:
			bd = q.distance_to(p)
			best = q
			bn = lg[2]
	return [best, bd, bn]


## Give up walker id's spot.  The spot stays blocked while the walker is still
## on or next to it (it may not have stepped off yet).
func _release_spot(id: String) -> void:
	if _spots.has(id):
		_spot_leaving[id] = _spots[id]
		_spots.erase(id)


## Drop leaving-spot blocks once their walker is clear of them (or out of sight).
func _expire_leaving() -> void:
	for id: String in _spot_leaving.keys():
		var w: Dictionary = _vis.get(id, _bg_vis.get(id, {}))
		var sp: Dictionary = _spot_leaving[id]
		if w.is_empty() or float(w.get("alpha", 1.0)) <= 0.01 \
				or (w["pos"] as Vector2).distance_to(sp["pos"]) > float(sp["r"]) + R_NAMED_W + 2.0:
			_spot_leaving.erase(id)


## Can a walker of radius r stand at q (access leg q -> lane) at `node`
## without touching any held spot or its access leg?
func _spot_free(q: Vector2, lane: Vector2, r: float, id: String) -> bool:
	var held: Array = []
	for oid: String in _spots:
		if oid != id:
			held.append(_spots[oid])
	for oid: String in _spot_leaving:
		if oid != id:
			held.append(_spot_leaving[oid])
	for o: Dictionary in held:
		var gap := r + float(o["r"]) + 2.0
		var opos: Vector2 = o["pos"]
		if q.distance_to(opos) < gap:
			return false
		if Geometry2D.get_closest_point_to_segment(opos, q, lane).distance_to(opos) < gap:
			return false
		if Geometry2D.get_closest_point_to_segment(q, opos, o["lane"]).distance_to(q) < gap:
			return false
	return true


## Spot for walker `id` (radius r) idling at `node`: keeps the one it holds;
## else the place's bench (when `bench_ok`), else the free plaza spot nearest
## the node.  Empty dict when everything is taken.
func _stand_spot(node: String, id: String, r: float, bench_ok: bool) -> Dictionary:
	if _spots.has(id) and String(_spots[id]["node"]) == node:
		return _spots[id]
	_release_spot(id)
	if _walk_clock < float(_spot_retry.get(id, -1.0)):
		return {}
	if bench_ok and SPOT_BENCH.has(node):
		var placed: Dictionary = SeatCatalog.feet_for_station("town", String(SPOT_BENCH[node]), 0)
		if not placed.is_empty():
			var fq: Vector2 = placed["feet"]
			var fnl: Array = _nearest_lane(fq, false, true)
			var fl: Vector2 = fnl[0]
			# Same clearance as a plaza spot: the park bench sits 25 px off the
			# promenade line, so a named passer would brush its sitter; it fails
			# this and park idlers use the plaza (Gaps).
			if _lane_clear(fq, r + R_NAMED_W + 2.0) and _spot_free(fq, fl, r, id):
				_spots[id] = {"node": node, "pos": fq, "lane": fl, "r": r, "seat": true, "via_node": fnl[2],
					"facing": String(placed.get("facing", "s"))}
				return _spots[id]
	var best := {}
	var best_d := INF
	if r >= R_NAMED_W:
		for q: Vector2 in NAMED_SPOTS:
			var d0 := q.distance_to(NODES[node])
			var nl0: Array = _nearest_lane(q, false, true)
			if d0 < best_d and _spot_free(q, nl0[0], r, id):
				best_d = d0
				best = {"node": node, "pos": q, "lane": nl0[0], "r": r, "via_node": nl0[2]}
	else:
		var y := SPOT_PLAZA.position.y
		while y <= SPOT_PLAZA.end.y:
			var x := SPOT_PLAZA.position.x
			while x <= SPOT_PLAZA.end.x:
				var q := Vector2(x, y)
				x += 2.0
				var d := q.distance_to(NODES[node])
				if d >= best_d or (not _nav.is_empty() and not nav_contains(q)):
					continue
				if float(_nearest_lane(q, true)[1]) < r + R_NAMED_W + 2.0 or not _lane_clear(q, r + R_NAMED_W + 2.0):
					continue
				var nl: Array = _nearest_lane(q, false, true)
				# The access leg must meet its lane at right angles inside the edge,
				# not at a node (no crowding a junction or the dead end).
				var clear := q.distance_to(BUS_BENCH_FEET) >= r + R_NAMED_W + 2.0 and float(nl[1]) <= 70.0
				for nd: String in NODES:
					if (nl[0] as Vector2).distance_to(NODES[nd]) < 1.0:
						clear = false
				for ns: Vector2 in NAMED_SPOTS:
					if not _named_lane.has(ns):
						_named_lane[ns] = _nearest_lane(ns, false, true)[0]
					var nsl: Vector2 = _named_lane[ns]
					if not clear or q.distance_to(ns) < r + R_NAMED_W + 2.0 \
							or Geometry2D.get_closest_point_to_segment(q, ns, nsl).distance_to(q) < r + R_NAMED_W + 2.0 \
							or Geometry2D.get_closest_point_to_segment(ns, q, nl[0]).distance_to(ns) < r + R_NAMED_W + 2.0:
						clear = false
						break
				if clear and _spot_free(q, nl[0], r, id):
					best_d = d
					best = {"node": node, "pos": q, "lane": nl[0], "r": r, "via_node": nl[2]}
			y += 2.0
	if best.is_empty():
		_spot_retry[id] = _walk_clock + 1.0
		return {}
	_spots[id] = best
	return best


## Goal for a walker idling at `node` (bus stop, park, transit): its own spot,
## reached by the lane leg.  Falls back to the node when every spot is taken.
func _spot_goal(node: String, id: String, r: float, bench_ok: bool = true) -> Dictionary:
	var sp := _stand_spot(node, id, r, bench_ok)
	if sp.is_empty():
		# Every spot taken (background residents only; named always have one):
		# the resident goes out of sight at the shelter end (N) instead of
		# standing on someone (review 13:48: wait elsewhere or change destination).
		return {"node": "N", "point": NODES["N"], "hidden": false, "full": true}
	var lane: Vector2 = sp["lane"]
	var g := {"node": String(sp.get("via_node", "K")), "point": sp["pos"], "hidden": false, "via": [lane], "spot": true, "lane": lane}
	if bool(sp.get("seat", false)):
		g["seated"] = true
		g["facing"] = String(sp["facing"])
	return g


## Route for walker v to graph node `node`, then through `via` to `point`.
## A walker standing on its spot first steps back to the spot's lane point.
func _route(v: Dictionary, node: String, via: Array, point: Variant) -> Array:
	var start: Vector2 = v["pos"]
	var path: Array = []
	if v.has("spot_pos") and start.distance_to(v["spot_pos"]) < 2.0:
		var lane: Vector2 = v["spot_lane"]
		if lane.distance_to(start) > 1.0:
			path.append(lane)
			start = lane
	# Two bays on the same access aisle connect directly, not via K.
	var same_aisle := not via.is_empty() and _on_plaza_access(start) and _on_plaza_access(via[0])
	for q: Vector2 in ([] if same_aisle else _path(_best_start(start, node), node)):
		var last: Vector2 = path[-1] if not path.is_empty() else (v["pos"] as Vector2)
		if last.distance_to(q) < 6.0:
			continue
		path.append(q)
	# Stop at a bay's access point if it is already on the last street leg.
	if not via.is_empty():
		var prev_pt: Vector2 = path[-2] if path.size() >= 2 else start
		if not path.is_empty():
			var cp := Geometry2D.get_closest_point_to_segment(via[0], prev_pt, path[-1])
			if cp.distance_to(via[0]) < 1.0:
				path.pop_back()
	for q: Vector2 in via:
		path.append(q)
	if point is Vector2 and (path.is_empty() or (path[-1] as Vector2).distance_to(point) > 1.0):
		path.append(point)
	return path


## A hidden walker about to come out waits while anyone at least partly
## visible (incl. someone already fading in or out) is on its door point.
func _door_busy(v: Dictionary) -> bool:
	if _entry_blocked(v) or _arrival_blocks_exit(v):
		return true
	var r := float(v.get("r", R_NAMED_W))
	# Coming out onto a single-lane chain: wait inside while someone it cannot
	# pass is on it coming this way (once fading in it is an occupant).
	if not _try_claim_route(v):
		return true
	# Coming in off the trail at S: the stub up to the zebra is single file,
	# so stay out on the trail (unseen) while anyone is on it or the zone is
	# coming this way, or still standing at the trail end.
	var S_pt: Vector2 = NODES["S"]
	if _at_trail_end(v["pos"]) and _zone_dir_of(_path_heading(v)) < 0:
		for o: Dictionary in _vis.values() + _bg_vis.values():
			if is_same(o, v) or float(o.get("alpha", 1.0)) <= 0.01:
				continue
			var opos: Vector2 = o["pos"]
			if opos.distance_to(S_pt) < r + float(o.get("r", R_NAMED_W)) + FOLLOW_PAD:
				return true
			if (o.get("path", []) as Array).is_empty():
				continue
			if (_in_zone(opos, float(o.get("r", R_BG_W))) or _in_trail_stub(opos)) and _zone_dir_of(_path_heading(o)) > 0:
				return true
		# Then ask for the zone turn like a walker at its edge (first come,
		# first served; a turn already granted the other way is kept).
		var me_id := String(v.get("wid", ""))
		var req := _touch_zone_req(me_id, -1)
		var ur := _zone_u_range(r)
		var my_exit := _walk_clock + (ur.y - _zone_u_north()) / maxf(float(v.get("vmax", 72.0)), 1.0)
		if _swn_usage(-1, v) + 2.0 * r + FOLLOW_PAD > SWN_CAP:
			return true
		if not _zone_may_enter(me_id, -1, float(req["t"]), _zone_u(v["pos"]), my_exit):
			return true
	return false


func _entry_blocked(v: Dictionary) -> bool:
	var r := float(v.get("r", R_NAMED_W))
	for o: Dictionary in _obstacles:
		if is_same(o, v) or float(o.get("alpha", 1.0)) <= 0.01:
			continue
		if not Rect2(0, 0, MAP_W, MAP_H).has_point(o["pos"]):
			continue
		if (o["pos"] as Vector2).distance_to(v["pos"]) < r + float(o.get("r", R_NAMED_W)) + FOLLOW_PAD:
			return true
	return false


func _arrival_blocks_exit(v: Dictionary) -> bool:
	var pos: Vector2 = v["pos"]
	for o: Dictionary in _obstacles:
		if is_same(o, v) or float(o.get("alpha", 1.0)) <= 0.01:
			continue
		var path: Array = o["path"]
		if path.is_empty():
			continue
		var gap := float(v.get("r", R_NAMED_W)) + float(o.get("r", R_BG_W)) + FOLLOW_PAD
		if (path[-1] as Vector2).distance_to(pos) < gap and (o["pos"] as Vector2).distance_to(pos) < 2.0 * gap:
			return true
	return false


static func _on_plaza_access(p: Vector2) -> bool:
	return Geometry2D.get_closest_point_to_segment(p, PLAZA_ACCESS[0], PLAZA_ACCESS[1]).distance_to(p) < 2.0


## A seen walker setting off from the trail end S (it came down the trail
## stub and turned round there, or was never hidden) while the stub is not
## free steps back onto the trail out of sight and waits there, like a walker
## still coming in off the trail.
func _trail_held(v: Dictionary) -> bool:
	if float(v.get("alpha", 1.0)) <= 0.01 or (v["path"] as Array).is_empty():
		return false
	if not _at_trail_end(v["pos"]) or _zone_dir_of(_path_heading(v)) > 0:
		return false
	var held := _door_busy(v)
	v["holding"] = held  # a body to the walkers still coming down to S
	return held


## When re-routing mid-street, continue toward whichever end of the current street is
## shorter overall instead of snapping back to the nearest junction (no backtracking).
func _best_start(p: Vector2, goal: String) -> String:
	# On the shelter plaza's spot access line: it leads only to K (a straight
	# cut from it to the nearer node N passes 35 px from the spot at 394,717,
	# inside a stander's body clearance).
	if _on_plaza_access(p):
		return "K"
	var best := _nearest_node(p)
	var best_cost := p.distance_to(NODES[best]) + _path_len(best, goal)
	var on_street := false
	for e: Array in EDGES:
		var a: Vector2 = NODES[e[0]]
		var b: Vector2 = NODES[e[1]]
		var cp := Geometry2D.get_closest_point_to_segment(p, a, b)
		# On the street: on its line or on a keep-left lane beside it (lanes
		# sit up to 45 px off the line, inside the painted band).
		if cp.distance_to(p) > 4.0 and not (cp.distance_to(p) <= 48.0 and _street_band_has(e[0], e[1], p)):
			continue
		# On a street: start from one of its own ends only.  The nearest
		# node may be on another street (from the H-T lane M is nearer than
		# H), and walking straight to it leaves the pavement.
		if not on_street:
			on_street = true
			best_cost = INF
		for n: String in [e[0], e[1]]:
			var cost := p.distance_to(NODES[n]) + _path_len(n, goal)
			if cost < best_cost - 0.5:
				best_cost = cost
				best = n
	return best


## True when p lies inside street u-v's corridor (strictly between its ends).
static func _street_band_has(u: String, w: String, p: Vector2) -> bool:
	var bd: Array = Nav.band(u, w)
	if bd.is_empty():
		return false
	var a: Vector2 = NODES[u]
	var b: Vector2 = NODES[w]
	var d := (b - a).normalized()
	var t := (p - a).dot(d)
	if t <= 0.5 or t >= a.distance_to(b) - 0.5:
		return false
	var lat := (p - a).dot(Vector2(-d.y, d.x))
	return lat >= float(bd[0]) - 0.5 and lat <= float(bd[1]) + 0.5


func _path_len(from_node: String, to_node: String) -> float:
	var pts := _path(from_node, to_node)
	var total := 0.0
	for i in range(1, pts.size()):
		total += (pts[i] as Vector2).distance_to(pts[i - 1])
	return total


func _nearest_node(p: Vector2) -> String:
	var best := "C"
	var bd := INF
	for k: String in NODES:
		var d := p.distance_squared_to(NODES[k])
		if d < bd:
			bd = d
			best = k
	return best


## v47 patched state often places commuters at location=transit, station=street, with no travel record.
func _on_street(a: Dictionary) -> bool:
	var loc := String(a.get("location", ""))
	var st := String(a.get("station", ""))
	var kind := String(a.get("activity_kind", ""))
	var pose := String(a.get("pose", ""))
	if loc == "away":
		return false
	if loc == "transit":
		return true
	if loc in INDOOR or loc == "bus":
		return false
	if st in ["street", "walk_side", "sidewalk"] or pose == "walk_side" or kind == "commuting":
		return true
	return false


func _infer_dest_node(a: Dictionary) -> String:
	var travel: Variant = a.get("travel")
	if travel is Dictionary:
		return String(LOC_NODE.get(String(travel.get("to", "")), "C"))
	var act := String(a.get("activity", "")).to_lower()
	var pairs := [
		["bus stop", "bus_stop"], ["bus_stop", "bus_stop"], ["dorm", "bus_stop"],
		["less café", "cafe"], ["café", "cafe"], ["cafe", "cafe"],
		["office", "office"], ["freshmart", "grocery"], ["grocery", "grocery"],
		["fountain", "park"], ["park", "park"],
		["universit", "school"], ["school", "school"], ["gym", "gym"],
		["trail", "trail"], ["home", "home"], ["out of town", "away"],
	]
	for pair: Array in pairs:
		if String(pair[0]) in act:
			return String(LOC_NODE.get(String(pair[1]), "C"))
	return "N"


func _infer_from_node(a: Dictionary) -> String:
	var travel: Variant = a.get("travel")
	if travel is Dictionary:
		return String(LOC_NODE.get(String(travel.get("from", "")), "C"))
	return "C"


func _street_pose(a: Dictionary, index: int, t: float) -> Dictionary:
	var from_n := _infer_from_node(a)
	var to_n := _infer_dest_node(a)
	var travel: Variant = a.get("travel")
	var p := 0.45
	if travel is Dictionary:
		var depart := float(travel.get("depart", 0))
		var arrive := float(travel.get("arrive", depart + 1))
		p = clampf((t - depart) / maxf(arrive - depart, 0.1), 0.0, 1.0)
	else:
		# Keep the walker on the sidewalk, moving slowly, without a travel record.
		p = 0.12 + fposmod((t + float(index) * 19.0) * 0.006, 0.76)
	var res := _along(_path(from_n, to_n), p)
	return {"pos": res[0], "dir": res[1], "moving": p < 0.98}


## Where the agent should be heading and whether they should be visible once there.
func _wants_town_seat(a: Dictionary) -> String:
	var loc := String(a.get("location", ""))
	var st := String(a.get("station", ""))
	var pose := String(a.get("pose", "")).to_lower()
	var act := String(a.get("activity", "")).to_lower()
	var sitting := pose == "seat" or "sit" in act or st.ends_with("bench") or st.ends_with("_table") or st == "seat"
	if not sitting:
		return ""
	if loc == "park" or st == "park_bench":
		return "park_bench"
	if loc == "bus_stop" or st == "bus_bench":
		return "bus_bench"
	if st == "cafe_table":
		return "cafe_table"
	return ""


func _town_seat_pose(a: Dictionary, index: int) -> Dictionary:
	var station := _wants_town_seat(a)
	if station == "":
		return {}
	var placed: Dictionary = SeatCatalog.feet_for_station("town", station, index)
	if placed.is_empty():
		return {}
	return {"pos": placed["feet"], "dir": Vector2.DOWN, "moving": false, "seated": true, "facing": String(placed.get("facing", "s")), "seat": placed.get("seat", {})}


func _goal_for(a: Dictionary, index: int) -> Dictionary:
	var travel: Variant = a.get("travel")
	if travel is Dictionary:
		var mode := String(travel.get("mode", "walk"))
		if mode == "bus":
			# Boarding: wait at the shelter while the bus approaches, then step in at the door.
			var ph := String(_bus["phase"])
			if ph == "approach":
				return _spot_goal("N", String(a.get("id")), R_NAMED_W, false)
			# Board from K: the N leg passes the bench seat.
			if ph == "dwell" and int(_bus.get("stop", 0)) == 0:
				return {"node": "K", "point": BUS_DOOR, "hidden": false, "arrive_hidden": true}
			return {"node": "K", "point": BUS_DOOR, "hidden": true}
		var to_n: String = LOC_NODE.get(String(travel.get("to", "")), "C")
		if to_n in ["C", "N", "L"]:
			return _spot_goal(to_n, String(a.get("id")), R_NAMED_W, to_n == "L")
		var outdoor := String(travel.get("to", "")) in ["park", "bus_stop"]
		var off: Vector2 = OUTDOOR_OFFSETS[index % OUTDOOR_OFFSETS.size()] if outdoor else Vector2.ZERO
		# If the served state still says they are in transit, do not fade them into the
		# destination — they would vanish from the street while the snapshot still lists them there.
		var fade_inside := (not outdoor) and not _on_street(a)
		return {"node": to_n, "point": _safe_point(to_n, off), "hidden": false, "arrive_hidden": fade_inside}
	var loc := String(a.get("location", ""))
	var n: String = LOC_NODE.get(loc, "C")
	if loc == "bus_stop" and "off the bus" in String(a.get("activity", "")).to_lower() and String(_bus["phase"]) == "approach":
		return {"node": "N", "point": BUS_DOOR, "hidden": true}
	if _wants_town_seat(a) == "cafe_table":
		var sit := _town_seat_pose(a, index)
		if not sit.is_empty():
			return {"node": LOC_NODE.get("cafe", "C"), "point": sit["pos"], "hidden": false, "seated": true, "facing": String(sit.get("facing", "s"))}
	if loc == "park" or loc == "bus_stop":
		# The park bench is the park's spot for anyone; the bus bench is for
		# someone who sits.  Seats are exclusive (one body per seat).
		var g := _spot_goal(n, String(a.get("id")), R_NAMED_W, loc == "park" or _wants_town_seat(a) != "")
		if not bool(g.get("seated", false)):
			g.erase("seated")
		return g
	if _on_street(a):
		var to_n := _infer_dest_node(a)
		if to_n in ["C", "N", "L"]:
			return _spot_goal(to_n, String(a.get("id")), R_NAMED_W, to_n == "L")
		var outdoor := to_n in ["L", "N", "S"]
		var off: Vector2 = OUTDOOR_OFFSETS[index % OUTDOOR_OFFSETS.size()] if outdoor else Vector2.ZERO
		return {"node": to_n, "point": _safe_point(to_n, off) if outdoor else (NODES[to_n] + off), "hidden": false, "arrive_hidden": false}
	return {"node": n, "point": NODES[n], "hidden": true}


## Keep a decorative standing offset on the pavement; fall back to the graph
## node itself (always inside a corridor) if the offset would leave the nav set.
func _safe_point(node: String, off: Vector2) -> Vector2:
	var p: Vector2 = NODES[node] + off
	if off == Vector2.ZERO or _nav.is_empty() or nav_contains(p):
		return p
	return NODES[node]


func _update_walkers(delta: float) -> void:
	_update_token(delta)
	var agents: Array = state.get("agents", [])
	var c: Dictionary = state.get("clock", {})
	var paused := bool(c.get("paused", true))
	var speed := 0.0 if paused else WALK_SPEED * sqrt(clampf(float(c.get("speed", 1)), 1.0, 8.0))
	if not paused:
		_walk_clock += delta
	_obstacles = _vis.values() + _bg_vis.values()
	_expire_leaving()
	_build_chains()
	_expire_claims()
	_expire_jholds()
	for i in agents.size():
		var a: Dictionary = agents[i]
		var id := String(a.get("id"))
		var g := _goal_for(a, i)
		if not g.has("spot"):
			_release_spot(id)
		if not _vis.has(id):
			var start: Vector2 = g["point"]
			var start_dir := Vector2.RIGHT
			var start_alpha := 0.0 if bool(g["hidden"]) else 1.0
			var sp := {}
			if not g.has("spot") or a.get("travel") is Dictionary:
				sp = agent_pose(a, i, sim_time())
			if not sp.is_empty():
				start = sp["pos"]
				start_dir = sp["dir"]
				start_alpha = 1.0
			# Placed away from its goal (e.g. mid-street from agent_pose): no goal
			# yet, so the next tick routes it there instead of leaving it parked.
			var placed_key := String(g["node"]) + str(g["point"]) if start.distance_to(g["point"]) <= 1.0 else ""
			# A snapshot spawn uses the same body-clearance rule as a door.
			_vis[id] = {"pos": start, "path": [], "goal": placed_key,
				"alpha": start_alpha, "dir": start_dir, "hidden": bool(g["hidden"]), "r": R_NAMED_W, "wid": id,
				"seated": bool(sp.get("seated", false)) if not sp.is_empty() else bool(g.get("seated", false)),
				"facing": String(sp.get("facing", g.get("facing", "s"))) if not sp.is_empty() else String(g.get("facing", "s")),
				"moving": false, "phase": 0.0, "vel": Vector2.ZERO}
			if g.has("spot") and start == g["point"]:
				_vis[id]["spot_pos"] = g["point"]
				_vis[id]["spot_lane"] = g["lane"]
			if start_alpha > 0.0 and _entry_blocked(_vis[id]):
				_vis[id]["alpha"] = 0.0
			_obstacles.append(_vis[id])
			continue
		var v: Dictionary = _vis[id]
		v["wid"] = id
		v["r"] = R_NAMED_W
		v["vmax"] = speed
		var key := String(g["node"]) + str(g["point"])
		if _pocket.has(id) and (v["path"] as Array).is_empty():
			_pocket.erase(id)
		if key != String(v["goal"]) and not _pocket.has(id):
			var path: Array = _route(v, String(g["node"]), g.get("via", []), g["point"])
			if not _reroute_deferred(v, path):
				v["goal"] = key
				v["path"] = path
				v["wait"] = 0.0
				if g.has("spot"):
					v["spot_pos"] = g["point"]
					v["spot_lane"] = g["lane"]
		v["hidden"] = bool(g["hidden"]) or (bool(g.get("arrive_hidden", false)))
		if bool(g["hidden"]) and float(v["alpha"]) <= 0.01:
			# Already out of sight (indoors / on the bus): relocate silently, no ghost walk.
			v["pos"] = g["point"]
			v["path"] = []
			v["moving"] = false
			v["vel"] = Vector2.ZERO
			continue
		var path_now: Array = v["path"]
		var budget := speed * delta
		var start_pos: Vector2 = v["pos"]
		# Hidden agents leaving a building first fade in at the door, then walk.
		var fading_in: bool = float(v["alpha"]) < 1.0 and not path_now.is_empty()
		if fading_in and float(v["alpha"]) <= 0.01 and _door_busy(v):
			budget = 0.0
			fading_in = false
		elif _trail_held(v):
			budget = 0.0
			fading_in = false
			v["alpha"] = maxf(0.0, float(v["alpha"]) - delta * FADE_RATE)
		if fading_in:
			v["alpha"] = minf(1.0, float(v["alpha"]) + delta * FADE_RATE)
			budget *= float(v["alpha"])
		_advance_walker(v, budget, 0.0)
		# Facing is the direction actually travelled this frame.  A turn at a junction
		# therefore lands on the same frame as the movement: no stale leg, no
		# moonwalk, and no walk animation while standing still.
		var moved: Vector2 = (v["pos"] as Vector2) - start_pos
		v["vel"] = moved / maxf(delta, 0.0001)
		v["moving"] = moved.length() > 0.02
		_track_stall(v, delta)
		if bool(v["moving"]):
			v["dir"] = moved.normalized()
			v["phase"] = float(v["phase"]) + moved.length() / WALK_STRIDE
		if path_now.is_empty():
			v["wait"] = float(v.get("wait", 0.0)) + delta
			if bool(v["hidden"]) and float(v["wait"]) > DOOR_PAUSE:
				v["alpha"] = maxf(0.0, float(v["alpha"]) - delta * FADE_RATE)
			elif bool(v["hidden"]):
				pass
			elif float(v["alpha"]) > 0.01 or not _entry_blocked(v):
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


func _update_background(delta: float) -> void:
	var people: Array = state.get("background", [])
	var paused := bool(state.get("clock", {}).get("paused", true))
	var speed := 0.0 if paused else 72.0 * sqrt(clampf(float(state.get("clock", {}).get("speed", 1)), 1.0, 8.0))
	_obstacles = _vis.values() + _bg_vis.values()
	for person: Dictionary in people:
		var id := String(person.get("id", ""))
		var loc := String(person.get("location", "transit"))
		var target_loc := String(person.get("target", loc))
		var target_node: String = LOC_NODE.get(target_loc, "C")
		var loc_node: String = LOC_NODE.get(loc, "C")
		if not _bg_vis.has(id):
			var p0: Vector2 = NODES.get(loc_node, NODES["C"])
			var sp0 := _stand_spot(loc_node, id, R_BG_W, false) if loc_node in ["N", "L", "C"] else {}
			if not sp0.is_empty():
				p0 = sp0["pos"]
			_bg_vis[id] = {"pos": p0, "path": [], "goal": "", "dir": Vector2.RIGHT, "moving": false, "phase": 0.0,
				"alpha": 0.0 if loc_node in BG_HIDE_NODES else 1.0, "r": R_BG_W, "wid": id}
			if _entry_blocked(_bg_vis[id]):
				_bg_vis[id]["alpha"] = 0.0
			if not sp0.is_empty():
				_bg_vis[id]["spot_pos"] = p0
				_bg_vis[id]["spot_lane"] = sp0["lane"]
				_bg_vis[id]["goal"] = String(sp0.get("via_node", "K")) + str(p0) + loc
			_obstacles.append(_bg_vis[id])
		var v: Dictionary = _bg_vis[id]
		v["wid"] = id
		v["r"] = R_BG_W
		v["vmax"] = speed
		var g := {"node": target_node, "point": null}
		if target_node in ["N", "L", "C"]:
			g = _spot_goal(target_node, id, R_BG_W, false)
		else:
			_release_spot(id)
		var hide_here := target_node in BG_HIDE_NODES or g.has("full")
		var key := String(g["node"]) + str(g["point"]) + target_loc
		if _pocket.has(id) and (v["path"] as Array).is_empty():
			_pocket.erase(id)
		if key != String(v.get("goal", "")) and not _pocket.has(id):
			# _route drops the node we are already standing on, but keeps the first
			# segment when the walker is mid-street: cutting straight to the next
			# junction would leave the sidewalk corridor.
			var trimmed: Array = _route(v, String(g["node"]), g.get("via", []), g["point"])
			if not _reroute_deferred(v, trimmed):
				v["goal"] = key
				v["path"] = trimmed
				if g.has("spot"):
					v["spot_pos"] = g["point"]
					v["spot_lane"] = g["lane"]
		var path_now: Array = v["path"]
		var budget := speed * delta
		var start_pos: Vector2 = v["pos"]
		if _trail_held(v):
			budget = 0.0
			v["alpha"] = maxf(0.0, float(v["alpha"]) - delta * FADE_RATE)
		elif not path_now.is_empty() and float(v["alpha"]) < 1.0:
			if float(v["alpha"]) <= 0.01 and _door_busy(v):
				budget = 0.0
			else:
				v["alpha"] = minf(1.0, float(v["alpha"]) + delta * FADE_RATE)
				budget *= float(v["alpha"])
		elif path_now.is_empty() and key != String(v.get("goal", "")):
			pass  # route deferred: stay as seen (a hidden resident stays inside)
		elif path_now.is_empty():
			if hide_here:
				v["wait"] = float(v.get("wait", 0.0)) + delta
				if float(v["wait"]) > DOOR_PAUSE:
					v["alpha"] = maxf(0.0, float(v["alpha"]) - delta * FADE_RATE)
			elif float(v["alpha"]) > 0.01 or not _entry_blocked(v):
				v["alpha"] = minf(1.0, float(v["alpha"]) + delta * FADE_RATE)
		if not path_now.is_empty():
			v["wait"] = 0.0
		_advance_walker(v, budget, 0.1)
		var moved: Vector2 = (v["pos"] as Vector2) - start_pos
		v["moving"] = moved.length() > 0.02
		_track_stall(v, delta)
		if bool(v["moving"]):
			v["dir"] = moved.normalized()
			v["phase"] = float(v["phase"]) + moved.length() / BG_STRIDE


# Moves one walker (a _vis or _bg_vis entry) along v["path"] by `budget` px this tick, popping the
# waypoints it reaches.  `min_dist` guards the division for background walkers (0.1) and is 0.0 for
# agents (the segment length is always > budget there).  Callers derive facing/phase from the move.
func _advance_walker(v: Dictionary, budget: float, min_dist: float = 0.0) -> void:
	var path_now: Array = v["path"]
	if path_now.is_empty():
		v["poly"] = []
		v["s"] = 0.0
		v.erase("poly_src")
		return

	var poly: Array
	if not v.has("poly") or not is_same(v.get("poly_src", null), path_now):
		# First leg (from where the walker stands) runs straight to the first
		# waypoint; later street legs get the keep-left offset.  It tapers to 0
		# (ramps >= LANE_RAMP) only at junctions, dead ends, spots and turns
		# sharper than ~70 deg; through a bend it keeps full offset (mitre).
		var my_r0 := float(v.get("r", R_BG_W))
		# First leg: when the walker is already on a street (on or beside its
		# line, heading along it) it keeps / steers onto its lane too.
		var off_ok: Array = [_first_leg_off(v["pos"], path_now[0], my_r0)]
		for j0 in range(1, path_now.size()):
			var o0 := 0.0
			if (path_now[j0 - 1] as Vector2).distance_to(path_now[j0]) > 1.0 \
					and _leg_offsettable(path_now[j0 - 1], path_now[j0]):
				o0 = _leg_off(path_now[j0 - 1], path_now[j0], my_r0)
			off_ok.append(o0)
		var built: Array = []
		for _try in 8:
			built = _offset_poly(v["pos"], path_now, off_ok)
			if int(built[2]) < 0:
				break
			off_ok[int(built[2])] = 0.0
		poly = built[0]
		var wp_idx: Array = built[1]
		v["poly"] = poly
		v["s"] = 0.0
		v["poly_src"] = path_now
		v["wp_idx"] = wp_idx
	else:
		poly = v["poly"]

	if poly.size() < 2:
		v["s"] = 0.0
		return

	var cum: Array[float] = [0.0]
	var total: float = 0.0
	var max_iters: int = 4096
	var i: int = 1
	while i < poly.size() and i < max_iters:
		var a: Vector2 = poly[i - 1]
		var bpt: Vector2 = poly[i]
		var seg: float = a.distance_to(bpt)
		total += seg
		cum.append(total)
		i += 1

	if not is_same(v.get("_js_src", null), poly):
		v["jspans"] = _junction_spans(poly, cum)
		v["_js_src"] = poly
	var s_raw: Variant = v.get("s", 0.0)
	var s: float = 0.0
	if s_raw != null:
		s = float(s_raw)
	if not is_finite(s):
		s = 0.0

	var b: float = 0.0
	if is_finite(budget) and budget > 0.0:
		b = _limit_advance(v, poly, cum, s, budget)
	s += b
	if s < 0.0:
		s = 0.0
	if s > total:
		s = total

	v["s"] = s
	v["pos"] = _poly_point(poly, s)
	var tr: Array = v.get("_tr", [])
	if tr.is_empty() or (tr[-1] as Vector2).distance_to(v["pos"]) >= 3.0:
		tr.append(v["pos"])
		if tr.size() > 30:
			tr.pop_front()
		v["_tr"] = tr

	var eps: float = 0.0001
	var max_pops: int = path_now.size()
	var popped: int = 0
	var wpi: Array = v.get("wp_idx", [])
	while not path_now.is_empty() and popped < max_pops:
		var k_wp: int = wpi.size() - path_now.size()
		var next_idx: int = int(wpi[k_wp]) if k_wp >= 0 and k_wp < wpi.size() else poly.size() - path_now.size()
		if next_idx < 1 or next_idx >= cum.size():
			break
		if cum[next_idx] <= s + eps:
			path_now.pop_front()
			popped += 1
		else:
			break


func _draw_background(person: Dictionary, visual: Dictionary, s: float) -> void:
	if float(visual.get("alpha", 1.0)) < 0.5:
		return  # indoors / off the map
	var pos := background_draw_pos(visual, s)
	var tex: Texture2D = _tex.get(townsfolk_key(person, visual)) as Texture2D
	if tex == null:
		return
	var sz := CHAR_FRAME * SeatCatalog.TOWN_SCALE * s
	# Same ground shadow and mirroring as the residents (_draw_agent).
	_draw_ellipse(pos, Vector2(sz.x * 0.26, sz.x * 0.09), Color(0, 0, 0, 0.32))
	if bool(facing_for(visual["dir"])["flip"]):
		draw_set_transform(pos, 0.0, Vector2(-1, 1))
		draw_texture_rect(tex, Rect2(Vector2(-sz.x / 2, -sz.y), sz), false)
		draw_set_transform(Vector2.ZERO)
	else:
		draw_texture_rect(tex, Rect2(pos + Vector2(-sz.x / 2, -sz.y), sz), false)


## Ground point a background townsperson is drawn at (screen px): the visual
## position, nudged off any primary resident so the two never stack.
func background_draw_pos(visual: Dictionary, s: float) -> Vector2:
	var pos: Vector2 = (visual["pos"] as Vector2) * s
	for primary: Dictionary in _vis.values():
		var primary_pos: Vector2 = (primary["pos"] as Vector2) * s
		var gap := pos - primary_pos
		if gap.length() < 30.0 * s and gap.length() > 0.1:
			# Keep the cosmetic nudge on the pavement; never shove a resident
			# into the road or a garden bed.
			var pushed := pos + gap.normalized() * (30.0 * s - gap.length())
			pos = nav_clamp(pushed / s) * s
	return pos


## Townsfolk frame for a background person: idle front, two-frame walk cycle
## (front 1/2, back_0/1 when heading away), the same convention as sprite_key.
func townsfolk_key(person: Dictionary, visual: Dictionary) -> String:
	var name: String = TOWNSFOLK.get(String(person.get("id", "")), "")
	if name == "":
		# Unknown ids (a future agentd roster) reuse a set by stable hash.
		var names: Array = TOWNSFOLK.values()
		name = names[absi(String(person.get("id", "citizen")).hash()) % names.size()]
	if not bool(visual.get("moving", false)):
		return "tf:%s_0" % name
	var frame := absi(int(floor(float(visual.get("phase", 0.0))))) % 2
	if bool(facing_for(visual["dir"])["back"]):
		return "tf:%s_back_%d" % [name, frame]
	return "tf:%s_%d" % [name, 1 + frame]


## Smoothed on-screen pose used for drawing; empty when the agent is fully indoors/away.
func visual_pose(id: String) -> Dictionary:
	if not _vis.has(id):
		return {}
	var v: Dictionary = _vis[id]
	if float(v["alpha"]) <= 0.01:
		return {}
	var out := {"pos": v["pos"], "dir": v["dir"], "moving": bool(v.get("moving", not (v["path"] as Array).is_empty())),
		"alpha": float(v["alpha"]), "phase": float(v.get("phase", 0.0))}
	if bool(v.get("seated", false)):
		out["seated"] = true
		out["facing"] = String(v.get("facing", "s"))
		out["moving"] = false
	return out


## Sprite facing for a heading in this top-down / three-quarter projection.
## The art faces the camera (+Y) for the front walk frames and away (-Y) for the
## `_back_*` frames; left/right is the same art mirrored, exactly as the town has
## always drawn it (dir.x < -0.2).
func facing_for(dir: Vector2) -> Dictionary:
	var d := Vector2.ZERO
	if dir.length() > 0.0001:
		d = dir.normalized()
	return {"dir": d, "back": d.y < 0.0, "flip": d.x < -0.2, "idle": d == Vector2.ZERO}


## The walk-cycle texture key for a heading, used by _draw_agent and by the
## headless facing test.  Idle uses {id}_0 (or the talking frame); a moving
## walker uses {id}_back_0/1 when heading away from the camera and {id}_1/2
## otherwise.  `phase` advances with distance travelled, so the two-frame cycle
## stays in step with the current speed.
func sprite_key(id: String, dir: Vector2, moving: bool, phase: float = 0.0, talking: bool = false) -> String:
	if not moving:
		if talking and _tex.has("%s_3" % id):
			return "%s_3" % id
		return "%s_0" % id
	var face := facing_for(dir)
	var frame := absi(int(floor(phase))) % 2
	if bool(face["back"]):
		var back := "%s_back_%d" % [id, frame]
		if _tex.has(back):
			return back
	return "%s_%d" % [id, 1 + frame]


## Everything _draw_agent needs for facing, exposed so the test can assert on the
## exact pose that is drawn (front/back frame + flip) rather than a copy.
func walker_sprite(id: String) -> Dictionary:
	if not _vis.has(id):
		return {}
	var v: Dictionary = _vis[id]
	var moving := bool(v.get("moving", false))
	var face := facing_for(v["dir"])
	return {
		"id": id,
		"pos": v["pos"],
		"dir": v["dir"],
		"vel": v.get("vel", Vector2.ZERO),
		"moving": moving,
		"back": bool(face["back"]),
		"flip": bool(face["flip"]),
		"key": sprite_key(id, v["dir"], moving, float(v.get("phase", 0.0))),
	}


## Explicit sidewalk / crossing polygons (see town_nav.gd).
func nav_polygons() -> Array:
	return _nav


func nav_contains(p: Vector2, eps: float = Nav.EPS) -> bool:
	return Nav.contains_any(_nav, p, eps)


## Nearest walkable point to p (map px), used for cosmetic offsets and for the
## background-pedestrian separation nudge.
func nav_clamp(p: Vector2) -> Vector2:
	return Nav.clamp_inside(_nav, p)


func nav_kind_at(p: Vector2, eps: float = Nav.EPS) -> String:
	if Nav.in_hole(p):
		return ""
	for entry: Dictionary in _nav:
		if Nav.contains(entry["poly"], p, eps):
			return String(entry["kind"])
	return ""


func _scale() -> float:
	return size.x / MAP_W


func _to_screen(p: Vector2) -> Vector2:
	return p * _scale()


func _path(from_node: String, to_node: String) -> Array:
	if from_node == to_node:
		return [NODES[from_node]]
	var prev := {from_node: ""}
	var queue := [from_node]
	while not queue.is_empty():
		var n: String = queue.pop_front()
		if n == to_node:
			break
		for nb: String in _adj.get(n, []):
			if not prev.has(nb):
				prev[nb] = n
				queue.append(nb)
	if not prev.has(to_node):
		return [NODES[from_node], NODES[to_node]]
	var out := []
	var cur := to_node
	while cur != "":
		out.push_front(NODES[cur])
		cur = prev[cur]
	return out


func _along(points: Array, t: float) -> Array:
	# returns [position, direction]
	var total := 0.0
	for i in range(1, points.size()):
		total += (points[i] as Vector2).distance_to(points[i - 1])
	if total <= 0.01:
		return [points[0], Vector2.RIGHT]
	var want := clampf(t, 0.0, 1.0) * total
	for i in range(1, points.size()):
		var a: Vector2 = points[i - 1]
		var b: Vector2 = points[i]
		var seg := a.distance_to(b)
		if want <= seg or i == points.size() - 1:
			return [a.lerp(b, clampf(want / maxf(seg, 0.01), 0.0, 1.0)), (b - a).normalized()]
		want -= seg
	return [points[-1], Vector2.RIGHT]


## Where an agent is on the map right now, or null when indoors/away/on the bus.
func agent_pose(a: Dictionary, index: int, t: float) -> Dictionary:
	var travel: Variant = a.get("travel")
	if travel is Dictionary:
		var mode := String(travel.get("mode", "walk"))
		if mode == "bus":
			return {}
		var depart := float(travel.get("depart", 0))
		var arrive := float(travel.get("arrive", depart + 1))
		var p := (t - depart) / maxf(arrive - depart, 0.1)
		var from_n: String = LOC_NODE.get(String(travel.get("from", "")), "C")
		var to_n: String = LOC_NODE.get(String(travel.get("to", "")), "C")
		var res := _along(_path(from_n, to_n), p)
		return {"pos": res[0], "dir": res[1], "moving": p < 1.0}
	# Town seats (park bench, bus-stop bench, café terrace tables) use the
	# step-1 catalog anchors, regardless of whether location is "town" or
	# the outdoor place name. Pathing / sidewalk routing is unchanged.
	var sit: Dictionary = _town_seat_pose(a, index)
	if not sit.is_empty():
		return sit
	var loc := String(a.get("location", ""))
	if loc == "park" or loc == "bus_stop":
		return {"pos": _safe_point(LOC_NODE[loc], OUTDOOR_OFFSETS[index % OUTDOOR_OFFSETS.size()]), "dir": Vector2.RIGHT, "moving": false, "phase": 0.0}
	if _on_street(a):
		return _street_pose(a, index, t)
	return {}


func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion:
		var hp := _place_at(event.position)
		if hp != hover_place:
			hover_place = hp
			mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND if hp != "" or _agent_at(event.position) != "" else Control.CURSOR_ARROW
	elif event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		if String(_bus["phase"]) != "idle" and bus_rect().has_point(event.position):
			place_clicked.emit("bus")
			accept_event()
			return
		var id := _agent_at(event.position)
		if id != "":
			agent_clicked.emit(id)
			accept_event()
			return
		var place := _place_at(event.position)
		if place != "":
			place_clicked.emit(place)
			accept_event()


func _agent_at(p: Vector2) -> String:
	for id: String in _drawn_agents:
		if (_drawn_agents[id] as Rect2).has_point(p):
			return id
	return ""


func _place_at(p: Vector2) -> String:
	var m := p / _scale()
	for k: String in HOTSPOTS:
		if (HOTSPOTS[k] as Rect2).has_point(m):
			return k
	return ""


func _darkness(md: float) -> float:
	if md < 420.0:
		return lerpf(0.42, 0.0, clampf((md - 360.0) / 60.0, 0.0, 1.0))
	if md < 1080.0:
		return 0.0
	if md < 1170.0:
		return lerpf(0.0, 0.5, (md - 1080.0) / 90.0)
	return 0.5


func _draw() -> void:
	captured_character = {}
	var s := _scale()
	draw_texture_rect(_tex["town"], Rect2(Vector2.ZERO, Vector2(MAP_W, MAP_H) * s), false)
	if state.is_empty():
		return
	var t := sim_time()
	var c: Dictionary = state.get("clock", {})
	var md := fposmod(t, 1440.0)
	var atmo: Dictionary = Atmosphere.snapshot(c, t)
	_draw_foliage_sway(s, float(atmo.get("wind_kmh", 0.0)))
	var font := get_theme_default_font()
	_drawn_agents.clear()

	# Hover outline for interactive places
	if hover_place != "" and HOTSPOTS.has(hover_place):
		var r: Rect2 = HOTSPOTS[hover_place]
		draw_rect(Rect2(r.position * s, r.size * s), Color(1, 0.95, 0.7, 0.10), true)
		draw_rect(Rect2(r.position * s, r.size * s), Color(1, 0.95, 0.7, 0.75), false, 2.0)

	# The bus and the street traffic are part of the town, not a hover state.
	_draw_bus_stops(s)
	_draw_bus(t, s)
	_draw_traffic(s)
	# Characters (y-sorted).  Background townsfolk use the same character
	# system as the residents (BL-0192) but carry no name plate: they make the
	# town feel inhabited without pretending to be LessDB-governed primary agents.
	var agents: Array = state.get("agents", [])
	var drawables := []
	for person: Dictionary in state.get("background", []):
		var bg_id := String(person.get("id", ""))
		if _bg_vis.has(bg_id):
			drawables.append({"bg": person, "visual": _bg_vis[bg_id], "pose": {"pos": _bg_vis[bg_id]["pos"]}})
	var indoor_counts := {}
	for i in agents.size():
		var a: Dictionary = agents[i]
		var pose := visual_pose(String(a.get("id")))
		if pose.is_empty() and not _vis.has(String(a.get("id"))):
			pose = agent_pose(a, i, t)
		if pose.is_empty():
			var loc := String(a.get("location", ""))
			if loc in INDOOR and not (a.get("travel") is Dictionary):
				indoor_counts[loc] = indoor_counts.get(loc, []) + [String(a.get("id"))]
			continue
		drawables.append({"a": a, "pose": pose})
		var pres: Dictionary = a.get("presence", {}) if a.get("presence") is Dictionary else {}
		if String(pres.get("companion", "")) == "mochi":
			# Mochi trails slightly behind and beside Ama along her heading, so the
			# pair never overlaps and the dog never leads into traffic.
			var hd: Vector2 = pose["dir"]
			if hd.length() < 0.1:
				hd = Vector2(1, 0)
			var dpos: Vector2
			if bool(pose["moving"]):
				dpos = (pose["pos"] as Vector2) - hd * 34.0
			else:
				dpos = (pose["pos"] as Vector2) + Vector2(-36.0 if hd.x >= 0.0 else 36.0, 0)
			# keep paws level with Ama's feet so Mochi never covers her name plate
			dpos.y = minf(dpos.y, (pose["pos"] as Vector2).y + 1.0)
			drawables.append({"dog": true, "owner": pose["pos"], "pose": {"pos": dpos, "dir": hd, "moving": pose["moving"],
				"alpha": pose.get("alpha", 1.0), "phase": pose.get("phase", 0.0)}})
	drawables.sort_custom(func(x: Dictionary, y: Dictionary) -> bool: return (x["pose"]["pos"] as Vector2).y < (y["pose"]["pos"] as Vector2).y)
	var cafe_front := 510.0
	for d: Dictionary in drawables:
		if (d["pose"]["pos"] as Vector2).y <= cafe_front:
			_draw_town_drawable(d, s)
	for name: String in ["town.cafe_table_a", "town.cafe_table_b"]:
		var fg: Variant = _tex.get("fg:" + name)
		if fg is Texture2D:
			draw_texture_rect(fg, Rect2(Vector2.ZERO, Vector2(MAP_W, MAP_H) * s), false)
	for d: Dictionary in drawables:
		if (d["pose"]["pos"] as Vector2).y > cafe_front:
			_draw_town_drawable(d, s)

	# Day/night sky, ambient, lamps, window light, and weather — driven by the clock.
	_draw_wind_flag(s, float(atmo.get("wind_kmh", 0.0)))
	_draw_atmosphere(s, atmo, c)

	# Place tags + indoor occupancy badges (drawn above tint so they stay readable)
	for k: String in TAGS:
		var label := _place_label(k)
		var pos := (TAGS[k] as Vector2) * s
		var w := font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, 13).x + 16
		var rect := Rect2(pos - Vector2(w / 2, 0), Vector2(w, 22))
		draw_rect(rect, Color(0.08, 0.1, 0.14, 0.78), true)
		draw_string(font, rect.position + Vector2(8, 16), label, HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Color(1, 0.96, 0.86))
		if indoor_counts.has(k):
			var ids: Array = indoor_counts[k]
			var bx := rect.position.x + rect.size.x + 4
			for j in ids.size():
				var col: Color = AGENT_COLORS.get(ids[j], Color.WHITE)
				var cpos := Vector2(bx + 11 + j * 20, rect.position.y + 11)
				draw_circle(cpos, 9, Color(0.08, 0.1, 0.14, 0.9))
				draw_circle(cpos, 7, col)
				draw_string(font, cpos + Vector2(-4, 5), String(ids[j]).substr(0, 1).to_upper(), HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color(0.08, 0.1, 0.14))

	# Speech bubbles last
	for d: Dictionary in drawables:
		if d.has("a"):
			_draw_bubble(d["a"], (d["pose"]["pos"] as Vector2) * s, t, font)



func _draw_foliage_sway(s: float, wind: float) -> void:
	if reduced_motion or wind <= 0.0 or not _tex.has("town"):
		return
	var tex: Texture2D = _tex["town"]
	var phase := _wind_phase()
	for r: Rect2 in FOLIAGE:
		var x := r.position.x
		while x < r.end.x:
			var col_w := 2.0
			var off: Vector2 = Atmosphere.wind_offset(x, r.position.y, wind, phase)
			var src := Rect2(x, r.position.y, col_w, r.size.y)
			var dst := Rect2((x + off.x) * s, (r.position.y + off.y) * s, col_w * s, r.size.y * s)
			draw_texture_rect_region(tex, dst, src)
			x += col_w


func _draw_wind_flag(s: float, wind: float) -> void:
	var base := Atmosphere.FLAG_BASE * s
	var phase := _wind_phase()
	var strength := clampf(wind / 14.0, 0.15, 2.4)
	var flutter := sin(phase * 6.2) * 7.0 * strength + 10.0 * clampf(wind / 20.0, 0.2, 1.4)
	var dip := sin(phase * 4.1 + 0.6) * 4.0 * strength
	# Pole
	draw_rect(Rect2(base + Vector2(-2, -72) * s, Vector2(4, 72) * s), Color("3a2a1a"), true)
	# Cloth: flies east, ripples with the wind. This is the region the atmosphere check samples.
	if is_zero_approx(flutter):
		return # Edge-on cloth has no fill area.
	var p0 := base + Vector2(2, -70) * s
	var p1 := base + Vector2(2 + flutter, -58 + dip) * s
	var p2 := base + Vector2(2 + flutter * 0.85, -40 + dip * 0.4) * s
	var p3 := base + Vector2(2, -46) * s
	draw_colored_polygon(PackedVector2Array([p0, p1, p2, p3]), Color("c4453a"))
	# Keep the inset on the cloth's side of the pole as the flag folds.
	var inset_limit := absf(flutter) * 0.85 * 0.9
	var side := signf(flutter)
	draw_colored_polygon(PackedVector2Array([
		p0 + Vector2(0, 6) * s,
		p1 + Vector2(-side * minf(4.0, inset_limit), 4) * s,
		p2 + Vector2(-side * minf(2.0, inset_limit), -2) * s,
		p3 + Vector2(0, 2) * s,
	]), Color("f1e6cf"))


func _load_scene_lamps() -> void:
	_scene_lamps.clear()
	var raw := FileAccess.get_file_as_string("res://config/scene_lamps.json")
	if raw.is_empty():
		push_warning("scene_lamps.json is missing")
		return
	var parsed: Variant = JSON.parse_string(raw)
	if parsed is Dictionary:
		for row: Variant in (parsed as Dictionary).get("lamps", []):
			if row is Dictionary:
				var d: Dictionary = row
				_scene_lamps.append({
					"pos": Vector2(float(d.get("x", 0)), float(d.get("y", 0))),
					"kind": String(d.get("kind", "street")),
				})


func _draw_atmosphere(s: float, atmo: Dictionary, c: Dictionary) -> void:
	var dark := float(atmo.get("darkness", 0.0))
	var phase := String(atmo.get("phase", ""))
	if dark > 0.0:
		if phase == "dusk":
			# Warm golden grade over the whole town — 18:30 is ~30 min before a
			# November SG sunset, so the body of the map must read as dusk, not a
			# cool grey haze. Night keeps the cool overlay below.
			draw_rect(Rect2(Vector2.ZERO, size), Color(0.40, 0.18, 0.05, dark * 0.70), true)
			var wash_h := 400.0 * s
			var steps := 16
			for i in steps:
				var u := float(i) / float(steps)
				var col := Color(1.0, 0.52, 0.16, 0.22 * (1.0 - u) * (1.0 - u))
				draw_rect(Rect2(0.0, wash_h * u, MAP_W * s, maxf(1.0, wash_h / float(steps) + 1.0)), col, true)
		else:
			draw_rect(Rect2(Vector2.ZERO, size), Color(0.04, 0.06, 0.16, dark), true)
	# Sky wash in the documented SKY_BAND (top of the map). Stronger at the top edge.
	var sky: Color = atmo.get("sky_top", Color(0.05, 0.08, 0.18))
	var hz: Color = atmo.get("sky_horizon", sky)
	var sky_a := float(atmo.get("sky_alpha", 0.0))
	if sky_a > 0.02:
		var band := Atmosphere.SKY_BAND
		var steps_sky := 14
		for i in steps_sky:
			var u := float(i) / float(steps_sky)
			var col := sky.lerp(hz, u)
			col.a = sky_a * (1.0 - u) * (1.0 - u)
			var y0 := (band.position.y + band.size.y * u) * s
			var y1 := (band.position.y + band.size.y * (float(i + 1) / float(steps_sky))) * s
			draw_rect(Rect2(band.position.x * s, y0, band.size.x * s, maxf(1.0, y1 - y0)), col, true)
	var lamp := float(atmo.get("lamp", 0.0))
	if lamp > 0.08 and not _lighting_reference:
		for rec: Dictionary in _scene_lamps:
			var sp: Vector2 = rec["pos"] * s
			# Tight halos so a street lamp just south of the terrace cannot
			# appear as an orphan glow in the café-front crop.
			var base := 22.0 if String(rec["kind"]) == "street" else 16.0
			for k in 4:
				var a := (0.07 + k * 0.05) * lamp
				draw_circle(sp, (base - k * 4.0) * s, Color(1.0, 0.85, 0.45, a))
	elif not _lighting_reference:
		# Daylight: town.png bakes yellow glass into every lamp head, so the
		# unlit fixture still reads as on. Overpaint the head with cool glass
		# and draw no halo.
		for rec: Dictionary in _scene_lamps:
			var sp: Vector2 = rec["pos"] * s
			var kind := String(rec["kind"])
			var cap := Color(0.20, 0.21, 0.24, 1.0)
			if kind == "sconce":
				# Vertical office fixture glass is ~7×20 map px.
				draw_rect(Rect2(sp + Vector2(-3.5, -10.0) * s, Vector2(7.0, 20.0) * s), cap, true)
			elif kind == "lantern":
				draw_circle(sp, 8.0 * s, cap)
				draw_rect(Rect2(sp + Vector2(-6.0, -7.0) * s, Vector2(12.0, 14.0) * s), cap, true)
			else:
				# Street-lamp lantern glass extends ~±9 px; a tight first pass
				# left a yellow rim that still read as a lit head.
				draw_rect(Rect2(sp + Vector2(-9.0, -8.0) * s, Vector2(18.0, 17.0) * s), cap, true)
				draw_circle(sp, 9.0 * s, cap)
	var win := float(atmo.get("window", 0.0))
	if win > 0.08 and _glass_tex is Texture2D and not _lighting_reference:
		# Warm wash only on the actual glass pixels of the window art.
		var dest := Rect2(Vector2.ZERO, Vector2(MAP_W, MAP_H) * s)
		draw_texture_rect(_glass_tex, dest, false, Color(1.0, 0.82, 0.40, 0.28 * win))
		draw_texture_rect(_glass_tex, dest, false, Color(1.0, 0.92, 0.55, 0.16 * win))
	var raining := bool(atmo.get("raining", false)) or bool(c.get("raining", false))
	if raining:
		draw_rect(Rect2(Vector2.ZERO, size), Color(0.2, 0.25, 0.32, 0.18), true)
		var off := 0.0 if reduced_motion else _wind_phase()
		for rp: Vector2 in _rain_seed:
			var x := fposmod(rp.x * size.x + off * 60.0, size.x)
			var y := fposmod(rp.y * size.y + off * 520.0, size.y)
			draw_line(Vector2(x, y), Vector2(x - 3, y + 14), Color(0.75, 0.85, 1.0, 0.45), 1.0)


func _place_label(k: String) -> String:
	match k:
		"home":
			return "Home"
		"office":
			return "Office"
		"cafe":
			return "Less Café"
		"park":
			return "Fountain Park"
		"bus_stop":
			return "Bus stop"
	return k


func _draw_town_drawable(d: Dictionary, s: float) -> void:
	if d.has("bg"):
		_draw_background(d["bg"], d["visual"], s)
	elif d.has("dog"):
		_draw_dog(d["pose"], s)
		_draw_leash(d["owner"], d["pose"], s)
	else:
		_draw_agent(d["a"], d["pose"], s)


func _draw_agent(a: Dictionary, pose: Dictionary, s: float) -> void:
	var id := String(a.get("id"))
	var dir: Vector2 = pose["dir"]
	var moving: bool = bool(pose["moving"])
	var lane := 0.0
	if moving:
		lane = (float(["maya", "sam", "lin", "ama", "bo"].find(id)) - 2.0) * 3.0
	var pos: Vector2 = ((pose["pos"] as Vector2) + Vector2(-dir.y, dir.x) * lane) * s
	var face := facing_for(dir)
	var key := sprite_key(id, dir, moving, float(pose.get("phase", 0.0)), _bubble_active(a))
	if bool(pose.get("seated", false)):
		var facing := String(pose.get("facing", "s"))
		var side := "%s_seat_%s" % [id, facing]
		if (facing == "e" or facing == "w") and _tex.has(side):
			key = side
		elif _tex.has("%s_seat_0" % id):
			key = "%s_seat_0" % id
	var base_key := key
	var pres: Dictionary = a.get("presence", {}) if a.get("presence") is Dictionary else {}
	var hands := String(pres.get("hands", "free"))
	key = _hands_key(id, key, hands, String(pres.get("item", "") if pres.get("item") != null else ""))
	var clock: Dictionary = state.get("clock", {}) if state.get("clock") is Dictionary else {}
	var layers: Dictionary = Attire.layers_for(a, clock)
	key = Attire.apply_key(id, key, layers, func(k: String) -> bool: return _tex.has(k))
	var tex: Texture2D = _tex.get(key) as Texture2D
	if tex != null:
		_last_tex[id] = tex
	elif _last_tex.has(id):
		tex = _last_tex[id] as Texture2D
	else:
		tex = _tex.get("%s_0" % id) as Texture2D
	if tex == null:
		return
	var scale := SeatCatalog.TOWN_SCALE * s
	var sz := CHAR_FRAME * scale
	var tint := Color(1, 1, 1, float(pose.get("alpha", 1.0)))
	draw_set_transform(Vector2.ZERO)
	# shadow + selection ring
	var ring_col: Color = AGENT_COLORS.get(id, Color.WHITE)
	if id == selected:
		draw_arc(pos + Vector2(0, -2), sz.x * 0.36, 0, TAU, 32, ring_col, 3.0)
	_draw_ellipse(pos, Vector2(sz.x * 0.26, sz.x * 0.09), Color(0, 0, 0, 0.32 * tint.a))
	var flip: bool = bool(face["flip"]) and not (key.ends_with("_e") or key.ends_with("_w"))
	if id == capture_character:
		captured_character = {
			"frame": key,
			"texture": tex,
			"rect": Rect2(pos + Vector2(-sz.x / 2, -sz.y), sz),
			"layers": layers,
			"base_frame": base_key,
			"flip": flip,
			"alpha": float(pose.get("alpha", 1.0)),
		}
	if flip:
		draw_set_transform(pos, 0.0, Vector2(-1, 1))
		draw_texture_rect(tex, Rect2(Vector2(-sz.x / 2, -sz.y), sz), false, tint)
		draw_set_transform(Vector2.ZERO)
	else:
		draw_texture_rect(tex, Rect2(pos + Vector2(-sz.x / 2, -sz.y), sz), false, tint)
	var hand := pos + Vector2((-sz.x * 0.2) if flip else (sz.x * 0.18), -sz.y * 0.5)
	var item: Variant = pres.get("item")
	if hands == "carrying" and item is String and _tex.has(item) and not (id == "bo" and item == "coffee" and key == "bo_3"):
		draw_texture_rect(_tex[item], Rect2(hand - Vector2(0, 4) * s, Vector2(22, 22) * s / 0.677), false, tint)
	elif hands == "phone" and id != "sam":
		# small handset held at chest height while reading a remote message
		var ph := Rect2(hand + Vector2(-2, -6) * s, Vector2(6, 10) * s)
		draw_rect(ph, Color(0.1, 0.1, 0.14, tint.a), true)
		draw_rect(ph.grow(-1.2 * s), Color(0.55, 0.8, 1.0, 0.85 * tint.a), true)
	if bool(pres.get("umbrella", false)):
		_draw_umbrella(pos + Vector2(0, -sz.y * 0.98), sz.x * 0.42, ring_col, tint.a)
	# name plate
	var font := get_theme_default_font()
	var name := String(a.get("name", id))
	var w := font.get_string_size(name, HORIZONTAL_ALIGNMENT_LEFT, -1, 12).x + 10
	var plate := Rect2(pos + Vector2(-w / 2, 4), Vector2(w, 17))
	draw_rect(plate, Color(0.08, 0.1, 0.14, 0.82), true)
	draw_rect(Rect2(plate.position, Vector2(3, plate.size.y)), ring_col, true)
	draw_string(font, plate.position + Vector2(6, 13), name, HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color.WHITE)
	_drawn_agents[id] = Rect2(pos + Vector2(-sz.x / 2, -sz.y), Vector2(sz.x, sz.y + 22))


## Pick the frame whose baked prop matches the authoritative hand state.
## Ama's art holds a leash, Sam's a phone, Bo's talking frame a cup; anyone
## whose hands are otherwise engaged or free uses the hands-free variant.
func _hands_key(id: String, key: String, hands: String, item: String) -> String:
	var free_key := key.replace("_", "_free_")
	if not _tex.has(free_key):
		return key
	match id:
		"ama":
			return key if hands == "leash" else free_key
		"sam":
			return key if hands == "phone" else free_key
		"bo":
			return key if hands == "serving" or (hands == "carrying" and item == "coffee") else free_key
	return key
func _draw_leash(owner: Vector2, dog: Dictionary, s: float) -> void:
	var a := (owner + Vector2(0, -30)) * s
	var b := ((dog["pos"] as Vector2) + Vector2(0, -16)) * s
	var mid := (a + b) * 0.5 + Vector2(0, 7 * s)
	var pts := PackedVector2Array([a, a.lerp(mid, 0.5) + Vector2(0, 2 * s), mid, mid.lerp(b, 0.5) + Vector2(0, 2 * s), b])
	draw_polyline(pts, Color(0.75, 0.16, 0.16, float(dog.get("alpha", 1.0))), 1.6 * s)
func _draw_umbrella(top: Vector2, r: float, col: Color, alpha: float) -> void:
	var pts := PackedVector2Array()
	for k in 13:
		var ang := PI + PI * float(k) / 12.0
		pts.append(top + Vector2(cos(ang) * r, sin(ang) * r * 0.55))
	var canopy := Color(col.r * 0.85, col.g * 0.85, col.b * 0.85, 0.92 * alpha)
	draw_colored_polygon(pts, canopy)
	draw_polyline(pts, Color(0.08, 0.08, 0.12, alpha), 1.5)
	draw_line(top, top + Vector2(0, r * 0.9), Color(0.15, 0.15, 0.18, alpha), 1.5)
func _draw_dog(pose: Dictionary, s: float) -> void:
	var pos: Vector2 = (pose["pos"] as Vector2) * s
	var moving: bool = bool(pose["moving"])
	var phase := float(pose.get("phase", 0.0))
	var frame := (absi(int(floor(phase))) % 2) + 1 if moving else 0
	var tex: Texture2D = _tex["mochi_%d" % frame]
	var sz := Vector2(72, 52) * 0.6 * s / 0.677
	var tint := Color(1, 1, 1, float(pose.get("alpha", 1.0)))
	_draw_ellipse(pos, Vector2(sz.x * 0.3, sz.y * 0.1), Color(0, 0, 0, 0.3 * tint.a))
	if (pose["dir"] as Vector2).x < -0.2:
		draw_set_transform(pos, 0.0, Vector2(-1, 1))
		draw_texture_rect(tex, Rect2(Vector2(-sz.x / 2, -sz.y), sz), false, tint)
		draw_set_transform(Vector2.ZERO)
	else:
		draw_texture_rect(tex, Rect2(pos + Vector2(-sz.x / 2, -sz.y), sz), false, tint)


func _draw_ellipse(c: Vector2, r: Vector2, col: Color) -> void:
	var pts := PackedVector2Array()
	for i in 20:
		var ang := TAU * i / 20.0
		pts.append(c + Vector2(cos(ang) * r.x, sin(ang) * r.y))
	draw_colored_polygon(pts, col)


func _bubble_active(a: Dictionary) -> bool:
	var b: Variant = a.get("bubble")
	return b is Dictionary and float(b.get("until", 0)) > sim_time()


func _draw_bubble(a: Dictionary, pos: Vector2, _t: float, font: Font) -> void:
	if not _bubble_active(a):
		return
	var b: Dictionary = a["bubble"]
	var text := String(b.get("text", ""))
	var kind := String(b.get("kind", "say"))
	var lines := wrap_text(font, text, 13, 200.0)
	if lines.size() > 4:
		lines = lines.slice(0, 4)
		lines[3] = String(lines[3]) + "…"
	var w := 0.0
	for l: String in lines:
		w = maxf(w, font.get_string_size(l, HORIZONTAL_ALIGNMENT_LEFT, -1, 13).x)
	var box := Vector2(w + 18, lines.size() * 17 + 12)
	var top := pos + Vector2(-box.x / 2, -box.y - 66)
	top.x = clampf(top.x, 4, size.x - box.x - 4)
	top.y = maxf(top.y, 4)
	var bg := Color(1, 1, 1, 0.96)
	var fg := Color(0.1, 0.12, 0.16)
	if kind == "msg":
		bg = Color("dbe9ff")
	elif kind == "think":
		bg = Color(0.92, 0.92, 0.95, 0.94)
		fg = Color(0.3, 0.32, 0.38)
	draw_rect(Rect2(top + Vector2(2, 3), box), Color(0, 0, 0, 0.25), true)
	draw_rect(Rect2(top, box), bg, true)
	draw_rect(Rect2(top, box), Color(0.1, 0.12, 0.16, 0.9), false, 1.5)
	var tip := PackedVector2Array([Vector2(pos.x - 6, top.y + box.y), Vector2(pos.x + 6, top.y + box.y), Vector2(pos.x, top.y + box.y + 9)])
	draw_colored_polygon(tip, bg)
	for i in lines.size():
		draw_string(font, top + Vector2(9, 18 + i * 17), lines[i], HORIZONTAL_ALIGNMENT_LEFT, -1, 13, fg)


func _bus_arrival() -> float:
	var nb: Variant = state.get("bus", {}).get("next")
	if nb is Dictionary:
		return float(nb.get("scheduled", 0)) + float(nb.get("delay", 0))
	return -1.0


func _riders_waiting() -> bool:
	for a: Dictionary in state.get("agents", []):
		var tr: Variant = a.get("travel")
		if tr is Dictionary and String(tr.get("mode")) == "bus" and String(tr.get("from")) == "bus_stop":
			var id := String(a.get("id"))
			if _vis.has(id) and float(_vis[id]["alpha"]) > 0.02:
				return true
	return false


## Fill in each stop's arc length once the route constants are available.
func _ensure_bus_stops() -> void:
	if _bus_stops_ready:
		return
	for st: Dictionary in _bus_stops:
		st["s"] = _route_s(st["pos"])
	_bus_stops_ready = true


func _route_length() -> float:
	var total := 0.0
	for i in range(1, BUS_ROUTE.size()):
		total += (BUS_ROUTE[i] as Vector2).distance_to(BUS_ROUTE[i - 1])
	return total


## Arc length of the closest point on the fixed route to p.
func _route_s(p: Vector2) -> float:
	var best := INF
	var best_s := 0.0
	var acc := 0.0
	for i in range(1, BUS_ROUTE.size()):
		var a: Vector2 = BUS_ROUTE[i - 1]
		var b: Vector2 = BUS_ROUTE[i]
		var seg := a.distance_to(b)
		var q := Geometry2D.get_closest_point_to_segment(p, a, b)
		var d := p.distance_to(q)
		if d < best:
			best = d
			best_s = acc + a.distance_to(q)
		acc += seg
	return best_s


## Point at arc length s along the fixed route.
func _route_point(s: float) -> Vector2:
	var left := maxf(s, 0.0)
	for i in range(1, BUS_ROUTE.size()):
		var a: Vector2 = BUS_ROUTE[i - 1]
		var b: Vector2 = BUS_ROUTE[i]
		var seg := a.distance_to(b)
		if left <= seg or i == BUS_ROUTE.size() - 1:
			return a.lerp(b, clampf(left / maxf(seg, 0.01), 0.0, 1.0))
		left -= seg
	return BUS_ROUTE[-1]


func _stop_s(i: int) -> float:
	_ensure_bus_stops()
	return float(_bus_stops[clampi(i, 0, _bus_stops.size() - 1)]["s"])


func bus_route_points() -> Array:
	return BUS_ROUTE.duplicate()


func bus_stops() -> Array:
	_ensure_bus_stops()
	return _bus_stops.duplicate(true)


func bus_position() -> Vector2:
	return _route_point(float(_bus["s"]))


func bus_s() -> float:
	return float(_bus["s"])


func bus_phase() -> String:
	return String(_bus["phase"])


func bus_stop_index() -> int:
	return int(_bus["stop"])


## Glide along the route towards `to_s` over `dur` seconds.  Smoothstep leaves and
## enters each stop at zero speed and can never overshoot the target.
func _bus_glide(from_s: float, to_s: float, dur: float) -> bool:
	var k := clampf(float(_bus["t"]) / maxf(dur, 0.05), 0.0, 1.0)
	var eased := k * k * (3.0 - 2.0 * k)
	_bus["s"] = lerpf(from_s, to_s, eased)
	if k >= 1.0:
		_bus["s"] = to_s
		return true
	return false


## The bus runs a fixed route with two stops.  The service record
## (state.bus.next / active) owns arrival and dwell at the Lessville stop; the
## departure and the second stop are finished locally so a closed active window
## can never strand the bus mid-route.
func _update_bus(delta: float, sim_t: float = -1.0) -> void:
	var t := sim_t if sim_t >= 0.0 else sim_time()
	var c: Dictionary = state.get("clock", {})
	var spd := clampf(float(c.get("speed", 1)), 1.0, 8.0)
	var lead := minf(10.0 * spd, 15.0)
	var arr := _bus_arrival()
	_bus["t"] = float(_bus["t"]) + delta
	_ensure_bus_stops()

	var active: Variant = state.get("bus", {}).get("active")
	var auth := ""
	var fresh_trip := false
	if active is Dictionary:
		var trip_id := String(active.get("id", ""))
		if trip_id != String(_bus.get("trip_id", "")):
			_bus["trip_id"] = trip_id
			_bus["t"] = 0.0
			# A new trip always starts from the route origin, even if the previous
			# bus was still running its departure.
			_bus["phase"] = "idle"
			_bus["s"] = 0.0
			_bus["stop"] = -1
			fresh_trip = true
		auth = String(active.get("phase", "dwell"))

	# The service says the bus is at the Lessville stop: hold there for as long as
	# the authoritative record says so.
	if auth == "dwell":
		_bus["phase"] = "dwell"
		_bus["stop"] = 0
		_bus["s"] = _stop_s(0)
		return

	# A poll gap can hide the whole dwell window.  If the first sight of a trip is
	# already "depart", put the bus at the stop and let it leave rather than
	# replaying an approach from off-map.
	if auth == "depart" and fresh_trip and String(_bus["phase"]) == "idle":
		_bus["s"] = _stop_s(0)
		_bus["phase"] = "depart"
		_bus["stop"] = 1
		_bus["t"] = 0.0

	# The service says it has left.  Release the stop, but never before the 3 s
	# minimum dwell (the record's own dwell window is shorter than that at x1).
	if auth == "depart" and String(_bus["phase"]) == "dwell" and int(_bus["stop"]) == 0 \
			and float(_bus["t"]) >= float(_bus_stops[0]["dwell_min"]):
		_bus["phase"] = "depart"
		_bus["stop"] = 1
		_bus["t"] = 0.0

	match String(_bus["phase"]):
		"idle":
			_bus["s"] = 0.0
			if arr > 0.0 and t >= arr - lead and t < arr:
				_bus["phase"] = "approach"
				_bus["arr"] = arr
				_bus["t"] = 0.0
				_bus["stop"] = 0
		"approach":
			var k := clampf(1.0 - (float(_bus["arr"]) - t) / lead, 0.0, 1.0)
			_bus["s"] = lerpf(0.0, _stop_s(0), 1.0 - pow(1.0 - k, 2.2))
			if t >= float(_bus["arr"]) or k >= 1.0:
				_bus["phase"] = "dwell"
				_bus["s"] = _stop_s(0)
				_bus["stop"] = 0
				_bus["t"] = 0.0
		"dwell":
			var i := clampi(int(_bus["stop"]), 0, _bus_stops.size() - 1)
			var st: Dictionary = _bus_stops[i]
			var riders := i == 0 and _riders_waiting()
			if float(_bus["t"]) >= float(st["dwell_min"]) and (not riders or float(_bus["t"]) >= float(st["dwell_max"])):
				_bus["t"] = 0.0
				if i + 1 < _bus_stops.size():
					_bus["phase"] = "depart"
					_bus["stop"] = i + 1
				else:
					_bus["phase"] = "leave"
					_bus["stop"] = -1
		"depart":
			var i2 := clampi(int(_bus["stop"]), 1, _bus_stops.size() - 1)
			var from_s := _stop_s(i2 - 1)
			var to_s := _stop_s(i2)
			var dur := maxf(0.6, absf(to_s - from_s) / BUS_CRUISE)
			if _bus_glide(from_s, to_s, dur):
				_bus["phase"] = "dwell"
				_bus["t"] = 0.0
		"leave":
			var from2 := _stop_s(_bus_stops.size() - 1)
			var to2 := _route_length()
			var dur2 := maxf(0.6, (to2 - from2) / BUS_CRUISE)
			if _bus_glide(from2, to2, dur2):
				_bus["phase"] = "idle"
				_bus["s"] = 0.0
				_bus["stop"] = -1
				_bus["t"] = 0.0


func bus_rect() -> Rect2:
	var s := _scale()
	var sz := Vector2(300, 108) * 1.05 * s
	var pos := bus_position() * s
	return Rect2(pos + Vector2(-sz.x / 2, -sz.y), sz)


## Small procedural flag for the stop whose shelter/sign is not baked into the
## town art (the Lessville shelter sign is part of town.png).
func _draw_bus_stops(s: float) -> void:
	var base := Vector2(BUS_EAST_STOP_X, 734) * s
	draw_rect(Rect2(base + Vector2(-2, -53) * s, Vector2(4, 53) * s), Color("2b3242"), true)
	var sign := Rect2(base + Vector2(-22, -104) * s, Vector2(44, 51) * s)
	draw_rect(sign.grow(2.0 * s), Color("1b2a33"), true)
	draw_rect(sign, Color("2b8fa3"), true)
	# Cream bus glyph, matching the baked shelter sign.
	var bus := Rect2(sign.position + Vector2(7, 9) * s, Vector2(30, 33) * s)
	draw_rect(bus, Color("f1e6cf"), true)
	draw_rect(Rect2(bus.position + Vector2(4, 4) * s, Vector2(9, 9) * s), Color("2b8fa3"), true)
	draw_rect(Rect2(bus.position + Vector2(17, 4) * s, Vector2(9, 9) * s), Color("2b8fa3"), true)
	draw_rect(Rect2(bus.position + Vector2(4, 24) * s, Vector2(6, 6) * s), Color("2b8fa3"), true)
	draw_rect(Rect2(bus.position + Vector2(20, 24) * s, Vector2(6, 6) * s), Color("2b8fa3"), true)


func _draw_bus(_t: float, s: float) -> void:
	var nb: Variant = state.get("bus", {}).get("next")
	if nb is Dictionary and int(nb.get("delay", 0)) > 0:
		var font := get_theme_default_font()
		var txt := "Bus %02d:%02d  +%d min" % [(int(nb.get("scheduled", 0)) % 1440) / 60, int(nb.get("scheduled", 0)) % 60, int(nb.get("delay", 0))]
		var p := Vector2(392, 640) * s
		var w := font.get_string_size(txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 12).x + 12
		draw_rect(Rect2(p, Vector2(w, 18)), Color("1a0f08"), true)
		draw_string(font, p + Vector2(6, 13), txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color("ffb347"))
	if String(_bus["phase"]) == "idle":
		return
	var tex: Texture2D = _tex["bus"]
	var r := bus_rect()
	_draw_ellipse(Vector2(r.get_center().x, r.end.y + 2), Vector2(r.size.x * 0.46, r.size.y * 0.1), Color(0, 0, 0, 0.3))
	draw_texture_rect(tex, r, false)


func _traffic_points() -> Array:
	return [NODES["B"], NODES["C"], NODES["D"], NODES["F"], NODES["G"], NODES["H"], NODES["I"]]


func _draw_traffic(s: float) -> void:
	_draw_traffic_lights(s)
	var points := _traffic_points()
	for vehicle: Dictionary in state.get("traffic", []):
		var p := _along(points, float(vehicle.get("position", 0.0)) / 100.0)
		var pos: Vector2 = (p[0] as Vector2) + Vector2(0, 7 if String(vehicle.get("lane", "")).contains("cycle") else 0)
		var direction := String(vehicle.get("direction", "east"))
		var kind := String(vehicle.get("kind", "car"))
		var phase := String(vehicle.get("phase", "cruising"))
		var col := Color("d76b5f") if kind == "car" else Color("d5b04b") if kind == "bicycle" else Color("6b86b8")
		if phase == "yielding_safe_gap":
			col = col.lightened(0.25)
		var center := pos * s
		_draw_ellipse(center + Vector2(0, 7) * s, Vector2(15, 4) * s, Color(0, 0, 0, 0.24))
		if kind == "bicycle":
			draw_circle(center + Vector2(-8, 4) * s, 4 * s, Color("252a35"))
			draw_circle(center + Vector2(8, 4) * s, 4 * s, Color("252a35"))
			draw_line(center + Vector2(-8, 3) * s, center + Vector2(8, 3) * s, col, 3 * s)
			draw_line(center + Vector2(0, -5) * s, center + Vector2(5 if direction == "east" else -5, 3) * s, col, 3 * s)
		else:
			var width := 28.0 if kind == "delivery_van" else 22.0
			var rect := Rect2(center + Vector2(-width / 2, -8) * s, Vector2(width, 13) * s)
			draw_rect(rect, col, true)
			draw_rect(Rect2(center + Vector2(-width / 2 + 4, -7) * s, Vector2(width - 8, 5) * s), Color("a9c7d0"), true)
			var light_x := width / 2 - 3 if direction == "east" else -width / 2 + 3
			draw_circle(center + Vector2(light_x, 0) * s, 2.0 * s, Color("ffe6a1"))


func _draw_traffic_lights(s: float) -> void:
	var lights: Array = state.get("traffic_lights", [])
	var positions := [NODES["D"], NODES["H"]]
	var font := get_theme_default_font()
	for index in range(mini(lights.size(), positions.size())):
		var light: Dictionary = lights[index]
		var phase := String(light.get("phase", "red"))
		var col := Color("69d18b") if phase == "green" else Color("f1c75b") if phase == "amber" else Color("e56b6f")
		var center: Vector2 = positions[index] * s
		draw_rect(Rect2(center + Vector2(-5, -34) * s, Vector2(10, 30) * s), Color("18212b"), true)
		draw_circle(center + Vector2(0, -25) * s, 4 * s, Color("e56b6f") if phase != "red" else col)
		draw_circle(center + Vector2(0, -15) * s, 4 * s, Color("f1c75b") if phase != "amber" else col)
		draw_circle(center + Vector2(0, -5) * s, 4 * s, Color("69d18b") if phase != "green" else col)
		draw_string(font, center + Vector2(9, -18) * s, phase, HORIZONTAL_ALIGNMENT_LEFT, -1, 10, col)


static func wrap_text(font: Font, text: String, fsize: int, width: float) -> Array:
	var out := []
	var line := ""
	for word: String in text.split(" "):
		var cand := word if line == "" else line + " " + word
		if font.get_string_size(cand, HORIZONTAL_ALIGNMENT_LEFT, -1, fsize).x > width and line != "":
			out.append(line)
			line = word
		else:
			line = cand
	if line != "":
		out.append(line)
	return out


## ---- step 2b path follower helpers -------------------------------------------

## Distance from p to the counted stretch of the west zebra (0 inside).
static func _zebra_dist(p: Vector2) -> float:
	var dx := maxf(maxf(ZEBRA_CORE.position.x - p.x, p.x - ZEBRA_CORE.end.x), 0.0)
	var dy := maxf(maxf(ZEBRA_CORE.position.y - p.y, p.y - ZEBRA_CORE.end.y), 0.0)
	return sqrt(dx * dx + dy * dy)


## Zone half-width for a walker of footprint radius r: from here it cannot reach
## a walker of any size standing in the counted stretch.
static func _zone_pad(r: float) -> float:
	return r + R_NAMED_W + FOLLOW_PAD


static func _in_zone(p: Vector2, r: float) -> bool:
	return _zebra_dist(p) <= _zone_pad(r)


## Route coordinate u (y - 665: 0 at the SW corner, negative north up SW-SWN-B,
## positive south along SW-S) where the zone of a walker of radius r starts and
## ends.  Both legs run within 14 deg of vertical, so u is monotonic along them.
static func _zone_u_range(r: float) -> Vector2:
	var pad := _zone_pad(r)
	return Vector2(ZEBRA_CORE.position.y - pad - 665.0, ZEBRA_CORE.end.y + pad - 665.0)


## u of the north end of the approach stretch (see _in_zone_approach).
static func _zone_u_north() -> float:
	return ZEBRA_CORE.position.y - ZONE_HOLD - 665.0


## Where a walker coming to the zone waits for its turn: the zone itself, plus
## on the north side the stretch of SWN-B up to ZONE_HOLD from the counted
## stretch (x < 300 keeps the shelter plaza out of it).
## At the trail end S (background walkers' trail goals sit a few px short
## of the node itself).
static func _at_trail_end(p: Vector2) -> bool:
	return p.distance_to(NODES["S"]) < 12.0


## On the off-map trail stub between the zebra zone's south end and S
## (single file: walkers there cannot pass each other).
static func _in_trail_stub(p: Vector2) -> bool:
	return p.x < 300.0 and p.y > ZEBRA_CORE.end.y and p.y <= 1081.0


static func _in_zone_approach(p: Vector2, r: float) -> bool:
	if _in_zone(p, r):
		return true
	return p.x < 300.0 and p.y < ZEBRA_CORE.position.y and _zebra_dist(p) <= ZONE_HOLD


## +1 when a heading runs toward the trail (south on SW-S, west on K-SW), else -1.
static func _zone_dir_of(tangent: Vector2) -> int:
	if absf(tangent.y) >= absf(tangent.x):
		return 1 if tangent.y > 0.0 else -1
	return 1 if tangent.x < 0.0 else -1


## Unit heading of a walker along its remaining path (ZERO when it has none).
static func _path_heading(v: Dictionary) -> Vector2:
	var p: Vector2 = v["pos"]
	for q: Vector2 in (v["path"] as Array):
		if p.distance_to(q) > 0.01:
			return (q - p).normalized()
	return Vector2.ZERO


## A new path that would turn a walker round inside the zebra zone waits until the
## walker has left the zone (it finishes crossing; reversing would walk it back
## through the walkers following it).  Returns true when the reroute is deferred.
func _reroute_deferred(v: Dictionary, new_path: Array) -> bool:
	var pos: Vector2 = v["pos"]
	var new_h := Vector2.ZERO
	for q: Vector2 in new_path:
		if pos.distance_to(q) > 0.01:
			new_h = (q - pos).normalized()
			break
	if new_h == Vector2.ZERO:
		return false
	var my_r := float(v.get("r", R_BG_W))
	var old_h := _path_heading(v)
	if OS.get_environment("DBG_STEER") != "" and pos.distance_to(Vector2(224.0, 549.9)) < 6.0:
		print("[rr] t=%.2f id=%s pos=%s old=%s new=%s old_h=%s new_h=%s" % [_walk_clock, String(v.get("wid","")), str(pos), str(v["path"]).substr(0, 80), str(new_path).substr(0, 80), str(old_h), str(new_h)])
	if old_h == Vector2.ZERO:
		if v.has("spot_lane") and _at_safe_place(v) and new_path[0] == v["spot_lane"] \
				and _bay_exit_busy(v, new_path[0], my_r):
			return true
		# Setting off from a standstill: do not step out next to a walker
		# already going the same way (behind me it would be cut off and held;
		# level with me, e.g. both standing on the same destination point, the
		# two would set off on top of each other); start once the gap is open.
		for o: Dictionary in _obstacles:
			if is_same(o, v) or (o.get("path", []) as Array).is_empty() or float(o.get("alpha", 1.0)) <= 0.01:
				continue
			var rel: Vector2 = (o["pos"] as Vector2) - pos
			var need := my_r + float(o.get("r", R_BG_W)) + FOLLOW_PAD
			# Only a walker level with me or ahead holds me.  One behind me waits
			# for me (I stand in its way since standers block, 9df2d88+), so
			# holding for it would deadlock; I set off and lead it.
			if rel.length() < need and _path_heading(o).dot(new_h) > 0.7 and rel.dot(new_h) >= -1.0:
				return true
		return false
	# Inside the zebra zone: any change of crossing direction (including one
	# right at the SW corner, where the new heading is only 90 deg off) waits
	# until the walker has finished crossing.
	# The single-file stub on to S likewise: turning there would meet the
	# walkers following down it head-on; the turn is made at S, off the path.
	# And the zone's north approach: a walker just out of the zone turning
	# back would re-enter it ungated (it is already past the zone edge gate),
	# against the turn in progress.
	if _in_zone_approach(pos, my_r) or (_in_trail_stub(pos) and not _at_trail_end(pos)):
		return _zone_dir_of(new_h) != _zone_dir_of(old_h)
	# Inside a single-lane run (it holds it): switch only when the new route's
	# first run can be granted now; until then keep walking the held one.
	if float(v.get("alpha", 1.0)) > 0.01:
		var rc_old := _route_chains(v)
		if not rc_old.is_empty() and int(rc_old[0][0]) >= 0 and _route_blocked(v, _chains_of(pos, new_path), false):
			return true
	# Inside the entry junction's stretch of the new route's first single-
	# lane run while that run is not free: switching now would leave me
	# standing in the stretch, in the way of the walkers coming out of that
	# run (C, seed 3).  Keep the current route until it is free.  (Further
	# back, at the hold point, the switch goes ahead: walkers held there
	# change their minds freely.)
	if float(v.get("alpha", 1.0)) > 0.01:
		var rc_new := _chains_of(pos, new_path)
		var run_n := _first_run(rc_new)
		if int(run_n[0]) < int(run_n[1]):
			var li_n := int(rc_new[int(run_n[0])][2])
			if li_n > 0:
				var d_in := 0.0
				var prev_n := pos
				for i_n in range(0, li_n):
					d_in += prev_n.distance_to(new_path[i_n])
					prev_n = new_path[i_n]
				if d_in < JUNCTION_R + 10.0 and _route_blocked(v, rc_new, false):
					return true
	if new_h.dot(old_h) > -0.5:
		return false
	# Turning round on a two-lane street: walking back on my own lane would put
	# me head-on with the oncoming lane's walkers, and stepping across cuts
	# through them.  Carry on to the end of the street (lanes taper to the
	# centre line at the node, under the junction mutex) and turn there.
	var nxt := Vector2.INF
	for q2: Vector2 in (v["path"] as Array):
		if pos.distance_to(q2) > 0.01:
			nxt = q2
			break
	if nxt != Vector2.INF and pos.distance_to(nxt) > 1.0:
		var fe2 := _first_leg_edge(pos, nxt)
		if not fe2.is_empty() and _edge_wide(fe2[0], fe2[1]) and nxt.distance_to(NODES[fe2[1]]) < 0.75:
			return true
	# Elsewhere: do not turn round on top of a walker already heading the new
	# way (it would land level with or just ahead of it); keep going until the
	# follow gap to every such walker is open, then turn and fall in behind.
	for o: Dictionary in _obstacles:
		if is_same(o, v) or (o.get("path", []) as Array).is_empty() or float(o.get("alpha", 1.0)) <= 0.01:
			continue
		var need := my_r + float(o.get("r", R_BG_W)) + FOLLOW_PAD
		if pos.distance_to(o["pos"]) < need and _path_heading(o).dot(new_h) > 0.7:
			return true
	return false


## Yield in the bay, not halfway across a lane another walker is using.
func _bay_exit_busy(v: Dictionary, lane: Vector2, radius: float) -> bool:
	var seconds := (v["pos"] as Vector2).distance_to(lane) / maxf(float(v["vmax"]), 1.0)
	for o: Dictionary in _obstacles:
		if is_same(o, v) or not bool(o.get("moving", false)) or float(o.get("alpha", 1.0)) <= 0.01:
			continue
		var gap := radius + float(o["r"]) + FOLLOW_PAD
		var remaining := seconds * float(o.get("vmax", 72.0)) + gap
		var from: Vector2 = o["pos"]
		if from.distance_to(lane) > remaining + gap:
			continue
		for to: Vector2 in _remaining_poly(o):
			var length := from.distance_to(to)
			if length <= 0.001:
				continue
			var end := to if length <= remaining else from.lerp(to, remaining / length)
			if Geometry2D.get_closest_point_to_segment(lane, from, end).distance_to(lane) < gap:
				return true
			remaining -= length
			if remaining <= 0.0:
				break
			from = to
	return false


## Largest advance in [0, want] along `poly` from arc length `s` that keeps the
## follow gap to every walker ahead and respects the zebra zone.
## Refresh (or open) a walker's request to enter the zebra zone in direction dir.
func _touch_zone_req(me_id: String, dir: int) -> Dictionary:
	var req: Dictionary = _zone_req.get(me_id, {})
	if req.is_empty() or int(req["dir"]) != dir or _walk_clock - float(req["seen"]) > ZONE_REQ_TTL:
		req = {"t": _walk_clock, "dir": dir, "seen": _walk_clock}
	req["seen"] = _walk_clock
	_zone_req[me_id] = req
	return req


func _limit_advance(v: Dictionary, poly: Array, cum: Array, s: float, want: float) -> float:
	var total: float = cum[-1]
	var ds := minf(want, total - s)
	if ds <= 0.0:
		return 0.0
	var me_id := String(v.get("wid", ""))
	var my_r := float(v.get("r", R_BG_W))
	var pos: Vector2 = v["pos"]
	var look := ds + 2.0 * R_NAMED_W + FOLLOW_PAD + 8.0
	# Held by a gate (zebra turn or single-lane run) this tick: others treat me
	# as a body to keep clear of, not as a walker crossing a junction.
	v["holding"] = false
	v["_why"] = ""
	var heading := (_poly_point(poly, minf(total, s + 1.0)) - pos).normalized()
	# My directed segments ahead within the lookahead: [end point, unit dir, arc to end].
	var ahead: Array = []
	for k in range(1, poly.size()):
		if float(cum[k]) <= s + 0.0001:
			continue
		var a: Vector2 = poly[k - 1]
		var b: Vector2 = poly[k]
		if a.distance_to(b) > 0.01:
			ahead.append([b, (b - a).normalized(), float(cum[k]) - s, a])
		if float(cum[k]) - s > look:
			break
	# West zebra zone: one direction at a time.  Judged on the unconstrained
	# step so a walker held at the zone edge (by the zone or by a leader) keeps
	# its place in the first-come-first-served order.
	var ds0 := ds
	# (Walkers on the trail stub were granted the zone at S before stepping on.)
	if not _in_zone_approach(pos, my_r) and not _in_trail_stub(pos):
		var p1 := _poly_point(poly, s + ds0)
		var mid_p := _poly_point(poly, s + ds0 * 0.5)
		if _in_zone_approach(p1, my_r) or _in_zone_approach(mid_p, my_r):
			var t_end := _poly_point(poly, minf(total, s + ds0 + 0.5)) - _poly_point(poly, maxf(0.0, s + ds0 - 0.5))
			var dir := _zone_dir_of(t_end)
			var req := _touch_zone_req(me_id, dir)
			var ur := _zone_u_range(my_r)
			# Expected exit: a walker cannot pass the slower walkers already
			# crossing ahead of it the same way, so it goes at their pace.
			var plat := _zone_platoon(dir)
			var v_eff := maxf(minf(float(v.get("vmax", 72.0)), float(plat[1])), 1.0)
			var my_exit := maxf(_walk_clock + (ur.y - _zone_u_north()) / v_eff, float(plat[0]) + 0.5)
			var room := dir > 0 or _swn_usage(-1, v) + 2.0 * my_r + FOLLOW_PAD <= SWN_CAP
			if room and dir < 0:
				room = _zone_exit_free(v, poly)
			if not room or not _zone_may_enter(me_id, dir, float(req["t"]), _zone_u(pos), my_exit):
				var lo2 := 0.0
				var hi2 := ds0
				for _it2 in 16:
					var m2 := (lo2 + hi2) * 0.5
					if _in_zone_approach(_poly_point(poly, s + m2), my_r):
						hi2 = m2
					else:
						lo2 = m2
				ds = lo2
				if ds <= 0.0:
					v["holding"] = true
					v["_why"] = "zone"
					return 0.0
	ds = _chain_gate(v, poly, cum, s, ds)
	if ds <= 0.0:
		v["holding"] = true
		v["_why"] = "run"
		return 0.0
	# Give-way fallback: the token holder is not held by the junction gate
	# (the body and follow checks below still stop it short of anyone).
	if me_id != _token:
		ds = _junction_gate(v, poly, cum, s, ds)
	if ds <= 0.0:
		v["_why"] = "junction"
		return 0.0
	for o: Dictionary in _obstacles:
		if is_same(o, v):
			continue
		var op: Array = o.get("path", [])
		if float(o.get("alpha", 1.0)) <= 0.01:
			continue
		var opos: Vector2 = o["pos"]
		if opos.distance_to(pos) > 3.0 * look + 2.0 * R_NAMED_W:
			continue
		if op.is_empty() or bool(o.get("holding", false)):
			# Check the actual arc step, including corners, against stopped bodies.
			var touch := my_r + float(o.get("r", R_BG_W))
			if opos.distance_squared_to(pos) < (touch + ds) * (touch + ds):
				var clear := _body_advance(ahead, pos, opos, touch + 0.002, ds)
				if clear < ds:
					ds = clear
					v["_why"] = "body:" + String(o.get("wid", ""))
					if ds <= 0.0:
						return 0.0
			if op.is_empty():
				continue
		if _at_safe_place(o) and not bool(o.get("moving", false)):
			continue  # waiting on its spot, off the walking line
		var need := my_r + float(o.get("r", R_BG_W)) + FOLLOW_PAD
		var orem := _remaining_poly(o)
		var lead_by := -INF
		for e: Array in ahead:
			var end_pt: Vector2 = e[0]
			var prev: Vector2 = opos
			var acc := 0.0
			var hit := false
			var ea: Vector2 = e[3]
			var ed: Vector2 = e[1]
			var el := ea.distance_to(end_pt)
			var o_to_end := 0.0
			for q: Vector2 in orem:
				var seg := prev.distance_to(q)
				# Shared when the other's leg runs the same way along the same line
				# and overlaps my leg.  Legs need not end on the same vertex: a
				# spot's lane point splits a street edge (same edge, same line).  The
				# 6.5 px line tolerance covers a leg started up to 6 px off the edge
				# (paths drop a first vertex within 6 px of the walker).
				if seg > 0.01 and (q - prev).normalized().dot(ed) > 0.98 \
						and absf((prev - ea).cross(ed)) <= 6.5 and absf((q - ea).cross(ed)) <= 6.5:
					var tp := (prev - ea).dot(ed)
					var tq := (q - ea).dot(ed)
					if maxf(tp, 0.0) < minf(tq, el) - 0.01:
						o_to_end = acc + (el - tp)
						hit = true
						break
				acc += seg
				prev = q
			if hit:
				lead_by = float(e[2]) - o_to_end
				break
		if lead_by == -INF:
			# No segment still shared (e.g. the other walker has just turned off at
			# a junction I am walking toward): keep clear of it only while it is in
			# front of me and walking away from me.  That relation cannot hold both
			# ways round, so two walkers never wait on each other here.
			var rel := opos - pos
			var rl := rel.length()
			if rl >= need + ds or rl < 0.01:
				continue
			var rn := rel / rl
			# Any step that closes on it counts (not only a 60-degree cone): a walker
			# turning off onto a spot leg is beside the line, not in front.
			if rn.dot(heading) <= 0.0 or _path_heading(o).dot(rn) <= 0.5:
				continue
			lead_by = INF
		elif lead_by < -0.5 or (absf(lead_by) <= 0.5 and String(o.get("wid", "")) >= me_id):
			continue
		var before_follow := ds
		ds = minf(ds, maxf(0.0, lead_by - need))
		if ds > 0.0 and _poly_point(poly, s + ds).distance_to(opos) < need:
			if pos.distance_to(opos) < need:
				ds = 0.0
			else:
				var lo := 0.0
				var hi := ds
				for _it in 14:
					var mid := (lo + hi) * 0.5
					if _poly_point(poly, s + mid).distance_to(opos) >= need:
						lo = mid
					else:
						hi = mid
				ds = lo
		if ds < before_follow:
			# The give-way token must follow the actual blocker, including
			# clearance holds after two paths stop sharing a segment.
			v["_why"] = "follow:" + String(o.get("wid", "")) + (" inf" if lead_by == INF else "")
		if ds <= 0.0:
			return 0.0
	if ds > 0.0 and _zone_req.has(me_id) and _in_zone_approach(_poly_point(poly, s + ds), my_r):
		_zone_req.erase(me_id)
		_zone_entered = true
	return ds


## Sweep each leg of the proposed step against a body, stopping at first contact.
static func _body_advance(ahead: Array, pos: Vector2, center: Vector2, radius: float, budget: float) -> float:
	var walked := 0.0
	for leg: Array in ahead:
		var stop := minf(budget, float(leg[2]))
		var dir: Vector2 = leg[1]
		var delta := center - pos
		var along := delta.dot(dir)
		if along > 0.0:
			var side := delta.cross(dir)
			var room := radius * radius - side * side
			if room > 0.0:
				var entry := walked + maxf(0.0, along - sqrt(room))
				if entry < stop:
					return entry
		if stop >= budget:
			break
		walked = stop
		pos = leg[0]
	return budget


func _build_chains() -> void:
	if not _chains.is_empty():
		return
	for nm: String in NODES.keys():
		var deg := 0
		for e0: Array in EDGES:
			if e0[0] == nm or e0[1] == nm:
				deg += 1
		if deg >= 3:
			_junctions.append(NODES[nm])
	var adj := {}
	for e: Array in EDGES:
		if NO_LOCK_EDGES.has(String(e[0]) + "|" + String(e[1])) or _edge_wide(e[0], e[1]):
			continue
		(adj.get_or_add(e[0], []) as Array).append(e[1])
		(adj.get_or_add(e[1], []) as Array).append(e[0])
	# A chain ends at every node that is not a plain bend of single-lane
	# streets: junctions, dead ends, and nodes where a two-way street (a passing
	# place) or the zebra stub meets it.
	var full_deg := {}
	for e1: Array in EDGES:
		full_deg[e1[0]] = int(full_deg.get(e1[0], 0)) + 1
		full_deg[e1[1]] = int(full_deg.get(e1[1], 0)) + 1
	var is_end := func(nm: String) -> bool:
		return (adj[nm] as Array).size() != 2 or int(full_deg.get(nm, 0)) != 2
	var used := {}
	for n0: String in adj.keys():
		if not is_end.call(n0):
			continue
		for n1: String in adj[n0]:
			if used.has(n0 + "|" + n1):
				continue
			var ch: Array = [n0, n1]
			var prev := n0
			var cur := n1
			while not is_end.call(cur):
				var nx: String = adj[cur][0] if adj[cur][0] != prev else adj[cur][1]
				prev = cur
				cur = nx
				ch.append(cur)
			var ci := _chains.size()
			_chains.append(ch)
			for k in range(1, ch.size()):
				used[ch[k - 1] + "|" + ch[k]] = true
				used[ch[k] + "|" + ch[k - 1]] = true
				_edge_chain[ch[k - 1] + "|" + ch[k]] = [ci, 1]
				_edge_chain[ch[k] + "|" + ch[k - 1]] = [ci, -1]
	# Chains drawn along the same pavement (H-T and H-X run side by side from
	# H for 300 px) share one lock: the later chain maps onto the earlier one,
	# with its sign flipped when it is oriented the other way.
	var remap := {}
	for i in _chains.size():
		for j in range(i + 1, _chains.size()):
			if remap.has(j):
				continue
			var f := _chain_overlap(_chains[i], _chains[j])
			if f != 0:
				remap[j] = [int(remap.get(i, [i, 1])[0]), f * int(remap.get(i, [i, 1])[1])]
	for k: String in _edge_chain.keys():
		var ec: Array = _edge_chain[k]
		if remap.has(int(ec[0])):
			var rm: Array = remap[int(ec[0])]
			_edge_chain[k] = [int(rm[0]), int(ec[1]) * int(rm[1])]
	for k: String in _edge_chain.keys():
		var nm: PackedStringArray = k.split("|")
		var bd: Array = Nav.band(nm[0], nm[1])
		var hw := (float(bd[1]) - float(bd[0])) * 0.5 if not bd.is_empty() else 0.0
		var ci0 := int(_edge_chain[k][0])
		_chain_half[ci0] = minf(float(_chain_half.get(ci0, INF)), hw)


## +1 / -1 when two chains share pavement (an edge of each within 40 px of the
## other away from their nodes, same / opposite chain orientation), else 0.
func _chain_overlap(ca: Array, cb: Array) -> int:
	for a in range(1, ca.size()):
		var pa: Vector2 = NODES[ca[a - 1]]
		var qa: Vector2 = NODES[ca[a]]
		for b in range(1, cb.size()):
			var pb: Vector2 = NODES[cb[b - 1]]
			var qb: Vector2 = NODES[cb[b]]
			var n := 0
			for k in 51:
				var p := pa.lerp(qa, float(k) / 50.0)
				if Geometry2D.get_closest_point_to_segment(p, pb, qb).distance_to(p) < 40.0 \
						and minf(minf(p.distance_to(pa), p.distance_to(qa)), minf(p.distance_to(pb), p.distance_to(qb))) > 45.0:
					n += 1
			if n >= 5:
				return 1 if (qa - pa).dot(qb - pb) > 0.0 else -1
	return 0


## [chain index, sign] of a leg a->b lying along a street edge (a within tol_a
## of the edge line, b within 0.75 px), or [-1, 0].
func _leg_chain(a: Vector2, b: Vector2, tol_a: float) -> Array:
	if a.distance_to(b) < 0.5:
		return [-1, 0]
	for e: Array in EDGES:
		var k := String(e[0]) + "|" + String(e[1])
		if not _edge_chain.has(k):
			continue
		var pu: Vector2 = NODES[e[0]]
		var pv: Vector2 = NODES[e[1]]
		if Geometry2D.get_closest_point_to_segment(b, pu, pv).distance_to(b) > 0.75:
			continue
		if Geometry2D.get_closest_point_to_segment(a, pu, pv).distance_to(a) > tol_a:
			continue
		var d := (pv - pu).normalized()
		if absf((b - a).normalized().dot(d)) < 0.9:
			continue
		var ec: Array = _edge_chain[k]
		return [int(ec[0]), int(ec[1]) * (1 if (b - a).dot(d) > 0.0 else -1)]
	return [-1, 0]


## A walker's chains ahead: [[chain, sign, leg index], ...], consecutive
## duplicates merged.  Leg 0 runs from where it stands to path[0].
func _route_chains(o: Dictionary) -> Array:
	var path: Array = o.get("path", [])
	if is_same(o.get("_rc_src", null), path) and int(o.get("_rc_n", -1)) == path.size():
		return o["_rc"]
	var out := _chains_of(o["pos"], path)
	o["_rc"] = out
	o["_rc_src"] = path
	o["_rc_n"] = path.size()
	return out


func _chains_of(pos: Vector2, path: Array) -> Array:
	var out: Array = []
	var prev := pos
	for i in path.size():
		var lc := _leg_chain(prev, path[i], LANE_OFF + 2.5 if i == 0 else 0.75)
		if out.is_empty() or int(out[-1][0]) != int(lc[0]) or int(out[-1][1]) != int(lc[1]):
			out.append([int(lc[0]), int(lc[1]), i])
		prev = path[i]
	return out


## Waiting for a reservation is only allowed off the walking lines: on the
## walker's own spot (or hidden at a door, handled in _door_busy).
func _at_safe_place(v: Dictionary) -> bool:
	if v.has("jhold_pos") and (v["pos"] as Vector2).distance_to(v["jhold_pos"]) < 2.0:
		return true
	return v.has("spot_pos") and (v["pos"] as Vector2).distance_to(v["spot_pos"]) < 2.0


## End node of chain entry e = [ci, sign, ...] (the node the walker leaves it by).
func _chain_end(e: Array) -> String:
	var ch: Array = _chains[int(e[0])]
	return String(ch[-1]) if int(e[1]) > 0 else String(ch[0])


## A free holding spot at junction jn that clears walker v, as "jn:i", or "".
func _free_jhold(v: Dictionary, jn: String) -> String:
	if not JHOLD.has(jn):
		return ""
	var me_id := String(v.get("wid", ""))
	var my_r := float(v.get("r", R_BG_W))
	var spots: Array = JHOLD[jn]
	for i in spots.size():
		var key := "%s:%d" % [jn, i]
		var holder := String(_jhold_res.get(key, ""))
		if holder == me_id:
			return key
		if holder != "" or my_r > float(spots[i][1]):
			continue
		if _spots_free(v, [spots[i][0]]):
			return key
	return ""


func _jhold_point(key: String) -> Vector2:
	var parts := key.split(":")
	return (JHOLD[parts[0]] as Array)[int(parts[1])][0]


func _release_jhold(v: Dictionary) -> void:
	var key := String(v.get("jhold", ""))
	if key != "" and String(_jhold_res.get(key, "")) == String(v.get("wid", "")):
		_jhold_res.erase(key)
	v.erase("jhold")
	v.erase("jhold_pos")


## Drop holding-spot reservations whose walker is gone, has no path, has left
## its spot, or no longer passes the spot's junction.
func _expire_jholds() -> void:
	for key: String in _jhold_res.keys():
		var wid := String(_jhold_res[key])
		var o: Dictionary = _vis.get(wid, _bg_vis.get(wid, {}))
		var keep := not o.is_empty() and String(o.get("jhold", "")) == key and not (o.get("path", []) as Array).is_empty()
		if keep and o.has("jhold_pos"):
			# Arrived at the spot earlier: released once it has walked off it.
			if bool(o.get("jhold_at", false)) and (o["pos"] as Vector2).distance_to(o["jhold_pos"]) > 3.0:
				keep = false
			elif not bool(o.get("jhold_at", false)) and not (o["path"] as Array).has(o["jhold_pos"]):
				keep = false  # re-routed before reaching it
		elif keep:
			var J: Vector2 = NODES[key.split(":")[0]]
			var on := false
			for q: Vector2 in o["path"]:
				if q.distance_to(J) < 0.75:
					on = true
					break
			keep = on
		if not keep:
			_jhold_res.erase(key)
			if not o.is_empty() and String(o.get("jhold", "")) == key:
				o.erase("jhold")
				o.erase("jhold_pos")
				o.erase("jhold_at")
		elif o.has("jhold_pos") and (o["pos"] as Vector2).distance_to(o["jhold_pos"]) < 2.0:
			o["jhold_at"] = true


## True when v holds every chain of rc[k0, k1).
func _run_held(v: Dictionary, rc: Array, k0: int, k1: int) -> bool:
	var me_id := String(v.get("wid", ""))
	for k in range(k0, k1):
		var cl: Dictionary = _chain_claim.get(int(rc[k][0]), {})
		var c := int(cl.get(me_id, 0))
		if c != int(rc[k][1]) and c != 2:
			return false
	return true


## True when walker v (or a walker standing at pos with path `path`) could
## not claim every chain of `rc` now.  The chain it is already inside (rc[0])
## is never waited on: it already shares that stretch.
func _route_blocked(v: Dictionary, rc: Array, inside_ok: bool) -> bool:
	var me_id := String(v.get("wid", ""))
	var run := _first_run(rc)
	for k in range(int(run[0]), int(run[1])):
		var e: Array = rc[k]
		if int(e[0]) < 0 or (k == 0 and inside_ok):
			continue
		var cl: Dictionary = _chain_claim.get(int(e[0]), {})
		if int(cl.get(me_id, 0)) == int(e[1]) or int(cl.get(me_id, 0)) == 2:
			continue
		if not _chain_blocker(v, int(e[0]), int(e[1])).is_empty():
			return true
	return false


## True when two walkers of radii ra, rb cannot pass side by side on chain ci.
func _conflicts(ra: float, rb: float, ci: int = -1) -> bool:
	# Needed width is 2(ra+rb): a named pair 80 px, named+bg 54, bg+bg 28.
	# Locked chains stay single-file for pairs the pavement cannot take.
	# B-C's painted band is 77 px (A4c), so named+bg and bg+bg pass there and
	# a named pair still yields.  Narrower locked streets (C-D-F, F-G-H, …)
	# still conflict for every pair.
	if ci < 0 or not _chain_half.has(ci):
		return true
	return 2.0 * float(_chain_half[ci]) < 2.0 * (ra + rb)


## The walker that keeps me out of chain ci going `sign`, or {}.
func _chain_blocker(v: Dictionary, ci: int, sign: int) -> Dictionary:
	var me_id := String(v.get("wid", ""))
	var my_r := float(v.get("r", R_BG_W))
	var claims: Dictionary = _chain_claim.get(ci, {})
	for o: Dictionary in _obstacles:
		if is_same(o, v) or (o.get("path", []) as Array).is_empty():
			continue
		if not _conflicts(my_r, float(o.get("r", R_BG_W)), ci):
			continue
		var oid := String(o.get("wid", ""))
		if float(o.get("alpha", 1.0)) <= 0.01 and not claims.has(oid):
			continue
		var rc := _route_chains(o)
		if rc.is_empty():
			continue
		var oc := int(claims.get(oid, 0))
		if (int(rc[0][0]) == ci and int(rc[0][1]) == -sign) or oc == -sign or oc == 2:
			return o
	# Fairness: an older request waiting at the other end goes first.
	var reqs: Dictionary = _chain_req.get(ci, {})
	var mine: Dictionary = reqs.get(me_id, {})
	var my_key := [-INF if me_id == _token else float(mine.get("t", _walk_clock)), me_id]
	for oid: String in reqs.keys():
		var rq: Dictionary = reqs[oid]
		if oid == me_id or int(rq["sign"]) != -sign or _walk_clock - float(rq["seen"]) > ZONE_REQ_TTL:
			continue
		var ow: Dictionary = _vis.get(oid, _bg_vis.get(oid, {}))
		if ow.is_empty() or not _conflicts(my_r, float(ow.get("r", R_BG_W)), ci):
			continue
		if [-INF if oid == _token else float(rq["t"]), oid] < my_key:
			return ow
	return {}


func _chain_request(me_id: String, ci: int, sign: int) -> Dictionary:
	var reqs: Dictionary = _chain_req.get_or_add(ci, {})
	var rq: Dictionary = reqs.get(me_id, {})
	if rq.is_empty() or int(rq["sign"]) != sign or _walk_clock - float(rq["seen"]) > ZONE_REQ_TTL:
		rq = {"t": _walk_clock, "sign": sign, "seen": _walk_clock}
	rq["seen"] = _walk_clock
	reqs[me_id] = rq
	return rq


## Drop claims of walkers no longer on or heading into their chain.
func _expire_claims() -> void:
	for ci: int in _chain_claim.keys():
		var cl: Dictionary = _chain_claim[ci]
		for wid: String in cl.keys():
			var o: Dictionary = _vis.get(wid, _bg_vis.get(wid, {}))
			var keep := false
			if not o.is_empty() and not (o.get("path", []) as Array).is_empty():
				for e: Array in _route_chains(o):
					if int(e[0]) == ci and (int(e[1]) == int(cl[wid]) or int(cl[wid]) == 2):
						keep = true
						break
			if not keep:
				cl.erase(wid)


## Arc length along poly of path waypoint i (0 = path[0]).
static func _wp_arc(v: Dictionary, cum: Array, i: int) -> float:
	var wpi: Array = v.get("wp_idx", [])
	var path: Array = v["path"]
	var k := wpi.size() - path.size() + i
	if k < 0 or k >= wpi.size() or int(wpi[k]) >= cum.size():
		return INF
	return float(cum[int(wpi[k])])


## [first, end) indices into rc of the first single-lane run: consecutive
## locked chains with no two-way street between them ([n, n] when none).
static func _first_run(rc: Array) -> Array:
	var k0 := 0
	while k0 < rc.size() and int(rc[k0][0]) < 0:
		k0 += 1
	var k1 := k0
	while k1 < rc.size() and int(rc[k1][0]) >= 0:
		k1 += 1
	return [k0, k1]


## True when walker v holds (or has just been granted) every chain of rc[k0, k1):
## a run is granted whole, so nobody holds one stretch while waiting for the
## next.  On failure its requests are queued on the chains it waits for.
func _try_claim_run(v: Dictionary, rc: Array, k0: int, k1: int, inside: bool) -> bool:
	if _try_claim_whole(v, rc, k0, k1, inside):
		if inside and _run_held(v, rc, k0, k1):
			if not v.has("jhold_pos"):
				_release_jhold(v)
		return true
	if inside:
		return false
	# Partial grant: the run up to a junction (between two of its chains) with a
	# free holding spot that clears me, longest first; the spot is reserved.
	for kc in range(k1 - 1, k0, -1):
		var jn := _chain_end(rc[kc - 1])
		var key := _free_jhold(v, jn)
		if key == "":
			continue
		if _try_claim_whole(v, rc, k0, kc, false, true):
			_jhold_res[key] = String(v.get("wid", ""))
			v["jhold"] = key
			v.erase("jhold_pos")
			v.erase("jhold_at")
			return true
	return false


## Grant rc[k0, k1) whole (see _try_claim_run).  to_spot: the run ends at a
## reserved holding spot, which is its exit (no exit / SWN check).
func _try_claim_whole(v: Dictionary, rc: Array, k0: int, k1: int, inside: bool, to_spot: bool = false) -> bool:
	var me_id := String(v.get("wid", ""))
	var blocked := false
	for k in range(k0, k1):
		var e: Array = rc[k]
		var cl: Dictionary = _chain_claim.get(int(e[0]), {})
		if int(cl.get(me_id, 0)) == int(e[1]) or int(cl.get(me_id, 0)) == 2:
			continue
		if k == 0 and inside:
			continue  # already in it: claimed below whatever happens
		if not _chain_blocker(v, int(e[0]), int(e[1])).is_empty():
			blocked = true
			_chain_request(me_id, int(e[0]), int(e[1]))
	# Enter only when the run's exit and a holding spot just past it are free
	# (no walker standing there), so whoever enters can always walk out.
	if not blocked and not to_spot and not (k0 == 0 and inside) and not _run_exit_free(v, rc, k1):
		blocked = true
	if not blocked and not to_spot and not (k0 == 0 and inside) and _run_feeds_swn(v, rc, k1):
		var my_r := float(v.get("r", R_BG_W))
		if _swn_usage(1, v) + 2.0 * my_r + FOLLOW_PAD > SWN_CAP:
			blocked = true
	if blocked:
		# Keep the entire request queued while a run drains. Otherwise each
		# newly freed chain can be taken by new opposing traffic before the
		# oldest walker gets its last chain.
		if not inside and not to_spot:
			for k in range(k0, k1):
				var e: Array = rc[k]
				if not _run_held(v, rc, k, k + 1):
					_chain_request(me_id, int(e[0]), int(e[1]))
		return false
	for k in range(k0, k1):
		var e2: Array = rc[k]
		var cl2: Dictionary = _chain_claim.get_or_add(int(e2[0]), {})
		var prev_c := int(cl2.get(me_id, 0))
		cl2[me_id] = int(e2[1]) if prev_c == 0 or prev_c == int(e2[1]) else 2
		if _chain_req.has(int(e2[0])):
			(_chain_req[int(e2[0])] as Dictionary).erase(me_id)
	return true


## Queue room used on one lane of SWN-B (dir +1: the east lane, walkers going
## down to the zebra; -1: the west lane, walkers coming up from it), as the sum
## of 2r + 4 over the walkers bound for that lane: on it, inside the zone (going
## north), or inside a single-lane run that ends at B (going south).
func _swn_usage(dir: int, v: Dictionary) -> float:
	var B: Vector2 = NODES["B"]
	var SWN: Vector2 = NODES["SWN"]
	var used := 0.0
	for o: Dictionary in _obstacles:
		if is_same(o, v) or float(o.get("alpha", 1.0)) <= 0.01:
			continue
		var op: Array = o.get("path", [])
		if op.is_empty():
			continue
		var opos: Vector2 = o["pos"]
		var ib := -1
		var isw := -1
		for i in op.size():
			if ib < 0 and (op[i] as Vector2).distance_to(B) < 0.75:
				ib = i
			if isw < 0 and (op[i] as Vector2).distance_to(SWN) < 0.75:
				isw = i
		var orr := float(o.get("r", R_BG_W))
		var on_swn := opos.x < 300.0 and opos.y > B.y - 2.0 and opos.y < SWN.y + 2.0 \
				and Geometry2D.get_closest_point_to_segment(opos, B, SWN).distance_to(opos) < 70.0
		if dir > 0:
			if isw < 0 or (ib >= 0 and ib > isw):
				continue
			if _in_zone_approach(opos, orr):
				continue
			var rc := _route_chains(o)
			var in_run := not rc.is_empty() and int(rc[0][0]) >= 0 and ib >= 0
			if on_swn or in_run:
				used += 2.0 * orr + FOLLOW_PAD
		else:
			if ib < 0 or (isw >= 0 and isw > ib):
				continue
			if on_swn or _in_zone_approach(opos, orr):
				used += 2.0 * orr + FOLLOW_PAD
	return used


## True when walker v's single-lane run rc[k0, k1) ends at B with SWN next
## (it will queue on the east lane of SWN-B for the zebra).
func _run_feeds_swn(v: Dictionary, rc: Array, k1: int) -> bool:
	var path: Array = v["path"]
	var end_i := (int(rc[k1][2]) - 1) if k1 < rc.size() else path.size() - 1
	if end_i < 0 or end_i + 1 >= path.size():
		return false
	return (path[end_i] as Vector2).distance_to(NODES["B"]) < 0.75 and (path[end_i + 1] as Vector2).distance_to(NODES["SWN"]) < 0.75


## Door check: a walker about to come out onto a single-lane run waits inside
## until it can be granted the run.
func _try_claim_route(v: Dictionary) -> bool:
	var rc := _route_chains(v)
	var run := _first_run(rc)
	var k0 := int(run[0])
	if k0 >= int(run[1]):
		return true
	if k0 > 0:
		# A run starting just past a short two-way stretch (the office door
		# plaza F-E is 68 px): claim it before coming out, never stand at the door.
		var path: Array = v["path"]
		var li := int(rc[k0][2])
		var acc := 0.0
		var prev: Vector2 = v["pos"]
		for i in li:
			acc += prev.distance_to(path[i])
			prev = path[i]
		if acc > RUN_HOLD + JUNCTION_R:
			return true
	return _try_claim_run(v, rc, k0, int(run[1]), false)


## Chain gate for walker v: the largest advance from s (<= ds) that keeps it
## out of a single-lane run it has not been granted.  A walker already inside a
## run never waits for it (it holds it).  Waiting happens only on its spot, at
## a door, or on the two-way street before the run, RUN_HOLD px short of the
## entry junction, on its own keep-left lane (passing place).
func _chain_gate(v: Dictionary, poly: Array, cum: Array, s: float, ds: float) -> float:
	var rc := _route_chains(v)
	if rc.is_empty():
		return ds
	var run := _first_run(rc)
	var k0 := int(run[0])
	var k1 := int(run[1])
	if k0 >= k1:
		return ds
	var safe := _at_safe_place(v) or float(v.get("alpha", 1.0)) <= 0.01
	if k0 == 0 and not safe:
		_try_claim_run(v, rc, 0, k1, true)
		_maybe_jhold_detour(v, rc, k1)
		return ds
	var li := int(rc[k0][2])
	var s_e := s if li == 0 else _wp_arc(v, cum, li - 1)
	var hold_s := s_e - RUN_HOLD
	# Hold where the keep-left lane is still full: just before the taper into
	# the entry junction starts (the poly vertex before the entry waypoint).
	if li > 0:
		var wpi: Array = v.get("wp_idx", [])
		var kk := wpi.size() - (v["path"] as Array).size() + li - 1
		if kk >= 0 and kk < wpi.size():
			var pi := int(wpi[kk])
			var prev_wp := int(wpi[kk - 1]) if kk >= 1 else 0
			if pi - 1 > prev_wp and pi - 1 < cum.size():
				var J: Vector2 = poly[pi]
				var tv0: Vector2 = poly[pi - 1]
				if tv0.distance_to(J) >= LANE_RAMP - 1.0:
					# ... 12 px further back still: a named walker coming out of
					# the run, tapering from the centre onto its own lane, then
					# passes a held named walker with r + r + 4 clearance (at the
					# taper start itself the gap is only ~41 px: junction deadlock).
					hold_s = minf(hold_s, float(cum[pi - 1]) - 16.0)
	# Ask for the run only near its entry (or from a spot right at it), and
	# only as the head of the queue: a walker that held a run while stuck
	# behind someone still waiting for it (lin behind bo on C-K, seed 2)
	# closed a wait cycle.  Following a walker that already holds the run the
	# same way counts as the head (the platoon goes in together).
	# Walking to my reserved holding spot: wait on the spot, not past it.
	if v.has("jhold_pos") and li > 0 and ((v["path"] as Array)[0] as Vector2).distance_to(v["jhold_pos"]) < 0.5:
		var s_sp := _wp_arc(v, cum, 0)
		if s_sp != INF:
			hold_s = minf(hold_s, s_sp)
	var near_entry := s_e - s <= RUN_HOLD + RUN_LOOK
	var at_spot := safe and (li == 0 or near_entry)
	v["_rw"] = "approach"
	var backing := _back_state(v)
	if backing == 1 and (v["path"] as Array).size() > 0:
		var s_bp := _wp_arc(v, cum, 0)
		if s_bp != INF:
			hold_s = minf(hold_s, s_bp)  # still walking back: stop on the spot
	if (at_spot or near_entry) and backing != 2:
		# A reservation holder is not requeued behind another approach.
		if _run_held(v, rc, k0, k1) or _queue_head(v, poly, cum, s, s_e, int(rc[k0][0]), int(rc[k0][1])):
			v["_rw"] = "claim"
			if _try_claim_run(v, rc, k0, k1, false):
				_back_clear(v, false)
				return ds
		else:
			v["_rw"] = "queue_behind"
	if at_spot or backing == 2:
		return 0.0
	var lim := clampf(hold_s - s, 0.0, ds)
	if lim <= 0.0 and backing == 0 and k0 > 0 and _back_off(v, rc):
		return 0.0
	return lim


## 0: not backing off.  1: walking back to the spot.  2: standing on it.
## Releases the back-off when it is over (spot behind me, timeout, re-route).
func _back_state(v: Dictionary) -> int:
	if not v.has("back_pos"):
		return 0
	var pos: Vector2 = v["pos"]
	var bp: Vector2 = v["back_pos"]
	var path: Array = v["path"]
	var timed_out := _walk_clock - float(v["back_t"]) > BACK_MAX
	if not bool(v.get("back_at", false)):
		if pos.distance_to(bp) < 1.5:
			v["back_at"] = true
			v["back_arr"] = _walk_clock
		elif path.is_empty() or (path[0] as Vector2).distance_to(bp) > 0.5 or timed_out:
			_back_clear(v, true)
			return 0
		else:
			return 1
	# On the spot: wait until nobody is at or crossing the place I left.
	var me_id := String(v.get("wid", ""))
	var from: Vector2 = v["back_from"]
	var r := float(v.get("r", R_BG_W))
	var clear := _walk_clock - float(v["back_arr"]) >= 0.3
	for o: Dictionary in _obstacles:
		if is_same(o, v) or float(o.get("alpha", 1.0)) <= 0.01:
			continue
		if _blames(o, me_id) > 0.0 or (o["pos"] as Vector2).distance_to(from) < r + float(o.get("r", R_BG_W)) + FOLLOW_PAD:
			clear = false
			break
	if clear or timed_out:
		_back_clear(v, true)
		return 0
	return 2


## > 0 when walker o is held up by walker me_id's body: the distance me_id must
## step back (its own width at least).  o stopped by body:<me>, or o, held at a
## run mouth, finding its run's exit shut by me (distance to clear that exit).
func _blames(o: Dictionary, me_id: String) -> float:
	if bool(o.get("moving", false)):
		return 0.0
	if String(o.get("_why", "")) == "body:" + me_id:
		return 1.0
	if String(o.get("_xb", "")) == me_id and _walk_clock - float(o.get("_xb_t", -9.0)) < 0.3:
		var me: Dictionary = _vis.get(me_id, _bg_vis.get(me_id, {}))
		return float(me.get("r", R_BG_W)) + float(o.get("r", R_BG_W)) + FOLLOW_PAD + 2.0
	return 0.0


func _back_clear(v: Dictionary, cool: bool) -> void:
	if not v.has("back_pos"):
		return
	v.erase("back_pos")
	v.erase("back_at")
	if cool:
		v["back_cool"] = _walk_clock + BACK_COOL


## Held at a run mouth with my body stopping a walker (its reason is
## "body:<me>"): step back 2r along the trail I came by, off its line.
func _back_off(v: Dictionary, rc: Array) -> bool:
	if _walk_clock < float(v.get("back_cool", 0.0)) or v.has("jhold_pos") or int(rc[0][0]) >= 0:
		return false
	var me_id := String(v.get("wid", ""))
	var need := 0.0
	for o: Dictionary in _obstacles:
		if not is_same(o, v):
			need = maxf(need, _blames(o, me_id))
	if need <= 0.0:
		return false
	var pos: Vector2 = v["pos"]
	var d := maxf(2.0 * float(v.get("r", R_BG_W)), need)
	var tr: Array = v.get("_tr", [])
	var bp := Vector2.ZERO
	var found := false
	var walked := 0.0
	var prev := pos
	for i in range(tr.size() - 1, -1, -1):
		var q: Vector2 = tr[i]
		walked += prev.distance_to(q)
		prev = q
		if pos.distance_to(q) >= d:
			bp = q
			found = walked <= d + 12.0
			break
	if not found or not nav_contains(bp, 0.0) or not _spots_free(v, [bp]):
		return false
	for kq in range(1, 5):
		if not nav_contains(pos.lerp(bp, float(kq) / 4.0), 0.0):
			return false
	if int(_leg_chain(pos, bp, LANE_OFF + 2.5)[0]) >= 0:
		return false
	var np: Array = [bp]
	np.append_array(v["path"])
	v["path"] = np
	v["back_pos"] = bp
	v["back_from"] = pos
	v["back_t"] = _walk_clock
	v["back_n"] = int(v.get("back_n", 0)) + 1
	return true


## Inside a run granted up to a holding spot: on reaching the spot's junction
## without the rest of the run, step onto the spot (path: spot, junction, ...).
func _maybe_jhold_detour(v: Dictionary, rc: Array, k1: int) -> void:
	var key := String(v.get("jhold", ""))
	if key == "" or v.has("jhold_pos"):
		return
	if _run_held(v, rc, 0, k1):
		_release_jhold(v)
		return
	var jn := key.split(":")[0]
	var J: Vector2 = NODES[jn]
	var path: Array = v["path"]
	if path.is_empty() or (path[0] as Vector2).distance_to(J) > 0.75:
		return
	var sp := _jhold_point(key)
	var pos: Vector2 = v["pos"]
	if pos.distance_to(J) > sp.distance_to(J) + 5.0:
		return
	# Straight onto the spot when that line stays on the pavement, else by
	# way of the junction node (F: the door plaza's corners).
	var direct := true
	for kq in range(1, 9):
		if not nav_contains(pos.lerp(sp, float(kq) / 8.0), 0.0):
			direct = false
			break
	var np: Array = [sp] if direct else [J, sp]
	np.append_array(path)
	v["path"] = np
	v["jhold_pos"] = sp


## A walker standing still (no path, held at a gate, or stopped): a body
## that will not get out of the way by itself this instant.
static func _standing(o: Dictionary) -> bool:
	return (o.get("path", []) as Array).is_empty() or bool(o.get("holding", false)) or not bool(o.get("moving", true))


## True when nobody stands at the exit of walker v's run rc[.., k1) or on the
## holding spot just past it (2r + 4 further along its own lane).
func _run_exit_free(v: Dictionary, rc: Array, k1: int, record: bool = true) -> bool:
	var path: Array = v["path"]
	if path.is_empty():
		return true
	var end_i := clampi((int(rc[k1][2]) - 1) if k1 < rc.size() else path.size() - 1, 0, path.size() - 1)
	var my_r := float(v.get("r", R_BG_W))
	var pts: Array = [path[end_i]]
	var pl: Variant = v.get("poly")
	if end_i + 1 < path.size() and pl is Array and is_same(v.get("poly_src", null), path):
		var cum: Array = [0.0]
		for k in range(1, (pl as Array).size()):
			cum.append(float(cum[-1]) + (pl[k - 1] as Vector2).distance_to(pl[k]))
		var sx := _wp_arc(v, cum, end_i)
		if sx != INF:
			pts.append(_poly_point(pl, sx + 2.0 * my_r + FOLLOW_PAD))
	var xb := _spots_blocker(v, pts)
	if record and xb != "":
		v["_xb"] = xb  # who keeps my run's exit shut (G14: it may step back)
		v["_xb_t"] = _walk_clock
	return xb == ""


## Zebra going north: its exit (SWN) and the holding spot just past it on my
## own lane up SWN-B must be free.  (Going south the exit is the trail end S,
## where walkers fade out of sight: always free.)
func _zone_exit_free(v: Dictionary, poly: Array) -> bool:
	var my_r := float(v.get("r", R_BG_W))
	var SWN: Vector2 = NODES["SWN"]
	var acc := 0.0
	var pts: Array = [SWN]
	for k in range(1, poly.size()):
		acc += (poly[k - 1] as Vector2).distance_to(poly[k])
		if (poly[k] as Vector2).distance_to(SWN) < 1.0:
			pts.append(_poly_point(poly, acc + 2.0 * my_r + FOLLOW_PAD))
			break
	return _spots_free(v, pts)


func _spots_free(v: Dictionary, pts: Array) -> bool:
	return _spots_blocker(v, pts) == ""


## The standing walker on one of pts, or "".
func _spots_blocker(v: Dictionary, pts: Array) -> String:
	var my_r := float(v.get("r", R_BG_W))
	for o: Dictionary in _obstacles:
		if is_same(o, v) or float(o.get("alpha", 1.0)) <= 0.01 or not _standing(o):
			continue
		var opos: Vector2 = o["pos"]
		for q: Vector2 in pts:
			if q.distance_to(opos) < my_r + float(o.get("r", R_BG_W)):
				return String(o.get("wid", "?"))
	return ""


## Stall clock (time with a path but not moving) and the off-screen wait at
## the trail end S (hidden at S with a path, waiting for the stub / zebra).
func _track_stall(v: Dictionary, delta: float) -> void:
	_classify_wait(v, delta)
	var has_path := not (v["path"] as Array).is_empty()
	var had_path := bool(v.get("_had_path", false))
	if has_path and not had_path:
		_trips_started += 1
	elif had_path and not has_path:
		_trips_done += 1
	v["_had_path"] = has_path
	if has_path and not bool(v.get("moving", false)):
		if float(v.get("stall", 0.0)) <= 0.0:
			_lock_run_px = maxf(_lock_run_px, _run_px_ahead(v))
		if float(v.get("stall", 0.0)) + delta > float(_lock_worst[0]):
			_lock_worst = [float(v.get("stall", 0.0)) + delta, String(v.get("wid", "")), "(%.0f,%.0f) t=%.1f" % [(v["pos"] as Vector2).x, (v["pos"] as Vector2).y, _walk_clock]]
	if has_path and not bool(v.get("moving", false)):
		v["stall"] = float(v.get("stall", 0.0)) + delta
		if OS.get_environment("DBG_STALL") != "" and float(v["stall"]) >= 8.0 and float(v["stall"]) - delta < 8.0:
			var chain := ""
			var cid := String(v.get("wid", ""))
			for _q in 8:
				var cw: Dictionary = _vis.get(cid, _bg_vis.get(cid, {}))
				if cw.is_empty():
					break
				var pl_d: Array = cw.get("poly", [])
				var tot_d := 0.0
				for kq in range(1, pl_d.size()):
					tot_d += (pl_d[kq - 1] as Vector2).distance_to(pl_d[kq])
				chain += " %s@(%.0f,%.0f)[%s|st%.1f|hold%s|goal %s|n%d s%.1f/%.1f src%s jh%s]" % [cid, (cw["pos"] as Vector2).x, (cw["pos"] as Vector2).y, String(cw.get("_why", "")), float(cw.get("stall", 0.0)), str(cw.get("holding", false)), str(cw.get("goal", "")), (cw["path"] as Array).size(), float(cw.get("s", 0.0)), tot_d, str(is_same(cw.get("poly_src", null), cw["path"])), String(cw.get("jhold", ""))]
				var wy := String(cw.get("_why", ""))
				if wy == "run":
					var rcd := _route_chains(cw)
					var rnd := _first_run(rcd)
					for kd in range(int(rnd[0]), int(rnd[1])):
						var cid2 := int(rcd[kd][0])
						chain += " {run c%d%s %s:" % [cid2, "+" if int(rcd[kd][1]) > 0 else "-", "-".join(PackedStringArray(_chains[cid2]))]
						for hid: String in (_chain_claim.get(cid2, {}) as Dictionary).keys():
							var hw: Dictionary = _vis.get(hid, _bg_vis.get(hid, {}))
							if not hw.is_empty():
								chain += " %s%d@(%.0f,%.0f)[%s|st%.1f|a%.1f|n%d|%s]" % [hid, int(_chain_claim[cid2][hid]), (hw["pos"] as Vector2).x, (hw["pos"] as Vector2).y, String(hw.get("_why", "")), float(hw.get("stall", 0.0)), float(hw.get("alpha", 1.0)), (hw["path"] as Array).size(), str((hw["path"] as Array).slice(0, 3))]
						for rid: String in (_chain_req.get(cid2, {}) as Dictionary).keys():
							var rq2: Dictionary = _chain_req[cid2][rid]
							if _walk_clock - float(rq2["seen"]) <= ZONE_REQ_TTL:
								chain += " req:%s%d@%.1f" % [rid, int(rq2["sign"]), float(rq2["t"])]
						chain += "}"
					chain += " exitfree=%s" % str(_run_exit_free(cw, rcd, int(rnd[1]))) if int(rnd[1]) > int(rnd[0]) else ""
				if not (wy.begins_with("follow:") or wy.begins_with("body:")):
					break
				cid = wy.split(":")[1].split(" ")[0]
			print("[stall8] t=%.1f token=%s%s" % [_walk_clock, _token, chain])
	else:
		v["stall"] = 0.0
	var at_s := has_path and float(v.get("alpha", 1.0)) <= 0.01 and _at_trail_end(v["pos"])
	if at_s:
		v["s_wait"] = float(v.get("s_wait", 0.0)) + delta
	elif float(v.get("s_wait", 0.0)) > 0.0:
		_close_s_wait(v)


## Length of the single-file run walker v has ahead (px along its path).
func _run_px_ahead(v: Dictionary) -> float:
	var rc := _route_chains(v)
	var run := _first_run(rc)
	if int(run[0]) >= int(run[1]):
		return 0.0
	var path: Array = v["path"]
	var i0 := int(rc[int(run[0])][2])
	var i1 := int(rc[int(run[1])][2]) if int(run[1]) < rc.size() else path.size()
	var acc := 0.0
	var prev: Vector2 = v["pos"] if i0 == 0 else path[i0 - 1]
	for i in range(i0, i1):
		acc += prev.distance_to(path[i])
		prev = path[i]
	return acc


## BL-0148 G14 lock check.  Fairness is first come first served, so a held
## walker waits for at most one pass of every other walker through its run:
## bound = walkers x (longest run / slowest speed).  No hold may outlast it,
## and no trip is still open (not arrived) at the end of the run.
func lock_stats() -> Dictionary:
	var n := 0
	var vmin := 1000.0
	var open_worst := 0.0
	var open_n := 0
	for d: Dictionary in [_vis, _bg_vis]:
		for id: String in d:
			var o: Dictionary = d[id]
			n += 1
			vmin = minf(vmin, maxf(float(o.get("vmax", 72.0)), 1.0))
			if not (o.get("path", []) as Array).is_empty():
				open_n += 1
				if not bool(o.get("moving", false)):
					open_worst = maxf(open_worst, float(o.get("stall", 0.0)))
	var bound := float(n) * _lock_run_px / vmin
	return {"walkers": n, "trips_started": _trips_started, "trips_done": _trips_done, "open_trips": open_n, "longest_hold_s": snappedf(float(_lock_worst[0]), 0.1), "longest_hold_who": "%s %s" % [_lock_worst[1], _lock_worst[2]], "open_hold_s": snappedf(open_worst, 0.1), "run_px": snappedf(_lock_run_px, 1.0), "vmin": vmin, "bound_s": snappedf(bound, 0.1), "locked": float(_lock_worst[0]) > bound or open_worst > bound or open_n > 0}


func _close_s_wait(v: Dictionary) -> void:
	var w := float(v.get("s_wait", 0.0))
	if w <= 0.0:
		return
	_s_wait_count += 1
	if w > 10.0:
		_s_wait_over10 += 1
	_s_wait_total += w
	_s_wait_max = maxf(_s_wait_max, w)
	v["s_wait"] = 0.0


## Diagnostics (BL-0148 G13): why a walker held at a single-lane run entry is
## waiting, accumulated in seconds per [run, class], plus the longest
## contiguous wait per run.  Classes: occupied_moving (an opposing claim
## holder is walking the run), occupied_stalled (an opposing holder is in it
## but not moving), yield_request (run empty of opposing holders; an older
## request at the other end goes first), exit_blocked (the run's exit or the
## holding spot past it is taken), other (queue-head / approach / SWN room).
func _classify_wait(v: Dictionary, delta: float) -> void:
	var wid := String(v.get("wid", ""))
	if String(v.get("_why", "")) != "run" or bool(v.get("moving", false)) or (v["path"] as Array).is_empty():
		_wc_cur.erase(wid)
		return
	var rc := _route_chains(v)
	var run := _first_run(rc)
	var k0 := int(run[0])
	var k1 := int(run[1])
	if k0 >= k1:
		_wc_cur.erase(wid)
		return
	var name := "-".join(PackedStringArray(_chains[int(rc[k0][0])]))
	var cls := "other"
	var me_r := float(v.get("r", R_BG_W))
	for k in range(k0, k1):
		var ci := int(rc[k][0])
		var sg := int(rc[k][1])
		var cl: Dictionary = _chain_claim.get(ci, {})
		for hid: String in cl.keys():
			if hid == wid or (int(cl[hid]) != -sg and int(cl[hid]) != 2):
				continue
			var hw: Dictionary = _vis.get(hid, _bg_vis.get(hid, {}))
			if hw.is_empty() or not _conflicts(me_r, float(hw.get("r", R_BG_W)), ci):
				continue
			cls = "occupied_moving" if bool(hw.get("moving", false)) else "occupied_stalled(%s)" % (String(hw.get("_why", "")) if not (hw.get("path", []) as Array).is_empty() else "nopath")
			break
		if cls != "other":
			break
	if cls == "other":
		for k in range(k0, k1):
			if not _chain_blocker(v, int(rc[k][0]), int(rc[k][1])).is_empty():
				cls = "yield_request"
				break
	if cls == "other" and not _run_exit_free(v, rc, k1, false):
		cls = "exit_blocked"
	if cls == "other":
		var rw := String(v.get("_rw", ""))
		if rw == "claim" and _run_feeds_swn(v, rc, k1):
			cls = "other_swn_cap"
		elif rw == "claim":
			cls = "other_claim_fail"
		elif rw != "":
			cls = "other_" + rw
	var key := name + "|" + cls
	_wc[key] = float(_wc.get(key, 0.0)) + delta
	var cur: Array = _wc_cur.get(wid, [name, 0.0, {}])
	if String(cur[0]) != name:
		cur = [name, 0.0, {}]
	cur[1] = float(cur[1]) + delta
	(cur[2] as Dictionary)[cls] = float((cur[2] as Dictionary).get(cls, 0.0)) + delta
	_wc_cur[wid] = cur
	var seg: Array = cur[3] if cur.size() > 3 else ["", 0.0]
	if String(seg[0]) != cls:
		seg = [cls, 0.0]
	seg[1] = float(seg[1]) + delta
	if cur.size() > 3:
		cur[3] = seg
	else:
		cur.append(seg)
	_wc_cur[wid] = cur
	var ck := name + "|" + String(cls).get_slice("(", 0)
	if float(seg[1]) > float(_wc_cmax.get(ck, 0.0)):
		_wc_cmax[ck] = float(seg[1])
	var mx: Array = _wc_max.get(name, [0.0, "", "", {}])
	if float(cur[1]) > float(mx[0]):
		var br := {}
		for c: String in (cur[2] as Dictionary).keys():
			br[c] = snappedf(float(cur[2][c]), 0.1)
		_wc_max[name] = [float(cur[1]), wid, "(%.0f,%.0f) t=%.1f" % [(v["pos"] as Vector2).x, (v["pos"] as Vector2).y, _walk_clock], br]


func wait_class_stats() -> Dictionary:
	var by := {}
	for key: String in _wc.keys():
		var parts := key.split("|")
		(by.get_or_add(parts[0], {}) as Dictionary)[parts[1]] = snappedf(float(_wc[key]), 0.1)
	var mx := {}
	for n: String in _wc_max.keys():
		mx[n] = {"max_s": snappedf(float(_wc_max[n][0]), 0.01), "who": _wc_max[n][1], "at": _wc_max[n][2], "by_class": _wc_max[n][3]}
	var cm := {}
	for k: String in _wc_cmax.keys():
		cm[k] = snappedf(float(_wc_cmax[k]), 0.1)
	return {"seconds_by_class": by, "max_contiguous_by_run": mx, "max_contiguous_by_class": cm}


## Off-screen waits at S so far: {count, over_10s, max_s, total_s, open} (waits still
## running are included, and counted, at their current length).
func trail_wait_stats() -> Dictionary:
	var cnt := _s_wait_count
	var mx := _s_wait_max
	var tot := _s_wait_total
	var open := 0
	var over10 := _s_wait_over10
	for d: Dictionary in [_vis, _bg_vis]:
		for id: String in d:
			var w := float((d[id] as Dictionary).get("s_wait", 0.0))
			if w > 0.0:
				cnt += 1
				open += 1
				if w > 10.0:
					over10 += 1
				tot += w
				mx = maxf(mx, w)
	return {"count": cnt, "over_10s": over10, "max_s": mx, "total_s": tot, "open": open}


## Give-way fallback (review 30 Nov).  When any walker has been blocked for
## GIVE_WAY_AFTER s, the blocked walker of highest fixed rank (named walkers
## before background ones, then by id) is followed along the walkers it is
## queued behind to the head of its queue, and that head takes the token.
## The token holder's requests rank before every other request at the zebra
## and the single-lane runs, nobody joins a zebra turn against it, and it
## keeps the token until it has walked GIVE_WAY_RUN s (or arrived).  See
## BL-0148 "Give-way fallback" for why this always clears.
func _update_token(delta: float) -> void:
	if _token != "":
		var t: Dictionary = _vis.get(_token, _bg_vis.get(_token, {}))
		if t.is_empty() or (t["path"] as Array).is_empty():
			_token = ""
		elif bool(t.get("moving", false)):
			_token_run += delta
			if _token_run >= GIVE_WAY_RUN:
				_token = ""
		if _token != "":
			return
	var best := ""
	var bkey: Array = []
	for d: Dictionary in [_vis, _bg_vis]:
		for id: String in d:
			var w: Dictionary = d[id]
			if (w["path"] as Array).is_empty() or float(w.get("stall", 0.0)) < GIVE_WAY_AFTER:
				continue
			var key := [0 if is_same(d, _vis) else 1, id]
			if best == "" or key < bkey:
				best = id
				bkey = key
	if best == "":
		return
	var h := best
	var seen := {best: true}
	for _i in 24:
		var w2: Dictionary = _vis.get(h, _bg_vis.get(h, {}))
		var why := String(w2.get("_why", ""))
		if not (why.begins_with("follow:") or why.begins_with("body:")):
			break
		var nid := why.split(":")[1].split(" ")[0]
		if nid == "" or seen.has(nid) or not (_vis.has(nid) or _bg_vis.has(nid)):
			break
		var nw: Dictionary = _vis.get(nid, _bg_vis.get(nid, {}))
		if (nw["path"] as Array).is_empty():
			break
		seen[nid] = true
		h = nid
	_token = h
	_token_run = 0.0
	if OS.get_environment("DBG_TOKEN") != "":
		print("[token] t=%.2f %s (from %s, why=%s)" % [_walk_clock, h, best, String((_vis.get(h, _bg_vis.get(h, {})) as Dictionary).get("_why", ""))])


## True when no walker queued for chain ci the same way (sign), and not yet
## holding it, is on my way between s and the run entry s_e.
func _queue_head(v: Dictionary, poly: Array, cum: Array, s: float, s_e: float, ci: int, sign: int) -> bool:
	if s_e - s < 1.0:
		return true
	var my_r := float(v.get("r", R_BG_W))
	var cl: Dictionary = _chain_claim.get(ci, {})
	var pts: Array = []
	var u := s + 4.0
	while u <= minf(s_e, s + 160.0):
		pts.append(_poly_point(poly, u))
		u += 6.0
	for o: Dictionary in _obstacles:
		if is_same(o, v) or float(o.get("alpha", 1.0)) <= 0.01:
			continue
		var oc := int(cl.get(String(o.get("wid", "")), 0))
		if oc == sign or oc == 2:
			continue
		# Only someone queued for this same run the same way is ahead of me
		# in its queue (oncoming walkers and standers are not).
		var queued := false
		for e: Array in _route_chains(o):
			if int(e[0]) == ci and int(e[1]) == sign:
				queued = true
				break
		if not queued:
			continue
		var opos: Vector2 = o["pos"]
		var touch := my_r + float(o.get("r", R_BG_W))
		for q: Vector2 in pts:
			if q.distance_to(opos) < touch:
				return false
	return true


## Junction stretches of a polyline: [[J, s_in, s_out], ...] for every
## junction vertex J on it.  The stretch runs from the vertex before J (where
## the keep-left lane starts tapering in, when that is within 80 px) or 45 px
## before it, to the matching point after it.
func _junction_spans(poly: Array, cum: Array) -> Array:
	var out: Array = []
	var total: float = cum[-1]
	for k in poly.size():
		var J: Vector2 = poly[k]
		var is_j := false
		for jp: Vector2 in _junctions:
			if jp.distance_to(J) < 0.75:
				is_j = true
				break
		if not is_j:
			continue
		var s_j: float = cum[k]
		var s_in := maxf(0.0, s_j - JUNCTION_R)
		var s_out := minf(total, s_j + JUNCTION_R)
		if k >= 1 and (poly[k - 1] as Vector2).distance_to(J) <= 80.0 and (poly[k - 1] as Vector2).distance_to(J) > JUNCTION_R:
			s_in = cum[k - 1]
		if k + 1 < poly.size() and (poly[k + 1] as Vector2).distance_to(J) <= 80.0 and (poly[k + 1] as Vector2).distance_to(J) > JUNCTION_R:
			s_out = cum[k + 1]
		out.append([J, s_in, s_out])
	return out


static func _arc_samples(poly: Array, s0: float, s1: float) -> Array:
	var out: Array = []
	var t := s0
	while t < s1 and out.size() < 60:
		out.append(_poly_point(poly, t))
		t += 4.0
	out.append(_poly_point(poly, s1))
	return out


## Junction gate: the largest advance (<= ds) that keeps walker v out of the
## stretch of its path through a junction while that stretch would come within
## body reach (r + r' + 4) of what is left of the stretch of a walker already in
## its own stretch of the same junction (a leader on my own lane excepted: the
## follow rule keeps that gap).  A walker in its stretch never waits here.
func _junction_gate(v: Dictionary, poly: Array, cum: Array, s: float, ds: float) -> float:
	var spans: Array = v.get("jspans", [])
	var my_r := float(v.get("r", R_BG_W))
	for sp: Array in spans:
		var s_in := float(sp[1])
		if s >= s_in - 0.001 or s + ds < s_in:
			continue
		var J: Vector2 = sp[0]
		var mine := _arc_samples(poly, s_in, float(sp[2]))
		var my_h := ((mine[-1] as Vector2) - (mine[0] as Vector2)).normalized()
		var blocked := false
		for o: Dictionary in _obstacles:
			if is_same(o, v) or float(o.get("alpha", 1.0)) <= 0.01 or (o.get("path", []) as Array).is_empty():
				continue
			if o.has("jhold_pos") and _at_safe_place(o):
				continue  # on a junction holding spot: off every walking line
			var opos: Vector2 = o["pos"]
			if opos.distance_to(J) > 120.0:
				continue
			var opoly: Array = o.get("poly", [])
			if opoly.size() < 2 or not is_same(o.get("poly_src", null), o["path"]):
				continue
			var os := float(o.get("s", 0.0))
			var opts: Array = []
			var o_hold := bool(o.get("holding", false))
			for osp: Array in o.get("jspans", []):
				if (osp[0] as Vector2).distance_to(J) < 0.75 and os >= float(osp[1]) - 0.001 and os <= float(osp[2]):
					opts = [opos] if o_hold else _arc_samples(opoly, os, float(osp[2]))
					break
			if opts.is_empty():
				continue
			var oh := _path_heading(o)
			var on_line := false
			for q: Vector2 in mine:
				if q.distance_to(opos) < 6.5:
					on_line = true
					break
			if on_line and oh.dot(my_h) > 0.7:
				continue
			var need := my_r + float(o.get("r", R_BG_W)) + FOLLOW_PAD
			for a: Vector2 in mine:
				for b: Vector2 in opts:
					if a.distance_to(b) < need:
						blocked = true
						break
				if blocked:
					break
			if blocked:
				break
		if blocked:
			ds = maxf(0.0, s_in - s - 0.01)
			if ds <= 0.0:
				return 0.0
	return ds


## Step walker v into a pocket on a branch of the junction at path[jw] that the
## walker b does not use; it re-routes to its goal from there.  Returns false
## when no branch has room.
func _start_pocket(v: Dictionary, jw: int, b: Dictionary) -> bool:
	var path: Array = v["path"]
	var J: Vector2 = path[jw]
	var jn := ""
	for n: String in NODES.keys():
		if (NODES[n] as Vector2).distance_to(J) < 0.75:
			jn = n
	if jn == "":
		return false
	var my_r := float(v.get("r", R_BG_W))
	var br := float(b.get("r", R_BG_W))
	var bpath: Array = [b["pos"]] + (b.get("path", []) as Array)
	var vpath: Array = [v["pos"]] + path
	var best: Variant = null
	var best_d := -INF
	for e: Array in EDGES:
		var other := ""
		if e[0] == jn:
			other = e[1]
		elif e[1] == jn:
			other = e[0]
		if other == "":
			continue
		var dirv: Vector2 = ((NODES[other] as Vector2) - J)
		var L := dirv.length()
		dirv /= L
		for dp in [my_r + br + FOLLOW_PAD + 10.0, my_r + br + FOLLOW_PAD + 30.0]:
			if dp > L - 2.0:
				continue
			var P: Vector2 = J + dirv * dp
			if not nav_contains(P):
				continue
			# Clear of b's route and of my own route through the junction.
			var dmin := INF
			for k in range(1, bpath.size()):
				dmin = minf(dmin, Geometry2D.get_closest_point_to_segment(P, bpath[k - 1], bpath[k]).distance_to(P))
			if dmin < my_r + br + FOLLOW_PAD:
				continue
			var ok := true
			for o: Dictionary in _obstacles:
				if is_same(o, v) or float(o.get("alpha", 1.0)) <= 0.01:
					continue
				if (o["pos"] as Vector2).distance_to(P) < my_r + float(o.get("r", R_BG_W)) + FOLLOW_PAD:
					ok = false
			if not ok:
				continue
			if dmin > best_d:
				best_d = dmin
				best = P
			break
	if best == null:
		return false
	var np: Array = path.slice(0, jw + 1)
	np.append(best)
	v["path"] = np
	v["goal"] = "pocket"
	_pocket[String(v.get("wid", ""))] = _walk_clock
	return true



## Offset polyline for a path: [poly, waypoint poly indices, first leg whose
## offset leaves walkable art (or -1)].  off_ok[j]: leg j (path[j-1] -> path[j]) is offset.
func _offset_poly(pos: Vector2, path: Array, off_ok: Array) -> Array:
	var n := path.size()
	var cont: Array = []  # cont[j]: offset carries through waypoint j (mitre)
	for j in n:
		var c := false
		if j >= 1 and j + 1 < n and absf(float(off_ok[j])) > 0.01 and absf(float(off_ok[j]) - float(off_ok[j + 1])) < 0.01 and _is_bend(path[j]):
			var d1: Vector2 = ((path[j] as Vector2) - path[j - 1]).normalized()
			var d2: Vector2 = ((path[j + 1] as Vector2) - path[j]).normalized()
			c = d1.dot(d2) > 0.34 and (path[j] as Vector2).distance_to(path[j - 1]) >= LANE_RAMP \
					and (path[j] as Vector2).distance_to(path[j + 1]) >= LANE_RAMP
		cont.append(c)
	var poly: Array = [pos]
	var wp: Array = []
	var bad := -1
	for j in n:
		var q: Vector2 = path[j]
		var q_pt := q
		if bool(cont[j]):
			var d1: Vector2 = (q - (path[j - 1] as Vector2)).normalized()
			var d2: Vector2 = ((path[j + 1] as Vector2) - q).normalized()
			var n1 := Vector2(d1.y, -d1.x)
			var n2 := Vector2(d2.y, -d2.x)
			q_pt = q + (n1 + n2) * (float(off_ok[j]) / (1.0 + n1.dot(n2)))
		var lo_j := float(off_ok[j])
		if j == 0 and absf(lo_j) > 0.01:
			# First leg from beside the line: steer onto the lane (slope <= the
			# ramp's 0.4), keep it, taper into the waypoint like any leg.
			var d0 := (q - pos)
			var ed := Vector2.ZERO
			var fe := _first_leg_edge(pos, q)
			if not fe.is_empty():
				ed = ((NODES[fe[1]] as Vector2) - (NODES[fe[0]] as Vector2)).normalized()
			if ed != Vector2.ZERO:
				var nn0 := Vector2(ed.y, -ed.x)
				var a0p := q - ed * (q - pos).dot(ed)
				var L0 := (q - a0p).dot(ed)
				var lat_now := (pos - a0p).dot(nn0)
				var dl := absf(lo_j - lat_now)
				if dl > 30.0 and OS.get_environment("DBG_STEER") != "":
					print("[steer] t=%.2f pos=%s q=%s lat_now=%.1f lo=%.1f" % [_walk_clock, str(pos), str(q), lat_now, lo_j])
				var ramp0: Array = []
				if L0 >= dl + LANE_RAMP + 1.0:
					if dl > 0.5:
						ramp0.append(a0p + ed * dl + nn0 * lo_j)
					ramp0.append(q - ed * LANE_RAMP + nn0 * lo_j)
				elif L0 > dl + 1.0 and dl > 0.5:
					# Too close to the junction for the full lane: steer onto my
					# own side as far as the taper allows (a turn-round near a node).
					var f0 := clampf((L0 - dl) / LANE_RAMP, 0.0, 1.0)
					ramp0.append(a0p + ed * dl + nn0 * (lo_j * f0))
				if not ramp0.is_empty():
					var chain0: Array = [pos] + ramp0 + [q]
					for c3 in range(1, chain0.size()):
						for f in [0.25, 0.5, 0.75, 1.0]:
							if bad < 0 and not nav_contains((chain0[c3 - 1] as Vector2).lerp(chain0[c3], f)):
								bad = 0
					poly.append_array(ramp0)
		if j > 0 and absf(lo_j) > 0.01:
			var a0: Vector2 = path[j - 1]
			var L := a0.distance_to(q)
			var d := (q - a0) / L
			var nn := Vector2(d.y, -d.x)
			var sc := bool(cont[j - 1])
			var ec := bool(cont[j])
			var ramp: Array = []
			if not sc and not ec:
				if L >= 2.0 * LANE_RAMP:
					ramp = [a0 + d * LANE_RAMP + nn * lo_j, q - d * LANE_RAMP + nn * lo_j]
				else:
					ramp = [(a0 + q) * 0.5 + nn * (lo_j * (L * 0.5) / LANE_RAMP)]
			elif not sc:
				ramp = [a0 + d * LANE_RAMP + nn * lo_j]
			elif not ec:
				ramp = [q - d * LANE_RAMP + nn * lo_j]
			var chain: Array = [poly[-1]] + ramp + [q_pt]
			for c2 in range(1, chain.size()):
				for f in [0.25, 0.5, 0.75, 1.0]:
					if bad < 0 and not nav_contains((chain[c2 - 1] as Vector2).lerp(chain[c2], f)):
						bad = j
			poly.append_array(ramp)
		poly.append(q_pt)
		wp.append(poly.size() - 1)
	return [poly, wp, bad]


## Street edge [u, v] (direction of travel) that leg a->b lies on, or [].
func _first_leg_off(a: Vector2, b: Vector2, r: float) -> float:
	var ue := _first_leg_edge(a, b)
	if ue.is_empty():
		return 0.0
	return _lane_lat(ue[0], ue[1], r)


## Street edge [u, v] (direction of travel) along which a first leg a->b runs:
## b on the edge, a within 70 px of its line and inside its length.
func _first_leg_edge(a: Vector2, b: Vector2) -> Array:
	if a.distance_to(b) < 1.0 or _leg_near_zebra(a, b):
		return []
	var best: Array = []
	var best_lat := INF
	for e: Array in EDGES:
		var pu: Vector2 = NODES[e[0]]
		var pv: Vector2 = NODES[e[1]]
		if Geometry2D.get_closest_point_to_segment(b, pu, pv).distance_to(b) > 0.75:
			continue
		var d := (pv - pu).normalized()
		var lat := absf((a - pu).cross(d))
		var t := (a - pu).dot(d)
		# (A few px past an end counts: a walker that turned round just past
		# the node it was heading for still takes its lane on the way back.)
		if lat > 70.0 or t < -4.0 or t > pu.distance_to(pv) + 4.0:
			continue
		t = clampf(t, 0.0, pu.distance_to(pv))
		if absf((b - a).normalized().dot(d)) < 0.9 and lat < 0.5:
			continue
		var proj := pu + d * t
		if absf((b - proj).normalized().dot(d)) < 0.99 or proj.distance_to(b) < 1.0:
			continue
		# Several streets meet at b: take the one I am actually on (nearest
		# its line), not the first listed (W-B passes 65 px from SWN-B's lane).
		if lat < best_lat:
			best_lat = lat
			best = [e[0], e[1]] if (b - proj).dot(d) > 0.0 else [e[1], e[0]]
	return best


func _leg_edge(a: Vector2, b: Vector2) -> Array:
	for e: Array in EDGES:
		var pu: Vector2 = NODES[e[0]]
		var pv: Vector2 = NODES[e[1]]
		if Geometry2D.get_closest_point_to_segment(a, pu, pv).distance_to(a) > 0.75 \
				or Geometry2D.get_closest_point_to_segment(b, pu, pv).distance_to(b) > 0.75:
			continue
		return [e[0], e[1]] if (b - a).dot(pv - pu) > 0.0 else [e[1], e[0]]
	return []


## Body-scaled keep-left lane of a walker of radius r on street u->v: its
## signed distance to the left of the centre line.  Every walker keeps 22 px
## (a named body + 2) left of the painted band's middle, so the two lanes are
## 44 px apart (two named walkers pass with 4 px between bodies), never closer
## than 1 px of body to the band edge.
static func _lane_lat(u: String, w: String, r: float) -> float:
	var bd: Array = Nav.band(u, w)
	if bd.is_empty():
		return 0.0
	var lo := float(bd[0])
	var hi := float(bd[1])
	var o := clampf(minf(R_NAMED_W + 2.0, (hi - lo) * 0.5 - r - 1.0), 0.0, 1000.0)
	# Left normal (d.y, -d.x) = -n: lateral along n is c - o.
	return o - (lo + hi) * 0.5


func _leg_off(a: Vector2, b: Vector2, r: float) -> float:
	var ue := _leg_edge(a, b)
	if ue.is_empty():
		return 0.0
	return _lane_lat(ue[0], ue[1], r)


static func _edge_wide(u: String, w: String) -> bool:
	var bd: Array = Nav.band(u, w)
	return not bd.is_empty() and float(bd[1]) - float(bd[0]) >= WIDE_MIN


## True when q keeps `need` px from every walking line: each street's centre
## line and both named keep-left lanes, and the plaza access line.
func _lane_clear(q: Vector2, need: float) -> bool:
	for e: Array in EDGES:
		var pu: Vector2 = NODES[e[0]]
		var pv: Vector2 = NODES[e[1]]
		var d := (pv - pu).normalized()
		var nl := Vector2(d.y, -d.x)
		for lat in [0.0, _lane_lat(e[0], e[1], R_NAMED_W), -_lane_lat(e[1], e[0], R_NAMED_W)]:
			var off: Vector2 = nl * float(lat)
			if Geometry2D.get_closest_point_to_segment(q, pu + off, pv + off).distance_to(q) < need:
				return false
	if Geometry2D.get_closest_point_to_segment(q, PLAZA_ACCESS[0], PLAZA_ACCESS[1]).distance_to(q) < need:
		return false
	return true


## A degree-2 street node (a bend, not a junction or dead end).
func _is_bend(p: Vector2) -> bool:
	for nm: String in NODES.keys():
		if (NODES[nm] as Vector2).distance_to(p) < 0.75:
			var deg := 0
			for e: Array in EDGES:
				if e[0] == nm or e[1] == nm:
					deg += 1
			return deg == 2
	return false


## Legs through or next to the west zebra zone stay on the centre line: the
## zone already runs one direction at a time (FCFS turns), and its u-coordinate
## bookkeeping assumes centre-line positions.
static func _leg_near_zebra(a: Vector2, b: Vector2) -> bool:
	var L := a.distance_to(b)
	var n := maxi(1, int(ceil(L / 4.0)))
	for i in n + 1:
		if _zebra_dist(a.lerp(b, float(i) / float(n))) < _zone_pad(R_NAMED_W) - 0.5:
			return true
	return false


## A leg gets the lane offset only when it is a street leg: both ends and the
## middle on a graph edge (not a spot step-out or the bus-door apron), and
## clear of the zebra zone.
func _leg_offsettable(a: Vector2, b: Vector2) -> bool:
	if _leg_near_zebra(a, b):
		return false
	for p in [a, (a + b) * 0.5, b]:
		if float(_nearest_lane(p)[1]) > 0.5:
			return false
	return true


## The polyline vertices a walker still has to walk (offset legs included).
static func _remaining_poly(o: Dictionary) -> Array:
	var pl: Variant = o.get("poly")
	var op: Array = o.get("path", [])
	if not (pl is Array) or (pl as Array).size() < 2 or not is_same(o.get("poly_src", null), op):
		return op
	var out: Array = []
	var s := float(o.get("s", 0.0))
	var acc := 0.0
	for k in range(1, (pl as Array).size()):
		acc += (pl[k - 1] as Vector2).distance_to(pl[k])
		if acc > s + 0.0001:
			out.append(pl[k])
	return out


## Route coordinate u of a point in the zone (see _zone_u_range).
static func _zone_u(p: Vector2) -> float:
	return p.y - 665.0


## [latest expected exit time (walk clock), slowest top speed] of the walkers
## inside the zone going direction `dir`; [now, INF] when there are none.
func _zone_platoon(dir: int) -> Array:
	var h := _walk_clock
	var vmin := INF
	for o: Dictionary in _obstacles:
		var orr := float(o.get("r", R_BG_W))
		if (o.get("path", []) as Array).is_empty() or float(o.get("alpha", 1.0)) <= 0.01 or not _in_zone_approach(o["pos"], orr):
			continue
		var hd := _path_heading(o)
		if hd == Vector2.ZERO or _zone_dir_of(hd) != dir:
			continue
		var ov := maxf(float(o.get("vmax", 72.0)), 1.0)
		vmin = minf(vmin, ov)
		var u := _zone_u(o["pos"])
		var ur := _zone_u_range(orr)
		var left := (ur.y - u) if dir > 0 else (u - _zone_u_north())
		h = maxf(h, _walk_clock + maxf(left, 0.0) / minf(ov, vmin))
	return [h, vmin]


func _zone_may_enter(me_id: String, dir: int, t_req: float, my_u: float, my_exit: float) -> bool:
	var leads_occupant := false
	var occ_mine := false
	for o: Dictionary in _obstacles:
		if String(o.get("wid", "")) == me_id:
			continue
		if (o.get("path", []) as Array).is_empty() or float(o.get("alpha", 1.0)) <= 0.01:
			continue
		if not _in_zone_approach(o["pos"], float(o.get("r", R_BG_W))) and not _in_trail_stub(o["pos"]):
			continue
		var h := _path_heading(o)
		if h == Vector2.ZERO:
			continue
		if _zone_dir_of(h) != dir:
			return false
		occ_mine = true
		var ou := _zone_u(o["pos"])
		if (dir > 0 and my_u > ou) or (dir < 0 and my_u < ou):
			leads_occupant = true
	# Zone sizes differ by footprint, so a walker can stand just outside its own
	# zone AHEAD of a larger walker already inside its zone.  It goes with that
	# walker's turn; holding it would hold the occupant (and the other side).
	if leads_occupant:
		return true
	# Who else is waiting at the zone edge, per side (oldest request first).
	var mine := [-INF if me_id == _token else t_req, me_id]
	var opp := [INF, ""]
	for oid: String in _zone_req.keys():
		var r: Dictionary = _zone_req[oid]
		if _walk_clock - float(r["seen"]) > ZONE_REQ_TTL:
			_zone_req.erase(oid)
			continue
		var key := [-INF if oid == _token else float(r["t"]), oid]
		if int(r["dir"]) == dir:
			if key < mine:
				mine = key
		elif key < opp:
			opp = key
	var opp_waiting := float(opp[0]) != INF
	# A turn just taken by a walker that has not stepped in yet stays reserved
	# for its side (it may be a step behind a walker of its own side).
	var reserved := not _zone_entered and _walk_clock - _zone_turn_start <= TURN_RESERVE
	# Give-way fallback: the token holder waiting on the other side ends this
	# side's turn now (nobody joins it); the token holder's own side keeps
	# or takes the turn as soon as the other side has drained.
	var opp_token := _token != "" and String(opp[1]) == _token
	var me_token := _token != "" and me_id == _token
	if _zone_owner == dir:
		# Join the turn in progress while it still drains within DRAIN_MAX of
		# its start, or nobody waits on the other side.
		if occ_mine:
			return not opp_token and (not opp_waiting or my_exit <= _zone_turn_start + DRAIN_MAX)
		if reserved:
			return not opp_token
		# My side's turn is over: when the other side waits, it goes next.
		if opp_waiting and not me_token:
			return false
	elif _zone_owner != 0 and reserved and opp_waiting and not me_token:
		return false
	elif _zone_owner == 0 and opp_waiting and opp < mine:
		return false
	_zone_owner = dir
	_zone_turn_start = _walk_clock
	_zone_entered = false
	return true


static func _poly_point(poly: Array, s: float) -> Vector2:
	if poly.is_empty():
		return Vector2.ZERO
	if poly.size() == 1:
		return poly[0]

	var total: float = 0.0
	var max_iters: int = 4096
	var i: int = 1
	while i < poly.size() and i < max_iters:
		var a: Vector2 = poly[i - 1]
		var bpt: Vector2 = poly[i]
		total += a.distance_to(bpt)
		i += 1

	var left: float = s
	if not is_finite(left) or left < 0.0:
		left = 0.0
	if left > total:
		left = total

	i = 1
	while i < poly.size() and i < max_iters:
		var a: Vector2 = poly[i - 1]
		var bpt: Vector2 = poly[i]
		var seg: float = a.distance_to(bpt)
		if left <= seg:
			var t: float = 0.0
			if seg > 0.000001:
				t = left / seg
			return a + (bpt - a) * t
		left -= seg
		i += 1

	return poly[-1]


func debug_outfit(a: Dictionary, pose: Dictionary = {}) -> Dictionary:
	var id := String(a.get("id"))
	var clock: Dictionary = state.get("clock", {}) if state.get("clock") is Dictionary else {}
	var layers: Dictionary = Attire.layers_for(a, clock)
	var key := "%s_0" % id
	if not pose.is_empty():
		key = sprite_key(id, pose.get("dir", Vector2.DOWN), bool(pose.get("moving", false)), float(pose.get("phase", 0.0)), _bubble_active(a))
		if bool(pose.get("seated", false)):
			var facing := String(pose.get("facing", "s"))
			var side := "%s_seat_%s" % [id, facing]
			if (facing == "e" or facing == "w") and _tex.has(side):
				key = side
			elif _tex.has("%s_seat_0" % id):
				key = "%s_seat_0" % id
	var pres: Dictionary = a.get("presence", {}) if a.get("presence") is Dictionary else {}
	var hands := String(pres.get("hands", "free"))
	key = _hands_key(id, key, hands, String(pres.get("item", "") if pres.get("item") != null else ""))
	var applied := Attire.apply_key(id, key, layers, func(k: String) -> bool: return _tex.has(k))
	return {"frame": applied, "layers": layers, "base_frame": key}
