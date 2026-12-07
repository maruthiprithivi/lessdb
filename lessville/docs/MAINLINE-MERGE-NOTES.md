# BL-0251 slice 1: Godot mainline

## History

Mainline started from `7509b11` (BL-0148 hand-coded walker path following). Its G13/G14 logic keeps arc-length movement, follow gaps, zebra reservations, and the step-back when a waiting walker blocks another. Its dense overlap, progress and no-lock checks and deterministic corner-follow, zebra-flip and oncoming scenarios remain in the suite.

1. `bbd4fdf`, merged as `4a6981d`: steps 2b/3/4, including role/place attire in Town and interiors, café terrace seats and layering, Lin's off-duty/profile art, the Office bed paint-out, and timeline and crossing render tools.
2. `856b5a0`, merged as `e62fb89`: eight townsfolk sprite sets, palette and floating-part fixes, and the sprite plus solo-render character gate. BL-0192 rider art is not included.
3. `b3aa71c`, merged as `b2cbc4f`: the BL-0167 realism loop in `tools/realism_loop`, including the behavior pre-gate, G15 import/preflight checks and the crossing gallery. The G12 job 1a/1b arc-length and follower checks already shared with the hand-code parent run once, at their original thresholds.

## Conflict resolutions

| Parent | File | Resolution |
| --- | --- | --- |
| Integration | `scripts/lessville/town_view.gd` | Route café terrace sitters to the catalog anchors. Keep exclusive, lane-safe walker goals for park and bus-stop idlers rather than bypassing them with decorative offsets or unconditional bench placement. The snapshot `agent_pose()` still uses step-1 seat anchors and safe standing offsets. |
| Townsfolk | `scripts/lessville/town_view.gd` | Run the hand-code background visibility cutoff before the new townsfolk draw path. Keep the sprite selection, mirroring, shadows, and pavement-clamped draw nudge; none changes walker positions. |
| Townsfolk | `test/test_suite.gd` | Register the character-system gate alongside the existing attire, terrace, and Office tests. |
| Realism loop | `scripts/lessville/town_view.gd` | Keep `_advance_walker()` as the shared function, with the hand-code arc-length implementation instead of the loop branch's older straight-waypoint implementation. Keep the background route deferral, door fade, and trail hold handling. |
| Realism loop | `test/crossing_sim.gd` | Keep the G12 arc/follow metrics together with the hand-code visible-walker filter, all-body overlap measurements, and lock diagnostics. |
| Realism loop | `test/test_suite.gd` | Keep every hand-code crossing assertion and scenario. Both parents' matching G12 checks share the same case bodies; the follower case reports its margin and ends once. |
| Realism loop | `tools/render_crossings.gd` | Resolve the add/add using the shared seeded gallery with `CROSS_MINUTE` configurable for frame replays; the default is still 750. |

## Local check and remaining scope

Run `tools/godot_check.sh` from the clone. `GODOT` overrides Godot and `LESSVILLE_PYTHON` overrides `/usr/bin/python3`; the chosen Python must import Pillow and NumPy. The gate clears imported textures, checks Godot diagnostics even on exit zero, parses every script under `scripts/`, runs the suite offline and requires its aggregate PASS line.

The final offline gate exited 0: `[lessville-tests] PASS: 413 checks (6 expected failures)`. Clean import and script parsing passed. All 407 non-xfail checks passed, including crossing clearance, heading, navigation, arc length, follow gap, no-lock, six deterministic walker scenarios, attire, Lin hair, terrace layers, seat rendering, and the character check (159 sprites and 13 drawn figures, none off spec). Office scoring reported four xfails, seven hard passes, zero XPASS and zero unexpected failures.

The main-scene fixture used no HTTP; the live-service probe was not run. Character renders and Lin hair crops used temporary gate artifacts under `.godot/`. In slice 1, the atmosphere, attire and Office review frames were absent. Slice 2 requires atmosphere and attire review frames; see [developer commands](DEV-COMMANDS.md).

The dense comparison uses seed 7, 600 s of traffic plus 180 s settling, 23,400 ticks and 15 walkers. On parent `7509b11`: 21.13 s max visible wait, 722 body-overlap pair-ticks. After fixing the Python interpreter, the initial mainline gate measured 79.60 s and 545 pair-ticks. The long hold was a regression: the follow clearance check could stop a walker without identifying its blocker, leaving the give-way token on the follower instead of the walker stalled at the junction.

The final gate measured **14.40 s** max visible wait (0 unreached) and **572** body-overlap pair-ticks, both below the parent. There were 0 zebra, apron and shared-segment follow overlaps, 0 off-nav samples and no lock. The 572 body-overlap pair-ticks were 325 waiting, 140 junction, 71 head-on, 32 other and 4 standing. The parent had 474, 151, 70, 23 and 4 respectively: the total decreased, but head-on and other overlaps did not.

The 10 s visible-wait and zero-body-overlap assertions are strict expected failures for BL-0148. The painted single lanes at H, C–D–F and B–C lack room for a passing place; the owner decision is pending. These are known limitations, not passes. An unexpectedly passing assertion fails the suite. Reaching every final goal after settling remains a hard check.

Historical slice 1 result: the separate realism-loop unit file ran 109 tests: 106 passed, two failed and one errored. These failures predated slice 1 and were not part of `tools/godot_check.sh`. The unit file was retired with its orchestrator in [slice 3b](RETIRED-IN-SLICE3.md):

- `test_wrong_corner_carry_fails_with_tick`: `AssertionError: 'agent L-path: tick 15' not found in ''` (the fixture's mutation no longer matches the walker).
- `test_recorded_mangled_searches_locate_in_town_view`: `AssertionError: 'SEARCH matched 0 times (even ignoring quotes)' != 'quote-insensitive'` (the recorded search no longer matches).
- `test_thinking_within_budget_single_call`: `RuntimeError: llm unavailable: RuntimeError('thinking cap needs the model tokenizer at qwen38-tokenizer.json (usage absent; never count stream deltas)')` (the tokenizer is not tracked or present).

## Office floor limitations

These four BL-0148 step-4 properties are strict expected failures:

- Artefacts and diagonal chains.
- Plank seams near the patch and the documented 226 px dark band.
- Per-plank brightness and hue windows.
- Texture spread (luma standard deviation) and board autocorrelation.

An Office XPASS, an unexpected property failure or a checker that did not return valid results fails the gate.
