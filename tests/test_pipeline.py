#!/usr/bin/env python3
"""Automated tests for tools/validate.py, tools/build.py, and mod packaging hygiene."""

from __future__ import annotations

import copy
import json
import pathlib
import re
import subprocess
import sys
import unittest

REPO_ROOT = pathlib.Path(__file__).resolve().parent.parent
TOOLS_DIR = REPO_ROOT / "tools"
sys.path.insert(0, str(TOOLS_DIR))

import validate  # noqa: E402
import build  # noqa: E402


class PipelineTests(unittest.TestCase):
    def test_validate_passes_on_repo_data(self) -> None:
        errors, data = validate.validate_all()
        self.assertEqual(errors, [], f"Unexpected validation errors: {errors}")
        self.assertGreaterEqual(len(data["mods"]), 98)
        self.assertEqual(len(data["vanilla_rewrites"]), 42)

    def test_map_names_are_per_logical_id(self) -> None:
        _, data = validate.validate_all()
        files = build.build_artifacts(data)
        for lang in ("CN", "EN"):
            ui = next(json.loads(text) for path, text in files.items()
                      if path.name == "UI.json" and lang in path.parts and "CustomMapLabels" in path.parts)
            for entry in data["mods"]:
                self.assertEqual(ui["UI_CML_MapName_" + entry["id"]], entry["name"][lang.lower()])

    def test_author_template_names_and_ranges(self) -> None:
        _, data = validate.validate_all()
        limits = {"Town": (0,13), "Forest": (0,13), "Building": (13.5,16.5),
                  "POI": (13.5,16.5), "Street": (13.5,24), "Lake": (0,14.5),
                  "Pond": (0,16), "River": (0,24)}
        for key, pair in limits.items():
            template = data["templates"][key]
            self.assertEqual((template["minZoom"], template["maxZoom"]), pair)
            for prefix in ("UI_CML_Template_", "UI_CML_Template_Use_"):
                for language in ("cn", "en"):
                    self.assertTrue(data["ui_strings"][prefix + key][language].strip())

    def test_ascii_lua_preserves_unicode_map_ids(self) -> None:
        encoded = build.lua_str("Survivors\u2019 \U0001f3e0")
        self.assertTrue(encoded.isascii())
        self.assertIn("string.char(8217)", encoded)
        self.assertIn("string.char(226, 128, 153)", encoded)
        self.assertIn("string.char(55356, 57312)", encoded)
        for path in (REPO_ROOT / "src").rglob("*.lua"):
            self.assertTrue(path.read_bytes().isascii(), str(path))

    def test_reload_stamp_covers_translations_across_all_modules(self) -> None:
        _, data = validate.validate_all()

        def stamp():
            files = build.build_artifacts(data)
            modules = {p.stem: body for p, body in files.items() if p.suffix == ".lua"}
            self.assertEqual(len(modules), 5)
            stamps = set()
            for name, body in modules.items():
                self.assertTrue(body.isascii())
                marker = re.search(r'_readBuild\("([^"]+)", "([a-f0-9]+)", (\d+)', body)
                self.assertIsNotNone(marker)
                self.assertEqual(marker[1], name)
                stamps.add(marker[2])
            self.assertEqual(len(stamps), 1)
            return stamps.pop()

        first = stamp()
        self.assertEqual(first, stamp())
        data["mods"][0]["labels"][0]["text"]["cn"] += "ABC"
        self.assertNotEqual(first, stamp())

    def test_build_check_has_no_drift(self) -> None:
        proc = subprocess.run(
            [sys.executable, str(TOOLS_DIR / "build.py"), "--check"],
            cwd=str(REPO_ROOT),
            capture_output=True,
            text=True,
            check=False,
        )
        self.assertEqual(proc.returncode, 0, f"build.py --check failed:\n{proc.stdout}\n{proc.stderr}")

    def test_circular_template_inheritance_is_rejected(self) -> None:
        errors: list[str] = []
        templates = {
            "A": {"inherits": "B"},
            "B": {"inherits": "A"},
        }
        validate.resolve_template("A", templates, errors)
        self.assertTrue(any("circular inheritance" in e for e in errors))

    def test_conflicting_translations_are_rejected(self) -> None:
        _, data = validate.validate_all()
        templates = data["templates"]
        errors: list[str] = []
        key_translations: dict[str, tuple[str, str, str]] = {}
        lbl1 = {
            "key": "MapLabel_TestConflict",
            "x": 100,
            "y": 200,
            "type": "Town",
            "text": {"en": "Town A", "cn": "城镇A"},
        }
        lbl2 = copy.deepcopy(lbl1)
        lbl2["text"]["cn"] = "城镇B"
        validate.validate_label(lbl1, "ctx1", templates, key_translations, errors)
        validate.validate_label(lbl2, "ctx2", templates, key_translations, errors)
        self.assertTrue(any("conflicting translation" in e for e in errors))

    def test_no_legacy_txt_translations_or_duplicate_mod_info(self) -> None:
        mod_root = REPO_ROOT / "src" / "CustomMapLabels"
        self.assertFalse((mod_root / "mod.info").exists(), "Duplicate top-level mod.info should be removed")
        self.assertTrue((mod_root / "42" / "mod.info").exists(), "42/mod.info must exist")

        translate_root = mod_root / "42" / "media" / "lua" / "shared" / "Translate"
        txt_files = list(translate_root.rglob("*.txt"))
        self.assertEqual(txt_files, [], f"Legacy .txt translation files should be removed: {txt_files}")

        for lang in ("CN", "EN"):
            for fname in ("MapLabel.json", "UI.json"):
                p = translate_root / lang / fname
                self.assertTrue(p.exists(), f"Missing {p}")
                parsed = json.loads(p.read_text(encoding="utf-8"))
                self.assertIsInstance(parsed, dict)
                self.assertGreater(len(parsed), 0)

    def test_mod_info_version_is_v3(self) -> None:
        mod_info = (REPO_ROOT / "src" / "CustomMapLabels" / "42" / "mod.info").read_text(encoding="utf-8")
        self.assertIn("id=CustomMapLabels", mod_info)
        self.assertIn("modversion=3.0.0", mod_info)

        packs_root = REPO_ROOT / "src" / "CustomMapLabels_Packs"
        packs_info_path = packs_root / "42" / "mod.info"
        self.assertTrue(packs_info_path.exists(), "Expansion 42/mod.info must exist")
        packs_info = packs_info_path.read_text(encoding="utf-8")
        self.assertIn("id=CustomMapLabels_Packs", packs_info)
        self.assertIn("require=\\CustomMapLabels", packs_info)
        self.assertIn("modversion=3.0.0", packs_info)

        packs_translate = packs_root / "42" / "media" / "lua" / "shared" / "Translate"
        for lang in ("CN", "EN"):
            p = packs_translate / lang / "UI.json"
            self.assertTrue(p.exists(), f"Missing expansion translation {p}")
            parsed = json.loads(p.read_text(encoding="utf-8"))
            self.assertIsInstance(parsed, dict)
            self.assertGreater(len(parsed), 0)

    def test_core_mod_has_no_expansion_requires(self) -> None:
        core_lua_dir = REPO_ROOT / "src" / "CustomMapLabels" / "42" / "media" / "lua" / "client"
        forbidden = (
            "CML_Json",
            "CML_PackSchema",
            "CML_Storage",
            "CML_PackManager",
            "CML_PackManagerUI",
            "CML_PackExporter",
            "CML_PackTools",
            "CML_SelectionTool",
            "CML_Packs_Options",
            "CML_Packs_Bootstrap",
        )
        for lua_file in sorted(core_lua_dir.glob("*.lua")):
            text = lua_file.read_text(encoding="utf-8")
            for mod_name in forbidden:
                self.assertNotIn(
                    f'require("{mod_name}")',
                    text,
                    f"Core file {lua_file.name} must not require expansion module {mod_name}",
                )


if __name__ == "__main__":
    unittest.main()
