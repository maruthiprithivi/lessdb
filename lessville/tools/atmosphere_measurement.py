#!/usr/bin/env python3
"""Image measurements on Town frames rendered by Godot.

Everything here reads pixels. Expected window glass and lamp positions are
derived from the location art by ``art.derive_scene_lamps``. Nothing predicts
the night grade: local light effects are the difference between the rendered
night frame and the Godot-rendered reference frame that shares the same sky and
ambient grade with lamp halos and warm window wash disabled.
"""
from __future__ import annotations

from pathlib import Path

import numpy as np
from PIL import Image

from art.derive_scene_lamps import components, dilate

SKY_BAND = (0, 0, 1536, 56)
FLAG_ROI = (748, 488, 820, 560)
# Café front + terrace, from the building footprint down to the curb
# (the published café-terrace crop). Used to catch an orphan glow that
# has no lamp sprite in the terrace itself.
CAFE_FRONT = (1180, 180, 1536, 520)
OFFICE_FACADE = (600, 140, 1060, 360)
BUILDING_Y_MAX = 420  # storeys; same cutoff the glass rectangle picker uses
# Canopy regions that shear with the wind (same boxes the Town view sways).
# Displaced leaves must not be scored as a lamp glow or window spill.
FOLIAGE_ROIS = [
    (0, 0, 170, 170),
    (360, 0, 590, 130),
    (1080, 0, 1230, 150),
    (1450, 0, 1536, 180),
    (700, 430, 790, 600),
    (900, 430, 990, 600),
    (0, 890, 1536, 1024),
    (200, 600, 340, 690),
    (1280, 360, 1360, 450),
]

def _luma_arr(rgb: np.ndarray) -> np.ndarray:
    return 0.2126 * rgb[..., 0] + 0.7152 * rgb[..., 1] + 0.0722 * rgb[..., 2]


def _sat_mean(r: float, g: float, b: float) -> float:
    mx = max(r, g, b)
    mn = min(r, g, b)
    return 0.0 if mx <= 0 else (mx - mn) / mx

def as_rgb(im: Image.Image | np.ndarray | Path) -> np.ndarray:
    if isinstance(im, Path) or isinstance(im, str):
        im = Image.open(im)
    if isinstance(im, Image.Image):
        return np.asarray(im.convert("RGB"), dtype=np.int16)
    return np.asarray(im, dtype=np.int16)


def band_stats(rgb: np.ndarray, box: tuple[int, int, int, int]) -> dict:
    x0, y0, x1, y1 = box
    h, w = rgb.shape[:2]
    x0, y0 = max(0, x0), max(0, y0)
    x1, y1 = min(w, x1), min(h, y1)
    sl = rgb[y0:y1, x0:x1]
    if sl.size == 0:
        return {"n": 0, "r": 0.0, "g": 0.0, "b": 0.0, "lum": 0.0, "warm": 0.0, "sat": 0.0}
    r = float(sl[..., 0].mean())
    g = float(sl[..., 1].mean())
    b = float(sl[..., 2].mean())
    return {
        "n": int(sl[..., 0].size),
        "r": r,
        "g": g,
        "b": b,
        "lum": 0.2126 * r + 0.7152 * g + 0.0722 * b,
        "warm": r - b,
        "sat": _sat_mean(r, g, b),
    }


def warm_overlay_mask(render: np.ndarray, reference: np.ndarray,
                      dR: float = 10, dWarm: float = 8) -> np.ndarray:
    """Pixels the render adds warmer/brighter-red than the light-effect-free reference."""
    d_r = render[..., 0].astype(np.float32) - reference[..., 0].astype(np.float32)
    d_g = render[..., 1].astype(np.float32) - reference[..., 1].astype(np.float32)
    d_b = render[..., 2].astype(np.float32) - reference[..., 2].astype(np.float32)
    d_warm = d_r - d_b
    return (d_r >= dR) & (d_warm >= dWarm) & (d_r >= d_g - 8)


