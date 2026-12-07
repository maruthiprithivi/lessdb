"""G15: compare every project PNG's source hash with Godot's clean import."""

import hashlib
import os
from pathlib import Path
import re


def main() -> int:
    checked = failures = 0
    for directory, dirs, names in os.walk("."):
        dirs[:] = [name for name in dirs if name not in {".git", ".godot", "site"}]
        for name in names:
            if not name.endswith(".png.import"):
                continue
            declaration = Path(directory, name)
            source = declaration.with_suffix("")
            target = re.search(r'path="res://\.godot/imported/([^"/]+)\.ctex"', declaration.read_text())
            checked += 1
            try:
                if target is None:
                    raise ValueError("missing imported texture target")
                cache = Path(".godot/imported", target[1] + ".md5")
                recorded = re.search(r'source_md5="([0-9a-f]{32})"', cache.read_text())
                with source.open("rb") as image:
                    actual = hashlib.file_digest(image, "md5").hexdigest()
                if not recorded or recorded[1] != actual:
                    raise ValueError("source_md5 mismatch")
            except (OSError, ValueError) as exc:
                failures += 1
                print(f"ERROR: {source}: {exc}")
    if not checked or failures:
        print(f"FAIL: G15 verified {checked - failures}/{checked} PNG source hashes")
        return 1
    print(f"PASS: G15 verified {checked} PNG source hashes")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
