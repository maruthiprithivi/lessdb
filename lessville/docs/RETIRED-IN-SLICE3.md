# BL-0251 slice 3 retirement history

These paths are historical. Revisions are from `git log -1 --format=%h -- <path>` before removal. All 26 tracked files under `tools/realism_loop/` were removed; the 20 files in directories are counted in their directory rows.

| Deleted path | Why | Last commit | Where the capability lives now |
| --- | --- | --- | --- |
| `tools/serve_security_lab.py` | Standalone HTML observer and bundled timer replaced by separate read-only UI and staging driver | `74fad44` | Godot **Security** tab and the [private staging loop](DEV-COMMANDS.md#security-lab) |
| `tools/capture_security_learning.py` | Removed the dependency on the standalone observer feed | `74fad44` | [`tools/capture_security_state.gd`](../tools/capture_security_state.gd) reads the backend directly or projects a saved response |
| `tools/realism_loop/README.md` | Documented the removed harness and its patch protocol | `0d3fa32` | [Detached job workflow](OMP-JOBS.md) and [developer commands](DEV-COMMANDS.md) |
| `tools/realism_loop/build_spec.py` | Generated model-drafted spec and citation maps with no remaining in-tree consumer | `0d3fa32` | Explicit job acceptance criteria and checked-in Godot gate configs; no generated spec registry |
| `tools/realism_loop/config.yaml` | Mixed judge settings with model, host and run orchestration | `0d3fa32` | The render/check and sim definitions live in `tools/gates/`; no service configuration needed |
| `tools/realism_loop/core.py` | Most logic applied model patches and decided iteration outcomes | `0d3fa32` | G15 in `tools/gates/`; strict xfails and input mutation proofs in the Godot suite; stop rules in the job guide |
| `tools/realism_loop/fixtures/` (16 files) | Recorded proposals, diagnostics, mutants and a superseded walker plan used by the retired harness | `0d3fa32` | History only; real Godot artifacts and retained suite tests are the judge |
| `tools/realism_loop/jobs/` (4 files) | Superseded walker rewrite prompts and harness-specific patch constraints | `0d3fa32` | [Scoped walker regression example](omp-job-examples/walker-regression.md) and retained walker checks |
| `tools/realism_loop/loop.py` | Model orchestration, edit application, git guard, vision, and run state are no longer repository responsibilities | `0d3fa32` | Detached OMP writer/reviewer workflow; runnable gates in `tools/gates/` |
| `tools/realism_loop/test_core.py` | 109 unit tests of the retired harness, including two known failures and one known error | `0d3fa32` | Existing Godot suite, mutation checks and the fresh seat entry test; no tests of still-live Godot behavior removed |

See the [slice 3b inventory](SLICE3-NOTES.md#slice-3b--gate-extraction-and-retirement-history) for the removed fixtures, function dispositions and names of the three known failing harness tests.

## Slice 3c verification

No files or tests were deleted in 3c. The following commands count matching lines from the repository root; the first uses the slice 2 baseline, and the rest use the verified 3c tree.

```sh
git grep -nIF 'tools/seatlib.py' 6ecc729 -- asset-provenance.json | wc -l
git grep -nIF 'tools/seatlib.py' -- asset-provenance.json | wc -l
git grep -nIF 'tools/check_seat_render.py' -- asset-provenance.json | wc -l
git grep -nIF 'game-release' -- ':!*.md' ':!site/game-release.json' | wc -l
git grep -nIE 'npm run check|scripts/manus/runtime-command\.cjs|tools/verify(_clean_scaffold)?\.sh' \
  -- .manus-game-template.json .manus-starter-init.json game-verification.json game-sharing.json template.json assets.lock.json | wc -l
git grep -nIF '"command": "tools/godot_check.sh"' -- game-verification.json | wc -l
```

Counts in order: **20, 0, 20, 0, 0, 1**. The throwaway path audit found no remaining live stale references and no broken relative Markdown file links. The 284 frozen release inputs and all original manifest hashes are unchanged; five absent input paths are labelled as history. All 77 upstream blob IDs are unchanged, with 48 absence records checked against Git.

`bash -n tools/godot_check.sh` passed. The full offline gate exited 0 with `[asset-provenance] PASS: 134 live path references` and `[lessville-tests] PASS: 444 checks (6 expected failures)`. Both provenance mutations rejected a missing path in a temporary copy. The four render/input mutations (seat, attire, atmosphere and Security Lab) also passed. No skip lines.

The six strict xfails match the slice 2 roster: `walkers progress (no stall, max wait 10 s)`, `no body overlap between any two walkers`, `a3.artefacts_and_chains`, `a2.seams_and_dark_band`, `a2.brightness_windows`, and `a1.dstd_and_autocorr`. The suite is 27 checks above the slice 2 baseline due to the already-landed Security Lab work; 3c does not change the Godot suite.
