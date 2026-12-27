#!/usr/bin/env python3
"""BL-0192: derive the townsfolk (background citizens) and the cyclists from the
resident art, so every character shares one design system.

Nothing here is drawn freehand: each new figure is a head from one resident
frame on the body of another (aligned at the neck row), with hair and garment
colours remapped onto colour ramps taken from other residents' art by
luminance rank.  Shading, outline and pixel density therefore come straight
from the majority art, and every colour is a colour the residents already use.
The bicycle is pixel art built to the same rules (1 px dark outline, ramps
from the resident palette) at the same pixel scale.

Writes assets/game/characters/townsfolk/<name>_{0,1,2,back_0,back_1}.png,
cyclist_<a|b>_{0,1}.png and townsfolk/manifest.json.  Deterministic.
"""
from __future__ import annotations

import colorsys
import json
import sys
from pathlib import Path

import numpy as np
from PIL import Image
from scipy import ndimage

sys.path.insert(0, str(Path(__file__).resolve().parent))
import charsys as cs  # noqa: E402

SRC = cs.CHAR_DIR
OUT = cs.CHAR_DIR / "townsfolk"
OUTLINE = np.array([19, 10, 19, 255], np.uint8)  # median resident outline colour

FRAMES = ["0", "1", "2", "back_0", "back_1"]
# Resident bases: frame-name prefix for front frames and for back frames.
BASES = {
    "maya": ("maya_plain", "maya_plain"),
    "maya_apron": ("maya", "maya"),
    "sam": ("sam_free", "sam"),
    "lin": ("lin_plain", "lin_plain"),
    "ama": ("ama_free", "ama"),
    "bo": ("bo_plain", "bo_plain"),
}
SIDE = {"maya": "maya_plain_seat_e", "sam": "sam_seat_e", "lin": "lin_plain_seat_e", "ama": "ama_seat_e",
        "bo": "bo_plain_seat_e"}


def frame_name(base: str, fr: str) -> str:
    front, back = BASES[base]
    return f"{back}_{fr}" if fr.startswith("back") else f"{front}_{fr}"


def load(name: str) -> np.ndarray:
    return cs.load_rgba(SRC / f"{name}.png")


def hsv(a: np.ndarray) -> np.ndarray:
    rgb = a[..., :3].reshape(-1, 3) / 255.0
    out = np.array([colorsys.rgb_to_hsv(*p) for p in rgb]).reshape(a.shape[0], a.shape[1], 3)
    out[..., 0] *= 360
    return out


# ---- region masks ----------------------------------------------------------
def rows_mask(a: np.ndarray, lo: int, hi: int) -> np.ndarray:
    m = np.zeros(a.shape[:2], bool)
    m[max(0, lo):max(0, hi)] = True
    return m


def big_parts(mask: np.ndarray, min_area: int) -> np.ndarray:
    lab, n = ndimage.label(mask)
    out = np.zeros_like(mask)
    for i in range(1, n + 1):
        part = lab == i
        if part.sum() >= min_area:
            out |= part
    return out


def inner_solid(a: np.ndarray) -> np.ndarray:
    solid = cs.solid_mask(a)
    return solid & ~cs.boundary(solid)


def hair_mask(a: np.ndarray, kind: str, neck: int) -> np.ndarray:
    H = hsv(a)
    head = rows_mask(a, 0, neck + 1) & inner_solid(a)
    L = cs.luma(a[..., :3])
    if kind == "dark":
        m = head & (L >= 20) & (L < 95) & (H[..., 1] < 0.75)
    elif kind == "ginger":
        m = head & (H[..., 0] < 32) & (H[..., 1] > 0.62) & (H[..., 2] > 0.42)
    elif kind == "grey":
        m = head & (H[..., 1] < 0.16) & (L > 70) & (L < 235)
    else:
        raise ValueError(kind)
    return big_parts(m, 30)


GARMENTS = {
    "sam": {"top": lambda H, L: (H[..., 0] >= 225) & (H[..., 0] <= 320) & (H[..., 1] > 0.12) & (H[..., 2] > 0.3)},
    "bo": {"top": lambda H, L: (H[..., 0] >= 34) & (H[..., 0] <= 62) & (H[..., 1] > 0.5)},
    "lin": {"top": lambda H, L: (H[..., 0] >= 150) & (H[..., 0] <= 225) & (H[..., 1] > 0.2)},
    "ama": {"top": lambda H, L: (H[..., 0] >= 250) & (H[..., 0] <= 310) & (H[..., 1] > 0.1),
            "bottom": lambda H, L: (H[..., 0] >= 30) & (H[..., 0] <= 62) & (H[..., 1] > 0.42)},
    "maya": {"top": lambda H, L: (H[..., 1] < 0.2) & (L > 150)},
    "maya_apron": {"top": lambda H, L: (H[..., 0] <= 32) & (H[..., 1] > 0.55) & (H[..., 2] < 0.8)},
}


