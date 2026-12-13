#!/usr/bin/env bash
# Run the incremental CI gate on the build box (over ssh) without
# touching GitHub Actions. Syncs this working tree to the box, then runs
# scripts/ci-local.sh there (the box keeps its own target/ for incremental
# builds). GitHub's ci.yml is manual-only and reserved for final batches.
#
# Usage (from this repo on the Mac):
#   scripts/ci-on-box.sh            # fast gate: fmt/clippy/test/sql-logic-test
#   scripts/ci-on-box.sh --full     # + release build, MinIO e2e, bench smoke
#   LESSDB_BOX=user@host is required
#   LESSDB_CI_WORKDIR optional, default lessdb-ci
set -euo pipefail
cd "$(dirname "$0")/.."
BOX="${LESSDB_BOX:?set LESSDB_BOX to user@host of the build box}"
# Remote checkout dir on the build box (relative to its login home unless absolute).
DIR="${LESSDB_CI_WORKDIR:-lessdb-ci}"
# POSIX single-quote the workdir for the remote shell (an apostrophe in the path must not break it);
# refuse an empty value or one containing a newline before anything is synced.
case "$DIR" in ''|*$'\n'*) echo "ci-on-box: LESSDB_CI_WORKDIR must be non-empty and contain no newline" >&2; exit 2 ;; esac
SQDIR="'$(printf '%s' "$DIR" | sed "s/'/'\\\\''/g")'"
EXTRA="${1:-}"

echo "ci-on-box: syncing working tree -> $BOX:$DIR (excl. target/.git/dist/.cargo)"
rsync -az --delete \
  --exclude .git --exclude target --exclude dist --exclude .cargo \
  --exclude bench/target --exclude bench/results \
  ./ "$BOX:$DIR/"

echo "ci-on-box: running scripts/ci-local.sh${EXTRA:+ $EXTRA}"
ssh -o ConnectTimeout=15 "$BOX" "cd $SQDIR && scripts/ci-local.sh $EXTRA"
