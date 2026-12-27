"""Run the BL-0167 three-seed crossing gate against the real Godot client."""

from concurrent.futures import ThreadPoolExecutor
import json
import os
from pathlib import Path
import re
import subprocess
import sys


SEEDS = (1, 2, 3)
PREFIX = "[crossing-sim] "
DIAGNOSTICS = re.compile(r"SCRIPT ERROR|Parse Error|(?:^|\s|\x1b\[[0-9;]*m)ERROR(?:\s|:|$|\x1b\[)", re.M)


def evaluate(metrics: dict) -> dict:
    crossings = metrics["per_crossing"]
    west, east = crossings["crossing_west"], crossings["crossing_east"]
    overlap = west["overlap_ticks"] + east["overlap_ticks"]
    failures = []
    if overlap:
        failures.append(f"zebra overlap {overlap}")
    if metrics["facing_bad_ticks"] or metrics["max_tangent_err_deg"] > 11.48:
        failures.append(f"facing {metrics['max_facing_err_deg']:.1f}/{metrics['max_tangent_err_deg']:.1f} deg")
    if metrics["off_nav"]:
        failures.append(f"off-nav {metrics['off_nav']}")
    if metrics["max_wait_s"] > 10.0:
        failures.append(f"max wait {metrics['max_wait_s']:.1f}s")
    if metrics["unreached"]:
        failures.append(f"unreached {len(metrics['unreached'])}")
    return {
        "zebra_overlap": overlap,
        "min_margin": min(west["min_margin"], east["min_margin"]),
        "facing_max": metrics["max_facing_err_deg"],
        "tangent_max": metrics["max_tangent_err_deg"],
        "off_nav": metrics["off_nav"],
        "max_wait": metrics["max_wait_s"],
        "unreached": len(metrics["unreached"]),
        "west_visits": west["visits"],
        "boarding_overlap_info": crossings["bus_boarding"]["overlap_ticks"],
        "fails": failures,
    }


def run_seed(godot: str, out: Path, seed: int) -> dict:
    env = dict(os.environ, SIM_SEED=str(seed), SIM_SECONDS="10800", SIM_SETTLE="240", SIM_BG="10", SIM_MINUTE="480")
    env.pop("SIM_DT", None)
    log = out / f"sim-seed{seed}.log"
    try:
        with log.open("w") as stream:
            subprocess.run(
                ["nice", "-n", "10", godot, "--headless", "--path", ".", "--no-header", "-s", "res://tools/sim_crossings.gd"],
                env=env, stdout=stream, stderr=subprocess.STDOUT, timeout=2400, check=True,
            )
        text = log.read_text()
        lines = [line[len(PREFIX):] for line in text.splitlines() if line.startswith(PREFIX)]
        if DIAGNOSTICS.search(text) or len(lines) != 1:
            raise ValueError("Godot diagnostics or missing/ambiguous metrics; see seed log")
        return {"seed": seed, **evaluate(json.loads(lines[0]))}
    except (OSError, KeyError, TypeError, ValueError, subprocess.SubprocessError) as exc:
        return {"seed": seed, "error": str(exc)}


def main(godot: str, out: Path) -> int:
    with ThreadPoolExecutor(max_workers=len(SEEDS)) as pool:
        jobs = [pool.submit(run_seed, godot, out, seed) for seed in SEEDS]
        results = [job.result() for job in jobs]
    (out / "walker-metrics.json").write_text(json.dumps(results, indent=2) + "\n")
    for result in results:
        seed = result["seed"]
        if "error" in result:
            print(f"ERROR: seed {seed}: {result['error']}")
        else:
            verdict = "FAIL: " + ", ".join(result["fails"]) if result["fails"] else "PASS"
            print(f"seed {seed}: {verdict} (min margin {result['min_margin']:.1f}px, max wait {result['max_wait']:.1f}s)")
    return int(any("error" in result or result["fails"] for result in results))


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1], Path(sys.argv[2])))
