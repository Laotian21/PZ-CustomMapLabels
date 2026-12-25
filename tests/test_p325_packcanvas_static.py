"""Static contract checks for the P3.27b unified in-memory pack session."""
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
CLIENT = ROOT / "src" / "CustomMapLabels_Packs" / "42" / "media" / "lua" / "client"


class PackCanvasStaticTests(unittest.TestCase):
    def test_legacy_canvas_is_removed_and_session_is_in_memory(self):
        self.assertFalse((CLIENT / "CML_PackCanvas.lua").exists())
        text = (CLIENT / "CML_PackSession.lua").read_text(encoding="ascii")
        self.assertIn("setSessionHiddenRegion", text)
        self.assertIn("clearSessionHiddenRegion", text)
        self.assertIn("origSnapshot", text)
        self.assertIn("Model.new", text)
        self.assertNotIn("unlockRegion", text)
        self.assertNotIn("acquireEditingLock", text)
        self.assertNotIn("saveEditingLock", text)

    def test_pack_canvas_blocks_modal_and_unsupported_tools(self):
        runtime = (CLIENT / "CML_CanvasRuntime.lua").read_text(encoding="ascii")
        toolbar = (CLIENT / "CML_CanvasToolbar.lua").read_text(encoding="ascii")
        self.assertIn("attachPackSession", runtime)
        self.assertIn("upgradePack", toolbar)
        self.assertIn("bar.standardOnly=state.standardOnly==true", toolbar)
        self.assertNotIn("function Toolbar.openPack", toolbar)

    def test_pack_inspector_and_diff_review_are_wired(self):
        props = (CLIENT / "CML_CanvasProperties.lua").read_text(encoding="ascii")
        session = (CLIENT / "CML_PackSession.lua").read_text(encoding="ascii")
        review = (CLIENT / "CML_PackDiffReview.lua").read_text(encoding="ascii")
        toolbar = (CLIENT / "CML_CanvasToolbar.lua").read_text(encoding="ascii")
        self.assertNotIn("function Props.openPack", props)
        self.assertNotIn("function UI.openPack", (CLIENT / "CML_IconCatalogUI.lua").read_text(encoding="ascii"))
        self.assertIn("function Session.requestSave", session)
        self.assertIn("source changed", session)
        self.assertIn("UI_CML_Edit_DeleteConfirm", review)
        self.assertIn('command("upgradePack"', toolbar)


if __name__ == "__main__":
    unittest.main()
