# Lessville engine inventory: migrate-or-retire list (BL-0251)

Status as of 26 Dec 2026, checked against `lessville/godot-mainline` (based on `1c994ef`, merged with `main` `10e05b0`).
This is the path-by-path table that lessdb issue 4 said would be added under `lessville/docs/` when the mainline lands.
Per-slice deletion history is in [RETIRED-IN-SLICE2.md](RETIRED-IN-SLICE2.md), [RETIRED-IN-SLICE3.md](RETIRED-IN-SLICE3.md),
[SLICE2-MIGRATION-NOTES.md](SLICE2-MIGRATION-NOTES.md) and [SLICE3-NOTES.md](SLICE3-NOTES.md).

Plan key: MIGRATE = moved into Godot; RETIRE = removed from the Lessville tree (kept in git history); KEEP = not an engine, stays.

| Path (under `lessville/`) | Plan | On `lessville/godot-mainline` | On `main` (`10e05b0`) |
|---|---|---|---|
| `tools/serve_physical_twin.py`, `render_physical_twin.py`, `serve_reachy_daemon_visual.py`, `serve_microduck_*.py`, `serve_embodied_lab.py`, `serve_unified_embodied_world.py` (MuJoCo and browser twins, hubs) | RETIRE | absent | present |
| `tools/serve_security_lab.py` | MIGRATE into a Godot observer panel, then retire the server | absent; replaced by the Godot Security tab (slice 3), `tools/check_security_lab_render.py` is its render check | present |
| `tools/seatlib.py` | MIGRATE (checks call Godot's seat catalog) | absent | present |
| `tools/scene_lighting.py` | MIGRATE runtime parts to Godot | absent; `tools/atmosphere_measurement.py` remains as a measurement tool | present |
| `tools/check_atmosphere.py`, `check_seat_render.py`, `check_attire.py`, `attirelib.py` | MIGRATE so checks measure Godot-rendered frames | present as test tooling only; `attirelib.py` states the role-and-place rules live in `attire.gd` | present (old versions) |
| `scripts/manus/runtime-command.cjs`, `package.json`, `tools/verify.sh` | RETIRE | absent | present |
| `tools/realism_loop/` (Python orchestrator) | MIGRATE orchestration to detached jobs, keep the gate scripts | absent; gates kept under `tools/gates/` | absent (removed by PR 5) |
| `backend/agentd`, `deploy/cloudflare`, `vendor/lessdb`, `tools/build_cloudflare_linux.py`, soak and chaos harnesses, offline art tools, web loader and `site/` export, paper evaluation harnesses | KEEP | present (Cloudflare release inputs aligned with `main`) | present |
| `tools/godot_check.sh` (one headless entry point) | New in slice 1 | present | absent |

## Resolution of the 125 pre-mainline files (26 Dec 2026)

The initial squash import behind `1c994ef` carried 125 pre-mainline files that `9c73ccf` had retired.
Per maintainer approval (26 Dec 2026), those 125 files were resolved as follows:

- **Kept (79 Cloudflare release inputs actively required by `.github/workflows/lessville-linux.yml`):**
  - `tools/build_cloudflare_linux.py` (1 file)
  - `vendor/.gdignore` (1 file, prevents Godot from importing vendored Rust sources)
  - `vendor/lessdb/**` (76 files, matching `vendor/lessdb/PROVENANCE.json`)
  - `backend/agentd/src/sim/daily_life.rs` (1 file, required by `backend/agentd/src/sim.rs`)
  - `backend/agentd/{Cargo.toml,Cargo.lock,src/{context,main,scenarios,sim}.rs}` and `deploy/cloudflare/{container/Dockerfile,container/release-marker.txt,package.json,package-lock.json,src/index.ts,wrangler.jsonc}` were also aligned with `main` so `lessville-linux.yml` stays unbroken.
- **Retired (46 old non-Godot / pre-mainline files):**
  - 8 EGM/AGENTS notes (`AGENTS.md`, `EGM.md`, `backend/EGM.md`, `backend/agentd/EGM.md`, `backend/agentd/src/EGM.md`, `backend/agentd/src/sim/EGM.md`, `scripts/EGM.md`, `scripts/lessville/EGM.md`)
  - 6 old sprite sheets and `.import` files (`assets/game/characters/{animals,residents}.png{,.import}`, `assets/game/props/traffic.png{,.import}`)
  - 2 non-release Cloudflare files (`deploy/cloudflare/README.md`, `deploy/cloudflare/test/town-api.test.mjs`)
  - 9 pre-mainline docs (`docs/FOUNDATIONS-HANDOFF.md`, `docs/LOCAL-WORLD.md`, `docs/REALISM-IMPLEMENTATION-REGISTER.md`, `docs/RELEASE-QUALIFICATION.md`, `docs/SMALL-WORLD-PLAN.md`, `docs/TOWN-ART.md`, `docs/WORLD-SCALE.md`, `docs/egm/2026-11-17_DRIFT_REPORT.md`, `docs/egm/LEARNING-LOG.md`)
  - 8 old GDScripts + `.uid` files (`scripts/lessville/{road_traffic,town_animals,town_art,world_scale}.gd{,.uid}`)
  - 4 old test scripts + `.uid` files (`test/{walker_clearance,weather_consistency}.gd{,.uid}`)
  - 9 old tools (`tools/{check_street,record_day,render_scale}.gd{,.uid}`, `tools/export_web.sh`, `tools/prepare_cloudflare_web.py`, `tools/run_local.sh`)

## Still open for this item

- `lessville/godot-mainline` PR to `main` awaits explicit maintainer merge approval.
- The weekly evolution cycle (BL-0191) has not run on the Godot build; it waits on a frozen measurement baseline.
- The shared character design system (BL-0192) is only partly evidenced.
- Two walker assertions (single-lane visible wait, body overlap) remain expected failures pending a ruling.