def other_object_mask(render: np.ndarray, reference: np.ndarray,
                      warm: np.ndarray) -> np.ndarray:
    """Differences from the reference that are not a warm local light effect.

    The reference shares the grade, sky and weather, so only lamp halos and
    warm window wash should remain; the non-warm residue is excluded from the
    glow masks so a stray label or sprite cannot be read as a lamp halo.
    """
    dl = np.abs(_luma_arr(render) - _luma_arr(reference))
    other = (dl >= 28) & ~warm
    return dilate(other, 2)


def frame_delta(render: np.ndarray, reference: np.ndarray) -> dict:
    """Summary of the local light the render adds over the reference."""
    d_r = render[..., 0].astype(np.float32) - reference[..., 0].astype(np.float32)
    dl = np.abs(_luma_arr(render) - _luma_arr(reference))
    return {
        "warm_px": int(warm_overlay_mask(render, reference).sum()),
        "mean_abs_luma": float(dl.mean()),
        "mean_dr": float(d_r.mean()),
        "max_dr": float(d_r.max()),
    }


def luma_mae(a: np.ndarray, b: np.ndarray, box: tuple[int, int, int, int]) -> float:
    """Mean absolute luma difference inside box (wind displacement)."""
    x0, y0, x1, y1 = box
    la = _luma_arr(a[y0:y1, x0:x1])
    lb = _luma_arr(b[y0:y1, x0:x1])
    if la.size == 0 or la.shape != lb.shape:
        return 0.0
    return float(np.abs(la - lb).mean())


def overlay_components(mask: np.ndarray, min_n: int = 20) -> list[dict]:
    return components(mask, min_n=min_n, max_n=200000)



def _exclude_foliage(region: np.ndarray) -> np.ndarray:
    out = region
    h, w = out.shape
    for x0, y0, x1, y1 in FOLIAGE_ROIS:
        out[max(0, y0):min(h, y1), max(0, x0):min(w, x1)] = False
    return out


def glass_containment(render: np.ndarray, reference: np.ndarray, glass: np.ndarray,
                      lamps: list[Lamp], glow_radius: float) -> dict:
    """Lit-window pixels must fall inside the art-derived glass mask.

    Glow around lamp sprites is excluded (that's check b/c, not window spill).
    """
    h, w = render.shape[:2]
    warm = warm_overlay_mask(render, reference)
    other = other_object_mask(render, reference, warm)
    # Sky, flag, labels-as-objects already in `other` or clipped here.
    sx0, sy0, sx1, sy1 = SKY_BAND
    region = np.ones((h, w), dtype=bool)
    region[sy0:sy1, sx0:sx1] = False
    fx0, fy0, fx1, fy1 = FLAG_ROI
    region[fy0:fy1, fx0:fx1] = False
    region = _exclude_foliage(region)

    lamp_disk = np.zeros((h, w), dtype=bool)
    yy, xx = np.ogrid[:h, :w]
    for lp in lamps:
        lamp_disk |= (xx - lp.x) ** 2 + (yy - lp.y) ** 2 <= glow_radius ** 2

    window_lit = warm & region & ~other & ~lamp_disk
    inside = window_lit & glass
    spill = window_lit & ~glass
    n_lit = int(window_lit.sum())
    n_spill = int(spill.sum())
    frac = (n_spill / n_lit) if n_lit else 0.0
    return {
        "n_lit": n_lit,
        "n_inside": int(inside.sum()),
        "n_spill": n_spill,
        "spill_frac": frac,
        "spill_mask": spill,
        "window_lit": window_lit,
        "warm": warm,
        "other": other,
        "lamp_disk": lamp_disk,
    }


