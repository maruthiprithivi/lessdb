# Lessville engine inventory: migrate-or-retire list (BL-0251)

Status as of 19 Dec 2026, checked against `lessville/godot-mainline` head `1c994ef` and `main` `ac82e80`.
This is the path-by-path table that lessdb issue 4 said would be added under `lessville/docs/` when the mainline lands.
Per-slice deletion history is in [RETIRED-IN-SLICE2.md](RETIRED-IN-SLICE2.md), [RETIRED-IN-SLICE3.md](RETIRED-IN-SLICE3.md),
[SLICE2-MIGRATION-NOTES.md](SLICE2-MIGRATION-NOTES.md) and [SLICE3-NOTES.md](SLICE3-NOTES.md).

Plan key: MIGRATE = moved into Godot; RETIRE = removed from the Lessville tree (kept in git history); KEEP = not an engine, stays.

| Path (under `lessville/`) | Plan | On `lessville/godot-mainline` (1c994ef) | On `main` (ac82e80) |
|---|---|---|---|
| `tools/serve_physical_twin.py`, `render_physical_twin.py`, `serve_reachy_daemon_visual.py`, `serve_microduck_*.py`, `serve_embodied_lab.py`, `serve_unified_embodied_world.py` (MuJoCo and browser twins, hubs) | RETIRE | absent | present |
| `tools/serve_security_lab.py` | MIGRATE into a Godot observer panel, then retire the server | absent; replaced by the Godot Security tab (slice 3), `tools/check_security_lab_render.py` is its render check | present |
| `tools/seatlib.py` | MIGRATE (checks call Godot's seat catalog) | absent | present |
| `tools/scene_lighting.py` | MIGRATE runtime parts to Godot | absent; `tools/atmosphere_measurement.py` remains as a measurement tool | present |
| `tools/check_atmosphere.py`, `check_seat_render.py`, `check_attire.py`, `attirelib.py` | MIGRATE so checks measure Godot-rendered frames | present as test tooling only; `attirelib.py` states the role-and-place rules live in `attire.gd` | present (old versions) |
| `scripts/manus/runtime-command.cjs`, `package.json`, `tools/verify.sh` | RETIRE | absent | present |
| `tools/realism_loop/` (Python orchestrator) | MIGRATE orchestration to detached jobs, keep the gate scripts | absent; gates kept under `tools/gates/` | absent (removed by PR 5) |
| `backend/agentd`, `deploy/cloudflare`, soak and chaos harnesses, offline art tools, web loader and `site/` export, paper evaluation harnesses | KEEP | present | present |
| `tools/godot_check.sh` (one headless entry point) | New in slice 1 | present | absent |

## Known gap on the published branch head

The squash import behind `1c994ef` did not carry over the deletions from the verified `godot/mainline` `9c73ccf`.
As a result `1c994ef` still contains 125 files that `9c73ccf` had retired, including `assets/game/characters/animals.png`,
`assets/game/characters/residents.png`, `assets/game/props/traffic.png`, `deploy/cloudflare/*`, `tools/build_cloudflare_linux.py`,
`tools/export_web.sh` and `vendor/lessdb/**`. On a fresh clone of `1c994ef`, `tools/godot_check.sh` exits 1
(FAIL 1 of 444: the character-system check rejects `animals.png` and `residents.png` as not 96x112 frames).
A scratch tree with those 125 files removed passes all 444 checks (6 expected failures).

Those 125 files are not deleted here, because `.github/workflows/lessville-linux.yml` on `main` still builds from
`lessville/tools/build_cloudflare_linux.py`, `lessville/deploy/cloudflare/container/` and `lessville/vendor/lessdb/`.
Whether to keep those release files (and adjust the character-system check for the three old sheets) or retire the workflow
with them is an open migrate-or-retire decision.

## Still open for this item

- `lessville/godot-mainline` is not merged into `main`; merging needs the maintainer's OK.
- The weekly evolution cycle (BL-0191) has not run on the Godot build; it waits on a frozen measurement baseline.
- The shared character design system (BL-0192) is only partly evidenced.
- Two walker assertions (single-lane visible wait, body overlap) remain expected failures pending a ruling.
