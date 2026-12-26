#!/usr/bin/env python3
"""BL-0192 consistency gate: every character must follow the one character system.

  check_character_system.py                 sprite files only
  check_character_system.py --renders DIR   sprite files + TownView solo renders
  check_character_system.py --renders-only --renders DIR

Sprite layer: every frame in assets/game/characters (residents, coworkers,
Mochi) and assets/game/characters/townsfolk (background citizens).
Cyclist / rider frames are parked and are not checked on this line.
Render layer: tools/render_characters.gd LESSVILLE_CHAR_ONLY=solo output
(solo-<name>.png + solo.json with each figure's feet point), so the check
sees exactly what TownView draws, at its real scale.
Checks: scale (height), bounding-box ratio, outline (share of silhouette edge
pixels that are dark, and their median luma), palette distance (p95 delta-E to
the shared palette), shading tones, and head style: a front / 3-4 resident head
(face centred in the head: |face_offset| <= head_style.face_offset_max) on
every person TownView draws. Rider head:chest and leg checks stay on the rider branch.
Hair speck (dither energy) is reported for every head as a diagnostic.
Connectivity: every frame and render is one 8-connected figure (specks under
connectivity.speck_px ignored). Rider-layer foot-on-pedal checks stay on the
rider branch so the parked stick-bike cyclists cannot fail this suite.
Exit 1 on any off-spec character.
"""
from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parent))
import charsys as cs  # noqa: E402


def classify(name: str) -> str:
    if name.startswith("mochi"):
        return "pet"
    if name.startswith("cyclist"):
        return "rider"
    return "person"


def standing(name: str) -> bool:
    return not any(k in name for k in ("_seat", "_type", "_typing"))


def rng(v, lo_hi) -> bool:
    return lo_hi[0] <= v <= lo_hi[1]


def head_style(name: str, a, kind: str) -> tuple[list[str], dict]:
    """Front / 3-4 head rule (all town figures) and rider head:chest rule."""
    hs = cs.spec()["head_style"]
    fo, skin = cs.face_offset(a)
    hc = cs.head_chest(a)
    info = {"face_offset": fo, "face_skin": skin, "head_chest": hc, "hair_speck": cs.hair_speck(a)}
    if kind == "pet" or any(k in name for k in hs["profile_frames"]):
        return [], info
    out = []
    if kind == "rider" and (fo is None or skin < hs["face_skin_min"]):
        out.append(f"{name}: head style: rider shows no resident face (skin share {skin})")
    elif fo is not None and skin >= hs["face_skin_min"] and abs(fo) > hs["face_offset_max"]:
        out.append(f"{name}: head style: profile head, face offset {fo:+.3f} (front/3-4 residents |x| <= {hs['face_offset_max']})")
    if kind == "rider" and (hc is None or hc > hs["rider_head_chest_max"]):
        out.append(f"{name}: head style: rider head:chest width {hc} > {hs['rider_head_chest_max']} (seated residents 1.28-1.54)")
    return out, info


def connected(name: str, a) -> list[str]:
    cfg = cs.spec()["connectivity"]
    lab, keep, sz = cs.components(a[..., 3] >= cfg["solid_alpha"], cfg["speck_px"])
    if len(keep) > 1:
        return [f"{name}: connectivity: figure is {len(keep)} separate pieces {[int(sz[i]) for i in keep]} (one 8-connected body required)"]
    return []


def rider_layer(f: Path, a) -> list[str]:
    """Rider-only layer next to the sprite (townsfolk/rider/<frame>.png) plus
    the bike geometry from townsfolk/manifest.json."""
    cfg = cs.spec()["connectivity"]
    lp = f.parent / "rider" / f.name
    mp = f.parent / "manifest.json"
    if not lp.exists() or not mp.exists():
        return [f"{f.name}: connectivity: no rider layer {lp.name} to check the legs"]
    man = json.loads(mp.read_text())
    stem, phase = f.stem.rsplit("_", 1)
    geo = None
    for spec in man.get("cyclists", {}).values():
        if spec.get("name") == stem:
            geo = spec.get("geometry", {}).get(phase)
    if geo is None:
        return [f"{f.name}: connectivity: no bike geometry for {f.stem} in manifest.json"]
    r = cs.load_rgba(lp)
    rm = r[..., 3] >= cfg["solid_alpha"]
    same = (np.abs(r.astype(int) - a.astype(int)).sum(-1) == 0) & rm
    out = []
    # The layer must be what the sprite shows, apart from the far leg behind the bike.
    vis = same.sum() / max(1, rm.sum())
    if vis < cfg["rider_layer_match_min"]:
        out.append(f"{f.name}: connectivity: rider layer matches only {vis:.0%} of the sprite")
    out += [f"{f.name}: connectivity: {p}" for p in cs.rider_legs(r, geo, cfg)]
    return out


