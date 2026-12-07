#!/usr/bin/env python3
"""BL-0192 connectivity fix for shipped resident art (idempotent).

sam_free_1 (Sam's walk frame 1, no laptop) has its swinging hand drawn as a
separate 78 px island with no forearm: the sleeve was never painted between
the hand and the jacket.  This joins it with a short forearm in Sam's own
jacket colours (mid / top-edge highlight / underside shadow) and the resident
1 px outline.  Re-running is a no-op once the frame is one component.
"""
from __future__ import annotations

import sys
from pathlib import Path

import numpy as np
from PIL import Image
from scipy import ndimage

sys.path.insert(0, str(Path(__file__).resolve().parent))
import charsys as cs  # noqa: E402

OUTLINE = np.array([19, 10, 19, 255], np.uint8)


def components(a):
    lab, n = ndimage.label(a[..., 3] >= cs.ALPHA_SOLID, structure=np.ones((3, 3)))
    sz = np.bincount(lab.ravel())
    sz[0] = 0
    return lab, sz


def capsule(shape, p0, p1, w):
    yy, xx = np.mgrid[0:shape[0], 0:shape[1]]
    (x0, y0), (x1, y1) = p0, p1
    vx, vy = x1 - x0, y1 - y0
    t = np.clip(((xx - x0) * vx + (yy - y0) * vy) / (vx * vx + vy * vy), 0, 1)
    return np.hypot(xx - (x0 + t * vx), yy - (y0 + t * vy)) <= w / 2


def join_island(name: str) -> bool:
    path = cs.CHAR_DIR / f"{name}.png"
    a = cs.load_rgba(path)
    lab, sz = components(a)
    islands = [i for i in range(1, len(sz)) if 6 <= sz[i] < sz.max()]
    if not islands:
        return False
    main = sz.argmax()
    body = lab == main
    # sleeve colours: the jacket (purple) on the same side of the body
    H = cs.srgb_to_lab(a[..., :3])
    jacket = body & (H[..., 2] < -8) & (H[..., 0] > 30)
    jl = cs.luma(a[..., :3][jacket])
    cols = a[..., :3][jacket][np.argsort(jl)]
    mid, hi, lo = cols[len(cols) // 2], cols[int(len(cols) * 0.85)], cols[int(len(cols) * 0.15)]
    for i in islands:
        isl = lab == i
        ys, xs = np.where(isl)
        # wrist: top-right of the hand island; elbow: nearest body pixel
        wrist = (xs.max() - 1.0, ys.min() + 2.0)
        bys, bxs = np.where(body & cs.boundary(body))
        k = np.argmin(np.hypot(bxs - wrist[0], bys - wrist[1]))
        elbow = (bxs[k] + 1.0, bys[k] + 0.0)
        arm = capsule(a.shape[:2], wrist, elbow, 5) & ~isl
        ring = np.pad(arm | isl, 1)
        ring = (ring[:-2, 1:-1] | ring[2:, 1:-1] | ring[1:-1, :-2] | ring[1:-1, 2:]) & ~(arm | isl) & (a[..., 3] < cs.ALPHA_SOLID)
        fill = arm & ~body
        a[ring] = OUTLINE
        a[fill] = np.r_[mid, 255]
        a[fill & ~np.roll(arm, 1, 0)] = np.r_[hi, 255]
        a[fill & ~np.roll(arm, -1, 0)] = np.r_[lo, 255]
    Image.fromarray(a).save(path)
    return True


if __name__ == "__main__":
    for n in ["sam_free_1"]:
        print(f"[fix] {n}: {'joined' if join_island(n) else 'already one component'}")
