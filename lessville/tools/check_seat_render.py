#!/usr/bin/env python3
"""Headless seating check on Godot-rendered seat captures.

Godot resolves and draws everything; this script only measures the pixels it
produced. Run tools/export_seat_geometry.gd, then tools/render_seats.gd with
LESSVILLE_OUT=<dir>, then `check_seat_render.py --dir <dir>`. Expected files:
seat-geometry.json, seat-render.json, <id>.png (actual scene crop) and
<id>.sprite.png (same-position sprite-only reference from the actual draw).

It asserts the property the reviewer inspects, not a proxy:
  1. The exported catalog hip lies inside the furniture-derived seat_surface.
  2. After the real view draw, at least MIN_VISIBLE_TORSO reference pixels in the
     TORSO band are still the sprite's own pixels (not covered).
  3. For ordinary sit poses, at least MIN_VISIBLE_LEGS remain in the LEGS band.
     `pose == "type"` and seats marked `legs_hidden` do not require legs; they
     still require a visible torso.
  4. A seat with a furniture overlay may not cover more than MAX_TORSO_OCCLUSION
     of its visible torso-band pixels.
  5. Expected facing is derived by Godot from the furniture, independent of the
     catalog `facing` field (opposite chair_back, otherwise toward
     faces_furniture, otherwise open_side). Catalog facing and the frame the
     real draw used must both match it.
"""
from __future__ import annotations

import argparse
import json
import os
import sys
from pathlib import Path

from PIL import Image, ImageDraw

sys.path.insert(0, str(Path(__file__).resolve().parent))
import seat_data as sl

BAND_HEAD = (0, 55)
BAND_TORSO = (56, 77)  # chest and waist above the sit line
BAND_LAP = (78, 87)
BAND_LEGS = (88, 111)

MIN_VISIBLE_TORSO = 40
MIN_VISIBLE_LEGS = 25
MAX_TORSO_OCCLUSION = 0.65  # side sitters face into the table, so the front of
                             # the jacket may sit under the rim; 0.65 still fails a
                             # painted-out torso (attempt-2 dining.east was 98%).
CHAR_ALPHA = 32  # same alpha floor and sprite palette the old checker used
PIXEL_TOLERANCE = 27  # squared RGB distance allowed between scene and reference
RECT_TOLERANCE = 0.5  # exported geometry rect vs the rect the draw reported

FAIL: list[str] = []
FAIL_IDS: list[str] = []
_PALETTE_CACHE: dict[str, set[tuple[int, int, int]] | None] = {}


def fail(msg: str, sid: str | None = None) -> None:
    FAIL.append(msg)
    if sid and sid not in FAIL_IDS:
        FAIL_IDS.append(sid)
    print("FAIL:", msg)


def load_json(path: Path) -> dict:
    return json.loads(path.read_text())


def is_side_frame(frame: str) -> bool:
    stem = Path(frame).stem
    return stem.endswith("_e") or stem.endswith("_w") or "_side_" in stem or stem.endswith("_side")


def frame_direction(frame: str) -> str | None:
    """Cardinal implied by the drawn filename, or None for a front/back frame."""
    stem = Path(frame).stem
    if stem.endswith("_e") or "_e." in Path(frame).name:
        return "e"
    if stem.endswith("_w") or "_w." in Path(frame).name:
        return "w"
    return None


def band_of_row(sy: int) -> str:
    if sy <= BAND_HEAD[1]:
        return "head"
    if sy <= BAND_TORSO[1]:
        return "torso"
    if sy <= BAND_LAP[1]:
        return "lap"
    return "legs"


def legs_required(geo: dict) -> bool:
    """Ordinary sit poses must show legs. Typists at a desk, and seats
    explicitly marked legs_hidden (a front-facing desk that is supposed to
    hide the lower body), do not."""
    if str(geo.get("pose", "seat")) == "type":
        return False
    if geo.get("legs_hidden"):
        return False
    return True