def garment_mask(a: np.ndarray, base: str, part: str, neck: int) -> np.ndarray:
    H = hsv(a)
    L = cs.luma(a[..., :3])
    solid = cs.solid_mask(a)
    body = rows_mask(a, neck - 1, a.shape[0]) & inner_solid(a)
    b = cs.bbox(solid)
    if base == "ama" and part == "bottom":
        body &= rows_mask(a, b[1] + int(0.68 * (b[3] - b[1])), a.shape[0])
    elif part == "top":
        # Tops stop at the hip line; shoes and socks keep their own colours.
        body &= rows_mask(a, 0, b[1] + int(0.74 * (b[3] - b[1])))
    return big_parts(body & GARMENTS[base][part](H, L), 12)


def cap_mask(a: np.ndarray, neck: int) -> np.ndarray:
    H = hsv(a)
    cap = (H[..., 0] >= 195) & (H[..., 0] <= 245) & (H[..., 1] > 0.3)
    return big_parts(rows_mask(a, 0, neck) & inner_solid(a) & cap, 20)


# ---- colour ramps (donors are resident garments / hair) --------------------
DONOR_BASE = {"maya_plain_0": "maya", "maya_0": "maya_apron", "sam_free_0": "sam", "lin_plain_0": "lin",
              "ama_free_0": "ama", "bo_plain_0": "bo"}


def ramp_from(name: str, kind: str, part: str) -> np.ndarray:
    a = load(name)
    neck = cs.neck_row(a)
    if kind == "hair":
        m = hair_mask(a, part, neck)
    elif kind == "cap":
        m = cap_mask(a, neck)
    else:
        m = garment_mask(a, DONOR_BASE[name], part, neck)
    px = a[..., :3][m]
    return px[np.argsort(cs.luma(px), kind="stable")]


def remap(a: np.ndarray, mask: np.ndarray, ramp: np.ndarray) -> None:
    """Replace mask pixels with ramp colours of the same luminance rank."""
    if not mask.any() or len(ramp) == 0:
        return
    L = cs.luma(a[..., :3][mask])
    ranks = np.argsort(np.argsort(L, kind="stable"), kind="stable") / max(1, mask.sum() - 1)
    idx = np.clip((ranks * (len(ramp) - 1)).round().astype(int), 0, len(ramp) - 1)
    a[..., :3][mask] = ramp[idx]


# ---- head swap -------------------------------------------------------------
def center_x(a: np.ndarray, y: int) -> float:
    xs = np.where(a[y, :, 3] >= cs.ALPHA_SOLID)[0]
    return (xs.min() + xs.max()) / 2.0


def head_swap(head: np.ndarray, body: np.ndarray, side: bool = False, clamp: bool = True) -> np.ndarray:
    nh, nb = cs.neck_row(head), cs.neck_row(body)
    out = np.zeros_like(body)
    out[nb:] = body[nb:]
    # Keep the crown-to-feet height on the template (head top ~row 6, feet row
    # 110): the neck seam may move the head by at most 2 px; beyond that the
    # head overlaps the collar instead of stretching the figure.
    dy = int(np.clip(nb - nh, -2, 2)) if clamp else int(nb - nh)
    if side:
        # Profile frames: align the back of the neck (leftmost solid pixel).
        xh = np.where(head[nh, :, 3] >= cs.ALPHA_SOLID)[0].min()
        xb = np.where(body[nb, :, 3] >= cs.ALPHA_SOLID)[0].min()
        dx = int(xb - xh)
    else:
        dx = int(round(center_x(body, nb) - center_x(head, nh)))
    h = np.zeros_like(head)
    h[:nh + 1] = head[:nh + 1]
    h = _shift(h, dy, dx)
    m = h[..., 3] >= cs.ALPHA_SOLID
    out[m] = h[m]
    # When the clamp lifts the head (template neck lower than the donor's), the
    # rows between the head's neck and the body's collar would be empty and the
    # head would float.  Extend the neck row straight down to meet the collar.
    hb = nh + dy
    if hb < nb - 1:
        neck = _shift(head, dy, dx)[hb]
        nm = neck[:, 3] >= cs.ALPHA_SOLID
        for y in range(hb + 1, nb):
            fill = nm & (out[y, :, 3] < cs.ALPHA_SOLID)
            out[y, fill] = neck[fill]
    _seal_seam(out, nb)
    return out


