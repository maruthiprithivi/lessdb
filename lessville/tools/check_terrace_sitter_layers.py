#!/usr/bin/env python3
"""Terrace sitter layers: furniture FG and window-glass must not cover a sitter's head/face.

12:30 pale bar: town.cafe_table_a FG west rim is drawn on top of Maya
(agent y <= cafe_front=510) and paints a 5 px wood strip on her cheek and torso.

18:30 forehead band: town_glass_mask.png, auto-derived, leaks onto the
courtyard (a smear at Maya's forehead and the table top). Dusk window
wash is drawn after agents, so the leak reads as a translucent pale band.

The chair in the town background is a separate empty seat, not the bar
on her silhouette. Overlays are fully opaque (not a premultiplied fringe).

Godot resolves the drawn sprite rect, feet and scale; `seat-geometry.json`
from `tools/export_seat_geometry.gd` is the only geometry source here. This
script measures the old art masks against that exported placement. The body
row gates below are measurement bands, not geometry.

Fail-first: current assets at f423a7e (before the a3 punch) fail for
table_a on both checks. After the punch they must pass. Lap/table
occlusion (source row >= 64) is allowed for the furniture FG.
"""
from __future__ import annotations

import argparse
import json
import os
import sys
from pathlib import Path

from PIL import Image

ROOT = Path(__file__).resolve().parents[1]
CHAR = ROOT / "assets" / "game" / "characters"
FG_DIR = ROOT / "assets" / "game" / "seats" / "fg"
GLASS = ROOT / "assets" / "game" / "locations" / "town_glass_mask.png"

ALPHA_FLOOR = 32
HEAD_ROW = 64  # chin / collar: rows above this are head and face
HIP_ROW = 78  # sit line: the torso bar must stay above this

# Seat id -> default sitter sprite used on the terrace (Maya table_a, Sam table_b).
SITTERS = {
    "town.cafe.table_a": "maya_seat_e.png",
    "town.cafe.table_b": "sam_seat_w.png",
}


def _default_dir() -> Path:
    env = os.environ.get("LESSVILLE_OUT", "").strip()
    return Path(env) if env else ROOT / "out" / "seats"


def _numbers(rec: dict, key: str, n: int) -> tuple[float, ...] | None:
    val = rec.get(key)
    if not isinstance(val, list) or len(val) < n:
        return None
    try:
        return tuple(float(val[i]) for i in range(n))
    except (TypeError, ValueError):
        return None


def _load_geometry(path: Path) -> dict | None:
    try:
        data = json.loads(path.read_text())
    except FileNotFoundError:
        print(f"FAIL: missing Godot seat geometry {path}; run tools/export_seat_geometry.gd")
        return None
    except (OSError, json.JSONDecodeError) as exc:
        print(f"FAIL: cannot read Godot seat geometry {path}: {exc}")
        return None
    seats = data.get("seats") if isinstance(data, dict) else None
    if not isinstance(seats, dict):
        print(f"FAIL: {path} has no 'seats' mapping")
        return None
    return seats


def _src_row(sy: int, scale: float, sprite_h: int) -> int:
    return min(sprite_h - 1, max(0, int(sy / scale)))


