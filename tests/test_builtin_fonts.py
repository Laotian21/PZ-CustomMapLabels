"""Release contract for the four bundled canvas faces. No game or font libraries required."""
import io
from pathlib import Path
import re
import struct
import sys
import unittest
from unittest.mock import patch
import zipfile

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "tools"))
import check_release as release  # noqa: E402

MEDIA = ROOT / "src" / release.FONT_MEDIA
MANIFEST = "lua/client/generated/CML_CanvasFontsData.lua"
FACES = {"reed": 7001, "rice": 6981, "slate": 7001, "ink": 7001}


class BuiltinFontsTests(unittest.TestCase):
    def test_only_reviewed_files(self):
        names = release.expected_files()
        self.assertIn(release.FONT_MEDIA + "lua/client/CML_CanvasFonts.lua", names)
        self.assertEqual(len(release.FONT_SHA256), 23)
        for relative in release.FONT_SHA256:
            name = release.FONT_MEDIA + relative
            with self.subTest(name=name):
                data = (MEDIA / relative).read_bytes()
                release.check_font_file(name, data)
                with self.assertRaises(ValueError):
                    release.validate_names(names - {name})
                with self.assertRaises(ValueError):
                    release.check_font_file(name, data[:-1])
        for extra in ("ink/face.fnt", "reed/face_2.png", "reed/font.ttf", "extra/face_0.png",
                      "slate/build_fonts.py", "rice/temp.txt", "reed/../rice/face_0.png"):
            with self.subTest(extra=extra), self.assertRaises(ValueError):
                release.validate_names(names | {release.FONT_MEDIA + "cmlfonts/" + extra})

    def test_manifest_and_pages(self):
        text = (MEDIA / MANIFEST).read_text("ascii")
        self.assertEqual(re.findall(r"-- BEGIN (\w+)", text), list(FACES))
        for face, count in FACES.items():
            directory = MEDIA / "cmlfonts" / face
            block = text.split(f"-- BEGIN {face}\n")[1].split(f"-- END {face}\n")[0]
            entry = "face_0.png" if face == "ink" else "face.fnt"
            self.assertIn(f'version=1, id="{face}"', block)
            self.assertIn(f'path="media/cmlfonts/{face}/{entry}"', block)
            self.assertIn(f"pages=2, count={count},", block)
            for i in range(2):
                with (directory / f"face_{i}.png").open("rb") as page:
                    header = page.read(26)
                self.assertEqual(header[:8], b"\x89PNG\r\n\x1a\n")
                self.assertEqual(struct.unpack(">IIBB", header[16:]), (2048, 2048, 8, 6))
            if face == "ink":
                metrics = block.split("metrics=table.concat({")[1].split("}),")[0]
                raw = "".join(re.findall(r'"([A-F0-9]+)"', metrics))
                self.assertEqual(len(raw), count * 21)
                self.assertEqual(set(raw[4::21]), {"0", "1"})
            else:
                lines = (directory / entry).read_text("ascii").splitlines()
                self.assertIn("scaleW=2048 scaleH=2048 pages=2", lines[1])
                self.assertEqual(lines[2:4], [f'page id={i} file="face_{i}.png"' for i in range(2)])
                self.assertEqual(lines[4], f"chars count={count}")
                self.assertEqual(len(lines[5:]), count)
                self.assertEqual({line.split(" page=")[1] for line in lines[5:]}, {"0 chnl=15", "1 chnl=15"})

    def test_snapshot_rechecks_git_blobs_before_writing(self):
        archive = io.BytesIO()
        commit = b"b" * 40
        license_name = release.FONT_MEDIA + "cmlfonts/ink/LICENSE.txt"
        with zipfile.ZipFile(archive, "w") as payload:
            payload.comment = commit
            payload.writestr("src/" + license_name, b"truncated")
            for name in release.expected_files() - {license_name}:
                payload.writestr("src/" + name, b"")
        with patch.object(release.subprocess, "check_output", side_effect=[commit, b"", archive.getvalue()]):
            with self.assertRaisesRegex(ValueError, "ink/LICENSE.txt"):
                release.snapshot(ROOT)  # An existing directory cannot become a new candidate.

    def test_redirected_manifest_and_page_are_rejected(self):
        for filename, original, redirect in ((MANIFEST, b"cmlfonts/reed/", b"cmlfonts/../x/"),
                                             ("cmlfonts/reed/face.fnt", b"face_0.png", b"../bad.png")):
            data = (MEDIA / filename).read_bytes()
            self.assertIn(original, data)
            with self.assertRaises(ValueError):
                release.check_font_file(release.FONT_MEDIA + filename, data.replace(original, redirect))


if __name__ == "__main__":
    unittest.main()
