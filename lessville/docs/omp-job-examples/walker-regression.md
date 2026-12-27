# Walker regression: review an existing fix

Use this brief when reviewing a change that touches walker behavior. It is not a request to change the current walker or to address either documented strict xfail.

- **Read:** `scripts/lessville/town_view.gd`, `scripts/lessville/town_nav.gd`, `test/crossing_sim.gd`, and the crossing cases in `test/test_suite.gd`. Scope an actual repair to the smallest relevant function; keep the tests and thresholds pinned.
- **Arc-length follower:** Preserve corner carry, routes, facing, arrival, fading, and in-place waypoint pops. Exercise zero budget, an empty path and a replacement path via `timeout 8s "${GODOT:-godot}" --headless --path . -s res://tools/advance_walker_check.gd`.
- **Shared segment:** Same-direction walkers adjust speed only. No lateral displacement or backwards progress. Check the named follower-gap, facing and navigation suite cases.
- **Zebra reservations:** Exercise destination flips, zebra clearance and the settle phase with the dense suite and `tools/gates/crossings.sh`. Report waits, overlap, navigation and unreached counts, including long-run failures; do not treat them as xfails in the standalone crossing gate. Review the busy crossing frames from `tools/gates/render-checks.sh` independently.
- **Acceptance:** Attach before/after evidence for the defect; run the full Godot gate and preserve its six named strict xfails. The old one-shot rewrite brief is not a reason to reopen already verified behavior.
