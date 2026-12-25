"""Check the shipped catalogs and the Lua call sites that display them."""
import json
import re
import unittest
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
LUA = [ROOT / "src" / mod / "42/media/lua" for mod in ("CustomMapLabels", "CustomMapLabels_Packs")]
PREFIXES = {
    "CML_IconCatalogUI.lua": "IconCatalog",
    "CML_UnifiedMarkersUI.lua": "Overview",
    "CML_CanvasShareUI.lua": "CanvasShareUI",
    "CML_PersonalBrowse.lua": "Labels",
    "CML_TextDiagnosticUI.lua": "TextDiag",
    "CML_Coverage.lua": "Coverage",
    "CML_ResultCards.lua": "Results",
}
KEY = re.compile(r"""["'](UI_CML_\w*[a-zA-Z0-9])["'](?!\s*\.\.)""")
TOKEN = re.compile(r"""--[^\n]*|"(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*'|[A-Za-z_]\w*|[^\s]""")
CAPTION = {"ISButton:new": 4, "newButton": 4, "newChip": 4, "setTitle": 0, "setTooltip": 0,
           "drawText": 0, "drawTextCentre": 0, "drawTextRight": 0}


def literal_captions(source):
    """Only inspect the caption argument. Ignore keys passed through translation calls."""
    tokens = [m for m in TOKEN.finditer(source) if not m[0].startswith("--")]
    for i, token in enumerate(tokens[:-1]):
        name = token[0]
        if name == "new" and i >= 2 and tokens[i-2][0] == "ISButton" and tokens[i-1][0] == ":":
            name = "ISButton:new"
        if name not in CAPTION or tokens[i+1][0] != "(":
            continue
        depth = arg = 0
        for j in range(i+2, len(tokens)):
            value = tokens[j][0]
            if not depth and arg == CAPTION[name]:
                if value[0] in "\"'":
                    yield name, value[1:-1], source.count("\n", 0, tokens[j].start())+1
                break
            if value in "([{":
                depth += 1
            elif value in ")]}":
                if not depth:
                    break
                depth -= 1
            elif value == "," and not depth:
                arg += 1


class UiStaticHygieneTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.files = {p: p.read_text("ascii") for root in LUA for p in (root / "client").rglob("*.lua")}
        cls.catalogs = {}
        for lang in ("CN", "EN"):
            keys = {}
            for root in LUA:
                data = json.loads((root / f"shared/Translate/{lang}/UI.json").read_text("utf8"))
                keys.update(data)
            cls.catalogs[lang] = keys

    def test_complete_literal_keys_including_toolbar_descriptors(self):
        for lang, catalog in self.catalogs.items():
            for path, text in self.files.items():
                required = set(KEY.findall(text))
                self.assertFalse(required-catalog.keys(), (path.name, lang, sorted(required-catalog.keys())))
            for k, v in catalog.items():
                if k.startswith("UI_CML_"):
                    self.assertTrue(v.strip() and "UI_CML_" not in v, (lang, k))
            for source in ("Personal", "Canvas", "Pack"):
                self.assertTrue(catalog[f"UI_CML_Mix_{source}Chip"].strip())
            for suffix in ("Checked", "AllCount", "Page", "ConfirmHide", "ConfirmShow", "Saved"):
                self.assertIn("%1", catalog[f"UI_CML_Labels_{suffix}"])

    def test_prefixed_ui_calls_are_resolved_once(self):
        for path, text in self.files.items():
            prefix = PREFIXES.get(path.name)
            if not prefix:
                continue
            required = set()
            for name, group in ((r"(?<![\w.])tr", prefix), (r"Cards\.tr", "Results"), (r"\bmix", "Mix")):
                for literal in re.findall(name+r"""\(\s*["'](\w+)["']\s*[,)]""", text):
                    self.assertFalse(literal.startswith("UI_CML_"), (path, literal, "double prefix"))
                    required.add(f"UI_CML_{group}_{literal}")
            for lang, catalog in self.catalogs.items():
                self.assertFalse(required-catalog.keys(), (path.name, lang, sorted(required-catalog.keys())))

    def test_no_bare_translation_keys_or_english_button_literals(self):
        for path, text in self.files.items():
            for name, caption, line in literal_captions(text):
                self.assertNotIn("UI_CML_", caption, (path.name, line, caption))
                if name in ("ISButton:new", "setTitle", "newButton", "newChip"):
                    self.assertFalse(re.search("[A-Za-z]{2,}", caption), (path.name, line, caption))

    def test_checker_distinguishes_translated_captions_from_keys_and_callbacks(self):
        bad = 'ISButton:new(1, math.max(2, 3), w, h,\n "Recent", p, f); b:setTitle("UI_CML_Mix_PackChip")'
        self.assertEqual([c for _, c, _ in literal_captions(bad)], ["Recent", "UI_CML_Mix_PackChip"])
        good = 'ISButton:new(1,2,3,4,tr("Recent"),self,fn); b:setTitle(getText("UI_CML_Mix_PackChip"))'
        self.assertEqual(list(literal_captions(good)), [])

    def test_p325_overview_and_vanilla_bridge_regressions(self):
        overview = (ROOT / "src/CustomMapLabels_Packs/42/media/lua/client/CML_UnifiedMarkersUI.lua").read_text("ascii")
        bootstrap = (ROOT / "src/CustomMapLabels_Packs/42/media/lua/client/CML_Packs_Bootstrap.lua").read_text("ascii")
        hooks = (ROOT / "src/CustomMapLabels/42/media/lua/client/CML_Hooks.lua").read_text("ascii")
        self.assertNotIn('list:addItem("["', overview)
        self.assertIn('local actionLabels={inspect="Inspect",locate="Locate",copy_to_canvas="Copy",edit_original="EditOriginal",open_pack="OpenPack",override_canvas="OverrideCanvas"}', overview)
        self.assertIn('sourceLabels={canvas="Canvas",vanilla_note="VanillaNote",vanilla_icon="VanillaIcon",pack="Pack"}', overview)
        self.assertIn('actionPanel.render=function(self)', overview)
        self.assertIn('panel._cmlAdvancedCanvasEntry', bootstrap)
        self.assertIn('panel.removeBtn', bootstrap)
        self.assertIn('b:setVisible(not busy and panel:isVisible())', bootstrap)
        self.assertIn('local function reconcileNativeSymbolEditing(ui)', hooks)
        self.assertIn('if not visible and panel.currentTool', hooks)
        self.assertIn('if not editing then MapText.pause(ui) end', hooks)
        self.assertIn('if ui._cmlNativeEditing==nil then', hooks)

    def test_p325_stale_pack_deduplication_is_strict(self):
        bootstrap = (ROOT / "src/CustomMapLabels_Packs/42/media/lua/client/CML_Packs_Bootstrap.lua").read_text("ascii")
        overview = (ROOT / "src/CustomMapLabels_Packs/42/media/lua/client/CML_UnifiedMarkersUI.lua").read_text("ascii")
        engine = (ROOT / "src/CustomMapLabels/42/media/lua/client/CML_Engine.lua").read_text("ascii")
        tracker = (ROOT / "src/CustomMapLabels/42/media/lua/client/CML_SymbolTracker.lua").read_text("ascii")
        exporter = (ROOT / "src/CustomMapLabels_Packs/42/media/lua/client/CML_PackExporter.lua").read_text("ascii")
        debug_tool = (ROOT / "src/CustomMapLabels/42/media/lua/client/CML_DebugTool.lua").read_text("ascii")
        self.assertIn('hideStalePackDuplicate(ctx,committed,spec)', bootstrap)
        for token in ('isUserDefined', 'isShared', 'getWorldX', 'getWorldY', 'getLayerID', 'isOwned'):
            self.assertIn(token, bootstrap)
        # B42 Kahlua logs nil-calls and error() even inside pcall; require pre-call function checks.
        for src in (bootstrap, overview):
            self.assertIn('type(fn)~="function"', src)
        for src in (engine, tracker, exporter, debug_tool):
            self.assertIn('type(fn) ~= "function"', src)
            self.assertNotIn('error("missing method', src)

    def test_p325b_recovery_banner_has_safe_action_split(self):
        banner = (ROOT / "src/CustomMapLabels_Packs/42/media/lua/client/CML_EditBanner.lua").read_text("ascii")
        self.assertIn('UI_CML_Edit_Btn_Recovery', banner)
        self.assertIn('function EditDraftBanner:onRecovery()', banner)
        self.assertIn('phase=="SAVE_CLEANUP_PENDING" or phase=="SAVING"', banner)
        self.assertIn('phase=="DISCARD_CLEANUP_PENDING" or phase=="ROLLBACK_CLEANUP_PENDING"', banner)
        self.assertIn('enable(self.recoverBtn,recovery)', banner)
        self.assertIn('enable(self.keepBtn,true)', banner)

    def test_p325b_pack_manager_uses_draft_policy_entrypoint(self):
        ui = (ROOT / "src/CustomMapLabels_Packs/42/media/lua/client/CML_PackManagerUI.lua").read_text("ascii")
        self.assertIn('local PackDraft = require("CML_PackDraft")', ui)
        self.assertIn('local ok, err = PackDraft.begin(self.worldMap, data.packId, reg.id)', ui)
        self.assertNotIn('if policy and policy.readOnly then', ui)
        self.assertIn('CML_PackSession', (ROOT / "src/CustomMapLabels_Packs/42/media/lua/client/CML_PackDraft.lua").read_text("ascii"))

    def test_p327_icon_inspector_has_effects_page_and_sticker_preset(self):
        props = (ROOT / "src/CustomMapLabels_Packs/42/media/lua/client/CML_CanvasProperties.lua").read_text("ascii")
        presets = (ROOT / "src/CustomMapLabels_Packs/42/media/lua/client/CML_CanvasPresets.lua").read_text("ascii")
        self.assertIn('page(w,"Effects")', props)
        self.assertIn('beginGroup(w,"StrokeEffects")', props)
        self.assertNotIn('"stickerPreset"', props)
        self.assertIn('builtin_icon_sticker', presets)
        self.assertIn('stroke=2', presets)
        self.assertIn('halo={r=1,g=1,b=1,a=1}', presets)
        self.assertIn('strength=.18', presets)
        self.assertIn('{"Basic","Effects","Position"}', props)
