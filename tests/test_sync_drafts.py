"""Unit tests for tools/sync_mod_drafts.py (Author Big-Label Workbench sync pipeline)."""

import json
import sys
import tempfile
import unittest
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(REPO_ROOT / "tools"))

import sync_mod_drafts  # noqa: E402


class SyncModDraftsTests(unittest.TestCase):
    def setUp(self):
        self.base_mods = [
            {
                "id": "existing_town",
                "name": {"en": "Existing Town", "cn": "已有城镇"},
                "workshopId": "1111111111",
                "modIds": ["ExistingTownB42"],
                "labels": [
                    {
                        "key": "MapLabel_ExistingTown",
                        "x": 5000,
                        "y": 5000,
                        "type": "Town",
                        "scale": 3.5,
                        "text": {"en": "Existing Town", "cn": "已有城镇"},
                    }
                ],
            }
        ]

    def test_merge_new_mod_with_unicode_escapes(self):
        with tempfile.TemporaryDirectory() as tmp:
            tmp_dir = Path(tmp)
            draft_file = tmp_dir / "draft_mod_labels.json"
            mods_file = tmp_dir / "mods.json"
            archive_dir = tmp_dir / "archive"

            # Exact format emitted by CML_DebugTool.lua (pure ASCII \uXXXX escapes)
            draft_file.write_text(
                '[\n'
                '  {"id":"new_castle","name":{"en":"New Castle","cn":"\\u65b0\\u57ce\\u5821"},'
                '"workshopId":"3999999999","modIds":["NewCastleB42"],'
                '"label":{"key":"MapLabel_NewCastle","x":9794,"y":8731,"type":"Town","scale":3,'
                '"text":{"en":"New Castle","cn":"\\u65b0\\u57ce\\u5821"}}}\n'
                ']\n',
                encoding="utf-8",
            )
            mods_file.write_text(json.dumps(self.base_mods, ensure_ascii=False, indent=2), encoding="utf-8")

            stats = sync_mod_drafts.sync_once(
                [draft_file], mods_path=mods_file, archive_dir=archive_dir, run_build=False
            )
            self.assertEqual(stats["mods_added"], 1)
            self.assertEqual(stats["labels_added"], 1)

            updated = json.loads(mods_file.read_text(encoding="utf-8"))
            self.assertEqual(len(updated), 2)
            self.assertEqual(updated[1]["id"], "new_castle")
            self.assertEqual(updated[1]["name"]["cn"], "新城堡")
            self.assertEqual(updated[1]["labels"][0]["text"]["cn"], "新城堡")

            # Draft queue cleared & archived -> second run is a pure no-op!
            self.assertEqual(json.loads(draft_file.read_text(encoding="utf-8")), [])
            self.assertEqual(len(list(archive_dir.glob("drafts_*.json"))), 1)
            stats2 = sync_mod_drafts.sync_once(
                [draft_file], mods_path=mods_file, archive_dir=archive_dir, run_build=False
            )
            self.assertIsNone(stats2)

    def test_update_existing_mod_label_and_append_alias(self):
        drafts = [
            {
                "id": "existing_town",
                "name": {"en": "Existing Town", "cn": "已有城镇"},
                "workshopId": "1111111111",
                "modIds": ["ExistingTownB42_Lite"],
                "label": {
                    "key": "MapLabel_ExistingTown",
                    "x": 5123,
                    "y": 5456,
                    "type": "Town",
                    "scale": 4.0,
                    "text": {"en": "Existing Town", "cn": "已有城镇(新)"},
                },
            },
            {
                "id": "existing_town",
                "name": {"en": "Existing Town", "cn": "已有城镇"},
                "workshopId": "",
                "modIds": ["ExistingTownB42"],
                "label": {
                    "key": "ExistingTown_Hospital",
                    "x": 5200,
                    "y": 5500,
                    "type": "POI",
                    "scale": 0.6,
                    "text": {"en": "Hospital", "cn": "医院"},
                },
            },
        ]
        merged, stats = sync_mod_drafts.merge_drafts_into_mods(self.base_mods, drafts)
        self.assertEqual(len(merged), 1)
        self.assertEqual(stats["mods_updated"], 2)
        self.assertEqual(stats["labels_updated"], 1)
        self.assertEqual(stats["labels_added"], 1)
        self.assertIn("ExistingTownB42_Lite", merged[0]["modIds"])
        self.assertEqual(len(merged[0]["labels"]), 2)
        self.assertEqual(merged[0]["labels"][0]["x"], 5123)
        self.assertEqual(merged[0]["labels"][0]["text"]["cn"], "已有城镇(新)")
        self.assertEqual(merged[0]["labels"][1]["key"], "MapLabel_ExistingTown_Hospital")

    def test_invalid_draft_rejected_without_touching_mods(self):
        with tempfile.TemporaryDirectory() as tmp:
            tmp_dir = Path(tmp)
            draft_file = tmp_dir / "draft_mod_labels.json"
            mods_file = tmp_dir / "mods.json"
            orig_text = json.dumps(self.base_mods, ensure_ascii=False, indent=2)
            mods_file.write_text(orig_text, encoding="utf-8")
            draft_file.write_text(
                json.dumps(
                    [
                        {
                            "id": "bad mod id!",
                            "modIds": ["X"],
                            "workshopId": "not_digits",
                            "label": {"key": "MapLabel_X", "x": 1, "y": 2, "type": "Town", "scale": 3, "text": {"en": "X", "cn": "X"}},
                        }
                    ]
                ),
                encoding="utf-8",
            )
            with self.assertRaises(ValueError):
                sync_mod_drafts.sync_once([draft_file], mods_path=mods_file, archive_dir=tmp_dir / "arch", run_build=False)
            self.assertEqual(mods_file.read_text(encoding="utf-8"), orig_text)

    def test_i4_shared_workshop_id_never_merges_ambiguously_and_preserves_rotation(self):
        mods = [
            {
                "id": "map_alpha",
                "name": {"en": "Map Alpha", "cn": "甲图"},
                "workshopId": "3580819781",
                "modIds": ["MapAlpha"],
                "labels": [
                    {
                        "key": "MapLabel_Alpha",
                        "x": 100,
                        "y": 200,
                        "type": "POI",
                        "scale": 0.6,
                        "rotation": 90,
                        "anchorX": 0.25,
                        "text": {"en": "Alpha", "cn": "甲"},
                    }
                ],
            },
            {
                "id": "map_beta",
                "name": {"en": "Map Beta", "cn": "乙图"},
                "workshopId": "3580819781",
                "modIds": ["MapBeta"],
                "labels": [],
            },
        ]
        # 1) Updating existing label preserves rotation=90 and anchorX=0.25
        merged1, stats1 = sync_mod_drafts.merge_drafts_into_mods(
            mods,
            [
                {
                    "id": "map_alpha",
                    "name": {"en": "Map Alpha", "cn": "甲图"},
                    "workshopId": "3580819781",
                    "modIds": ["MapAlpha"],
                    "label": {
                        "key": "MapLabel_Alpha",
                        "x": 111,
                        "y": 222,
                        "type": "POI",
                        "scale": 0.8,
                        "text": {"en": "Alpha v2", "cn": "甲2"},
                    },
                }
            ],
        )
        self.assertEqual(stats1["labels_updated"], 1)
        self.assertEqual(merged1[0]["labels"][0]["rotation"], 90)
        self.assertEqual(merged1[0]["labels"][0]["anchorX"], 0.25)
        self.assertEqual(merged1[0]["labels"][0]["x"], 111)

        # 2) Brand-new logical map sharing workshopId 3580819781 MUST NOT attach to map_alpha!
        merged2, stats2 = sync_mod_drafts.merge_drafts_into_mods(
            merged1,
            [
                {
                    "id": "map_gamma",
                    "name": {"en": "Map Gamma", "cn": "丙图"},
                    "workshopId": "3580819781",
                    "modIds": ["MapGamma"],
                    "label": {
                        "key": "MapLabel_Gamma",
                        "x": 300,
                        "y": 400,
                        "type": "Town",
                        "scale": 3.0,
                        "text": {"en": "Gamma", "cn": "丙"},
                    },
                }
            ],
        )
        self.assertEqual(stats2["mods_added"], 1)
        self.assertEqual(len(merged2), 3)
        self.assertEqual(merged2[2]["id"], "map_gamma")

    def test_b5_concurrent_draft_appended_during_build_is_preserved(self):
        with tempfile.TemporaryDirectory() as tmp:
            tmp_dir = Path(tmp)
            draft_file = tmp_dir / "draft_mod_labels.json"
            mods_file = tmp_dir / "mods.json"
            archive_dir = tmp_dir / "archive"

            draft1 = {
                "id": "concurrent_1",
                "name": {"en": "C1", "cn": "C1"},
                "workshopId": "",
                "modIds": ["Concurrent1"],
                "label": {"key": "MapLabel_C1", "x": 10, "y": 20, "type": "Town", "scale": 3, "text": {"en": "C1", "cn": "C1"}},
            }
            draft2 = {
                "id": "concurrent_2",
                "name": {"en": "C2", "cn": "C2"},
                "workshopId": "",
                "modIds": ["Concurrent2"],
                "label": {"key": "MapLabel_C2", "x": 30, "y": 40, "type": "Town", "scale": 3, "text": {"en": "C2", "cn": "C2"}},
            }
            draft_file.write_text(json.dumps([draft1]), encoding="utf-8")
            mods_file.write_text(json.dumps(self.base_mods), encoding="utf-8")

            # Simulate game appending draft2 while validate/build runs!
            orig_run_tool = sync_mod_drafts.run_repo_tool
            called = {"n": 0}

            def fake_run_tool(_script):
                called["n"] += 1
                if called["n"] == 1:
                    draft_file.write_text(json.dumps([draft1, draft2]), encoding="utf-8")

            sync_mod_drafts.run_repo_tool = fake_run_tool
            try:
                stats = sync_mod_drafts.sync_once(
                    [draft_file], mods_path=mods_file, archive_dir=archive_dir, run_build=True
                )
            finally:
                sync_mod_drafts.run_repo_tool = orig_run_tool

            self.assertEqual(stats["mods_added"], 1)
            remaining = json.loads(draft_file.read_text(encoding="utf-8"))
            self.assertEqual(len(remaining), 1)
            self.assertEqual(remaining[0]["id"], "concurrent_2")

    def test_i4_independent_draft_files_zero_write_race(self):
        with tempfile.TemporaryDirectory() as tmp:
            tmp_dir = Path(tmp)
            drafts_dir = tmp_dir / "drafts"
            drafts_dir.mkdir()
            mods_file = tmp_dir / "mods.json"
            archive_dir = tmp_dir / "archive"
            mods_file.write_text(json.dumps(self.base_mods), encoding="utf-8")

            d1 = {
                "id": "ind_1",
                "name": {"en": "Ind1", "cn": "Ind1"},
                "workshopId": "",
                "modIds": ["Ind1"],
                "label": {"key": "MapLabel_Ind1", "x": 1, "y": 2, "type": "Town", "scale": 3, "text": {"en": "Ind1", "cn": "Ind1"}},
            }
            d2 = {
                "id": "ind_2",
                "name": {"en": "Ind2", "cn": "Ind2"},
                "workshopId": "",
                "modIds": ["Ind2"],
                "label": {"key": "MapLabel_Ind2", "x": 3, "y": 4, "type": "Town", "scale": 3, "text": {"en": "Ind2", "cn": "Ind2"}},
            }
            (drafts_dir / "draft_1000_1.json").write_text(json.dumps([d1]), encoding="utf-8")

            orig_run_tool = sync_mod_drafts.run_repo_tool

            def fake_run_tool(_script):
                # New draft arrives in its OWN file during build -> zero race!
                (drafts_dir / "draft_1001_2.json").write_text(json.dumps([d2]), encoding="utf-8")

            sync_mod_drafts.run_repo_tool = fake_run_tool
            try:
                stats1 = sync_mod_drafts.sync_once(
                    [drafts_dir], mods_path=mods_file, archive_dir=archive_dir, run_build=True
                )
            finally:
                sync_mod_drafts.run_repo_tool = orig_run_tool

            self.assertEqual(stats1["mods_added"], 1)
            self.assertFalse((drafts_dir / "draft_1000_1.json").exists())
            self.assertTrue((drafts_dir / "draft_1001_2.json").exists())

            # Next tick processes draft_1001_2.json cleanly
            stats2 = sync_mod_drafts.sync_once(
                [drafts_dir], mods_path=mods_file, archive_dir=archive_dir, run_build=False
            )
            self.assertEqual(stats2["mods_added"], 1)
            self.assertFalse((drafts_dir / "draft_1001_2.json").exists())
            updated = json.loads(mods_file.read_text(encoding="utf-8"))
            self.assertEqual({m["id"] for m in updated}, {"existing_town", "ind_1", "ind_2"})


if __name__ == "__main__":
    unittest.main()