def check_metrics(name: str, r: dict, rule: dict, extra: dict | None = None) -> list[str]:
    out = []
    dark = cs.spec()["outline"]["dark_luma_max"]
    if r.get("empty"):
        return [f"{name}: nothing drawn"]
    if "height" in rule and not rng(r["h"], rule["height"]):
        out.append(f"{name}: scale: height {r['h']} px outside {rule['height']}")
    if "ratio" in rule and not rng(r["ratio"], rule["ratio"]):
        out.append(f"{name}: bbox ratio w/h {r['ratio']} outside {rule['ratio']}")
    if r["outline_frac"] < rule["outline_frac_min"]:
        out.append(f"{name}: outline: {r['outline_frac']:.2f} of edge pixels dark (luma<{dark}), min {rule['outline_frac_min']}")
    if r["outline_luma"] > rule["outline_luma_median_max"]:
        out.append(f"{name}: outline: median edge luma {r['outline_luma']} > {rule['outline_luma_median_max']}")
    if "palette_p95_max" in rule and r["palette_p95"] > rule["palette_p95_max"]:
        out.append(f"{name}: palette distance p95 dE {r['palette_p95']} > {rule['palette_p95_max']}")
    if r["tones"] < rule["tones_min"]:
        out.append(f"{name}: shading: {r['tones']} luma tones < {rule['tones_min']}")
    for k, (v, lim) in (extra or {}).items():
        if not rng(v, lim):
            out.append(f"{name}: {k} {v} outside {lim}")
    return out


def sprite_layer(pal) -> tuple[int, list[str]]:
    spec = cs.spec()["sprite"]
    files = sorted(cs.CHAR_DIR.glob("*.png")) + sorted((cs.CHAR_DIR / "townsfolk").glob("*.png"))
    fails = []
    n = 0
    for f in files:
        name = f.stem
        kind = classify(name)
        if kind == "rider":
            continue
        n += 1
        rule = dict(spec[kind])
        a = cs.load_rgba(f)
        r = cs.measure(a, pal, cs.spec()["outline"]["dark_luma_max"])
        if [a.shape[1], a.shape[0]] != rule["frame"]:
            fails.append(f"{f.name}: frame {a.shape[1]}x{a.shape[0]} != {rule['frame']}")
            continue
        extra = {}
        if "feet_row" in rule:
            extra["feet row"] = (r["bbox"][3] - 1, rule["feet_row"])
        if kind == "person" and standing(name):
            st = rule["standing"]
            rule.update({"height": st["height"], "ratio": st["ratio"]})
            extra["feet row"] = (r["bbox"][3] - 1, st["feet_row"])
            extra["head:height"] = (r["head_frac"], st["head_frac"])
        fails += check_metrics(f.name, r, rule, extra)
        fails += head_style(f.name, a, kind)[0]
        fails += connected(f.name, a)
        if kind == "rider":
            fails += rider_layer(f, a)
    return n, fails


def render_layer(pal, d: Path) -> tuple[int, list[str], dict]:
    spec = cs.spec()["render"]
    meta = json.loads((d / "solo.json").read_text())
    fails, rows = [], {}
    n = 0
    for name, m in sorted(meta.items()):
        if m["type"] == "vehicle":
            continue
        n += 1
        kind = "person"
        a = cs.load_rgba(d / f"solo-{name}.png")
        fy = int(round(m["feet"][1]))
        a[fy + 2:] = 0  # name plate and anything below the ground point
        r = cs.measure(a, pal, cs.spec()["outline"]["dark_luma_max"])
        hf, hinfo = head_style(f"render:{name}", a, kind)
        rows[name] = {"kind": kind, **{k: r.get(k) for k in ("h", "w", "ratio", "outline_frac", "outline_luma", "palette_p95", "tones")},
                      **hinfo}
        fails += check_metrics(f"render:{name}", r, spec[kind]) + hf + connected(f"render:{name}", a)
    return n, fails, rows


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--renders", type=Path)
    ap.add_argument("--renders-only", action="store_true")
    ap.add_argument("--json", type=Path, help="write per-figure render metrics here")
    a = ap.parse_args()
    pal = cs.master_palette()
    fails = []
    if not a.renders_only:
        n, f = sprite_layer(pal)
        print(f"[character-system] sprite layer: {n} frames, {len(f)} off-spec")
        fails += f
    if a.renders:
        n, f, rows = render_layer(pal, a.renders)
        for name, r in rows.items():
            print(f"[character-system]   {name:12s} {r['kind']:6s} h={r['h']:3d} w={r['w']:3d} ratio={r['ratio']:.2f} "
                  f"outline={r['outline_frac']:.2f}/L{r['outline_luma']} palette_p95={r['palette_p95']} tones={r['tones']} "
                  f"face={r['face_offset']} head:chest={r['head_chest']} speck={r['hair_speck']}")
        print(f"[character-system] render layer: {n} figures, {len(f)} off-spec checks")
        if a.json:
            a.json.write_text(json.dumps(rows, indent=1) + "\n")
        fails += f
    for line in fails:
        print(f"[character-system] FAIL {line}")
    print(f"[character-system] {'PASS' if not fails else 'FAIL'}: {len(fails)} off-spec")
    return 1 if fails else 0


if __name__ == "__main__":
    raise SystemExit(main())