def _seal_seam(img: np.ndarray, row: int) -> None:
    """The neck cut can leave fill colour on the silhouette edge; close it with
    the resident outline so the 1 px dark contour stays unbroken."""
    solid = cs.solid_mask(img)
    edge = cs.boundary(solid) & rows_mask(img, row - 3, row + 4)
    light = edge & (cs.luma(img[..., :3]) >= 60)
    img[light] = OUTLINE


def _shift(img: np.ndarray, dy: int, dx: int) -> np.ndarray:
    """Translate without wrap-around (pixels pushed off the frame are dropped)."""
    out = np.zeros_like(img)
    H, W = img.shape[:2]
    ys, yd = (slice(0, H - dy), slice(dy, H)) if dy >= 0 else (slice(-dy, H), slice(0, H + dy))
    xs, xd = (slice(0, W - dx), slice(dx, W)) if dx >= 0 else (slice(-dx, W), slice(0, W + dx))
    out[yd, xd] = img[ys, xs]
    return out


HAIR_DONORS = {"black": ("maya_plain_0", "dark"), "brown": ("lin_plain_0", "dark"),
               "ginger": ("bo_plain_0", "ginger"), "grey": ("ama_free_0", "grey")}
GARMENT_DONORS = {
    "teal": ("lin_plain_0", "garment", "top"), "purple": ("sam_free_0", "garment", "top"),
    "yellow": ("bo_plain_0", "garment", "top"), "lavender": ("ama_free_0", "garment", "top"),
    "mustard": ("ama_free_0", "garment", "bottom"), "cream": ("maya_plain_0", "garment", "top"),
    "rust": ("maya_0", "garment", "top"), "navy": ("bo_plain_0", "cap", "cap"),
}
HEAD_HAIR_KIND = {"maya": "dark", "sam": "dark", "lin": "dark", "ama": "grey", "bo": "ginger"}

# Role-led attire for agentd background_characters() (name, occupation).
TOWNSFOLK = [
    {"id": "citizen-01", "name": "nora", "role": "Teacher", "head": "maya", "body": "ama",
     "hair": "brown", "garments": {"top": "teal"}, "note": "teal cardigan, slacks"},
    {"id": "citizen-02", "name": "ishaan", "role": "Courier", "head": "bo", "body": "sam",
     "hair": "black", "cap": "rust", "garments": {"top": "yellow"}, "note": "hi-vis yellow jacket, rust courier cap"},
    {"id": "citizen-03", "name": "mei", "role": "Nurse", "head": "lin", "body": "maya",
     "hair": "black", "garments": {"top": "teal"}, "note": "teal scrubs top"},
    {"id": "citizen-04", "name": "ravi", "role": "Mechanic", "head": "sam", "body": "bo",
     "hair": "grey", "garments": {"top": "navy"}, "note": "navy work jacket"},
    {"id": "citizen-05", "name": "sofia", "role": "Designer", "head": "maya", "body": "lin",
     "hair": "ginger", "garments": {"top": "purple"}, "note": "purple jacket"},
    {"id": "citizen-06", "name": "theo", "role": "Student", "head": "bo", "body": "lin",
     "hair": "brown", "cap": "teal", "garments": {"top": "rust"}, "note": "rust jacket, backpack strap, teal cap"},
    {"id": "citizen-07", "name": "june", "role": "Shopkeeper", "head": "maya", "body": "ama",
     "hair": "grey", "garments": {"top": "rust", "bottom": "purple"},
     "note": "rust cardigan; no apron away from the counter (BL-0148 attire rule)"},
    {"id": "citizen-08", "name": "arun", "role": "Gardener", "head": "lin", "body": "ama",
     "hair": "grey", "garments": {"top": "mustard", "bottom": "purple"}, "note": "mustard work cardigan"},
]
CYCLISTS = [
    {"name": "cyclist_a", "traffic": "bike-01", "head": "bo", "body": "sam", "hair": "black", "cap": "cream", "hair_fill": True, "hair_tones": 4,
     "garments": {"top": "teal"}, "trousers": "navy", "frame": "rust",
     "note": "commuter: Bo's front head with a cream helmet over black hair, teal jacket, rust bike"},
    {"name": "cyclist_b", "traffic": "bike-02", "head": "ama", "body": "lin", "hair": "ginger", "hair_fill": True, "hair_tones": 4,
     "garments": {"top": "purple"}, "trousers": "mustard", "frame": "teal",
     "note": "Ama's front head (glasses) with ginger hair, purple top, teal bike"},
]


