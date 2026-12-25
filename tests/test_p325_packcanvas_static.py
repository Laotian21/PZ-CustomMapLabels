"""Static contract checks for P3.25b isolated pack canvas, inspector, and diff review."""
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
CLIENT = ROOT / "src" / "CustomMapLabels_Packs" / "42" / "media" / "lua" / "client"


class PackCanvasStaticTests(unittest.TestCase):
    def test_pack_canvas_uses_session_owned_refs_and_recovery_lock(self):
        text = (CLIENT / "CML_PackCanvas.lua").read_text(encoding="ascii")
        self.assertIn("getActiveDraftRefs", text)
        self.assertIn('phase:sub(-16) == "_CLEANUP_PENDING"', text)
        self.assertIn("self.editor.registerDraftRef", text)
        self.assertIn("self.editor.unregisterDraftRef", text)
        self.assertIn('type(self.api.removeSymbolByIndex) ~= "function"', text)
        self.assertIn("function State:canEdit()", text)
        self.assertIn("function State:edit(entry, patch)", text)
        self.assertIn("function State:restoreSelected()", text)
        self.assertIn("function State:openIcons(entry)", text)

    def test_pack_canvas_blocks_modal_and_unsupported_tools(self):
        text = (CLIENT / "CML_PackCanvas.lua").read_text(encoding="ascii")
        self.assertIn("_cmlPackDiffReview", text)
        self.assertIn("UI_CML_Pack_UnsupportedReason", text)
        self.assertIn("function State:openInspector()", text)

    def test_pack_inspector_and_diff_review_are_wired(self):
        props = (CLIENT / "CML_CanvasProperties.lua").read_text(encoding="ascii")
        editor = (CLIENT / "CML_PackEditor.lua").read_text(encoding="ascii")
        review = (CLIENT / "CML_PackDiffReview.lua").read_text(encoding="ascii")
        toolbar = (CLIENT / "CML_CanvasToolbar.lua").read_text(encoding="ascii")
        self.assertIn("function Props.openPack", props)
        self.assertIn("state:edit(entry,patch)", props)
        self.assertIn("local modifiedItems = {}", editor)
        self.assertIn("before = baseline[bestJ]", editor)
        self.assertIn("modifiedItems = modifiedItems", editor)
        self.assertIn("deletedItems = deletedItems", editor)
        self.assertIn("function PackEditor.getActiveDraftRefs", editor)
        self.assertIn("UI_CML_Edit_DeleteConfirm", review)
        self.assertIn('state:action("iconSymbol",id)', toolbar)


if __name__ == "__main__":
    unittest.main()
