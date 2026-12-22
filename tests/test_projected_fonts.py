"""Every projected BMFont glyph must match the shipped descriptor."""
from pathlib import Path
import subprocess
import sys
import unittest


class ProjectionTests(unittest.TestCase):
    def test_projection_indexes(self):
        script = Path(__file__).resolve().parents[1] / 'tools/fonts/build_projected.py'
        subprocess.run([sys.executable, '-B', str(script), '--check'], check=True)


if __name__ == '__main__':
    unittest.main()