def remap_cel(a: np.ndarray, mask: np.ndarray, ramp: np.ndarray, tones: int) -> None:
    """Cel-shaded recolour: smooth the source luminance (3x3 median inside the
    mask) so strands merge into clumps, then map luminance quantiles onto
    `tones` flat colours picked from the donor ramp (the 2-4 tone hair the
    residents use, instead of a per-pixel rank map that keeps source noise)."""
    if not mask.any() or len(ramp) == 0:
        return
    L = cs.luma(a[..., :3]).astype(float)
    Lm = np.where(mask, L, np.nan)
    sm = ndimage.generic_filter(Lm, np.nanmedian, size=3, mode="constant", cval=np.nan)
    v = sm[mask]
    edges = np.quantile(v, np.linspace(0, 1, tones + 1)[1:-1])
    level = np.searchsorted(edges, v, side="right")
    picks = np.linspace(0.15, 0.85, tones)
    cols = np.array([ramp[int(p * (len(ramp) - 1))] for p in picks])
    a[..., :3][mask] = cols[level]


def _fill_hair(a: np.ndarray, hm: np.ndarray, kind: str) -> np.ndarray:
    """Pull stray source-hair pixels (anti-aliased strand tips the colour mask
    misses) into the hair mask when most of their neighbours are hair, so a
    recoloured head has no leftover flecks of the donor's old hair colour."""
    H = hsv(a)
    skin = (H[..., 0] >= 12) & (H[..., 0] <= 38) & (H[..., 1] > 0.3) & (H[..., 1] < 0.62) & (H[..., 2] > 0.7)
    L = cs.luma(a[..., :3])
    cand = inner_solid(a) & ~hm & ~skin & (L >= 20)
    out = hm.copy()
    if kind == "ginger":  # deep-shadow ginger strands (V < 0.42) the base mask skips
        rows = rows_mask(a, 0, cs.neck_row(a) + 2)
        out |= rows & cs.solid_mask(a) & ~skin & (H[..., 0] <= 30) & (H[..., 1] > 0.55) & (H[..., 2] > 0.2)
    for _ in range(3):
        n = ndimage.convolve(out.astype(int), np.ones((3, 3), int), mode="constant") - out
        out = out | (cand & (n >= 4))
    return out


def dress(head: np.ndarray, body: np.ndarray, spec: dict, body_base: str, ramps: dict) -> None:
    nb0 = cs.neck_row(body)
    for part, donor in spec.get("garments", {}).items():
        if part in GARMENTS[body_base]:
            remap(body, garment_mask(body, body_base, part, nb0), ramps["g:" + donor])
    nh0 = cs.neck_row(head)
    hm = hair_mask(head, HEAD_HAIR_KIND[spec["head"]], nh0)
    if spec.get("hair_fill"):
        hm = _fill_hair(head, hm, HEAD_HAIR_KIND[spec["head"]])
    if spec.get("hair_tones"):
        remap_cel(head, hm, ramps["h:" + spec["hair"]], spec["hair_tones"])
    else:
        remap(head, hm, ramps["h:" + spec["hair"]])
    if spec.get("cap"):
        remap(head, cap_mask(head, nh0), ramps["g:" + spec["cap"]])


def build_figure(spec: dict, fr: str, ramps: dict) -> np.ndarray:
    head = load(frame_name(spec["head"], fr))
    body = load(frame_name(spec["body"], fr))
    dress(head, body, spec, spec["body"], ramps)
    return head_swap(head, body)


# ---- bicycle ---------------------------------------------------------------
BIKE_W, BIKE_H = 128, 112
GROUND = 110


def _disc(cx, cy, r):
    yy, xx = np.mgrid[0:BIKE_H, 0:BIKE_W]
    return (xx - cx) ** 2 + (yy - cy) ** 2 <= r * r


def _line(mask, p0, p1, width=2):
    (x0, y0), (x1, y1) = p0, p1
    n = int(max(abs(x1 - x0), abs(y1 - y0)) * 2) + 1
    for t in np.linspace(0, 1, n):
        x, y = x0 + (x1 - x0) * t, y0 + (y1 - y0) * t
        for dx in range(width):
            for dy in range(width):
                xi, yi = int(round(x - width / 2 + 0.5 + dx)), int(round(y - width / 2 + 0.5 + dy))
                if 0 <= yi < mask.shape[0] and 0 <= xi < mask.shape[1]:
                    mask[yi, xi] = True


