BL-0148 D: measure painted pavement widths from the town art (assets/game/locations/town.png).
Pipeline (run in a scratch dir holding town.png):
1. pave mask: tan paving tiles (HSV hue 20-48 deg, sat 0.12-0.5, val >= 0.62), closed 5 px (grout), opened 3 px -> pave_mask.png (see BL-0148 log 2026-11-30 for the one-liner).
2. measure.py: building facades masked out, centre-line perpendicular runs -> mask_excl.npy, widths_raw.json
3. measure2.py: widest continuous painted run within +-70 px of each street line, every 4 px -> widths.json
4. retrace.py: per-street table (old polygon, painted median/p10, share >= 80 / 54 px, continuous band) -> retrace.json
Measurement only: no nav polygon is changed by these scripts.
