#!/usr/bin/env python3
"""Automated tests for tools/validate.py, tools/build.py, and mod packaging hygiene."""

from __future__ import annotations

import copy
import json
import pathlib
import subprocess
import sys
import unittest

REPO_ROOT = pathlib.Path(__file__).resolve().parent.parent
TOOLS_DIR = REPO_ROOT / "tools"
sys.path.insert(0, str(TOOLS_DIR))

import validate  # noqa: E402


class PipelineTests(unittest.TestCase):
    def test_validate_passes_on_repo_data(self) -> None:
        errors, data = validate.validate_all()
        self.assertEqual(errors, [], f"Unexpected validation errors: {errors}")
        self.assertGreaterEqual(len(data["mods"]), 98)
        self.assertEqual(len(data["vanilla_rewrites"]), 42)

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


if __name__ == "__main__":
    unittest.main()
