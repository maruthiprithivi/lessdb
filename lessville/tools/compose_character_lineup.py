#!/usr/bin/env python3
"""BL-0192 evidence: zoomed before/after line-up of every character.

  compose_character_lineup.py BEFORE_DIR AFTER_DIR OUT.png [--zoom 3] [--only a,b]
  compose_character_lineup.py --row "BEFORE\na6f6008=DIR" --row "...=DIR" ... --out OUT.png

BEFORE_DIR / AFTER_DIR are tools/render_characters.gd solo outputs (real
TownView renders, map px == image px).  Every figure is cropped from a box of
the same size around its feet point, so relative scale is exactly what the
game draws, then enlarged with nearest-neighbour.  Office coworkers and Mochi
appear only indoors; their sprite files are scaled to Town scale for reference.
"""
from __future__ import annotations

import argparse
import json
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont

ROOT = Path(__file__).resolve().parents[1]
ORDER = ["maya", "sam", "lin", "ama", "bo",
         "citizen-01", "citizen-02", "citizen-03", "citizen-04", "citizen-05", "citizen-06", "citizen-07", "citizen-08",
         "bike-01", "bike-02"]
LABEL = {"maya": "Maya", "sam": "Sam", "lin": "Lin", "ama": "Ama", "bo": "Bo",
         "citizen-01": "Nora (teacher)", "citizen-02": "Ishaan (courier)", "citizen-03": "Mei (nurse)",
         "citizen-04": "Ravi (mechanic)", "citizen-05": "Sofia (designer)", "citizen-06": "Theo (student)",
         "citizen-07": "June (shopkeeper)", "citizen-08": "Arun (gardener)",
         "bike-01": "Cyclist 1", "bike-02": "Cyclist 2"}
GROUP = {"maya": "residents", "citizen-01": "background townsfolk", "bike-01": "cyclists"}
BG = (236, 232, 222, 255)
INK = (40, 34, 30)
MUTED = (120, 112, 104)
RULE = (200, 192, 180)


def font(sz: int):
    for p in ["/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf", "/usr/share/fonts/dejavu/DejaVuSans.ttf"]:
        if Path(p).exists():
            return ImageFont.truetype(p, sz)
    return ImageFont.load_default()


def crop(d: Path, name: str, box_w: int, box_h: int) -> Image.Image:
    meta = json.loads((d / "solo.json").read_text())[name]
    fx, fy = meta["feet"]
    im = Image.open(d / f"solo-{name}.png").convert("RGBA")
    # Name plates sit below the feet point; keep 4 px of ground for the shadow.
    c = im.crop((int(round(fx - box_w / 2)), int(round(fy - box_h + 4)), int(round(fx + box_w / 2)), int(round(fy + 4))))
    return c


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("before", type=Path, nargs="?")
    ap.add_argument("after", type=Path, nargs="?")
    ap.add_argument("out", type=Path, nargs="?")
    ap.add_argument("--row", action="append", default=[], help='"TITLE=DIR" (\\n in TITLE breaks the line); repeatable')
    ap.add_argument("--out", dest="out_opt", type=Path)
    ap.add_argument("--zoom", type=int, default=3)
    ap.add_argument("--only", default="")
    a = ap.parse_args()
    if a.row:
        rows = [(t.replace("\\n", "\n"), Path(d)) for t, d in (r.rsplit("=", 1) for r in a.row)]
        a.out = a.out_opt or a.before
    else:
        rows = [("BEFORE\na6f6008", a.before), ("AFTER\nBL-0192", a.after)]
    names = [n for n in ORDER if not a.only or n in a.only.split(",")]
    Z = a.zoom
    box_w, box_h = 84, 104
    col_w, pad = box_w * Z, 10 * Z // 3 + 6
    head_h = 34 * max(1, Z // 2) + 30
    row_h = box_h * Z
    lab_w = 120 + 20 * Z
    f_big, f_mid, f_small = font(14 + 4 * Z), font(10 + 3 * Z), font(9 + 2 * Z)
    W = lab_w + len(names) * (col_w + pad) + pad
    H = head_h + len(rows) * (row_h + pad + 36) + 40
    sheet = Image.new("RGBA", (W, H), BG)
    dr = ImageDraw.Draw(sheet)
    for i, n in enumerate(names):
        x = lab_w + pad + i * (col_w + pad)
        if n in GROUP and not a.only:
            dr.text((x, 8), GROUP[n], fill=MUTED, font=f_small)
            if i:
                dr.line([(x - pad // 2, 8), (x - pad // 2, H - 10)], fill=RULE, width=2)
        dr.text((x + col_w // 2, head_h - 12), LABEL[n], fill=INK, font=f_mid, anchor="ms")
    for r, (title, d) in enumerate(rows):
        y = head_h + r * (row_h + pad + 36)
        dr.multiline_text((16, y + row_h // 2 - 30), title, fill=INK, font=f_big, spacing=6)
        # ground line at the feet row
        for i, n in enumerate(names):
            x = lab_w + pad + i * (col_w + pad)
            c = crop(d, n, box_w, box_h).resize((col_w, row_h), Image.NEAREST)
            cell = Image.new("RGBA", (col_w, row_h), (250, 248, 243, 255))
            cell.alpha_composite(c)
            sheet.alpha_composite(cell, (x, y))
            dr.line([(x, y + row_h - 4 * Z), (x + col_w, y + row_h - 4 * Z)], fill=RULE, width=1)
    dr.text((16, H - 30), "Real TownView renders at game scale (crop box 84x104 map px around each feet point), "
            f"enlarged {Z}x nearest-neighbour. Name plates cropped.", fill=MUTED, font=f_small)
    a.out.parent.mkdir(parents=True, exist_ok=True)
    sheet.convert("RGB").save(a.out)
    print(f"[lineup] {a.out} {sheet.size}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