def rectangular_fill_mask(warm: np.ndarray, min_side: int = 40, min_fill: float = 0.85) -> np.ndarray:
    """Axis-aligned, nearly-solid warm blobs — painted window rectangles, not lamp halos.

    A filled circle in its bbox has area fraction pi/4 ≈ 0.785; a draw_rect is ~1.0.
    """
    out = np.zeros(warm.shape, dtype=bool)
    for c in overlay_components(warm, min_n=max(80, min_side * min_side // 2)):
        fill = c["n"] / max(c["w"] * c["h"], 1)
        if c["w"] >= min_side and c["h"] >= min_side and fill >= min_fill:
            for x, y in c["cells"]:
                out[y, x] = True
    return out


def glow_mask(render: np.ndarray, reference: np.ndarray, glass: np.ndarray,
              contain: dict | None = None) -> np.ndarray:
    if contain is None:
        warm = warm_overlay_mask(render, reference)
        other = other_object_mask(render, reference, warm)
    else:
        warm, other = contain["warm"], contain["other"]
    h, w = render.shape[:2]
    sx0, sy0, sx1, sy1 = SKY_BAND
    region = np.ones((h, w), dtype=bool)
    region[sy0:sy1, sx0:sx1] = False
    fx0, fy0, fx1, fy1 = FLAG_ROI
    region[fy0:fy1, fx0:fx1] = False
    # Glow is warm overlay that is not on glass and not a painted window rectangle.
    # (Hand-drawn window rects that spill off the pane would otherwise look like
    # a glow sitting on a door lantern or a wall sconce.)
    rects = rectangular_fill_mask(warm & region & ~other)
    return warm & region & ~other & ~glass & ~rects


def glow_on_lamp(glow: np.ndarray, lamps: list[Lamp], max_centroid_dist: float,
                 max_extent: float, roi: tuple[int, int, int, int] | None = None,
                 max_far_pixels: int = 200, max_far_frac: float = 0.08) -> dict:
    """Each glow centroid must sit within max_centroid_dist of a lamp sprite.

    Also: almost all glow pixels must lie within max_extent of a lamp (catches
    a huge halo whose centroid is on a lamp but whose edge is an orphan in a
    crop), and a local ROI (café terrace) glow centroid must also sit on a lamp.
    """
    # Wind-swayed canopy pixels are not lamp halos. Punch foliage here only —
    # lamps_lit still uses the un-punched glow, because south posts sit on the
    # tree line and their honest halos overlap it.
    glow = _exclude_foliage(glow.copy())
    h, w = glow.shape
    fails: list[str] = []
    comps = overlay_components(glow, min_n=25)
    lamp_xy = [(lp.x, lp.y) for lp in lamps]
    details = []

    def nearest(x, y):
        best = 1e9
        for lx, ly in lamp_xy:
            d = ((lx - x) ** 2 + (ly - y) ** 2) ** 0.5
            if d < best:
                best = d
        return best

    far_centroids = 0
    for c in comps:
        d = nearest(c["cx"], c["cy"])
        details.append({"cx": c["cx"], "cy": c["cy"], "n": c["n"], "dist": d})
        if d > max_centroid_dist and c["n"] >= 80:
            far_centroids += 1
            fails.append(f"glow centroid ({c['cx']:.1f},{c['cy']:.1f}) n={c['n']} is {d:.1f}px from nearest lamp")

    # Extent: glow pixels farther than max_extent from every lamp.
    if lamps and glow.any():
        yy, xx = np.where(glow)
        dist2 = np.full(yy.shape, 1e18)
        for lp in lamps:
            dist2 = np.minimum(dist2, (xx - lp.x) ** 2 + (yy - lp.y) ** 2)
        n_far = int((dist2 > max_extent * max_extent).sum())
        n_glow = int(glow.sum())
        far_frac = n_far / n_glow if n_glow else 0.0
    else:
        n_far, n_glow, far_frac = 0, int(glow.sum()), 0.0
    if n_far > max_far_pixels and far_frac > max_far_frac:
        fails.append(f"{n_far} glow pixels ({far_frac:.1%}) sit more than {max_extent}px from any lamp")

    roi_info = None
    if roi is not None:
        x0, y0, x1, y1 = roi
        sl = glow[y0:y1, x0:x1]
        n_roi = int(sl.sum())
        if n_roi >= 40:
            ys, xs = np.where(sl)
            cx = float(xs.mean() + x0)
            cy = float(ys.mean() + y0)
            d = nearest(cx, cy)
            roi_info = {"n": n_roi, "cx": cx, "cy": cy, "dist": d}
            if d > max_centroid_dist:
                fails.append(
                    f"ROI {roi} glow centroid ({cx:.1f},{cy:.1f}) n={n_roi} is {d:.1f}px from nearest lamp"
                )
        else:
            roi_info = {"n": n_roi, "cx": None, "cy": None, "dist": None}

    return {
        "n_glow": int(glow.sum()),
        "n_components": len(comps),
        "far_centroids": far_centroids,
        "n_far_extent": n_far,
        "far_frac": far_frac,
        "details": details,
        "roi": roi_info,
        "fails": fails,
    }


def lamps_lit(glow: np.ndarray, lamps: list[Lamp], radius: float, min_pixels: int,
              min_sectors: int = 10, n_sectors: int = 12, r_inner: float = 4.0) -> dict:
    """Every art-derived lamp sprite must have a circular halo after dark.

    A nearby painted window rectangle does not count: we require glow pixels in
    an annulus around the sprite, covering most angular sectors (a radial halo).
    """
    import math
    h, w = glow.shape
    yy, xx = np.ogrid[:h, :w] if lamps else (None, None)
    missing = []
    lit = []
    for lp in lamps:
        d2 = (xx - lp.x) ** 2 + (yy - lp.y) ** 2
        ann = (d2 >= r_inner * r_inner) & (d2 <= radius * radius)
        pix = glow & ann
        n = int(pix.sum())
        counts = np.zeros(n_sectors, dtype=np.int32)
        if n:
            ys, xs = np.where(pix)
            ang = np.arctan2(ys - lp.y, xs - lp.x)
            bins = ((ang + math.pi) / (2 * math.pi) * n_sectors).astype(np.int32) % n_sectors
            for b in bins:
                counts[b] += 1
        sectors = int((counts >= 3).sum())
        rec = {"x": lp.x, "y": lp.y, "kind": lp.kind, "n": n, "sectors": sectors}
        if n < min_pixels or sectors < min_sectors:
            missing.append(rec)
        else:
            lit.append(rec)
    return {
        "n_lamps": len(lamps),
        "n_lit": len(lit),
        "n_unlit": len(missing),
        "missing": missing,
        "lit": lit,
    }



def facade_wall_mask(town: np.ndarray) -> np.ndarray:
    """Stone / muted stucco of a building wall in the source art — not interior glass.

    The glass mask can leak a few wall pixels next to a pane; those pixels are
    stone-coloured in town.png (R≈G, modest warmth) while a lit room view is
    strongly yellow. Used so the glow-on-lamp check does not trust a leaky mask.
    """
    r = town[..., 0].astype(np.int16)
    g = town[..., 1].astype(np.int16)
    b = town[..., 2].astype(np.int16)
    L = _luma_arr(town)
    sat = (np.maximum(np.maximum(r, g), b) - np.minimum(np.minimum(r, g), b)) / np.maximum(
        np.maximum(np.maximum(r, g), b), 1
    )
    warmth = r - b
    # Green-grey stone only (G >= R). Cream stucco is R-heavy and is not the
    # office-facade leak the whole-frame check is meant to catch.
    return (L >= 70) & (L <= 190) & (sat <= 0.36) & (warmth <= 60) & ((g - r) >= -2) & (np.abs(g - r) <= 40)


def large_window_mask(glass: np.ndarray, min_n: int = 400, min_side: int = 16,
                      grow: int = 4) -> np.ndarray:
    """Compact, large glass components — the actual window interiors, not wall slivers."""
    allowed = np.zeros(glass.shape, dtype=bool)
    for c in overlay_components(glass, min_n=min_n):
        if min(c["w"], c["h"]) >= min_side:
            for x, y in c["cells"]:
                allowed[y, x] = True
    return dilate(allowed, grow) if grow else allowed


def whole_frame_glow(render: np.ndarray, reference: np.ndarray, town: np.ndarray,
                     glass: np.ndarray, lamps: list[Lamp],
                     contain: dict | None = None) -> np.ndarray:
    """Warm overlay on the town that is not inside a real window pane.

    Extends the terrace glow-on-lamp idea to the whole building band: a stray
    yellow patch on a facade wall (even one the glass mask wrongly claimed) is
    treated as a glow and must sit on a lamp sprite.
    """
    if contain is None:
        warm = warm_overlay_mask(render, reference)
        other = other_object_mask(render, reference, warm)
    else:
        warm, other = contain["warm"], contain["other"]
    h, w = render.shape[:2]
    region = np.ones((h, w), dtype=bool)
    sx0, sy0, sx1, sy1 = SKY_BAND
    region[sy0:sy1, sx0:sx1] = False
    fx0, fy0, fx1, fy1 = FLAG_ROI
    region[fy0:fy1, fx0:fx1] = False
    region = _exclude_foliage(region)
    region[BUILDING_Y_MAX:, :] = False
    allowed = large_window_mask(glass)
    wall = facade_wall_mask(town)
    return warm & region & ~other & ~allowed & wall


def lamps_off_daylight(render: np.ndarray, lamps: list[Lamp],
                       head_r: float = 6.0, warm_max: float = 28.0,
                       sat_max: float = 0.16) -> dict:
    """Every art-derived lamp must look unlit in a daylight Town frame.

    Checks the lamp-head sprite itself (the baked glass is yellow in town.png,
    so a daytime frame that leaves it untouched still reads as 'on'). A halo
    is not required for a fail — the yellow head is enough.
    """
    lit = []
    off = []
    for lp in lamps:
        h, w = render.shape[:2]
        yy, xx = np.ogrid[:h, :w]
        m = (xx - lp.x) ** 2 + (yy - lp.y) ** 2 <= head_r * head_r
        sl = render[m]
        if sl.size == 0:
            continue
        r = float(sl[:, 0].mean())
        g = float(sl[:, 1].mean())
        b = float(sl[:, 2].mean())
        warmth = r - b
        mx, mn = max(r, g, b), min(r, g, b)
        sat = 0.0 if mx <= 0 else (mx - mn) / mx
        lum = 0.2126 * r + 0.7152 * g + 0.0722 * b
        rec = {"x": lp.x, "y": lp.y, "kind": lp.kind, "warm": warmth, "sat": sat, "lum": lum,
               "r": r, "g": g, "b": b}
        if warmth >= warm_max and sat >= sat_max:
            lit.append(rec)
        else:
            off.append(rec)
    return {
        "n_lamps": len(lamps),
        "n_lit": len(lit),
        "n_off": len(off),
        "lit": lit,
        "off": off,
        "fails": [
            f"{m['kind']} at ({m['x']:.1f},{m['y']:.1f}) looks lit in daylight "
            f"(R-B={m['warm']:.1f}, sat={m['sat']:.2f}, lum={m['lum']:.1f})"
            for m in lit
        ],
    }


def dusk_warmth(render: np.ndarray) -> dict:
    """Absolute warmth (R-B) and saturation on the 18:30 *scene*, not only the sky cap."""
    h, w = render.shape[:2]
    body = band_stats(render, (0, SKY_BAND[3], w, h))
    office = band_stats(render, OFFICE_FACADE)
    terrace = band_stats(render, CAFE_FRONT)
    sky = band_stats(render, SKY_BAND)
    return {"body": body, "office": office, "terrace": terrace, "sky": sky}

