# Detached Lessville jobs

Use one clean, dedicated worktree per target. The writer edits; a separate, read-only reviewer checks the candidate; the coordinator runs the gate, accepts or rejects, and commits locally. This is the slice workflow: explicit scope and baseline, source changes in the worktree, fresh Godot evidence and a revision-bound review before acceptance. A finished writer job is not acceptance. There is no remote or push step.

## Writer prompt

Record the base revision, allowed paths, files to read, current failure and expected behavior. State which existing properties must keep passing, the exact commands and named edge cases to exercise, and the expected artifacts. Preserve seeds, thresholds, strict xfails, and assertions for behavior that remains. For a new checker, keep the known-bad mutation in scratch and show the intended assertion fails on it, not just that the process crashes. Never commit generated images, raw logs, credentials or environment details.

## Reviewer prompt

- Compare the complete worktree delta (including new files) against the writer scope and base revision. Look for failure-path masking, lost assertions, threshold or seed changes, and acceptance on missing evidence.
- Check that the gate ran against fresh artifacts, that required checks did not skip, and that every strict xfail still has its original verdict and name. For fixes and new checks, require before/after or mutation evidence; a crash or timeout is not a successful fail-before proof.
- For a visual change, review the real Godot crops independently, including crossing motion frames when applicable. Examine overlap and heading, seat contact and occlusion, attire and light. A writer's description is not visual evidence.
- Report reproducible findings with paths, observed output and the impact. End with `APPROVE` or `REJECT` on its own line. The coordinator confirms the verdict applies to the exact candidate before committing.

## Launch and follow

Prepare prompt files outside tracked paths. With Godot 4.7.2, `xvfb-run`, and Python with Pillow, NumPy and SciPy installed:

```sh
LESSVILLE_WRITER_PROMPT=out/writer.md LESSVILLE_REVIEWER_PROMPT=out/reviewer.md \
LESSVILLE_WRITER_MODEL="$LESSVILLE_WRITER_MODEL" LESSVILLE_REVIEWER_MODEL="$LESSVILLE_REVIEWER_MODEL" \
  tools/omp/run-job.sh
```

Set the two model variables to the approved writer and independent reviewer routes before launching. The template runs on the current machine; it has no host selector or embedded endpoint. `LESSVILLE_WORKTREE` defaults to the current checkout, `LESSVILLE_OMP` to `omp`, `LESSVILLE_JOB_OUT` to `out/jobs/` in the worktree, and `LESSVILLE_OMP_TIMEOUT` to `30m` per model invocation. `GODOT` and `LESSVILLE_PYTHON` override the gate executables. The template invokes the configured OMP models; don't launch it in a no-network task unless those routes are available without network access.

`nohup` and `setsid` detach the worker. Follow the printed `progress.log` path; the job directory also holds the base revision, prompt snapshots, the candidate diff and added-file list for review, and logs for the writer, gate, optional retry and reviewer. Keep the directory out of commits. Touch `STOP` there to stop after the current step, without discarding changes.

The job runs the same gate as the coordinator:

```sh
nice -n 10 timeout 40m tools/godot_check.sh
```

On the first gate failure, send its exact output to the writer for **one** repair on top of the current candidate, then rerun the gate. If that still fails, stop. A reviewer rejection requires a coordinator decision, not an automatic rewrite. The template does not revert, commit or push, and does not sandbox a model's provider. It records `READY` only after a green gate and an explicit reviewer approval. Before accepting, the coordinator checks the full delta, gate log, xfail names and review for the exact revision. For full realism work, also run the [review captures and three-seed crossing gate](DEV-COMMANDS.md#review-captures-and-crossing-sims); they are not part of the default gate.

## Stop rules

- Done: zero unexpected failures, review accepted and every scoped acceptance item mapped to passing evidence (100% coverage). For broad realism work, require all three crossing seeds and the six review clock times; capture presence is not a claim that extra clock times have automated threshold checks.
- Stop after three iterations without progress, twelve iterations total, or the same harness error twice. An iteration is one candidate attempt plus its single repair, if used. Across detached invocations, the coordinator records the counts and error signatures; the template only handles one iteration.
- **G1:** Park a target after two rejected attempts. Record the observed failure, both rejection reasons, root cause or the evidence still needed, and the condition for reopening. Keep rejected changes isolated for review; do not lower a gate to resume work.
- Stop when requested or when no eligible target remains. Record which checks did not run as errors, not successful evidence.

See the [walker regression example](omp-job-examples/walker-regression.md) for a scoped prompt and evidence checklist.
