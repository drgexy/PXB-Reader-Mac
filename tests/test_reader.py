import json
import sqlite3
import subprocess
import sys
import tempfile
import unittest
from io import BytesIO
from pathlib import Path

from PIL import Image
from tifffile import TiffFile

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "examples"))
from make_demo import create_demo


class ReaderTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.slide = self.root / "synthetic #1.pxb"
        create_demo(self.slide)
        self.db = sqlite3.connect(self.slide)
        self.addCleanup(self.db.close)

    def cli(self, *args, success=True):
        result = subprocess.run(
            [sys.executable, "-m", "pxb_reader", self.slide, *map(str, args)],
            capture_output=True, text=True,
        )
        if success:
            self.assertEqual(result.returncode, 0, result.stderr)
        else:
            self.assertNotEqual(result.returncode, 0)
        return result

    def test_info_and_preview(self):
        info = json.loads(self.cli("info").stdout)
        self.assertEqual(info["full_dimensions"], [97, 65])
        self.assertEqual(len(info["levels"]), 4)
        self.assertEqual(info["micrometers_per_pixel"], 0.25)
        path = self.root / "preview.png"
        self.cli("preview", path, "--max-side", 50)
        with Image.open(path) as preview:
            self.assertEqual(preview.size, (49, 33))

    def test_cross_tile_region_second_plane(self):
        path = self.root / "region.png"
        self.cli("region", path, 28, 29, 14, 21, "--z", 1)
        with Image.open(path) as region:
            for yy in range(region.height):
                for xx in range(region.width):
                    x, y = 28 + xx, 29 + yy
                    blob, = self.db.execute(
                        "SELECT Title FROM ST_TITLE WHERE xPos=? AND yPos=? AND zPos=1 AND Scale=20",
                        (x // 32, y // 32),
                    ).fetchone()
                    with Image.open(BytesIO(blob)) as tile:
                        self.assertEqual(region.getpixel((xx, yy)), tile.getpixel((x % 32, y % 32)))

    def test_tiff_preserves_every_visible_jpeg(self):
        path = self.root / "slide.tif"
        self.cli("export-tiff", path)
        with TiffFile(path) as tif, path.open("rb") as raw:
            self.assertEqual(len(tif.pages), 2)
            for page, (w, h, scale) in zip(tif.pages, [(97,65,20), (49,33,10)]):
                self.assertEqual((page.imagewidth, page.imagelength), (w, h))
                self.assertEqual(bool(page.is_reduced), scale == 10)
                self.assertEqual(page.tags["ResolutionUnit"].value, 3)
                n, d = page.tags["XResolution"].value
                self.assertAlmostEqual(n / d, 40000 * scale / 20)
                tiles = self.db.execute(
                    "SELECT Title FROM ST_TITLE WHERE zPos=0 AND Scale=? AND yPos<? ORDER BY yPos,xPos",
                    (scale, (h + 31) // 32),
                ).fetchall()
                self.assertEqual(len(tiles), len(page.dataoffsets))
                for (source,), offset, count in zip(tiles, page.dataoffsets, page.databytecounts):
                    raw.seek(offset)
                    self.assertEqual(raw.read(count), source)

    def test_invalid_region_and_existing_output(self):
        path = self.root / "existing.png"
        path.write_bytes(b"keep")
        self.cli("region", path, 0, 0, 10, 10, success=False)
        self.assertEqual(path.read_bytes(), b"keep")
        target = self.root / "out.png"
        self.cli("region", target, 93, 0, 10, 10, success=False)
        self.assertFalse(target.exists())

    def test_incomplete_or_duplicate_grid(self):
        self.db.execute("DELETE FROM ST_TITLE WHERE Scale=10 AND xPos=1 AND yPos=0 AND zPos=0")
        self.db.commit()
        target = self.root / "invalid.tif"
        self.cli("export-tiff", target, success=False)
        self.assertFalse(target.exists())
        self.db.execute("INSERT INTO ST_TITLE SELECT * FROM ST_TITLE WHERE Scale=10 AND xPos=0 AND yPos=0 AND zPos=0")
        self.db.commit()
        self.cli("export-tiff", target, success=False)
        self.assertFalse(target.exists())


if __name__ == "__main__":
    unittest.main()
