# BL-0251 slice 3a — Security Lab migration

## Legacy observer inventory

- Header: Security Lab title, “four kinds of not-knowing” subtitle, security/verification/trust label, deterministic research and LessDB provenance introduction, connection/scenario status (`CONNECTING`, `SCENARIO RUNNING`, `RETRYING`).
- Knowledge quadrant: Known known, Known unknown, Unknown known, Unknown unknown; one description per card and a highlight for the current quadrant.
- Actor network: display name, trust score, persona, capabilities, visibility.
- Recent evidence and decisions: newest nine events first, with a waiting message before the first step. Each entry shows kind, actor, detail, quadrant, evidence references, verdict, and assessment schema (legacy fallback), policy version, and risk factors. Verdict colors distinguish danger, blocked, and held/other.
- Current threat path: tick, active quadrant, and latest verdict, plus the compound-risk boundary: private data, untrusted content, and an outbound path must be evaluated together.
- Guardrails: named controls and ON/OFF state.
- LessDB record: persisted `lv_events`, `lv_decisions`, and `lv_kv` row counts; backend boundary; disclaimer that application-owned rows are not native row ACL, a complete policy engine, formal verification, or certification.
- Footer: observer-only staging; the private scenario driver is separate, with no mutation controls in the observer.
- The backend also returns open questions and policy proposals. The legacy HTML did not display either; the capture report counted questions and proposals and included the latest proposal's ID, version, state, approval requirement, and auto-apply flag. The Godot panel displays both sections, including proposal text and evidence.

## Observer, staging driver and capture