def outline_layer(img: np.ndarray, mask: np.ndarray, avoid=None) -> None:
    """Paint a 1 px resident-style outline around `mask` (4-neighbour ring)."""
    p = np.pad(mask, 1)
    ring = (p[:-2, 1:-1] | p[2:, 1:-1] | p[1:-1, :-2] | p[1:-1, 2:]) & ~mask
    if avoid is not None:
        ring &= ~avoid
    img[ring] = OUTLINE


def shade(ramp: np.ndarray, t: float) -> np.ndarray:
    return np.r_[ramp[int(np.clip(t, 0, 1) * (len(ramp) - 1))], 255].astype(np.uint8)


def draw_bike(frame_ramp, tyre_ramp, metal_ramp, phase: int):
    """Side-view city bike facing east, ground at row 110.  Returns
    (back layer, front layer, saddle point, grip point)."""
    back = np.zeros((BIKE_H, BIKE_W, 4), np.uint8)
    front = np.zeros_like(back)
    yy, xx = np.mgrid[0:BIKE_H, 0:BIKE_W]
    R = 12
    rear, fore = (38, GROUND - R - 1), (90, GROUND - R - 1)
    bb = (60, GROUND - R + 1)  # bottom bracket
    seat_top, head_top = (50, 87), (84, 81)
    for (cx, cy) in (rear, fore):
        tyre = _disc(cx, cy, R) & ~_disc(cx, cy, R - 3)
        rim = _disc(cx, cy, R - 3) & ~_disc(cx, cy, R - 4.2)
        spokes = np.zeros((BIKE_H, BIKE_W), bool)
        for k in range(4):
            ang = (k * np.pi / 4) + (np.pi / 8 if phase else 0)
            _line(spokes, (cx - (R - 4) * np.cos(ang), cy - (R - 4) * np.sin(ang)),
                  (cx + (R - 4) * np.cos(ang), cy + (R - 4) * np.sin(ang)), 1)
        spokes &= _disc(cx, cy, R - 4)
        hub = _disc(cx, cy, 2)
        outline_layer(back, _disc(cx, cy, R))
        back[tyre] = shade(tyre_ramp, 0.25)
        back[tyre & (yy < cy - R * 0.4)] = shade(tyre_ramp, 0.55)
        back[rim] = OUTLINE  # inner tyre line, the same dark line the residents use
        back[spokes] = shade(tyre_ramp, 0.8)
        back[hub] = shade(metal_ramp, 0.3)
        inner_ring = _disc(cx, cy, R - 3) & ~_disc(cx, cy, R - 3.6) & ~(rim | spokes | hub)
        back[inner_ring] = OUTLINE
    tubes = np.zeros((BIKE_H, BIKE_W), bool)
    for p0, p1 in [(rear, bb), (bb, seat_top), (seat_top, rear), (bb, head_top),
                   (seat_top, (head_top[0] - 2, head_top[1] + 4)), (head_top, fore)]:
        _line(tubes, p0, p1, 3)
    crank = np.zeros((BIKE_H, BIKE_W), bool)
    # Two pedal frames a quarter-turn apart, chosen so the near leg always has room
    # for a readable thigh and shin: frame 0 near pedal forward, frame 1 near pedal down.
    ang = -np.pi / 2 if phase else np.pi
    _line(crank, (bb[0] - 6 * np.cos(ang), bb[1] - 6 * np.sin(ang)), (bb[0] + 6 * np.cos(ang), bb[1] + 6 * np.sin(ang)), 2)
    ring = _disc(bb[0], bb[1], 4)
    pedal_pts = [(bb[0] - 6 * np.cos(ang), bb[1] - 6 * np.sin(ang)), (bb[0] + 6 * np.cos(ang), bb[1] + 6 * np.sin(ang))]
    pedals = np.zeros((BIKE_H, BIKE_W), bool)
    for (px, py) in pedal_pts:
        pedals[int(round(py)):int(round(py)) + 2, int(round(px)) - 2:int(round(px)) + 3] = True
    saddle = np.zeros((BIKE_H, BIKE_W), bool)
    _line(saddle, (seat_top[0] - 7, seat_top[1] - 2), (seat_top[0] + 4, seat_top[1] - 2), 3)
    bars = np.zeros((BIKE_H, BIKE_W), bool)
    _line(bars, head_top, (head_top[0] - 2, head_top[1] - 9), 2)
    _line(bars, (head_top[0] - 2, head_top[1] - 9), (head_top[0] - 8, head_top[1] - 10), 2)
    basket = np.zeros((BIKE_H, BIKE_W), bool)
    basket[head_top[1] - 7:head_top[1] + 2, head_top[0] + 3:head_top[0] + 14] = True
    fender = np.zeros((BIKE_H, BIKE_W), bool)
    for (cx, cy) in (rear, fore):
        fender |= _disc(cx, cy, R + 2) & ~_disc(cx, cy, R + 0.6) & (yy < cy - 4)
    allm = tubes | crank | ring | saddle | bars | basket | fender | pedals
    outline_layer(back, allm, avoid=None)
    back[tubes] = shade(frame_ramp, 0.55)
    back[tubes & ~np.roll(tubes, 1, 0)] = shade(frame_ramp, 0.85)   # top-edge highlight
    back[tubes & ~np.roll(tubes, -1, 0)] = shade(frame_ramp, 0.25)  # underside shadow
    back[fender] = shade(frame_ramp, 0.65)
    back[ring] = shade(metal_ramp, 0.45)
    back[crank] = shade(metal_ramp, 0.3)
    back[pedals] = shade(metal_ramp, 0.55)
    back[saddle] = shade(tyre_ramp, 0.5)
    back[basket] = shade(metal_ramp, 0.7)
    back[basket & (((xx + yy) % 3) == 0)] = shade(metal_ramp, 0.4)
    grip = np.zeros((BIKE_H, BIKE_W), bool)
    gx, gy = head_top[0] - 9, head_top[1] - 11
    grip[gy:gy + 3, gx:gx + 4] = True
    outline_layer(front, grip)
    front[grip] = shade(tyre_ramp, 0.55)
    geo = {"saddle_box": [seat_top[0] - 7, seat_top[1] - 3, seat_top[0] + 5, seat_top[1] - 1],
           "pedals": [[round(float(x), 1), round(float(y), 1)] for x, y in pedal_pts]}
    return back, front, (seat_top[0] - 2, seat_top[1] - 2), (gx + 1, gy + 1), geo


