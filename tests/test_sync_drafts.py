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

    def test_author_batch_validates_all_sources_before_writing(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            path, mods = root / "received.json", root / "mods.json"
            mods.write_text("[]", encoding="utf8")
            label = self.base_mods[0]["labels"][0]
            row = dict(self.base_mods[0], label=label, scope="mod")
            del row["labels"]
            batch = dict(format="CML_AUTHOR_BATCH_V1", sources=["draft_2_2", "draft_2_10"], drafts=[row, row])
            text = json.dumps(row)
            for bad in [
                json.dumps(dict(batch, format="CML_AUTHOR_BATCH_V2")),
                json.dumps(dict(batch, sources=["draft_2_2"])),
                json.dumps(dict(batch, sources=["draft_2_2", "draft_2_2"])),
                json.dumps(dict(batch, sources=["draft_2_10", "draft_2_2"])),
                json.dumps(dict(batch, sources=["../2", "draft_2_2"])),
                json.dumps(dict(batch, drafts=[row, None])),
                json.dumps(dict(batch, drafts=[row] * 65, sources=[f"draft_2_{i}" for i in range(65)])),
                json.dumps(dict(batch, drafts=[row, dict(row, id="x" * 131072)])),
                '{"format":"CML_AUTHOR_BATCH_V1","drafts":[\n' + text + ',\n',
                '[\n' + text + ',\nnull\n]', text + '\ntruncated',
                '{"id":"one","id":"two"}',
            ]:
                path.write_text(bad, encoding="utf8")
                with self.assertRaises(ValueError):
                    sync_mod_drafts.sync_once([path], mods, root / "archive", run_build=False)
                self.assertEqual(mods.read_text(encoding="utf8"), "[]")
                self.assertEqual(path.read_text(encoding="utf8"), bad)
            path.write_text(json.dumps(batch), encoding="utf8")
            self.assertEqual(sync_mod_drafts.parse_draft_file(path), [row, row])
            marker = path.with_suffix(".ready")
            marker.write_text("ready:1", encoding="ascii")
            with self.assertRaises(ValueError):
                sync_mod_drafts.sync_once([path], mods, root / "archive", run_build=False)
            self.assertEqual(json.loads(path.read_text(encoding="utf8")), batch)
            marker.unlink()
            stats = sync_mod_drafts.sync_once([path], mods, root / "archive", run_build=False)
            self.assertEqual(stats["mods_added"], 1)
            self.assertEqual(json.loads(path.read_text(encoding="utf8")), [])

    def test_complete_legacy_json_lines_remain_readable(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "drafts.jsonl"
            path.write_text('{"id":"a"}\n\n{"id":"b"}\n', encoding="utf8")
            self.assertEqual(sync_mod_drafts.parse_draft_file(path), [{"id": "a"}, {"id": "b"}])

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

    def test_first_sibling_does_not_claim_second_map_in_same_workshop_item(self):
        sibling = dict(id="independent", workshopId="1111111111", modIds=["OtherMap"],
                       label=dict(key="MapLabel_Other", x=99, y=88, type="Town",
                                  scale=2, text={"en": "Other", "cn": "Other"}))
        merged, stats = sync_mod_drafts.merge_drafts_into_mods(self.base_mods, [sibling, sibling])
        self.assertEqual(stats["mods_added"], 1)
        self.assertEqual(merged[0], self.base_mods[0])
        self.assertEqual(merged[1]["modIds"], ["OtherMap"])
        self.assertEqual(len(merged[1]["labels"]), 1)
        with self.assertRaises(ValueError):
            sync_mod_drafts.merge_drafts_into_mods(merged, [dict(sibling, id="existing_town")])

    def test_verified_workshop_mappings(self):
        records = json.loads((REPO_ROOT / "data/mods.json").read_text(encoding="utf-8"))
        by_mod = {mid: entry["workshopId"] for entry in records for mid in entry["modIds"]}
        self.assertEqual(by_mod["Kentucky Center Manor_Renovation"], "3494693499")
        self.assertEqual(by_mod["BananaBeachHouse"], "3528889511")
        self.assertEqual(by_mod["Atlanta"], by_mod["Atlanta - Safe Zone-Chinese Survivors\u2019 Community"])
        self.assertEqual(by_mod["Uncleredsbunkerb42"], by_mod["UncleRedsBunkerRedux"])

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

    def test_workbench_style_patch_and_limits(self):
        import build
        base = self.base_mods[0]
        old = base["labels"][0]
        old.update(rotation=47, anchorY=0.65, custom="untouched")
        record = {**base, "label": {**old, "minZoom": 8, "maxZoom": 15, "r": 0, "g": 1,
                                       "b": 0.125, "a": 0.45, "anchorX": 0, "scale": 0.123456}}
        del record["label"]["rotation"]
        del record["label"]["anchorY"]
        record["label"]["userDefined"] = True
        result, _ = sync_mod_drafts.merge_drafts_into_mods(self.base_mods, [record])
        final = result[0]["labels"][0]
        self.assertEqual((final["rotation"], final["anchorY"], final["custom"]), (47, 0.65, "untouched"))
        self.assertNotIn("userDefined", final)
        self.assertEqual(final["scale"], 0.123456)
        generated = build.render_label_lua(final)
        for fragment in ("minZoom = 8", "maxZoom = 15", "anchorX = 0", "a = 0.45", "b = 0.125"):
            self.assertIn(fragment, generated)
        for k, v in (("minZoom", 16), ("maxZoom", 25), ("anchorY", -1), ("rotation", 361),
                     ("a", False), ("r", float("nan")), ("g", float("inf")), ("b", "red")):
            with self.subTest(field=k), self.assertRaises(ValueError):
                sync_mod_drafts.normalize_draft_record({**record, "label": {**record["label"], k: v}})
        del record["label"]["maxZoom"]
        with self.assertRaises(ValueError):
            sync_mod_drafts.normalize_draft_record(record)

    def test_exact_removal_is_guarded_and_preserves_the_map(self):
        owner = self.base_mods[0]
        before = owner["labels"][0]
        delete = dict(action="deleteLabel", scope="mod", id=owner["id"], before=before, last=True)
        sibling = dict(owner, id="neighbor", modIds=["Other"], labels=[dict(before, x=42)])
        merged, stats = sync_mod_drafts.merge_drafts_into_mods([owner, sibling], [delete, delete])
        self.assertEqual(merged[0]["labels"], [])
        self.assertTrue(merged[0]["allowEmptyLabels"])
        self.assertEqual(merged[0]["modIds"], owner["modIds"])
        self.assertEqual(merged[1], sibling)
        self.assertEqual(stats["removals"], 2)
        self.assertEqual(owner["labels"], [before])
        restored, _ = sync_mod_drafts.merge_drafts_into_mods(merged, [dict(owner, label=before)])
        self.assertEqual(restored[0], owner)
        for bad in (dict(delete, id="wrong"), dict(delete, last=False), dict(delete, scope="extra"),
                    dict(delete, before=dict(before, x=5001)), dict(delete, before=dict(before, rotation=10)),
                    dict(delete, before=dict(before, text=dict(before["text"], en="Changed")))):
            with self.assertRaises(ValueError):
                sync_mod_drafts.merge_drafts_into_mods([owner], [bad])
        with self.assertRaises(ValueError):
            sync_mod_drafts.merge_drafts_into_mods([dict(owner, labels=[before, before])], [dict(delete, last=False)])

    def test_last_label_still_builds_with_explicit_empty_group(self):
        import validate
        import build
        from unittest.mock import patch

        load_json = validate.load_json
        owner = self.base_mods[0]
        draft = dict(action="deleteLabel", id=owner["id"], scope="mod", last=True, before=owner["labels"][0])
        changed, _ = sync_mod_drafts.merge_drafts_into_mods(load_json("mods.json") + [owner], [draft])

        def load(path):
            return changed if path == "mods.json" else load_json(path)

        with patch.object(validate, "load_json", side_effect=load):
            errors, data = validate.validate_all()
            self.assertEqual(errors, [])
            self.assertTrue(build.build_artifacts(data))
            entry = next(m for m in changed if m["id"] == owner["id"])
            del entry["allowEmptyLabels"]
            errors, _ = validate.validate_all()
            self.assertTrue(any("allowEmptyLabels" in err for err in errors))

    def test_remove_site_and_extra_is_atomic_and_ordered(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            queue = root / "queue"
            queue.mkdir()
            owner = self.base_mods[0]
            before = owner["labels"][0]
            mods = root / "mods.json"
            mods.write_text(json.dumps(self.base_mods), encoding="utf8")
            extra, native = root / "vanilla_extra.json", root / "vanilla_sites.json"
            extra.write_text(json.dumps([dict(id="g", labels=[before, dict(before, key="MapLabel_Second")])]), encoding="utf8")
            site = dict(before, key="MapLabel_CML_Vanilla_1_2")
            sites = {"1_2": {"sourceKey": "MapLabel_River"}, "3_4": {"sourceKey": "MapLabel_River"}}
            native.write_text(json.dumps(dict(sites=sites, overrides={"1_2": site})), encoding="utf8")
            changed = dict(before, rotation=22)
            records = [dict(owner, label=changed),
                       dict(action="deleteLabel", scope="mod", id=owner["id"], before=changed, last=True),
                       dict(action="deleteLabel", scope="extra", id="g", before=before, last=False),
                       dict(action="deleteLabel", scope="vanilla", id="1_2", before=site,
                            sourceKey="MapLabel_Wrong", last=False)]
            def put(idx, rec):
                path = queue / f"draft_300_{idx}.json"
                payload = json.dumps(rec)
                path.write_text(payload, encoding="utf8")
                path.with_suffix(".ready").write_text(f"ready:{len(payload)}", encoding="ascii")
            for i, rec in enumerate(records, 9):
                put(i, rec)
            baseline = [p.read_bytes() for p in (mods, extra, native)]
            with self.assertRaises(ValueError):
                sync_mod_drafts.sync_once([queue], mods, root / "archive", run_build=False)
            self.assertEqual([p.read_bytes() for p in (mods, extra, native)], baseline)
            self.assertEqual(len(list(queue.glob("*.ready"))), 4)
            put(12, dict(records[-1], sourceKey="MapLabel_River"))
            sync_mod_drafts.sync_once([queue], mods, root / "archive", run_build=False)
            self.assertEqual(json.loads(mods.read_text(encoding="utf8"))[0]["labels"], [])
            self.assertEqual(json.loads(extra.read_text(encoding="utf8"))[0]["labels"], [dict(before, key="MapLabel_Second")])
            self.assertEqual(json.loads(native.read_text(encoding="utf8")), dict(sites=sites, overrides={}))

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

    @staticmethod
    def _write_ready_draft(drafts_dir: Path, stem: str, records: list[dict]) -> tuple[Path, Path]:
        json_path = drafts_dir / f"{stem}.json"
        ready_path = drafts_dir / f"{stem}.ready"
        payload = json.dumps(records, ensure_ascii=True) + "\n"
        json_path.write_text(payload, encoding="utf-8")
        norm_len = len(payload.replace("\r\n", "\n").replace("\r", "\n").strip().encode("utf-8"))
        ready_path.write_text(f"ready:{norm_len}\n", encoding="utf-8")
        return json_path, ready_path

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
            self._write_ready_draft(drafts_dir, "draft_1000_1", [d1])

            orig_run_tool = sync_mod_drafts.run_repo_tool
            saw_claimed_during_build = {"ok": False}

            def fake_run_tool(_script):
                # During build, draft_1000_1 is ALREADY atomically claimed on source volume in drafts/.claiming/!
                claim_dir = drafts_dir / ".claiming"
                if (
                    not (drafts_dir / "draft_1000_1.json").exists()
                    and not (drafts_dir / "draft_1000_1.ready").exists()
                    and len(list(claim_dir.glob("*_draft_1000_1.json"))) == 1
                ):
                    saw_claimed_during_build["ok"] = True
                # New draft arrives in its OWN file + .ready during build -> zero race!
                self._write_ready_draft(drafts_dir, "draft_1001_2", [d2])

            sync_mod_drafts.run_repo_tool = fake_run_tool
            try:
                stats1 = sync_mod_drafts.sync_once(
                    [drafts_dir], mods_path=mods_file, archive_dir=archive_dir, run_build=True
                )
            finally:
                sync_mod_drafts.run_repo_tool = orig_run_tool

            self.assertTrue(saw_claimed_during_build["ok"])
            self.assertEqual(stats1["mods_added"], 1)
            self.assertFalse((drafts_dir / "draft_1000_1.json").exists())
            self.assertFalse((drafts_dir / "draft_1000_1.ready").exists())
            self.assertEqual(list((drafts_dir / ".claiming").glob("*")), [])
            self.assertTrue((drafts_dir / "draft_1001_2.json").exists())
            self.assertTrue((drafts_dir / "draft_1001_2.ready").exists())

            # Next tick processes draft_1001_2.json cleanly
            stats2 = sync_mod_drafts.sync_once(
                [drafts_dir], mods_path=mods_file, archive_dir=archive_dir, run_build=False
            )
            self.assertEqual(stats2["mods_added"], 1)
            self.assertFalse((drafts_dir / "draft_1001_2.json").exists())
            self.assertFalse((drafts_dir / "draft_1001_2.ready").exists())
            updated = json.loads(mods_file.read_text(encoding="utf-8"))
            self.assertEqual({m["id"] for m in updated}, {"existing_town", "ind_1", "ind_2"})

    def test_native_and_extra_drafts_are_isolated_and_roll_back(self):
        from unittest.mock import patch

        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            mods, src = root / "mods.json", root / "drafts.json"
            native, extra = root / "vanilla_sites.json", root / "vanilla_extra.json"
            mods.write_text("[]", encoding="utf8")
            for dest in (native, extra):
                dest.write_bytes((REPO_ROOT / "data" / dest.name).read_bytes())
            baseline = native.read_bytes(), extra.read_bytes()
            group = json.loads(extra.read_text(encoding="utf8"))[0]
            label = dict(group["labels"][0], scale=0.75)
            records = [
                dict(scope="extra", id=group["id"], modIds=[], label=label),
                dict(scope="vanilla", id="10754_9926", modIds=[],
                     label=dict(label, key="MapLabel_CML_Vanilla_10754_9926", scale=7)),
            ]
            src.write_text(json.dumps(records), encoding="utf8")
            with patch.object(sync_mod_drafts, "run_repo_tool", side_effect=RuntimeError("validation")):
                with self.assertRaises(RuntimeError):
                    sync_mod_drafts.sync_once([src], mods, root / "archive")
            self.assertEqual((native.read_bytes(), extra.read_bytes()), baseline)
            sync_mod_drafts.sync_once([src], mods, root / "archive", run_build=False)
            self.assertEqual(mods.read_text(), "[]")
            self.assertEqual(json.loads(native.read_text(encoding="utf8"))["overrides"]["10754_9926"]["scale"], 7)
            self.assertEqual(json.loads(extra.read_text(encoding="utf8"))[0]["labels"][0]["scale"], 0.75)
            records[1]["label"].update(rotation=-33.75, a=0.45, anchorX=0)
            records[0]["label"].update(minZoom=5, maxZoom=17)
            src.write_text(json.dumps(records), encoding="utf8")
            sync_mod_drafts.sync_once([src], mods, root / "archive", run_build=False)
            self.assertEqual(json.loads(extra.read_text(encoding="utf8"))[0]["labels"][0]["maxZoom"], 17)
            for k in ("rotation", "a", "anchorX"):
                del records[1]["label"][k]
            records[1]["label"]["scale"] = 2
            src.write_text(json.dumps(records), encoding="utf8")
            sync_mod_drafts.sync_once([src], mods, root / "archive", run_build=False)
            merged = json.loads(native.read_text(encoding="utf8"))["overrides"]["10754_9926"]
            self.assertEqual((merged["rotation"], merged["a"], merged["anchorX"], merged["scale"]), (-33.75, 0.45, 0, 2))
            records[1]["label"]["key"] = "MapLabel_Wrong"
            src.write_text(json.dumps(records), encoding="utf8")
            with self.assertRaises(ValueError):
                sync_mod_drafts.sync_once([src], mods, root / "archive", run_build=False)

    def test_archive_retry_does_not_reapply_merged_draft(self):
        from unittest.mock import patch

        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            drafts, mods, archive = root / "drafts", root / "mods.json", root / "archive"
            drafts.mkdir()
            mods.write_text("[]", encoding="utf-8")
            record = dict(self.base_mods[0])
            record["label"] = record.pop("labels")[0]
            self._write_ready_draft(drafts, "draft_4000_1", [record])
            original_write = sync_mod_drafts._atomic_write_text

            def fail_archive(path, text):
                if path.parent == archive:
                    raise OSError("disk full")
                original_write(path, text)

            with patch.object(sync_mod_drafts, "_atomic_write_text", side_effect=fail_archive):
                with self.assertRaisesRegex(OSError, "disk full"):
                    sync_mod_drafts.sync_once([drafts], mods, archive, run_build=False)
            self.assertEqual(len(list((drafts / ".claiming").glob("*.merged"))), 1)
            merged = json.loads(mods.read_text(encoding="utf-8"))
            self.assertEqual(len(merged), 1)
            merged[0]["labels"][0]["x"] = 9999
            mods.write_text(json.dumps(merged), encoding="utf-8")
            with patch.object(sync_mod_drafts, "run_repo_tool") as build:
                self.assertIsNone(sync_mod_drafts.sync_once([drafts], mods, archive))
                build.assert_not_called()
            self.assertEqual(json.loads(mods.read_text(encoding="utf-8")), merged)
            self.assertEqual(list((drafts / ".claiming").glob("*")), [])
            self.assertEqual(len(list(archive.glob("*_draft_4000_1.json"))), 1)

    def test_recover_abandoned_claim_before_merge(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            drafts, mods = root / "drafts", root / "mods.json"
            drafts.mkdir()
            mods.write_text("[]", encoding="utf-8")
            record = dict(self.base_mods[0])
            record["label"] = record.pop("labels")[0]
            path, _ = self._write_ready_draft(drafts, "draft_4001_1", [record])
            self.assertIsNotNone(sync_mod_drafts._claim_independent_draft(path))
            stats = sync_mod_drafts.sync_once([drafts], mods, root / "archive", run_build=False)
            self.assertEqual(stats["mods_added"], 1)
            self.assertEqual(list((drafts / ".claiming").glob("*")), [])

    def test_r3_i4_ignores_unready_draft_and_restores_claimed_on_build_failure(self):
        with tempfile.TemporaryDirectory() as tmp:
            tmp_dir = Path(tmp)
            drafts_dir = tmp_dir / "drafts"
            drafts_dir.mkdir()
            mods_file = tmp_dir / "mods.json"
            archive_dir = tmp_dir / "archive"
            orig_mods_text = json.dumps(self.base_mods)
            mods_file.write_text(orig_mods_text, encoding="utf-8")

            d1 = {
                "id": "unready_1",
                "name": {"en": "U1", "cn": "U1"},
                "workshopId": "",
                "modIds": ["Unready1"],
                "label": {"key": "MapLabel_U1", "x": 10, "y": 20, "type": "Town", "scale": 3, "text": {"en": "U1", "cn": "U1"}},
            }
            # 1) Missing .ready marker -> MUST NOT be consumed!
            json_path = drafts_dir / "draft_2000_1.json"
            json_path.write_text(json.dumps([d1]), encoding="utf-8")
            self.assertIsNone(
                sync_mod_drafts.sync_once([drafts_dir], mods_path=mods_file, archive_dir=archive_dir, run_build=False)
            )
            self.assertTrue(json_path.exists())

            # 2) Mismatched .ready byte length -> MUST NOT be consumed!
            ready_path = drafts_dir / "draft_2000_1.ready"
            ready_path.write_text("ready:99999\n", encoding="utf-8")
            self.assertIsNone(
                sync_mod_drafts.sync_once([drafts_dir], mods_path=mods_file, archive_dir=archive_dir, run_build=False)
            )
            self.assertTrue(json_path.exists())

            # 3) Valid .ready marker, but validate/build throws -> MUST restore both .json and .ready cleanly!
            self._write_ready_draft(drafts_dir, "draft_2000_1", [d1])
            orig_run_tool = sync_mod_drafts.run_repo_tool

            def boom_tool(_script):
                raise RuntimeError("simulated validate failure")

            sync_mod_drafts.run_repo_tool = boom_tool
            try:
                with self.assertRaises(RuntimeError):
                    sync_mod_drafts.sync_once([drafts_dir], mods_path=mods_file, archive_dir=archive_dir, run_build=True)
            finally:
                sync_mod_drafts.run_repo_tool = orig_run_tool

            self.assertEqual(mods_file.read_text(encoding="utf-8"), orig_mods_text)
            self.assertTrue(json_path.exists())
            self.assertTrue(ready_path.exists())
            self.assertEqual(list((drafts_dir / ".claiming").glob("*")), [])

            # 4) Retry succeeds cleanly and archives via atomic temp write!
            stats_ok = sync_mod_drafts.sync_once([drafts_dir], mods_path=mods_file, archive_dir=archive_dir, run_build=False)
            self.assertEqual(stats_ok["mods_added"], 1)
            self.assertFalse(json_path.exists())
            self.assertFalse(ready_path.exists())
            self.assertEqual(len(list(archive_dir.glob("*_draft_2000_1.json"))), 1)


if __name__ == "__main__":
    unittest.main()
