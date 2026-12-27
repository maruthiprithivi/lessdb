#!/usr/bin/env python3
"""Mutation proofs for the live provenance gate."""

import json
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory
import unittest

from check_asset_provenance import MANIFEST


class AssetProvenanceMutationTest(unittest.TestCase):
    def assert_rejects_missing_path(self, field):
        manifest = json.loads(MANIFEST.read_text(encoding="utf-8"))
        asset = "assets/game/characters/maya_seat_e.png"
        record = manifest["assets"][asset]
        missing = "assets/does-not-exist-provenance-mutation.png"
        if field == "usedBy":
            record["usedBy"][0] = missing
        else:
            record["inputs"][0]["path"] = missing
        with TemporaryDirectory() as temp_dir:
            mutant = Path(temp_dir) / MANIFEST.name
            mutant.write_text(json.dumps(manifest), encoding="utf-8")
            result = subprocess.run(
                [sys.executable, Path(__file__).with_name("check_asset_provenance.py"), mutant],
                capture_output=True, text=True, timeout=10,
            )
        self.assertEqual(result.returncode, 1, result.stderr)
        self.assertIn(f"{asset} {field}: missing repo file {missing!r}", result.stderr)

    def test_missing_used_by(self):
        self.assert_rejects_missing_path("usedBy")

    def test_missing_input_path(self):
        self.assert_rejects_missing_path("inputs[].path")


if __name__ == "__main__":
    unittest.main(verbosity=2)
