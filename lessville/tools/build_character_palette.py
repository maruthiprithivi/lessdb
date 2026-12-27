#!/usr/bin/env python3
"""BL-0192: build config/character_palette.json, the shared character palette.

k-means (k=64, fixed seed) in CIE Lab over every opaque pixel of the resident
and office-coworker frames in assets/game/characters (the majority population;
Mochi and the derived townsfolk/ are excluded).  Deterministic.
"""
import json
import sys
from pathlib import Path

import numpy as np
from sklearn.cluster import KMeans

sys.path.insert(0, str(Path(__file__).resolve().parent))
import charsys as cs  # noqa: E402

files = sorted(p for p in cs.CHAR_DIR.glob("*.png") if not p.name.startswith("mochi"))
px = np.concatenate([cs.load_rgba(f)[..., :3][cs.solid_mask(cs.load_rgba(f))] for f in files])
lab = cs.srgb_to_lab(px)
rng = np.random.default_rng(192)
sub = lab[rng.choice(len(lab), min(60000, len(lab)), replace=False)]
km = KMeans(n_clusters=64, n_init=4, random_state=192).fit(sub)
d = cs.palette_distance(px, km.cluster_centers_)
cs.PALETTE_PATH.write_text(json.dumps({
    "source": f"k-means (k=64, seed 192) in CIE Lab over every opaque pixel of the {len(files)} resident/coworker frames in assets/game/characters (mochi and townsfolk/ excluded)",
    "frames": len(files), "pixels": int(len(px)),
    "self_fit": {"p95": round(float(np.percentile(d, 95)), 2), "mean": round(float(d.mean()), 2)},
    "lab": [[round(v, 3) for v in c] for c in km.cluster_centers_.tolist()],
}, indent=1) + "\n")
print(f"[palette] {len(files)} frames, {len(px)} px, self-fit p95 {np.percentile(d, 95):.2f} mean {d.mean():.2f}")
