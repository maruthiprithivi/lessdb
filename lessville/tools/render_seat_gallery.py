#!/usr/bin/env python3
"""Optional review gallery built from the Godot seat captures.

This does not composite anything: it copies the crops tools/render_seats.gd wrote
and indexes the geometry/renders Godot exported. The old Python schedule scenes
and before/after composites are retired; those duplicated the game renderer.
"""
from __future__ import annotations

import argparse
import json
import os
import shutil
from pathlib import Path

SCENE_TITLE = {
    "office": "Office", "home": "Home", "cafe": "Café", "grocery": "FreshMart",
    "school": "University", "gym": "Gym", "trail": "Trail", "bus": "On the bus", "town": "Town",
}
DEFAULT_DIR = Path(os.environ.get("LESSVILLE_SEAT_DIR") or "out/seats")
DEFAULT_OUT = Path(os.environ.get("LESSVILLE_SEAT_GALLERY") or "out/gallery-seats")


def load_json(path: Path) -> dict:
    return json.loads(path.read_text())


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--dir", type=Path, default=DEFAULT_DIR, help="seat capture directory")
    ap.add_argument("--out", type=Path, default=DEFAULT_OUT)
    args = ap.parse_args()
    geo_path = args.dir / "seat-geometry.json"
    render_path = args.dir / "seat-render.json"
    if not geo_path.exists() or not render_path.exists():
        print(f"ERROR: {args.dir} is missing Godot seat captures; run export_seat_geometry.gd and render_seats.gd")
        return 1
    geo = load_json(geo_path).get("seats") or {}
    renders = load_json(render_path).get("seats") or {}
    atlas = args.out / "atlas"
    atlas.mkdir(parents=True, exist_ok=True)
    lines = [
        "# Seat review atlas",
        "",
        "Every image is a crop of the actual Godot view draw: background, character,",
        "furniture overlay and draw order are the game's, not a Python recomposition.",
        "`tools/check_seat_render.py --dir` measures the same captures.",
        "",
        "| Seat | Scene | Facing (expected) | Pose | Hip | Frame | Crop |",
        "| --- | --- | --- | --- | --- | --- | --- |",
    ]
    copied = 0
    for sid in sorted(geo):
        rec = renders.get(sid) or {}
        src = args.dir / f"{sid}.png"
        if not src.exists():
            lines.append(f"| `{sid}` | {SCENE_TITLE.get(str(geo[sid].get('location')), geo[sid].get('location'))} | "
                         f"{geo[sid].get('facing')} ({geo[sid].get('expected_facing')}) | {geo[sid].get('pose')} | "
                         f"({geo[sid]['hip'][0]:.0f}, {geo[sid]['hip'][1]:.0f}) | _{rec.get('error', 'no capture')}_ | _missing_ |")
            continue
        dest = atlas / f"{sid}.png"
        shutil.copyfile(src, dest)
        hip = geo[sid]["hip"]
        lines.append(
            f"| `{sid}` | {SCENE_TITLE.get(str(geo[sid].get('location')), geo[sid].get('location'))} | "
            f"{geo[sid].get('facing')} ({geo[sid].get('expected_facing')}) | {geo[sid].get('pose')} | "
            f"({hip[0]:.0f}, {hip[1]:.0f}) | `{rec.get('frame', '')}` | [atlas/{dest.name}](atlas/{dest.name}) |"
        )
        copied += 1
    # Optional mask-debug images from tools/render_seat_surfaces.py.
    surf_dir = args.dir / "surfaces"
    if surf_dir.exists() and any(surf_dir.glob("*.png")):
        out_surf = args.out / "surfaces"
        out_surf.mkdir(parents=True, exist_ok=True)
        lines += ["", "## Seat-surface masks (debug)", "",
                  "Green is the furniture-derived `seat_surface`; yellow is the catalog hip.", ""]
        for png in sorted(surf_dir.glob("*.png")):
            shutil.copyfile(png, out_surf / png.name)
            lines.append(f"- `{png.stem}`: ![](surfaces/{png.name})")
    lines += ["", "## Retired", "",
              "The former Python compositor gallery (scheduled scenes, before/after shots) is gone;",
              "`render_seat_gallery.py` now only indexes Godot captures.", ""]
    (args.out / "index.md").write_text("\n".join(lines) + "\n")
    print(f"wrote {copied} seat crops under {args.out}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
