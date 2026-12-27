# BL-0251 slice 2b: render checks

Godot owns the game rules. The gate measures fresh captures; the Python code does not predict the scene.

| Area and source | Game logic | Image measurement or offline art |
| --- | --- | --- |
| Seating: `seat_catalog.gd`, `interior_view.gd`, `town_view.gd` | Hip/feet anchors, scale, sprite rect, station placement, frame selection and draw order | Furniture surface and facing checks, visible body-band counts and foreground occlusion; extraction and annotation of furniture masks |
| Attire: `attire.gd`, `render_attire.gd`, `config/attire.json` | Clock, shift, terrace and travel rules; case inputs and frame selection | Layer/color detectors and palette helpers |
| Atmosphere: `world_atmosphere.gd`, `town_view.gd`, `config/scene_lamps.json` | Clock, wind, ambient grade, lamp and window drawing | Sky/wind bands, glass containment, lamp halos and daylight bulb state; independent art-derived masks and lamp positions |

## What changed

- **Seats:** `export_seat_geometry.gd` writes `seat-geometry.json` from `SeatCatalog`: hip, feet, scale, rect and furniture evidence. `render_seats.gd` resolves each fixture through the real Town or Interior placement API and captures the actual scene crop and a same-position sprite-only reference. The checker still tests surface contact, torso and leg visibility, overlay presence/size and occlusion, and facing independently derived from the furniture. `seat_data.py` replaces `seatlib.py` with data and surface-mask helpers only.
- **Attire:** `render_attire.gd` exports the layers and resolved frame from the actual character draw. `check_attire.py` compares the pinned case expectations and exported layers with the unchanged detectors on a native-size Godot pass of that texture, before scene grading. `attirelib.py` retains detectors and palette helpers, not rules. The scene and review crops are still produced.
- **Atmosphere:** `scene_lighting.py` was split into `tools/art/derive_scene_lamps.py` (offline art derivation) and `tools/atmosphere_measurement.py` (pixel measurements). The game reads lamp locations from `config/scene_lamps.json`; it never runs the derivation. The checker independently derives the glass mask and lamp positions from `town.png`. It compares the night capture against `town-2200-ref.png`, rendered in Godot with the same clock, grade, sky and weather but no lamp or window emission. `night_darkness` remains in the unchanged gate JSON; it is no longer an input to a Python grade.
- **Other geometry consumers:** the Lin rendered hair check samples the actual draw rect and Godot sprite alpha. The terrace foreground/glass mask check reads Godot-exported placement instead of reproducing the town scale and hip offset.

The migration removes 328 nonblank Python lines of rule, placement and compositor code, counted at `9324d04` (excluding comments, docstrings, deleted fixtures and moved art or measurement code).

## What stayed or was retired

- Python still reads Godot metadata and measures PNG pixels. Furniture mask annotation, overlay extraction, sprite palette tools and lamp/glass derivation are offline art tooling; they are not game runtime code. No art assets or gate thresholds were changed.
- The seat gallery now indexes Godot crops. Its old scheduled composites and before/after panels were retired, not reproduced in Python.
- Removed one suite assertion: `attire pixel check --apply-model exits 0`, which was testing the retired Python fallback. The pinned layer assertions and Godot-rendered pixel check remain.
- At the end of slice 2, the backend, walker and protected realism-loop tools were outside the migration. The old seat entry did not run the exporter; slice 3b replaced it with [the shared Godot capture and check entry](DEV-COMMANDS.md#review-captures-and-crossing-sims).
- `.manus-*.json`, `site/game-release.json`, and `template-provenance.json`: release metadata, left for slice 3.

## Mutation proofs

The gate renders fresh scratch artifacts and uses three independent passing cases to check for rejection of temporary mutations:

| File in the temporary input | Mutation | Required rejection |
| --- | --- | --- |
| `seat-geometry.json` | Move `office.desk.center` hip down 24 px | Hip outside the furniture surface |
| `outfit-state.json` | Flip `maya-cafe-1230`'s exported apron layer | Godot-reported layer disagrees with the pinned case |
| `town-2200.png` | Replace it with `town-2200-ref.png` | Lamps are not lit after dark |

Each case requires exit 1 and its own diagnostic. A checker that returns 0 unconditionally fails its mutation case.

## Verification

The full gate finished in 3m58s: `[lessville-tests] PASS: 417 checks (6 expected failures)`. The count was 413 at `9324d04`: the two conditional render checks are now mandatory, the old `--apply-model` check is gone, and three mutation cases pass. The four named Office xfails and two named walker xfails are unchanged and strict. No seat, attire or atmosphere checks were skipped.

The scoped seat run passed all 36 seat crops and four terrace layer checks. All three mutation helpers also failed as intended when given an always-successful checker in scratch, without changing the actual checkers.
