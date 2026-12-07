#!/usr/bin/env python3
"""Check that each Security Lab section has a drawn surface and readable ink."""

import argparse
import json
from pathlib import Path

import numpy as np
from PIL import Image

SECTIONS = ("Header", "Threat", "Quadrants", "Record", "Guardrails", "Actors", "Questions", "Proposals", "Events")


def check(image_path: Path, regions_path: Path) -> None:
    regions = json.loads(regions_path.read_text())
    with Image.open(image_path) as image:
        pixels = np.asarray(image.convert("RGB"))
    height, width, _ = pixels.shape
    background = pixels[0, 0].astype(int)
    for name in SECTIONS:
        if name not in regions:
            raise ValueError(f"missing region: {name}")
        x, y, w, h = regions[name]
        if not (w >= 40 and h >= 24 and 0 <= x < x + w <= width and 0 <= y < y + h <= height):
            raise ValueError(f"invalid or clipped region: {name}")
        region = pixels[y + 3:y + h - 3, x + 3:x + w - 3]
        surface = np.abs(region.astype(int) - background).max(axis=2) >= 8
        ink = region.max(axis=2) >= 110
        if np.count_nonzero(surface) < surface.size // 2 or np.count_nonzero(ink) < 80:
            raise ValueError(f"missing drawing in section: {name}")


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--dir", type=Path, required=True)
    parser.add_argument("--image", type=Path, help="Override the PNG for a mutation check")
    args = parser.parse_args()
    try:
        check(args.image or args.dir / "panel.png", args.dir / "regions.json")
    except (OSError, ValueError, TypeError) as error:
        parser.exit(1, f"ERROR: Security Lab render: {error}\n")
    print(f"PASS: Security Lab render ({len(SECTIONS)} regions)")


if __name__ == "__main__":
    main()