The Security tab polls `/api/security/state` and `/api/tables` only while open. It reports unreachable or offline backends explicitly and does not substitute data. The backend does not advance the security world on its own: its runtime call to `security.step()` is in the private POST handler, and the ordinary town loop is separate. The [staging shell loop](DEV-COMMANDS.md#security-lab) replaces the old server timer and remains outside the client.

The headless Godot capture reads the backend or a saved state response; it preserves the learning projection, report keys and boundary text. Neither retired Python tool had a dedicated test file; no tests were deleted in slice 3a. See [retirement history](RETIRED-IN-SLICE3.md) for both removals.

The full offline Godot gate passed: `444 checks (6 expected failures)`, up from 417 with the same six strict xfails. The Security Lab PNG passed all nine region checks, and the same-size blank image was rejected. Headless file capture matched the legacy schema, boundary and sample projection; malformed input and offline URL capture failed without writing a report. No live backend, staging driver or deployed Web export was exercised.


## Slice 3b — gate extraction and retirement history

The earlier slice 3a inventory-only commit did not change the Godot baseline: 417 checks and six strict xfails. Slice 3b left the suite, walker sim, seeds, art and threshold files unchanged.

### File inventory of the retired `tools/realism_loop/` tree

| Historical path under the retired directory | Class | Disposition |
| --- | --- | --- |
| `README.md` | ORCHESTRATION | Stop, repair and review rules moved to [OMP-JOBS.md](OMP-JOBS.md); service and patch-protocol instructions retired. |
| `config.yaml` | GATE / ORCHESTRATION | `renders`, `checks`, clock sweep and `sim` pinned in script; parse judgements use the Godot gate. Endpoints, targets, limits, aliases, gallery packaging and model settings retired. |
| `loop.py` | GATE / ORCHESTRATION | Standalone gates and manual OMP job workflow; see function inventory. |
| `core.py` | GATE / ORCHESTRATION | G15 and error detection kept; remaining logic mapped below. |
| `build_spec.py` | ORCHESTRATION / DEAD | Generated and scored draft spec attributes solely for the old loop; no tracked consumer remains. |
| `test_core.py` | GATE / ORCHESTRATION | All 109 harness tests retired with the harness. Current Godot assertions and the input mutation proofs are unchanged; the fresh seat entry has its own integration regression. |
| `jobs/job1-2b-walker-crossings.yaml` | DEAD | Superseded as an implementation brief; the mainline has the walker changes and retains their gates. |
| `jobs/job1a-arc-follower.yaml` | ORCHESTRATION | Old edit protocol retired; keep the useful arc-length behavior cases in the [regression example](omp-job-examples/walker-regression.md). |
| `jobs/job1b-follow-gap.yaml` | ORCHESTRATION | Old patch context retired; preserve speed-only gap review in the same example. |
| `jobs/job1c-zebra-reservation.yaml` | ORCHESTRATION | Old rewrite proposal and pre-mainline baseline retired; keep the dense/three-seed review scope in the example. |
| `fixtures/PLAN-step2b-redesign.md` | DEAD | Old rewrite brief superseded by mainline and the merge history. |
| `fixtures/g5-probe-1525-mangled-searches.json` | ORCHESTRATION | Removed quote-tolerant patch-applier regression fixture. |
| `fixtures/run-20261116-1409-iter01.json` | ORCHESTRATION | Removed recorded proposal parser fixture. |
| `fixtures/run-20261116-1409-iter02.json` | ORCHESTRATION | Removed recorded proposal parser fixture. |
| `fixtures/run-20261116-1525-baseline-import-tail.log` | GATE | Removed frozen harness-log fixture; the shared gate inspects real import diagnostics. |
| `fixtures/run-20261116-1525-iter01-import.log` | GATE | Removed frozen error fixture; exit-zero Godot errors still fail the shared gate. |
| `fixtures/run-20261116-1525-iter01.json` | ORCHESTRATION | Removed recorded proposal parser fixture. |
| `fixtures/run-20261116-1653-iter01-proposal.json` | ORCHESTRATION | Removed recorded function-proposal fixture. |
| `fixtures/run-20261116-1653-iter02-proposal.json` | ORCHESTRATION | Removed recorded function-proposal fixture. |
| `fixtures/run-20261116-2022-iter01-proposal-degenerate.txt` | ORCHESTRATION | Removed model repetition fixture. |
| `fixtures/run-20261116-2054-first-update_walkers.gd`, `fixtures/run-20261116-2054-first-update_walkers.gd.uid` | ORCHESTRATION | Removed bad proposal and its resource ID; neither was runtime code. |
| `fixtures/run-20261116-2054-repaired-update_walkers.gd`, `fixtures/run-20261116-2054-repaired-update_walkers.gd.uid` | ORCHESTRATION | Removed repair proposal and its resource ID. |
| `fixtures/run-20261117-1939-hang.town_view.gd`, `fixtures/run-20261117-1939-hang.town_view.gd.uid` | ORCHESTRATION | Removed obsolete behavior pre-gate mutant and resource ID. The real bounded walker behavior check is retained. |

`fixtures/qwen38-tokenizer.json` was an untracked dependency that is no longer needed; its ignore entry was removed. No retained test consumes an old fixture. The three known failures that leave with the harness are `test_wrong_corner_carry_fails_with_tick`, `test_recorded_mangled_searches_locate_in_town_view`, and `test_thinking_within_budget_single_call`. See [the historical results](MAINLINE-MERGE-NOTES.md#local-check-and-remaining-scope). No Godot tests were deleted.

### Significant functions in the retired source

| Historical owner | Functions or methods | Class | Disposition |
| --- | --- | --- | --- |
| `loop.py` | `Evaluator.g15`, `Evaluator._godot`, `sh` | GATE | Shared clean reimport, Godot invocation, diagnostics and source hash verification; shell and process runner deadlines replace the old execution wrapper. |
| `loop.py` | `Evaluator.check_only`, `Loop.parse_gate` | GATE | `godot_check.sh` does `--check-only` on every runtime script and exercises dependent scripts in the suite. No per-proposal parse wrapper. |
| `loop.py` | `Evaluator.behaviour_check`, `Loop.behaviour_gate` | GATE | Keep `tools/advance_walker_check.gd` and document the bounded command in the example; retire the patch-loop adapter. |
| `loop.py` | `Evaluator.renders` (including `one`), `Evaluator.checks`, `Evaluator.suite` | GATE | `render-checks.sh` owns the explicit commands; the existing Godot suite owns mainline assertions. Seat geometry and crops are produced before the standalone seat checker. |
| `loop.py` | `Evaluator.sims` (including `one`) | GATE | `crossings.sh` preserves all three seeds, sim/settle inputs, limits, and metrics. |
| `loop.py` | `Evaluator.times_all_pass`, `Evaluator._generated`, `Loop.spec`, `Loop.cov`, `Loop.known_checks`, `Loop.write_coverage` | DEAD | No registered generated checks or tracked consumer of the coverage spec. The review runner still captures all six sweep times and requires their PNGs; existing atmosphere JSON defines the measured times. |
| `loop.py` | `Evaluator.gallery`, `_crop_b64`, `vision` | ORCHESTRATION | Renderer-produced crops and crossing motion frames stay; model calls and extra gallery packaging go. Independent visual review lives in the job checklist. |
| `loop.py` | `Evaluator.__init__`, `Evaluator.evaluate`, `Loop.eval_full`, `Loop.eval_quick` | ORCHESTRATION | No evaluation object or results registry; invoke the named gates directly. |
| `loop.py` | `now`, `load_cfg`, `Limits.__init__`, `primary_mem_pct`, `host_load_pct`, `waiting`, `gate`, `secondary_blackout` | ORCHESTRATION | Retire endpoint limit, host probe and config machinery; template uses a bounded local invocation. |
| `loop.py` | `post_json`, `post_stream`, `_reasoning_tokens_from_usage`, `tokenizer_path`, `preflight_tokenizer`, `load_reasoning_tokenizer`, `count_reasoning_tokens`, `_streamed`, `llm` | ORCHESTRATION | Retire local model transport, streaming and token accounting; configured OMP routes are external to the gates. |
| `loop.py` | `prompt_cases`, `save_raw`, `read_context`, `Loop._job`, `build_fix_prompt`, `build_plan_prompt`, `_plan_code_split`, `_fix_llm_kwargs`, `propose_fix`, `_editable`, `_response_format`, `repair_fix`, `offending_code`, `_apply_proposal`, `dry_propose` | ORCHESTRATION | Writer scope and exact feedback in the job prompt and at most one retry. No generated patch parsing/application, plan/code calls or raw reasoning archive. |
| `loop.py` | `Loop.__init__`, `log`, `state`, `stopped`, `lesson`, `setup_worktree`, `record`, `iteration`, `run`, `summarize`, `main` | ORCHESTRATION | Worktree, progress, stop/park, local commits and review are coordinator-owned; no automatic git writes or polling loop. |
| `loop.py` | `Loop.generate_check` | ORCHESTRATION | Retire model-generated check registration; authors add ordinary assertions and demonstrate them on intentional scratch mutations. |
| `core.py` | `passing`, `failing`, `regressions`, `fail_before_gate`, `new_check_gate`, `score` | GATE | No remaining callers of the harness verdict schema. Do not copy it. Existing `tools/mutation_check.py` and the three Godot suite mutation proofs require a checker to reject a known bad input with the expected diagnostic. Jobs require before/after evidence and no regressions. |
| `core.py` | `coverage` | DEAD | No in-tree consumer after removal of the loop/spec builder. |
| `core.py` | `StopCfg`, `decide_stop`, `pick_target` | ORCHESTRATION | Stop and park rules documented; picking jobs is not automated. |
| `core.py` | `parse_edits`, `edit_schema`, `parse_proposal`, `edit_size_problem`, `gd_excerpt`, `clean_code`, `func_span`, `locate`, `_locate`, `func_decl_span`, `func_at_line`, `parse_error_locs`, `func_schema`, `parse_func_proposal`, `parse_func_blocks` | ORCHESTRATION | Retire model response schema, patch matching, prompt excerpts and repair-message adapters. |
| `core.py` | `RepeatDetector` (`__init__`, `feed`, `_periodic`), `_sig_params`, `_scope_scan`, `scope_redeclarations`, `declared_names`, `_comment_line`, `code_chars`, `strip_comment_runs`, `whole_function_problem` | ORCHESTRATION | Retire model-output guards; Godot still parses the real code. |
| `core.py` | `_stage_functions`, `check_functions`, `apply_functions`, `check_edits`, `apply_edits`, `GitGuard` (`__init__`, `git`, `branch`, `assert_loop_branch`, `head`, `revert_to`, `author_args`, `commit`) | ORCHESTRATION | Retire patch application and automated branch/reset/commit operations. |
| `core.py` | `import_errors`, `verify_import_md5` | GATE | Shared Godot diagnostic handling and `verify-import-md5.py`. |
| `core.py` | `parse_suite`, `slug` | DEAD | No results registry remains. The default gate checks the real suite's exit and summary and prints strict xfail evidence. |
| `build_spec.py` | `load_draft`, `parse_citations`, `catalog`, `main` | DEAD | Retire spec assembly, validation and coverage reporting; no tracked consumer remains. |
| `build_spec.py` | `_chat`, `llm_map` (including `one`) | ORCHESTRATION | Retire model-assisted citation/check mapping, not a build judge. |
| `test_core.py` | `Gates`, `RevertOnRegression`, `ImportGate`, `ParsePreGate`, `BehaviourGate` | GATE | Harness verdict and process-adapter fixtures retired; the Godot gate, reusable import checks and real simulation assertions remain. |
| `test_core.py` | `StopRules`, `Edits`, `GitSafety`, `Limits`, `ProposalParsing`, `FixRequestShape`, `TruncatedProposalInLoop`, `EditSize`, `PromptTrim`, `SearchLocate`, `WholeFunction`, `RepairPass`, `CodeBlocks`, `RepetitionAbort`, `ScopeNames`, `RepairScope`, `EndpointLimits`, `ThinkingBudget`, `CommentCap`, `GodotApiFactsAndPlanCodeSplit`, `TokenizerPreflightAndGallery`, `Job1cBehaviourCases` | ORCHESTRATION | Tests of the removed model/patch workflow and format/config wiring; no retained harness to test. |

Some optional process guidance files were not readable on the build host; the gate and the checks above were unaffected.

The standalone terrace scene exposed a pre-existing exit-zero `Invalid polygon data` error: the pale flag inset could cross the pole as the rendered cloth folded. The inset now stays on the cloth's side, and edge-on cloth has no fill. This changes neither assets nor simulation; the runner still treats Godot errors as failures.

The OMP template's detach, single repair and approval/rejection flow was exercised with controlled local commands. Live model invocations were not run in this no-network slice.

The standalone review runner passed on fresh scratch. The seat test passed both sides of its assertion: fresh geometry plus crops passed, and the same entry with the crop renderer removed failed for missing captures. G15 verified 215 PNG source hashes and rejected absent or stale evidence in scratch. The crossing judge was exercised at the original bounds and against real metrics from a short sim; the optional three-seed, three-hour run was not part of this verification.

The full Godot gate exited 0: `[lessville-tests] PASS: 417 checks (6 expected failures)`. The strict xfails were the same two walker cases (`walkers progress (no stall, max wait 10 s)` and `no body overlap between any two walkers`) and four Office properties (`a3.artefacts_and_chains`, `a2.seams_and_dark_band`, `a2.brightness_windows`, `a1.dstd_and_autocorr`). All three render mutation proofs ran and passed. No check reported a skip.

## Slice 3c — release and provenance metadata

| File | Change and reason |
| --- | --- |
| `asset-provenance.json` | Updated 20 seated/typing sprite `usedBy` entries to `tools/check_seat_render.py`, which opens the drawn sprite PNG for its palette. Both Godot views already appear in the lists and load the frames. `tools/seat_data.py` and `scripts/lessville/seat_catalog.gd` read catalog data, not these PNGs. Inputs, generator history, hashes, ordering and other asset fields are unchanged. |
| `template-provenance.json` | Kept all 77 upstream blob records. Annotated 48 absent original paths with dates and commits: 45 were already absent at their upstream paths in the initial import (16 same-relative-name relocations), and three were removed in slice 2. |
| `site/game-release.json` | Marked the unused manifest as a frozen pre-slice-2 release, not evidence for the current tree. Listed four retired inputs and one unavailable build marker. The input snapshot, objects, hashes and artifact records are unchanged. |
| `game-verification.json` | Named the current source gate and aggregate PASS marker without changing the existing Godot scene and exported-pack hooks. |
| `web/loader-cjk.json` | Labelled the inherited generator paths as origin history; the Web preset uses the existing loading shell. |
| `README.md`, `docs/game-multiplayer.md`, `docs/minimalist-redesign.md` | Distinguished the generic starter's 3D option, multiplayer paths and maze redesign results from the live Lessville tree. |
| `docs/lessville-implementation-notes.md`, `docs/DEV-COMMANDS.md` | Pointed verification at the current gate, clarified the original maze removal, and documented the provenance check and history allow-list. |
| `tools/godot_check.sh`, `tools/gates/check_asset_provenance.py` | Added an early offline check of live `usedBy` and `inputs[].path` references. Missing files and unreadable or malformed inputs are errors. |
| `tools/gates/asset-provenance-history.json`, `tools/gates/test_asset_provenance.py` | Empty exception list; two temporary manifest mutations require rejection, one per checked field. |
| `docs/RETIRED-IN-SLICE3.md`, `docs/SLICE3-NOTES.md` | Recorded reference proof and the scope and disposition of the metadata audit. No tracked files or tests were deleted in 3c. |

`.manus-game-template.json`, `.manus-starter-init.json`, `game-sharing.json`, `template.json`, and `assets.lock.json` had no retired commands or missing live file references and were left alone. The export preset writes to `dist/`; the pack probe opens Godot resources, and the Cloudflare Worker serves staged assets and hashed binaries. None of those paths, the site assets, or the tests consume the frozen release manifest. No new release was cut.

The path audit also found non-live references in labelled upstream, release and recovery history, optional audio examples, and prose such as “test/staging”. Those are not current tree dependencies. The release manifest remains frozen until the next release, when it must be regenerated or removed.
