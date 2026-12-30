import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / 'tools'))
import game_version as v


class GameVersionTest(unittest.TestCase):
    def test_beta_numbers(self):
        for name, code in [('v7.0.0-beta3', 70003), ('v7.1.2-Beta10', 71210), ('v10.3.0-beta99', 103099)]:
            self.assertEqual(v.beta_code(name), code)
        for name in ('v7.0.0-beta0', 'v7.0.0-beta100', 'v7.10.0-beta1', 'v7.0.0-beta03'):
            with self.assertRaises(ValueError):
                v.beta_code(name)

    def test_single_source(self):
        with tempfile.TemporaryDirectory() as tmp, patch.object(v.paths, 'GAME_VERSION', Path(tmp) / 'version.txt'):
            v.paths.GAME_VERSION.write_bytes(b'70003(v7.0.0-beta3)\n')
            v.select('v7.0.0-beta4')
            v.select('v7.0.0-beta4')
            for name, code in [('v7.0.0-beta3', None), ('v7.0.0-beta6', 70005), ('v7.0.0-other', 70004)]:
                with self.assertRaises(ValueError):
                    v.select(name, code)
            self.assertEqual(v.render(v.TOKEN), b'70004(v7.0.0-beta4)')
            for invalid in (b'', v.TOKEN * 2):
                with self.assertRaises(ValueError):
                    v.render(invalid)