def texture_palette(texture_path: str | None) -> set[tuple[int, int, int]] | None:
    """Palette of the exact texture the real draw used (alpha >= 32).

    The reference pass is filtered like the game, so only reference pixels whose
    RGB is still an authored sprite colour count toward the body denominator.
    This restores the old alpha>=32 + sprite-palette acceptance.
    """
    if not texture_path:
        return None
    if texture_path in _PALETTE_CACHE:
        return _PALETTE_CACHE[texture_path]
    path = Path(texture_path)
    if str(path).startswith("res://"):
        path = sl.ROOT / str(path)[len("res://"):]
    if not path.exists():
        # Import-remapped textures can report a cache path; fall back to the
        # authored character PNG with the same filename.
        candidate = sl.ROOT / "assets" / "game" / "characters" / Path(texture_path).name
        if candidate.exists():
            path = candidate
    if not path.exists():
        _PALETTE_CACHE[texture_path] = None
        return None
    palette: set[tuple[int, int, int]] = set()
    im = Image.open(path).convert("RGBA")
    colors = im.getcolors(maxcolors=im.width * im.height) or []
    for _count, color in colors:
        if color[3] >= CHAR_ALPHA:
            palette.add(color[:3])
    _PALETTE_CACHE[texture_path] = palette
    return palette


def count_bands(
    scene: Image.Image,
    sprite: Image.Image,
    rect,
    crop,
    scale: float,
    palette: set[tuple[int, int, int]],
) -> dict[str, dict[str, int]]:
    """Count sprite vs still-visible sprite pixels per body band.

    `rect` is [x, y, w, h] from the draw; `sprite` is the Godot-rendered
    reference of the texture/rect the real draw used, drawn at the same
    position, so the comparison includes the actual filter and draw geometry.
    """
    x0, y0 = float(rect[0]), float(rect[1])
    x1, y1 = x0 + float(rect[2]), y0 + float(rect[3])
    cx, cy = int(crop[0]), int(crop[1])
    stats = {k: {"char": 0, "vis": 0, "occ": 0} for k in ("head", "torso", "lap", "legs")}
    w, h = scene.size
    # `rect` and `crop` are in full-image coordinates; clamp the walk to both.
    ymin, ymax = max(cy, int(y0)), min(cy + h, int(round(y1)) + 1)
    xmin, xmax = max(cx, int(x0)), min(cx + w, int(round(x1)) + 1)
    for y in range(ymin, ymax):
        sy = int((y - y0) / scale) if scale else 0
        if sy < 0 or sy > 111:
            continue
        band = band_of_row(sy)
        for x in range(xmin, xmax):
            px, py = x - cx, y - cy
            if px < 0 or py < 0 or px >= sprite.size[0] or py >= sprite.size[1]:
                continue
            r = sprite.getpixel((px, py))
            if r[3] < CHAR_ALPHA or (r[0], r[1], r[2]) not in palette:
                continue
            stats[band]["char"] += 1
            s = scene.getpixel((px, py))
            visible = s[3] >= 32 and sum((int(s[i]) - int(r[i])) ** 2 for i in range(3)) <= PIXEL_TOLERANCE
            if visible:
                stats[band]["vis"] += 1
            else:
                stats[band]["occ"] += 1
    return stats