def _skin_tone(img: np.ndarray) -> np.ndarray:
    H = hsv(img)
    m = (img[..., 3] > 0) & (H[..., 0] >= 12) & (H[..., 0] <= 38) & (H[..., 1] > 0.3) & (H[..., 1] < 0.62) & (H[..., 2] > 0.7)
    px = img[..., :3][m]
    return np.median(px, 0).astype(np.uint8) if len(px) else np.array([226, 160, 120], np.uint8)


def _reach_arm(r: np.ndarray, grip, sleeve_ramp: np.ndarray, saddle) -> None:
    """Forearm from the rider's chest front to the near grip, in the jacket
    ramp with the resident outline and a skin-tone hand."""
    solid = r[..., 3] > 0
    y_sh = saddle[1] - 16
    xs = np.where(solid[y_sh])[0]
    if len(xs) == 0:
        return
    start = (float(xs.max()) - 2, float(y_sh))
    end = (float(grip[0]) - 1, float(grip[1]) + 1)
    arm = np.zeros(solid.shape, bool)
    _line(arm, start, end, 3)
    hand = np.zeros(solid.shape, bool)
    hand[int(end[1]) - 1:int(end[1]) + 2, int(end[0]) - 1:int(end[0]) + 2] = True
    p = np.pad(arm | hand, 1)
    ring = (p[:-2, 1:-1] | p[2:, 1:-1] | p[1:-1, :-2] | p[1:-1, 2:]) & ~(arm | hand) & ~solid
    r[ring] = OUTLINE
    r[arm & ~hand] = shade(sleeve_ramp, 0.55)
    r[arm & ~hand & ~np.roll(arm, -1, 0)] = shade(sleeve_ramp, 0.25)
    r[hand] = np.r_[_skin_tone(r), 255]


SEAT_FRONT = {"maya": "maya_plain_seat_0", "sam": "sam_seat_0", "lin": "lin_plain_seat_0", "ama": "ama_seat_0",
              "bo": "bo_plain_seat_0"}
RIDER_HIP = 84       # seated-front frames: rows above this are head + torso + lap hands
THIGH, SHIN = 15, 13  # leg lengths in sprite px (seated residents: hip->knee ~15, knee->sole ~20 incl. shoe)


def build_upper(spec: dict, ramps: dict) -> np.ndarray:
    """Resident front head (standing frame 0) on the resident front seated
    torso (seat_0), cut at the hips."""
    head = load(frame_name(spec["head"], "0"))
    torso = load(SEAT_FRONT[spec["body"]])
    dress(head, torso, spec, spec["body"], ramps)
    upper = head_swap(head, torso, clamp=False)  # standing head onto the seated neck
    upper[RIDER_HIP:] = 0
    return upper


