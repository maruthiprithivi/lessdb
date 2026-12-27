#!/usr/bin/env python3
"""G12 profile hair-coverage check for Lin's no-cap plains.

The reviewer inspects temple and forehead coverage, hairline shape, and
curl texture against the accepted front frames — not cap-palette absence.

Authority is Lin's plain, no-gear standing front frames (lin_plain_0..3).
The seated-front sheet frame lin_plain_seat_0 still shows the teal cap, so
it is not used as the ratio reference. Ratios from the standing fronts are
applied to the four side-profile plains, and to Lin's head in the rendered
home 22:00 and café 18:30 scenes. The render check samples the dest rect and
native character pass Godot exported for that draw (outfit-state.json), so it
repeats no seat placement or draw-scale math.

The sprite-file check must FAIL on the f423a7e skullcap plains and PASS on
the painted plains. The render check must FAIL on the gallery-step3-a3
home/café views at c9a2484 (stale import of those plains) and PASS once
the same path draws the current PNGs.
"""
from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

from PIL import Image

ROOT = Path(__file__).resolve().parents[1]
CHAR_DIR = ROOT / "assets/game/characters"

FRONT_STANDING = [
    "lin_plain_0.png",
    "lin_plain_1.png",
    "lin_plain_2.png",
    "lin_plain_3.png",
]
FRONT_SEATED = [
    "lin_plain_seat_0.png",
    "lin_plain_seat_1.png",
    "lin_plain_seat_2.png",
    "lin_plain_seat_3.png",
]
BACK = [
    "lin_plain_back_0.png",
    "lin_plain_back_1.png",
]
PROFILES = [
    ("lin_plain_seat_e.png", "e"),
    ("lin_plain_seat_w.png", "w"),
    ("lin_plain_type_e.png", "e"),
    ("lin_plain_type_w.png", "w"),
]

# Coverage in the forward/center crown-to-eye slab must be at least this
# fraction of the weakest accepted seated-front frame.
MIN_COVER_OF_REF = 0.90
# Bare-skin fraction in that slab may not exceed this multiple of the
# highest accepted front-frame fraction.
MAX_SKIN_OF_REF = 1.25
# A hard vertical hair/skin wall (rows) with no hair in front of it.
MAX_WALL_RUN = 4
# Curl-highlight pixels / slab silhouette, as a floor vs seated fronts.
MIN_CURL_OF_REF = 0.70

Y_LIM = 80


def classify(p: tuple[int, int, int, int]) -> str:
    r, g, b, a = p
    if a < 32:
        return "empty"
    if r <= 120 and g <= 90 and b <= 90 and a >= 160 and (r + g + b) <= 220:
        if r + g + b <= 30:
            return "outline"
        if g > r + 15 and b > r + 10:
            return "teal"
        return "hair"
    if r >= 180 and 80 <= g <= 200 and 40 <= b <= 160 and r > g + 20 and r > b + 40:
        return "skin"
    return "other"


def is_dark(p: tuple[int, int, int, int]) -> bool:
    r, g, b, a = p
    return a >= 160 and r <= 40 and g <= 35 and b <= 35


def is_white(p: tuple[int, int, int, int]) -> bool:
    r, g, b, a = p
    return a >= 160 and r >= 200 and g >= 200 and b >= 200


def luma(p: tuple[int, int, int, int]) -> float:
    r, g, b, _a = p
    return 0.3 * r + 0.59 * g + 0.11 * b


def grid(im: Image.Image) -> list[list[str]]:
    w, _h = im.size
    return [[classify(im.getpixel((x, y))) for x in range(w)] for y in range(Y_LIM)]


def head_box(cls: list[list[str]]) -> tuple[int, int, int, int] | None:
    pts = [
        (x, y)
        for y in range(Y_LIM)
        for x in range(len(cls[0]))
        if cls[y][x] in ("hair", "skin", "outline")
    ]
    if not pts:
        return None
    xs = [x for x, _y in pts]
    ys = [y for _x, y in pts]
    return min(xs), min(ys), max(xs), max(ys)


