#!/usr/bin/env python3
"""Pure data helpers for the seat checks and the offline furniture art tooling.

Game rules (hip/feet/scale/frame selection/facing derivation) live only in
`scripts/lessville/seat_catalog.gd` and the Godot views. This module only loads
JSON and answers point-in-mask questions about geometry Godot exported.
"""
from __future__ import annotations

import json
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
CATALOG_PATH = ROOT / "config" / "seats.json"
LOC_DIR = ROOT / "assets" / "game" / "locations"
FG_DIR = ROOT / "assets" / "game" / "seats" / "fg"


def load_catalog(path: Path = CATALOG_PATH) -> dict:
    return json.loads(Path(path).read_text())


def point_in_surface(x: float, y: float, surface: dict) -> bool:
    """True if (x, y) lies inside a furniture-derived seat_surface mask."""
    if not surface:
        return False
    typ = surface.get("type")
    if typ == "rect":
        x0, y0, x1, y1 = surface["xyxy"]
        return x0 <= x <= x1 and y0 <= y <= y1
    if typ == "polygon":
        pts = surface["points"]
        n = len(pts)
        if n < 3:
            return False
        # Even-odd ray cast. Edges are inclusive via a small tolerance on y.
        odd = False
        for i in range(n):
            x1, y1 = pts[i]
            x2, y2 = pts[(i + 1) % n]
            if y1 == y2:
                if y == y1 and min(x1, x2) <= x <= max(x1, x2):
                    return True
                continue
            crosses = (y1 > y) != (y2 > y) or y == y1 or y == y2
            if not crosses:
                continue
            xint = x1 + (x2 - x1) * (y - y1) / (y2 - y1)
            if abs(x - xint) < 1e-6:
                return True
            if x < xint and (y1 > y) != (y2 > y):
                odd = not odd
        return odd
    return False