def check_one(geo: dict, render: dict, scene: Image.Image, sprite: Image.Image, preview_dir: Path | None) -> None:
    sid = str(geo.get("id"))
    hip = (float(geo["hip"][0]), float(geo["hip"][1]))
    surface = geo.get("seat_surface")
    if not surface:
        fail(f"{sid}: missing seat_surface (furniture-derived seat mask)", sid)
        return
    if not sl.point_in_surface(hip[0], hip[1], surface):
        fail(f"{sid}: hip {hip} is not inside the furniture seat_surface {surface}", sid)

    for msg in geo.get("facing_errors") or []:
        fail(str(msg), sid)
    fg_name = geo.get("fg")
    if fg_name:
        if not geo.get("fg_exists"):
            fail(f"{sid}: missing foreground overlay {fg_name}", sid)
        else:
            fg_size = geo.get("fg_size") or []
            image_size = geo.get("image") or [0, 0]
            if list(fg_size) != list(image_size[:2]):
                fail(f"fg {fg_name} size {tuple(fg_size)} != canvas {tuple(image_size)}", sid)

    geo_rect = geo.get("rect") or [0, 0, 0, 0]
    rect = render.get("rect") or geo_rect
    if max(abs(float(rect[i]) - float(geo_rect[i])) for i in range(4)) > RECT_TOLERANCE:
        fail(f"{sid}: Godot draw rect {rect} differs from exported geometry rect {geo_rect}", sid)

    palette = texture_palette(render.get("texture_path"))
    if palette is None:
        fail(f"{sid}: cannot read the palette of the texture the draw used ({render.get('texture_path')!r})", sid)
        palette = set()
    scale = float(geo.get("scale", 0.0) or 0.0)
    if scale <= 0.0:
        fail(f"{sid}: exported geometry has no draw scale", sid)
        scale = float(rect[3]) / 112.0 if float(rect[3]) else 1.0
    stats = count_bands(scene, sprite, rect, render.get("crop") or [0, 0], scale, palette)
    frame = str(render.get("frame", ""))
    torso_vis = stats["torso"]["vis"]
    torso_char = stats["torso"]["char"]
    legs_vis = stats["legs"]["vis"]
    if torso_vis < MIN_VISIBLE_TORSO:
        fail(
            f"{sid}: only {torso_vis} visible torso-band pixels "
            f"(need >= {MIN_VISIBLE_TORSO}); frame={frame} bands={ {k: v['vis'] for k, v in stats.items()} }",
            sid,
        )
    if legs_required(geo) and legs_vis < MIN_VISIBLE_LEGS:
        fail(
            f"{sid}: only {legs_vis} visible legs-band pixels "
            f"(need >= {MIN_VISIBLE_LEGS} for pose={geo.get('pose')}); frame={frame}",
            sid,
        )
    if fg_name and torso_char > 0:
        occ = stats["torso"]["occ"] / torso_char
        if occ > MAX_TORSO_OCCLUSION:
            fail(
                f"{sid}: furniture overlay covers {occ:.0%} of the torso band "
                f"(max {MAX_TORSO_OCCLUSION:.0%}); vis={torso_vis} char={torso_char}",
                sid,
            )

    expected = geo.get("expected_facing")
    source = str(geo.get("facing_source", ""))
    facing = str(geo.get("facing", "s"))
    if expected is not None and facing != expected:
        fail(f"{sid}: catalog facing={facing} but furniture derives facing={expected} ({source})", sid)
    check_facing = expected if expected is not None else facing
    frame_dir = frame_direction(frame)
    if check_facing in ("e", "w"):
        if not is_side_frame(frame):
            fail(
                f"{sid}: expected facing={check_facing} ({source}) but used non-side frame {frame}",
                sid,
            )
        elif frame_dir != check_facing:
            fail(
                f"{sid}: expected facing={check_facing} ({source}) but used mismatched side frame {frame}",
                sid,
            )
    elif frame_dir in ("e", "w"):
        fail(
            f"{sid}: expected facing={check_facing} ({source}) but used side frame {frame}",
            sid,
        )

    if preview_dir is not None:
        preview_dir.mkdir(parents=True, exist_ok=True)
        vis = scene.convert("RGB")
        d = ImageDraw.Draw(vis)
        _draw_surface(d, surface, (0, 255, 0), (int(render.get("crop", [0, 0])[0]), int(render.get("crop", [0, 0])[1])))
        hx = int(round(hip[0])) - int(render.get("crop", [0, 0])[0])
        hy = int(round(hip[1])) - int(render.get("crop", [0, 0])[1])
        d.ellipse([hx - 2, hy - 2, hx + 2, hy + 2], fill=(255, 255, 0))
        crop = vis.resize((vis.size[0] * 2, vis.size[1] * 2), Image.Resampling.NEAREST)
        crop.save(preview_dir / f"{sid}.png")


def _draw_surface(d: ImageDraw.ImageDraw, surface: dict, color, origin: tuple[int, int]) -> None:
    ox, oy = origin
    typ = surface.get("type")
    if typ == "rect":
        x0, y0, x1, y1 = surface["xyxy"]
        d.rectangle([x0 - ox, y0 - oy, x1 - ox, y1 - oy], outline=color)
    elif typ == "polygon":
        d.polygon([(x - ox, y - oy) for x, y in surface["points"]], outline=color)


