# BL-0251 slice 2 retirement

Each revision below is the result of `git log -1 --format=%h -- <path>` before removal. The experiments remain in Git history, not in the Godot project. No tests were deleted. No separately tracked HTML, JavaScript, vendor assets, fixtures or configuration were exclusive to the retired twins; their browser pages were embedded or generated, and the simulator models were external.

| Deleted path | Why | Last commit | Where the capability lives now |
| --- | --- | --- | --- |
| `tools/serve_physical_twin.py` | MuJoCo browser twin duplicated the rendering stack | `74fad44` | No in-tree twin; a future Godot scene could consume the retained envelope |
| `tools/render_physical_twin.py` | Generated a browser-only replay view | `74fad44` | No in-tree replay viewer; envelope format remains |
| `tools/serve_reachy_daemon_visual.py` | Separate Reachy daemon visual server | `74fad44` | External simulator research, not a Lessville runtime |
| `tools/serve_microduck_robotd_scene.py` | Separate robotd camera proxy | `74fad44` | External simulator research |
| `tools/serve_microduck_robotd_visual.py` | Separate robotd operator view | `74fad44` | External simulator research |
| `tools/serve_microduck_swarm.py` | Separate MuJoCo swarm renderer | `74fad44` | External simulator research; no in-tree swarm view |
| `tools/serve_embodied_lab.py` | Browser hub for retired visual services | `74fad44` | No in-tree hub; the Godot Security tab is separate |
| `tools/serve_unified_embodied_world.py` | Browser orchestrator for retired visual services | `74fad44` | No in-tree physical world; Lessville itself uses Godot |
| `tools/capture_microduck_robotd.py` | Capture driver for the retired robotd experiment | `74fad44` | External simulator research |
| `tools/run_reachy_mini_experiment.py` | Driver for the retired Reachy experiment | `74fad44` | The simulator-neutral adapter still converts event files |
| `tools/run_embodied_injection_test.py` | Driver required the retired simulator services | `74fad44` | No embodied harness; the Godot Security tab and adapter test remain separate |
| `docs/EMBODIED-LAB-QUICKSTART.md` | Instructions for the retired lab hub | `74fad44` | History; the Godot Security tab has its [own guide](SECURITY-TRUST-SIMULATION.md) |
| `docs/MICRODUCK-ROBOTD-LESSDB-EXPERIMENT.md` | Instructions for retired robotd views and captures | `74fad44` | History |
| `docs/MICRODUCK-SWARM-LESSDB-EXPERIMENT.md` | Instructions for the retired swarm | `74fad44` | History |
| `docs/REACHY-MINI-LESSDB-EXPERIMENT.md` | Instructions for the retired Reachy experiment | `74fad44` | History; see the [adapter guide](PHYSICAL-AI-SIMULATOR-ADAPTERS.md) for envelope conversion |
| `docs/UNIFIED-PHYSICAL-WORLD.md` | Instructions for the retired orchestrator | `74fad44` | History |
| `scripts/manus/runtime-command.cjs` | Node template dispatcher, not a Godot resource | `74fad44` | Godot CLI and `tools/godot_check.sh` |
| `package.json` | Root Node command manifest | `74fad44` | [Developer commands](DEV-COMMANDS.md); Cloudflare manifest stays separate |
| `tools/verify.sh` | Wrapper for the Manus Node verifier and exporter | `74fad44` | `tools/godot_check.sh` and the Godot Web preset |
| `tools/verify_clean_scaffold.sh` | Clean-copy check for the retired template verifier | `74fad44` | `tools/godot_check.sh` cleans imported textures and reimports |

## Reference proof

Historical audit at the end of slice 2; the paths below refer to that revision.

Run from the root with Bash. `b` is a temporary scratch directory. The lists cover 20 retired basenames and all 23 root script names. The commands below count matching lines, not occurrences. Short bare names such as `build`, `check` and `export` also match ordinary text; their command forms are checked separately, as are bare names with colons.

```bash
b=$(mktemp -d)
awk -F '\x60' '/^\| \x60/ { n=split($2,p,"/"); print p[n] }' \
  docs/RETIRED-IN-SLICE2.md > "$b/names"
git show 9324d04:package.json | jq -r '.scripts | keys[]' > "$b/npm"
awk '{print "(^|[^[:alnum:]_:-])" $0 "([^[:alnum:]_:-]|$)"}' "$b/npm" > "$b/npm-all"
awk 'index($0, ":") {print "(^|[^[:alnum:]_:-])" $0 "([^[:alnum:]_:-]|$)"}' "$b/npm" > "$b/npm-unique"
printf '(^|[^[:alnum:]_])(npm|pnpm|yarn|bun)[[:space:]]+(run(-script)?[[:space:]]+)?(%s)([^[:alnum:]_:-]|$)\n' \
  "$(paste -sd'|' "$b/npm")" > "$b/npm-command"
gate=(tools/godot_check.sh test ':(glob)tools/*.gd' tools/realism_loop scripts autoload project.godot export_presets.cfg .github)

git grep -nIF -f "$b/names" -- "${gate[@]}" | wc -l
git grep -nIE -f "$b/npm-command" -- "${gate[@]}" | wc -l
git grep -nIE -f "$b/npm-unique" -- "${gate[@]}" | wc -l
git grep -nIE -f "$b/npm-all" -- "${gate[@]}" | wc -l
git grep -nIF -f "$b/names" -- README.md docs ':!docs/RETIRED-IN-SLICE2.md' | wc -l
git grep -nIE -f "$b/npm-command" -- ':!docs/RETIRED-IN-SLICE2.md' | wc -l
git grep -nIE -f "$b/npm-unique" -- ':!docs/RETIRED-IN-SLICE2.md' | wc -l
git grep -nIF -f "$b/names" -- ':!docs/RETIRED-IN-SLICE2.md' \
  ':!site/game-release.json' ':!template-provenance.json' ':!deploy/cloudflare' | wc -l
git grep -nIF -f "$b/names" -- site/game-release.json template-provenance.json '.manus-*.json' | wc -l
```

Counts, in command order: **0, 0, 0, 128, 0, 0, 0, 0, 8**. There were no retired calls to repoint in the gate or tests, and no retired export entries. The developed Godot gate now prepares the review-frame inputs for the existing atmosphere and attire checks; the seat checks and strict xfail predicates are unchanged.

## Release metadata, left for slice 3

- `site/game-release.json`: frozen release inputs. Four matches refer to retired paths; the fifth is the still-live Cloudflare `package.json` basename. Editing the input list alone would misstate the historical release.
- `template-provenance.json`: three matches in upstream template provenance. This records the source scaffold, not the current Lessville file inventory.
- `.manus-*.json`: unchanged release metadata, with no retired-path matches. At the end of slice 2, the Godot Manus scripts and autoloads, LessDB envelope adapter and test, backend scenario tools, realism loop, and Security Lab observer and capture tool were still present. See [slice 3 retirement history](RETIRED-IN-SLICE3.md) for subsequent removals and the Godot replacements.