def resident_shoe(body: str) -> np.ndarray:
    """The resident's own side-view shoe, cut from its side-seated frame
    (rows 99-106 below the ankle); returns an RGBA patch, toe to the right."""
    a = load(SIDE[body])
    m = cs.solid_mask(a)
    m[:99] = False
    ys, xs = np.where(m)
    patch = a[ys.min():ys.max() + 1, xs.min():xs.max() + 1].copy()
    patch[~m[ys.min():ys.max() + 1, xs.min():xs.max() + 1]] = 0
    return patch


def _knee(hip, ankle, l1, l2):
    """Two-link IK; the knee bends forward/up (toward the handlebars)."""
    hx, hy = hip
    ax, ay = ankle
    dx, dy = ax - hx, ay - hy
    d = min(np.hypot(dx, dy), l1 + l2 - 0.5)
    a = (l1 * l1 - l2 * l2 + d * d) / (2 * d)
    h = np.sqrt(max(0.0, l1 * l1 - a * a))
    ux, uy = dx / np.hypot(dx, dy), dy / np.hypot(dx, dy)
    mx, my = hx + a * ux, hy + a * uy
    k1, k2 = (mx - h * uy, my + h * ux), (mx + h * uy, my - h * ux)
    return k1 if k1[0] > k2[0] else k2


def _limb(mask_shape, p0, p1, w0, w1):
    """Tapered limb mask (capsule) from p0 (width w0) to p1 (width w1)."""
    yy, xx = np.mgrid[0:mask_shape[0], 0:mask_shape[1]]
    (x0, y0), (x1, y1) = p0, p1
    vx, vy = x1 - x0, y1 - y0
    L2 = vx * vx + vy * vy
    t = np.clip(((xx - x0) * vx + (yy - y0) * vy) / max(L2, 1e-6), 0, 1)
    dist = np.hypot(xx - (x0 + t * vx), yy - (y0 + t * vy))
    return dist <= (w0 + (w1 - w0) * t) / 2


def draw_leg(canvas, hip, pedal, trouser, shoe, far=False) -> np.ndarray:
    """One resident-style leg: thigh from the hip on the saddle forward to the
    knee, shin down to the ankle, the resident's shoe with its ball on the
    pedal.  1 px resident outline, 3-tone cel shading from the trouser ramp
    (top-edge highlight, mid, underside shadow).  Returns the leg mask."""
    H, W = canvas.shape[:2]
    sh, sw = shoe.shape[:2]
    ball = (pedal[0], pedal[1])
    # shoe placed so its sole sits on the pedal top, ball of the foot ~45% along
    ox, oy = int(round(ball[0] - 0.45 * sw)), int(round(ball[1])) - sh + 1
    ankle = (ox + 0.32 * sw, oy + 1.0)
    knee = _knee(hip, ankle, THIGH, SHIN)
    thigh = _limb((H, W), hip, knee, 8, 7)
    shin = _limb((H, W), knee, ankle, 7, 5)
    leg = thigh | shin
    # the resident shoe first; the shin is drawn over its heel so the leg enters the ankle
    sm = shoe[..., 3] >= cs.ALPHA_SOLID
    for y, x in zip(*np.where(sm)):
        ny, nx = oy + y, ox + x
        if 0 <= ny < H and 0 <= nx < W:
            px = shoe[y, x].copy()
            if far:
                px[:3] = (px[:3] * 0.66).astype(np.uint8)
            canvas[ny, nx] = px
    dark = 0.25 if far else 0.0
    ring = np.pad(leg, 1)
    ring = (ring[:-2, 1:-1] | ring[2:, 1:-1] | ring[1:-1, :-2] | ring[1:-1, 2:]) & ~leg
    canvas[ring & (canvas[..., 3] == 0)] = OUTLINE  # keep the shoe's own outline where they meet
    canvas[leg] = shade(trouser, 0.5 - dark)
    up = leg & ~np.roll(leg, 1, 0)
    canvas[up & thigh] = shade(trouser, 0.78 - dark)       # light from above on the thigh
    canvas[leg & ~np.roll(leg, -1, 0)] = shade(trouser, 0.22 - dark)  # underside shadow
    canvas[shin & ~np.roll(shin, -1, 1)] = shade(trouser, 0.3 - dark)  # back of the shin
    out = leg | ring
    sm_full = np.zeros((H, W), bool)
    ys, xs = np.where(sm)
    ok = (oy + ys >= 0) & (oy + ys < H) & (ox + xs >= 0) & (ox + xs < W)
    sm_full[oy + ys[ok], ox + xs[ok]] = True
    return out | sm_full