def main() -> int:
    FAIL.clear()
    FAIL_IDS.clear()
    ap = argparse.ArgumentParser()
    ap.add_argument(
        "--dir",
        type=Path,
        default=Path(os.environ.get("LESSVILLE_SEAT_DIR") or "out/seats"),
        help="directory written by export_seat_geometry.gd and render_seats.gd",
    )
    ap.add_argument("--preview-dir", type=Path, default=None)
    ap.add_argument("--only", default="", help="comma-separated seat ids to check")
    args = ap.parse_args()
    seq_dir = args.dir
    geo_path = seq_dir / "seat-geometry.json"
    render_path = seq_dir / "seat-render.json"
    if not geo_path.exists() or not render_path.exists():
        fail(
            f"seat capture directory {seq_dir} is missing seat-geometry.json or seat-render.json; "
            "run tools/export_seat_geometry.gd and tools/render_seats.gd first"
        )
        print(f"FAIL: {len(FAIL)} problems: seat captures are missing")
        return 1
    cat = load_json(geo_path)
    render = load_json(render_path)
    geo_seats = cat.get("seats") or {}
    rendered = render.get("seats") or {}
    ids = sorted(geo_seats)
    if args.only:
        want = {s.strip() for s in args.only.split(",") if s.strip()}
        ids = [sid for sid in ids if sid in want]
    if len(ids) < 10 and not args.only:
        fail("catalog has too few seats")
    # JSON is keyed by id, so a duplicate collides before this point; the
    # exporter rejects duplicates. Here, check the representation is intact.
    for key, geo in geo_seats.items():
        if not isinstance(geo, dict) or str(geo.get("id")) != str(key):
            fail(f"seat-geometry.json entry {key!r} is missing or carries a different id")
        if not isinstance(geo.get("rect"), list) or len(geo["rect"]) != 4:
            fail(f"seat-geometry.json {key} rect is not [x, y, w, h]")
        if not isinstance(geo.get("image"), list) or len(geo["image"]) != 2:
            fail(f"seat-geometry.json {key} image is not [width, height]")
    missing = [sid for sid in ids if sid not in rendered]
    if missing:
        fail(f"no Godot render for seats: {', '.join(missing)}")
    for sid in ids:
        geo = geo_seats.get(sid)
        rec = rendered.get(sid)
        if not geo or not rec:
            continue
        if rec.get("error"):
            fail(f"{sid}: Godot render failed: {rec.get('error')}", sid)
            continue
        if (
            not isinstance(rec.get("rect"), list)
            or len(rec["rect"]) != 4
            or not isinstance(rec.get("crop"), list)
            or len(rec["crop"]) != 4
        ):
            fail(f"{sid}: seat-render.json rect/crop is not [x, y, w, h]", sid)
            continue
        scene_path = seq_dir / f"{sid}.png"
        sprite_path = seq_dir / f"{sid}.sprite.png"
        if not scene_path.exists() or not sprite_path.exists():
            fail(f"{sid}: rendered crops are missing ({scene_path.name}, {sprite_path.name})", sid)
            continue
        check_one(geo, rec, Image.open(scene_path).convert("RGBA"), Image.open(sprite_path).convert("RGBA"), args.preview_dir)
    if not args.only:
        have = {str(g.get("location")) for g in geo_seats.values()}
        for loc in ["office", "home", "cafe", "school", "bus", "gym", "trail", "town"]:
            if loc not in have:
                fail(f"no seats catalogued for {loc}")
    if not FAIL:
        print(
            f"PASS: {len(ids)} seats, seat-surface, visible torso"
            + ("/legs" if any(legs_required(geo_seats[sid]) for sid in ids) else "")
            + ", occlusion and furniture-derived facing checks ok"
        )
        return 0
    print(f"FAIL: {len(FAIL)} problems on {len(FAIL_IDS)} seats: {', '.join(FAIL_IDS)}")
    return 1


if __name__ == "__main__":
    raise SystemExit(main())
