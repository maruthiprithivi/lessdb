#!/usr/bin/env python3
"""G12 attire check: Godot-drawn layers and pixels match the pinned cases.

For each case in ``config/attire.json`` the check asserts:

  1. The case's exported Godot record is complete: it has the layers Godot
     used for the draw, the frame it selected and a PNG of that exact texture.
  2. The exported layers equal the pinned ``expected`` block in the config.
  3. The reported layers equal the pixel detectors on the Godot native-size
     character pass, and those pixels equal the pinned ``expected`` layers.

The role-and-place rules live only in ``scripts/lessville/attire.gd``. There
is no Python model, no default-frame fallback and no source-asset scoring:
a missing record, frame or character pass is a failure.
"""
from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

from PIL import Image

sys.path.insert(0, str(Path(__file__).resolve().parent))
import attirelib as al


def load_state(path: Path) -> dict:
    return json.loads(path.read_text())


def compare_layers(expected: dict, actual: dict, keys=None) -> list[str]:
    keys = keys or al.LAYER_KEYS
    misses = []
    for k in keys:
        if k not in expected:
            continue
        if bool(actual.get(k, False)) != bool(expected[k]):
            misses.append(f"{k}: expected {expected[k]}, got {bool(actual.get(k, False))}")
    return misses


def resolve_png(rec: dict, base: Path) -> Path | None:
    p = rec.get("character_png")
    if not isinstance(p, str) or not p:
        return None
    path = Path(p)
    return path if path.is_absolute() else base / path


def pixel_keys(character: str, expected: dict, detected: dict) -> list[str]:
    # Same scoped keys the pixel check has always used: only layers a
    # character's art can show are scored. Bo's navy cap is personal attire
    # that stays on, so it is checked as state but not as a pixel layer.
    if character == "maya":
        return ["apron"]
    if character == "bo":
        return ["apron", "towel"]
    if character == "lin":
        return ["cap", "backpack"]
    return [k for k in expected if expected[k] or detected.get(k)]


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--dir", type=Path, default=None, help="Folder with outfit-state.json and the Godot character passes")
    ap.add_argument("--state", type=Path, default=None, help="Override the outfit-state.json path")
    ap.add_argument("--model", type=Path, default=al.MODEL_PATH)
    args = ap.parse_args()
    if args.dir is None and args.state is None:
        ap.error("at least one of --dir or --state is required")

    model = al.load_model(args.model)
    state_path = args.state or (args.dir / "outfit-state.json")
    if not state_path.exists():
        print(f"FAIL: missing attire state {state_path}")
        return 1
    base = args.dir or state_path.parent
    try:
        state = load_state(state_path)
    except (OSError, ValueError) as exc:
        print(f"FAIL: cannot read attire state {state_path}: {exc}")
        return 1
    records = state.get("cases") if isinstance(state, dict) else None
    if not isinstance(records, dict):
        print(f"FAIL: {state_path} has no cases object")
        return 1

    fails: list[str] = []
    cases = model.get("cases", [])
    print(f"attire check: {len(cases)} cases, state={state_path}")
    for case in cases:
        cid = case["id"]
        character = case["character"]
        expected = case.get("expected")
        if not isinstance(expected, dict) or any(k not in expected for k in al.LAYER_KEYS):
            fails.append(f"{cid}: config expected layers incomplete")
            continue
        rec = records.get(cid)
        if not isinstance(rec, dict):
            fails.append(f"{cid}: missing record in {state_path.name}")
            continue
        layers = rec.get("layers")
        if not isinstance(layers, dict) or any(k not in layers for k in al.LAYER_KEYS):
            fails.append(f"{cid}: missing or incomplete scene-state layers")
            continue
        for msg in compare_layers(expected, layers):
            fails.append(f"{cid} scene-state: {msg}")

        frame = rec.get("frame")
        if not isinstance(frame, str) or not frame:
            fails.append(f"{cid}: missing drawn frame")
        png = resolve_png(rec, base)
        if png is None:
            fails.append(f"{cid}: missing character_png (Godot character pass)")
            continue
        if not png.exists():
            fails.append(f"{cid}: missing character_png {png}")
            continue
        try:
            im = Image.open(png)
            im.load()
        except OSError as exc:
            fails.append(f"{cid}: cannot read character_png {png.name}: {exc}")
            continue
        if im.convert("RGBA").getchannel("A").getextrema()[1] < 32:
            fails.append(f"{cid}: character_png {png.name} is empty")
            continue

        detected = al.detect_layers(im, character)
        counts = al.counts(im, character)
        keys = pixel_keys(character, expected, detected)
        pixel_misses = compare_layers({k: expected[k] for k in keys if k in expected}, detected, keys)
        for msg in pixel_misses:
            fails.append(f"{cid} pixels ({png.name}): {msg}")
        # The layers Godot reports must also agree with what its pass shows.
        state_pixel_misses = compare_layers({k: layers[k] for k in keys if k in layers}, detected, keys)
        for msg in state_pixel_misses:
            fails.append(f"{cid} scene-state vs pixels ({png.name}): {msg}")
        status = "FAIL" if (pixel_misses or state_pixel_misses) else "ok"
        print(
            f"  {cid}: frame={frame} {png.name} counts={counts} "
            f"det={ {k: detected[k] for k in keys} } "
            f"expected={ {k: expected.get(k) for k in keys} } {status}"
        )

    if fails:
        print(f"FAIL: {len(fails)} attire problems")
        for f in fails:
            print("  -", f)
        return 1
    print("PASS: all attire cases")
    return 0


if __name__ == "__main__":
    sys.exit(main())