def build_cyclist(spec: dict, phase: int, ramps: dict, layers: dict | None = None) -> np.ndarray:
    """Rider from resident parts on the pixel-art bike, 3/4 view: resident
    front head + front seated torso sitting ON the saddle, a near leg in front
    of the bike and a far leg behind it, each running hip -> knee -> shoe on
    its own pedal (the feet follow the crank on both pedal frames)."""
    bike_back, bike_front, saddle, grip, geo = draw_bike(ramps["g:" + spec["frame"]], ramps["h:black"], ramps["h:grey"], phase)
    upper = build_upper(spec, ramps)
    um = cs.solid_mask(upper)
    # hips on the saddle: torso bottom row onto the saddle top, centred over it
    ys, xs = np.where(um)
    bottom = ys.max()
    hip_xs = np.where(um[bottom - 2])[0]
    sx0, sy0, sx1, sy1 = geo["saddle_box"]
    dx = int(round((sx0 + sx1) / 2 + 2 - (hip_xs.min() + hip_xs.max()) / 2))
    dy = int(sy0 + 1 - bottom)
    body = np.zeros((BIKE_H, BIKE_W, 4), np.uint8)
    for y, x in zip(ys, xs):
        ny, nx = y + dy, x + dx
        if 0 <= ny < BIKE_H and 0 <= nx < BIKE_W:
            body[ny, nx] = upper[y, x]
    trouser = ramps["g:" + spec["trousers"]]
    shoe = resident_shoe(spec["body"])
    hip = (float((sx0 + sx1) / 2 + 3), float(sy0 - 1))
    near, far = geo["pedals"][0], geo["pedals"][1]
    far_layer = np.zeros_like(body)
    far_mask = draw_leg(far_layer, (hip[0] - 1, hip[1]), far, trouser, shoe, far=True)
    near_layer = np.zeros_like(body)
    near_mask = draw_leg(near_layer, hip, near, trouser, shoe)
    _reach_arm(body, grip, ramps["g:" + spec["garments"]["top"]], saddle)
    canvas = np.zeros_like(body)
    fm = far_layer[..., 3] > 0
    canvas[fm] = far_layer[fm]
    bm = bike_back[..., 3] > 0
    canvas[bm] = bike_back[bm]
    tm = body[..., 3] > 0
    canvas[tm] = body[tm]
    nm = near_layer[..., 3] > 0
    canvas[nm] = near_layer[nm]
    gm = bike_front[..., 3] > 0
    canvas[gm] = bike_front[gm]
    if layers is not None:
        rider = np.zeros_like(body)
        rider[fm] = far_layer[fm]
        rider[tm] = body[tm]
        rider[nm] = near_layer[nm]
        layers["rider"] = rider
        layers["geo"] = {**geo, "near_leg_visible": True}
    return canvas


def main() -> int:
    OUT.mkdir(parents=True, exist_ok=True)
    ramps = {}
    for k, (n, kind) in HAIR_DONORS.items():
        ramps["h:" + k] = ramp_from(n, "hair", kind)
    for k, (n, kind, part) in GARMENT_DONORS.items():
        ramps["g:" + k] = ramp_from(n, kind, part)
    manifest = {"source": "tools/derive_townsfolk_sprites.py (BL-0192)", "frame": [96, 112],
                "cyclist_frame": [BIKE_W, BIKE_H], "townsfolk": {}, "cyclists": {}}
    for spec in TOWNSFOLK:
        for fr in FRAMES:
            Image.fromarray(build_figure(spec, fr, ramps)).save(OUT / f"{spec['name']}_{fr}.png")
        manifest["townsfolk"][spec["id"]] = {k: spec[k] for k in spec if k != "id"}
    (OUT / "rider").mkdir(exist_ok=True)
    for spec in CYCLISTS:
        geo = {}
        for phase in (0, 1):
            layers = {}
            Image.fromarray(build_cyclist(spec, phase, ramps, layers)).save(OUT / f"{spec['name']}_{phase}.png")
            # Rider-only layer (no bike) for the connectivity gate; not loaded by the game.
            Image.fromarray(layers["rider"]).save(OUT / "rider" / f"{spec['name']}_{phase}.png")
            geo[str(phase)] = layers["geo"]
        manifest["cyclists"][spec["traffic"]] = {**{k: spec[k] for k in spec if k != "traffic"}, "geometry": geo}
    (OUT / "manifest.json").write_text(json.dumps(manifest, indent=1) + "\n")
    print(f"[townsfolk] {len(TOWNSFOLK)} townsfolk x {len(FRAMES)} frames, {len(CYCLISTS)} cyclists x 2 frames -> {OUT}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
