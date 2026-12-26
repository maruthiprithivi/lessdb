"""BL-0192 character design system: shared measurements.

Used by tools/check_character_system.py (the suite gate) and
tools/derive_townsfolk_sprites.py.  All numbers are measured from pixels; the
spec values live in config/character_system.json.
"""
from __future__ import annotations

import json
import os
from pathlib import Path

import numpy as np
from PIL import Image

ROOT = Path(__file__).resolve().parents[1]
# LESSVILLE_CHAR_DIR lets the gate audit another tree's sprites (e.g. an older commit).
CHAR_DIR = Path(os.environ.get("LESSVILLE_CHAR_DIR", ROOT / "assets/game/characters"))
SPEC_PATH = ROOT / "config/character_system.json"
PALETTE_PATH = ROOT / "config/character_palette.json"

ALPHA_SOLID = 160  # opaque figure pixel (drop shadows are alpha <= 0.32*255)


def load_rgba(path) -> np.ndarray:
    return np.array(Image.open(path).convert("RGBA"))


def spec() -> dict:
    return json.loads(SPEC_PATH.read_text())


# ---- colour ----------------------------------------------------------------
def srgb_to_lab(rgb: np.ndarray) -> np.ndarray:
    c = rgb.astype(np.float64) / 255.0
    c = np.where(c > 0.04045, ((c + 0.055) / 1.055) ** 2.4, c / 12.92)
    m = np.array([[0.4124, 0.3576, 0.1805], [0.2126, 0.7152, 0.0722], [0.0193, 0.1192, 0.9505]])
    xyz = c @ m.T / np.array([0.95047, 1.0, 1.08883])
    f = np.where(xyz > 0.008856, np.cbrt(xyz), 7.787 * xyz + 16 / 116)
    L = 116 * f[..., 1] - 16
    a = 500 * (f[..., 0] - f[..., 1])
    b = 200 * (f[..., 1] - f[..., 2])
    return np.stack([L, a, b], -1)


def luma(rgb: np.ndarray) -> np.ndarray:
    rgb = rgb.astype(np.float64)
    return 0.299 * rgb[..., 0] + 0.587 * rgb[..., 1] + 0.114 * rgb[..., 2]


def master_palette() -> np.ndarray:
    return np.array(json.loads(PALETTE_PATH.read_text())["lab"], dtype=np.float64)


def palette_distance(rgb: np.ndarray, pal_lab: np.ndarray) -> np.ndarray:
    """Delta-E76 from each pixel to the nearest master-palette colour."""
    lab = srgb_to_lab(rgb.reshape(-1, 3))
    best = np.full(len(lab), np.inf)
    for i in range(0, len(pal_lab), 16):
        d = np.linalg.norm(lab[:, None, :] - pal_lab[None, i:i + 16, :], axis=2).min(1)
        best = np.minimum(best, d)
    return best


# ---- figure geometry -------------------------------------------------------
def solid_mask(a: np.ndarray) -> np.ndarray:
    return a[..., 3] >= ALPHA_SOLID


def boundary(mask: np.ndarray) -> np.ndarray:
    p = np.pad(mask, 1)
    nb = ~p[:-2, 1:-1] | ~p[2:, 1:-1] | ~p[1:-1, :-2] | ~p[1:-1, 2:]
    return mask & nb


def bbox(mask: np.ndarray):
    ys, xs = np.where(mask)
    if len(ys) == 0:
        return None
    return int(xs.min()), int(ys.min()), int(xs.max()) + 1, int(ys.max()) + 1


def neck_row(a: np.ndarray, lo_frac: float = 0.36, hi_frac: float = 0.56):
    """Narrowest silhouette row between the head and the shoulders."""
    m = solid_mask(a)
    b = bbox(m)
    if b is None:
        return None
    top, bot = b[1], b[3]
    h = bot - top
    w = m.sum(1)
    rows = range(top + int(h * lo_frac), top + int(h * hi_frac) + 1)
    return min(rows, key=lambda y: (w[y], y))


