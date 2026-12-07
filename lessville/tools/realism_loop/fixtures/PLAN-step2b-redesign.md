# PLAN — BL-0148 step 2b path-following redesign (BL-0167 loop job 1)

Status: plan and checks only. Per Maruthi via review (16 Nov 13:42 SGT) the walker
logic is NOT hand-coded; this plan is the first job spec of the BL-0167 local
realism loop (`tools/realism_loop/jobs/job1-2b-walker-crossings.yaml`).

## Why the three earlier attempts failed (do not repeat)
1. fix1/fix2: sideways separation push after each step. Net displacement no
   longer matched `dir` (119 then 68 bg frames faced against velocity) and the
   nav-clamped push could not open 40 px on 12-26 px half-width corridors.
2. a3 (A+C queue): along-path queue was right, but the yield hold point was
   Euclidean (`pos - head * 104`). At a corner it lay off every corridor; bo
   walked straight to it and left the pavement (off-nav at t=375.1 s). The
   structured day-sim had no mid-route flips, so it never saw that case.

## Design
- Each walker owns a path polyline built from graph nodes (corridor centre
  lines). State is arc length `s` on that polyline plus a scalar speed. Position
  is always `P(s)`; facing is always the tangent `P'(s)` (never a velocity after
  avoidance). No lateral displacement, so stay-on-nav holds by construction.
- Avoidance is speed control only: `s_dot in [0, v_max]`.
  - Follow: on shared segments keep `>= r_i + r_j + 4 px` arc gap to the
    walker ahead (named r 20, background r 7).
  - Crossings: each zebra (crossing_west on SW-S; crossing_east has no graph
    edge today) is a reservation resource with an entry point at each curb,
    defined as the arc position on the incoming segment `ENTRY + r` before the
    polygon. A walker may enter only when the zebra holds no walker in the
    opposite direction and no same-direction walker within the follow gap of
    the entry. Otherwise it stops at its hold point = `P(s_entry - r)` which is
    ON its own path segment (G16 snap by construction; asserted by
    `nav_contains`).
  - Right-of-way: first come first served by request time; tie by id.
- Destination flip mid-route: rebuild the path from the current `P(s)` along
  the current segment to the better end node (existing `_best_start`), then the
  graph route. If the flip reverses direction on a zebra, the walker turns in
  place (tangent flips, one idle frame) and leaves by the nearest curb on the
  same segment; it never cuts a corner.
- Deadlock breaker: if a walker has waited 8 s, it gets priority; reservation
  holders that are stopped are released to clear in their own direction. Wait
  cap 10 s; the breaker only changes speeds, never positions.
- Lateral lane offsets: optional, only if the offset polyline stays inside
  the same corridor/crossing polygon (checked against the nav set at build
  time); default is none.
- Standing crowds at a destination (bus stop / park) are separate
  (job 1b: distinct standing slots), out of this job.

## Checks (the loop's gates for job 1)
Run order per G16: unchanged nav, facing and bus tests first.
- `crossing overlap (dense seeded sim)` (new, G12, fails on main 1a099fc):
  zebra overlap pair-ticks == 0; footprint margin >= 0; facing vs step and vs
  path tangent <= 11.48 deg (dot 0.98); 0 off-nav.
- `walkers progress (no stall, max wait 10 s)` (new): every walker reaches its
  last goal after settle; max wait <= 10 s. Passes on main (guard for the fix).
- Multi-hour seeded sim: `tools/sim_crossings.gd`, seeds 1-3 x 3 h, same gates.
- Unchanged: facing matches heading, pedestrians stay on nav, bus route and
  dwell, seats 36/36, atmosphere, attire, Lin hair --renders, terrace, office.
- G4: 4x crops at each crossing at busy moments, before/after, plus a motion
  strip; review reviews.

## Fail-before
`evidence/BL-0148/proof-step2b-redesign-fail-before.log`.
