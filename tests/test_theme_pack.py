"""Run with python -B -m unittest discover -s tests -p test_theme_pack.py."""
from __future__ import annotations

import json
import os
from pathlib import Path
from types import SimpleNamespace
import struct
import sys
import tempfile
import unittest
from unittest.mock import patch
import zlib

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "tools"))
import check_theme_pack as gate


def chunk(name, data):
    return struct.pack(">I", len(data)) + name + data + struct.pack(">I", zlib.crc32(name + data))


def png(w=2, h=2, color=6, rows=None, extra=b"", method=0):
    header = struct.pack(">IIBBBBB", w, h, 8, color, 0, 0, method)
    if rows is None:
        rows = (b"\0" + bytes([255]) * w * (4 if color == 6 else 3)) * h
    packed = zlib.compress(rows) + extra
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", header) + chunk(b"IDAT", packed[:3])
            + chunk(b"IDAT", packed[3:]) + chunk(b"IEND", b""))


def frame(change=None):
    marks = bytearray(129 * 129)
    for i in range(20, 109):
        marks[i] = marks[i*129] = 255
    marks[130] = 150
    if change:
        marks[change[0]] = change[1]
    rows = bytearray()
    for y in range(129):
        rows.append(0)
        for x in range(129):
            rows.extend([1, 2, 3, marks[y*129+x]])
    return png(129, 129, rows=rows)


class ThemePackTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name) / "42"
        self.path = "media/ui/author/badge.png"
        self.image = self.root / self.path
        self.image.parent.mkdir(parents=True)
        self.image.write_bytes(png())
        self.manifest = self.root / gate.MANIFEST
        self.manifest.parent.mkdir(parents=True)
        self.credits = self.root.parent / "credits.json"
        self.credits.write_text(json.dumps({self.path: {"source": "Tester", "license": "CC0-1.0"}}))
        self.preset = {"id": "author.skin", "basePreset": "obsidian", "version": 1,
                       "nameKey": "UI_CML_Theme_author_skin", "colors": {"accent": "#abcDEF"},
                       "assets": {"emblemBadge": {"path": self.path, "width": 2, "height": 2}}}
        self.doc = {"format": "CML_THEMES_V1", "presets": [self.preset]}
        self.save()

    def save(self):
        self.manifest.write_text(json.dumps(self.doc, indent=2), encoding="utf-8")

    def check(self):
        return gate.check_pack(self.root, "Author", self.credits)

    def test_summary_and_shared_file_accounting(self):
        self.doc["presets"].append(dict(self.preset, id="author.b"))
        self.save()
        size = self.manifest.stat().st_size + self.image.stat().st_size
        self.assertEqual(self.check(), {"presets": 2, "files": 1, "bytes": size, "pixels": 8})
        with patch.object(gate, "MAX_BYTES", size), self.assertRaises(ValueError):
            self.check()

    def test_manifest(self):
        for key, bad in (("id", "fake.skin"), ("id", "obsidian"), ("nameKey", "x"), ("code", "x"),
                         ("basePreset", "classic_vanilla"), ("version", True), ("version", 1.5),
                         ("density", "tiny"), ("panelOpacity", 1.1), ("panelOpacity", float("nan")),
                         ("colors", {"accent": "#12345g"}), ("assets", {"bgTexture": None})):
            with self.subTest(key=key, bad=bad), self.assertRaises(ValueError):
                self.doc["presets"] = [dict(self.preset, **{key: bad})]
                self.save()
                self.check()
        self.doc["presets"] = [self.preset, self.preset]
        self.save()
        with self.assertRaisesRegex(ValueError, "duplicate"):
            self.check()
        for bad in (b'{"id":0,"id":1}', b"\n" * 2049, b" " * 32769, b"[" * 5000, b"\xff"):
            self.manifest.write_bytes(bad)
            with self.assertRaises(ValueError):
                self.check()

    def test_pixel_budget(self):
        self.doc["presets"] = [dict(self.preset, id=f"author.x{i}", assets={
            "panelBackdropSprite": {"path": self.path, "width": 1024, "height": 1024}}) for i in range(3)]
        self.save()
        with self.assertRaisesRegex(ValueError, "pixel budget"):
            self.check()

    def test_source_profiles(self):
        vanilla = dict(followMapColor=True, textColor="#123456", haloColor="#F9FaFb")
        mod = dict(followMapColor=False, textColor="#aA22ff", haloColor="#abcdef")
        profiles = {"vanilla": vanilla, "mod": mod}
        self.preset.update(sourceProfiles=profiles, panelOpacity=0, version=999999)
        self.save()
        self.assertEqual(self.check()["presets"], 1)
        bad = [None, [], {}, {"vanilla": vanilla}, {"mod": mod}, dict(profiles, other={}),
               dict(profiles, vanilla=None), dict(profiles, mod=[])]
        for name, profile in profiles.items():
            for key in profile:
                bad.append(dict(profiles, **{name: {k: v for k, v in profile.items() if k != key}}))
            for key, value in (("followMapColor", 1), ("followMapColor", "true"), ("textColor", "#12345600"),
                               ("textColor", "#123456\n"), ("haloColor", "#GG0000"), ("haloColor", None),
                               ("alpha", 1)):
                bad.append(dict(profiles, **{name: dict(profile, **{key: value})}))
        for invalid in bad:
            with self.subTest(invalid=invalid), self.assertRaisesRegex(ValueError, "sourceProfiles"):
                self.preset["sourceProfiles"] = invalid
                self.save()
                self.check()

    def test_provider_limits_and_identity(self):
        def check(*items):
            raw = json.dumps(dict(self.doc, presets=items)).encode()
            return gate.declarations(raw, "author")
        entries = [dict(self.preset, id=f"author.x{i}") for i in range(16)]
        self.assertEqual(check(*entries)[0], 16)
        with self.assertRaisesRegex(ValueError, "presets count"):
            check(*entries, self.preset)
        with self.assertRaisesRegex(ValueError, "duplicate"):
            check(self.preset, dict(self.preset, version=2))
        with self.assertRaisesRegex(ValueError, "conflicting dimensions"):
            check(self.preset, dict(entries[0], assets={"watermark": dict(path=self.path, width=2, height=3)}))
        for owner in ("obsidian", "classic_vanilla", "cml", "custommaplabels", "custommaplabels_packs",
                      "x" * 49, "_abc", "a.b"):
            with self.subTest(owner=owner), self.assertRaisesRegex(ValueError, "provider"):
                gate.declarations(self.manifest.read_bytes(), owner)
        for key, value in (("version", 1000000), ("panelOpacity", False), ("density", {}),
                           ("id", "author." + "x" * 41), ("nameKey", "UI_CML_Theme_" + "a" * 88)):
            with self.subTest(key=key), self.assertRaises(ValueError):
                check(dict(self.preset, **{key: value}))

    def test_credits(self):
        for data in ({}, {self.path: {"source": "A"}}, {self.path: {"source": " ", "license": "x"}}):
            self.credits.write_text(json.dumps(data))
            with self.assertRaises(ValueError):
                self.check()

    def test_paths_and_extra_payload(self):
        for path in ("C:/badge.png", "media/ui/Author/badge.png", "media/ui/author/../badge.png",
                     "media/ui/author//badge.png", "media/ui/author/a.png:foo", "media/ui/other/badge.png",
                     "media/ui/author/a\\b.png", "https://example.org/x.png"):
            self.preset["assets"]["emblemBadge"]["path"] = path
            self.save()
            with self.subTest(path=path), self.assertRaisesRegex(ValueError, "unsafe asset path"):
                self.check()
        self.preset["assets"]["emblemBadge"]["path"] = self.path
        self.save()
        self.image.with_suffix(".lua").write_bytes(b"")
        with self.assertRaisesRegex(ValueError, "undeclared"):
            self.check()

    def test_hard_link(self):
        try:
            os.link(self.image, self.root.parent / "second.png")
        except OSError:
            self.assert_link_metadata_rejected(st_nlink=2)
            return
        with self.assertRaisesRegex(ValueError, "regular file"):
            self.check()

    def test_symlink(self):
        try:
            (self.image.parent / "link").symlink_to(self.root, target_is_directory=True)
        except OSError:
            self.assert_link_metadata_rejected(st_mode=gate.stat.S_IFLNK)
            return
        with self.assertRaisesRegex(ValueError, "link"):
            self.check()

    def assert_link_metadata_rejected(self, **change):
        # Windows may disallow creation of test links. Still exercise the
        # complete gate with the metadata lstat would return in that case.
        original = Path.lstat
        def inspect(path, *args, **kwargs):
            if path != self.image:
                return original(path, *args, **kwargs)
            fields = dict(st_mode=gate.stat.S_IFREG, st_file_attributes=0, st_nlink=1)
            fields.update(change)
            return SimpleNamespace(**fields)
        with patch.object(Path, "lstat", inspect), self.assertRaisesRegex(ValueError, "link|regular file"):
            self.check()

    def test_windows_reparse(self):
        self.assert_link_metadata_rejected(st_file_attributes=gate.stat.FILE_ATTRIBUTE_REPARSE_POINT)

    def test_decode(self):
        for mode in range(5):
            self.image.write_bytes(png(rows=(bytes([mode])+b"\xff"*8)*2))
            self.assertEqual(self.check()["files"], 1)
        self.assertEqual(gate.decode_png(png(color=2), 2, 2, "bgTexture"), 3)
        data = png()
        for raw in (data[:20], data[:-1], data+b"!", data[:-1]+bytes([data[-1]^1]), png(color=2),
                    png(method=1), png(1, 1), png(rows=b"\0"*18), png(rows=b"\5"+b"\xff"*17),
                    png(rows=b"\0"*500000), png(rows=b"\0"), png(extra=zlib.compress(b"second"))):
            self.image.write_bytes(raw)
            with self.assertRaises(ValueError):
                self.check()

    def test_frame(self):
        self.assertEqual(gate.decode_png(frame(), 129, 129, "ninePatchFrame"), 4)
        for change in ((0, 255), (25, 0), (25*129, 0), (29, 128), (1, 255), (130, 0)):
            with self.subTest(change=change), self.assertRaises(ValueError):
                gate.decode_png(frame(change), 129, 129, "ninePatchFrame")


if __name__ == "__main__":
    unittest.main()