def measure(a: np.ndarray, pal_lab: np.ndarray, dark_luma: float) -> dict:
    """Pose-independent style metrics for one figure (RGBA array)."""
    m = solid_mask(a)
    b = bbox(m)
    if b is None:
        return {"empty": True}
    x0, y0, x1, y1 = b
    bd = boundary(m)
    rgb = a[..., :3]
    bl = luma(rgb[bd])
    dist = palette_distance(rgb[m], pal_lab)
    inner = m & ~bd
    tones = len(np.unique((luma(rgb[inner]) // 8).astype(int))) if inner.any() else 0
    n = neck_row(a)
    return {
        "w": x1 - x0,
        "h": y1 - y0,
        "bbox": [x0, y0, x1, y1],
        "ratio": round((x1 - x0) / max(1, (y1 - y0)), 3),
        "outline_frac": round(float((bl < dark_luma).mean()), 3),
        "outline_luma": round(float(np.median(bl)), 1),
        "palette_p95": round(float(np.percentile(dist, 95)), 2),
        "palette_mean": round(float(dist.mean()), 2),
        "tones": tones,
        "head_frac": round((n - y0) / max(1, (y1 - y0)), 3) if n is not None else None,
        "pixels": int(m.sum()),
    }


# ---- head style (BL-0192 crop review) ---------------------------------------
def _head_region(a: np.ndarray):
    m = solid_mask(a)
    b = bbox(m)
    n = neck_row(a)
    if b is None or n is None:
        return None
    head = np.zeros_like(m)
    head[b[1]:n] = True
    return m, b, n, head & m


def skin_mask(a: np.ndarray) -> np.ndarray:
    lab = srgb_to_lab(a[..., :3])
    C = np.hypot(lab[..., 1], lab[..., 2])
    hue = np.degrees(np.arctan2(lab[..., 2], lab[..., 1]))
    return (lab[..., 0] > 45) & (C > 18) & (hue > 35) & (hue < 75)


def face_offset(a: np.ndarray):
    """Horizontal offset of the face (skin pixels in the head) from the head's
    centre, as a fraction of head width, plus the skin share of the head.
    Front / 3-4 resident heads sit near 0 (|x| <= 0.09 on every resident and
    townsperson front frame); profile heads (seat_e/type_e, the old cyclists)
    put the face on one side: |x| >= 0.14."""
    hr = _head_region(a)
    if hr is None:
        return None, 0.0
    m, b, n, head = hr
    xs = np.where(head)[1]
    x0, x1 = xs.min(), xs.max()
    sk = head & skin_mask(a)
    if not sk.any():
        return None, 0.0
    off = (np.where(sk)[1].mean() - (x0 + x1) / 2) / (x1 - x0 + 1)
    return round(float(off), 3), round(float(sk.sum() / head.sum()), 3)


def head_chest(a: np.ndarray, band: int = 18):
    """Head width / median torso width over `band` rows under the neck, the
    torso measured inside the head's own x-span (so a bike, basket or the
    reaching arm beyond the head is not counted as chest)."""
    hr = _head_region(a)
    if hr is None:
        return None
    m, b, n, head = hr
    xs = np.where(head.any(0))[0]
    chest = m[n:n + band, xs.min():xs.max() + 1].sum(1)
    chest = chest[chest > 0]
    if len(chest) == 0:
        return None
    return round(float(head.sum(1).max() / np.median(chest)), 3)


def hair_speck(a: np.ndarray, thr: float = 8.0):
    """Dither / speckle energy of the non-skin head (hair, cap): share of
    pixels whose Lab L differs from its 3x3 median by more than `thr`."""
    hr = _head_region(a)
    if hr is None:
        return None
    m, _, _, head = hr
    inner = m & ~boundary(m) & head & ~skin_mask(a)
    if inner.sum() < 20:
        return None
    light = np.zeros(m.shape)
    light[m] = srgb_to_lab(a[..., :3][m])[:, 0]
    ys, xs = np.nonzero(inner)  # erosion excludes the image border
    windows = np.lib.stride_tricks.sliding_window_view(light, (3, 3))
    med = np.median(windows[ys - 1, xs - 1], axis=(1, 2))
    return round(float((np.abs(light[inner] - med) > thr).mean()), 3)


# ---- connectivity (BL-0192 12:15 rejection) ---------------------------------
def components(mask: np.ndarray, speck: int):
    """8-connected components of `mask`, sizes >= speck, largest first."""
    padded = np.pad(mask, 1)
    stride = padded.shape[1]
    labels = -padded.astype(np.int32).ravel()
    steps = (-stride - 1, -stride, -stride + 1, -1, 1, stride - 1, stride, stride + 1)
    sizes = [0]
    for seed in np.flatnonzero(labels):
        if labels[seed] != -1:
            continue
        label = len(sizes)
        labels[seed] = label
        pending = [seed]
        size = 0
        while pending:
            pixel = pending.pop()
            size += 1
            for step in steps:
                neighbor = pixel + step
                if labels[neighbor] == -1:
                    labels[neighbor] = label
                    pending.append(neighbor)
        sizes.append(size)
    lab = labels.reshape(padded.shape)[1:-1, 1:-1]
    sz = np.asarray(sizes)
    keep = [i for i in np.argsort(sz)[::-1] if sz[i] >= speck]
    return lab, keep, sz


def rider_legs(rider_rgba: np.ndarray, geo: dict, cfg: dict) -> list[str]:
    """Leg checks on the rider-only layer.  Returns problems (empty = ok)."""
    m = rider_rgba[..., 3] >= cfg["solid_alpha"]
    out = []
    lab, keep, sz = components(m, cfg["speck_px"])
    if len(keep) != 1:
        out.append(f"rider body is {len(keep)} pieces {[int(sz[i]) for i in keep]}")
    sx0, sy0, sx1, sy1 = geo["saddle_box"]
    torso = m.copy()
    torso[sy0:] = False
    legs = m.copy()
    legs[:sy0] = False
    llab, lkeep, lsz = components(legs, cfg["leg_min_px"])
    near_torso = np.lib.stride_tricks.sliding_window_view(np.pad(torso, 1), (3, 3)).any(axis=(2, 3))
    saddle = np.zeros_like(m)
    saddle[max(0, sy0 - 1):sy1 + 2, max(0, sx0 - 1):sx1 + 2] = True
    ped = np.zeros_like(m)
    for px, py in geo["pedals"]:
        ped[int(round(py)) - 2:int(round(py)) + 3, int(round(px)) - 2:int(round(px)) + 3] = True
    if not lkeep:
        out.append("no legs below the saddle")
    for i in lkeep:
        c = llab == i
        if not (c & near_torso).any():
            out.append(f"leg piece of {int(lsz[i])} px does not touch the torso")
        if not (c & (saddle | ped)).any():
            out.append(f"leg piece of {int(lsz[i])} px touches neither saddle nor pedal")
    rests = []
    for px, py in geo["pedals"]:
        ok = True
        for x in range(int(round(px)) - cfg["pedal_dx"], int(round(px)) + cfg["pedal_dx"] + 1):
            ys = np.where(m[:, x])[0] if 0 <= x < m.shape[1] else []
            ok &= len(ys) > 0 and abs(int(ys.max()) - py) <= cfg["pedal_dy"]
        rests.append(bool(ok))
    if not any(rests):
        out.append("no foot rests on a pedal (the sole does not cover either pedal: pedals " + ", ".join(f"({x:.0f},{y:.0f})" for x, y in geo["pedals"]) + ")")
    return out
