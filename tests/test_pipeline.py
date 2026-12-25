#!/usr/bin/env python3
"""Automated tests for tools/validate.py, tools/build.py, and mod packaging hygiene."""

from __future__ import annotations

import copy
import json
import pathlib
import re
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

REPO_ROOT = pathlib.Path(__file__).resolve().parent.parent
TOOLS_DIR = REPO_ROOT / "tools"
sys.path.insert(0, str(TOOLS_DIR))

import validate  # noqa: E402
import build  # noqa: E402
import check_release  # noqa: E402


class PipelineTests(unittest.TestCase):
    def test_canvas_toolbar_translations(self) -> None:
        toolbar = build.PACKS_MOD_42_ROOT / "media/lua/client/CML_CanvasToolbar.lua"
        source = toolbar.read_text(encoding="ascii")
        # The toolbar constructs its translation keys at runtime. Lua UI
        # doubles echo key names and cannot detect an untranslated caption.
        captions = set(re.findall(r'\btr\("(\w+)"', source))
        captions.update(re.findall(r'\b(?:command|add|overflow)\("(\w+)"\)', source))
        captions.update({"pointSelect", "manageLayers", "vertices", "iconMode"})
        labels = validate.load_json("ui_strings_packs.json")
        for caption in sorted(captions):
            key = "UI_CML_BoardBar_" + caption
            with self.subTest(key=key):
                for language in ("cn", "en"):
                    self.assertTrue(labels[key][language].strip())
                    self.assertNotEqual(labels[key][language], key)

    def test_b42_ui_rejects_bare_percent(self) -> None:
        load = validate.load_json

        def with_bad_labels(name):
            result = load(name)
            if name == "ui_strings_packs.json":
                result["UI_CML_Test_Literal"] = {"en": "Shadow (%)", "cn": "填充（%）"}
                result["UI_CML_Test_Alpha"] = {"en": "Alpha %", "cn": "透明度 %1"}
            return result

        with patch.object(validate, "load_json", side_effect=with_bad_labels):
            errors, _ = validate.validate_all()
        self.assertEqual(len(errors), 3, errors)
        self.assertTrue(all("unescaped percent" in message for message in errors))

    def test_release_inventory(self) -> None:
        check_release.check_tree(REPO_ROOT / "src")
        names = check_release.expected_files()
        assets = {name for name in names if "/media/ui/cml/" in name}
        icons = {name for name in assets if "/icons/" in name}
        hdicons = {name for name in assets if "/hdicons/" in name}
        self.assertEqual(len(assets - icons - hdicons), 17)
        # 392 primary PNGs plus 304 masks.  The pure-white cml_mono pack
        # intentionally has no redundant mask files.
        self.assertEqual(len(hdicons), 696)
        filenames = {name.rsplit("/", 1)[-1] for name in icons}
        self.assertEqual(len(filenames), 64)
        self.assertEqual(len(icons), len(filenames) * 3)
        for size in (16, 24, 32):
            variants = {name.rsplit("/", 1)[-1] for name in icons if f"/icons/{size}/" in name}
            self.assertEqual(variants, filenames)
        with self.assertRaises(ValueError):
            check_release.validate_names(names - {min(assets)})
        for extra in ("my_labels_0.json", "packs/private.json", "editing_lock.json", "drafts/x.ready",
                      "sync.bat", "sync.py", "media/lua/client/CML_LocalTemp.lua"):
            with self.assertRaises(ValueError):
                check_release.validate_names(names | {"CustomMapLabels/42/" + extra})
        with self.assertRaises(ValueError):
            check_release.validate_names(names - {"CustomMapLabels_Packs/42/mod.info"})

    def test_mod_selector_translations_and_fallbacks(self) -> None:
        _, data = validate.validate_all()
        files = build.build_artifacts(data)
        names = check_release.expected_files()
        titles = {"CN": [], "EN": []}
        for root in (build.MOD_42_ROOT, build.PACKS_MOD_42_ROOT):
            manifest = root / "mod.info"
            self.assertNotIn(manifest, files)
            lines = manifest.read_text(encoding="utf-8").splitlines()
            self.assertIn("author=LaoTian, Gardenia", lines)
            author_lines = [line.partition("=")[2] for line in lines if line.startswith("author=")]
            self.assertEqual(len(author_lines), 1)
            self.assertTrue(author_lines[0].isascii() and author_lines[0].isprintable())
            for lang in ("CN", "EN"):
                path = root / "media/lua/shared/Translate" / lang / "Mod.json"
                relative = path.relative_to(REPO_ROOT / "src").as_posix()
                with self.subTest(file=relative):
                    self.assertIn(relative, names)
                    with self.assertRaises(ValueError):
                        check_release.validate_names(names - {relative})
                    fields = json.loads(path.read_text(encoding="utf-8"))
                    self.assertEqual(set(fields), {"name", "description"})
                    titles[lang].append(fields["name"])
                    if lang == "CN":
                        self.assertEqual(fields, json.loads(files[path]))
                        for key, text in fields.items():
                            self.assertIn(f"{key}={text}", lines)
                            self.assertRegex(text, r"[\u4e00-\u9fff]")
                            self.assertNotRegex(text.replace("B42", ""), r"[a-zA-Z]")
                        # ISRichTextPanel only wraps at spaces or explicit breaks.
                        self.assertLessEqual(max(map(len, fields["description"].split(" "))), 14)
                    else:
                        self.assertNotIn(path, files)
                        for text in fields.values():
                            self.assertTrue(text.strip() and text.isascii() and text.isprintable())
        self.assertEqual(titles["CN"][1], titles["CN"][0] + " - 拓展包")
        self.assertEqual(titles["EN"][1], titles["EN"][0] + ": Packs")

    def test_mod_metadata_preserves_author_input_and_checks_independent_english(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            root = pathlib.Path(directory)
            manifest = root / "mod.info"
            folder = root / "media/lua/shared/Translate"
            english = folder / "EN/Mod.json"
            english.parent.mkdir(parents=True)
            en = {"name": "Labels", "description": "Labels for maps"}
            english.write_text(json.dumps(en), encoding="utf-8")
            original = ("name=[B42] 原名 Labels\nid=Test\nauthor=原作者\nposter=a.png\nposter=b.png\n"
                        "require=\\Base\ndescription=Maps. 原文：A=B，保留空格。  \n")
            manifest.write_bytes(original.encode("utf-8"))
            files = build.mod_metadata(root)
            self.assertEqual(set(files), {folder / "CN/Mod.json"})
            self.assertEqual(json.loads(files[folder / "CN/Mod.json"]),
                             {"name": "[B42] 原名 Labels", "description": "Maps. 原文：A=B，保留空格。  "})
            self.assertEqual(manifest.read_bytes(), original.encode("utf-8"))
            for bad in ({**en, "name": "Title\nid=Other"}, {**en, "description": "中文"},
                        {**en, "author": "Other"}, {"name": "Labels"}, [], {**en, "name": None}):
                english.write_text(json.dumps(bad), encoding="utf-8")
                with self.subTest(bad=bad), self.assertRaises(ValueError):
                    build.mod_metadata(root)
            english.write_text(json.dumps(en), encoding="utf-8")
            for sample in (original + "name=Duplicate\n", original.split("description=")[0], "name= \ndescription=x"):
                manifest.write_text(sample, encoding="utf-8")
                with self.assertRaises(ValueError):
                    build.mod_metadata(root)

    def test_literal_ui_keys_resolve_in_both_languages(self) -> None:
        root = REPO_ROOT / "src"
        optional = {"UI_CML_Packs_Title", "UI_CML_Btn_ExportArea"}
        pattern = re.compile(r'\b(?:getText|tr|uiText|translate|text)\(\s*"(UI_CML_\w+)"\s*[,)]')
        prefixes = {
            "CML_PackDesk.lua": "Manage",
            "CML_PackGuide.lua": "Guide",
            "CML_NoteOverlap.lua": "Overlap",
            "CML_StyleEditor.lua": "Style",
            "CML_ConflictUI.lua": "Conflict",
        }
        for language in ("CN", "EN"):
            available = set()
            for mod in (check_release.CORE, check_release.PACKS):
                folder = root / mod / "42" / "media" / "lua"
                ui = folder / "shared" / "Translate" / language / "UI.json"
                names = json.loads(ui.read_text(encoding="utf-8"))
                self.assertFalse(available.intersection(names))
                available.update(names)
                for path in (folder / "client").rglob("*.lua"):
                    source = path.read_text(encoding="ascii")
                    expected = set(pattern.findall(source))
                    if path.name in prefixes:
                        suffixes = set(re.findall(r'\btr\(\s*"(\w+)"\s*[,)]', source))
                        if path.name == "CML_ConflictUI.lua":
                            suffixes.update(re.findall(r'\bbutton\(\s*"(\w+)"', source))
                        expected.update(f"UI_CML_{prefixes[path.name]}_{key}" for key in suffixes)
                    missing = expected - available
                    if mod == check_release.CORE and path.name == "CML_DebugTool.lua":
                        # Callbacks registered only when the addon is enabled.
                        missing -= optional
                    self.assertFalse(missing, (path, language, missing))
            self.assertTrue(optional <= available)

    def test_release_guidance_in_both_languages(self) -> None:
        _, data = validate.validate_all()
        for text in build.generate_workshop_docs(data["mods"]):
            for token in ("CustomMapLabels_Packs", "42.23", "mod_storage", "CML", "Shift"):
                self.assertIn(token, text)
            self.assertNotIn("Compatible with all map mods", text)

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
        packs_dir = REPO_ROOT / "src" / "CustomMapLabels_Packs" / "42" / "media" / "lua" / "client"
        forbidden = {p.stem for p in packs_dir.rglob("*.lua")}
        for lua_file in sorted(core_lua_dir.rglob("*.lua")):
            text = lua_file.read_text(encoding="utf-8")
            dependencies = set(re.findall(r"""\brequire\s*\(?\s*["'](?:[^"']*/)?(CML_\w+)["']""", text))
            self.assertFalse(dependencies & forbidden, f"Expansion dependency in {lua_file}")


if __name__ == "__main__":
    unittest.main()