def eye_y(im: Image.Image, cls: list[list[str]], x0: int, x1: int, y_top: int, y_bot: int) -> int | None:
    """Row of the eye: dark or white pixels that sit in the face (skin neighbours)."""
    w = im.size[0]
    cands: list[int] = []
    for y in range(y_top + 8, min(y_bot + 8, Y_LIM)):
        for x in range(x0, x1 + 1):
            p = im.getpixel((x, y))
            if not (is_dark(p) or is_white(p)):
                continue
            skin_n = 0
            for dy in range(-2, 3):
                for dx in range(-2, 3):
                    xx, yy = x + dx, y + dy
                    if 0 <= xx < w and 0 <= yy < Y_LIM and cls[yy][xx] == "skin":
                        skin_n += 1
            if skin_n >= 2:
                cands.append(y)
    if not cands:
        return None
    cands.sort()
    return cands[len(cands) // 2]


def forward_band(x0: int, x1: int, facing: str) -> tuple[int, int]:
    mid = (x0 + x1) / 2
    if facing == "e":
        return int(mid), x1
    if facing == "w":
        return x0, int(mid)
    # Front / back: central half, excluding hanging side curls.
    return int(x0 + (x1 - x0) * 0.25), int(x0 + (x1 - x0) * 0.75)


def measure(path: Path, facing: str) -> dict:
    im = Image.open(path).convert("RGBA")
    if im.size != (96, 112):
        return {"file": path.name, "error": f"size {im.size} != 96x112"}
    cls = grid(im)
    box = head_box(cls)
    if box is None:
        return {"file": path.name, "error": "no head silhouette"}
    x0, y_top, x1, _y1 = box
    y_bot = min(Y_LIM - 1, y_top + 45)
    ey = eye_y(im, cls, x0, x1, y_top, y_bot)
    fx0, fx1 = forward_band(x0, x1, facing)
    rec: dict = {
        "file": path.name,
        "facing": facing,
        "y_top": y_top,
        "eye_y": ey,
        "fwd": [fx0, fx1],
        "issues": [],
    }
    if ey is None:
        # Back views have no face. Skull must still be hair, not bare skin.
        hair = skin = sil = 0
        for y in range(y_top, y_bot + 1):
            for x in range(x0, x1 + 1):
                k = cls[y][x]
                if k == "empty":
                    continue
                sil += 1
                if k in ("hair", "outline"):
                    hair += 1
                elif k == "skin":
                    skin += 1
        rec.update({
            "has_face": False,
            "cover": hair / sil if sil else 0.0,
            "skin_frac": skin / sil if sil else 0.0,
            "curl_frac": 0.0,
            "wall_run": 0,
            "sil": sil,
            "hair": hair,
            "skin": skin,
        })
        return rec

    hair = skin = sil = hi = 0
    for y in range(y_top, ey):
        for x in range(fx0, fx1 + 1):
            k = cls[y][x]
            if k == "empty":
                continue
            sil += 1
            if k in ("hair", "outline"):
                hair += 1
                if luma(im.getpixel((x, y))) >= 42:
                    hi += 1
            elif k == "skin":
                skin += 1

    max_run = 0
    for x in range(x0, x1):
        run = 0
        for y in range(y_top, ey + 1):
            a, b = cls[y][x], cls[y][x + 1]
            if facing == "e":
                wall = a in ("hair", "outline") and b == "skin"
                if wall:
                    wall = not any(cls[y][xx] == "hair" for xx in range(x + 2, x1 + 1))
            elif facing == "w":
                wall = a == "skin" and b in ("hair", "outline")
                if wall:
                    wall = not any(cls[y][xx] == "hair" for xx in range(x0, x))
            else:
                wall = False
            run = run + 1 if wall else 0
            if run > max_run:
                max_run = run

    rec.update({
        "has_face": True,
        "cover": hair / sil if sil else 0.0,
        "skin_frac": skin / sil if sil else 0.0,
        "curl_frac": hi / sil if sil else 0.0,
        "wall_run": max_run,
        "sil": sil,
        "hair": hair,
        "skin": skin,
        "highlights": hi,
        "span": ey - y_top,
    })
    return rec


def judge(rec: dict, ref: dict, kind: str) -> dict:
    issues: list[str] = []
    if rec.get("error"):
        issues.append(rec["error"])
        rec["issues"] = issues
        rec["ok"] = False
        return rec
    if kind == "back":
        if rec["skin_frac"] > 0.05:
            issues.append(f"back skull has skin_frac={rec['skin_frac']:.3f} (expected hair coverage)")
        if rec["cover"] < 0.80:
            issues.append(f"back skull cover={rec['cover']:.3f} < 0.80")
        rec["issues"] = issues
        rec["ok"] = not issues
        return rec

    # Profiles are judged against seated-front ratios; fronts against their own group.
    min_cover = MIN_COVER_OF_REF * ref["min_cover"]
    max_skin = MAX_SKIN_OF_REF * ref["max_skin"]
    min_curl = MIN_CURL_OF_REF * ref["min_curl"]
    rec["thresholds"] = {
        "min_cover": min_cover,
        "max_skin": max_skin,
        "min_curl": min_curl,
        "max_wall": MAX_WALL_RUN,
        "ref_min_cover": ref["min_cover"],
        "ref_max_skin": ref["max_skin"],
        "ref_min_curl": ref["min_curl"],
    }
    if rec["cover"] < min_cover:
        issues.append(
            f"forehead/temple hair cover={rec['cover']:.3f} < {min_cover:.3f} "
            f"({MIN_COVER_OF_REF:.0%} of front min {ref['min_cover']:.3f})"
        )
    if rec["skin_frac"] > max_skin:
        issues.append(
            f"bare skin in skull region skin_frac={rec['skin_frac']:.3f} > {max_skin:.3f} "
            f"({MAX_SKIN_OF_REF:.0%} of front max {ref['max_skin']:.3f})"
        )
    if rec.get("has_face") and rec["wall_run"] > MAX_WALL_RUN:
        issues.append(
            f"hard vertical hairline wall_run={rec['wall_run']} > {MAX_WALL_RUN}"
        )
    if rec.get("has_face") and rec["curl_frac"] < min_curl:
        issues.append(
            f"curl-highlight fraction={rec['curl_frac']:.3f} < {min_curl:.3f} "
            f"({MIN_CURL_OF_REF:.0%} of front min {ref['min_curl']:.3f})"
        )
    rec["issues"] = issues
    rec["ok"] = not issues
    return rec


def ref_from(rows: list[dict]) -> dict:
    covers = [r["cover"] for r in rows]
    skins = [r["skin_frac"] for r in rows]
    curls = [r["curl_frac"] for r in rows if r.get("has_face")]
    return {
        "min_cover": min(covers),
        "max_skin": max(skins),
        "min_curl": min(curls) if curls else 0.0,
        "n": len(rows),
    }



# --- Rendered-scene check -------------------------------------------------

# The two review scenes review inspects. The seat id and frame are the ones
# review pinned. The drawn frame, dest rect, flip and native character pass
# come from Godot's attire capture (outfit-state.json); nothing here rebuilds
# InteriorView's feet/scale/hip placement or the frame choice.
RENDER_CASES = [
    {
        "id": "lin-home-2200",
        "seat_id": "home.dining.west",
        "facing": "e",
        "frame": "lin_plain_seat_e.png",
        "views": ["lin-home-2200/view.png", "lin-home-2200-view.png"],
    },
    {
        "id": "lin-cafe-study-1830",
        "seat_id": "cafe.table2.right",
        "facing": "w",
        "frame": "lin_plain_seat_w.png",
        "views": ["lin-cafe-study-1830/view.png", "lin-cafe-study-1830-view.png"],
    },
]

SPRITE_SIZE = (96, 112)


def _find_view(root: Path, names: list[str]) -> Path | None:
    for n in names:
        p = root / n
        if p.is_file():
            return p
    return None


def _load_outfit_state(root: Path) -> tuple[dict, str | None]:
    """Godot's attire capture record: resolved frame, seat and draw rect."""
    path = root / "outfit-state.json"
    if not path.is_file():
        return {}, f"missing {path}"
    try:
        data = json.loads(path.read_text())
    except (OSError, ValueError) as exc:
        return {}, f"cannot read {path}: {exc}"
    cases = data.get("cases") if isinstance(data, dict) else None
    if not isinstance(cases, dict):
        return {}, f"{path} has no cases object"
    return cases, None


def _record_png(rec: dict, key: str, base: Path) -> Path | None:
    rel = rec.get(key)
    if not isinstance(rel, str) or not rel:
        return None
    path = Path(rel)
    return path if path.is_absolute() else base / path


def _frame_name(value: str) -> str:
    return value[:-4] if value.endswith(".png") else value


def _error_rec(case_id: str, why: str) -> dict:
    return {
        "file": case_id,
        "error": why,
        "issues": [why],
        "ok": False,
        "cover": 0, "skin_frac": 0, "curl_frac": 0, "wall_run": 0, "sil": 0, "eye_y": None,
    }


def extract_head_from_view(view: Image.Image, rect: tuple[float, float, float, float],
                           alpha: Image.Image, flip: bool) -> Image.Image:
    """Sample the sprite dest from a Godot interior view.

    `rect` is the dest the draw used (outfit-state.json), so no hip, feet or
    scale math is repeated here. Alpha comes from the native-size character
    pass of the same draw, mirrored when the draw flipped the texture. The
    -1 west pixel snap stays because the dest x origin lands on a half-pixel
    at this scale; without it the café head is sampled one texel off and the
    wall-run metric flickers.
    """
    view_rgb = view.convert("RGB")
    pix = view_rgb.load()
    vw, vh = view_rgb.size
    x0, y0, w, h = rect
    sx_scale = w / SPRITE_SIZE[0]
    sy_scale = h / SPRITE_SIZE[1]
    out = Image.new("RGBA", SPRITE_SIZE, (0, 0, 0, 0))
    for sy in range(SPRITE_SIZE[1]):
        for sx in range(SPRITE_SIZE[0]):
            vx = int(round(x0 - 1 + (sx + 0.5) * sx_scale))
            vy = int(round(y0 + (sy + 0.5) * sy_scale))
            asx = SPRITE_SIZE[0] - 1 - sx if flip else sx
            sa = alpha.getpixel((asx, sy))[3]
            if 0 <= vx < vw and 0 <= vy < vh:
                r, g, b = pix[vx, vy]
                out.putpixel((sx, sy), (r, g, b, sa))
    return out


def measure_render_case(view_path: Path, case: dict, rec: dict | None,
                        base: Path, scratch: Path) -> dict:
    cid = case["id"]
    if rec is None:
        return _error_rec(cid, "no case record in outfit-state.json")
    seat = rec.get("seat_id")
    if not isinstance(seat, str) or seat != case["seat_id"]:
        return _error_rec(cid, f"seat_id {seat!r} != pinned {case['seat_id']}")
    frame = rec.get("frame")
    if not isinstance(frame, str) or not frame:
        return _error_rec(cid, "outfit-state.json record has no drawn frame")
    if _frame_name(frame) != _frame_name(case["frame"]):
        return _error_rec(cid, f"drawn frame {frame} != pinned {case['frame']}")
    rect = rec.get("rect")
    if not isinstance(rect, list) or len(rect) != 4:
        return _error_rec(cid, "outfit-state.json record has no rect")
    try:
        r = tuple(float(v) for v in rect)
    except (TypeError, ValueError):
        return _error_rec(cid, f"rect {rect!r} is not four numbers")
    if r[2] <= 0.0 or r[3] <= 0.0:
        return _error_rec(cid, f"rect {list(r)} has no drawable size")
    alpha_path = _record_png(rec, "character_png", base)
    if alpha_path is None:
        return _error_rec(cid, "no character_png of the drawn texture")
    if not alpha_path.is_file():
        return _error_rec(cid, f"missing character_png {alpha_path}")
    alpha = Image.open(alpha_path).convert("RGBA")
    if alpha.size != SPRITE_SIZE:
        return _error_rec(cid, f"character_png size {alpha.size} != {SPRITE_SIZE}")
    if alpha.getchannel("A").getextrema()[1] < 32:
        return _error_rec(cid, "character_png alpha is empty")
    view = Image.open(view_path).convert("RGB")
    head = extract_head_from_view(view, r, alpha, bool(rec.get("flip", False)))
    scratch.parent.mkdir(parents=True, exist_ok=True)
    head.save(scratch)
    m = measure(scratch, case["facing"])
    m["file"] = f"{cid} ({view_path.name}, {frame} @ {seat} rect={list(r)})"
    m["view"] = str(view_path)
    m["frame"] = frame
    m["seat_id"] = seat
    return m


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--dir", default=str(CHAR_DIR), help="character PNG directory")
    ap.add_argument("--renders", default="", help="Godot attire capture dir (outfit-state.json, view.png, character.png)")
    ap.add_argument("--renders-only", action="store_true", help="skip the on-disk sprite-file check")
    ap.add_argument("--scratch", default="/tmp/lin-hair-render-heads", help="where to write extracted 96x112 heads")
    args = ap.parse_args()
    if args.renders_only and not args.renders:
        print("FAIL: --renders-only needs a --renders capture directory (no render inputs to measure)")
        return 1
    char = Path(args.dir)

    def load(name: str, facing: str) -> dict:
        return measure(char / name, facing)

    standing = [load(n, "front") for n in FRONT_STANDING]
    seated = [load(n, "front") for n in FRONT_SEATED]
    backs = [load(n, "front") for n in BACK]
    profiles = [load(n, f) for n, f in PROFILES]
    # Profiles (and rendered heads) are judged against the plain, no-gear
    # standing fronts. lin_plain_seat_0 still shows the cap in the sheet.
    ref_front = ref_from(standing)
    ref_seated = ref_from(seated)

    print("Lin profile hair-coverage check")
    print(f"dir: {char}")
    print(
        "plain no-gear front reference (standing lin_plain_0..3): "
        f"min_cover={ref_front['min_cover']:.3f} max_skin={ref_front['max_skin']:.3f} "
        f"min_curl={ref_front['min_curl']:.3f}"
    )
    print()

    fails: list[str] = []
    n = 0

    def show(kind: str, rec: dict, ref: dict | None) -> None:
        nonlocal n
        n += 1
        if ref is not None and kind != "back":
            judge(rec, ref, kind)
        else:
            judge(rec, {"min_cover": 0, "max_skin": 1, "min_curl": 0}, kind)
        tag = "PASS" if rec["ok"] else "FAIL"
        extra = (
            f"cover={rec.get('cover', 0):.3f} skin={rec.get('skin_frac', 0):.3f} "
            f"curl={rec.get('curl_frac', 0):.3f} wall={rec.get('wall_run', 0)} "
            f"eye_y={rec.get('eye_y')} sil={rec.get('sil')}"
        )
        print(f"[{tag}] {kind:8s} {rec['file']:22s} {extra}")
        for iss in rec["issues"]:
            print(f"       - {iss}")
            fails.append(f"{rec['file']}: {iss}")

    if not args.renders_only:
        for rec in standing:
            show("standing", rec, ref_front)
        for rec in seated:
            # Still measured, but not used as the profile authority.
            show("seated", rec, ref_seated)
        for rec in backs:
            show("back", rec, None)
        for rec in profiles:
            show("profile", rec, ref_front)
        print()

    render_recs: list[dict] = []
    if args.renders:
        rend = Path(args.renders)
        print(f"rendered scenes: {rend}")
        records, state_err = _load_outfit_state(rend)
        scratch_root = Path(args.scratch)
        for case in RENDER_CASES:
            view = _find_view(rend, case["views"])
            if state_err:
                rec = _error_rec(case["id"], state_err)
            elif view is None:
                rec = _error_rec(case["id"], f"missing view, tried {case['views']} under {rend}")
            else:
                rec = measure_render_case(
                    view, case, records.get(case["id"]), rend,
                    scratch_root / f"{case['id']}.png",
                )
            render_recs.append(rec)
            show("render", rec, ref_front)
        print()

    if fails:
        profile_fails = [r for r in profiles if not r.get("ok", False)] if not args.renders_only else []
        render_fails = [r for r in render_recs if not r.get("ok", False)]
        print(
            f"FAIL: {len(fails)} issue(s); "
            + (f"profile failed={len(profile_fails)}/4, " if not args.renders_only else "")
            + (f"render failed={len(render_fails)}/{len(render_recs)}" if render_recs else "no renders")
        )
        return 1
    if args.renders and not render_recs:
        print("FAIL: --renders given but no cases were checked")
        return 1
    bits = []
    if not args.renders_only:
        bits.append(f"{n - len(render_recs)} sprite frames")
    if render_recs:
        bits.append(f"{len(render_recs)} rendered scenes")
    print(f"PASS: {' and '.join(bits)} meet hair-coverage ratios from the plain no-gear front frames")
    return 0


if __name__ == "__main__":
    sys.exit(main())
