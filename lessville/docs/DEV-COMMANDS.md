# Lessville developer commands

Run from the repository root unless noted. The Lessville commands do not use the retired Manus Node runtime. Cloudflare deployment tooling under `deploy/cloudflare/` is separate.

## Verify and export Godot

```sh
tools/godot_check.sh
mkdir -p dist
"${GODOT:-godot}" --headless --path . --export-release Web dist/index.html
```

The offline gate verifies live asset-provenance paths, clean-imports assets and verifies PNG source hashes, parses scripts, exports seat geometry, and renders fresh seat, attire, atmosphere and Security Lab captures. Set `GODOT` for Godot 4.7.2 and `LESSVILLE_PYTHON` for Python with Pillow, NumPy and SciPy. Visual checks use `xvfb-run` and Godot's OpenGL renderer. The suite reads `seats/`, `attire/`, `atmosphere/` and `security/` below `LESSVILLE_CHECK_ARTIFACTS` (default `.godot` when invoked directly). The gate sets this to a fresh scratch directory; missing required captures fail, and review frames under `out/` are not substituted. Web export requires the matching Godot export template.

The provenance check covers `usedBy` and `inputs[].path`, not historical `generator` fields. `tools/gates/asset-provenance-history.json` maps exceptional historical paths to their reasons; keep it empty unless an entry must remain in a checked field as history.

### Review captures and crossing sims

```sh
tools/gates/render-checks.sh         # all review renders and their checks
tools/gates/render-checks.sh seats   # export geometry, render seat crops, check
tools/gates/test-seat-entry.sh       # the seat entry must reject missing crops
tools/gates/crossings.sh            # seeds 1–3, 10,800 s + 240 s settle each
```

Review and crossing runs write a new run directory under `LESSVILLE_OUT` or `out/`, with per-stage logs. The review run captures seats, atmosphere (six sweep times plus the usual frames), attire, terrace, Office, step-2 motion and crossings. Atmosphere measurements use a separate resident-free lighting capture, as in the main gate. The terrace layer checker uses the seat geometry rather than the terrace review images. Crossing logs include the raw walker, trail-wait and lock metrics; `walker-metrics.json` records per-seed verdicts. The crossing gate's 10 s wait bound is a hard limit; the default gate's strict walker xfails do not exempt it. Run the longer crossing gate separately; do not run commands that import into the same Godot cache simultaneously.

The default gate reuses the seat, attire and lighting capture steps and renders the Security Lab from a fixture. To prepare just these inputs for a direct suite run, use a fresh scratch path:

```sh
export LESSVILLE_CHECK_ARTIFACTS="$(mktemp -d)"
LESSVILLE_OUT="$LESSVILLE_CHECK_ARTIFACTS" tools/gates/render-checks.sh suite-captures

"${LESSVILLE_PYTHON:-python3}" tools/check_seat_render.py --dir "$LESSVILLE_CHECK_ARTIFACTS/seats"
"${LESSVILLE_PYTHON:-python3}" tools/check_attire.py --dir "$LESSVILLE_CHECK_ARTIFACTS/attire"
"${LESSVILLE_PYTHON:-python3}" tools/check_atmosphere.py --dir "$LESSVILLE_CHECK_ARTIFACTS/atmosphere"
"${LESSVILLE_PYTHON:-python3}" tools/check_security_lab_render.py --dir "$LESSVILLE_CHECK_ARTIFACTS/security"
```

Reproduce the mutation proofs without re-rendering. Each edits a temporary copy and requires the checker to reject it:

```sh
"${LESSVILLE_PYTHON:-python3}" tools/mutation_check.py seat \
  --dir "$LESSVILLE_CHECK_ARTIFACTS/seats" --checker tools/check_seat_render.py
"${LESSVILLE_PYTHON:-python3}" tools/mutation_check.py attire \
  --dir "$LESSVILLE_CHECK_ARTIFACTS/attire" --checker tools/check_attire.py
"${LESSVILLE_PYTHON:-python3}" tools/mutation_check.py atmosphere \
  --dir "$LESSVILLE_CHECK_ARTIFACTS/atmosphere" --checker tools/check_atmosphere.py
```

The suite also replaces the Security Lab PNG with a same-size blank image in scratch and requires the pixel checker to reject it.

Run the suite against the same captures:

```sh
LESSVILLE_CHECK_OFFLINE=1 "${GODOT:-godot}" --headless --path . res://test/test_suite.tscn
```

To open the local client, run `"${GODOT:-godot}" --path .`. If the client needs live data, run a private backend on port 8790 with the binary described below, not against the public write paths.

## Backend regressions

```sh
tools/run_agent_scenarios.sh
tools/run_agent_scenarios.sh sc03_temporal_expiry
tools/run_agent_scenarios.sh sc04_zero_day_payload

${LESSVILLE_PYTHON:-python3} tools/run_traffic_chaos.py \
  --binary "${LESSVILLE_BINARY:-../lessdb-wal/target-agentd/debug/lessville-agentd}"
${LESSVILLE_PYTHON:-python3} tools/run_world_stability.py
```

The scenario entry point invokes Cargo offline. The traffic and stability harnesses run a locally built `lessville-agentd`; set `LESSVILLE_BINARY` to the executable if it is not at the harness's default location.

## Physical envelope adapter

```sh
${LESSVILLE_PYTHON:-python3} -m unittest discover -s tools -p test_physical_ai_adapter.py
```

## Security Lab

With a private local backend listening on port 8812, open the Godot client, enter the town and select **Security** (or press **5**). The tab only reads backend state and persisted table counts.

```sh
LESSVILLE_API="${LESSVILLE_API:-http://127.0.0.1:8812}" "${GODOT:-godot}" --path .
```

The backend's town timer does not advance the security world. In a separate terminal, run this staging driver **only against the private local simulation** (stop it with Ctrl+C):

```sh
LESSVILLE_API="${LESSVILLE_API:-http://127.0.0.1:8812}"
while curl --fail --silent --show-error --max-time 10 -X POST "${LESSVILLE_API%/}/api/security/step" >/dev/null; do
  sleep 3
done
```

See the [Security Lab guide](SECURITY-TRUST-SIMULATION.md#run-locally) for private backend setup and headless capture with `tools/capture_security_state.gd`.