def _overlaps(
    sprite: Image.Image,
    ox: int,
    oy: int,
    sw: int,
    sh: int,
    layer: Image.Image,
    max_row: int,
    scale: float,
    sprite_h: int,
) -> list[tuple[int, int, int]]:
    hits: list[tuple[int, int, int]] = []
    lw, lh = layer.size
    for sy in range(sh):
        row = _src_row(sy, scale, sprite_h)
        if row >= max_row:
            continue
        for sx in range(sw):
            if sprite.getpixel((sx, sy))[3] < ALPHA_FLOOR:
                continue
            gx, gy = ox + sx, oy + sy
            if 0 <= gx < lw and 0 <= gy < lh and layer.getpixel((gx, gy))[3] >= ALPHA_FLOOR:
                hits.append((gx, gy, row))
    return hits


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument(
        "--dir",
        type=Path,
        default=None,
        help="directory with seat-geometry.json from tools/export_seat_geometry.gd (default: $LESSVILLE_OUT or out/seats)",
    )
    seq_dir = ap.parse_args(argv).dir or _default_dir()
    geo_path = seq_dir / "seat-geometry.json"
    seats = _load_geometry(geo_path)
    if seats is None:
        return 1
    missing = [sid for sid in SITTERS if sid not in seats]
    if missing:
        print(f"FAIL: seat-geometry.json is missing pinned terrace seats: {', '.join(missing)}")
        return 1
    glass = Image.open(GLASS).convert("RGBA")
    fails = 0
    checks = 0
    print("Terrace sitter layer check")
    print(f"geometry={geo_path} head_row<{HEAD_ROW}")
    for sid, sprite_name in SITTERS.items():
        rec = seats[sid]
        if not isinstance(rec, dict):
            print(f"[FAIL] {sid}: seat-geometry.json entry is not a mapping")
            fails += 1
            checks += 1
            continue
        rect = _numbers(rec, "rect", 4)
        feet = _numbers(rec, "feet", 2)
        hip = _numbers(rec, "hip", 2)
        sprite_size = _numbers(rec, "sprite", 2)
        scale = rec.get("scale")
        if rect is None or feet is None or hip is None or sprite_size is None or not isinstance(scale, (int, float)):
            print(f"[FAIL] {sid}: seat-geometry.json entry lacks rect/feet/hip/sprite/scale")
            fails += 1
            checks += 1
            continue
        scale = float(scale)
        sprite_h = max(1, int(round(sprite_size[1])))
        # Raster alignment only: the exported rect size and feet anchor become
        # the integer destination the old compositor rounded to.
        sw = max(1, int(round(rect[2])))
        sh = max(1, int(round(rect[3])))
        ox = int(round(feet[0] - sw / 2))
        oy = int(round(feet[1] - sh))
        fx = int(round(feet[0]))
        fy = int(round(feet[1]))
        path = CHAR / sprite_name
        if not path.exists():
            print(f"[FAIL] {sid}: missing sprite {sprite_name}")
            fails += 1
            checks += 1
            continue
        sprite = Image.open(path).convert("RGBA").resize((sw, sh), Image.Resampling.NEAREST)
        fg_name = "" if rec.get("fg") is None else str(rec.get("fg"))
        fg_path = FG_DIR / f"{fg_name}.png"
        print(
            f"\n{sid} hip=({hip[0]:g},{hip[1]:g}) feet=({fx},{fy}) "
            f"dest=({ox},{oy},{ox + sw},{oy + sh}) sprite={sprite_name} scale={scale:.6f}"
        )

        checks += 1
        if not fg_path.exists():
            print(f"  [FAIL] missing FG {fg_path}")
            fails += 1
        else:
            fg = Image.open(fg_path).convert("RGBA")
            hits = _overlaps(sprite, ox, oy, sw, sh, fg, HEAD_ROW, scale, sprite_h)
            # Also flag a vertical bar on the torso (rows 64-77) — the 12:30 pale strip.
            torso = _overlaps(sprite, ox, oy, sw, sh, fg, HIP_ROW, scale, sprite_h)
            torso_only = [h for h in torso if h[2] >= HEAD_ROW]
            ok = len(hits) == 0 and len(torso_only) == 0
            status = "PASS" if ok else "FAIL"
            if not ok:
                fails += 1
            print(
                f"  [{status}] FG {fg_name}: head_hits={len(hits)} torso_bar={len(torso_only)}"
                + (f" head_rows={sorted({h[2] for h in hits})}" if hits else "")
                + (f" torso_rows={sorted({h[2] for h in torso_only})}" if torso_only else "")
            )

        checks += 1
        g_hits = _overlaps(sprite, ox, oy, sw, sh, glass, HEAD_ROW, scale, sprite_h)
        ok = len(g_hits) == 0
        status = "PASS" if ok else "FAIL"
        if not ok:
            fails += 1
        print(
            f"  [{status}] glass-mask on head: hits={len(g_hits)}"
            + (
                f" rows={sorted({h[2] for h in g_hits})} bbox="
                f"{min(h[0] for h in g_hits)},{min(h[1] for h in g_hits)}-"
                f"{max(h[0] for h in g_hits)},{max(h[1] for h in g_hits)}"
                if g_hits
                else ""
            )
        )

    if fails:
        print(f"\nFAIL: {fails} of {checks} terrace sitter-layer checks")
        return 1
    print(f"\nPASS: {checks} terrace sitter-layer checks (FG and glass clear of heads)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
