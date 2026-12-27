#!/usr/bin/env python3
"""Check that live asset-provenance references resolve inside the checkout."""

import argparse
import json
from pathlib import Path
import sys

ROOT = Path(__file__).resolve().parents[2]
MANIFEST = ROOT / "asset-provenance.json"
HISTORY = Path(__file__).with_name("asset-provenance-history.json")


def live_references(asset):
    consumers, inputs = asset["usedBy"], asset["inputs"]
    if not isinstance(consumers, list) or not isinstance(inputs, list):
        raise ValueError("usedBy and inputs must be arrays")
    for consumer in consumers:
        yield "usedBy", consumer
    for source in inputs:
        yield "inputs[].path", source["path"]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("manifest", type=Path, nargs="?", default=MANIFEST)
    args = parser.parse_args()

    try:
        history = json.loads(HISTORY.read_text(encoding="utf-8"))
        if not isinstance(history, dict) or not all(
            isinstance(reason, str) and reason.strip() for reason in history.values()
        ):
            raise ValueError("history must map paths to non-empty historical reasons")
        assets = json.loads(args.manifest.read_text(encoding="utf-8"))["assets"]
        if not isinstance(assets, dict):
            raise ValueError("assets must be an object")
        failed = False
        count = 0
        for asset, record in assets.items():
            for field, ref in live_references(record):
                if not isinstance(ref, str) or not ref.strip():
                    raise ValueError(f"{asset} {field}: expected a non-empty path")
                path = Path(ref)
                candidate = ROOT / path
                if path.is_absolute() or ".." in path.parts:
                    print(f"[asset-provenance] ERROR: {asset} {field}: expected a repo-relative path", file=sys.stderr)
                elif ref in history:
                    continue
                elif candidate.is_file() and candidate.resolve().is_relative_to(ROOT):
                    count += 1
                    continue
                else:
                    print(f"[asset-provenance] ERROR: {asset} {field}: missing repo file {ref!r}", file=sys.stderr)
                failed = True
    except OSError as error:
        print(f"[asset-provenance] ERROR: cannot read or resolve provenance: {error.strerror}", file=sys.stderr)
        return 1
    except (KeyError, TypeError, ValueError) as error:
        print(f"[asset-provenance] ERROR: invalid provenance: {error}", file=sys.stderr)
        return 1

    if failed:
        return 1
    print(f"[asset-provenance] PASS: {count} live path references")
    return 0


if __name__ == "__main__":
    sys.exit(main())
