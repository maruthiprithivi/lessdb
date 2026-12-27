#!/usr/bin/env python3
"""Prove a render checker rejects a deliberately broken copy of its inputs.

The gate runs three of these: one seat edit, one attire edit and one atmosphere
edit. Each mutation reads the real artifacts, writes a temporary copy, applies
one documented edit to that copy only, and runs the checker on it. Exit 0 only
when the checker exits 1 and prints the diagnostic for that specific edit;
accepting the mutation, crashing or failing to parse the inputs is a failure.

Usage (the gate passes absolute paths):
    mutation_check.py seat --dir <seat artifacts> --checker tools/check_seat_render.py
    mutation_check.py attire --dir <attire artifacts> --checker tools/check_attire.py
    mutation_check.py atmosphere --dir <atmosphere frames> --checker tools/check_atmosphere.py

The atmosphere edit replaces the copy's lit 22:00 frame with the renderer's
lamp/window-free reference, so the lighting measurement must report the lamps
unlit; a sky-only check cannot pass it by accident.
"""
from __future__ import annotations

import argparse
import json
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path


def run_checker(checker: Path, args: list[str]) -> subprocess.CompletedProcess[str]:
    cmd = [sys.executable, str(checker), *args]
    print("  checker:", " ".join(cmd))
    return subprocess.run(cmd, text=True, capture_output=True)


def show_output(proc: subprocess.CompletedProcess[str]) -> str:
    text = (proc.stdout or "") + (proc.stderr or "")
    for line in text.splitlines():
        print("  " + line)
    return text


def setup_error(message: str) -> int:
    print(f"ERROR: {message}")
    return 2


def judge(proc: subprocess.CompletedProcess[str], output: str, needles: list[str], label: str) -> int:
    if proc.returncode == 0:
        print(f"FAIL: {label}: checker accepted the mutated input")
        return 1
    if proc.returncode != 1:
        print(f"FAIL: {label}: checker exited {proc.returncode}, not 1")
        return 1
    lowered = output.lower()
    missing = [n for n in needles if n.lower() not in lowered]
    if missing:
        print(f"FAIL: {label}: exit 1 without the expected diagnostic (missing {missing})")
        return 1
    if "traceback (most recent call last)" in lowered:
        print(f"FAIL: {label}: checker crashed instead of reporting a check")
        return 1
    for line in output.splitlines():
        if all(n.lower() in line.lower() for n in needles):
            print(f"PASS: {label}: checker rejected it with: {line.strip()}")
            break
    else:
        print(f"PASS: {label}: checker rejected it")
    return 0


def mutate_seat(src: Path, tmp: Path) -> tuple[str, str]:
    geometry = json.loads((src / "seat-geometry.json").read_text())
    sid = "office.desk.center"
    try:
        hip = geometry["seats"][sid]["hip"]
    except (KeyError, TypeError) as exc:
        raise ValueError(f"seat-geometry.json has no {sid} hip: {exc}") from exc
    if not isinstance(hip, list) or len(hip) < 2:
        raise ValueError(f"{sid} hip is not a coordinate pair")
    old = [float(hip[0]), float(hip[1])]
    hip[1] = old[1] + 24.0
    (tmp / "seat-geometry.json").write_text(json.dumps(geometry, indent="\t") + "\n")
    for item in src.iterdir():
        if item.name != "seat-geometry.json":
            (tmp / item.name).symlink_to(item.resolve())
    edit = (
        f"seat-geometry.json: moved {sid} hip from ({old[0]:g}, {old[1]:g}) "
        f"to ({old[0]:g}, {old[1] + 24.0:g}) (24 px down, off the seat surface)"
    )
    return sid, edit


def mutate_attire(src: Path, tmp: Path) -> tuple[str, str]:
    state = json.loads((src / "outfit-state.json").read_text())
    cid = "maya-cafe-1230"
    try:
        layers = state["cases"][cid]["layers"]
        old = bool(layers["apron"])
    except (KeyError, TypeError) as exc:
        raise ValueError(f"outfit-state.json has no {cid} apron layer: {exc}") from exc
    layers["apron"] = not old
    (tmp / "outfit-state.json").write_text(json.dumps(state, indent="\t") + "\n")
    edit = f"outfit-state.json: flipped {cid} layer apron from {old} to {not old}"
    return cid, edit


def mutate_atmosphere(src: Path, tmp: Path) -> tuple[list[str], str]:
    reference = src / "town-2200-ref.png"
    if not reference.is_file():
        raise ValueError(f"missing {reference}; the renderer must emit the lamp-free night reference")
    for item in src.iterdir():
        if item.name != "town-2200.png":
            (tmp / item.name).symlink_to(item.resolve())
    shutil.copyfile(reference, tmp / "town-2200.png")
    return ["(c)", "is not lit after dark"], (
        "town-2200.png: replaced the lit 22:00 frame with the lamp/window-free "
        "reference town-2200-ref.png"
    )


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("mutation", choices=("seat", "attire", "atmosphere"))
    ap.add_argument("--dir", type=Path, required=True, help="real artifacts to copy and corrupt")
    ap.add_argument("--checker", type=Path, required=True, help="checker under test")
    args = ap.parse_args()
    src: Path = args.dir
    checker: Path = args.checker
    if not src.is_dir():
        return setup_error(f"artifact directory not found: {src}")
    if not checker.is_file():
        return setup_error(f"checker not found: {checker}")

    with tempfile.TemporaryDirectory(prefix=f"mutation-{args.mutation}-") as raw_tmp:
        tmp = Path(raw_tmp)
        try:
            if args.mutation == "seat":
                sid, edit = mutate_seat(src, tmp)
                needles = [sid, "is not inside the furniture seat_surface"]
                proc = run_checker(checker, ["--dir", str(tmp)])
            elif args.mutation == "attire":
                cid, edit = mutate_attire(src, tmp)
                needles = [cid, "scene-state", "apron"]
                proc = run_checker(checker, ["--state", str(tmp / "outfit-state.json"), "--dir", str(src)])
            else:
                needles, edit = mutate_atmosphere(src, tmp)
                proc = run_checker(checker, ["--dir", str(tmp)])
        except (OSError, ValueError, json.JSONDecodeError) as exc:
            return setup_error(f"{args.mutation}: {exc}")

        print(f"[mutation] {args.mutation}: {edit}")
        output = show_output(proc)
        return judge(proc, output, needles, f"{args.mutation} mutation")


if __name__ == "__main__":
    sys.exit(main())
