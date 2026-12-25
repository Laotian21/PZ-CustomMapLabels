import importlib.util
import tempfile
import unittest
from pathlib import Path

from PIL import Image, ImageDraw


ROOT = Path(__file__).resolve().parents[1]
SPEC = importlib.util.spec_from_file_location("build_icon_pack", ROOT / "tools" / "build_icon_pack.py")
MODULE = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(MODULE)


class IconPackBuilderTests(unittest.TestCase):
    def make_sheet(self, cols, rows):
        image = Image.new("RGBA", (cols * 32, rows * 32), (0, 0, 0, 0))
        draw = ImageDraw.Draw(image)
        for row in range(rows):
            for col in range(cols):
                x, y = col * 32, row * 32
                draw.rectangle((x + 7, y + 7, x + 24, y + 24), fill=(20 + col, 40 + row, 90, 255))
        return image

    def test_smart_slices_all_supported_grids(self):
        for cols, rows in ((4, 4), (4, 2), (3, 3)):
            cells = MODULE.slice_sheet_smart(self.make_sheet(cols, rows), cols, rows)
            self.assertEqual(len(cells), cols * rows)
            self.assertTrue(all(cell.getchannel("A").getbbox() for cell in cells))

    def test_neighbour_fragments_are_not_copied(self):
        image = Image.new("RGBA", (128, 32), (0, 0, 0, 0))
        draw = ImageDraw.Draw(image)
        draw.rectangle((4, 4, 24, 24), fill=(255, 0, 0, 255))
        draw.rectangle((68, 4, 88, 24), fill=(0, 255, 0, 255))
        cells = MODULE.slice_sheet_smart(image, 4, 1)
        self.assertEqual(cells[0].getpixel((31, 16))[3], 0)
        self.assertEqual(cells[2].getpixel((0, 16))[3], 0)

    def test_mono_has_no_mask_and_fullcolor_has_matching_mask(self):
        with tempfile.TemporaryDirectory() as tmp:
            out = Path(tmp) / "out"
            sheet = Path(tmp) / "sheet.png"
            self.make_sheet(4, 4).save(sheet)
            manifest = Path(tmp) / "manifest.json"
            manifest.write_text(
                '{"packs":[{"packId":"mono","defaultColorMode":"tint","defaultDisplaySize":36,'
                '"icons":[{"key":"a","sheet":"%s","cols":4,"rows":4,"col":0,"row":0}]},'
                '{"packId":"full","defaultColorMode":"fullcolor","defaultDisplaySize":40,'
                '"icons":[{"key":"a","sheet":"%s","cols":4,"rows":4,"col":1,"row":0}]}]}'
                % (sheet.as_posix(), sheet.as_posix()),
                encoding="utf-8",
            )
            self.assertEqual(MODULE.build(manifest, out), 2)
            self.assertFalse((out / "mono" / "a_mask.png").exists())
            self.assertTrue((out / "full" / "a_mask.png").exists())
            pixel = Image.open(out / "mono" / "a.png").convert("RGBA").getdata()
            self.assertTrue(all(a == 0 or (r, g, b) == (255, 255, 255) for r, g, b, a in pixel))
            with Image.open(out / "full" / "a_mask.png") as mask:
                self.assertEqual(mask.size, (128, 128))


if __name__ == "__main__":
    unittest.main()
